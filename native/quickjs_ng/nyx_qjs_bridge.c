#include "nyx_qjs_bridge.h"

#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "quickjs.h"

#define NYX_QJS_MAX_STACK_BYTES (1024 * 1024)
#define NYX_QJS_DEFAULT_MAX_JOBS 4096

typedef struct NyxQjsModuleEntry {
    char *path;
    char *source;
    size_t source_len;
    struct NyxQjsModuleEntry *next;
} NyxQjsModuleEntry;

typedef struct NyxQjsHostCallNode {
    int64_t id;
    char *op;
    char *args_json;
    struct NyxQjsHostCallNode *next;
} NyxQjsHostCallNode;

typedef struct NyxQjsPendingPromise {
    int64_t id;
    JSValue resolve;
    JSValue reject;
    struct NyxQjsPendingPromise *next;
} NyxQjsPendingPromise;

struct NyxQjsRuntime {
    JSRuntime *rt;
    JSContext *ctx;
    uint64_t timeout_ms;
    uint64_t deadline_ns;
    atomic_int cancel_requested;
    int64_t next_call_id;

    NyxQjsModuleEntry *modules;

    NyxQjsHostCallNode *call_head;
    NyxQjsHostCallNode *call_tail;

    NyxQjsPendingPromise *promises;
};

static uint64_t nyx_now_ns(void) {
    struct timespec ts;
#if defined(CLOCK_MONOTONIC)
    clock_gettime(CLOCK_MONOTONIC, &ts);
#else
    timespec_get(&ts, TIME_UTC);
#endif
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static char *nyx_strdup_len(const char *src, size_t len) {
    char *copy = (char *)malloc(len + 1);
    if (!copy) return NULL;
    if (len > 0) memcpy(copy, src, len);
    copy[len] = '\0';
    return copy;
}

static char *nyx_strdup(const char *src) {
    if (!src) return NULL;
    return nyx_strdup_len(src, strlen(src));
}

static inline void nyx_refresh_stack(NyxQjsRuntime *h) {
    if (h && h->rt) {
        JS_UpdateStackTop(h->rt);
    }
}

static void nyx_arm_deadline(NyxQjsRuntime *h) {
    if (h->timeout_ms > 0) {
        h->deadline_ns = nyx_now_ns() + h->timeout_ms * 1000000ULL;
    } else {
        h->deadline_ns = 0;
    }
}

static void nyx_clear_deadline(NyxQjsRuntime *h) {
    h->deadline_ns = 0;
}

static int nyx_interrupt_handler(JSContext *ctx, void *opaque) {
    (void)ctx;
    NyxQjsRuntime *h = (NyxQjsRuntime *)opaque;
    if (!h) return 0;
    if (atomic_load_explicit(&h->cancel_requested, memory_order_relaxed) != 0) {
        return 1;
    }
    if (h->deadline_ns != 0 && nyx_now_ns() >= h->deadline_ns) {
        return 1;
    }
    return 0;
}

static char *nyx_format_exception(JSContext *ctx) {
    JSValue exc = JS_GetException(ctx);
    const char *msg = JS_ToCString(ctx, exc);
    const char *stack_str = NULL;
    JSValue stack_val = JS_UNDEFINED;

    if (JS_IsObject(exc)) {
        stack_val = JS_GetPropertyStr(ctx, exc, "stack");
        if (!JS_IsUndefined(stack_val) && !JS_IsNull(stack_val)) {
            stack_str = JS_ToCString(ctx, stack_val);
        }
    }

    size_t msg_len = msg ? strlen(msg) : 0;
    size_t stack_len = stack_str ? strlen(stack_str) : 0;
    size_t total = (msg ? msg_len : 18) + (stack_str ? stack_len + 1 : 0) + 1;
    char *out = (char *)malloc(total);
    if (out) {
        if (msg && stack_str) {
            snprintf(out, total, "%s\n%s", msg, stack_str);
        } else if (msg) {
            memcpy(out, msg, msg_len + 1);
        } else {
            memcpy(out, "Unknown JS exception", 21);
        }
    }

    if (stack_str) JS_FreeCString(ctx, stack_str);
    JS_FreeValue(ctx, stack_val);
    if (msg) JS_FreeCString(ctx, msg);
    JS_FreeValue(ctx, exc);
    return out;
}

/* Normalizes POSIX-like virtual module paths (resolving ./ and ../ segments). */
static char *nyx_normalize_virtual_path(JSContext *ctx, const char *base_name, const char *name) {
    size_t base_dir_len = 0;
    bool is_relative = (name[0] == '.' && (name[1] == '/' || (name[1] == '.' && name[2] == '/')));

    if (is_relative && base_name && base_name[0] != '\0') {
        const char *slash = strrchr(base_name, '/');
        if (slash) {
            base_dir_len = (size_t)(slash - base_name + 1);
        }
    }

    size_t name_len = strlen(name);
    size_t raw_len = base_dir_len + name_len;
    char *raw = (char *)malloc(raw_len + 1);
    if (!raw) return NULL;
    if (base_dir_len > 0) memcpy(raw, base_name, base_dir_len);
    memcpy(raw + base_dir_len, name, name_len + 1);

    /* Split and collapse segments */
    const char **segments = (const char **)malloc((raw_len + 2) * sizeof(char *));
    if (!segments) {
        free(raw);
        return NULL;
    }
    size_t seg_count = 0;
    bool leading_slash = (raw[0] == '/');

    char *p = raw;
    while (*p) {
        while (*p == '/') p++;
        if (!*p) break;
        char *start = p;
        while (*p && *p != '/') p++;
        if (*p) *p++ = '\0';

        if (strcmp(start, ".") == 0) {
            continue;
        } else if (strcmp(start, "..") == 0) {
            if (seg_count > 0) seg_count--;
        } else {
            segments[seg_count++] = start;
        }
    }

    size_t out_len = leading_slash ? 1 : 0;
    for (size_t i = 0; i < seg_count; i++) {
        out_len += strlen(segments[i]) + (i + 1 < seg_count ? 1 : 0);
    }

    char *result = (char *)js_malloc(ctx, out_len + 1);
    if (result) {
        char *dst = result;
        if (leading_slash) *dst++ = '/';
        for (size_t i = 0; i < seg_count; i++) {
            size_t slen = strlen(segments[i]);
            memcpy(dst, segments[i], slen);
            dst += slen;
            if (i + 1 < seg_count) *dst++ = '/';
        }
        *dst = '\0';
    }

    free(segments);
    free(raw);
    return result;
}

static char *nyx_module_normalize(
    JSContext *ctx,
    const char *module_base_name,
    const char *module_name,
    void *opaque) {
    (void)opaque;
    return nyx_normalize_virtual_path(ctx, module_base_name, module_name);
}

static JSModuleDef *nyx_module_loader(
    JSContext *ctx,
    const char *module_name,
    void *opaque) {
    NyxQjsRuntime *h = (NyxQjsRuntime *)opaque;
    if (!h || !module_name) {
        JS_ThrowReferenceError(ctx, "invalid module request");
        return NULL;
    }

    NyxQjsModuleEntry *entry = h->modules;
    while (entry) {
        if (strcmp(entry->path, module_name) == 0) {
            break;
        }
        entry = entry->next;
    }

    if (!entry) {
        JS_ThrowReferenceError(ctx, "module not found: '%s'", module_name);
        return NULL;
    }

    JSValue func_val = JS_Eval(
        ctx,
        entry->source,
        entry->source_len,
        module_name,
        JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(func_val)) {
        JSValue exc = JS_GetException(ctx);
        const char *msg = JS_ToCString(ctx, exc);
        JS_ThrowSyntaxError(
            ctx,
            "module '%s' (len=%zu) failed: %s",
            module_name,
            entry->source_len,
            msg ? msg : "unknown error");
        if (msg) JS_FreeCString(ctx, msg);
        JS_FreeValue(ctx, exc);
        return NULL;
    }

    JSModuleDef *m = (JSModuleDef *)JS_VALUE_GET_PTR(func_val);
    JS_FreeValue(ctx, func_val);
    return m;
}

/* JS global: __nyx_host_invoke(op: string, jsonArgs?: string) -> Promise<any> */
static JSValue nyx_js_host_invoke(
    JSContext *ctx,
    JSValueConst this_val,
    int argc,
    JSValueConst *argv) {
    (void)this_val;
    NyxQjsRuntime *h = (NyxQjsRuntime *)JS_GetContextOpaque(ctx);
    if (!h) {
        return JS_ThrowInternalError(ctx, "runtime_unavailable");
    }
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "__nyx_host_invoke requires operation string");
    }

    const char *op = JS_ToCString(ctx, argv[0]);
    if (!op) return JS_EXCEPTION;

    const char *args = "{}";
    const char *args_owned = NULL;
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        if (JS_IsString(argv[1])) {
            args_owned = JS_ToCString(ctx, argv[1]);
            if (!args_owned) {
                JS_FreeCString(ctx, op);
                return JS_EXCEPTION;
            }
            args = args_owned;
        } else {
            JSValue json_val = JS_JSONStringify(ctx, argv[1], JS_UNDEFINED, JS_UNDEFINED);
            if (JS_IsException(json_val)) {
                JS_FreeCString(ctx, op);
                return JS_EXCEPTION;
            }
            args_owned = JS_ToCString(ctx, json_val);
            JS_FreeValue(ctx, json_val);
            if (!args_owned) {
                JS_FreeCString(ctx, op);
                return JS_EXCEPTION;
            }
            args = args_owned;
        }
    }

    JSValue resolving_funcs[2];
    JSValue promise = JS_NewPromiseCapability(ctx, resolving_funcs);
    if (JS_IsException(promise)) {
        JS_FreeCString(ctx, op);
        if (args_owned) JS_FreeCString(ctx, args_owned);
        return JS_EXCEPTION;
    }

    int64_t call_id = ++h->next_call_id;

    NyxQjsPendingPromise *pending = (NyxQjsPendingPromise *)malloc(sizeof(NyxQjsPendingPromise));
    NyxQjsHostCallNode *node = (NyxQjsHostCallNode *)malloc(sizeof(NyxQjsHostCallNode));
    char *op_copy = nyx_strdup(op);
    char *args_copy = nyx_strdup(args);

    JS_FreeCString(ctx, op);
    if (args_owned) JS_FreeCString(ctx, args_owned);

    if (!pending || !node || !op_copy || !args_copy) {
        free(pending);
        free(node);
        free(op_copy);
        free(args_copy);
        JS_FreeValue(ctx, resolving_funcs[0]);
        JS_FreeValue(ctx, resolving_funcs[1]);
        JS_FreeValue(ctx, promise);
        return JS_ThrowOutOfMemory(ctx);
    }

    pending->id = call_id;
    pending->resolve = resolving_funcs[0];
    pending->reject = resolving_funcs[1];
    pending->next = h->promises;
    h->promises = pending;

    node->id = call_id;
    node->op = op_copy;
    node->args_json = args_copy;
    node->next = NULL;
    if (h->call_tail) {
        h->call_tail->next = node;
        h->call_tail = node;
    } else {
        h->call_head = node;
        h->call_tail = node;
    }

    return promise;
}

static const int8_t nyx_b64_lut[128] = {
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
    52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-1,-1,-1,
    -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
    15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
    -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
    41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1
};

/* Fast native Base64 -> Uint8Array (avoids multi-second JS loop on multi-MB chunks). */
static JSValue nyx_js_b64_to_bytes(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "expected base64 string");
    size_t len = 0;
    const char *src = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!src) return JS_EXCEPTION;

    size_t max_out = (len * 3) / 4 + 4;
    uint8_t *buf = (uint8_t *)malloc(max_out);
    if (!buf) {
        JS_FreeCString(ctx, src);
        return JS_ThrowOutOfMemory(ctx);
    }

    size_t out_pos = 0;
    uint32_t acc = 0;
    int bits = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)src[i];
        if (c == '=' || c == ' ' || c == 9 || c == 13 || c == 10) continue;
        if (c >= 128) {
            free(buf);
            JS_FreeCString(ctx, src);
            return JS_ThrowRangeError(ctx, "InvalidCharacterError: base64");
        }
        int8_t v = nyx_b64_lut[c];
        if (v < 0) {
            free(buf);
            JS_FreeCString(ctx, src);
            return JS_ThrowRangeError(ctx, "InvalidCharacterError: base64");
        }
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            buf[out_pos++] = (uint8_t)((acc >> bits) & 0xff);
        }
    }
    JS_FreeCString(ctx, src);

    JSValue arr = JS_NewUint8ArrayCopy(ctx, buf, out_pos);
    free(buf);
    return arr;
}

static const char nyx_b64_chars[65] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static uint32_t nyx_crc32_table[256];
static int nyx_crc32_table_ready = 0;

static void nyx_init_crc32_table(void) {
    if (nyx_crc32_table_ready) return;
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) {
            c = (c >> 1) ^ ((c & 1u) ? 0xedb88320u : 0u);
        }
        nyx_crc32_table[i] = c;
    }
    nyx_crc32_table_ready = 1;
}

/* Extract raw byte pointer + length from Uint8Array/TypedArray or ArrayBuffer.
 * If *out_ab_to_free is not JS_UNDEFINED, caller must JS_FreeValue(ctx, *out_ab_to_free). */
static int nyx_get_bytes_view(
    JSContext *ctx,
    JSValueConst val,
    const uint8_t **out_ptr,
    size_t *out_len,
    JSValue *out_ab_to_free) {
    *out_ptr = NULL;
    *out_len = 0;
    *out_ab_to_free = JS_UNDEFINED;

    size_t byte_offset = 0, byte_len = 0, bpe = 0;
    JSValue ab = JS_GetTypedArrayBuffer(ctx, val, &byte_offset, &byte_len, &bpe);
    if (!JS_IsException(ab)) {
        size_t ab_len = 0;
        uint8_t *ptr = JS_GetArrayBuffer(ctx, &ab_len, ab);
        if (!ptr && byte_len > 0) {
            JS_FreeValue(ctx, ab);
            return -1;
        }
        *out_ptr = ptr ? (ptr + byte_offset) : NULL;
        *out_len = byte_len;
        *out_ab_to_free = ab;
        return 0;
    }
    JSValue exc = JS_GetException(ctx);
    JS_FreeValue(ctx, exc);

    size_t ab_len = 0;
    uint8_t *ptr = JS_GetArrayBuffer(ctx, &ab_len, val);
    if (!ptr && ab_len > 0) return -1;
    if (!ptr) {
        /* Distinguish non-ArrayBuffer from empty ArrayBuffer */
        if (JS_IsException(JS_GetException(ctx))) return -1;
    }
    *out_ptr = ptr;
    *out_len = ab_len;
    return 0;
}

static int nyx_validate_utf8(const uint8_t *s, size_t len) {
    size_t i = 0;
    while (i < len) {
        uint8_t b0 = s[i];
        if (b0 < 0x80) {
            i += 1;
        } else if ((b0 & 0xe0) == 0xc0) {
            if (i + 1 >= len) return 0;
            uint8_t b1 = s[i + 1];
            if ((b1 & 0xc0) != 0x80) return 0;
            uint32_t cp = ((uint32_t)(b0 & 0x1f) << 6) | (uint32_t)(b1 & 0x3f);
            if (cp < 0x80) return 0;
            i += 2;
        } else if ((b0 & 0xf0) == 0xe0) {
            if (i + 2 >= len) return 0;
            uint8_t b1 = s[i + 1];
            uint8_t b2 = s[i + 2];
            if ((b1 & 0xc0) != 0x80 || (b2 & 0xc0) != 0x80) return 0;
            uint32_t cp = ((uint32_t)(b0 & 0x0f) << 12) |
                          ((uint32_t)(b1 & 0x3f) << 6) |
                          (uint32_t)(b2 & 0x3f);
            if (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff)) return 0;
            i += 3;
        } else if ((b0 & 0xf8) == 0xf0) {
            if (i + 3 >= len) return 0;
            uint8_t b1 = s[i + 1];
            uint8_t b2 = s[i + 2];
            uint8_t b3 = s[i + 3];
            if ((b1 & 0xc0) != 0x80 || (b2 & 0xc0) != 0x80 || (b3 & 0xc0) != 0x80) return 0;
            uint32_t cp = ((uint32_t)(b0 & 0x07) << 18) |
                          ((uint32_t)(b1 & 0x3f) << 12) |
                          ((uint32_t)(b2 & 0x3f) << 6) |
                          (uint32_t)(b3 & 0x3f);
            if (cp < 0x10000 || cp > 0x10ffff) return 0;
            i += 4;
        } else {
            return 0;
        }
    }
    return 1;
}

/* Fast native Uint8Array/ArrayBuffer -> Base64 JS string. */
static JSValue nyx_js_bytes_to_b64(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "expected Uint8Array or ArrayBuffer");
    const uint8_t *ptr = NULL;
    size_t len = 0;
    JSValue ab = JS_UNDEFINED;
    if (nyx_get_bytes_view(ctx, argv[0], &ptr, &len, &ab) != 0) {
        return JS_ThrowTypeError(ctx, "expected Uint8Array or ArrayBuffer");
    }
    if (len == 0) {
        if (!JS_IsUndefined(ab)) JS_FreeValue(ctx, ab);
        return JS_NewStringLen(ctx, "", 0);
    }
    size_t out_len = ((len + 2) / 3) * 4;
    char *out = (char *)malloc(out_len);
    if (!out) {
        if (!JS_IsUndefined(ab)) JS_FreeValue(ctx, ab);
        return JS_ThrowOutOfMemory(ctx);
    }
    size_t i = 0, j = 0;
    while (i + 3 <= len) {
        uint32_t n = ((uint32_t)ptr[i] << 16) | ((uint32_t)ptr[i + 1] << 8) | (uint32_t)ptr[i + 2];
        out[j++] = nyx_b64_chars[(n >> 18) & 63];
        out[j++] = nyx_b64_chars[(n >> 12) & 63];
        out[j++] = nyx_b64_chars[(n >> 6) & 63];
        out[j++] = nyx_b64_chars[n & 63];
        i += 3;
    }
    if (i < len) {
        uint32_t n = (uint32_t)ptr[i] << 16;
        if (i + 1 < len) n |= (uint32_t)ptr[i + 1] << 8;
        out[j++] = nyx_b64_chars[(n >> 18) & 63];
        out[j++] = nyx_b64_chars[(n >> 12) & 63];
        out[j++] = (i + 1 < len) ? nyx_b64_chars[(n >> 6) & 63] : '=';
        out[j++] = '=';
    }
    if (!JS_IsUndefined(ab)) JS_FreeValue(ctx, ab);
    JSValue res = JS_NewStringLen(ctx, out, out_len);
    free(out);
    return res;
}

/* Fast native UTF-8 Uint8Array -> JS string (optional 2nd arg: fatal boolean). */
static JSValue nyx_js_utf8_decode(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    if (argc < 1) return JS_NewStringLen(ctx, "", 0);
    int fatal = (argc >= 2) ? JS_ToBool(ctx, argv[1]) : 0;
    if (fatal < 0) return JS_EXCEPTION;

    const uint8_t *ptr = NULL;
    size_t len = 0;
    JSValue ab = JS_UNDEFINED;
    if (nyx_get_bytes_view(ctx, argv[0], &ptr, &len, &ab) != 0) {
        return JS_ThrowTypeError(ctx, "expected Uint8Array or ArrayBuffer");
    }
    if (fatal && len > 0 && !nyx_validate_utf8(ptr, len)) {
        if (!JS_IsUndefined(ab)) JS_FreeValue(ctx, ab);
        return JS_ThrowTypeError(ctx, "Invalid UTF-8 sequence");
    }
    JSValue res = (ptr && len > 0) ? JS_NewStringLen(ctx, (const char *)ptr, len) : JS_NewStringLen(ctx, "", 0);
    if (!JS_IsUndefined(ab)) JS_FreeValue(ctx, ab);
    return res;
}

/* Fast native JS string -> UTF-8 Uint8Array. */
static JSValue nyx_js_utf8_encode(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    if (argc < 1) return JS_NewUint8ArrayCopy(ctx, (const uint8_t *)"", 0);
    size_t len = 0;
    const char *str = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!str) return JS_EXCEPTION;
    JSValue arr = JS_NewUint8ArrayCopy(ctx, (const uint8_t *)str, len);
    JS_FreeCString(ctx, str);
    return arr;
}

/* Fast native IEEE 802.3 CRC-32 for Uint8Array/ArrayBuffer. */
static JSValue nyx_js_crc32(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "expected Uint8Array or ArrayBuffer");
    nyx_init_crc32_table();
    const uint8_t *ptr = NULL;
    size_t len = 0;
    JSValue ab = JS_UNDEFINED;
    if (nyx_get_bytes_view(ctx, argv[0], &ptr, &len, &ab) != 0) {
        return JS_ThrowTypeError(ctx, "expected Uint8Array or ArrayBuffer");
    }
    uint32_t crc = 0xffffffffu;
    for (size_t i = 0; i < len; i++) {
        crc = (crc >> 8) ^ nyx_crc32_table[(crc ^ ptr[i]) & 0xffu];
    }
    if (!JS_IsUndefined(ab)) JS_FreeValue(ctx, ab);
    return JS_NewUint32(ctx, crc ^ 0xffffffffu);
}

NYX_QJS_EXPORT NyxQjsRuntime *nyx_qjs_create(size_t memory_limit_bytes, uint64_t timeout_ms) {
    NyxQjsRuntime *h = (NyxQjsRuntime *)calloc(1, sizeof(NyxQjsRuntime));
    if (!h) return NULL;

    h->timeout_ms = timeout_ms;
    atomic_init(&h->cancel_requested, 0);

    h->rt = JS_NewRuntime();
    if (!h->rt) {
        free(h);
        return NULL;
    }

    if (memory_limit_bytes > 0) {
        JS_SetMemoryLimit(h->rt, memory_limit_bytes);
    }
    JS_SetMaxStackSize(h->rt, NYX_QJS_MAX_STACK_BYTES);
    JS_SetInterruptHandler(h->rt, nyx_interrupt_handler, h);
    JS_SetModuleLoaderFunc(h->rt, nyx_module_normalize, nyx_module_loader, h);

    h->ctx = JS_NewContext(h->rt);
    if (!h->ctx) {
        JS_FreeRuntime(h->rt);
        free(h);
        return NULL;
    }

    JS_SetContextOpaque(h->ctx, h);

    JSValue global = JS_GetGlobalObject(h->ctx);
    JSValue invoke_fn = JS_NewCFunction(h->ctx, nyx_js_host_invoke, "__nyx_host_invoke", 2);
    JS_SetPropertyStr(h->ctx, global, "__nyx_host_invoke", invoke_fn);
    JS_SetPropertyStr(h->ctx, global, "__nyx_native_b64_to_bytes", JS_NewCFunction(h->ctx, nyx_js_b64_to_bytes, "__nyx_native_b64_to_bytes", 1));
    JS_SetPropertyStr(h->ctx, global, "__nyx_native_bytes_to_b64", JS_NewCFunction(h->ctx, nyx_js_bytes_to_b64, "__nyx_native_bytes_to_b64", 1));
    JS_SetPropertyStr(h->ctx, global, "__nyx_native_utf8_decode", JS_NewCFunction(h->ctx, nyx_js_utf8_decode, "__nyx_native_utf8_decode", 2));
    JS_SetPropertyStr(h->ctx, global, "__nyx_native_utf8_encode", JS_NewCFunction(h->ctx, nyx_js_utf8_encode, "__nyx_native_utf8_encode", 1));
    JS_SetPropertyStr(h->ctx, global, "__nyx_native_crc32", JS_NewCFunction(h->ctx, nyx_js_crc32, "__nyx_native_crc32", 1));
    JS_FreeValue(h->ctx, global);

    return h;
}

NYX_QJS_EXPORT int nyx_qjs_register_module(
    NyxQjsRuntime *handle,
    const char *path,
    const char *source,
    size_t source_len) {
    if (!handle || !path || !source) return -1;

    char *norm = nyx_normalize_virtual_path(handle->ctx, NULL, path);
    if (!norm) return -1;

    NyxQjsModuleEntry *existing = handle->modules;
    while (existing) {
        if (strcmp(existing->path, norm) == 0) {
            char *src_copy = nyx_strdup_len(source, source_len);
            js_free(handle->ctx, norm);
            if (!src_copy) return -1;
            free(existing->source);
            existing->source = src_copy;
            existing->source_len = source_len;
            return 0;
        }
        existing = existing->next;
    }

    NyxQjsModuleEntry *entry = (NyxQjsModuleEntry *)malloc(sizeof(NyxQjsModuleEntry));
    char *path_copy = nyx_strdup(norm);
    char *src_copy = nyx_strdup_len(source, source_len);
    js_free(handle->ctx, norm);

    if (!entry || !path_copy || !src_copy) {
        free(entry);
        free(path_copy);
        free(src_copy);
        return -1;
    }

    entry->path = path_copy;
    entry->source = src_copy;
    entry->source_len = source_len;
    entry->next = handle->modules;
    handle->modules = entry;
    return 0;
}

NYX_QJS_EXPORT char *nyx_qjs_eval(
    NyxQjsRuntime *handle,
    const char *code,
    size_t code_len,
    const char *filename,
    int is_module,
    int *out_is_error) {
    if (out_is_error) *out_is_error = 1;
    if (!handle || !code) return nyx_strdup("invalid_arguments");

    const char *fname = (filename && filename[0] != '\0') ? filename : "<eval>";
    int flags = is_module ? JS_EVAL_TYPE_MODULE : JS_EVAL_TYPE_GLOBAL;

    nyx_refresh_stack(handle);
    nyx_arm_deadline(handle);
    JSValue val = JS_Eval(handle->ctx, code, code_len, fname, flags);
    nyx_clear_deadline(handle);

    if (JS_IsException(val)) {
        if (out_is_error) *out_is_error = 1;
        return nyx_format_exception(handle->ctx);
    }

    if (out_is_error) *out_is_error = 0;

    if (JS_IsUndefined(val)) {
        JS_FreeValue(handle->ctx, val);
        return nyx_strdup("undefined");
    }

    const char *str = JS_ToCString(handle->ctx, val);
    char *result = str ? nyx_strdup(str) : nyx_strdup("");
    if (str) JS_FreeCString(handle->ctx, str);
    JS_FreeValue(handle->ctx, val);
    return result;
}

NYX_QJS_EXPORT int nyx_qjs_execute_pending_jobs(
    NyxQjsRuntime *handle,
    int max_jobs,
    char **out_error) {
    if (out_error) *out_error = NULL;
    if (!handle) return -1;

    int limit = max_jobs > 0 ? max_jobs : NYX_QJS_DEFAULT_MAX_JOBS;
    int executed = 0;

    nyx_refresh_stack(handle);
    nyx_arm_deadline(handle);
    while (executed < limit) {
        JSContext *ctx1 = NULL;
        int status = JS_ExecutePendingJob(handle->rt, &ctx1);
        if (status == 0) {
            break;
        }
        if (status < 0) {
            nyx_clear_deadline(handle);
            if (out_error && ctx1) {
                *out_error = nyx_format_exception(ctx1);
            }
            return -1;
        }
        executed++;
    }
    nyx_clear_deadline(handle);
    return executed;
}

NYX_QJS_EXPORT int nyx_qjs_poll_host_call(
    NyxQjsRuntime *handle,
    int64_t *out_id,
    char **out_op,
    char **out_args_json) {
    if (!handle || !out_id || !out_op || !out_args_json) return -1;
    NyxQjsHostCallNode *node = handle->call_head;
    if (!node) return 0;

    handle->call_head = node->next;
    if (!handle->call_head) handle->call_tail = NULL;

    *out_id = node->id;
    *out_op = node->op;
    *out_args_json = node->args_json;
    free(node);
    return 1;
}

static NyxQjsPendingPromise *nyx_take_promise(NyxQjsRuntime *h, int64_t request_id) {
    NyxQjsPendingPromise **pp = &h->promises;
    while (*pp) {
        if ((*pp)->id == request_id) {
            NyxQjsPendingPromise *found = *pp;
            *pp = found->next;
            found->next = NULL;
            return found;
        }
        pp = &(*pp)->next;
    }
    return NULL;
}

NYX_QJS_EXPORT int nyx_qjs_resolve_host_call(
    NyxQjsRuntime *handle,
    int64_t request_id,
    const char *result_json) {
    if (!handle) return -1;
    NyxQjsPendingPromise *pending = nyx_take_promise(handle, request_id);
    if (!pending) return -1;

    nyx_refresh_stack(handle);
    nyx_arm_deadline(handle);
    JSValue arg = JS_UNDEFINED;
    if (result_json && result_json[0] != '\0') {
        arg = JS_ParseJSON(handle->ctx, result_json, strlen(result_json), "<host-reply>");
        if (JS_IsException(arg)) {
            JSValue exc = JS_GetException(handle->ctx);
            JSValue call_res = JS_Call(handle->ctx, pending->reject, JS_UNDEFINED, 1, &exc);
            nyx_clear_deadline(handle);
            JS_FreeValue(handle->ctx, call_res);
            JS_FreeValue(handle->ctx, exc);
            JS_FreeValue(handle->ctx, pending->resolve);
            JS_FreeValue(handle->ctx, pending->reject);
            free(pending);
            return -1;
        }
    }

    JSValue call_res = JS_Call(handle->ctx, pending->resolve, JS_UNDEFINED, 1, &arg);
    nyx_clear_deadline(handle);
    JS_FreeValue(handle->ctx, call_res);
    JS_FreeValue(handle->ctx, arg);
    JS_FreeValue(handle->ctx, pending->resolve);
    JS_FreeValue(handle->ctx, pending->reject);
    free(pending);
    return 0;
}

NYX_QJS_EXPORT int nyx_qjs_reject_host_call(
    NyxQjsRuntime *handle,
    int64_t request_id,
    const char *error_code,
    const char *error_message) {
    if (!handle) return -1;
    NyxQjsPendingPromise *pending = nyx_take_promise(handle, request_id);
    if (!pending) return -1;

    const char *code = (error_code && error_code[0] != '\0') ? error_code : "host_error";
    const char *msg = (error_message && error_message[0] != '\0') ? error_message : code;

    JSValue err = JS_NewError(handle->ctx);
    JS_SetPropertyStr(handle->ctx, err, "message", JS_NewString(handle->ctx, msg));
    JS_SetPropertyStr(handle->ctx, err, "code", JS_NewString(handle->ctx, code));

    nyx_refresh_stack(handle);
    nyx_arm_deadline(handle);
    JSValue call_res = JS_Call(handle->ctx, pending->reject, JS_UNDEFINED, 1, &err);
    nyx_clear_deadline(handle);
    JS_FreeValue(handle->ctx, call_res);
    JS_FreeValue(handle->ctx, err);
    JS_FreeValue(handle->ctx, pending->resolve);
    JS_FreeValue(handle->ctx, pending->reject);
    free(pending);
    return 0;
}

NYX_QJS_EXPORT int nyx_qjs_dispatch_event(
    NyxQjsRuntime *handle,
    const char *event_json,
    char **out_error) {
    if (out_error) *out_error = NULL;
    if (!handle || !event_json) return -1;

    nyx_refresh_stack(handle);
    JSValue global = JS_GetGlobalObject(handle->ctx);
    JSValue receiver = JS_GetPropertyStr(handle->ctx, global, "__nyxReceive");
    JS_FreeValue(handle->ctx, global);

    if (!JS_IsFunction(handle->ctx, receiver)) {
        JS_FreeValue(handle->ctx, receiver);
        return 0;
    }

    JSValue payload = JS_ParseJSON(handle->ctx, event_json, strlen(event_json), "<host-event>");
    if (JS_IsException(payload)) {
        JS_FreeValue(handle->ctx, receiver);
        if (out_error) *out_error = nyx_format_exception(handle->ctx);
        return -1;
    }

    nyx_arm_deadline(handle);
    JSValue res = JS_Call(handle->ctx, receiver, JS_UNDEFINED, 1, &payload);
    nyx_clear_deadline(handle);

    JS_FreeValue(handle->ctx, payload);
    JS_FreeValue(handle->ctx, receiver);

    if (JS_IsException(res)) {
        if (out_error) *out_error = nyx_format_exception(handle->ctx);
        return -1;
    }
    JS_FreeValue(handle->ctx, res);
    return 0;
}

NYX_QJS_EXPORT void nyx_qjs_request_cancel(NyxQjsRuntime *handle) {
    if (!handle) return;
    atomic_store_explicit(&handle->cancel_requested, 1, memory_order_relaxed);
}

NYX_QJS_EXPORT void nyx_qjs_destroy(NyxQjsRuntime *handle) {
    if (!handle) return;
    atomic_store_explicit(&handle->cancel_requested, 1, memory_order_relaxed);

    NyxQjsPendingPromise *p = handle->promises;
    while (p) {
        NyxQjsPendingPromise *next = p->next;
        JS_FreeValue(handle->ctx, p->resolve);
        JS_FreeValue(handle->ctx, p->reject);
        free(p);
        p = next;
    }
    handle->promises = NULL;

    NyxQjsHostCallNode *c = handle->call_head;
    while (c) {
        NyxQjsHostCallNode *next = c->next;
        free(c->op);
        free(c->args_json);
        free(c);
        c = next;
    }
    handle->call_head = NULL;
    handle->call_tail = NULL;

    NyxQjsModuleEntry *m = handle->modules;
    while (m) {
        NyxQjsModuleEntry *next = m->next;
        free(m->path);
        free(m->source);
        free(m);
        m = next;
    }
    handle->modules = NULL;

    if (handle->ctx) {
        JS_FreeContext(handle->ctx);
        handle->ctx = NULL;
    }
    if (handle->rt) {
        JS_FreeRuntime(handle->rt);
        handle->rt = NULL;
    }
    free(handle);
}

NYX_QJS_EXPORT void *nyx_qjs_alloc(size_t size) {
    return malloc(size > 0 ? size : 1);
}

NYX_QJS_EXPORT void nyx_qjs_free(void *ptr) {
    free(ptr);
}

NYX_QJS_EXPORT void nyx_qjs_free_string(char *ptr) {
    free(ptr);
}
