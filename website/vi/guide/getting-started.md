# Bắt đầu

## Yêu cầu

- Node.js 18.17 trở lên.
- Để build: [Zig 0.17](https://ziglang.org/download/) (toolchain của napi-zig).
- Để nhận dạng bằng engine hệ thống: macOS 10.15+ hoặc Windows 10+. Trên
  Windows cần cài gói ngôn ngữ OCR cho ngôn ngữ bạn yêu cầu (tiếng Anh thường
  có sẵn). Trên Linux, và với ngôn ngữ mà engine hệ thống không có, thư viện
  dùng [Tesseract](./tesseract) đi kèm.

## Cài đặt

```sh
npm install @hunghg255/system-ocr
npx system-ocr-tessdata vi-VN en-US   # model Tesseract (Linux, hoặc tiếng Việt trên Windows)
```

npm chỉ cài binary cho nền tảng của bạn (`@hunghg255/system-ocr-darwin-arm64`,
`@hunghg255/system-ocr-linux-x64-gnu`, …). Trên trình duyệt, bundler chọn bản
WebAssembly (`@hunghg255/system-ocr-wasm32-wasi`).

## Build từ mã nguồn

```sh
git clone https://github.com/hunghg255/napi-zig-system-ocr
cd napi-zig-system-ocr
npm install
npm run build          # binary cho máy hiện tại + index.d.ts
npm run build:wasm     # bản WebAssembly
npm test
```

`npx napi-zig build --all` cross-compile mọi target trong `package.json`
(`darwin-x64`, `darwin-arm64`, `win32-x64`, `win32-arm64`, `linux-x64-gnu`,
`linux-arm64-gnu`, `wasm32-wasi`)
từ bất kỳ hệ điều hành nào; sau đó `npx napi-zig artifacts` tạo các gói npm
theo nền tảng.

## Lần nhận dạng đầu tiên

```js
import { recognize, OcrAccuracy } from '@hunghg255/system-ocr'

const result = await recognize('hoa-don.png')
console.log(result.text)

for (const line of result.lines) {
  console.log(line.text, line.confidence, line.boundingBox)
}
```

`image` là đường dẫn file hoặc nội dung ảnh (`Buffer`, `Uint8Array`,
`ArrayBuffer`):

```js
import { readFile } from 'node:fs/promises'

const bytes = await readFile('trang.jpg')
const vi = await recognize(bytes, OcrAccuracy.Accurate, ['vi-VN'])
```

Huỷ bằng `AbortSignal`:

```js
const controller = new AbortController()
setTimeout(() => controller.abort(), 2000)
await recognize('scan-lon.png', OcrAccuracy.Accurate, null, controller.signal)
```

Việc nhận dạng chạy trên thread pool của libuv: event loop không bị chặn.

## Tiếp theo

- [Tham chiếu API](./api): mọi export và kiểu dữ liệu.
- [Trình duyệt & WebAssembly](./browser): OCR trong trang web.
- [Playground](/vi/playground): thử ngay, không cần cài gì.
