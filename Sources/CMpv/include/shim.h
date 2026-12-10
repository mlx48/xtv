#ifndef XTV_MPV_SHIM_H
#define XTV_MPV_SHIM_H

#include <mpv/client.h>
#include <mpv/render.h>
#include <mpv/render_gl.h>

mpv_render_context *ext_mpv_render_init(mpv_handle *mpv);
int ext_mpv_render(mpv_render_context *ctx, int fbo, int w, int h);

// 把任意 mpv 属性按 node 取出并序列化成 JSON；失败返回 NULL。
// 调用方用完必须 ext_mpv_free_json。
char *ext_mpv_get_json(mpv_handle *h, const char *name);
void ext_mpv_free_json(char *s);

#endif
