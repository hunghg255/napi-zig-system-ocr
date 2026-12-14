# How it works

## The binding

`src/lib.zig` is ordinary Zig; `napi.module(@This())` turns its `pub`
declarations into the JS module and the `.d.ts`:

```zig
pub const OcrAccuracy = enum(u32) {
    Fast = 0,
    Accurate = 1,
    pub const napi_enum = .numeric; // export declare enum, like napi-rs
};

pub fn recognize(
    env: napi.Env,
    alloc: std.mem.Allocator,
    image: napi.Typed(napi.Value, "string | Uint8Array"),
    accuracy: ?OcrAccuracy,
    preferredLangs: ?[]const []const u8,
    signal: ?napi.AbortSignal,
) !napi.Async(napi.Result(OcrResult)) {
    const job = try makeJob(env, alloc, image.value, accuracy, preferredLangs);
    return napi.Async(napi.Result(OcrResult)).spawn(recognizeWork, .{job}).cancelOn(signal);
}
```

- The input is copied into a `Job` marked `napi_task_owned`: napi-zig frees
  it when the task ends, whether it resolved, rejected or was aborted.
- `recognizeWork` runs on the thread pool with a per-task arena (the result's
  strings live there until they are converted to JS) and a `CancelToken`.
- `napi.Result` rejects with a message and a `code` from the backend.

## macOS: Vision through the Objective-C runtime

No headers, no framework linking. On first use `src/macos.zig` opens
`libobjc.A.dylib` and `Vision.framework` with `dlopen`, then sends
messages through `objc_msgSend` cast to each method's C signature, built at
compile time from the argument types:

```zig
const request = send(id, rt, send(id, rt, try class(rt, "VNRecognizeTextRequest"), "alloc", .{}), "init", .{});
send(void, rt, request, "setRecognitionLevel:", .{level});
send(void, rt, request, "setMinimumTextHeight:", .{@as(f32, 0.008)});
const bbox = send(CGRect, rt, observation, "boundingBox", .{});
```

`CGRect` returns go through `objc_msgSend_stret` on x86_64 (a 32-byte
struct), plain `objc_msgSend` on arm64. Image bytes are wrapped with
`dataWithBytesNoCopy:` — the job owns them until the task is over. Vision's
boxes have a bottom-left origin; they are flipped and clamped.

## Windows: WinRT through COM vtables

`src/windows.zig` loads `combase.dll`, `shcore.dll` and `shlwapi.dll` with
`LoadLibraryW` and calls WinRT through its ABI: interface IDs and vtable
slots from the Windows metadata.

1. `SHCreateStreamOnFileEx` (path) or `SHCreateMemStream` (bytes) →
   `CreateRandomAccessStreamOverStream` → `IRandomAccessStream`.
2. `BitmapDecoder.CreateAsync` → `GetSoftwareBitmapAsync` → `SoftwareBitmap`.
3. `OcrEngine.TryCreateFromLanguage` (or the user profile languages) →
   `RecognizeAsync`.
4. Lines and words from `IVectorView`; each line's box is the union of its
   words, rotated back by `TextAngle` and normalized.

Async operations are awaited by polling `IAsyncInfo.Status`; an aborted
task calls `IAsyncInfo.Cancel`.

## Shared geometry

`src/geometry.zig` (pure Zig, unit-tested with `zig build test`, the tests
ported from the Rust crate) normalizes and rotates boxes for every backend,
and `src/browser.zig` turns `TextDetector` output into an `OcrResult`. Both
compile to wasm unchanged.

## Building and testing

| | |
| --- | --- |
| `zig build test` | Zig unit tests |
| `npm test` | Node.js tests: real OCR on macOS / Windows, the wasm build, headless Chromium (with Playwright) |
| CI | builds every target on Linux, tests on `ubuntu`, `macos` (arm64, and x64 under Rosetta) and `windows` |
