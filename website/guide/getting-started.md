# Getting started

## Requirements

- Node.js 18.17 or later.
- To build: [Zig 0.17](https://ziglang.org/download/) (napi-zig's toolchain).
- To recognize text: macOS 10.15+ or Windows 10+ for the system engine. On
  Windows, the OCR language pack for the language you ask for must be
  installed (English usually is). On Linux, and for languages the system
  engine lacks, the built-in [Tesseract](./tesseract) is used.

## Install

```sh
npm install @hunghg255/system-ocr
npx system-ocr-tessdata vi-VN en-US   # Tesseract models (Linux, or Vietnamese on Windows)
```

npm installs only the binary for your platform (`@hunghg255/system-ocr-darwin-arm64`,
`@hunghg255/system-ocr-linux-x64-gnu`, …). In browsers, bundlers pick the WebAssembly
build (`@hunghg255/system-ocr-wasm32-wasi`).

## Build from source

```sh
git clone https://github.com/hunghg255/napi-zig-system-ocr
cd napi-zig-system-ocr
npm install
npm run build          # this machine's binary + index.d.ts
npm run build:wasm     # the WebAssembly build
npm test
```

`npx napi-zig build --all` cross-compiles every target in `package.json`
(`darwin-x64`, `darwin-arm64`, `win32-x64`, `win32-arm64`, `linux-x64-gnu`,
`linux-arm64-gnu`, `wasm32-wasi`)
from any OS; `npx napi-zig artifacts` then lays out the per-platform npm
packages.

## First recognition

```js
import { recognize, OcrAccuracy } from '@hunghg255/system-ocr'

const result = await recognize('receipt.png')
console.log(result.text)

for (const line of result.lines) {
  console.log(line.text, line.confidence, line.boundingBox)
}
```

`image` is a file path or the image's bytes (`Buffer`, `Uint8Array`,
`ArrayBuffer`):

```js
import { readFile } from 'node:fs/promises'

const bytes = await readFile('page.jpg')
const fr = await recognize(bytes, OcrAccuracy.Accurate, ['fr-FR'])
```

Cancel with an `AbortSignal`:

```js
const controller = new AbortController()
setTimeout(() => controller.abort(), 2000)
await recognize('big-scan.png', OcrAccuracy.Accurate, null, controller.signal)
```

The work runs on the libuv thread pool: the event loop is never blocked.

## Next

- [API reference](./api): every export and its types.
- [Browser & WebAssembly](./browser): OCR in a web page.
- [Playground](/playground): try it without installing anything.
