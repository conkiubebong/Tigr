#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef int32_t (*sort_fn)(uintptr_t, uintptr_t);
typedef uintptr_t (*address_fn)(void);
typedef int32_t (*check_fn)(int8_t, uint16_t, int16_t, uint8_t, uint32_t, int8_t,
                            int32_t, uint64_t, int8_t, int16_t, uint16_t);

static int check_library(void *lib) {
    sort_fn sort_words = (sort_fn)dlsym(lib, "sort_words");
    void *comparator = dlsym(lib, "compare_words");
    address_fn address_of_comparator = (address_fn)dlsym(lib, "comparator_address");
    void *check_slots = dlsym(lib, "check_slots");
    address_fn address_of_check = (address_fn)dlsym(lib, "slot_callback_address");
    if (!sort_words || !comparator || !address_of_comparator || !check_slots || !address_of_check)
        return 4;
    uintptr_t comparator_entry = address_of_comparator();
    if (!comparator_entry) return 5;
#if defined(__aarch64__)
    if (comparator_entry != (uintptr_t)comparator) return 5;
#endif

    int32_t values[] = {INT32_MAX, 0, -12, INT32_MIN, -12, 8};
    if (sort_words((uintptr_t)values, sizeof(values) / sizeof(values[0])) != 0) return 6;
    const int32_t expected[] = {INT32_MIN, -12, -12, 0, 8, INT32_MAX};
    if (memcmp(values, expected, sizeof(values)) != 0) return 7;

    uintptr_t narrow_entry = address_of_check();
    if (!narrow_entry) return 8;
#if defined(__aarch64__)
    if (narrow_entry != (uintptr_t)check_slots) return 8;
#endif
    check_fn check = (check_fn)narrow_entry;
    if (check(INT8_MIN, UINT16_MAX, INT16_MIN, UINT8_MAX, UINT32_MAX, -9, INT32_MIN,
              UINT64_C(1) << 63, -127, -32767, 65534) != -17) return 9;
    if (check(INT8_MIN, UINT16_MAX, INT16_MIN, UINT8_MAX, UINT32_MAX, -9, INT32_MIN,
              UINT64_C(1) << 63, -127, -32767, 0) != 0) return 10;
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2 || sizeof(uintptr_t) != 8) return 2;
    for (int cycle = 0; cycle < 2; ++cycle) {
        void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!lib) {
            fprintf(stderr, "dlopen: %s\n", dlerror());
            return 3;
        }
        int status = check_library(lib);
        if (dlclose(lib) != 0) return 11;
        if (status) {
            fprintf(stderr, "shared callback check failed: %d\n", status);
            return status;
        }
    }
#if defined(__aarch64__)
    puts("ANDROID-ARM64-SHARED-CALLBACK OK qsort, export-addresses, signed-unsigned-stack");
#else
    puts("ANDROID-64BIT-SHARED-CALLBACK OK qsort, signed-unsigned-stack");
#endif
    return 0;
}
