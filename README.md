# system-ocr (napi-zig)

Bản port của [`@napi-rs/system-ocr`](https://github.com/Brooooooklyn/system-ocr)
sang **Zig** với [napi-zig](https://github.com/hunghg255/napi-zig): OCR bằng
engine có sẵn của hệ điều hành, cùng API với bản Rust, kèm bản
**WebAssembly chạy trên trình duyệt**.

📖 **Docs + Playground:** <https://hunghg255.github.io/napi-zig-system-ocr/>
(mã nguồn trong `website/`, `cd website && npm install && npm run docs:dev`).

| Nền tảng | Engine | Cách gọi từ Zig |
| --- | --- | --- |
| macOS 10.15+ (x64, arm64) | Vision `VNRecognizeTextRequest` | Objective-C runtime (`objc_msgSend`), `dlopen` Vision.framework lúc chạy |
| Windows 10+ (x64, arm64) | `Windows.Media.Ocr` | WinRT ABI thô (vtable COM), `LoadLibraryW` combase/shcore/shlwapi lúc chạy |
| Trình duyệt (wasm32-wasi) | `TextDetector` (Shape Detection API) của trình duyệt | Zig/wasm xử lý kết quả; nhận dạng do trình duyệt làm |
| Linux, ... | không có | `recognize` reject với `code: 'UnsupportedPlatform'` |

Không link framework / import library nào lúc build, nên **mọi target
cross-compile được từ một máy Linux** (không cần Xcode, Swift hay Windows SDK):

```sh
npm install
npx napi-zig build --all     # darwin-x64, darwin-arm64, win32-x64, win32-arm64, wasm32-wasi
npm test                     # node:test (+ Chromium headless nếu có Playwright)
zig build test               # unit test Zig (hình học bbox, thứ tự dòng)
```

## API

Giống hệt bản napi-rs (`index.d.ts` sinh tự động):

```ts
import { recognize, OcrAccuracy } from 'system-ocr'

const result = await recognize('path/to/image.png')            // hoặc Buffer / Uint8Array
const fr = await recognize(bytes, OcrAccuracy.Accurate, ['fr'], abortController.signal)

for (const line of result.lines) {
  console.log(line.text, line.confidence, line.boundingBox)     // bbox chuẩn hoá 0..1, gốc trên-trái
}
```

```ts
export declare enum OcrAccuracy { Fast = 0, Accurate = 1 }
export declare function recognize(image: string | Uint8Array, accuracy?: OcrAccuracy | null,
  preferredLangs?: string[] | null, signal?: AbortSignal | null): Promise<OcrResult>
```

Thêm so với bản gốc: `engine()` (`'vision'` / `'windows.media.ocr'` / `'none'`),
`fromTextDetections(detections, width, height)` (phần hậu xử lý dùng chung với
trình duyệt) và `normalizedBoundingBox(...)`.

## PDF scan → bôi đen, copy được (dùng với EmbedPDF)

Chèn lớp chữ vô hình (kết quả OCR) vào PDF dạng ảnh. Trang trông y nguyên, còn EmbedPDF hay bất kỳ trình xem nào cũng bôi đen, copy và tìm kiếm được.

```sh
npm i system-ocr @embedpdf/pdfium
npx system-ocr-pdf scan.pdf --lang vi-VN     # -> scan.ocr.pdf
npx system-ocr-pdf --languages               # các ngôn ngữ máy này đọc được
```

```js
import { makeSearchablePdf } from 'system-ocr/searchable-pdf'
const { pdf, pages } = await makeSearchablePdf(buf, { preferredLangs: ['vi-VN'] })
```

Chi tiết xem trang [Searchable PDF](https://hunghg255.github.io/napi-zig-system-ocr/vi/guide/searchable-pdf).

## WebAssembly trên trình duyệt — chạy được không?

**Module wasm chạy được** (đã kiểm tra trong Chromium headless qua emnapi),
nhưng cần hiểu đúng giới hạn:

- WebAssembly **không gọi được** Vision hay Windows.Media.Ocr — sandbox của
  trình duyệt không cho chạm vào API hệ điều hành. Bản wasm single-thread
  cũng không có worker thread cho `napi.Async`. Vì vậy trên wasm,
  `recognize` của addon ném `UseBrowserOcr`.
- Thứ gần nhất với "system OCR" trên web là **`TextDetector`** (Shape
  Detection API): trên Chrome macOS/Windows nó chính là Vision /
  Windows.Media.Ocr ở phía dưới. Hiện vẫn nằm sau cờ
  `chrome://flags/#enable-experimental-web-platform-features`; trên Linux
  có object nhưng `detect()` báo *"Text Detection not implemented"*;
  Firefox/Safari chưa có.
- `browser-ocr.mjs` (entry `browser` của package) ghép hai nửa: giải mã ảnh
  bằng `createImageBitmap`, gọi `TextDetector`, rồi đưa kết quả thô sang Zig
  (`fromTextDetections`) để sắp xếp dòng, chuẩn hoá bbox, ghép text — kết
  quả cùng dạng `OcrResult` với bản native. Có thể truyền `detector` riêng
  (vd. một engine OCR wasm, hoặc gọi server) cho trình duyệt không có
  TextDetector.

```js
import { recognize, isSupported } from 'system-ocr'   // bundler, điều kiện "browser"
if (isSupported()) console.log((await recognize(fileInput.files[0])).text)
```

Demo: `npm run build:wasm && npm run demo` rồi mở
<http://localhost:5173/demo/> (chọn ảnh, vẽ bbox lên canvas).

## Trạng thái kiểm thử

| | Kết quả |
| --- | --- |
| Build 5 target từ Linux (Zig 0.17.1) | ✅ |
| Unit test Zig (port từ test Rust + test thứ tự dòng) | ✅ |
| Node.js trên Linux: binding, enum số, lỗi, `AbortSignal`, fallback wasm | ✅ |
| wasm32-wasi trong Node.js và qua loader trình duyệt | ✅ |
| Chromium headless: tải wasm, `createImageBitmap`, detector, Zig hậu xử lý, vẽ bbox | ✅ (detector giả lập — Linux không có backend) |
| Chromium + cờ trên Linux → lỗi `TextDetectorUnavailable` rõ ràng | ✅ |
| OCR thật trên macOS arm64 (Vision, Accurate + Fast) và Windows x64 (Windows.Media.Ocr), Node 22 & 24 | ✅ GitHub Actions (`macos-latest`, `windows-latest`) |

Khác biệt so với bản Rust: chưa port nhánh Swift sidecar
`RecognizeDocumentsRequest` (macOS 26+, cần `swiftc`); luôn dùng
`VNRecognizeTextRequest` như nhánh "legacy" của bản gốc. Trên Windows
`BitmapDecoder.CreateAsync` tự nhận định dạng ảnh thay vì đoán theo magic bytes.

## Cấu trúc

```
src/lib.zig         API xuất ra JS (napi.module), Job sở hữu input, Async + AbortSignal
src/types.zig       OcrResult / OcrLine / OcrBoundingBox / OcrAccuracy
src/geometry.zig    chuẩn hoá & xoay bbox (+ test)
src/macos.zig       Vision qua Objective-C runtime
src/windows.zig     Windows.Media.Ocr qua WinRT COM
src/browser.zig     TextDetector -> OcrResult (+ test), dùng cả ở wasm lẫn native
browser-ocr.mjs     recognize() cho trình duyệt
demo/               trang demo wasm
test/               node:test, wasm, Chromium (Playwright)
```

## English

A Zig port of `@napi-rs/system-ocr` built with napi-zig: same JS API
(`recognize`, `OcrAccuracy`, `OcrResult`), Vision on macOS through the
Objective-C runtime, `Windows.Media.Ocr` on Windows through raw WinRT COM,
everything loaded at run time so all targets cross-compile from Linux. The
`wasm32-wasi` build runs in browsers; since WebAssembly cannot reach the OS
OCR, recognition comes from the browser's `TextDetector` (experimental,
Chromium on macOS/Windows/ChromeOS/Android) and the Zig code does the
post-processing. Native OCR on macOS/Windows is exercised by CI only.

Test images in `test/fixtures` come from the upstream project (MIT).
