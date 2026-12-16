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
| Trình duyệt (wasm32-wasi) | Tesseract 5 biên dịch ra wasm, chạy trong Web Worker; hoặc `TextDetector` của trình duyệt | Model tải một lần từ tessdata_fast; ảnh không rời trang |
| Linux (x64, arm64) + mọi nền tảng native | **Tesseract 5.5.5** build từ mã nguồn, link tĩnh | `third_party/tesseract.zig` biên dịch Tesseract + Leptonica bằng `zig c++`, gọi qua C API |

Không link framework / import library nào lúc build, nên **mọi target
cross-compile được từ một máy Linux** (không cần Xcode, Swift hay Windows SDK):

```sh
npm install
npx napi-zig build --all     # darwin-x64/arm64, win32-x64/arm64, linux-x64/arm64-gnu, wasm32-wasi
npm test                     # node:test (+ Chromium headless nếu có Playwright)
zig build test               # unit test Zig (hình học bbox, thứ tự dòng)
```

## API

Giống hệt bản napi-rs (`index.d.ts` sinh tự động):

```ts
import { recognize, OcrAccuracy } from '@hunghg255/system-ocr'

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

## Tesseract: tiếng Việt trên Windows, OCR trên Linux

Bản native có kèm **Tesseract 5.5.5** (Apache-2.0) và Leptonica (BSD), build từ
mã nguồn bằng Zig rồi link tĩnh vào addon. Nhờ đó có tiếng Việt và hơn 100
ngôn ngữ khác ở nơi engine của hệ điều hành không có, ví dụ Windows.Media.Ocr
không đọc được tiếng Việt, còn Linux thì không có engine nào.

```sh
npx system-ocr-tessdata vi-VN en-US     # tải vie + eng (tessdata_fast, ~5 MB) vào thư mục cache
npx system-ocr-tessdata --list          # các model tìm thấy
```

```js
await recognize(img, null, ['vi-VN'])                                   // 'auto': Vision trên macOS, Tesseract trên Windows/Linux
await recognize(img, null, ['vi-VN'], null, { engine: 'tesseract' })    // ép dùng Tesseract
await recognize(img, null, ['vi-VN'], null, { tessdata: '/srv/tessdata' })
```

`engine: 'auto'` (mặc định) dùng engine hệ điều hành nếu nó có đủ ngôn ngữ được
yêu cầu, không thì dùng Tesseract. Model được tìm lần lượt ở `tessdata`,
`$SYSTEM_OCR_TESSDATA`, `$TESSDATA_PREFIX`, thư mục cache của
`system-ocr-tessdata`, rồi các chỗ cài phổ biến (`/usr/share/tesseract-ocr/5/tessdata`...).
Mỗi binary nặng thêm khoảng 4–6 MB; build không kèm Tesseract thì dùng
`zig build -Dtesseract=false`.

Phiếu khám tiếng Việt mẫu (`test/fixtures/scan-vi.pdf`, dữ liệu giả) đọc bằng
`tessdata_fast` mất khoảng 0,3 s/trang trên Linux. Kết quả đúng gần hết, sai một
chữ ("Chấn đoán" thay vì "Chẩn đoán"); Vision trên macOS đọc đúng hoàn toàn.

## PDF scan → bôi đen, copy được (dùng với EmbedPDF)

Chèn lớp chữ vô hình (kết quả OCR) vào PDF dạng ảnh. Trang trông y nguyên, còn EmbedPDF hay bất kỳ trình xem nào cũng bôi đen, copy và tìm kiếm được.

```sh
npm i @hunghg255/system-ocr @embedpdf/pdfium
npx system-ocr-pdf scan.pdf --lang vi-VN     # -> scan.ocr.pdf
npx system-ocr-pdf --languages               # các ngôn ngữ máy này đọc được
```

```js
import { makeSearchablePdf } from '@hunghg255/system-ocr/searchable-pdf'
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
import { recognize, isSupported } from '@hunghg255/system-ocr'   // bundler, điều kiện "browser"
if (isSupported()) console.log((await recognize(fileInput.files[0])).text)
```

**Tesseract trong trình duyệt.** Bản wasm có sẵn Tesseract (`.wasm` 2,3 MB),
chạy trong Web Worker. Model tải một lần từ `tessdata_fast` rồi được lưu trong
Cache Storage. Phiếu khám tiếng Việt mất khoảng 0,5 giây mỗi trang trong
Chromium:

```js
import { createTesseractRecognizer } from '@hunghg255/system-ocr/tesseract-browser'
const ocr = createTesseractRecognizer()
const { text, lines } = await ocr.recognize(file, null, ['vi-VN'])
```

`recognize` của `'@hunghg255/system-ocr'` trên trình duyệt tự dùng Tesseract khi không có
`TextDetector`. Xem [Engine Tesseract](https://hunghg255.github.io/napi-zig-system-ocr/vi/guide/tesseract#tren-trinh-duyet-webassembly).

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
| Chromium headless: Tesseract wasm trong Web Worker đọc phiếu khám tiếng Việt, abort | ✅ |
| Chromium + cờ trên Linux → lỗi `TextDetectorUnavailable` rõ ràng | ✅ |
| OCR thật trên macOS arm64 (Vision, Accurate + Fast) và Windows x64 (Windows.Media.Ocr), Node 22 & 24 | ✅ GitHub Actions (`macos-latest`, `windows-latest`) |
| Tesseract: build chéo đủ 6 target native từ Linux; OCR tiếng Việt trên Linux | ✅ |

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
src/tesseract.zig   engine Tesseract: tìm model, giải mã ảnh (stb_image), pool engine, AbortSignal
src/tesseract_languages.zig  BCP 47 -> tên model Tesseract (+ test)
third_party/        tesseract.zig (build Tesseract + Leptonica), stb_image,
                    tess_memory.cpp (nạp model từ bộ nhớ), wasm/ (shim libc++ cho wasm32-wasi)
tessdata.mjs        tải model Tesseract (bin/system-ocr-tessdata.mjs)
browser-ocr.mjs     recognize() cho trình duyệt (TextDetector)
tesseract-browser.mjs, tesseract-worker.mjs  Tesseract wasm trong Web Worker
demo/               trang demo wasm
test/               node:test, wasm, Chromium (Playwright)
```

## English

A Zig port of `@napi-rs/system-ocr` built with napi-zig: same JS API
(`recognize`, `OcrAccuracy`, `OcrResult`), Vision on macOS through the
Objective-C runtime, `Windows.Media.Ocr` on Windows through raw WinRT COM,
everything loaded at run time so all targets cross-compile from Linux. The
`wasm32-wasi` build runs in browsers. WebAssembly cannot reach the OS OCR, so
it recognizes with Tesseract compiled to WebAssembly, run in a Web Worker
(`@hunghg255/system-ocr/tesseract-browser`; the models are downloaded once from
tessdata_fast). It can also use the browser's `TextDetector` (experimental,
Chromium on macOS/Windows/ChromeOS/Android), with the Zig code doing the
post-processing. Native OCR on macOS/Windows is exercised by CI only.

Native builds also link Tesseract 5.5.5 and Leptonica, compiled from source
with Zig (`third_party/tesseract.zig`): OCR on Linux, and Vietnamese and 100+
other languages where the system engine lacks them (`engine: 'auto'`, the
default). Models: `npx system-ocr-tessdata vi-VN en-US`.

Test images in `test/fixtures` come from the upstream project (MIT).
