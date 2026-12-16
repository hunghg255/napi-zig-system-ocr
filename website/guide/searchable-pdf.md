# Searchable PDF (EmbedPDF)

A scanned PDF is a picture of each page: a viewer has nothing to select, copy or search.
`@hunghg255/system-ocr/searchable-pdf` runs the system OCR on every page and adds the recognized text
as an **invisible text layer** in the right place. The page looks exactly the same. In any
PDF viewer, including [EmbedPDF](https://www.embedpdf.com), you can then drag to select,
copy and search, with no viewer plugin needed.

The PDF work uses [`@embedpdf/pdfium`](https://www.npmjs.com/package/@embedpdf/pdfium), the same
PDFium build EmbedPDF uses. The OCR runs on the machine itself (Vision on macOS,
Windows.Media.Ocr on Windows, or the built-in Tesseract, also on Linux): no page leaves the server.

## Command line

```sh
npm i @hunghg255/system-ocr @embedpdf/pdfium
npx system-ocr-pdf scan.pdf                 # writes scan.ocr.pdf
npx system-ocr-pdf scan.pdf out.pdf --lang vi-VN --dpi 300
npx system-ocr-pdf --languages              # which languages this machine can read
```

Options: `--lang` (repeatable), `--dpi` (default 300), `--fast`, `--force` (OCR pages that already have
text), `--pages 1,3-5`, `--password`.

## API

```js
import { makeSearchablePdf, extractText } from '@hunghg255/system-ocr/searchable-pdf'

const { pdf, pages } = await makeSearchablePdf(readFileSync('scan.pdf'), {
  preferredLangs: ['vi-VN'],
  onPage: (p) => console.log(p.index, p.status, p.lines),
})
writeFileSync('scan.ocr.pdf', pdf)
console.log(await extractText(pdf))
```

| Option | Default | |
| --- | --- | --- |
| `preferredLangs` | engine default | BCP-47 tags, e.g. `['vi-VN', 'en-US']` |
| `accuracy` | `Accurate` | `OcrAccuracy.Fast` is quicker |
| `dpi` | `300` | resolution the page is rendered at for OCR |
| `force` | `false` | pages with 32+ characters of text are skipped unless set |
| `pages` | all | zero-based page indexes |
| `concurrency` | `2` | pages recognized at the same time |
| `recognize` | `@hunghg255/system-ocr` | your own `(png, accuracy, langs) => OcrResult`, e.g. a remote OCR service |
| `signal` | | `AbortSignal` |

Each page report has `status`: `ocr`, `skipped` (it had text already) or `failed` (with `error`).

## With EmbedPDF

Nothing changes in the viewer: serve the processed file.

```js
EmbedPDF.init({ type: 'container', target, src: '/records/123.ocr.pdf' })
```

A typical setup in a hospital system: when a scanned file is uploaded, a job on a Windows or macOS
machine makes `*.ocr.pdf` next to the original, which is kept untouched; the viewer opens the
`.ocr.pdf` when it exists.

## Limits

- The text layer is placed per **line**: selection covers whole words along the line, but the
  characters inside a line are spaced evenly rather than glyph by glyph.
- Handwriting is recognized poorly or not at all.
- Which languages are available depends on the OS: check with `system-ocr-pdf --languages`.
  Tags are matched to the engine's own (`vi-VN` becomes `vi-VT` on Vision).
- **Vietnamese** (tested in CI on a made-up form): macOS Vision reads it exactly, accents included,
  in `Accurate` mode (`Fast` has no Vietnamese). Windows.Media.Ocr has no Vietnamese
  (it lost the accents: `Chän doån: Viém phé quån cäp`), so on Windows and Linux the
  [Tesseract engine](./tesseract) reads it instead (`npx system-ocr-tessdata vi-VN` once). It reads
  that form correctly except for one word ("Chấn" for "Chẩn").
- The bundled font (`fonts/SystemOCRSans-Regular.ttf`, a Noto Sans subset under the OFL) covers
  Latin and Vietnamese. For other scripts pass `font: readFileSync('your.ttf')`. The font is never
  drawn, it only maps characters for copy and search.
