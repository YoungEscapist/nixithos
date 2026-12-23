/* A quadrant of branding/nixithos.png, folded over both axes. Coordinates
 * are in logo space. The last two columns put the ends of each stroke on
 * the same monotonic clock, so a slow machine can skip frames. */
#include "snow.h"

#include <math.h>
#include <stdlib.h>

struct stroke {
  int x0, y0, x1, y1;
  unsigned start, end;
};

static const struct stroke lines[] = {
  /* Central hexagon, then the two forks above and below it. */
  {  0, 65,  38, 65,    0,  135 },
  { 38, 65,  76,  0,  135,  395 },
  {  0, 65,   0, 95,  260,  395 },
  {  0, 95,  79,201,  395,  930 },
  { 79,201, 130,201,  930, 1160 },
  /* The two chevrons and the four short horizontal boughs. */
  { 83, 80, 134,  0,  425,  790 },
  { 83, 80, 117,131,  425,  705 },
  {117,131, 189,131,  705, 1020 },
  /* Interrupted rays ending in four points of light. */
  {134,  0, 210,  0,  790, 1130 },
  {228,  0, 263,  0, 1190, 1380 },
  {  0,151,   0,231,  810, 1150 },
  {  0,246,   0,273, 1210, 1390 },
  {283,  0, 283,  0, 1480, 1480 },
  {  0,294,   0,294, 1480, 1480 },
};

enum { END = 1480 };

/* Multiple light sources overlap where the arms meet. Keeping the
 * brightest one at draw time avoids a hard seam at a moving tip. */
struct light {
  uint16_t at;
  uint8_t intensity;
};

struct sample {
  struct light glow[3];
  uint8_t ink, haze;
};

struct snow {
  unsigned radius;
  struct sample map[];
};

static float clamp(float x) { return x < 0 ? 0 : x > 1 ? 1 : x; }
static float smooth(float x) { x = clamp(x); return x * x * (3 - 2 * x); }

/* Cache line coverage and arrival time at the actual display resolution.
 * Only one quadrant of a small square needs work on subsequent frames. */
struct snow *snow_new(unsigned width, unsigned height) {
  unsigned edge = width < height ? width : height;
  unsigned r = edge * 19 / 100;
  if (r > 600) r = 600;
  if (!r) return NULL;
  struct snow *s = malloc(sizeof(*s) + r * r * sizeof(struct sample));
  if (!s) return NULL;
  s->radius = r;
  float scale = r / 380.f;
  for (unsigned j = 0; j < r; ++j) {
    for (unsigned i = 0; i < r; ++i) {
      float x = (i + .5f) / scale, y = (j + .5f) / scale;
      struct sample *p = &s->map[j*r + i];
      *p = (struct sample){0};
      float nearest[3] = { 3600, 3600, 3600 };
      for (unsigned k = 0; k < sizeof(lines) / sizeof(*lines); ++k) {
        const struct stroke *l = &lines[k];
        float vx = l->x1 - l->x0, vy = l->y1 - l->y0;
        float dx = x - l->x0, dy = y - l->y0;
        float length2 = vx * vx + vy * vy;
        float t = length2 ? clamp((dx * vx + dy * vy) / length2) : 0;
        dx -= t * vx;
        dy -= t * vy;
        float dist2 = dx * dx + dy * dy;
        if (dist2 >= nearest[2]) continue;
        int n = 2;
        while (n && dist2 < nearest[n - 1]) {
          nearest[n] = nearest[n - 1];
          p->glow[n] = p->glow[n - 1];
          --n;
        }
        nearest[n] = dist2;
        p->glow[n].at = l->start + (unsigned)(t * (l->end - l->start));
      }
      for (int n = 0; n < 3 && nearest[n] < 3600; ++n) {
        float dist = sqrtf(nearest[n]);
        float half = fmaxf(2.35f * scale, .72f) * (p->glow[n].at == END ? 1.94f : 1);
        float d = fmaxf(0, dist - half / scale);
        float halo = .6f * expf(-d / 6) + .4f * expf(-d * d / 520);
        p->glow[n].intensity = 255 * halo + .5f;
        if (n == 0) p->ink = 255 * clamp(half + .5f - dist * scale) + .5f;
      }
      float center = clamp(1 - (x * x + y * y) / (365 * 365));
      p->haze = 16 * center * center + .5f;
    }
  }
  return s;
}

unsigned snow_size(const struct snow *s) { return s->radius * 2; }

/* An initial luminous edge settles into a slow outward shimmer. The
 * animation has no minimum run time and does not predict boot progress. */
void snow_draw(const struct snow *s, unsigned ms, uint8_t *pixels) {
  uint8_t line[END + 1], light[END + 1];
  float pulse = smooth((ms - 1400.f) / 650);
  for (int i = 0; i <= END; ++i) {
    float age = (float)ms - i;
    float rise = smooth(age / 180);
    float edge = rise * (1 - smooth((age - 155) / 350));
    float wave = .5f + .5f * cosf((age - 155) * .00185f);
    line[i] = 184 * rise + 32 * edge + 38 * pulse * wave;
    light[i] = 21 * rise + 57 * edge + 12 * pulse * wave;
  }
  unsigned r = s->radius;
  float ambient = smooth(ms / 740.f) * (.8f + .2f * cosf(ms * .00185f - 2.2f));
  for (unsigned y = 0; y < r; ++y) {
    uint8_t *top = pixels + (r - 1 - y) * 2*r;
    uint8_t *bottom = pixels + (r + y) * 2*r;
    for (unsigned x = 0; x < r; ++x) {
      const struct sample *p = &s->map[y*r + x];
      unsigned glow = 0;
      for (int n = 0; n < 3; ++n) {
        unsigned value = p->glow[n].intensity * light[p->glow[n].at];
        if (value > glow) glow = value;
      }
      unsigned v = (p->ink * line[p->glow[0].at] + glow + 127) / 255;
      v += p->haze * ambient;
      if (v > 255) v = 255;
      top[r-1-x] = top[r+x] = bottom[r-1-x] = bottom[r+x] = v;
    }
  }
}
