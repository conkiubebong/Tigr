#include <dlfcn.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef int32_t tigr_c_int;

typedef tigr_c_int (*sum_six_fn)(tigr_c_int, tigr_c_int, tigr_c_int,
                                tigr_c_int, tigr_c_int, tigr_c_int);
typedef int32_t (*checked_add32_fn)(int32_t, int32_t);
typedef int8_t (*adjust_fn)(int8_t);
typedef int16_t (*adjust16_fn)(int16_t);
typedef int32_t (*check_u32_fn)(uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);

int main(int argc, char **argv) {
    if (argc < 2 || argc > 3) return 2;
    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return 3;
    }
    dlerror();
    sum_six_fn sum_six = (sum_six_fn)dlsym(handle, "sum_six");
    checked_add32_fn checked_add32 = (checked_add32_fn)dlsym(handle, "checked_add32");
    adjust_fn adjust = (adjust_fn)dlsym(handle, "adjust");
    adjust16_fn adjust16 = (adjust16_fn)dlsym(handle, "adjust16");
    check_u32_fn check_u32 = (check_u32_fn)dlsym(handle, "check_u32_slots");
    const char *error = dlerror();
    if (error != NULL || sum_six == NULL || checked_add32 == NULL || adjust == NULL ||
        adjust16 == NULL || check_u32 == NULL) {
        fprintf(stderr, "dlsym: %s\n", error == NULL ? "missing symbol" : error);
        dlclose(handle);
        return 4;
    }
    if (argc == 3) {
        // Run each fatal range check in its own invocation.
        if (strcmp(argv[2], "i8-overflow") == 0) {
            fprintf(stderr, "adjust(126) returned %d instead of trapping\n", adjust(126));
        } else if (strcmp(argv[2], "i16-overflow") == 0) {
            fprintf(stderr, "adjust16(32766) returned %d instead of trapping\n", adjust16(32766));
        } else if (strcmp(argv[2], "i32-overflow-positive") == 0) {
            fprintf(stderr, "checked_add32(INT32_MAX, 1) returned %" PRId32 " instead of trapping\n",
                    checked_add32(INT32_MAX, 1));
        } else if (strcmp(argv[2], "i32-overflow-negative") == 0) {
            fprintf(stderr, "checked_add32(INT32_MIN, -1) returned %" PRId32 " instead of trapping\n",
                    checked_add32(INT32_MIN, -1));
        } else {
            return 2;
        }
        return 5;
    }
    tigr_c_int sum = sum_six(1, 2, 3, 4, 5, 6);
    int adjusted = adjust(40);
    int low8 = adjust(INT8_MIN);
    int high8 = adjust(INT8_MAX - 2);
    int low16 = adjust16(INT16_MIN);
    int high16 = adjust16(INT16_MAX - 2);
    if (sum != 21 || adjusted != 42 || low8 != INT8_MIN + 2 || high8 != INT8_MAX ||
        low16 != INT16_MIN + 2 || high16 != INT16_MAX) {
        fprintf(stderr, "callback result mismatch: sum=%lld adjust=%d i8=%d/%d i16=%d/%d\n",
                (long long)sum, adjusted, low8, high8, low16, high16);
        dlclose(handle);
        return 5;
    }
    if (check_u32(UINT32_MAX, 0x80000000u, 0xfedcba98u, 0x87654321u, 0xfffffffeu, 0x80000001u) != 1) {
        fputs("callback did not preserve all six unsigned 32-bit arguments\n", stderr);
        dlclose(handle);
        return 7;
    }
    if (checked_add32(-17, 9) != -8 || checked_add32(INT32_MIN, 0) != INT32_MIN ||
        checked_add32(INT32_MAX, 0) != INT32_MAX || checked_add32(INT32_MIN, INT32_MAX) != -1) {
        fputs("checked i32 addition mismatch\n", stderr);
        dlclose(handle);
        return 8;
    }
    typedef int32_t (*packed_writeback_fn)(int32_t);
    packed_writeback_fn packed_writeback = (packed_writeback_fn)dlsym(handle, "packed_writeback");
    if (!packed_writeback) {
        fprintf(stderr, "dlsym packed_writeback: %s\n", dlerror());
        dlclose(handle);
        return 9;
    }
    for (int32_t i = 0; i < 10000; ++i) {
        if (packed_writeback(i % 256) != 1) {
            fprintf(stderr, "packed byte writeback failed at iteration %" PRId32 "\n", i);
            dlclose(handle);
            return 9;
        }
    }
    puts("ANDROID-PACKED-WRITEBACK OK");
    if (dlclose(handle) != 0) return 6;
    puts("ANDROID-I32-CHECKED-ADD OK");
    puts("ANDROID-U32-SLOTS OK");
    printf("ANDROID-SIGNED-ENDPOINTS OK i8=%d,%d i16=%d,%d\n", low8, high8, low16, high16);
    puts("ANDROID-SHARED-DLOPEN OK sum_six=21 adjust=42");
    return 0;
}
