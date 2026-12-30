#ifndef NYX_QJS_BRIDGE_H
#define NYX_QJS_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define NYX_QJS_EXPORT __declspec(dllexport)
#else
#define NYX_QJS_EXPORT __attribute__((visibility("default")))
#endif

typedef struct NyxQjsRuntime NyxQjsRuntime;

/* Creates a sandboxed QuickJS-NG runtime + context with memory and wall-clock limits.
 * timeout_ms == 0 disables the wall-clock interrupt deadline. */
NYX_QJS_EXPORT NyxQjsRuntime *nyx_qjs_create(size_t memory_limit_bytes, uint64_t timeout_ms);

/* Registers an in-memory ESM source module for static/dynamic import resolution.
 * Replaces any existing module with the same normalized path.
 * Returns 0 on success, -1 on error. */
NYX_QJS_EXPORT int nyx_qjs_register_module(
    NyxQjsRuntime *handle,
    const char *path,
    const char *source,
    size_t source_len);

/* Evaluates JS code (script when is_module == 0, ESM when is_module != 0).
 * Returns a heap-allocated UTF-8 string (result or error message) that MUST be
 * freed with nyx_qjs_free_string(). Sets *out_is_error to 1 on exception/timeout. */
NYX_QJS_EXPORT char *nyx_qjs_eval(
    NyxQjsRuntime *handle,
    const char *code,
    size_t code_len,
    const char *filename,
    int is_module,
    int *out_is_error);

/* Drains QuickJS microtask/Promise jobs up to max_jobs (<= 0 means default 4096).
 * Returns:
 *   >= 0 : number of jobs executed (0 means no pending jobs remained)
 *   -1   : an unhandled exception or interrupt occurred (*out_error set if non-NULL) */
NYX_QJS_EXPORT int nyx_qjs_execute_pending_jobs(
    NyxQjsRuntime *handle,
    int max_jobs,
    char **out_error);

/* Pops the oldest queued async host invocation created by JS __nyx_host_invoke(op, jsonArgs).
 * Returns 1 if an invocation was popped (caller must free *out_op and *out_args_json
 * with nyx_qjs_free_string), 0 if queue is empty, -1 on invalid arguments. */
NYX_QJS_EXPORT int nyx_qjs_poll_host_call(
    NyxQjsRuntime *handle,
    int64_t *out_id,
    char **out_op,
    char **out_args_json);

/* Resolves the JS Promise associated with request_id.
 * If result_json is NULL or empty, resolves with undefined; otherwise parses as JSON.
 * Returns 0 on success, -1 if request_id not found or JSON parse failed. */
NYX_QJS_EXPORT int nyx_qjs_resolve_host_call(
    NyxQjsRuntime *handle,
    int64_t request_id,
    const char *result_json);

/* Rejects the JS Promise associated with request_id with an Error whose .code = error_code.
 * Returns 0 on success, -1 if request_id not found. */
NYX_QJS_EXPORT int nyx_qjs_reject_host_call(
    NyxQjsRuntime *handle,
    int64_t request_id,
    const char *error_code,
    const char *error_message);

/* Delivers a JSON event object to globalThis.__nyxReceive(event) if defined.
 * Returns 0 on success, -1 on error (*out_error set if non-NULL). */
NYX_QJS_EXPORT int nyx_qjs_dispatch_event(
    NyxQjsRuntime *handle,
    const char *event_json,
    char **out_error);

/* Thread-safe cancellation signal observed by the QuickJS interrupt handler. */
NYX_QJS_EXPORT void nyx_qjs_request_cancel(NyxQjsRuntime *handle);

/* Destroys the context, runtime, module table, and all pending promises/queues. */
NYX_QJS_EXPORT void nyx_qjs_destroy(NyxQjsRuntime *handle);

/* Allocator helpers for FFI callers without external malloc/free bindings. */
NYX_QJS_EXPORT void *nyx_qjs_alloc(size_t size);
NYX_QJS_EXPORT void nyx_qjs_free(void *ptr);
NYX_QJS_EXPORT void nyx_qjs_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif /* NYX_QJS_BRIDGE_H */
