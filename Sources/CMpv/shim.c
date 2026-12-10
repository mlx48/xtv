#include "shim.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

static void *gl_handle = NULL;

static void *get_proc_address(void *fn_ctx, const char *name) {
    (void)fn_ctx;
    if (!gl_handle) {
        gl_handle = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL",
                           RTLD_LOCAL | RTLD_LAZY);
    }
    return gl_handle ? dlsym(gl_handle, name) : NULL;
}

mpv_render_context *ext_mpv_render_init(mpv_handle *mpv) {
    mpv_opengl_init_params gl_init = { get_proc_address, NULL };
    mpv_render_param params[] = {
        { MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_OPENGL },
        { MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init },
        { 0 }
    };
    mpv_render_context *ctx = NULL;
    if (mpv_render_context_create(&ctx, mpv, params) < 0) return NULL;
    return ctx;
}

int ext_mpv_render(mpv_render_context *ctx, int fbo, int w, int h) {
    mpv_opengl_fbo f = { fbo, w, h, 0 };
    int flip = 1;
    mpv_render_param params[] = {
        { MPV_RENDER_PARAM_OPENGL_FBO, &f },
        { MPV_RENDER_PARAM_FLIP_Y, &flip },
        { 0 }
    };
    return mpv_render_context_render(ctx, params);
}

// MARK: - mpv_node -> JSON（让 Swift 复用现成的 JSON 解析路径读 track-list 等复杂属性）

typedef struct {
    char *buf;
    size_t len;
    size_t cap;
} sbuf;

static void sb_init(sbuf *b) {
    b->cap = 1024;
    b->len = 0;
    b->buf = malloc(b->cap);
    if (b->buf) b->buf[0] = '\0';
}

static void sb_need(sbuf *b, size_t extra) {
    if (!b->buf) return;
    while (b->len + extra + 1 > b->cap) {
        b->cap *= 2;
        char *n = realloc(b->buf, b->cap);
        if (!n) return;
        b->buf = n;
    }
}

static void sb_puts(sbuf *b, const char *s) {
    size_t n = strlen(s);
    sb_need(b, n);
    if (!b->buf) return;
    memcpy(b->buf + b->len, s, n);
    b->len += n;
    b->buf[b->len] = '\0';
}

static void sb_putc(sbuf *b, char c) {
    sb_need(b, 1);
    if (!b->buf) return;
    b->buf[b->len++] = c;
    b->buf[b->len] = '\0';
}

static void sb_json_string(sbuf *b, const char *s) {
    sb_putc(b, '"');
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        switch (*p) {
            case '"': sb_puts(b, "\\\""); break;
            case '\\': sb_puts(b, "\\\\"); break;
            case '\n': sb_puts(b, "\\n"); break;
            case '\r': sb_puts(b, "\\r"); break;
            case '\t': sb_puts(b, "\\t"); break;
            default:
                if (*p < 0x20) {
                    char tmp[8];
                    snprintf(tmp, sizeof(tmp), "\\u%04x", *p);
                    sb_puts(b, tmp);
                } else {
                    sb_putc(b, (char)*p);
                }
        }
    }
    sb_putc(b, '"');
}

static void node_json(sbuf *b, const mpv_node *n) {
    char tmp[64];
    switch (n->format) {
        case MPV_FORMAT_NONE:
            sb_puts(b, "null");
            break;
        case MPV_FORMAT_STRING:
            sb_json_string(b, n->u.string ? n->u.string : "");
            break;
        case MPV_FORMAT_FLAG:
            sb_puts(b, n->u.flag ? "true" : "false");
            break;
        case MPV_FORMAT_INT64:
            snprintf(tmp, sizeof(tmp), "%lld", (long long)n->u.int64);
            sb_puts(b, tmp);
            break;
        case MPV_FORMAT_DOUBLE:
            snprintf(tmp, sizeof(tmp), "%.17g", n->u.double_);
            sb_puts(b, tmp);
            break;
        case MPV_FORMAT_NODE_ARRAY: {
            sb_putc(b, '[');
            for (int i = 0; i < n->u.list->num; i++) {
                if (i) sb_putc(b, ',');
                node_json(b, &n->u.list->values[i]);
            }
            sb_putc(b, ']');
            break;
        }
        case MPV_FORMAT_NODE_MAP: {
            sb_putc(b, '{');
            for (int i = 0; i < n->u.list->num; i++) {
                if (i) sb_putc(b, ',');
                sb_json_string(b, n->u.list->keys[i]);
                sb_putc(b, ':');
                node_json(b, &n->u.list->values[i]);
            }
            sb_putc(b, '}');
            break;
        }
        default:
            sb_puts(b, "null");
            break;
    }
}

char *ext_mpv_get_json(mpv_handle *h, const char *name) {
    mpv_node node;
    if (mpv_get_property(h, name, MPV_FORMAT_NODE, &node) < 0) return NULL;
    sbuf b;
    sb_init(&b);
    if (!b.buf) return NULL;
    node_json(&b, &node);
    mpv_free_node_contents(&node);
    return b.buf;
}

void ext_mpv_free_json(char *s) {
    free(s);
}