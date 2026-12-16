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
import { downloadModels, cacheDir } from 'system-ocr/tessdata'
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

## Limits

- Each native binary grows by 4–6 MB. Build without Tesseract with
  `zig build -Dtesseract=false`.
- Images are decoded with stb_image: PNG, JPEG, BMP, GIF (no TIFF).
- `accuracy` does not apply. Pick the model instead (`--best`).
- No Tesseract in the WebAssembly build yet.
- Handwriting is not recognized.
