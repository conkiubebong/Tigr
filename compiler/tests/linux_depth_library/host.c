#define _GNU_SOURCE
#include <stdint.h>

#ifdef DEPTH_TEST_BRIDGE

int64_t depth_reenter(int64_t (*callback)(int64_t), int64_t depth) {
    return callback(depth);
}

#else

#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef int64_t (*probe_fn)(int64_t, uintptr_t);
typedef int64_t (*nested_fn)(int64_t, int64_t);
typedef int64_t (*stack_fn)(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);

struct state {
    pthread_barrier_t phase;
    _Atomic int64_t arrived;
    const char *mode;
    probe_fn probe;
    nested_fn nested;
};

static void *worker(void *argument) {
    struct state *state = argument;
    for (int generation = 0; generation < 2; ++generation) {
        pthread_barrier_wait(&state->phase);
        if (!strcmp(state->mode, "nested-trap")) {
            state->nested(55000, 44996);
            abort();
        }
        if (strcmp(state->mode, "ok")) {
            state->probe(99997, 0);
            abort();
        }
        // Both workers have 55,000 active calls when the barrier opens.
        if (state->probe(55000, (uintptr_t)&state->arrived) != 55001 ||
            state->probe(99996, 0) != 99997 ||
            state->nested(55000, 44995) != 99995 ||
            state->probe(99996, 0) != 99997) abort();
        pthread_barrier_wait(&state->phase);
    }
    return NULL;
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    struct state state = {.mode = argv[2]};
    int count = !strcmp(state.mode, "ok") ? 2 : 1;
    pthread_t workers[2];
    pthread_attr_t attributes;
    if (pthread_barrier_init(&state.phase, NULL, count + 1) ||
        pthread_attr_init(&attributes) ||
        pthread_attr_setstacksize(&attributes, 32u * 1024u * 1024u)) return 3;
    if (!strcmp(state.mode, "closed-stderr")) close(STDERR_FILENO);
    for (int i = 0; i < count; ++i)
        if (pthread_create(&workers[i], &attributes, worker, &state)) return 4;
    for (int generation = 0; generation < 2; ++generation) {
        void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!library) {
            fprintf(stderr, "%s\n", dlerror());
            return 5;
        }
        state.probe = (probe_fn)dlsym(library, "depth_probe");
        state.nested = (nested_fn)dlsym(library, "run_nested");
        stack_fn stack_args = (stack_fn)dlsym(library, "stack_args");
        if (!state.probe || !state.nested || !stack_args ||
            stack_args(1, 2, 3, 4, 5, 6, 7) != 140) return 6;
        atomic_store(&state.arrived, 0);
        pthread_barrier_wait(&state.phase);
        pthread_barrier_wait(&state.phase);
        if (atomic_load(&state.arrived) != 2 || dlclose(library) ||
            dlopen(argv[1], RTLD_NOW | RTLD_NOLOAD)) return 7;
    }
    for (int i = 0; i < count; ++i)
        if (pthread_join(workers[i], NULL)) return 8;
    pthread_attr_destroy(&attributes);
    pthread_barrier_destroy(&state.phase);
    puts("Linux depth: concurrent pthreads, nested FFI, balanced depth, and late load/reload");
    return 0;
}

#endif
