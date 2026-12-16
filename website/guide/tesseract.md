# Tesseract engine

Native builds include **Tesseract 5.5.5** (Apache-2.0) with Leptonica
(BSD-2-Clause), compiled from their release sources with Zig
(`third_party/tesseract.zig`) and linked statically. No system package is
needed. It gives:

- **OCR on Linux**, which has no system engine;
- **Vietnamese and 100+ other languages** where the system engine lacks them.
  Windows.Media.Ocr has no Vietnamese, for example.

## Models

Tesseract needs a model per language (`vie.traineddata`, `eng.traineddata`…).
They are not bundled, so download the ones you need:

```sh
npx system-ocr-tessdata vi-VN en-US     # tessdata_fast: vie 0.5 MB, eng 4 MB
npx system-ocr-tessdata vi-VN --best    # tessdata_best: larger, slower
npx system-ocr-tessdata --list          # what system-ocr finds
```

```js
import { downloadModels, cacheDir } from '@hunghg255/system-ocr/tessdata'
await downloadModels(['vi-VN', 'en-US'])
```

Models are searched in this order:

1. `options.tessdata`;
2. `$SYSTEM_OCR_TESSDATA`;
3. `$TESSDATA_PREFIX`;
4. the download cache (`cacheDir()`);
5. the usual install locations, such as `/usr/share/tesseract-ocr/5/tessdata` or
   `C:\Program Files\Tesseract-OCR\tessdata`.

## Choosing the engine

```js
await recognize(image, null, ['vi-VN'])                                 // 'auto'
await recognize(image, null, ['vi-VN'], null, { engine: 'tesseract' })
await recognize(image, null, ['vi-VN'], null, { engine: 'system' })
```

With `'auto'` (the default), the system engine is used when it lists every
requested language, compared by language (`vi-VN` matches Vision's
`vi-VT`). Otherwise Tesseract is used:

| | `['en-US']` | `['vi-VN']` |
| --- | --- | --- |
| macOS | Vision | Vision |
| Windows | Windows.Media.Ocr | Tesseract |
| Linux | Tesseract | Tesseract |

`makeSearchablePdf` and `system-ocr-pdf` take the same `engine` and
`tessdata` options (`--engine`, `--tessdata`).

## Results

Tesseract reports lines with their box and confidence (0..1), like the system
engines. On the made-up Vietnamese form in `test/fixtures/scan-vi.pdf`, with
`tessdata_fast`, on Linux:

- about 0.3 s per page (300 dpi);
- every line read correctly except one word, "Chấn đoán" for "Chẩn đoán";
- `tessdata_best` makes the same mistake, takes twice as long, and adds a
  stray period.

On the same page, Vision on macOS reads every line exactly.

## In the browser (WebAssembly)

The `wasm32-wasi` build includes Tesseract too (2.3 MB `.wasm`). There it
runs in a Web Worker, since WebAssembly has no threads here: the page stays
responsive. The image never leaves the page. Only the models are downloaded,
once, from `tessdata_fast` on GitHub, and the browser keeps them in the Cache
Storage.

```js
import { createTesseractRecognizer } from '@hunghg255/system-ocr/tesseract-browser'

const ocr = createTesseractRecognizer({
  // optional: where the models are ({name} -> vie, eng, ...)
  // modelUrl: '/models/{name}.traineddata',
  onProgress: ({ model, loaded, total }) => console.log(model, loaded, total),
})
const { text, lines } = await ocr.recognize(fileInput.files[0], null, ['vi-VN'])
ocr.terminate()
```

`recognize` takes a File or Blob, a URL, encoded bytes, an `ImageBitmap`,
`ImageData`, a canvas or an `<img>`. It returns the same `OcrResult` as in
Node.js. With an `AbortSignal`, an abort ends the worker; the next call starts
a new one. `preload(['vi-VN'])` downloads the models ahead of time.
`loadModel('vie', bytes)` gives one you already have.

`recognize` from `'@hunghg255/system-ocr'` in a browser uses `TextDetector` when the
browser has a working one, and Tesseract otherwise. Pass
`{ engine: 'tesseract' }` as the fifth argument to always use Tesseract.

The same building blocks work without a worker, on any build (they block the
calling thread):

| Export | What it does |
| --- | --- |
| `tesseractLoadModel(name, bytes)` | Gives a model as bytes. On WebAssembly this is the only way to provide one. |
| `tesseractRecognizeSync(bytes, langs?)` | Recognizes an encoded image (PNG, JPEG, BMP, GIF). |
| `tesseractRecognizePixelsSync(rgba, width, height, langs?)` | Recognizes RGBA pixels, such as an `ImageData`. |
| `tesseractLoadedModels()` | Lists the models given as bytes. |

Speed: about 0.5 s per page in Chromium for the Vietnamese form at 150 dpi,
with every line read correctly ("Chẩn đoán" included). That is close to the
native build.

## Limits

- Each native binary grows by 4–6 MB. Build without Tesseract with
  `zig build -Dtesseract=false`.
- Images are decoded with stb_image: PNG, JPEG, BMP, GIF (no TIFF).
- `accuracy` does not apply. Pick the model instead (`--best`).
- In browsers, the models must be downloaded (about 1–4 MB per language with `tessdata_fast`).
- Handwriting is not recognized.
