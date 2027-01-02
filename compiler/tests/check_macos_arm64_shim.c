/* Linux AArch64 test loader for trusted, Tigr-generated Mach-O fixtures.
 * Exercise instruction lowering with C shims. The release gate uses dyld. */
#if !defined(__linux__) || !defined(__aarch64__)
#error "This test loader requires Linux AArch64"
#endif

#define _GNU_SOURCE
#include <assert.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/if_alg.h>
#include <stdint.h>
#include <sys/socket.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static int *darwin_errno(void) { return &errno; }

static int darwin_clock(int id, struct timespec *value) {
    assert(id == 6);
    return clock_gettime(CLOCK_MONOTONIC, value);
}

int open_with_mode(const char *path, int flags, unsigned int mode);
int open_with_mode(const char *path, int flags, unsigned int mode) {
    /* ARM64 Darwin file I/O always opens with O_CLOEXEC. */
    assert(flags == 0x1000000 || flags == 0x1000601);
    int access = flags == 0x1000000 ? O_RDONLY : O_CREAT | O_TRUNC | O_WRONLY;
    return open(path, O_CLOEXEC | access, mode);
}

extern int darwin_open(const char *path, int flags, ...);
/* Darwin puts the variadic mode on the caller stack, Linux uses w2. */
__asm__(".text\n"
        ".type darwin_open, %function\n"
        "darwin_open:\n"
        "ldr w2, [sp]\n"
        "b open_with_mode\n"
        ".size darwin_open, .-darwin_open\n");

static void unsupported(void) {
    fputs("unsupported Darwin process helper was called\n", stderr);
    _Exit(122);
}

/* Darwin passes opaque context storage. Keep a Linux hash descriptor in it.
   An unavailable provider has the same failure result as CommonCrypto. */
static int digest_init(int *ctx) {
    struct sockaddr_alg algorithm = {
        .salg_family = AF_ALG, .salg_type = "hash", .salg_name = "sha256"
    };
    int provider = socket(AF_ALG, SOCK_SEQPACKET, 0);
    if (provider < 0) return 0;
    *ctx = -1;
    if (bind(provider, (struct sockaddr *)&algorithm, sizeof(algorithm)) == 0)
        *ctx = accept(provider, NULL, NULL);
    close(provider);
    return *ctx >= 0;
}

static int digest_update(int *ctx, const void *data, uint32_t size) {
    if (send(*ctx, data, size, MSG_MORE) == (ssize_t)size) return 1;
    close(*ctx);
    return 0;
}

static int digest_final(void *out, int *ctx) {
    int ok = recv(*ctx, out, 32, 0) == 32;
    close(*ctx);
    return ok;
}

static void *resolve(const char *name) {
    if (strcmp(name, "_CC_SHA256_Init") == 0) return digest_init;
    if (strcmp(name, "_CC_SHA256_Update") == 0) return digest_update;
    if (strcmp(name, "_CC_SHA256_Final") == 0) return digest_final;
    if (strcmp(name, "_open") == 0) return darwin_open;
    if (strcmp(name, "___error") == 0) return darwin_errno;
    if (strcmp(name, "_clock_gettime") == 0) return darwin_clock;
    if (strncmp(name, "__NS", 4) == 0 || strncmp(name, "_posix_spawn", 12) == 0)
        return unsupported;
    assert(name[0] == '_');
    void *result = dlsym(RTLD_DEFAULT, name + 1);
    if (result == NULL) {
        fprintf(stderr, "unresolved import: %s\n", name);
        exit(2);
    }
    return result;
}

static uint32_t get32(const void *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static uint64_t get64(const void *p) {
    uint64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fputs("usage: load MACHO [ARG ...]\n", stderr);
        return 2;
    }

    FILE *input = fopen(argv[1], "rb");
    assert(input != NULL);
    assert(fseek(input, 0, SEEK_END) == 0);
    long size = ftell(input);
    assert(size >= 32 && size <= 64 * 1024 * 1024);
    rewind(input);
    uint8_t *blob = malloc((size_t)size);
    assert(blob != NULL && fread(blob, 1, (size_t)size, input) == (size_t)size);
    fclose(input);
    assert(get32(blob) == 0xfeedfacf && get32(blob+4) == 0x0100000c);
    assert(get32(blob+12) == 2);

    uint64_t text_base = 0, text_size = 0, data_base = 0, data_size = 0, data_offset = 0, entry_offset = 0;
    uint32_t symoff = 0, symbols = 0, stroff = 0, strsize = 0;
    uint8_t *command = blob+32;
    for (uint32_t i = 0; i < get32(blob+16); ++i) {
        assert(blob + size - command >= 8);
        uint32_t kind = get32(command), length = get32(command+4);
        assert(length >= 8 && length <= (size_t)(blob+size-command));
        if (kind == 25 && length >= 72) {
            if (memcmp(command+8, "__TEXT", 7) == 0) {
                text_base = get64(command+24);
                assert(get64(command+40) == 0);
                text_size = get64(command+48);
            } else if (memcmp(command+8, "__DATA", 7) == 0) {
                data_base = get64(command+24);
                data_offset = get64(command+40);
                data_size = get64(command+48);
            }
        } else if (kind == 2 && length == 24) {
            symoff = get32(command+8);
            symbols = get32(command+12);
            stroff = get32(command+16);
            strsize = get32(command+20);
        } else if (kind == 0x80000028 && length == 24) {
            entry_offset = get64(command+8);
        }
        command += length;
    }
    assert(text_base > 0 && entry_offset > 0 && entry_offset < text_size);
    assert(text_size <= data_offset && data_offset <= (uint64_t)size);
    assert(data_size <= (uint64_t)size - data_offset);
    assert(data_base >= text_base + text_size);
    assert((uint64_t)symoff + (uint64_t)symbols * 16 <= (uint64_t)size);
    assert((uint64_t)stroff + strsize <= (uint64_t)size && (uint64_t)symbols * 8 <= data_size);
    uint64_t data_relative = data_base - text_base;
    assert(data_relative <= 512 * 1024 * 1024);

    size_t map_size = data_relative + data_size;
    uint8_t *image = mmap(NULL, map_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    assert(image != MAP_FAILED);
    memcpy(image, blob, text_size);
    memcpy(image + data_relative, blob + data_offset, data_size);
    for (uint32_t i = 0; i < symbols; ++i) {
        uint32_t index = get32(blob + symoff + (size_t)i * 16);
        assert(index < strsize);
        char *name = (char *)blob + stroff + index;
        assert(memchr(name, 0, strsize - index) != NULL);
        void *address = resolve(name);
        memcpy(image + data_relative + (size_t)i * 8, &address, sizeof(address));
    }
    free(blob);
    __builtin___clear_cache((char *)image, (char *)image + text_size);
    assert(mprotect(image, text_size, PROT_READ | PROT_EXEC) == 0);
    int (*entry)(int, char **) = (void *)(image + entry_offset);
    int result = entry(argc-1, argv+1);
    munmap(image, map_size);
    return result;
}
