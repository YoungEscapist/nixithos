/*
 * unit-vt-wait - wait until a virtual console is the one on the screen.
 *
 *   unit-vt-wait [--idle FLAG] ttyN [--exec CONSOLE_MARKER COMMAND [ARG ...]]
 *   unit-vt-wait --idle FLAG
 *
 * What systemd-logind does for the gettys of tty2 and up (autovt): they are
 * started when someone switches to their console, not at boot, so that a
 * configuration with automatic login does not log the user in six times
 * over (the session logind would pick as the user's own is then one that is
 * not on the screen, and polkit says no to it).  Returns at once if the
 * console is already on the screen and available, and when there are no
 * virtual consoles to wait for.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/vt.h>
#include <poll.h>
#include <stdint.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include "boot-watch.inc"

static int64_t now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) == -1) return -1;
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* Type=idle delays the program for at most five seconds. The service has
 * already signalled readiness. Removing the flag releases all waiting VTs. */
static void wait_idle(const char *flag) {
  int64_t start = now_ms();
  if (start < 0) return;
  struct pollfd watch = { .fd = watch_boot_flag(flag), .events = POLLIN };
  while (access(flag, F_OK) == 0) {
    int64_t now = now_ms();
    if (now < start || now - start >= 5000) break;
    int left = (int)(5000 - (now - start));
    if (watch.fd < 0 && left > 100) left = 100;
    int rc = poll(&watch, 1, left);
    if (rc < 0 && errno == EINTR) continue;
    if (rc < 0) break;
    if (rc > 0) {
      close(watch.fd);
      watch.fd = -1;
    }
  }
  if (watch.fd >= 0) close(watch.fd);
}

static int wait_active(const char *name) {
  if (strncmp(name, "/dev/", 5) == 0) name += 5;
  if (strncmp(name, "tty", 3) != 0) return 0;
  char *end;
  long n = strtol(name + 3, &end, 10);
  if (*end || n < 1 || n > 63) return 0;

  int fd = open("/dev/tty0", O_RDWR | O_NOCTTY | O_CLOEXEC);
  if (fd < 0) return 0;
  for (;;) {
    if (ioctl(fd, VT_WAITACTIVE, (int)n) < 0) {
      if (errno == EINTR) continue;
      fprintf(stderr, "unit-vt-wait: VT_WAITACTIVE %ld: %s\n", n, strerror(errno));
      close(fd);
      return 0;
    }

    /* SDDM can switch to a VT it has already opened for Wayland. Starting
     * agetty would give it the same keyboard. VT_GETSTATE uses bit n for
     * ttyN. Keep the old behaviour outside the bitmap or without the ioctl. */
    struct vt_stat state;
    if (n >= (long)(sizeof state.v_state * CHAR_BIT) ||
        ioctl(fd, VT_GETSTATE, &state) < 0) break;
    if (state.v_active != n) continue;
    if (!(state.v_state & (1U << n))) break;

    /* Wait for another switch without polling a running desktop. If the
     * event ioctl is unavailable, back off before checking ownership again. */
    struct vt_event event = { .event = VT_EVENT_SWITCH };
    if (ioctl(fd, VT_WAITEVENT, &event) < 0 && errno != EINTR) sleep(1);
  }
  close(fd);
  return 1;
}

int main(int argc, char **argv) {
  const char *flag = NULL;
  if (argc >= 3 && !strcmp(argv[1], "--idle")) {
    flag = argv[2];
    argc -= 2;
    argv += 2;
  }
  if (!(flag && argc == 1) && argc != 2 && (argc < 5 || strcmp(argv[2], "--exec"))) {
    fputs("usage: unit-vt-wait [--idle FLAG] [ttyN [--exec CONSOLE_MARKER COMMAND [ARG ...]]]\n", stderr);
    return 100;
  }
  if (flag) wait_idle(flag);
  if (argc == 1) return 0;
  int active = wait_active(argv[1]);
  if (argc == 2) return 0;

  if (active && argv[3][0]) {
    int fd = open(argv[3], O_CREAT | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0666);
    if (fd >= 0) close(fd);
    else perror("unit-vt-wait: console marker");
  }
  execv(argv[4], argv + 4);
  perror("unit-vt-wait: exec");
  return 203;
}
