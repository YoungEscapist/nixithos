/*
 * unit-sdnotify - send sd_notify(3) messages without libsystemd.
 *
 *   unit-sdnotify READY=1 "STATUS=up and running"
 *
 * Each argument becomes one line of a single datagram sent to
 * $NOTIFY_SOCKET.  Exits 0 without doing anything when the variable is not
 * set, like sd_notify() returns 0.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

/* unit-notify checks a short-lived sender's cgroup via /proc. Keep the
 * sender around until the receiver has processed the preceding datagram.
 * BARRIER=1 carries a pipe writer. It is released when the next message is
 * consumed or the receiver closes its socket after READY=1. Use the same
 * connected socket so the barrier cannot go to a replacement service. */
static void barrier(int fd) {
  int p[2];
  if (pipe2(p, O_CLOEXEC) < 0) return;
  char data[] = "BARRIER=1";
  struct iovec iov = { .iov_base = data, .iov_len = sizeof data - 1 };
  union {
    char bytes[CMSG_SPACE(sizeof(int))];
    struct cmsghdr align;
  } control = {0};
  struct msghdr msg = {
    .msg_iov = &iov, .msg_iovlen = 1,
    .msg_control = control.bytes, .msg_controllen = sizeof control.bytes,
  };
  struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
  c->cmsg_level = SOL_SOCKET;
  c->cmsg_type = SCM_RIGHTS;
  c->cmsg_len = CMSG_LEN(sizeof(int));
  memcpy(CMSG_DATA(c), &p[1], sizeof(int));
  ssize_t n = sendmsg(fd, &msg, MSG_NOSIGNAL | MSG_DONTWAIT);
  close(p[1]);
  if (n >= 0) {
    /* Bound the wait for receivers which do not support barriers. */
    struct pollfd r = { .fd = p[0], .events = POLLIN };
    (void)poll(&r, 1, 1000);
  }
  close(p[0]);
}

int main(int argc, char **argv) {
  const char *path = getenv("NOTIFY_SOCKET");
  if (!path || !*path) return 0;
  int wait = argc > 1 && !strcmp(argv[1], "--wait");
  if (wait) { argv++; argc--; }
  if (argc < 2) {
    fputs("usage: unit-sdnotify [--wait] VARIABLE=VALUE…\n", stderr);
    return 100;
  }

  struct sockaddr_un un = { .sun_family = AF_UNIX };
  size_t len = strlen(path);
  if (len >= sizeof un.sun_path) {
    fputs("unit-sdnotify: NOTIFY_SOCKET is too long\n", stderr);
    return 111;
  }
  memcpy(un.sun_path, path, len);
  if (path[0] == '@') un.sun_path[0] = 0;

  char buf[4096];
  int ready = 0;
  size_t n = 0;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "READY=1")) ready = 1;
    size_t l = strlen(argv[i]);
    if (n + l + 1 > sizeof buf) {
      fputs("unit-sdnotify: message too long\n", stderr);
      return 100;
    }
    memcpy(buf + n, argv[i], l);
    n += l;
    buf[n++] = '\n';
  }

  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (fd < 0) { perror("unit-sdnotify: socket"); return 111; }
  if (connect(fd, (struct sockaddr *)&un,
              (socklen_t)(offsetof(struct sockaddr_un, sun_path) + len)) < 0 ||
      send(fd, buf, n, MSG_NOSIGNAL) < 0) {
    perror("unit-sdnotify: sendto");
    return 111;
  }
  if (wait && ready) barrier(fd);
  return 0;
}
