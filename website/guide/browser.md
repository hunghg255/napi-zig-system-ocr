# Browser & WebAssembly

## Can the system OCR run in a browser?

Not directly. A web page, and the WebAssembly in it, cannot call Vision or
`Windows.Media.Ocr`: the browser sandbox does not expose OS APIs. The
single-threaded wasm build also has no worker threads for napi-zig's
`Async`. So in wasm the addon's own `recognize` throws `UseBrowserOcr`.

What browsers can offer is the **Shape Detection API's `TextDetector`**.
In Chromium it is backed by the very same engines — Vision on macOS,
`Windows.Media.Ocr` on Windows — plus ChromeOS and Android backends.

| Browser | `TextDetector` |
| --- | --- |
| Chrome / Edge on macOS, Windows, ChromeOS, Android | behind `chrome://flags/#enable-experimental-web-platform-features` |
| Chromium on Linux | the object exists with the flag, but `detect()` rejects: *Text Detection not implemented* |
| Firefox, Safari | not available |

## How the browser build works

```
image ──createImageBitmap──▶ ImageBitmap ──TextDetector.detect()──▶ pixel boxes, any order
                                                                        │
                       OcrResult ◀── fromTextDetections (Zig, wasm) ◀───┘
```

`browser-ocr.mjs` decodes the image, runs the detector and passes the raw
detections to the Zig code compiled to `wasm32-wasi`, which orders them
into rows, normalizes the boxes and formats the text. The result has the
same shape as the native one.

## Usage

With a bundler (Vite, webpack, Rollup, esbuild), the package's `browser`
entry is used automatically:

```js
import { recognize, isSupported, OcrAccuracy } from '@hunghg255/system-ocr'

if (isSupported()) {
  const { text, lines } = await recognize(fileInput.files[0])
}
```

`image` can be a URL (fetched), a `Blob`/`File`, bytes, or anything
`createImageBitmap` accepts (`<img>`, `<canvas>`, `ImageBitmap`, …).

Without the package entry, load the wasm build and wire it up yourself:

```js
import { load } from '@hunghg255/system-ocr/wasm32-wasi/load'
import { createRecognizer } from '@hunghg255/system-ocr/browser-ocr.mjs'

const addon = await load()
const { recognize } = createRecognizer(addon)
```

### Bring your own detector

Where there is no `TextDetector`, pass any object with
`detect(ImageBitmap) → Promise<{ rawValue, boundingBox }[]>` — a WebAssembly
OCR engine, a call to your server — and keep the same result format:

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

### Errors

| `code` | When |
| --- | --- |
| `TextDetectorUnavailable` | No `TextDetector`, or one without a backend (Linux). `cause` holds the browser's `NotSupportedError`. |
| `NoTextRecognized` | Nothing detected. |
| `AbortError` (name) | The `signal` aborted. |

## Trying it

The [playground](/playground) runs exactly this code. Its second tab runs
`fromTextDetections` on detections you edit, which works in every browser.
