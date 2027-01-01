#include "quickjs.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#include <windows.h>
#define DTV_EXPORT __declspec(dllexport)
static uint64_t monotonic_ms(void) { return GetTickCount64(); }
#else
#include <time.h>
#define DTV_EXPORT __attribute__((visibility("default"), used))
static uint64_t monotonic_ms(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (uint64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}
#endif

static int expired(JSRuntime *runtime, void *opaque) {
    (void)runtime;
    return monotonic_ms() >= *(const uint64_t *)opaque;
}

DTV_EXPORT char *dtv_hiker_eval(const char *source, size_t length) {
    if (!source || length > 64 * 1024 * 1024) return NULL;
    JSRuntime *runtime = JS_NewRuntime();
    if (!runtime) return NULL;
    uint64_t deadline = monotonic_ms() + (length > 256 * 1024 ? 3000 : 1500);
    JS_SetMemoryLimit(runtime, (length > 4 * 1024 * 1024 ? 256 : 64) * 1024 * 1024);
    /* Keep well under the small thread stacks on TV boxes:
       exceeding the native stack segfaults instead of throwing
       a catchable JS stack-overflow. */
    JS_SetMaxStackSize(runtime, 192 * 1024);
    JS_SetCanBlock(runtime, false);
    JS_SetInterruptHandler(runtime, expired, &deadline);
    JSContext *context = JS_NewContext(runtime);
    char *copy = NULL;
    if (context) {
        JSValue value = JS_Eval(context, source, length, "hiker.js", JS_EVAL_TYPE_GLOBAL);
        if (JS_IsPromise(value)) {
            JSContext *job_context;
            while (JS_PromiseState(context, value) == JS_PROMISE_PENDING &&
                   monotonic_ms() < deadline && JS_ExecutePendingJob(runtime, &job_context) > 0) {}
            if (JS_PromiseState(context, value) == JS_PROMISE_FULFILLED) {
                JSValue result = JS_PromiseResult(context, value);
                JS_FreeValue(context, value);
                value = result;
            }
        }
        if (JS_IsString(value)) {
            size_t size;
            const char *data = JS_ToCStringLen(context, &size, value);
            if (data) {
                if (size <= (length > 8 * 1024 * 1024 ? 48 : 8) * 1024 * 1024) {
                    copy = malloc(size + 1);
                    if (copy) memcpy(copy, data, size + 1);
                }
                JS_FreeCString(context, data);
            }
        }
        JS_FreeValue(context, value);
        JS_FreeContext(context);
    }
    JS_FreeRuntime(runtime);
    return copy;
}

DTV_EXPORT void dtv_hiker_free(char *value) { free(value); }
