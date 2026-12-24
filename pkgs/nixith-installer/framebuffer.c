/* Draw an installer preview on the current text VT. No VT switch, graphics
 * mode, font changes, setuid bit or privileged daemon. Other terminals use
 * their own rendering paths. */
#define _GNU_SOURCE
#include <fcntl.h>
#include <limits.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <linux/vt.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

static int visible(int tty, unsigned number) {
    struct vt_stat state;
    int mode;
    return !ioctl(tty, VT_GETSTATE, &state) && state.v_active == number &&
           !ioctl(tty, KDGETMODE, &mode) && mode == KD_TEXT;
}

static int channel(struct fb_bitfield b, unsigned bits) {
    return b.length > 0 && b.length <= 10 && b.offset <= bits - b.length && !b.msb_right;
}

static uint32_t pack(uint32_t value, struct fb_bitfield b) {
    return ((value * ((1u << b.length) - 1) + 127) / 255) << b.offset;
}

static unsigned number(const char *s) {
    char *end;
    unsigned long n = strtoul(s, &end, 10);
    if (!*s || *end || n > 65535) exit(1);
    return n;
}

/* sudo normally allocates a PTY. Follow its original terminal only for
 * local /dev/ttyN consoles. Never use tty0, the active VT by default, or
 * a terminal chosen by a serial/SSH session. */
static int console(void) {
    struct stat st;
    if (fstat(STDERR_FILENO, &st) || !S_ISCHR(st.st_mode)) return -1;
    if (major(st.st_rdev) == 4) return STDERR_FILENO;
    if (major(st.st_rdev) < 136 || major(st.st_rdev) > 143) return -1;
    const char *path = getenv("SUDO_TTY");
    if (!path || strncmp(path, "/dev/tty", 8) || path[8] == '0') return -1;
    size_t len = strspn(path + 8, "0123456789");
    if (!len || len > 2 || path[8 + len] || number(path + 8) > 63) return -1;
    return open(path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW | O_NOCTTY);
}

int main(int argc, char **argv) {
    if (argc != 1 && argc != 5) return 1;

    const int tty = console();
    struct stat st;
    struct winsize grid;
    if (fstat(tty, &st) || !S_ISCHR(st.st_mode) || major(st.st_rdev) != 4 ||
        ioctl(tty, TIOCGWINSZ, &grid) || !grid.ws_col || !grid.ws_row) return 1;
    unsigned vt = minor(st.st_rdev);
    if (!vt || vt > 63 || !visible(tty, vt)) return 1;
    int fb = open("/dev/fb0", O_RDWR | O_CLOEXEC | O_NOFOLLOW);
    struct fb_con2fbmap map = { .console = vt };
    struct fb_fix_screeninfo f;
    struct fb_var_screeninfo v;
    if (fb < 0 || ioctl(fb, FBIOGET_CON2FBMAP, &map) || map.framebuffer != 0 ||
        ioctl(fb, FBIOGET_FSCREENINFO, &f) || ioctl(fb, FBIOGET_VSCREENINFO, &v)) return 1;
    unsigned bits = v.bits_per_pixel, pixel = bits / 8;
    if (f.type != FB_TYPE_PACKED_PIXELS || f.visual != FB_VISUAL_TRUECOLOR ||
        (bits != 16 && bits != 24 && bits != 32) || !channel(v.red, bits) ||
        !channel(v.green, bits) || !channel(v.blue, bits) ||
        v.xres > 16384 || v.yres > 16384 ||
        ((uint64_t)v.xoffset + v.xres) * pixel > f.line_length ||
        ((uint64_t)v.yoffset + v.yres) * f.line_length > f.smem_len) return 1;
    unsigned cw = v.xres / grid.ws_col, ch = v.yres / grid.ws_row;
    if (!cw || !ch || cw > 64 || ch > 128) return 1;
    if (argc == 1) {
        printf("%u %u %u %u\n", grid.ws_col, grid.ws_row, cw, ch);
        return 0;
    }
    unsigned x = number(argv[1]), y = number(argv[2]);
    unsigned w = number(argv[3]), h = number(argv[4]);
    if (!w || !h || x + w > v.xres || y + h > v.yres || !visible(tty, vt)) return 1;
    const size_t stride = w * pixel;
    const int full = stride == f.line_length;
    uint8_t rgb[16384 * 3], rows[3 * 16384 * 4];
    for (unsigned j = 0; j < h;) {
        if (j % 16 == 0 && !visible(tty, vt)) return 1;
        /* Linux 6.18 drm_fb_helper_memory_range_to_clip can report an
         * empty dirty rectangle for one exact scanline (end % pitch == 0).
         * Write contiguous full rows in pairs, with a final triple for odd
         * heights. Partial rows must never cross the reserved rectangle. */
        const unsigned n = !full ? 1 : h - j == 3 ? 3 : 2;
        if (n > h - j) return 1;
        for (unsigned k = 0; k < n; ++k) {
            if (fread(rgb, 3, w, stdin) != w) return 1;
            for (unsigned i = 0; i < w; ++i) {
                uint32_t p = pack(rgb[i*3], v.red) | pack(rgb[i*3+1], v.green) |
                             pack(rgb[i*3+2], v.blue);
                memcpy(rows + k*stride + i*pixel, &p, pixel);
            }
        }
        off_t pos = (off_t)(v.yoffset + y + j) * f.line_length + (x + v.xoffset) * pixel;
        if (pwrite(fb, rows, n * stride, pos) != (ssize_t)(n * stride)) return 1;
        j += n;
    }
    return 0;
}
