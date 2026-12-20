#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef int32_t (*sort_fn)(uint32_t, uint32_t);
typedef int32_t (*compare_fn)(uint32_t, uint32_t);
typedef int32_t (*check_fn)(int8_t, uint16_t, int16_t, uint8_t, uint32_t, int8_t);
typedef uint32_t (*address_fn)(void);

static int check_library(void *lib) {
    sort_fn sort_words = (sort_fn)dlsym(lib, "sort_words");
    compare_fn compare_direct = (compare_fn)dlsym(lib, "compare_direct");
    check_fn exported = (check_fn)dlsym(lib, "check_slots");
    address_fn address = (address_fn)dlsym(lib, "slot_callback_address");
    if (!sort_words || !compare_direct || !exported || !address) return 4;

    int32_t values[] = {INT32_MAX, 0, -12, INT32_MIN, -12, 8};
    uint32_t base = (uint32_t)(uintptr_t)values;
    if (compare_direct(base, base + sizeof(values[0])) != 1) return 5;
    if (sort_words(base, sizeof(values) / sizeof(values[0])) != 0) return 6;
    const int32_t expected[] = {INT32_MIN, -12, -12, 0, 8, INT32_MAX};
    if (memcmp(values, expected, sizeof(values)) != 0) return 7;

    uint32_t callback_address = address();
    if (!callback_address || callback_address != (uint32_t)(uintptr_t)exported) return 8;
    check_fn from_tigr = (check_fn)(uintptr_t)callback_address;
    if (from_tigr(INT8_MIN, UINT16_MAX, INT16_MIN, UINT8_MAX, UINT32_MAX, -9) != -17) return 9;
    if (from_tigr(INT8_MIN, UINT16_MAX, INT16_MIN, UINT8_MAX, UINT32_MAX, 9) != 0) return 10;
    printf("callback data pointer bit31=%u\n", base >> 31);
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2 || sizeof(void *) != 4) return 2;
    for (int cycle = 0; cycle < 2; ++cycle) {
        void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!lib) {
            fprintf(stderr, "dlopen: %s\n", dlerror());
            return 3;
        }
        int status = check_library(lib);
        if (dlclose(lib) != 0) return 11;
        if (status) return status;
    }
    puts("ANDROID-ARMV7-SHARED-CALLBACK OK qsort, direct-call, export-address, signed-unsigned-stack");
    return 0;
}
