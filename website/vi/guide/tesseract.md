# Engine Tesseract

Bản native có kèm **Tesseract 5.5.5** (Apache-2.0) và Leptonica (BSD-2-Clause),
build từ mã nguồn bằng Zig (`third_party/tesseract.zig`) và link tĩnh. Không
cần cài gói gì của hệ thống. Nhờ vậy có:

- **OCR trên Linux**, nơi không có engine của hệ điều hành;
- **Tiếng Việt và hơn 100 ngôn ngữ khác** ở nơi engine hệ điều hành không có,
  ví dụ Windows.Media.Ocr không có tiếng Việt.

## Model ngôn ngữ

Mỗi ngôn ngữ cần một model (`vie.traineddata`, `eng.traineddata`…). Model không
được gói kèm, nên cần tải về:

```sh
npx system-ocr-tessdata vi-VN en-US     # tessdata_fast: vie 0,5 MB, eng 4 MB
npx system-ocr-tessdata vi-VN --best    # tessdata_best: nặng hơn, chậm hơn
npx system-ocr-tessdata --list          # các model system-ocr tìm thấy
```

```js
import { downloadModels } from '@hunghg255/system-ocr/tessdata'
await downloadModels(['vi-VN', 'en-US'])
```

Thứ tự tìm model:

1. `options.tessdata`;
2. `$SYSTEM_OCR_TESSDATA`;
3. `$TESSDATA_PREFIX`;
4. thư mục cache của lệnh tải (`cacheDir()`);
5. các chỗ cài phổ biến, ví dụ `/usr/share/tesseract-ocr/5/tessdata` hay
   `C:\Program Files\Tesseract-OCR\tessdata`.

## Chọn engine

```js
await recognize(image, null, ['vi-VN'])                                 // 'auto'
await recognize(image, null, ['vi-VN'], null, { engine: 'tesseract' })
await recognize(image, null, ['vi-VN'], null, { engine: 'system' })
```

Với `'auto'` (mặc định), engine của hệ điều hành được dùng nếu nó có đủ các
ngôn ngữ được yêu cầu. Ngôn ngữ được so theo mã chính, nên `vi-VN` khớp với
`vi-VT` của Vision. Nếu không đủ thì dùng Tesseract:

| | `['en-US']` | `['vi-VN']` |
| --- | --- | --- |
| macOS | Vision | Vision |
| Windows | Windows.Media.Ocr | Tesseract |
| Linux | Tesseract | Tesseract |

`makeSearchablePdf` và `system-ocr-pdf` nhận cùng tuỳ chọn `engine` và
`tessdata` (`--engine`, `--tessdata`).

## Kết quả

Tesseract trả về từng dòng kèm khung và độ tin cậy (0..1), giống các engine
hệ điều hành. Với phiếu khám giả trong `test/fixtures/scan-vi.pdf`, dùng
`tessdata_fast` trên Linux:

- khoảng 0,3 giây mỗi trang (300 dpi);
- đọc đúng mọi dòng trừ một chữ: "Chấn đoán" thay vì "Chẩn đoán";
- `tessdata_best` sai đúng chữ đó, chậm gấp đôi, và thêm một dấu chấm thừa.

Cũng trang đó, Vision trên macOS đọc đúng hoàn toàn.

## Trên trình duyệt (WebAssembly)

Bản `wasm32-wasi` cũng có Tesseract (file `.wasm` 2,3 MB). Ở đó Tesseract
chạy trong Web Worker, vì WebAssembly ở đây không có thread, nên trang không
bị đơ. Ảnh không rời khỏi trang. Chỉ có model được tải về, một lần, từ
`tessdata_fast` trên GitHub, và trình duyệt giữ chúng trong Cache Storage.

```js
import { createTesseractRecognizer } from '@hunghg255/system-ocr/tesseract-browser'

const ocr = createTesseractRecognizer({
  // tuỳ chọn: chỗ để model ({name} -> vie, eng, ...)
  // modelUrl: '/models/{name}.traineddata',
  onProgress: ({ model, loaded, total }) => console.log(model, loaded, total),
})
const { text, lines } = await ocr.recognize(fileInput.files[0], null, ['vi-VN'])
ocr.terminate()
```

`recognize` nhận File hoặc Blob, URL, bytes ảnh, `ImageBitmap`, `ImageData`,
canvas hoặc `<img>`. Kết quả là cùng `OcrResult` như trên Node.js. Khi truyền
`AbortSignal`, abort sẽ dừng worker; lần gọi sau tự tạo worker mới.
`preload(['vi-VN'])` tải model trước. `loadModel('vie', bytes)` dùng model
bạn đã có sẵn.

`recognize` của `'@hunghg255/system-ocr'` trên trình duyệt dùng `TextDetector` nếu trình
duyệt có bản chạy được, nếu không thì dùng Tesseract. Muốn luôn dùng
Tesseract thì truyền `{ engine: 'tesseract' }` làm tham số thứ năm.

Các hàm nền dùng được cả khi không có worker, trên mọi bản build (chúng chặn
thread đang gọi):

| Export | Chức năng |
| --- | --- |
| `tesseractLoadModel(name, bytes)` | Nạp model từ bytes. Trên WebAssembly đây là cách duy nhất để có model. |
| `tesseractRecognizeSync(bytes, langs?)` | Nhận dạng ảnh đã mã hoá (PNG, JPEG, BMP, GIF). |
| `tesseractRecognizePixelsSync(rgba, width, height, langs?)` | Nhận dạng pixel RGBA, ví dụ `ImageData`. |
| `tesseractLoadedModels()` | Liệt kê các model đã nạp từ bytes. |

Tốc độ: khoảng 0,5 giây mỗi trang trong Chromium với phiếu khám tiếng Việt ở
150 dpi, mọi dòng đều đúng (kể cả "Chẩn đoán"). Gần bằng bản native.

## Giới hạn

- Mỗi binary native nặng thêm 4–6 MB. Muốn build không kèm Tesseract thì dùng
  `zig build -Dtesseract=false`.
- Ảnh được giải mã bằng stb_image: PNG, JPEG, BMP, GIF (không có TIFF).
- `accuracy` không có tác dụng với Tesseract; muốn chính xác hơn thì chọn
  model `--best`.
- Trên trình duyệt phải tải model (khoảng 1–4 MB mỗi ngôn ngữ với `tessdata_fast`).
- Không nhận được chữ viết tay.
