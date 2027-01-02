# Calling C functions: `@extern("C")`

> Command examples using the `tigr` executable in this reference refer to the Rust bootstrap. For current self-hosted usage, see [`daomai`](../README.md#install).

This page describes what the foreign-function interface does today. The handle, buffer, string
and callback rules below are covered by built-and-run tests in `crates/tigr_cli/tests/ffi.rs`;
raw memory, calls through a function pointer (COM included) and the byte-buffer helpers by
`crates/tigr_cli/tests/ffi_mem.rs`.

FFI works in native builds only (`tigr build`). `tigr run` (the evaluator) stops with
`ExternCall is not supported in the evaluator` at the first `@extern` call, with
`callback_address is not supported in the evaluator` at a `callback_address`, and with
`mem.<function> is not supported in the evaluator: raw memory exists in native builds only (use
'tigr build')` at the first call of the `mem` module. The string conversions of "C strings" and
the buffer helpers of "Byte buffers" do work under `tigr run`, since they call no C code and
touch no raw address. Only Windows x64 is exercised.

| You need to | Use | Section |
| --- | --- | --- |
| call a function a DLL exports | `@extern("C", dll=...)` | Declaring a function |
| pass a buffer, an array, an out-parameter | a `list[T]`, or an `int` address | Buffers and out-parameters |
| make and fill a byte buffer | `bytearray(n)`, `buf.resize`, `buf.fill`, `buf.copy_from`, `buf.read_u32_le` ... | Byte buffers |
| read or write memory at an address | `mem.read_u32(addr)`, `mem.write_u8(addr, v)`, `mem.copy`, `mem.fill` | Raw memory |
| get memory C can keep | `mem.alloc(n)` / `mem.free(addr)` | Raw memory |
| get the address of a list's elements | `mem.address_of(buf)` | Raw memory |
| call code at an address (a `GetProcAddress` result, a vtable entry) | `@extern("C", indirect=True)` | Calling through a function pointer |
| call a COM method | vtable entry + indirect call | COM objects |
| let C call Tigr | `@callback("C")`, `callback_address(f)` | Callbacks |

## Declaring a function

```python
@extern("C")                      # must be one of the built-in kernel32 names
def GetCurrentProcessId() -> u32:
    pass

@extern("C", dll="user32.dll")    # any function from any DLL
def GetDesktopWindow() -> int:
    pass
```

* Every parameter and the return type need an annotation (`E0393`); use `-> None` for `void`.
* The Tigr function name is the C symbol name.
* Without `dll=`, the name must be on the fixed kernel32 allow-list or the link fails (`E0904`).
  With `dll=`, the DLL and function name are trusted like a C `extern` declaration: a wrong name
  links and then fails when the program is loaded. `dll="kernel32.dll"` is how you reach kernel32
  functions that are not on the allow-list.
* The parameter and return types are also trusted. Nothing checks them against the real C
  prototype.

## Type mapping

| C / Win32 type | Tigr type | Notes |
| --- | --- | --- |
| `HANDLE`, `HWND`, `HMODULE`, `HDC`, any opaque pointer, `SIZE_T`, `LONG_PTR`, `LPARAM` | `int` | 64 bits, passed and returned unchanged |
| `DWORD`, `UINT`, `ULONG` | `u32` | |
| `BOOL`, `int`, `LONG` | `i32` | |
| `WORD`, `WCHAR` / `SHORT` | `u16` / `i16` | |
| `BYTE`, `char` | `u8` / `i8` | |
| `double` | `float` | |
| `T*` to caller-owned memory (buffer, array, out-parameter) | `list[T]` | see below; an `int` address is accepted in its place |
| `void*`, a pointer to memory C owns, a COM interface pointer | `int` | read and write it with the `mem` module |
| a function pointer you call (`GetProcAddress` result, vtable entry) | `int` | call it with an `@extern("C", indirect=True)` function |
| `LPCWSTR` / `LPWSTR` (NUL-terminated UTF-16) | `list[u16]` | build with `s.encode_utf16z()`, read with `buf.decode_utf16()`; see "C strings" |
| `LPCSTR` / `const char*` (NUL-terminated bytes) | `list[u8]` | build with `s.encode_utf8z()`, read with `buf.decode_utf8()` |
| a function pointer (`WNDPROC`, `WNDENUMPROC`, `TIMERPROC`, a comparator) | `int` | pass `callback_address(f)`; see "Callbacks" |
| `NULL` for a pointer you do not supply | `int` parameter, pass `0` | |

Handles and pointers are plain `int`. There is no separate handle type: `int` is a signed 64-bit
value, so it carries any x64 pointer exactly, and `INVALID_HANDLE_VALUE` is `-1`.

```python
@extern("C", dll="kernel32.dll")
def GetCurrentProcess() -> int:
    pass

@extern("C", dll="kernel32.dll")
def GetProcessId(h: int) -> u32:
    pass

print(int(GetProcessId(GetCurrentProcess())))   # this process's PID
```

Declare 32-bit results as `u32`/`i32`, not `int`. A C function returning `DWORD` or `BOOL` only
defines the low 32 bits of the return register; an `int` return type reads all 64. Convert with
`int(x)` on the Tigr side.

Do not use Tigr `bool` for Win32 `BOOL`: `bool` is one byte, `BOOL` is four. Use `i32`.

### Android system libraries

On the three Android targets, `dll=` may name `libc.so` or another public NDK library:
`libm.so`, `libdl.so`, `liblog.so`, `libz.so`, `libandroid.so`, `libjnigraphics.so`,
`libnativewindow.so`, `libsync.so`, `libEGL.so`, `libGLESv1_CM.so`, `libGLESv2.so`, `libGLESv3.so`,
`libvulkan.so`, `libmediandk.so`, `libcamera2ndk.so`, `libOpenSLES.so`, `libOpenMAXAL.so`,
`libaaudio.so`, `libamidi.so`, `libneuralnetworks.so`, `libbinder_ndk.so`, `libicu.so` and
`libnativehelper.so`. The image gets one `DT_NEEDED` entry for each library it names. Any other name
is a build error, and one symbol cannot be imported from two libraries.

A library or symbol newer than the device's API level makes Android refuse to load the image, so
check the NDK reference for the minimum level. A command run from a shell has no activity or Java
VM; calls that need one fail there.

`android-x86_64` also supports `indirect=True` calls and callbacks. As on the other x64 targets, a C
call cannot pass or return `double`. An image with imports always names `libc.so`, so that Bionic
starts with the program.

### C types on Android

On a 64-bit target (ARM64) a C pointer and `long` are 64 bits wide; on ARMv7 they are 32. Tigr
`int` is always 64 bits, the C `long long`. A portable declaration therefore names the C width:

| C type | Tigr type |
| --- | --- |
| pointer, `long`, `ssize_t`, `intptr_t` | `isize` |
| `unsigned long`, `size_t`, `uintptr_t` | `usize` |
| `int`, `int32_t` | `i32` |
| `long long`, `int64_t`, `off64_t` | `i64` |

An ARMv7 build **rejects** `int` as a parameter or result of an `@extern`, direct or indirect (the
code address of an indirect call is the one exception): passed as two
registers where C expects one, it moves every following argument and reads a result whose upper
half is undefined. `list[T]` parameters and `str` are not affected. An address held in an `int`
(from `mem.address_of`) is passed as `usize(address)`; a value that does not fit 32 bits traps.
An ARM64 Android heap pointer is tagged and negative as an `int`, where `usize(address)` traps
too: code built for both converts with `i64(address).wrapping_into(usize)` and back with
`int(result.wrapping_into(i64))`.

ARMv7 builds `@callback("C")` functions as library exports only; an executable cannot pass one to C.
A callback parameter must be at most 32 bits wide: declare a pointer as `usize` or `isize` and a C
`int` as `i32`.

## Buffers and out-parameters: `list[T]`

A `list[T]` argument is passed as a C `T*` pointing at the list's elements, when `T` is `int`,
`float`, `bool`, or a fixed-width integer of 8 to 64 bits. The elements are contiguous and each
takes exactly the size of `T`, so `list[u8]` is a byte buffer, `list[u16]` a `WCHAR` buffer, and
a one-element `list[u32]` an `LPDWORD` out-parameter.

The callee writes into the list's existing elements; read them back by indexing after the call.

```python
@extern("C", dll="kernel32.dll")
def GetComputerNameW(buf: list[u16], size: list[u32]) -> i32:
    pass

name: list[u16] = []
name.resize(64)                      # 64 zero elements (see "Byte buffers")
size: list[u32] = [u32(64)]          # in: capacity, out: length written
ok: i32 = GetComputerNameW(name, size)
# name[0] .. name[int(size[0]) - 1] now hold the UTF-16 code units
```

Rules the caller must follow (the compiler cannot check them):

* The list must already have as many elements as the callee may touch. Size it with
  `bytearray(n)` or `buf.resize(n)`; the callee cannot grow a list. Pass the capacity yourself
  (`len(buf)` converted to the parameter's type); the pointer carries no length.
* The pointer is valid until the list is resized (`append`, `pop`, `resize`) or dropped. A
  callee that keeps the pointer and uses it after the call (a registered callback buffer,
  overlapped I/O) is only safe if the list stays alive and its length is not changed for as long
  as C may use the pointer. For memory C keeps, `mem.alloc` is the simpler choice: such a block
  never moves and lives until `mem.free`.
* An empty list that never held an element passes a null pointer; pass a length of 0 with it.
* A list of anything else (`list[str]`, a list of class instances, `list[i128]`) is rejected at
  build time.

A struct whose fields all have the same scalar type can be passed by pointer the same way:
`RECT` is a `list[i32]` of four elements, `SYSTEMTIME` a `list[u16]` of eight, `FILETIME` or
`LARGE_INTEGER` a one-element `list[int]`. A struct with mixed field sizes is a `list[u8]`
written and read field by field with the integer accessors of "Byte buffers" (see "Structs").

### An `int` address where a buffer is declared

A parameter declared `list[T]` also accepts an `int`: the value is passed unchanged as the
pointer. This is how one declaration serves both a Tigr list and memory you only have the
address of (a block of `mem.alloc`, a pointer C returned, an offset into another buffer), and how
you pass `NULL` for an optional buffer.

```python
@extern("C", dll="kernel32.dll")
def lstrlenA(s: list[u8]) -> i32:
    pass

text: list[u8] = "hello, tigr".encode_utf8z()
print(int(lstrlenA(text)))                         # 11: the list
print(int(lstrlenA(mem.address_of(text) + 7)))     # 4: an address inside it ("tigr")
```

Only `int` is accepted this way (convert a fixed-width value with `int(x)`), and only for the
parameters of `@extern` functions. Nothing is known about an address: the null check, the length
and the lifetime are yours.

## C strings

A C string parameter is a pointer to NUL-terminated code units, so on the Tigr side it is a
`list[u16]` (`LPCWSTR`) or a `list[u8]` (`LPCSTR`), passed by the buffer rule above. Four
conversion methods build and read such lists. They work in native builds and under `tigr run`.

| Call | Result | Meaning |
| --- | --- | --- |
| `s.encode_utf16z()` | `list[u16]` | the UTF-16 code units of `s`, then one `0` |
| `s.encode_utf8z()` | `list[u8]` | the UTF-8 bytes of `s`, then one `0` |
| `buf.decode_utf16()`, `buf.decode_utf16(limit)` | `str` | the text in a `list[u16]` |
| `buf.decode_utf8()`, `buf.decode_utf8(limit)` | `str` | the text in a `list[u8]` |

```python
@extern("C", dll="kernel32.dll")
def GetEnvironmentVariableW(name: list[u16], buf: list[u16], size: u32) -> u32:
    pass

def getenv(name: str) -> str:
    name_w: list[u16] = name.encode_utf16z()          # LPCWSTR
    buf: list[u16] = []
    i: int = 0
    while i < 1024:
        buf.append(u16(0))
        i += 1
    n: u32 = GetEnvironmentVariableW(name_w, buf, u32(len(buf)))
    return buf.decode_utf16(int(n))                    # the n units the call wrote

print(getenv("USERPROFILE"))
```

Rules:

* **The terminator is part of the list.** `len(s.encode_utf16z())` is the number of code units
  plus one, the count a `cch` parameter that includes the terminator expects; subtract one for
  the length of the text. The empty string encodes to a one-element list holding `0`.
* **Characters above U+FFFF** become a surrogate pair (two units) in UTF-16 and four bytes in
  UTF-8, so the number of units is not the number of characters.
* **Decoding stops** at the first `0` unit, or after `limit` units when a `limit` is given and is
  not negative, or at the end of the list, whichever comes first. Without a `limit` (or with a
  negative one) the whole list up to the first `0` is read. Pass the count the C function
  returned when it reports one, and no limit when the buffer is NUL-terminated. Decoding never
  reads past `len(buf)`, so a buffer that the callee filled completely, with no terminator, is
  still safe to decode. The `limit` is an `int`; convert a `u32` count with `int(n)`.
* **Invalid input never fails; it is replaced.** A `str` always holds valid UTF-8, so a UTF-16
  surrogate without its partner (Windows file names may contain one) becomes U+FFFD
  (REPLACEMENT CHARACTER), and so does each maximal run of bytes that is not valid UTF-8. A
  `limit` that cuts a surrogate pair or a multi-byte sequence in half leaves such a fragment.
  The conversion is therefore lossy for ill-formed text: encoding the result again does not
  give back the original units. Compare or forward the raw list when exact units matter.
* **A `0` inside the text is not checked.** `"a\0b".encode_utf16z()` holds `a`, `0`, `b`, `0`;
  a C function reads it as `"a"`. Decoding it gives `"a"`.
* **The encoded list is an ordinary owned list.** Bind it to a variable; it is freed when the
  variable goes out of scope. Writing the call directly as an argument
  (`lstrlenW("abc".encode_utf16z())`) is rejected (`E0406`, an unbound temporary), because
  nothing would free the list. The pointer the C function receives is valid during the call
  only, as for every list argument.
* **The method is chosen by the element type.** `decode_utf16` needs a `list[u16]` and
  `decode_utf8` a `list[u8]` (`E0655` otherwise).

The existing convention for a bare `str` parameter is unchanged: a `str` is passed as **two** C
arguments, the address of its UTF-8 bytes and then its byte length, with no terminator. That
fits a `(buffer, length)` pair such as `WriteFile`'s and nothing else; it is not a C string.

On the ARM64 and ARMv7 native back ends (Android, and ARM64 macOS) every `str` also has a zero
byte after its last byte, however it was built. A `str` that is the **last** parameter therefore
arrives as a usable `const char*` there: C reads the address and never looks at the extra length
argument. This does not hold for a `str` followed by other parameters (the length takes the next
argument register) nor on the other back ends; `encode_utf8z()` is the portable form.
Why explicit methods instead of converting a `str` argument automatically: the callee's
parameter type cannot tell the compiler which of UTF-16, UTF-8 or the ANSI code page is wanted,
whether a terminator or a separate length is expected, or how long the copy must live (some
APIs keep the pointer, see the window class name below). An explicit list answers all three in
the source, costs one line, and reuses the buffer rule that already exists, so no new argument
convention had to be added.

### Strings that C owns

A function that returns a pointer to its own string (`GetCommandLineW`), or passes one to a
callback, gives you an address in an `int`. Copy the units into a list with `mem.copy` and
decode the list:

```python
import mem

@extern("C", dll="kernel32.dll")
def GetCommandLineW() -> int:
    pass

@extern("C", dll="kernel32.dll")
def lstrlenW(s: list[u16]) -> i32:            # also accepts the address (an `int`)
    pass

p: int = GetCommandLineW()
n: int = int(lstrlenW(p))                     # code units, without the terminator
buf: list[u16] = []
buf.resize(n + 1)                             # the extra element stays 0: the terminator
mem.copy(mem.address_of(buf), p, n * 2)       # n units of 2 bytes
print(buf.decode_utf16())
```

When the length is not known and there is no `lstrlen` for the encoding, walk the memory with
`mem.read_u8` / `mem.read_u16` until the terminator. One symbol can still only be declared with
one signature per program, which is why a `list[T]` parameter accepting an `int` matters: a
single `lstrlenW` declaration serves both uses.

## Byte buffers

The byte buffer of Tigr is `list[u8]`. `bytearray` is its Python-flavoured spelling: as a call it
makes one, as an annotation it means `list[u8]`. The helpers below are bounds-checked, work in
native builds and under `tigr run` with identical results, and are implemented by the runtime
(no C function is involved).

| Call | On | Meaning |
| --- | --- | --- |
| `bytearray(n)` | | a new `list[u8]` of `n` zero bytes |
| `buf.resize(n)` | any buffer list | the list then has exactly `n` elements; new elements are zero, extra ones are dropped |
| `buf.fill(value)` | any buffer list | every element becomes `value` |
| `buf.fill(value, start, count)` | any buffer list | `count` elements from index `start` become `value` |
| `dst.copy_from(src)` | two lists of the same type | all of `src` is copied to the start of `dst` |
| `dst.copy_from(src, src_offset, dst_offset, count)` | two lists of the same type | `count` elements are copied; `dst` and `src` may be the same list and the ranges may overlap |
| `buf.read_u16_le(offset)` ... `buf.read_i64_be(offset)` | `list[u8]` | the integer stored at byte `offset`, as an `int` |
| `buf.write_u16_le(offset, value)` ... `buf.write_i64_be(offset, value)` | `list[u8]` | stores an integer at byte `offset` |

A "buffer list" is a list whose elements are `int`, `float`, `bool` or a fixed-width integer of
at most 64 bits: the lists an `@extern` function can receive. `resize`, `fill` and `copy_from`
count in elements, not bytes.

ARM64 and ARMv7 native builds provide `bytearray(n)`, `resize(n)`, and both forms of `copy_from`.

The integer accessors are `read_` / `write_`, then `u16`, `u32`, `u64`, `i16`, `i32` or `i64`,
then `_le` (little-endian, what Windows structures use) or `_be` (big-endian, network order). A
single byte is just `buf[i]`.

```python
header: bytearray = bytearray(16)             # 16 zero bytes
header.write_u32_le(0, 0x46464952)            # "RIFF"
header.write_u32_le(4, 36 + data_size)
header.write_u16_be(8, 443)                   # a port number in network order
size: int = header.read_u32_le(4)

frame: list[u8] = bytearray(width * height * 4)
frame.fill(255)                               # opaque white
frame.copy_from(previous, row * stride, row * stride, stride)   # one row

samples: list[i16] = []
samples.resize(48000)                         # one second of silence
```

Rules:

* **Everything is checked.** A range or offset that is not entirely inside the list, a negative
  count or length, traps and writes nothing. The messages name the method and the numbers, for
  example `list.read_u32_le: offset 5 is out of range for 4 bytes in a list of length 8`,
  `list.fill: start 6 count 3 is out of range for a list of length 8`,
  `list.copy_from: destination offset 6 count 4 is out of range for a list of length 8`,
  `bytearray: negative length -4`.
* **Reads return `int`.** Unsigned values are zero-extended, signed ones sign-extended. `int` is
  a signed 64-bit integer, so a `u64` above `2**63 - 1` reads as the negative `int` with the
  same bits (`0xFFFF_FFFF_FFFF_FFFF` reads as `-1`); the bits are exact, and writing the value
  back stores the same bytes.
* **Writes check the value.** A value is accepted when it fits the signed or the unsigned range
  of the width, so `write_u16_le(0, 65535)` and `write_u16_le(0, -1)` both store `FF FF`, and
  `65536` traps (`list.write_u16_le: value 65536 does not fit in 16 bits`). The 64-bit
  accessors accept every `int`.
* **Offsets, counts and lengths are `int`.** Convert a fixed-width value with `int(x)`
  (`E0655` otherwise).
* **`fill` takes an element.** For a `list[u8]` the value must be a `u8` (an integer literal in
  range is converted, as for `append`).
* **`bytearray(n)` is an owned list** like any other: bind it to a variable (`E0406` for a
  temporary). Only `bytearray(n)` with an `int` length exists; there is no `bytearray(text)`
  or `bytearray(list)`.
* **`resize` may move the elements**, like `append`: an address taken with `mem.address_of`
  before a growing `resize` is stale after it. Shrinking keeps the block.
* Not provided yet: float accessors (`read_f32_le`), a `list * n` repetition, and slicing
  assignment. Copy with `copy_from`.

## Raw memory: the `mem` module

`import mem` gives direct access to memory at an address held in an `int`. It exists for the
parts of a C API that lists cannot express: memory the API owns, structures reached through
pointers, vtables, blocks the API keeps after the call. **Native builds only**, except that
The interpreter (`daomai run --interpret` on Windows, `daomai run` on Linux) executes the reads, writes, block and span calls and the
five `atomic_*` / `fence` calls (as plain loads and stores, indivisible for the one thread an
interpreted program has, but not locked against threads that native code starts on its own); it
does not execute
`mem.map` / `protect` / `unmap`, `thread_create` / `thread_join` or `linux_syscall`, and stops
before the program starts with `unsupported instruction`.

| Call | Result | Meaning |
| --- | --- | --- |
| `mem.read_u8(addr)`, `read_u16`, `read_u32`, `read_u64` | `int` | the unsigned integer at `addr` |
| `mem.read_i8(addr)`, `read_i16`, `read_i32`, `read_i64` | `int` | the signed integer at `addr` |
| `mem.read_f32(addr)`, `mem.read_f64(addr)` | `float` | a C `float` (widened) or `double` |
| `mem.write_u8(addr, v)` ... `mem.write_u64`, `mem.write_i8` ... `mem.write_i64` | | stores the low 8/16/32/64 bits of the `int` `v` |
| `mem.write_f32(addr, v)`, `mem.write_f64(addr, v)` | | stores the `float` `v` (rounded to a C `float` for `f32`) |
| `mem.copy(dst, src, n)` | | copies `n` bytes; the ranges may overlap (`memmove`) |
| `mem.diff_row_u8(left, right, n, tolerance, bounds)` | `int` | counts unsigned-byte differences greater than `tolerance`. A positive count writes two i64 bounds at `bounds` |
| `mem.add_f64_span(dst, src, n)` | `int` | adds `n` binary64 values into the destination in place and returns a status |
| `mem.sum_f64_span(src, n)` | `float` | sums `n` binary64 values in a fixed four-lane order |
| `mem.threshold_u8_span(dst, src, n, cutoff, mode, maximum)` | `int` | applies a threshold to `n` unsigned bytes and returns a status |
| `mem.histogram_u8_span(counters, src, n)` | `int` | adds byte frequencies to 256 existing unsigned 64-bit counters |
| `mem.muladd_i16_span(acc, src, n, factor)` | `int` | adds `src[i] * factor` to `n` 32-bit accumulators; `src` and `factor` are signed 16-bit |
| `mem.narrow_i32_i16_span(dst, src, n, shift)` | `int` | shifts `n` signed 32-bit values right with rounding and saturates them to 16 bits |
| `mem.relu_i32_i16_span(dst, src, n, shift)` | `int` | as `narrow_i32_i16_span`, with negative results set to 0 |
| `mem.muladd_f32_span(dst, src, n, factor)` | `int` | `dst[i] += src[i] * factor` over `n` binary32 values |
| `mem.dot_f32_span(a, b, n)` | `float` | binary32 dot product in a fixed eight-lane order |
| `mem.dot_i8_i16_span(a, b, n)` | `int` | exact dot product of `n` signed bytes at `a` and `n` signed 16-bit words at `b` (quantised weights and activations); the lowest `int` for a negative count or a null address |
| `mem.quantize_f32_i16_span(src, dst, n)` | `float` | writes `n` binary32 values at `src` as signed 16-bit words at `dst` with one scale (`src[i]` is about `dst[i] * scale`; nearest, ties to even) and returns the scale; `-1.0`, with nothing written, for a negative count, a null address or an infinity or NaN. The spans must not overlap |
| `mem.silu_mul_f32_span(dst, src, n)` | `int` | `dst[i] = silu(dst[i]) * src[i]` over `n` binary32 values; bit-identical on every target for finite inputs. 0, or -1 for a negative count or a null address. `dst` may equal `src`; other overlaps give unspecified values |
| `mem.softmax_f32_span(p, n)` | `int` | replaces `n` binary32 values by their softmax (`e**(p[i] - max)` divided by the sum taken in index order); bit-identical on every target for finite inputs. 0, or -1 for a negative count or a null address |
| `mem.argmax_f32_span(p, n)` | `int` | index of the first strictly greatest of `n` binary32 values, starting from element 0 (a NaN there stays the answer, a later NaN is never chosen). -1 for `n` below 1 or a null address |
| `mem.mul_scale_f32_span(dst, a, b, n, scale)` | `int` | `dst[i] = a[i] * scale * b[i]`, computed in binary64 and rounded once to binary32 (no FMA). 0, or -1 for a negative count or a null address. `dst` may equal `a` or `b`; other overlaps give unspecified values |
| `mem.rotate_f32_span(a, b, cos, sin, n)` | `int` | in place: `a[i], b[i] = a[i]*cos[i] - b[i]*sin[i], b[i]*cos[i] + a[i]*sin[i]`, computed in binary64 and each rounded once to binary32 (no FMA). 0, or -1 for a negative count or a null address. `a` and `b` must not overlap each other, `cos` or `sin` |
| `mem.dot_f32_rows(q, rows, out, count, n, scale)` | `int` | for `count` consecutive rows of `n` binary32 values: `out[j] = mem.dot_f32_span(q, rows + j*n*4, n) * scale`, rounded to binary32, in one call with the same summing order. 0, or -1 for a count or `n` that is negative or at least 2**29, or a null address. `out` must not overlap the inputs |
| `mem.muladd_f32_rows(dst, rows, weights, count, n)` | `int` | for `j` from 0 to `count - 1` in order: `mem.muladd_f32_span(dst, rows + j*n*4, n, weights[j])`, in one call with the same results. 0, or -1 as above. `dst` must not overlap the inputs |
| `mem.matmul_i8_i8x2_sdot(desc)`, `mem.matmul_i8_i8x2_smmla(desc)` | `int` | the int8 matrix of `mem.matvec_i8_i8x2_sdot` times `count` vectors in one pass over the weights, each vector with the same bits as that call. `desc` holds 64-bit fields: 0 weights, 8 the first vector block (its binary32 scale, 4 bytes, the high and the low plane), 16 rows, 24 cols (1..262144), 32 row sums, 40 row scales, 48 bias or 0, 56 out, 64 count, 72 bytes between vector blocks, 80 bytes between output rows, 88 scratch of `2 * count * cols` bytes (`smmla` only). The `sdot` form needs the ARM64 dot-product extension, the `smmla` form also FEAT_I8MM (the program checks both); weights keep their layout. 0, or -1 for a refused descriptor |
| `mem.split_i16_i8_span(src, dst, n)` | `int` | splits `n` signed 16-bit words into two byte planes: `dst[i] = src[i] >> 8` and `dst[n + i] = (src[i] & 255) - 128`. 0, or -1 for a negative count or a null address. The spans must not overlap |
| `mem.dot_i8_i8x2_sdot_span(w, planes, n)` | `int` | exact `sum(w[i] * (256 * planes[i] + planes[n + i]))` over signed bytes; after `split_i16_i8_span`, adding `128 * sum(w)` gives `dot_i8_i16_span` of the original words. On ARM64 it uses `SDOT` and needs the dot-product extension (`HWCAP_ASIMDDP`): check it first, an older core stops on an illegal instruction. Plain loops on other targets. The lowest `int` for a negative count or a null address |
| `mem.matvec_i8_i8x2_sdot(desc)` | `int` | int8 matrix times byte-plane vector in one call. `desc` holds 64-bit fields: 0 weights (rows*cols bytes), 8 planes (`split_i16_i8_span` of cols words), 16 rows, 24 cols (1..262144), 32 row sums of the weights (`int`), 40 row scales (binary32), 48 bias (binary32, or 0), 56 out (binary32), 64 common scale (`float`). `out[r] = (total + 128 * sums[r]) * scales[r] * common + bias[r]` in binary64, stored as binary32. ARM64 needs the dot-product extension. 0, or -1 for a refused descriptor |
| `mem.fill(addr, byte, n)` | | sets `n` bytes to the low 8 bits of `byte` (`memset`) |
| `mem.rgba8_luma(dst, src, pixels)` | `None` | converts packed RGBA8 into Gray8 using `(77*r + 150*g + 29*b + 128) >> 8` |
| `mem.alloc(n)` | `int` | the address of a new block of `n` zero bytes |
| `mem.free(addr)` | | frees a block of `mem.alloc`; `mem.free(0)` does nothing |
| `mem.address_of(buf)` | `int` | the address of element 0 of a buffer list |
| `mem.map(n, prot)` | `int` | the address of a new block of `n` zero bytes mapped with page permission `prot` |
| `mem.protect(addr, n, prot)` | | changes the page permission of a block of `mem.map` |
| `mem.unmap(addr, n)` | | releases a block of `mem.map`; `mem.unmap(0, n)` does nothing |
| `mem.atomic_load(addr)` | `int` | the 64-bit value at `addr` |
| `mem.atomic_store(addr, v)` | | stores `v` at `addr` |
| `mem.atomic_add(addr, delta)` | `int` | adds `delta` to the 64-bit value at `addr`, atomically; returns the value from before the add |
| `mem.atomic_cas(addr, expected, new)` | `int` | atomically stores `new` at `addr` iff it held `expected`; always returns the value found there (compare it to `expected` to know whether the swap happened) |
| `mem.fence()` | | a full memory barrier |
| `mem.thread_create(entry, arg)` | `int` | starts a new OS thread running `entry(arg)`; returns its handle |
| `mem.thread_join(handle)` | | waits for a thread of `mem.thread_create` to finish, then closes its handle |
| `mem.linux_syscall(nr, a1, a2, a3, a4, a5, a6)` | `int` | a raw Linux x64 syscall: `nr` in `rax`, `a1`..`a6` in `rdi`/`rsi`/`rdx`/`r10`/`r8`/`r9`, then the `syscall` instruction; returns whatever ends up in `rax` |

On the native compiler, `mem.address_of` accepts `list[float]` as an eight-byte
element buffer. An empty list returns zero. Keep the list alive and avoid
resizing it while the address is in use. The x64, ARM64 and ARMv7 native
backends support scalar integer and floating-point reads and writes at byte
addresses, including unaligned addresses. A null address traps. ARMv7 also
traps when the address is outside its unsigned 32-bit pointer range.

ARM64 and ARMv7 native builds support `mem.alloc`, `mem.free`, overlap-safe `mem.copy`,
and the unsigned list transfers at 8, 16, 32, and 64 bits. Both handle unaligned raw spans.

`mem.add_f64_span` adds each source value to the corresponding destination
value with an ordinary binary64 addition. The operation allocates no memory.
Supply readable source storage and readable, writable destination storage
for `8 * n` bytes. The byte addresses may be unaligned, and the ranges may
start at the same address. A count of zero returns zero without dereferencing
the addresses. For a positive count, the operation returns zero on success and
returns `-1` for a null address, a span that exceeds the target's address
range, or partial overlap. A negative count also returns `-1`. These checks
run before any memory access. The caller supplies live storage of sufficient
size and synchronizes concurrent access.

Native x64 uses SSE2 and native ARM64 uses Advanced SIMD. ARMv7 uses scalar
VFP and a byte-access path for unaligned buffers. ARM64 compares the address
portion of tagged pointers and preserves their tags on memory accesses. The
MIR interpreter uses the scalar operation.

`mem.sum_f64_span` reads a possibly unaligned span without allocating.
Each full group of four contributes one value to each of four accumulators
initialized to positive zero. It combines the lanes as `(a + b) + (c + d)`
and then adds the trailing zero to three values in input order. This fixes
the rounding order across SSE2, Advanced SIMD, VFP and the MIR interpreter.
A zero count returns positive zero without reading the address. A negative
count, a null address for a nonempty span or an overflowing address range
returns quiet NaN before access. The caller supplies readable storage of
at least `8 * n` bytes and synchronizes concurrent access.

`mem.threshold_u8_span` reads and writes byte spans without allocating.
The cutoff and maximum must be in `0..255`. A sample is above the cutoff
when `sample > cutoff`.

| Mode | At or below the cutoff | Above the cutoff |
| --- | --- | --- |
| `0` binary | `0` | `maximum` |
| `1` inverse binary | `maximum` | `0` |
| `2` truncate | sample | cutoff |
| `3` to zero | `0` | sample |
| `4` inverse to zero | sample | `0` |

The routine returns `0` on success, including for an empty span. A negative
count, invalid option, null address in a nonempty span, address overflow, or
partially overlapping spans returns `-1` before accessing either buffer.
Equal starting addresses are supported for in-place updates. The caller owns
readable and writable regions of at least `n` bytes and synchronizes access.
x64 uses SSE2 and ARM64 uses Advanced SIMD. ARMv7 and the MIR interpreter use
scalar byte operations. The ARM64 routine preserves pointer tags.

`mem.muladd_i16_span`, `mem.narrow_i32_i16_span` and `mem.relu_i32_i16_span` are
the integer kernels for quantised dot products, convolutions and filters. Spans
may be unaligned and no memory is allocated. Each returns `0`, or `-1` without
writing anything for a negative count, a null address, a factor outside signed
16 bits, a shift outside 0 to 31, or overlapping spans; the two narrowing calls
also accept `dst == src`, which narrows in place. Accumulators add modulo 2^32.
The shift rounds half up: `(x >> s) + ((x >> (s - 1)) & 1)`. x64 uses SSE2, ARM64
uses Advanced SIMD and preserves pointer tags, and ARMv7 and the MIR interpreter
use scalar integer code.

`mem.muladd_f32_span` and `mem.dot_f32_span` are the binary32 kernels for matrix
and convolution work. Every backend rounds the product and the sum separately (no
fused multiply-add) and adds in the same order, so results are identical bit for
bit: the dot product keeps eight accumulators over the full blocks, adds lane `k`
to lane `k + 4`, combines `(0 + 1) + (2 + 3)` and then adds the remaining
products in order. `muladd_f32_span` returns `-1` for a negative count, a null
address or a partial overlap (`dst == src` is allowed); `dot_f32_span` returns
NaN for a negative count or a null address.

`mem.histogram_u8_span` increments `counters[src[i]]` for each of the `n`
bytes. The caller initializes 256 consecutive, 8-byte-aligned `u64` counters.
Counts add modulo 2⁶⁴. The source and the 2048-byte counter region must be
disjoint and valid for the duration of the call. A zero count returns `0`
without accessing either address. A negative length, null address for a
nonempty span, misaligned counters, address overflow or overlapping regions
returns `-1` before accessing memory. x64 uses SSE2 and ARM64 uses Advanced SIMD
to merge bounded groups of eight independent histograms. ARMv7 and MIR
increment the counters directly. The primitive makes no heap allocations.

`mem.rgba8_luma` is available in Windows, Linux and macOS x64 native builds.
The routine ignores alpha and processes four pixels at a time with SSE2,
then handles up to three remaining pixels individually. The source must hold
`4 * pixels` readable bytes and the destination must hold `pixels` writable
bytes. The ranges must be disjoint or have the same starting address for
in-place conversion. Unaligned addresses are supported. Zero pixels leave
memory untouched. A negative count or a null address with a positive count
traps.

```python
import mem

block: int = mem.alloc(16)                    # 16 zero bytes on the process heap
mem.write_u32(block, 0xDEADBEEF)
mem.write_f64(block + 8, 1.5)
print(mem.read_u8(block), mem.read_i32(block), mem.read_f64(block + 8))   # 239 -559038737 1.5
mem.free(block)

src: list[u8] = "payload".encode_utf8z()
dst: bytearray = bytearray(len(src))
mem.copy(mem.address_of(dst), mem.address_of(src), len(src))    # no RtlMoveMemory needed
```

`mem.diff_row_u8` compares two readable spans of `n` bytes. Its tolerance is
an inclusive allowance from 0 through 255. A positive result writes the
zero-based first changed index and one past the last changed index to a
writable two-word buffer. A zero result leaves the bounds unchanged.
It returns -1 for a negative length, an out-of-range tolerance, a null bounds
address or a null input address on a nonempty comparison. Unaligned addresses
are supported. Native x64 builds use SSE2. The interpreter uses scalar
comparison.

What is checked, and what is not:

* **A null address traps**: `mem.read_u32: null address`, with the source location. So does a
  negative length (`mem.copy: negative length -1`), a negative size (`mem.alloc: negative size
  -5`), an exhausted heap (`mem.alloc: out of memory`) and an address the heap refuses to free.
  `mem.copy` and `mem.fill` with a length of 0 do nothing, whatever the addresses.
* **Nothing else is checked, and nothing else can be.** Any other wrong address, a length that
  runs past the memory, a block used after `mem.free`, a block freed twice: these are the same
  errors as in C, with the same results (an access violation ends the process with no Tigr
  report, or memory is silently corrupted). The bounds-checked alternative is a list with the
  helpers of "Byte buffers"; use `mem` where an address is all you have.
* **Addresses are plain `int`s.** Arithmetic on them is ordinary integer arithmetic in bytes:
  `addr + 8` is the next 8-byte slot. The address parameters are `int` only; convert a
  fixed-width value with `int(x)`.
* **Integers are read as `int`**, with the same rule as the buffer accessors: `read_u64` of a
  value above `2**63 - 1` gives the negative `int` with the same bits. Writes store the low
  bits and check nothing (`mem.write_u8(p, 0x1FF)` stores `0xFF`).
* **Values are in the machine's byte order** (little-endian on x64) and need no alignment.
* **Every access is performed**, in program order: the compiler does not cache a `mem.read_*`
  or drop a `mem.write_*`, so memory another thread, a device or C code changes is read afresh
  each time.

`mem.alloc`:

* The block is zero-filled, 16-byte aligned, at least one byte long (`mem.alloc(0)` is a valid
  distinct block), and comes from the target's native allocator (`HeapAlloc` on Windows).
  It never moves and stays valid until `mem.free`. Free it with
  `mem.free` only, and free only what `mem.alloc` returned (a pointer a C API allocated is freed
  by that API's own function: `CoTaskMemFree`, `LocalFree`, ...).
* Use it for out-parameters that are not arrays (`IStream** out`), for structures C fills, and
  for anything C keeps after the call.

`mem.map(n, prot)`, `mem.protect(addr, n, prot)`, `mem.unmap(addr, n)`:

* A real page mapping (`VirtualAlloc`/`VirtualProtect`/`VirtualFree` on Windows, `mmap`/
  `mprotect`/`munmap` on Linux), distinct from `mem.alloc`'s process-heap block: the memory
  can be made executable, which a JIT needs and `mem.alloc` cannot give (the process heap is
  never executable). `prot` is a bitmask of `1` (read), `2` (write) and `4` (exec); pass `0`
  through `7`. A value outside `0..7` traps (`mem.map: invalid protection flags <value>`), as
  Windows has no write-only page: a combination that includes `2` but not `4` is mapped
  read-write.
* `mem.map(n, prot)` returns the address of a new block of `max(n, 1)` zero bytes, reserved and
  committed with permission `prot`. It never moves, lives until `mem.unmap`, and is never
  confused with a `mem.alloc` block: free each with its own function.
* `mem.protect(addr, n, prot)` changes the permission of an existing `mem.map` block (or a
  range inside one) to `prot`, without moving or zeroing it. The JIT pattern this exists for:
  map read-write, write the generated code, `mem.protect` to read-exec, then call through the
  address. A negative `n` traps (`mem.protect: negative size <value>`); a null `addr` traps
  (`mem.protect: null address`); an `addr`/`n` that VirtualProtect/mprotect itself refuses
  traps (`mem.protect: the address is not a live block of mem.map`).
* `mem.unmap(addr, n)` releases a block of `mem.map`; `mem.unmap(0, n)` does nothing, for any
  `n`. `n` is otherwise only validated (Windows releases the whole region regardless of the
  byte count passed; Linux's `munmap` uses it). Freeing an address `mem.map` did not return, or
  freeing one twice, traps (`mem.unmap: the address is not a live block of mem.map`) rather
  than corrupting memory silently, unlike most other `mem` misuse.
* A write to memory whose current permission forbids it (no `2` bit) or a jump into memory
  without `4` is a hardware fault like any other invalid access (see "What is checked, and
  what is not" above): the process ends with the platform's own report, not a Tigr trap.
* Native builds only, like the rest of `mem`; `daomai build --lib` and `tigr run` reject it the
  same way as `mem.alloc`.

`mem.atomic_load(addr)`, `mem.atomic_store(addr, v)`, `mem.atomic_add(addr, delta)`,
`mem.atomic_cas(addr, expected, new)`, `mem.fence()` (DAOMAIVM-PREREQ-2, Windows x64 native
builds only):

* Real x86-64 atomic instructions on the Windows native back end: `atomic_load` / `atomic_store`
  are a plain 64-bit load/store (already atomic for an aligned address on x86-64), `atomic_add`
  is `lock xadd` (`fetch_add`: the result is the value from *before* the add), `atomic_cas` is
  `lock cmpxchg` (the result is always the value found at `addr`; the exchange happened iff it
  equals `expected`), and `fence` is `mfence`, a full barrier. There is no weaker
  Acquire/Release/Relaxed variant: with no real native threads yet (`compiler/native/
  x64_regalloc.tg`'s note on the reserved register `r15`, tracked by
  `docs/development/design/daomaivm-prerequisites-scoping-2026-12-13.md` item 2), the ordering
  distinction has no observable effect, so only the strongest form is offered.
* `addr` is a plain `int`, exactly as the rest of `mem` represents one; a null `addr` traps
  (`mem.atomic_load: null address`, and likewise for the other three). The value at `addr` is
  always one 64-bit word (as `mem.read_u64` / `mem.write_u64`); there is no narrower width.
* These five give a native program the primitives to prove the correctness of a lock-free
  algorithm (a CAS retry loop, an increment that must not be lost to a compiler reordering), and
  since `mem.thread_create`/`mem.thread_join` below, real concurrent code can and does race on
  these addresses.
* Native builds only, like the rest of `mem`. Not yet implemented on the Linux or macOS native
  back ends (only Windows x64's codegen lowers these five to real instructions at this time); a
  program that calls one while targeting a back end without it fails to compile rather than
  silently miscompiling.

`mem.thread_create(entry, arg)`, `mem.thread_join(handle)` (DAOMAIVM-PREREQ-3, Windows x64
native builds only):

* Real OS threads: `mem.thread_create` is `CreateThread`, `mem.thread_join` is
  `WaitForSingleObject` (waiting forever) followed by `CloseHandle`. This is the third DaoMaiVM
  JIT prerequisite (`docs/development/design/daomaivm-prerequisites-scoping-2026-12-13.md` item
  3); it depends on item 2 (the atomics just above) because a thread scheduler without atomics is
  not safe.
* `entry` is the address of a top-level function decorated `@callback("C")` and taken with
  `callback_address(entry)` (ONO-0422) — the same mechanism already used to pass a Tigr function
  to `qsort` or `EnumWindows` as a C callback. Its signature must take one `int` and return one
  `int` (the low 32 bits become the new thread's exit code, which `mem.thread_join` does not
  report); the new thread calls it with `arg` and runs until it returns. A null `entry` traps
  (`mem.thread_create: null address`); a `CreateThread` failure traps (`mem.thread_create:
  CreateThread failed`).
* `mem.thread_create` returns the new thread's handle. `mem.thread_join(handle)` blocks until
  that thread's `entry` function returns, then closes the handle; a null `handle` traps
  (`mem.thread_join: null address`). There is no `mem.thread_detach`: every handle
  `mem.thread_create` returns must reach exactly one `mem.thread_join`, or it leaks like any
  unclosed Win32 handle.
* **What is and is not thread-safe.** `mem.atomic_*` on a raw address is safe to share between
  threads created this way; that is what it is for. Ordinary Tigr values (lists, dicts, classes,
  strings) are not: their reference counts are plain increments/decrements (ONO-0495's `WinGc`),
  not atomic, so two threads retaining or releasing the same object race exactly like two threads
  incrementing a plain `int` with `+=` instead of `mem.atomic_add`. Pass raw `mem` addresses
  between threads, not shared Tigr objects, until a thread-safe GC exists.
* Native builds only; Windows x64 only. No Linux or macOS native precedent exists yet for OS
  threads (unlike `mem.map`'s `mmap`/`VirtualAlloc` pair above), so this was not ported there;
  a program that calls `mem.thread_create`/`mem.thread_join` on a back end without it fails to
  compile rather than silently miscompiling.

`mem.linux_syscall(nr, a1, a2, a3, a4, a5, a6)` (DAOMAIVM-PREREQ-5, Linux x64 native builds
only):

* A direct `syscall` instruction with the Linux x64 convention (`rax`=`nr`, `rdi`=`a1`,
  `rsi`=`a2`, `rdx`=`a3`, `r10`=`a4`, `r8`=`a5`, `r9`=`a6`), built on the same raw-syscall
  plumbing as `mem.map`/`mem.protect`/`mem.unmap` (`posix_x64.tg`'s `posix_x64_call`). There is
  always exactly 6 argument slots; pass `0` for any the call does not use.
* **Nothing is checked, not even a null check.** `nr` and every argument are passed to the
  kernel exactly as given; the result is exactly what the kernel put in `rax`, including a
  negative value (`-errno`) on failure, the same raw convention `mem.map` et al. check against
  `0` internally. There is no equivalent of C's `errno` global: a negative result is the error
  code already, negated (`-9` is `EBADF`, `-22` is `EINVAL`, and so on, the kernel's own numbers).
* This is the lowest-level escape hatch the `mem` module has: a syscall this module has no
  dedicated primitive for (`ioctl`, `ptrace`, anything KVM/`/dev/kvm` needs) is one call away
  without an `@extern` declaration, a `.so` to link against, or libc at all. It is also the
  least safe: a wrong `nr` or a wrong argument is a kernel-level misuse exactly as in C, up to
  and including corrupting the process's own memory (a wrong `mmap`/`munmap` number, for
  example) with no Tigr-level diagnostic of any kind.
* **Linux x64 only.** Rejected at compile time everywhere else: Windows (`win_pe.tg`) because
  the raw Linux syscall numbers and the kernel's `syscall` entry convention do not exist there
  at all (Windows' own `syscall`-adjacent mechanism is a different ABI with different numbers,
  reached through `ntdll`, not a bare instruction); macOS (`linux_codegen.tg`'s
  `macos_x64_build_image`) because Darwin's BSD syscall numbers and classing (the top bits of
  `rax` select BSD/Mach/machdep) differ from Linux's and no adapter exists. Both report a clear
  compile-time error naming `mem.linux_syscall`, rather than silently emitting Linux syscall
  numbers into a non-Linux binary.

```python
import mem

text: str = "hi\n"
size: int = len(text)
msg: int = mem.alloc(size)
i: int = 0
while i < size:
    mem.write_u8(msg + i, ord(text[i]))
    i += 1
n: int = mem.linux_syscall(1, 1, msg, size, 0, 0, 0)   # write(1, msg, size)
mem.free(msg)
print(n)                                                # 3
```

`compiler/tests/linux_gap_syscall.tg` is the complete fixture (a `write(2)` proof case, and an
`ioctl(2)` call on a deliberately invalid file descriptor to show the kernel's raw negative-errno
result with no real device touched); it carries a `.linux-only` marker because there is no
Windows build to compare against (the feature does not exist there by design).

`mem.address_of(buf)`:

* Gives the address C receives when `buf` is passed as a `list[T]` argument: element 0, with the
  elements contiguous at the size of `T` (`list[int]` and `list[float]` are 8 bytes per
  element). A list that never held an element has the address 0.
* The address is valid **until the list is resized or dropped**: `append`, `pop`, `resize` and
  rebinding the variable may move or free the elements, and a list local to a function is freed
  when the function returns. Writing existing elements (`buf[i] = x`, `fill`, `copy_from`) never
  moves them. Take the address again after any resize; for memory that must outlive a scope,
  use `mem.alloc`.
* A temporary argument (`mem.address_of(s.encode_utf8z())`, a list display, a call result)
  is kept until the function that takes the address is left, every one of them in a loop, and
  is then freed (a module-level one lives until the program ends). Up to DaoMai 0.2.75 such a
  temporary was never freed: a function that returns the address, stores it in a field or a
  global, or hands it to a thread or to C that keeps it, must now bind the list to something
  that lives long enough, or use `mem.alloc`.
* Memory written through the address is seen by the list, and the other way round.
* Only buffer lists have an address (`E0302` for a `list[str]` or a list of objects).

`mem` is a built-in module name: `import mem` always means this module. (A program whose own
variable is called `mem` and that does not import the module is unaffected.)

## Video kernels

Byte-plane kernels for video codecs and compositing. Native x64 builds (Windows and Linux) use SSE2;
Native ARM64 (Android,
macOS and Linux) and ARMv7 builds use Advanced SIMD with the same results, bit for bit; an ARMv7 build
that calls one needs a CPU with NEON. `run --interpret` runs the same definitions as plain loops.
Each returns `-1` for a null address or a size outside its contract. Strides and offsets are in bytes;
the caller keeps every access inside its buffers. Sizes and strides are not checked for overlap.

| Call | Returns | Meaning |
| --- | --- | --- |
| `mem.sad_u8_rect(a, astride, b, bstride, width, height)` | `int` | sum of absolute differences; `width` is 4, 8 or 16 |
| `mem.satd4x4_u8_rect(a, astride, b, bstride, width, height)` | `int` | over 4x4 blocks, `(sum of abs(Hadamard(a - b)) + 1) >> 1`; sizes are multiples of 4 |
| `mem.sixtap_h_u8_rect(dst, dstride, src, sstride, width, height)` | `int` | H.264 half-sample filter `(1, -5, 20, 20, -5, 1)`, `+16 >> 5`, clipped, along x; reads `src[-2 .. width+2]`; `width` is a multiple of 4 |
| `mem.sixtap_v_u8_rect(...)` | `int` | the same along y; reads rows `-2 .. height+2` |
| `mem.sixtap_hv_u8_rect(dst, dstride, src, sstride, width, height)` | `int` | H.264 centre half-sample: 6-tap of the unrounded vertical 6-tap, `+512 >> 10`, clipped; `width` is 4..64 by 4 |
| `mem.chroma_mc_u8_rect(dst, dstride, src, sstride, width, height, dx, dy)` | `int` | H.264 eighth-sample bilinear (`dx`, `dy` 0..7); `width` is even; reads the next column only if `dx != 0`, the next row only if `dy != 0` |
| `mem.deblock_luma_h(q0, stride, alpha, beta, tc)` | `int` | H.264 filter of one horizontal macroblock edge, 16 columns; `q0` is the first sample below the edge. `tc` packs four `tc0` bytes, low byte first, one per 4 columns (255 = leave that segment); `tc < 0` is bS 4. `alpha`, `beta` are 0..255 |
| `mem.deblock_luma_v(q0, stride, alpha, beta, tc)` | `int` | the same for a vertical edge, 16 rows; reads and rewrites 4 samples each side |
| `mem.deblock_chroma_h(...)`, `mem.deblock_chroma_v(...)` | `int` | one chroma plane, 8 samples along the edge, one `tc0` byte per 2 (the filter uses `tc0 + 1`); `_v` reads and rewrites 4 samples each side |
| `mem.avg_u8_span(dst, a, b, n)` | `int` | `(a[i] + b[i] + 1) >> 1`; `dst` may equal `a` or `b` |
| `mem.blend_u8_span(dst, src, alpha, n)` | `int` | `t = src*al + dst*(255-al) + 128`, `dst = (t + (t >> 8)) >> 8` |
| `mem.dct4x4_u8(coef, a, astride, b, bstride)` | `int` | H.264 4x4 forward core transform of `a - b` into 16 row-major signed 16-bit values |
| `mem.idct4x4_add_u8(dst, dstride, coef)` | `int` | H.264 4x4 inverse transform, `+32 >> 6`, added to `dst` with clipping (conforming coefficient range) |
| `mem.quant_i16_span(coef, n, mf, bias, shift)` | `int` | in place `sign(c) * min((abs(c)*mf[i%16] + bias) >> shift, 32767)`, `mf` is 16 unsigned 16-bit words, `n` a multiple of 16; 1 if any result is non-zero, else 0 |

## Calling through a function pointer

An `@extern("C", indirect=True)` function calls C code **at an address you pass**, instead of a
symbol a DLL exports. Its first parameter is the code address, an `int`; the remaining
parameters and the return type are the C signature, with the same type mapping and the same
rules as any `@extern` function. Nothing is imported: the name is yours, so one program can
declare as many signatures as it needs, and reuse one declaration for every function with that
signature.

```python
import mem

@extern("C", dll="kernel32.dll")
def GetModuleHandleW(name: list[u16]) -> int:
    pass

@extern("C", dll="kernel32.dll")
def GetProcAddress(module: int, name: list[u8]) -> int:
    pass

# int MulDiv(int a, int b, int c), called through its address
@extern("C", indirect=True)
def call_int3(code: int, a: i32, b: i32, c: i32) -> i32:
    pass

k32_name: list[u16] = "kernel32.dll".encode_utf16z()
symbol: list[u8] = "MulDiv".encode_utf8z()
muldiv: int = GetProcAddress(GetModuleHandleW(k32_name), symbol)
print(int(call_int3(muldiv, i32(6), i32(7), i32(2))))        # 21
```

Rules:

* **The first parameter must be declared `int`** (`E0393` otherwise); it is not passed to C.
* **A null code address traps** (`call of 'call_int3' through a null code address`, with the
  source location), so a failed `GetProcAddress` does not jump to address 0. Any other wrong
  address, and a signature that does not match the code, are C-level errors that nothing can
  check.
* The call uses the platform C calling convention (which is also `WINAPI`/`stdcall`/`CALLBACK`
  on Windows x64). Any number of arguments works; from the fifth on they go on the stack as C
  requires. Narrow integers (`i32`, `u32`, `u16`, ...) are passed and returned at their declared
  width: a `u32` result is zero-extended, an `i32` result sign-extended when you convert it with
  `int(x)`.
* On Android ARM64 an indirect call takes at most 8 C arguments. A library that may not be
  linked directly (a vendor driver) is loaded with `dlopen` / `dlsym` from `libdl.so` and
  called this way.
* `indirect=True` cannot be combined with `dll=` (the decorator is rejected).
* Like every `@extern` rule, the declaration is checked where it is called.
* The address of a Tigr `@callback("C")` function (`callback_address(f)`) can be called this way
  too; it is an ordinary C function pointer.

## COM objects

A COM interface pointer is an `int`: the address of an object whose first 8 bytes hold the
address of its **vtable**, an array of code addresses, one per method, in declaration order with
the methods of the base interfaces first (`IUnknown` is always slots 0 `QueryInterface`,
1 `AddRef`, 2 `Release`). A method call is "read the slot, call it with the object as the first
argument", which is one line with `mem` and an indirect extern. No helper DLL is needed.

```python
import mem

@extern("C", dll="ole32.dll")
def CoInitializeEx(reserved: int, flags: u32) -> i32:
    pass

# HRESULT CreateStreamOnHGlobal(HGLOBAL, BOOL fDeleteOnRelease, IStream** out)
@extern("C", dll="ole32.dll")
def CreateStreamOnHGlobal(hglobal: int, delete_on_release: i32, out_stream: int) -> i32:
    pass

# ULONG Release(this)                                             IUnknown, slot 2
@extern("C", indirect=True)
def com_release(code: int, this: int) -> u32:
    pass

# HRESULT Write(this, const void* buffer, ULONG count, ULONG* done)   ISequentialStream, slot 4
@extern("C", indirect=True)
def stream_write(code: int, this: int, buffer: list[u8], count: u32, done: int) -> i32:
    pass

def method(this: int, slot: int) -> int:
    return mem.read_u64(mem.read_u64(this) + slot * 8)

hr: i32 = CoInitializeEx(0, u32(2))                 # COINIT_APARTMENTTHREADED
out: int = mem.alloc(8)                             # the IStream** out-parameter
hr = CreateStreamOnHGlobal(0, i32(1), out)
stream: int = mem.read_u64(out)

text: list[u8] = "hello".encode_utf8z()
hr = stream_write(method(stream, 4), stream, text, u32(5), out)
print(int(hr), mem.read_u32(out))                   # 0 5: S_OK, five bytes written
print(int(com_release(method(stream, 2), stream)))  # 0: the object is gone
mem.free(out)
```

`tests/fixtures/ffi_com_stream.tg` is the complete program (write, seek, read back, release); the test
`com_stream_is_driven_through_its_vtable` adds `Stat`, `QueryInterface` and `AddRef` and checks
the bytes in the stream's own memory.

How to write the declarations:

* **One indirect extern per method signature**, not per method: `Read` and `Write` of a stream
  share one. `this` is the first C argument, so it is the second Tigr parameter, after the code
  address.
* **Slot numbers come from the interface definition** (the order of the methods in the C header
  or IDL, base interface first). Nothing checks them: a wrong slot calls a different method
  with the wrong arguments.
* **`HRESULT` is `i32`**; negative means failure (`int(hr) < 0`). `ULONG` reference counts are
  `u32`. `LARGE_INTEGER` by value is `i64`, `ULARGE_INTEGER` is `u64`, a pointer to either is an
  `int` address or a one-element `list[int]`.
* **A `GUID`/`IID` parameter (`REFIID`) is a pointer to 16 bytes**: a `bytearray(16)` filled with
  `write_u32_le(0, data1)`, `write_u16_le(4, data2)`, `write_u16_le(6, data3)` and the eight
  `data4` bytes in order.
* **Interface out-parameters (`IFoo** out`) are an 8-byte block**: `mem.alloc(8)`, pass the
  address, then `mem.read_u64` it. (Declare the parameter `list[int]` instead of `int` if you
  prefer to pass a one-element list and index it.)
* **Lifetime is manual**, as in C: every interface pointer you receive must be released once
  through slot 2, strings and blocks an API allocates are freed with the function the API
  documents. Tigr's ownership rules do not see COM objects; they are just integers.
* **Apartments and threads.** Tigr programs are single-threaded: initialize COM on the program's
  thread and call objects from it. A COM object that calls back on another thread is subject to
  the same restriction as any callback (see "Caller obligations").
* **Implementing a COM interface in Tigr** (an object C calls) is the same mechanism in reverse:
  a `mem.alloc` block whose first slot points at a block of `callback_address(f)` values. It is
  not covered by a test yet.

## Structs

There is no struct declaration yet. Three workable forms today, all used by the tests:

* **All fields the same size**: a list of that type (`RECT` is a `list[i32]` of four).
* **Mixed sizes, memory you own**: a `bytearray(size)` with the integer accessors at the C
  offsets, passed as a `list[u8]` argument.

  ```python
  # WAVEFORMATEX: 18 bytes
  fmt: bytearray = bytearray(18)
  fmt.write_u16_le(0, 1)                 # wFormatTag = WAVE_FORMAT_PCM
  fmt.write_u16_le(2, 2)                 # nChannels
  fmt.write_u32_le(4, 48000)             # nSamplesPerSec
  fmt.write_u32_le(8, 48000 * 4)         # nAvgBytesPerSec
  fmt.write_u16_le(12, 4)                # nBlockAlign
  fmt.write_u16_le(14, 16)               # wBitsPerSample
  ```

* **Memory C owns or keeps** (a `WAVEHDR` queued to `waveOutWrite`, a structure reached through
  a pointer): a `mem.alloc` block, or the pointer C gave you, with `mem.read_*` / `mem.write_*`
  at the C offsets.

The offsets are yours to compute, with the C rules: each field is aligned to its own size, and
the struct is padded to a multiple of its largest field (pointers and `SIZE_T` are 8 bytes on
x64).

### `@struct("C")`: C-compatible layout (DAOMAIVM-PREREQ-4)

The decorator exists, but **not** with the "zero-copy view, class-static `size` /
`offset_of`, `WAVEHDR.at(addr)`" shape sketched in an earlier draft of this section (kept
below for comparison). That shape needs two things this compiler does not have: classes
usable as values (`WAVEHDR.at(...)`, `WAVEHDR.size`) and a second, non-counted runtime
representation for a class instance. Building either is its own compiler project; this
decision record trades the zero-copy property for landing on what exists today
(`struct_c_*` in `compiler/typeck/core.tg` and `compiler/typeck/protocols.tg`, next to `cp_dataclass_*`,
which they follow for precedent: AST synthesis before `size_nodes`, not a second pass).

```python
@struct("C", pack=1)          # pack=1: no padding; omit for the platform C alignment rules
class PackedHdr:
    tag: u8                   # 1 byte at 0
    flags: u16                # 2 bytes at 1 (pack=1: no padding before it)
    value: u32                # 4 bytes at 3
    big: u64                  # 8 bytes at 7; sizeof == 15

    def __init__(self, tag: u8, flags: u16, value: u32, big: u64) -> None:
        self.tag = tag
        self.flags = flags
        self.value = value
        self.big = big
```

* A `@struct("C")` (or `@struct("C", pack=1)`) class stays an ordinary Tigr class: normal
  heap-allocated construction, normal `__init__`, normal field reads/writes, normal
  refcounting. Nothing about its Tigr-side representation changes.
* Fields are restricted to `u8`/`i8`/`u16`/`i16`/`u32`/`i32`/`u64`/`i64`, or another
  `@struct("C")` class embedded by value (declared **earlier in the same file**: layout is
  computed in source order, one file at a time). `int`, `float`, `bool`, `str`, lists,
  plain classes, and `Array[T, N]` (no such generic exists in this language) are all
  rejected (an error citing DAOMAIVM-PREREQ-4). Pointer-sized fields: use `u64`/`i64`, not
  `int` — `int` is excluded so every field keeps the exact mem-module suffix (`u32`/`i32`/
  ...) its own width round-trips through without a signedness mismatch.
* The decorator synthesizes three methods, the same way `@dataclass` synthesizes
  `__init__`/`__eq__` (skipped if you write your own of the same name):
  * `to_c(self, addr: int) -> None` writes every field to C memory at `addr`, one
    `mem.write_<width>(addr + offset, int(self.field))` per field (a nested struct field
    recurses: `self.field.to_c(addr + offset)`).
  * `from_c(self, addr: int) -> None` is the reverse: one `self.field =
    <width>(mem.read_<width>(addr + offset))` per field (nested: `self.field.from_c(addr +
    offset)`); it mutates the fields of the already-constructed `self`, including any
    nested struct instance, in place.
  * `c_layout(self) -> str` is `"field:offset:type,...;size=N;pack=0|1"` — the computed
    layout as data, mainly for tests to assert against a hand-computed expectation (see
    `compiler/tests/win_test_struct_c_packed.tg` and `win_test_struct_c_aligned.tg`).
* A `@struct("C")` instance passed to an `@extern` function is not yet accepted as a
  parameter type; pass `.to_c`'s `addr: int` (a `mem.alloc` block you filled) instead, the
  same as the `mem.alloc` form above. Structs by value, and the zero-copy view sketched
  below, remain future work.

Because `to_c`/`from_c` compile to the already-working `mem.read_*`/`mem.write_*` calls
(ffi_lower_mem_float and the generic `mem.<name>` call path in `pipeline.tg`), this needed
no native-codegen change on any platform: it works everywhere `mem.*` already does.

<details>
<summary>Earlier draft: a zero-copy view type (not implemented; kept for contrast)</summary>

```python
@struct("C")
class WAVEHDR:
    lpData: int            # 8 bytes at 0
    dwBufferLength: u32    # 4 bytes at 8
    dwBytesRecorded: u32   # 4 bytes at 12
    dwUser: int            # 8 bytes at 16
    dwFlags: u32           # 4 bytes at 24
    dwLoops: u32           # 4 bytes at 28
    lpNext: int            # 8 bytes at 32
    reserved: int          # 8 bytes at 40; sizeof == 48
```

* `WAVEHDR.size` and `WAVEHDR.offset_of("dwFlags")` would be compile-time `int` constants.
* The class would be a **view over memory, not a value**: `WAVEHDR.at(addr)` views the bytes
  at an address (a `mem.alloc` block, a pointer C returned), and `hdr.dwFlags` /
  `hdr.dwFlags = v` would compile to exactly the `mem.read_u32(addr + 24)` /
  `mem.write_u32(addr + 24, v)` of the hand-written and (now) `to_c`/`from_c` forms above.
  `hdr.address` would give the `int` to pass to C. No copy, no ownership: the lifetime of
  the memory stays with whoever allocated it.
* `WAVEHDR.alloc()` would be `mem.alloc(WAVEHDR.size)` viewed, freed with `mem.free`.

</details>

## Callbacks

A top-level function decorated with `@callback("C")` can be called by C. `callback_address(f)`
gives its address as an `int`, to pass wherever C expects a function pointer.

```python
@extern("C", dll="user32.dll")
def EnumWindows(proc: int, lparam: int) -> i32:
    pass

count: int = 0

@callback("C")
def on_window(hwnd: int, lparam: int) -> i32:     # BOOL CALLBACK EnumWindowsProc(HWND, LPARAM)
    global count
    count += 1
    return i32(1)                                  # TRUE: continue; i32(0) stops the enumeration

EnumWindows(callback_address(on_window), 0)
print(count)                                       # the number of top-level windows
```

### What may be a callback

* A **top-level** `def`. A nested function or a lambda is a closure: the variables it captures
  are extra parameters of the compiled function, which C cannot supply. A method needs its
  receiver. Both are rejected (`E0394`). Keep the state a callback needs in module-level
  variables (`global`), or behind an `int` the API passes back to you (`LPARAM`, a user-data
  pointer) that you use as an index.
* **Every parameter and the return type are annotated**, each parameter with `int` or a
  fixed-width integer of at most 64 bits, the return type with one of those or `None` (`void`).
  Use the type mapping table above: `int` for a pointer, handle, `WPARAM`, `LPARAM`, `LRESULT`;
  `u32` for `UINT`; `i32` for `BOOL` and C `int`. `float`, `bool`, `str`, lists, class instances and
  128-bit integers are rejected (`E0394`): `float` because a callback cannot yet receive or
  return a floating-point value, `bool` because a Tigr `bool` must be exactly 0 or 1 and C makes
  no such promise, the others because they have no single C scalar form.
* `"C"`, the platform C calling convention, is the only convention. On Windows x64 it is also
  what `CALLBACK`/`WINAPI`/`stdcall` mean, so every Win32 callback type fits.
* `@callback("C")` must be the only decorator and the function cannot be `async`.
* The signature is trusted, like an `@extern` declaration: nothing checks it against the
  prototype C will call it with.

A violation is reported at the `def`, whether or not the address is ever taken.
`callback_address` accepts only the plain name of such a function: not an expression, not an
undecorated function, not an `@extern` function (`E0394`).

### How it works, and why no thunk is needed

In a native build every Tigr function is already compiled with the target's default calling
convention, which is the platform C convention: one machine argument per scalar parameter, in
the C order and registers, the result in the C return register, callee-saved registers
preserved, the stack probed and aligned as C requires. It takes no hidden parameter (no
context, closure or runtime pointer) and needs no per-call set-up: the runtime's state is a
static of the image, initialized before the program starts. So the address of a function whose
parameters and result are C scalars *is* a C function pointer. Parameters narrower than 64 bits
are read at their declared width only (C does not define the upper bits of the register), and a
narrow result leaves the upper bits undefined, as C callers expect.

The one thing that had to change is error propagation. A Tigr exception is not a stack unwind:
a function that lets an exception escape stores it in hidden module variables and returns
normally, and its Tigr caller tests those variables after the call. A C caller would not test
them and would carry on with a meaningless return value. A `@callback("C")` function is
therefore compiled as an **exception boundary**, exactly like the program's top level.

### Errors inside a callback

* An exception **caught inside** the callback (`try`/`except` in it or in a function it calls)
  behaves as usual. Nothing reaches C.
* An exception that would **leave** the callback ends the process at that point with the normal
  uncaught-exception report (`ValueError: message` on standard error, exit status 1). Output
  printed so far is flushed first. Control never returns to the C caller.
* A **trap** (index out of range, integer overflow, failed `assert`, ...) ends the process with
  the normal trap report, including the source location, and exit status 70, as it does
  anywhere else. **A library build differs**, see below.

### Run-time faults in a library build

A trap in a shared library would end the host process, so `daomai build --lib` (DaoMai 0.2.4 and
later) raises an exception instead wherever a `try` is open: in the function itself or in any
caller inside the library. Catch it in the callback and report it to C.

| Fault | Exception |
| --- | --- |
| list or str index out of range, `pop()` from an empty list | `IndexError` |
| missing dict key in `d[k]` or `del d[k]` | `KeyError` |
| `int()` or `float()` of invalid text, `chr()` out of range, `list.remove` of an absent value, `max()`/`min()` of an empty list | `ValueError` |
| `int` overflow in `+`, `-`, `*`, `//`, unary `-`, `<<`, `**` | `OverflowError` |
| other checks of the runtime library | `RuntimeError`, or `OSError` for `fs` |

Not covered, and still ending the process: overflow of the fixed-width types (`i32`, `u64`, ...),
exhausted memory or stack, and invalid raw memory access. Without an open `try` a fault traps as
before. The checks cost time in code that runs under a `try`: about twice as long in a loop that
does nothing but index and add. Values held by the frames an exception leaves are not released
early, so a host that provokes faults repeatedly retains that memory.

Executables are unaffected.

No frame of the C caller is ever unwound: in both cases the process exits from inside the
callback (`ExitProcess`), the same way an uncaught exception or trap ends a program that never
called C. C code that expected to release something after the callback returned does not get
to, which is the meaning of "the program stopped".

This holds whoever the caller is. A `@callback("C")` function can also be called from Tigr code
like any function, but an exception leaving it is **not** catchable by that Tigr caller: it
ends the program. To share logic that raises, put it in an ordinary function and call that from
both the callback (inside `try` if it must survive) and the rest of the program.

### Caller obligations (not checked by the compiler)

* **Same thread only.** The runtime (output buffering, the exception variables) and module-level
  variables assume one thread. A callback must run on the thread that runs the program, which is
  the case for every callback invoked *during* an `@extern` call you made: `EnumWindows`,
  `qsort`, a `WNDPROC` called from `CreateWindowExW`/`SendMessageW`/`DispatchMessageW`, a
  `TIMERPROC` called from `DispatchMessageW`. Do not give a callback to an API that calls it on
  another thread (`CreateThread`, thread-pool timers and waits, multimedia callbacks,
  `SetConsoleCtrlHandler`).
* **Do not resize or free a list that C is currently using.** While an `@extern` call is in
  progress, the lists passed to it are pinned only by convention. A callback that runs during
  that call must not `append` to, `pop` from or rebind those lists (for example the array being
  sorted by `qsort`, or the `MSG` buffer of the message loop that dispatched to it). Reading and
  writing their existing elements is fine, and so is any other list.
* **The address is valid for the life of the process**, so it may be stored by C (a window
  class, a timer). Other pointers stored by C are a different matter: a list whose address C
  keeps must stay alive and must not grow while C can still use it.
* **Module variables written by a callback are re-read after the `@extern` call returns.** This
  is guaranteed (the optimizer treats every call as able to store any module variable).
* A callback runs on the C caller's stack. Unbounded recursion through C (a `WNDPROC` that sends
  itself a message that sends itself a message ...) overflows it like any other recursion.
* Only Tigr's own errors (exceptions and traps) are handled as described above. A hardware fault
  caused through FFI (a wrong signature, a bad address handed to C) is outside the language, in
  a callback as anywhere else.

### A window procedure

`RegisterClassW` takes a `WNDCLASSW`, a struct with mixed field sizes. On x64 every field
starts on an 8-byte boundary except `cbClsExtra`/`cbWndExtra`, which share one, so the 72 bytes
are nine `int` slots:

```python
# style, lpfnWndProc, cbClsExtra|cbWndExtra, hInstance, hIcon, hCursor, hbrBackground,
# lpszMenuName, lpszClassName
wc: list[int] = [0, callback_address(wndproc), 0, hinst, 0, 0, 0, 0, name_ptr]
atom: u16 = RegisterClassW(wc)
```

`name_ptr` is the address of a `list[u16]`: `mem.address_of(name)`, with `name` kept alive and
unresized (a module-level variable) for as long as the class exists. (The test predates
`mem.address_of` and gets the address from `lstrcpyW`, a C function that returns its destination
argument.) `MSG` is six `int` slots.
The test `ffi_run_callback_message_only_window` is a complete, working example: it registers a
class, creates a message-only window, answers `SendMessageW`, runs a `GetMessageW` /
`DispatchMessageW` loop and leaves it through `WM_DESTROY` and `PostQuitMessage`. This flat
layout trick only fits structs whose fields happen to pack into equal-sized slots; for any other
layout use a `bytearray` or a `mem.alloc` block with explicit offsets (see "Structs").

## Not supported

* **A `str` as a C string.** A bare `str` parameter stays the `(pointer, length)` pair described
  under "C strings"; use the conversion methods for `LPCSTR`/`LPCWSTR`. A `str` return type is
  not meaningful.
* **Decoding from the middle of a list or from an address.** `decode_utf16`/`decode_utf8` start
  at element 0. For a string inside a struct buffer, or one C owns, copy it into its own list
  first (`copy_from`, or `mem.copy` as in "Strings that C owns").
* **Code pages other than UTF-8/UTF-16.** The `...A` functions use the process ANSI code page;
  `encode_utf8z` is right for them only for ASCII text or when the process code page is UTF-8.
  Prefer the `...W` functions.
* **An encoded string as a temporary argument** (`f(s.encode_utf16z())`). It must be bound to a
  variable first. Lifting this needs the ownership checker to drop an argument temporary after
  the call.
* **`bytes`** cannot be named in an annotation, so it cannot be a parameter type.
* **A struct declaration.** Structs by pointer are laid out by hand in a `bytearray` or a
  `mem.alloc` block ("Structs", which also records the intended `@struct("C")` design). Structs
  **by value**, as arguments or results, are not supported at all.
* **Callbacks that are closures, lambdas or methods**, callbacks with non-scalar parameters, and
  callbacks called on a thread other than the program's.
* **Checked raw memory.** `mem` checks an address against null and nothing else; there is no
  pointer type that carries a length or a lifetime. Use lists where bounds matter.
* **Float accessors on byte buffers** (`read_f32_le`), and `float` (C `float`, 32-bit) as an
  `@extern` parameter or result type: Tigr `float` is a C `double`. A C `float` inside memory is
  read and written with `mem.read_f32` / `mem.write_f32`.
* **Variadic C functions** as such. On Windows x64 an integer or pointer variadic argument is
  passed exactly like a fixed one, so declaring the arguments you pass works for those; a
  floating-point variadic argument does not (C expects it in two registers).
* **Calling conventions other than the platform C convention.**
* **Threads.** Nothing here makes the runtime thread-safe: do not call into Tigr, or touch its
  lists, from a thread C created.
* **`tigr run`**: no `@extern` call, no `callback_address`, no `mem` function. The string
  conversions and the byte-buffer helpers are the only parts of this page that run there.
