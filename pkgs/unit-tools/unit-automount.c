#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/auto_fs.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t stopping;

static void stop(int signal_number) {
    (void) signal_number;
    stopping = 1;
}

static int wait_for(pid_t child) {
    int status;
    while (waitpid(child, &status, 0) < 0) {
        if (errno != EINTR)
            return -1;
        if (stopping)
            kill(child, SIGTERM);
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static pid_t request_mount(const char *action, const char *unit) {
    pid_t pid = fork();
    if (pid < 0)
        return -1;
    if (!pid) {
        execlp("systemctl", "systemctl", action, "--", unit, NULL);
        _exit(127);
    }
    return pid;
}

static const struct sockaddr_un control_address = {
    .sun_family = AF_UNIX,
    .sun_path = "control",
};

static int send_request(const char *directory, char request) {
    if (chdir(directory) < 0) {
        perror("unit-automount: open control directory");
        return 1;
    }
    int fd = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    unsigned char result;
    if (fd < 0 || connect(fd, (const struct sockaddr *) &control_address, sizeof(control_address)) < 0 ||
        send(fd, &request, 1, MSG_NOSIGNAL) != 1 || recv(fd, &result, 1, 0) != 1) {
        perror("unit-automount: contact mount controller");
        return 1;
    }
    return result;
}

static int open_control(void) {
    int fd = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return -1;
    unlink(control_address.sun_path);
    mode_t previous = umask(0077);
    int bound = bind(fd, (const struct sockaddr *) &control_address, sizeof(control_address));
    umask(previous);
    if (bound < 0 || listen(fd, 4) < 0)
        return -1;
    return fd;
}

static void handle_control(int control, const char *runtime, const char *data) {
    int fd = accept4(control, NULL, NULL, SOCK_CLOEXEC);
    if (fd < 0)
        return;
    struct ucred peer;
    socklen_t len = sizeof(peer);
    char request;
    unsigned char result = 1;
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &len) == 0 && peer.uid == 0 &&
        recv(fd, &request, 1, 0) == 1 && (request == '+' || request == '-')) {
        pid_t pid = fork();
        if (!pid) {
            /* The kernel allows the daemon's process group to traverse the
             * trigger without issuing another request to the same daemon. */
            execl(runtime, runtime, request == '+' ? "automount-up" : "automount-down", data, NULL);
            _exit(127);
        }
        if (pid > 0) {
            int rc = wait_for(pid);
            if (rc >= 0)
                result = rc;
        }
    }
    send(fd, &result, 1, MSG_NOSIGNAL);
    close(fd);
}

static bool is_trigger(int fd, const char *path) {
    struct stat trigger, current;
    return fstat(fd, &trigger) == 0 && stat(path, &current) == 0 &&
           trigger.st_dev == current.st_dev && trigger.st_ino == current.st_ino;
}

int main(int argc, char **argv) {
    if (argc == 4 && !strcmp(argv[1], "--request") &&
        (!strcmp(argv[3], "+") || !strcmp(argv[3], "-")))
        return send_request(argv[2], argv[3][0]);
    if (argc != 8 || argv[2][0] != '/' || !strcmp(argv[2], "/") || argv[4][0] == '-') {
        fprintf(stderr, "usage: unit-automount NOTIFY_FD PATH IDLE_SECONDS MOUNT_UNIT STATE RUNTIME DATA\n");
        return 2;
    }
    const char *path = argv[2];
    char *end;
    long notify = strtol(argv[1], &end, 10);
    if (*end || notify < 0 || notify > INT_MAX || fcntl(notify, F_GETFD) < 0)
        notify = -1;
    errno = 0;
    unsigned long idle = strtoul(argv[3], &end, 10);
    if (errno || *end || !*argv[3])
        return 2;
    struct sigaction action = { .sa_handler = stop };
    sigemptyset(&action.sa_mask);
    sigaction(SIGTERM, &action, NULL);
    sigaction(SIGINT, &action, NULL);
    signal(SIGPIPE, SIG_IGN);

    if (getpgrp() != getpid() && setpgid(0, 0) < 0) {
        perror("unit-automount: set process group");
        return 1;
    }
    if (chdir(argv[5]) < 0) {
        perror("unit-automount: open state directory");
        return 1;
    }
    int control = open_control();
    if (control < 0) {
        perror("unit-automount: open control socket");
        return 1;
    }
    int requests[2];
    if (pipe2(requests, O_CLOEXEC) < 0) {
        perror("unit-automount: request pipe");
        return 1;
    }
    char options[128];
    snprintf(options, sizeof(options), "fd=%d,pgrp=%ld,direct,minproto=5,maxproto=5",
             requests[1], (long) getpgrp());
    if (mount("nixith", path, "autofs", MS_NOSUID | MS_NODEV, options) < 0) {
        perror("unit-automount: mount autofs");
        return 1;
    }
    close(requests[1]);
    int trigger = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    unsigned long timeout = idle;
    if (trigger < 0 || (idle && ioctl(trigger, AUTOFS_IOC_SETTIMEOUT, &timeout) < 0)) {
        perror("unit-automount: set up trigger");
        umount2(path, MNT_DETACH);
        return 1;
    }
    if (notify >= 0) {
        if (write(notify, "\n", 1) < 0 && errno != EPIPE)
            perror("unit-automount: notify readiness");
        close(notify);
    }

    struct pollfd fds[] = {
        { .fd = requests[0], .events = POLLIN },
        { .fd = control, .events = POLLIN },
    };
    pid_t expiry = 0, job = 0;
    unsigned long token = 0;
    bool mounting = false;
    int result = 0;
    while (!stopping) {
        fds[0].events = job ? 0 : POLLIN;
        int ready = poll(fds, 2, job ? 100 : idle ? 1000 : -1);
        if (ready < 0 && errno == EINTR)
            continue;
        if (ready < 0 || (fds[0].revents & (POLLERR | POLLHUP | POLLNVAL))) {
            result = 1;
            break;
        }
        if (fds[1].revents & POLLIN)
            handle_control(control, argv[6], argv[7]);
        if (fds[0].revents & POLLIN) {
            union autofs_v5_packet_union request;
            ssize_t n = read(requests[0], &request, sizeof(request));
            if (n < 0 && errno == EINTR)
                continue;
            if (n != sizeof(request)) {
                result = 1;
                break;
            }
            int type = request.hdr.type;
            mounting = type == autofs_ptype_missing_direct;
            token = request.v5_packet.wait_queue_token;
            if (mounting || type == autofs_ptype_expire_direct)
                job = request_mount(mounting ? "start" : "stop", argv[4]);
            if (job <= 0) {
                ioctl(trigger, AUTOFS_IOC_FAIL, token);
                job = 0;
            }
        }
        if (job > 0) {
            int status;
            pid_t reaped = waitpid(job, &status, WNOHANG);
            if (reaped > 0) {
                bool ok = WIFEXITED(status) && WEXITSTATUS(status) == 0;
                if (ok && mounting && is_trigger(trigger, path))
                    ok = false;
                if (ioctl(trigger, ok ? AUTOFS_IOC_READY : AUTOFS_IOC_FAIL, token) < 0 && errno != EINVAL)
                    perror("unit-automount: reply to kernel");
                job = 0;
            }
        }
        if (expiry > 0 && waitpid(expiry, NULL, WNOHANG) == expiry)
            expiry = 0;
        if (!ready && idle && !expiry && !job) {
            /* EXPIRE_MULTI waits for the daemon's reply on this same pipe. */
            expiry = fork();
            if (!expiry) {
                int expire_flags = 0;
                ioctl(trigger, AUTOFS_IOC_EXPIRE_MULTI, &expire_flags);
                _exit(0);
            }
            if (expiry < 0)
                expiry = 0;
        }
    }
    ioctl(trigger, AUTOFS_IOC_CATATONIC, 0);
    if (job > 0) {
        kill(job, SIGTERM);
        wait_for(job);
    }
    if (expiry > 0)
        waitpid(expiry, NULL, 0);
    /* A corresponding mount may still be active. It belongs to its mount
     * unit and must not be detached under that unit's feet. */
    if (is_trigger(trigger, path) && umount2(path, MNT_DETACH) < 0) {
        perror("unit-automount: unmount autofs");
        result = 1;
    }
    close(trigger);
    close(requests[0]);
    close(control);
    unlink(control_address.sun_path);
    return result;
}
