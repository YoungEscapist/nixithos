/* The same software renderer drives the Linux console and the off-screen preview. */
#ifndef NIXITH_SNOW_H
#define NIXITH_SNOW_H

#include <stdint.h>

struct snow;
struct snow *snow_new(unsigned width, unsigned height);
unsigned snow_size(const struct snow *snow);
void snow_draw(const struct snow *snow, unsigned ms, uint8_t *pixels);

/* Slightly cool whites against the same near-black as the boot menu. */
static inline void snow_rgb(unsigned v, uint8_t rgb[3]) {
  rgb[0] = 9 + (242 * v + 127) / 255;
  rgb[1] = 9 + (244 * v + 127) / 255;
  rgb[2] = 11 + (244 * v + 127) / 255;
}

#endif
