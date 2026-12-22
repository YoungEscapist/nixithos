// Linux signal and descriptor ABI for the single-threaded PID 1.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/epoll.h>
#include <sys/reboot.h>
#include <sys/signalfd.h>
#include <sys/wait.h>
#include <unistd.h>

static void caught(int sig) { (void)sig; }
static const int signals[] = { SIGCHLD, SIGTERM, SIGINT, SIGUSR1, SIGUSR2, SIGHUP, 0 };

int ni_signals(void) {
    sigset_t mask;
    sigemptyset(&mask);
    for (int i = 0; signals[i]; i++) {
        sigaddset(&mask, signals[i]);
        if (signal(signals[i], caught) == SIG_ERR) return -1;
    }
    if (sigprocmask(SIG_SETMASK, &mask, NULL)) return -1;
    if (getpid() == 1) reboot(RB_DISABLE_CAD);
    return signalfd(-1, &mask, SFD_NONBLOCK | SFD_CLOEXEC);
}

int ni_signal(int fd) {
    struct signalfd_siginfo info;
    return read(fd, &info, sizeof info) == sizeof info ? (int)info.ssi_signo : 0;
}

int ni_child(int notify) {
    sigset_t empty;
    sigemptyset(&empty);
    if (sigprocmask(SIG_SETMASK, &empty, NULL) || setsid() < 0) return -1;
    if (notify >= 0 && (dup2(notify, 3) < 0 || fcntl(3, F_SETFD, 0))) return -1;
    return 0;
}

int ni_reap(int *ok) {
    int status;
    pid_t pid;
    do pid = waitpid(-1, &status, WNOHANG); while (pid < 0 && errno == EINTR);
    if (pid > 0) *ok = WIFEXITED(status) && WEXITSTATUS(status) == 0;
    return pid;
}

int ni_ready(void) {
    if (write(3, "\n", 1) != 1) return -1;
    return close(3);
}
int ni_epoll(void) { return epoll_create1(EPOLL_CLOEXEC); }
int ni_add(int ep, int fd) {
    struct epoll_event ev = {.events=EPOLLIN, .data.fd=fd};
    return epoll_ctl(ep, EPOLL_CTL_ADD, fd, &ev);
}
int ni_next(int ep, int timeout) {
    struct epoll_event ev;
    int n = epoll_wait(ep, &ev, 1, timeout);
    if (n == 1) return ev.data.fd;
    return n == 0 || errno == EINTR ? -1 : -2;
}

// No global signal or power operation outside the initial process.
int ni_power(int mode) {
    if (getpid() != 1) return -1;
    sync();
    return reboot(mode == 2 ? RB_AUTOBOOT : mode == 3 ? RB_HALT_SYSTEM : RB_POWER_OFF);
}

#include <time.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <string.h>

// Never block the scheduler on the journal's accept queue.
int ni_connect(const char *path) {
    struct sockaddr_un addr = {.sun_family=AF_UNIX};
    if (strlen(path) >= sizeof addr.sun_path) return -1;
    strcpy(addr.sun_path, path);
    int fd = socket(AF_UNIX, SOCK_STREAM|SOCK_CLOEXEC|SOCK_NONBLOCK, 0);
    if (fd < 0) return -1;
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

int ni_stamp(char *buf, long sec) {
    struct tm tm;
    if (!gmtime_r(&sec, &tm)) return -1;
    return strftime(buf, 20, "%F %T", &tm) == 19 ? 0 : -1;
}
