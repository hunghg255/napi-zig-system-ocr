# What is system-ocr?

`@hunghg255/system-ocr` recognizes text in images with the OCR engine the operating
system already ships, from Node.js. It is a port of
[`@napi-rs/system-ocr`](https://github.com/Brooooooklyn/system-ocr) (Rust)
to **Zig**, built with [napi-zig](https://hunghg255.github.io/napi-zig/).

| Platform | Engine | How Zig reaches it |
| --- | --- | --- |
| macOS 10.15+ (x64, arm64) | Vision, `VNRecognizeTextRequest` | Objective-C runtime (`objc_msgSend`), `dlopen` of Vision.framework |
| Windows 10+ (x64, arm64) | `Windows.Media.Ocr` | WinRT ABI (COM vtables), `LoadLibraryW` of combase / shcore / shlwapi |
| Browsers (`wasm32-wasi`) | the browser's `TextDetector` | Zig in wasm does the post-processing |
| Linux and others | none | `recognize` rejects with `code: 'UnsupportedPlatform'` |

No engine is bundled: there is no model to download and nothing to
train. The result is as good as the system's OCR, and the addon stays small
(about 100 KB on macOS).

## Why a Zig port?

- **One build machine.** Nothing is linked at build time (no Xcode, no Swift,
  no Windows SDK), so every target cross-compiles from Linux.
- **Same API.** Existing code that imports `@napi-rs/system-ocr` works
  unchanged: same function, same enum values, same result shape.
- **A browser build.** The platform-independent part (ordering lines,
  normalizing boxes) is plain Zig and runs as WebAssembly too.

## Differences from the Rust package

- The macOS 26 `RecognizeDocumentsRequest` path (a Swift sidecar in the
  original) is not ported: macOS always uses `VNRecognizeTextRequest`, the
  original's "legacy" path, which handles `Fast` and `Accurate`.
- On Windows, `BitmapDecoder.CreateAsync` detects the image format itself
  instead of guessing it from magic bytes.
- Extra exports: `engine()`, `fromTextDetections()`, `normalizedBoundingBox()`.
