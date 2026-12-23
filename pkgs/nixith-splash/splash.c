/* A short-lived fbdev client for the scripted initrd. Never switch VTs
 * or video modes. No usable local framebuffer means an ordinary boot. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <linux/vt.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include "snow.h"

#define FLAG "nixith-splash"
#define TTY "/dev/tty1"

static volatile sig_atomic_t interrupted;
static void interrupt(int sig) { (void)sig; interrupted = 1; }

static int64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * INT64_C(1000) + t.tv_nsec / 1000000;
}

struct screen {
  int fd;
  ino_t inode;
  struct fb_var_screeninfo mode;
  struct fb_fix_screeninfo fixed;
  uint8_t *base, *pixels;
  uint32_t palette[256];
  struct snow *snow;
};

static void detach(struct screen *s) {
  if (s->fd < 0) return;
  if (s->base && s->base != MAP_FAILED) munmap(s->base, s->fixed.smem_len);
  free(s->pixels);
  free(s->snow);
  close(s->fd);
  *s = (struct screen){.fd = -1};
}

static bool component(struct fb_bitfield b, unsigned bits) {
  return b.length && b.length <= 10 && b.offset <= bits - b.length && !b.msb_right;
}

static uint32_t pack(unsigned v, struct fb_bitfield b) {
  return ((v * ((1u << b.length) - 1) + 127) / 255) << b.offset;
}

static bool supported(const struct fb_var_screeninfo *v, const struct fb_fix_screeninfo *f) {
  unsigned b = v->bits_per_pixel;
  if (b != 16 && b != 24 && b != 32) return false;
  if (f->type != FB_TYPE_PACKED_PIXELS || f->visual != FB_VISUAL_TRUECOLOR ||
      v->nonstd || v->grayscale || v->xres < 240 || v->yres < 240 ||
      v->xres > 16384 || v->yres > 16384) return false;
  if (!component(v->red, b) || !component(v->green, b) || !component(v->blue, b) ||
      (v->transp.length && !component(v->transp, b))) return false;
  uint64_t right = (uint64_t)v->xoffset + v->xres, bottom = (uint64_t)v->yoffset + v->yres;
  return right <= v->xres_virtual && bottom <= v->yres_virtual &&
         right * (b / 8) <= f->line_length && bottom * f->line_length <= f->smem_len;
}

static uint8_t *at(const struct screen *s, unsigned x, unsigned y) {
  return s->base + (size_t)(y + s->mode.yoffset) * s->fixed.line_length
                 + (x + s->mode.xoffset) * (s->mode.bits_per_pixel / 8);
}

static bool attach(struct screen *s, int dev) {
  struct stat st;
  struct fb_var_screeninfo *v = &s->mode;
  s->fd = openat(dev, "fb0", O_RDWR | O_CLOEXEC | O_NOFOLLOW);
  if (s->fd < 0 || fstat(s->fd, &st) || !S_ISCHR(st.st_mode) ||
      ioctl(s->fd, FBIOGET_FSCREENINFO, &s->fixed) ||
      ioctl(s->fd, FBIOGET_VSCREENINFO, v) || !supported(v, &s->fixed)) return false;
  s->inode = st.st_ino;
  s->base = mmap(NULL, s->fixed.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, s->fd, 0);
  if (s->base == MAP_FAILED) return false;
  s->snow = snow_new(v->xres, v->yres);
  if (!s->snow) return false;
  unsigned size = snow_size(s->snow);
  s->pixels = malloc(size * size);
  if (!s->pixels) return false;
  for (int i = 0; i < 256; ++i) {
    uint8_t rgb[3];
    snow_rgb(i, rgb);
    s->palette[i] = pack(rgb[0], v->red) | pack(rgb[1], v->green) | pack(rgb[2], v->blue);
    if (v->transp.length) s->palette[i] |= pack(255, v->transp);
  }
  return true;
}

/* The firmware framebuffer can be replaced when the GPU driver arrives. */
static bool current(const struct screen *s, int dev) {
  struct stat st;
  struct fb_var_screeninfo v;
  struct fb_fix_screeninfo f;
  return !fstatat(dev, "fb0", &st, 0) && s->inode == st.st_ino &&
         !ioctl(s->fd, FBIOGET_VSCREENINFO, &v) && !ioctl(s->fd, FBIOGET_FSCREENINFO, &f) &&
         f.line_length == s->fixed.line_length && f.smem_len == s->fixed.smem_len &&
         v.xres == s->mode.xres && v.yres == s->mode.yres &&
         v.xoffset == s->mode.xoffset && v.yoffset == s->mode.yoffset &&
         v.bits_per_pixel == s->mode.bits_per_pixel;
}

/* Use constant-size stores even on 24-bit framebuffers. */
static void pixel(uint8_t *dst, uint32_t color, unsigned bytes) {
  if (bytes == 4) memcpy(dst, &color, 4);
  else if (bytes == 3) memcpy(dst, &color, 3);
  else memcpy(dst, &color, 2);
}

/* Fill the background just once. Only write the square around the mark
 * on subsequent frames. The scanline can be wider than the visible area. */
static void paint(const struct screen *s, unsigned ms, bool reset) {
  unsigned bytes = s->mode.bits_per_pixel / 8, size = snow_size(s->snow);
  unsigned left = (s->mode.xres - size) / 2, top = (s->mode.yres - size) / 2;
  uint8_t row[16384 * 4];
  if (reset) {
    for (unsigned x = 0; x < s->mode.xres; ++x)
      pixel(row + x * bytes, s->palette[0], bytes);
    for (unsigned y = 0; y < s->mode.yres; ++y)
      memcpy(at(s, 0, y), row, s->mode.xres * bytes);
  }
  snow_draw(s->snow, ms, s->pixels);
  for (unsigned y = 0; y < size / 2; ++y) {
    for (unsigned x = 0; x < size; ++x)
      pixel(row + x * bytes, s->palette[s->pixels[y*size + x]], bytes);
    memcpy(at(s, left, top + y), row, size * bytes);
    memcpy(at(s, left, top + size - 1 - y), row, size * bytes);
  }
}

static bool foreground(int tty, int expected) {
  struct vt_stat vt;
  int mode;
  return !ioctl(tty, VT_GETSTATE, &vt) && vt.v_active == 1 &&
         !ioctl(tty, KDGETMODE, &mode) && mode == expected;
}

static void restore(int tty, struct termios *original, bool clean) {
  /* Do not flash the accumulated boot log behind the login prompt.
   * Keep it intact on Escape, driver errors and initrd recovery. */
  if (clean) {
    static const char clear[] = "\033[0m\033[H\033[2J";
    if (write(tty, clear, sizeof clear - 1) < 0) { /* best effort */ }
  }
  tcsetattr(tty, TCSANOW, original);
  ioctl(tty, KDSETMODE, KD_TEXT);
}

/* Both /dev and /run move into the real root. Keep directory descriptors,
 * and never look up paths relative to the old initrd after switch_root. */
static void show(int run, int flag) {
  int dev = open("/dev", O_DIRECTORY | O_CLOEXEC);
  int tty = open(TTY, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
  struct termios original;
  if (dev < 0 || tty < 0 || !foreground(tty, KD_TEXT) || tcgetattr(tty, &original)) return;
  signal(SIGTERM, interrupt);
  signal(SIGHUP, interrupt);
  signal(SIGINT, interrupt);

  /* Wake immediately on handoff, even during the slower idle animation.
   * The link count check also works without inotify. */
  int wake = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
  if (wake >= 0 && inotify_add_watch(wake, "/run/" FLAG, IN_ATTRIB) < 0) {
    close(wake);
    wake = -1;
  }
  struct screen s = {.fd = -1};
  int64_t start = now_ms(), first = 0, attach_by = start + 10000;
  bool active = false, booting = false, clean = false;
  while (!interrupted && now_ms() - start < 60000) {
    struct stat st;
    if (fstat(flag, &st) || !foreground(tty, active ? KD_GRAPHICS : KD_TEXT)) break;
    bool busy = !faccessat(run, "units/.booting", F_OK, 0);
    if (!st.st_nlink || (booting && !busy)) {
      clean = booting || busy;
      break;
    }
    booting = busy;

    if (s.fd >= 0 && !current(&s, dev)) {
      /* fbcon only sets up the new scanout on a text VT. Let it take
       * over, then reacquire the console without restarting the clock. */
      restore(tty, &original, false);
      active = false;
      detach(&s);
      attach_by = now_ms() + 1000;
    }
    bool reset = s.fd < 0;
    if (reset && !attach(&s, dev)) {
      detach(&s);
      if (now_ms() >= attach_by) break;
    } else {
      /* A slow driver probe can race login. Check ownership again before
       * changing the console or painting a newly attached framebuffer. */
      if (reset && (fstat(flag, &st) || !st.st_nlink ||
                    !foreground(tty, active ? KD_GRAPHICS : KD_TEXT))) break;
      if (!active) {
        struct termios raw = original;
        raw.c_lflag &= ~(ICANON | ECHO);
        raw.c_cc[VMIN] = 0;
        raw.c_cc[VTIME] = 0;
        if (pwrite(flag, &original, sizeof original, 0) != sizeof original ||
            ioctl(tty, KDSETMODE, KD_GRAPHICS)) break;
        active = true;
        if (tcsetattr(tty, TCSANOW, &raw)) break;
        if (!first) first = now_ms();
      }
      paint(&s, now_ms() - first, reset);
    }
    struct pollfd events[] = {
      {.fd = active ? tty : -1, .events = POLLIN},
      {.fd = wake, .events = POLLIN},
    };
    int delay = s.fd < 0 ? 50 : now_ms() - first < 2000 ? 20 : 60;
    if (poll(events, 2, delay) < 0 && errno != EINTR) break;
    if (events[1].revents) {
      close(wake);
      wake = -1;
    }
    if (events[0].revents) {
      char buf[32];
      ssize_t n = read(tty, buf, sizeof buf);
      if (n <= 0 || memchr(buf, 27, n)) break;
    }
  }
  if (active) restore(tty, &original, clean);
  detach(&s);
}

/* Unlinking the flag tells the single renderer to release tty1. The lock
 * covers restoration. A crashed renderer leaves a copy of the old tty
 * settings. Never block recovery or login on a stuck video driver. */
static void quit(int run, int flag) {
  unlinkat(run, FLAG, 0);
  int64_t deadline = now_ms() + 200;
  while (flock(flag, LOCK_EX | LOCK_NB) < 0) {
    if (errno != EWOULDBLOCK || now_ms() >= deadline) return;
    usleep(2000);
  }
  struct termios saved;
  if (read(flag, &saved, sizeof saved) == sizeof saved) {
    int tty = open(TTY, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (tty >= 0 && foreground(tty, KD_GRAPHICS)) restore(tty, &saved, false);
  }
}

int main(int argc, char **argv) {
  if (argc != 2 || (strcmp(argv[1], "show") && strcmp(argv[1], "quit"))) return 2;
  int run = open("/run", O_DIRECTORY | O_CLOEXEC);
  int flag = openat(run, FLAG, O_RDWR | O_CLOEXEC | O_NOFOLLOW);
  if (flag < 0) return 0;
  if (!strcmp(argv[1], "quit")) quit(run, flag);
  else if (!flock(flag, LOCK_EX | LOCK_NB)) {
    show(run, flag);
    unlinkat(run, FLAG, 0);
  }
  return 0;
}
