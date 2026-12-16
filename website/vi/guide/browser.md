# Trình duyệt & WebAssembly

## OCR của hệ điều hành có chạy trên trình duyệt được không?

Không trực tiếp. Trang web, và WebAssembly bên trong nó, không gọi được
Vision hay `Windows.Media.Ocr`: sandbox của trình duyệt không mở API hệ
điều hành. Bản wasm single-thread cũng không có worker thread cho `Async`
của napi-zig. Vì vậy trong wasm, `recognize` của addon ném `UseBrowserOcr`.

Thứ trình duyệt có là **`TextDetector` của Shape Detection API**. Trong
Chromium nó dùng chính các engine đó — Vision trên macOS,
`Windows.Media.Ocr` trên Windows — cùng backend của ChromeOS và Android.

| Trình duyệt | `TextDetector` |
| --- | --- |
| Chrome / Edge trên macOS, Windows, ChromeOS, Android | sau cờ `chrome://flags/#enable-experimental-web-platform-features` |
| Chromium trên Linux | có object khi bật cờ, nhưng `detect()` reject: *Text Detection not implemented* |
| Firefox, Safari | chưa có |

## Bản trình duyệt hoạt động thế nào

```
ảnh ──createImageBitmap──▶ ImageBitmap ──TextDetector.detect()──▶ khung pixel, thứ tự bất kỳ
                                                                      │
                     OcrResult ◀── fromTextDetections (Zig, wasm) ◀───┘
```

`browser-ocr.mjs` giải mã ảnh, chạy detector rồi đưa kết quả thô sang code
Zig đã biên dịch ra `wasm32-wasi`; Zig xếp chúng thành hàng, chuẩn hoá khung
và ghép văn bản. Kết quả cùng dạng với bản native.

## Cách dùng

Với bundler (Vite, webpack, Rollup, esbuild), entry `browser` của package
được dùng tự động:

```js
import { recognize, isSupported, OcrAccuracy } from '@hunghg255/system-ocr'

if (isSupported()) {
  const { text, lines } = await recognize(fileInput.files[0])
}
```

`image` có thể là URL (sẽ fetch), `Blob`/`File`, bytes, hoặc bất cứ thứ gì
`createImageBitmap` nhận (`<img>`, `<canvas>`, `ImageBitmap`, …).

Không dùng entry của package thì tự tải bản wasm và ghép:

```js
import { load } from '@hunghg255/system-ocr/wasm32-wasi/load'
import { createRecognizer } from '@hunghg255/system-ocr/browser-ocr.mjs'

const addon = await load()
const { recognize } = createRecognizer(addon)
```

### Dùng detector của riêng bạn

Khi không có `TextDetector`, truyền bất kỳ object nào có
`detect(ImageBitmap) → Promise<{ rawValue, boundingBox }[]>` — một engine
OCR bằng WebAssembly, hay gọi lên server — mà vẫn giữ nguyên định dạng kết quả:

```js
const { recognize } = createRecognizer(addon, {
  detector: {
    async detect(bitmap) {
      const res = await fetch('/api/ocr', { method: 'POST', body: await toPng(bitmap) })
      return res.json() // [{ rawValue, boundingBox: { x, y, width, height } }]
    },
  },
})
```

### Lỗi

| `code` | Khi nào |
| --- | --- |
| `TextDetectorUnavailable` | Không có `TextDetector`, hoặc có nhưng không có backend (Linux). `cause` giữ `NotSupportedError` của trình duyệt. |
| `NoTextRecognized` | Không phát hiện được gì. |
| `AbortError` (name) | `signal` đã huỷ. |

## Thử ngay

[Playground](/vi/playground) chạy đúng đoạn code này. Tab thứ hai chạy
`fromTextDetections` trên dữ liệu bạn tự sửa, dùng được ở mọi trình duyệt.
