# Choose a host

If your program already reads the data, keep that code and move the expensive loop into an exported Zeus function. Use one call for a batch. For a standalone tool start with [the command line](/docs/getting-started#run-a-program).

## Where the data lives

| Host | Load a library | Arrays during a call | Failure |
|---|---|---|---|
| [Soli](/docs/soli) | `Zeus.load("stats")` | Copied for ordinary arrays | Catch the error |
| [Ruby](/docs/ruby) | `Zeus.load("./libstats.so")` | Packed into a native buffer | `Zeus::Error` |
| [Python](/docs/python) | `zeus.load("libstats.so")` | Compatible contiguous buffers are borrowed | `zeus.Error` |
| [C](/docs/c) | Include `stats.h` and link the library | Caller supplies a pointer and a length | Check the status code |
| [JavaScript](/docs/browser) | Import the generated module | Copied into WebAssembly memory | JavaScript exception |

In Ruby, a write to an output array is copied back even if a later operation fails. In Python, use a writable buffer for any output. In C, free returned strings and arrays with the library's own release function.

## Build and ship

For native applications, compile the library on a compatible system for each target OS and processor architecture. From the repository root on Linux, try the statistics example.

```bash
zeus build examples/stats.zs --lib -o libstats.so
```

Ship the shared library with your application. Only the build machine needs the compiler. C callers also need the generated header when they build. Use a fixed, trusted path for native libraries. Avoid `--native` when you distribute binaries to machines with different CPU features.

For the web, ship both the generated JavaScript and its matching `.wasm` file. Serve the latter as `application/wasm`. Check the [extra headers for threads](/docs/browser#several-cores) before deploying a parallel loop.

## Measure the boundary

Time the complete call with realistic data, including any copying. Compare [Ruby with and without YJIT](/docs/performance#calling-from-ruby) or [Soli with and without Zeus](/docs/performance#against-soli). Profile again after changing the batch size.
