/*
 * unit-socket-wait - wait until one of the listening sockets of a unit has
 * something for its service: a connection to take, a datagram to read.
 *
 *   unit-socket-wait -n N [-- /path/to/command args...]
 *   unit-socket-wait -s SUPERVISOR_STATUS -- /path/to/command args...
 *
 * The sockets are descriptors 3 to 3+N-1 (as LISTEN_FDS has them).  Nothing
 * is taken off them: the service does that once it is started.  On readiness
 * exit 0 or drop the listening descriptors and exec the activation command.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <unistd.h>

static int activate(char **cmd) {
  if (!*cmd) return 0;
  execv(*cmd, cmd);
  fprintf(stderr, "unit-socket-wait: exec %s: %s\n", *cmd, strerror(errno));
  return 111;
}

/* unit-supervise publishes the foreground PID in the third field. */
static int service_pid(const char *path) {
  FILE *f = fopen(path, "r");
  if (!f) return -1;
  int up, pid;
  int ok = fscanf(f, "%d %*d %d", &up, &pid) == 2 && up && pid > 1;
  fclose(f);
  return ok ? pid : -1;
}

/* While the service owns the listener, wait for that process to exit.
 * Confirm the PID after opening the pidfd. The runtime checks the current
 * supervisor again before taking any action, including after a restart. */
static void wait_service(const char *path) {
  int pid = service_pid(path);
  if (pid < 0) return;
#ifdef SYS_pidfd_open
  struct pollfd p = { .fd = syscall(SYS_pidfd_open, pid, 0), .events = POLLIN };
  if (p.fd >= 0) {
    if (service_pid(path) == pid) {
      while (poll(&p, 1, -1) < 0 && errno == EINTR) {}
    }
    close(p.fd);
    return;
  }
#endif
  while (service_pid(path) == pid && kill(pid, 0) == 0) sleep(1);
}

int main(int argc, char **argv) {
  int n = 0, opt;
  const char *status = NULL;
  /* Do not outlive the supervisor or, for dynamic instances, the shell
   * that owns the bound socket. Last logout must release the sockets. */
  pid_t parent = getppid();
  if (prctl(PR_SET_PDEATHSIG, SIGTERM) < 0 || getppid() != parent || parent == 1)
    return 111;
  while ((opt = getopt(argc, argv, "+n:s:")) != -1) {
    if (opt == 'n') n = atoi(optarg);
    else if (opt == 's') status = optarg;
    else return 100;
  }
  if ((status ? (n != 0 || optind == argc) : (n <= 0 || n > 1024)) ||
      (optind < argc && (strcmp(argv[optind - 1], "--") || argv[optind][0] != '/'))) {
    fputs("usage: unit-socket-wait (-n N | -s STATUS) [-- /path/to/command args...]\n", stderr);
    return 100;
  }
  if (status) {
    wait_service(status);
    return activate(argv + optind);
  }
  struct pollfd *p = calloc((size_t)n, sizeof *p);
  if (!p) return 111;
  for (int i = 0; i < n; i++) {
    p[i].fd = 3 + i;
    p[i].events = POLLIN;
  }
  for (;;) {
    int r = poll(p, (nfds_t)n, -1);
    if (r < 0) {
      if (errno == EINTR) continue;
      fprintf(stderr, "unit-socket-wait: poll: %s\n", strerror(errno));
      return 111;
    }
    for (int i = 0; i < n; i++) {
      if (p[i].revents & POLLIN) {
        for (int j = 0; j < n; j++) close(p[j].fd);
        free(p);
        return activate(argv + optind);
      }
      if (p[i].revents & (POLLERR | POLLHUP | POLLNVAL)) {
        fprintf(stderr, "unit-socket-wait: descriptor %d is not usable\n", p[i].fd);
        return 111;
      }
    }
  }
}
