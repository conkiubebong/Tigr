#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef int32_t (*forward_fn)(uintptr_t, uintptr_t, int32_t, uintptr_t, int32_t);
typedef int32_t (*inverse_fn)(uintptr_t, int32_t, uintptr_t);

static int check_transforms(forward_fn forward, inverse_fn inverse) {
    uint8_t source[7 * 4], prediction[9 * 4], dest[11 * 4];
    int16_t storage[18], *coef = storage + 1;
    for (int delta = -7; delta <= 7; ++delta) {
        memset(source, 3, sizeof(source));
        memset(prediction, 201, sizeof(prediction));
        for (int row = 0; row < 4; ++row) {
            memset(source + 7 * row, 90 + delta, 4);
            memset(prediction + 9 * row, 90, 4);
        }
        for (int i = 0; i < 18; ++i) storage[i] = 12345;
        if (forward((uintptr_t)coef, (uintptr_t)source, 7, (uintptr_t)prediction, 9)) return 10;
        if (storage[0] != 12345 || storage[17] != 12345 || coef[0] != delta * 16) return 11;
        for (int i = 1; i < 16; ++i) if (coef[i] != 0) return 12;
        coef[0] = delta * 64;
        for (int level = 0; level <= 255; level += 85) {
            memset(dest, 99, sizeof(dest));
            for (int row = 0; row < 4; ++row) memset(dest + row * 11, level, 4);
            if (inverse((uintptr_t)dest, 11, (uintptr_t)coef)) return 13;
            int expected = level + delta;
            if (expected < 0) expected = 0;
            if (expected > 255) expected = 255;
            for (int i = 0; i < 44; ++i) if (dest[i] != (i % 11 < 4 ? expected : 99)) return 14;
        }
    }
    return 0;
}
typedef int32_t (*quant_fn)(uintptr_t, int32_t, uintptr_t, int32_t, int32_t);

static int check_quantization(quant_fn quantize) {
    int16_t coef[16];
    uint16_t factors[16];
    for (int i = 0; i < 16; ++i) {
        coef[i] = (int16_t)(i - 8);
        factors[i] = 2;
    }
    if (quantize((uintptr_t)coef, 16, (uintptr_t)factors, 0, 1) != 1) return 20;
    for (int i = 0; i < 16; ++i) {
        if (coef[i] != i - 8) return 21;
    }
    memset(coef, 0, sizeof(coef));
    return quantize((uintptr_t)coef, 16, (uintptr_t)factors, 0, 1) == 0 ? 0 : 22;
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    void *lib = dlopen(argv[1], RTLD_NOW);
    if (!lib) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return 3;
    }
    forward_fn forward = (forward_fn)dlsym(lib, "video_dct4x4_u8");
    inverse_fn inverse = (inverse_fn)dlsym(lib, "video_idct4x4_add_u8");
    quant_fn quantize = (quant_fn)dlsym(lib, "video_quant_i16_span");
    int result = 4;
    if (forward && inverse && quantize) {
        result = check_transforms(forward, inverse);
        if (!result) result = check_quantization(quantize);
    }
    if (dlclose(lib)) return 5;
    if (result) fprintf(stderr, "video transform check failed: %d\n", result);
    else puts("ANDROID-VIDEO-TRANSFORMS OK");
    return result;
}
