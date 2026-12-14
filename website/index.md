---
layout: home
hero:
  name: system-ocr
  text: The OS's own OCR, from Zig
  tagline: Vision on macOS, Windows.Media.Ocr on Windows, a WebAssembly build for browsers. A port of @napi-rs/system-ocr written in Zig with napi-zig.
  image:
    src: /logo.svg
    alt: system-ocr
  actions:
    - theme: brand
      text: Get started
      link: /guide/getting-started
    - theme: alt
      text: Open the playground
      link: /playground
    - theme: alt
      text: GitHub
      link: https://github.com/hunghg255/napi-zig-system-ocr
features:
  - icon: 🍎
    title: Vision on macOS
    details: VNRecognizeTextRequest through the Objective-C runtime. Vision.framework is opened at run time, so no SDK or Xcode is needed to build.
  - icon: 🪟
    title: Windows.Media.Ocr
    details: Raw WinRT COM vtables in Zig, DLLs loaded with LoadLibraryW. Tested on GitHub's Windows runners.
  - icon: 🌐
    title: In the browser
    details: The wasm32-wasi build runs through emnapi. Recognition comes from the browser's TextDetector; ordering, box normalization and formatting run in Zig.
  - icon: 🔁
    title: Same API as napi-rs
    details: recognize(image, accuracy, preferredLangs, signal) → Promise<OcrResult>, the numeric OcrAccuracy enum, AbortSignal support. The .d.ts is generated from the Zig source.
  - icon: 🛠️
    title: Cross-compiles from one machine
    details: One `napi-zig build --all` on Linux produces darwin-x64, darwin-arm64, win32-x64, win32-arm64 and wasm32-wasi.
  - icon: 🧪
    title: Try it now
    details: The playground loads the real wasm build. Recognize an image, or edit detections and watch the Zig post-processing run.
---
