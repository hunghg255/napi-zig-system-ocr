# API reference

The declarations below are generated from the Zig source (`src/lib.zig`)
by napi-zig.

## `recognize`

```ts
function recognize(
  image: string | Uint8Array,
  accuracy?: OcrAccuracy | null,
  preferredLangs?: string[] | null,
  signal?: AbortSignal | null,
  options?: RecognizeOptions | null,
): Promise<OcrResult>

interface RecognizeOptions {
  /** Default 'auto'. */
  engine?: 'auto' | 'system' | 'tesseract' | null
  /** Directory with Tesseract models (vie.traineddata, ...). */
  tessdata?: string | null
}
```

| Parameter | Meaning |
| --- | --- |
| `image` | A file path, or the encoded image (`Buffer`, `Uint8Array`, `ArrayBuffer`). The bytes are copied once, so the buffer can be reused right away. |
| `accuracy` | `OcrAccuracy.Accurate` (default) or `OcrAccuracy.Fast`. Ignored on Windows. |
| `preferredLangs` | BCP 47 tags, e.g. `['en-US', 'fr-FR']`. Default `['en-US']` on macOS (Vision also detects the language on macOS 13+). On Windows only the first one is used; with none, the user profile's languages. |
| `signal` | Aborts the task: the promise rejects with an `AbortError`. On Windows the running WinRT operation is cancelled too, and so is a running Tesseract recognition. |
| `options.engine` | `'auto'` (default): the system engine if it lists every requested language, else [Tesseract](./tesseract). `'system'` or `'tesseract'` force one. |
| `options.tessdata` | Where to look for Tesseract models first. |

### Errors

The promise rejects with an `Error` whose `code` says what failed:

| `code` | When |
| --- | --- |
| `NoTextRecognized` | The engine found no text. |
| `VisionError` | Vision failed (the message is Vision's `localizedDescription`, e.g. an unreadable file). |
| `VisionUnavailable` | Vision.framework could not be loaded (macOS older than 10.15). |
| `CouldNotOpenFile`, `CouldNotRecognizeFile` | Windows: the path cannot be opened, or the bytes are not an image a codec can decode. |
| `LanguageNotAvailable` | Windows: no OCR engine for the requested language (install the language pack). |
| `WindowsError` | Another WinRT failure; the message carries the `HRESULT`. |
| `LanguageNotAvailable` | Tesseract: no model for a requested language (the message says how to download it). |
| `CouldNotDecodeImage` | Tesseract: the bytes are not a PNG, JPEG, BMP or GIF. |
| `UnsupportedPlatform` | No OCR engine at all (a build without Tesseract on Linux, FreeBSD, …). |

A wrong argument type throws a `TypeError` synchronously.

## Types

```ts
export declare enum OcrAccuracy {
  Fast = 0,
  Accurate = 1,
}

export interface OcrResult {
  /** The formatted text; not guaranteed to equal the lines joined. */
  text: string
  /** Average per-line confidence on macOS; always 1.0 on Windows and in browsers. */
  confidence: number
  /** Lines in reading order. */
  lines: OcrLine[]
}

export interface OcrLine {
  text: string
  confidence: number
  boundingBox: OcrBoundingBox
}

/** Normalized to the image (0..1), origin at the top left. */
export interface OcrBoundingBox {
  x: number
  y: number
  width: number
  height: number
}
```

To draw a box over an image of `width × height` pixels:
`x * width, y * height, box.width * width, box.height * height`.

## Extra exports

### `engine(): string`

The system engine: `'vision'`, `'windows.media.ocr'`, or `'tesseract'` where
there is none (Linux).

### `tesseractVersion(): string | null`

`'5.5.5'`, or `null` in a build without Tesseract (`-Dtesseract=false`, wasm).

### `tesseractLanguages(tessdata?: string | null): string[]`

The Tesseract models found on the search path, e.g. `['eng', 'vie']`.

### `tesseractModelName(tag: string): string`

`'vi-VN'` → `'vie'`, `'zh-Hant'` → `'chi_tra'`.

### `fromTextDetections(detections, imageWidth, imageHeight): OcrResult`

Builds an `OcrResult` from pixel rectangles in any order (what
`TextDetector.detect()` returns, or any other engine):

```ts
interface TextDetection {
  rawValue: string
  boundingBox: { x: number; y: number; width: number; height: number }
}
```

Detections are grouped into rows (a detection belongs to a row when its
vertical centre is within half a height of the row's first one), rows are
read top to bottom and left to right, boxes are clamped and normalized.
Throws `NoTextRecognized` when nothing is left. Try it in the
[playground](/playground).

### `normalizedBoundingBox(left, top, right, bottom): OcrBoundingBox | null`

Clamps edges that are already relative to the image; `null` for
degenerate or non-finite geometry.

## Browser exports

See [Browser & WebAssembly](./browser): `recognize`, `isSupported`,
`createRecognizer`.
