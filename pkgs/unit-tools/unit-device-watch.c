/*
 * unit-device-watch DEVICES.TSV STATE
 *
 * Subscribe before enumerating, then activate the units wanted by .device
 * links or SYSTEMD_WANTS once per device lifetime. The monitor stays armed
 * during the boot transaction. Do not have a second client compete with it.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <libudev.h>
#include <poll.h>
#include <search.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "boot-watch.inc"

struct mapping { char *key, *units; struct mapping *next; };
struct request { char *path, *unit; time_t appeared; struct request *next; };
static struct mapping *wants;
static struct request *pending, **tail = &pending;
static void *seen;

static void die(const char *what) {
  fprintf(stderr, "device-watch: %s: %s\n", what, strerror(errno));
  exit(111);
}

static char *copy(const char *s) {
  char *p = strdup(s);
  if (!p) die("strdup");
  return p;
}

static void load(const char *path) {
  FILE *in = fopen(path, "r");
  if (!in) {
    if (errno == ENOENT) return;
    die(path);
  }
  char *line = NULL;
  size_t len = 0;
  while (getline(&line, &len, in) >= 0) {
    char *units = strchr(line, '\t');
    if (!units) continue;
    *units++ = '\0';
    struct mapping *m = malloc(sizeof *m);
    if (!m) die("malloc");
    *m = (struct mapping){ copy(line), copy(units), wants };
    wants = m;
  }
  if (ferror(in)) die(path);
  free(line);
  fclose(in);
}

static void queue(const char *path, time_t appeared, const char *names) {
  if (!names || !*names) return;
  char *buf = copy(names), *save;
  const char *sep = " \t\r\n";
  for (char *s = strtok_r(buf, sep, &save); s; s = strtok_r(NULL, sep, &save)) {
    if (strchr(s, '/') || !strcmp(s, ".") || !strcmp(s, "..")) continue;
    struct request *r = malloc(sizeof *r);
    if (!r) die("malloc");
    *r = (struct request){ copy(path), copy(s), appeared, NULL };
    *tail = r;
    tail = &r->next;
  }
  free(buf);
}

static void match(const char *path, time_t appeared, const char *key) {
  if (!key) return;
  for (struct mapping *m = wants; m; m = m->next)
    if (!strcmp(m->key, key)) queue(path, appeared, m->units);
}

static void drop(struct request *r) {
  free(r->path);
  free(r->unit);
  free(r);
}

static int compare(const void *a, const void *b) { return strcmp(a, b); }

static void forget(const char *path) {
  char **slot = tfind(path, &seen, compare);
  if (slot) {
    char *key = *slot;
    tdelete(key, &seen, compare);
    free(key);
  }
  for (struct request **p = &pending; *p; ) {
    struct request *r = *p;
    if (strcmp(r->path, path)) p = &r->next;
    else {
      *p = r->next;
      if (!*p) tail = p;
      drop(r);
    }
  }
}

static void event(struct udev_device *d) {
  const char *path = udev_device_get_devpath(d), *action = udev_device_get_action(d);
  if (!path) return;
  if (action && !strcmp(action, "remove")) {
    forget(path);
    return;
  }
  if (action && !strcmp(action, "move")) {
    const char *old = udev_device_get_property_value(d, "DEVPATH_OLD");
    if (old) forget(old);
  }
  if (tfind(path, &seen, compare)) return;
  if (!tsearch(copy(path), &seen, compare)) die("tsearch");

  unsigned long long age = udev_device_get_usec_since_initialized(d);
  time_t appeared = age ? time(NULL) - (time_t)(age / 1000000) : 0;
  match(path, appeared, udev_device_get_syspath(d));
  match(path, appeared, udev_device_get_devnode(d));
  struct udev_list_entry *link;
  udev_list_entry_foreach(link, udev_device_get_devlinks_list_entry(d))
    match(path, appeared, udev_list_entry_get_name(link));
  const char *sub = udev_device_get_subsystem(d);
  const char *iface = udev_device_get_property_value(d, "INTERFACE");
  if (iface && sub && !strcmp(sub, "net")) {
    char *key;
    if (asprintf(&key, "net:%s", iface) < 0) die("asprintf");
    match(path, appeared, key);
    free(key);
  }
  queue(path, appeared, udev_device_get_property_value(d, "SYSTEMD_WANTS"));
}

/* A stop, failure or completed job after the device appeared takes precedence
 * over a late event, including one queued during boot. */
static int superseded(const struct request *r) {
  if (!r->appeared) return 0;
  struct stat st;
  char *name;
  if (asprintf(&name, "%s/state", r->unit) < 0) die("asprintf");
  int skip = stat(name, &st) == 0 && st.st_mtime > r->appeared;
  free(name);
  return skip;
}

static void flush(void) {
  while (pending) {
    char *args[4 + 128 + 1] = { "systemctl", "start", "--no-block", "--" };
    int n = 4;
    while (pending && n < 4 + 128) {
      struct request *r = pending;
      pending = r->next;
      if (!pending) tail = &pending;
      if (!superseded(r)) {
        int i = 4;
        while (i < n && strcmp(args[i], r->unit)) i++;
        if (i == n) {
          args[n++] = r->unit;
          r->unit = NULL;
        }
      }
      drop(r);
    }
    if (n == 4) continue;
    pid_t pid = fork();
    if (pid < 0) die("fork");
    if (!pid) {
      execvp(args[0], args);
      die("systemctl");
    }
    int status;
    while (waitpid(pid, &status, 0) < 0)
      if (errno != EINTR) die("waitpid");
    if (status) fprintf(stderr, "device-watch: systemctl failed starting %s and peers\n", args[4]);
    for (int i = 4; i < n; i++) free(args[i]);
  }
}

static void scan(struct udev *udev) {
  struct udev_enumerate *e = udev_enumerate_new(udev);
  if (!e || udev_enumerate_add_match_is_initialized(e) < 0 ||
      udev_enumerate_scan_devices(e) < 0) die("enumerate");
  struct udev_list_entry *entry;
  udev_list_entry_foreach(entry, udev_enumerate_get_list_entry(e)) {
    struct udev_device *d = udev_device_new_from_syspath(udev, udev_list_entry_get_name(entry));
    if (d) {
      event(d);
      udev_device_unref(d);
    }
  }
  udev_enumerate_unref(e);
}

int main(int argc, char **argv) {
  if (argc != 3) return 100;
  load(argv[1]);
  if (chdir(argv[2])) die(argv[2]);
  struct udev *udev = udev_new();
  struct udev_monitor *mon = udev ? udev_monitor_new_from_netlink(udev, "udev") : NULL;
  if (!mon || udev_monitor_enable_receiving(mon) < 0) die("monitor");
  struct pollfd fds[] = {
    { .fd = udev_monitor_get_fd(mon), .events = POLLIN },
    { .fd = watch_boot_flag(".booting"), .events = POLLIN },
  };
  int scanned = 0;
  for (;;) {
    /* During boot, drain the socket while udev populates its database.
     * Defer the full scan until the boot jobs have completed. */
    if (!scanned && access(".booting", F_OK) != 0) {
      if (fds[1].fd >= 0) {
        close(fds[1].fd);
        fds[1].fd = -1;
      }
      scan(udev);
      scanned = 1;
    }
    if (pending && scanned) flush();
    if (poll(fds, 2, scanned || fds[1].fd >= 0 ? -1 : 250) < 0) {
      if (errno == EINTR) continue;
      die("poll");
    }
    if (fds[1].revents) {
      close(fds[1].fd);
      fds[1].fd = -1;
    }
    if (!fds[0].revents) continue;
    if (fds[0].revents & (POLLHUP | POLLNVAL)) return 111;
    errno = 0;
    struct udev_device *d = udev_monitor_receive_device(mon);
    if (d) {
      event(d);
      udev_device_unref(d);
    } else if (errno != EINTR && errno != EAGAIN && errno) {
      /* The supervisor restarts us with a fresh scan after an overflow. */
      die("receive");
    }
  }
}
