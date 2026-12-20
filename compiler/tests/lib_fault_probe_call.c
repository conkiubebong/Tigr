/* Linux x64 DaoMai 0.2.37 supports direct C imports but not indirect calls.
   The Tigr driver resolves both symbols and checks every result. */
#include <stdint.h>

typedef int64_t (*fault_fn)(int64_t, void *, int64_t);
typedef int64_t (*arithmetic_fn)(int64_t, int64_t, int64_t, void *);

int64_t call_fault(fault_fn entry, int64_t test_case, void *buffer, int64_t capacity)
{
    return entry(test_case, buffer, capacity);
}

int64_t call_arithmetic(arithmetic_fn entry, int64_t op, int64_t a, int64_t b, void *output)
{
    return entry(op, a, b, output);
}
