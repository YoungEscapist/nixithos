/*
 * A Type=forking daemon is not the supervisor's child. Keep its original
 * foreground PID as a signal relay and watch the daemon with a pidfd.
 * The supervisor still runs the regular finish/restart policy on exit.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/signalfd.h>
#include <sys/syscall.h>
#include <unistd.h>

static int number(const char *s) {
  char *end;
  errno = 0;
  long n = strtol(s, &end, 10);
  return errno || end == s || *end || n < 0 || n > INT_MAX ? -1 : (int)n;
}

int main(int argc, char **argv) {
  int pid, ready;
  if (argc != 3 || (pid = number(argv[1])) <= 1 || pid == getpid() ||
      (ready = number(argv[2])) < 0) {
    fputs("usage: unit-fork-wait PID NOTIFICATION_FD\n", stderr);
    return 100;
  }

  /* Check before opening any new fds. Some invocations have no ready pipe. */
  if (fcntl(ready, F_GETFD) < 0) ready = -1;
  static const int forward[] = { SIGTERM, SIGHUP, SIGINT, SIGQUIT, SIGUSR1, SIGUSR2, 0 };
  sigset_t mask;
  sigemptyset(&mask);
  for (int i = 0; forward[i]; i++) sigaddset(&mask, forward[i]);
  if (sigprocmask(SIG_BLOCK, &mask, NULL) < 0) {
    perror("unit-fork-wait: sigprocmask");
    return 111;
  }
  int sigfd = signalfd(-1, &mask, SFD_CLOEXEC);
  if (sigfd < 0) {
    perror("unit-fork-wait: signalfd");
    return 111;
  }
  int pidfd = -1;
#if defined(SYS_pidfd_open) && defined(SYS_pidfd_send_signal)
  pidfd = (int)syscall(SYS_pidfd_open, pid, 0);
  if (pidfd < 0 && errno == ESRCH) return 1;
#endif
  if (pidfd < 0 && kill(pid, 0) < 0) return 1;

  /* Do not announce readiness until stop and reload signals can be relayed. */
  if (ready >= 0) {
    ssize_t r;
    do r = write(ready, "\n", 1); while (r < 0 && errno == EINTR);
    close(ready);
  }

  struct pollfd fds[] = {
    { .fd = sigfd, .events = POLLIN },
    { .fd = pidfd, .events = POLLIN },
  };
  for (;;) {
    /* Older kernels without pidfds need a periodic existence check. */
    int r = poll(fds, 2, pidfd < 0 ? 1000 : -1);
    if (r < 0 && errno == EINTR) continue;
    if (r < 0) { perror("unit-fork-wait: poll"); return 111; }
    if (fds[1].revents || (pidfd < 0 && kill(pid, 0) < 0)) return 0;
    if (!fds[0].revents) continue;
    struct signalfd_siginfo info;
    if (read(sigfd, &info, sizeof info) != sizeof info) {
      if (errno == EINTR) continue;
      return 111;
    }
    int sig = (int)info.ssi_signo;
#ifdef SYS_pidfd_send_signal
    if (pidfd >= 0) {
      if (syscall(SYS_pidfd_send_signal, pidfd, sig, NULL, 0) < 0 && errno == ESRCH)
        return 0;
      continue;
    }
#endif
    if (kill(pid, sig) < 0 && errno == ESRCH) return 0;
  }
}
