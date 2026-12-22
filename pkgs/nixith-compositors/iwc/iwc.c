#define WLR_USE_UNSTABLE
#include <wlr/types/wlr_scene.h>

void iwc_copy_color(struct wlr_scene_buffer *dst, const struct wlr_scene_buffer *src) {
    wlr_scene_buffer_set_transfer_function(dst, src->transfer_function);
    wlr_scene_buffer_set_primaries(dst, src->primaries);
    wlr_scene_buffer_set_color_encoding(dst, src->color_encoding);
    wlr_scene_buffer_set_color_range(dst, src->color_range);
}

int iwc_buffer_width(const struct wlr_scene_buffer *buffer) {
    return buffer->WLR_PRIVATE.buffer_width;
}

int iwc_buffer_height(const struct wlr_scene_buffer *buffer) {
    return buffer->WLR_PRIVATE.buffer_height;
}
