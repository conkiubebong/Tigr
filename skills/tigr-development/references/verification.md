# Runtime verification and performance

Record the DaoMai version, target, profile, workload and expected output. Include empty, boundary and failure fixtures. Compare binary output byte for byte and specify a tolerance where the floating-point contract permits it.

```sh
daomai --version
daomai run --strict app.tg
daomai build app.tg --release -o app
./app
```

On Windows, build with `-o app.exe` and run `./app.exe`. Pass arguments after the source file for `daomai run`, or directly to the executable. See [application arguments](../../../specs/application-arguments.md) for separator rules. Exercise cleanup of files, handles and sockets on both success and failure.

- Compare equivalent inputs, output quality and safety semantics. Report elapsed time, CPU, peak application memory and binary size. For interactive or sustained workloads, add throughput, frame pacing or tail latency as applicable. Measure startup separately.
- Profile before changing an algorithm or data layout. Attribute costs to calculation, allocation, memory copies, I/O or synchronization. Prefer buffer reuse where ownership and lifetime permit it. Check allocation and memory traffic in hot loops.
- When native output trails an equivalent baseline, examine generated machine code and available IR alongside runtime measurements. Identify the compiler, runtime, library or data-layout cause and prefer fixes that apply to a class of workloads.
- Re-run correctness tests and report RAM or binary size trade-offs. Keep VM and native results separate. Use DaoMai for supported calculation scripts where it fits, and measure before reporting a speedup.
