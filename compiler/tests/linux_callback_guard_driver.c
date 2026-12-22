#define _GNU_SOURCE
#include <stdint.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

/* External ABI oracle: the caller puts no stack arguments above RSP for
 * arities 1..6. The next page is inaccessible, while the SysV red zone below
 * RSP is writable. Fork isolates the baseline callback's expected fault. */
extern int64_t guarded_invoke(void *target, void *stack_pointer);
__asm__(
    ".text\n"
    ".type guarded_invoke,@function\n"
    "guarded_invoke:\n"
    "push %r12\n"
    "mov %rsp,%r12\n"
    "mov %rdi,%r11\n"
    "mov %rsi,%rsp\n"
    "mov $1,%edi\n"
    "mov $2,%esi\n"
    "mov $3,%edx\n"
    "mov $4,%ecx\n"
    "mov $5,%r8d\n"
    "mov $6,%r9d\n"
    "call *%r11\n"
    "mov %r12,%rsp\n"
    "pop %r12\n"
    "ret\n"
    ".size guarded_invoke,.-guarded_invoke\n");

int64_t guarded_probe(void *target, int64_t arity) {
    long page = sysconf(_SC_PAGESIZE);
    if (page < 4096 || arity < 1 || arity > 8) return 100;
    size_t writable = (size_t)page * 16;
    size_t size = writable + (size_t)page;
    char *base = mmap(0, size, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (base == MAP_FAILED) return 101;
    if (mprotect(base, writable, PROT_READ | PROT_WRITE) != 0) {
        munmap(base, size);
        return 102;
    }
    char *stack = base + writable;
    if (arity > 6) {
        stack -= 16; /* two stack slots preserve the 16-byte call alignment */
        ((int64_t *)stack)[0] = 7;
        ((int64_t *)stack)[1] = 8;
    }
    pid_t child = fork();
    if (child == 0) {
        int64_t result = guarded_invoke(target, stack);
        _exit(result == arity * (arity + 1) / 2 ? 0 : 103);
    }
    int status = 0;
    int64_t result = 104;
    if (child > 0 && waitpid(child, &status, 0) == child) {
        if (WIFEXITED(status)) result = WEXITSTATUS(status);
        else if (WIFSIGNALED(status)) result = 128 + WTERMSIG(status);
    }
    munmap(base, size);
    return result;
}
