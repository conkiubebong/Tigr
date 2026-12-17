#include <dlfcn.h>
#include <stdio.h>

typedef int (*sum_six_fn)(int, int, int, int, int, int);
typedef signed char (*adjust_fn)(signed char);

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return 3;
    }
    dlerror();
    sum_six_fn sum_six = (sum_six_fn)dlsym(handle, "sum_six");
    adjust_fn adjust = (adjust_fn)dlsym(handle, "adjust");
    const char *error = dlerror();
    if (error != NULL || sum_six == NULL || adjust == NULL) {
        fprintf(stderr, "dlsym: %s\n", error == NULL ? "missing symbol" : error);
        dlclose(handle);
        return 4;
    }
    int sum = sum_six(1, 2, 3, 4, 5, 6);
    int adjusted = adjust(40);
    if (sum != 21 || adjusted != 42) {
        fprintf(stderr, "callback result mismatch sum=%d adjust=%d\n", sum, adjusted);
        dlclose(handle);
        return 5;
    }
    if (dlclose(handle) != 0) return 6;
    puts("ANDROID-SHARED-DLOPEN OK sum_six=21 adjust=42");
    return 0;
}
