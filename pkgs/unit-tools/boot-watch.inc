/* Watch the flag itself. Callers must check the path after arming and
 * again on notification. An unavailable watch only costs a polling fallback. */
#include <sys/inotify.h>

static int watch_boot_flag(const char *path) {
  int fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
  if (fd < 0) return -1;
  if (inotify_add_watch(fd, path, IN_DELETE_SELF | IN_MOVE_SELF | IN_ATTRIB | IN_ONESHOT) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}
