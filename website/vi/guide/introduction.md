# system-ocr là gì?

`@hunghg255/system-ocr` nhận dạng chữ trong ảnh bằng chính engine OCR có sẵn trong hệ
điều hành, gọi từ Node.js. Đây là bản port của
[`@napi-rs/system-ocr`](https://github.com/Brooooooklyn/system-ocr) (Rust)
sang **Zig**, xây bằng [napi-zig](https://hunghg255.github.io/napi-zig/vi/).

| Nền tảng | Engine | Zig gọi tới bằng cách |
| --- | --- | --- |
| macOS 10.15+ (x64, arm64) | Vision, `VNRecognizeTextRequest` | Objective-C runtime (`objc_msgSend`), `dlopen` Vision.framework |
| Windows 10+ (x64, arm64) | `Windows.Media.Ocr` | ABI của WinRT (vtable COM), `LoadLibraryW` combase / shcore / shlwapi |
| Trình duyệt (`wasm32-wasi`) | `TextDetector` của trình duyệt | Zig trong wasm làm phần hậu xử lý |
| Linux và khác | không có | `recognize` reject với `code: 'UnsupportedPlatform'` |

Không kèm engine nào: không phải tải model, không phải huấn luyện. Chất
lượng bằng đúng OCR của hệ điều hành, và addon rất nhỏ (khoảng 100 KB trên
macOS).

## Vì sao port sang Zig?

- **Một máy build.** Không link gì lúc build (không Xcode, không Swift,
  không Windows SDK), nên mọi target đều cross-compile được từ Linux.
- **Cùng API.** Code đang dùng `@napi-rs/system-ocr` chạy nguyên: cùng hàm,
  cùng giá trị enum, cùng dạng kết quả.
- **Có bản cho trình duyệt.** Phần không phụ thuộc nền tảng (sắp xếp dòng,
  chuẩn hoá khung) là Zig thuần, chạy được dưới dạng WebAssembly.

## Khác với bản Rust

- Chưa port nhánh `RecognizeDocumentsRequest` của macOS 26 (bản gốc dùng
  một sidecar Swift): macOS luôn dùng `VNRecognizeTextRequest`, nhánh
  "legacy" của bản gốc, hỗ trợ cả `Fast` và `Accurate`.
- Trên Windows, `BitmapDecoder.CreateAsync` tự nhận định dạng ảnh thay vì
  đoán theo magic bytes.
- Thêm các export: `engine()`, `fromTextDetections()`, `normalizedBoundingBox()`.
