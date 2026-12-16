# Tham chiếu API

Các khai báo dưới đây được napi-zig sinh ra từ mã nguồn Zig (`src/lib.zig`).

## `recognize`

```ts
function recognize(
  image: string | Uint8Array,
  accuracy?: OcrAccuracy | null,
  preferredLangs?: string[] | null,
  signal?: AbortSignal | null,
): Promise<OcrResult>
```

| Tham số | Ý nghĩa |
| --- | --- |
| `image` | Đường dẫn file, hoặc ảnh đã mã hoá (`Buffer`, `Uint8Array`, `ArrayBuffer`). Dữ liệu được copy một lần nên có thể dùng lại buffer ngay. |
| `accuracy` | `OcrAccuracy.Accurate` (mặc định) hoặc `OcrAccuracy.Fast`. Bỏ qua trên Windows. |
| `preferredLangs` | Thẻ BCP 47, vd. `['en-US', 'vi-VN']`. Mặc định `['en-US']` trên macOS (từ macOS 13 Vision còn tự nhận diện ngôn ngữ). Trên Windows chỉ dùng phần tử đầu; không truyền thì dùng ngôn ngữ của tài khoản người dùng. |
| `signal` | Huỷ tác vụ: promise reject với `AbortError`. Trên Windows thao tác WinRT đang chạy cũng bị huỷ. |

### Lỗi

Promise reject với một `Error` có `code` cho biết lỗi gì:

| `code` | Khi nào |
| --- | --- |
| `NoTextRecognized` | Engine không tìm thấy chữ. |
| `VisionError` | Vision lỗi (message là `localizedDescription` của Vision, vd. file không đọc được). |
| `VisionUnavailable` | Không nạp được Vision.framework (macOS cũ hơn 10.15). |
| `CouldNotOpenFile`, `CouldNotRecognizeFile` | Windows: không mở được đường dẫn, hoặc dữ liệu không phải ảnh mà codec giải mã được. |
| `LanguageNotAvailable` | Windows: không có engine OCR cho ngôn ngữ yêu cầu (cần cài gói ngôn ngữ). |
| `WindowsError` | Lỗi WinRT khác; message kèm `HRESULT`. |
| `UnsupportedPlatform` | Hệ điều hành không có OCR hệ thống (Linux, FreeBSD, …). |

Truyền sai kiểu tham số sẽ ném `TypeError` ngay lập tức.

## Kiểu dữ liệu

```ts
export declare enum OcrAccuracy {
  Fast = 0,
  Accurate = 1,
}

export interface OcrResult {
  /** Văn bản đã định dạng; không chắc bằng các dòng ghép lại. */
  text: string
  /** Trung bình độ tin cậy trên macOS; luôn 1.0 trên Windows và trình duyệt. */
  confidence: number
  /** Các dòng theo thứ tự đọc. */
  lines: OcrLine[]
}

export interface OcrLine {
  text: string
  confidence: number
  boundingBox: OcrBoundingBox
}

/** Chuẩn hoá theo ảnh (0..1), gốc ở góc trên-trái. */
export interface OcrBoundingBox {
  x: number
  y: number
  width: number
  height: number
}
```

Vẽ khung lên ảnh `width × height` pixel:
`x * width, y * height, box.width * width, box.height * height`.

## Export bổ sung

### `engine(): string`

`'vision'`, `'windows.media.ocr'`, hoặc `'tesseract'` nếu không có engine hệ
thống (Linux).

### `tesseractVersion(): string | null`

`'5.5.5'`, hoặc `null` với bản build không có Tesseract (`-Dtesseract=false`).

### `tesseractLanguages(tessdata?: string | null): string[]`

Các model Tesseract tìm thấy, ví dụ `['eng', 'vie']`. Trên WebAssembly là các
model đã nạp bằng `tesseractLoadModel`.

### `tesseractModelName(tag: string): string`

`'vi-VN'` → `'vie'`, `'zh-Hant'` → `'chi_tra'`.

### `tesseractLoadModel(name: string, bytes: Uint8Array): void`

Nạp model từ bytes (`vie.traineddata` → `'vie'`). Model nạp kiểu này được ưu
tiên hơn các thư mục tessdata. Trên WebAssembly đây là cách duy nhất để có
model.

### `tesseractLoadedModels(): string[]`

Các model đã nạp bằng `tesseractLoadModel`.

### `tesseractRecognizeSync(image: Uint8Array, preferredLangs?, tessdata?): OcrResult`

Chạy Tesseract trên thread đang gọi, với ảnh đã mã hoá. Trên Node.js nên dùng
`recognize`. Trên trình duyệt hãy gọi từ worker, như
[`tesseract-browser.mjs`](./tesseract#tren-trinh-duyet-webassembly) làm.

### `tesseractRecognizePixelsSync(pixels, width, height, preferredLangs?, tessdata?): OcrResult`

Giống hàm trên, nhưng nhận pixel RGBA (`ImageData.data`). Pixel trong suốt
được coi là màu trắng.

### `fromTextDetections(detections, imageWidth, imageHeight): OcrResult`

Tạo `OcrResult` từ các khung theo pixel, thứ tự bất kỳ (thứ
`TextDetector.detect()` trả về, hoặc engine khác):

```ts
interface TextDetection {
  rawValue: string
  boundingBox: { x: number; y: number; width: number; height: number }
}
```

Các detection được gom thành hàng (thuộc một hàng khi tâm theo chiều dọc
cách tâm của phần tử đầu hàng không quá nửa chiều cao), hàng đọc từ trên
xuống, trong hàng từ trái sang; khung được kẹp và chuẩn hoá. Ném
`NoTextRecognized` khi không còn gì. Thử trong [playground](/vi/playground).

### `normalizedBoundingBox(left, top, right, bottom): OcrBoundingBox | null`

Kẹp các cạnh đã tính theo tỉ lệ ảnh; `null` khi hình học suy biến hoặc
không hữu hạn.

## Export cho trình duyệt

Xem [Trình duyệt & WebAssembly](./browser): `recognize`, `isSupported`,
`createRecognizer`. Tesseract trong Web Worker:
[`createTesseractRecognizer`](./tesseract#tren-trinh-duyet-webassembly)
(`@hunghg255/system-ocr/tesseract-browser`).
