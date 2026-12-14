---
layout: home
hero:
  name: system-ocr
  text: OCR của hệ điều hành, gọi từ Zig
  tagline: Vision trên macOS, Windows.Media.Ocr trên Windows, kèm bản WebAssembly cho trình duyệt. Bản port của @napi-rs/system-ocr, viết bằng Zig với napi-zig.
  image:
    src: /logo.svg
    alt: system-ocr
  actions:
    - theme: brand
      text: Bắt đầu
      link: /vi/guide/getting-started
    - theme: alt
      text: Mở Playground
      link: /vi/playground
    - theme: alt
      text: GitHub
      link: https://github.com/hunghg255/napi-zig-system-ocr
features:
  - icon: 🍎
    title: Vision trên macOS
    details: VNRecognizeTextRequest qua Objective-C runtime. Vision.framework được mở lúc chạy, nên build không cần SDK hay Xcode.
  - icon: 🪟
    title: Windows.Media.Ocr
    details: Gọi thẳng vtable COM của WinRT từ Zig, DLL nạp bằng LoadLibraryW. Đã chạy trên runner Windows của GitHub.
  - icon: 🌐
    title: Trên trình duyệt
    details: Bản wasm32-wasi chạy qua emnapi. Nhận dạng do TextDetector của trình duyệt làm; sắp xếp dòng, chuẩn hoá khung và ghép văn bản chạy trong Zig.
  - icon: 🔁
    title: Cùng API với napi-rs
    details: recognize(image, accuracy, preferredLangs, signal) → Promise<OcrResult>, enum số OcrAccuracy, hỗ trợ AbortSignal. File .d.ts sinh từ chính code Zig.
  - icon: 🛠️
    title: Cross-compile từ một máy
    details: Một lệnh `napi-zig build --all` trên Linux ra đủ darwin-x64, darwin-arm64, win32-x64, win32-arm64 và wasm32-wasi.
  - icon: 🧪
    title: Thử ngay
    details: Playground tải bản wasm thật. Nhận dạng ảnh, hoặc sửa detection và xem phần hậu xử lý Zig chạy.
---
