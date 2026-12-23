/* Check the animation by its clock, independent of the VM's boot speed. */
#include "snow.h"
#include <assert.h>
#include <stdlib.h>

static void check(unsigned width, unsigned height) {
  struct snow *s = snow_new(width, height);
  assert(s);
  unsigned size = snow_size(s);
  assert(size && !(size % 2) && size <= width && size <= height);
  uint8_t *frame = malloc(size * size);
  assert(frame);

  const unsigned times[] = {0, 210, 520, 850, 1130, 1360, 1670};
  unsigned previous = 0;
  for (unsigned i = 0; i < sizeof(times) / sizeof(*times); ++i) {
    snow_draw(s, times[i], frame);
    unsigned bright = 0;
    for (unsigned y = 0; y < size; ++y) {
      for (unsigned x = 0; x < size; ++x) {
        uint8_t value = frame[y * size + x];
        /* The framebuffer writer reuses each row for both halves. */
        assert(value == frame[(size - y - 1) * size + x]);
        assert(value == frame[y * size + size - x - 1]);
        if (!i) assert(!value);
        if (value > 125) ++bright;
      }
    }
    if (i) assert(bright > previous);
    previous = bright;
  }
  free(frame);
  free(s);
}

int main(void) {
  check(640, 480);
  check(2560, 1080);
  check(1081, 1921);
  check(3840, 2160);
}
