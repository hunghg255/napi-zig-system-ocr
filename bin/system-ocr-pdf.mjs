#!/usr/bin/env node
// Adds an invisible OCR text layer to scanned PDFs, so their text can be
// selected, copied and searched (EmbedPDF, pdf.js, Acrobat, browsers...).
//
//   system-ocr-pdf scan.pdf [out.pdf] [--lang vi-VN] [--dpi 300] [--fast] [--force] [--pages 1,3-5]
//                  [--engine auto|system|tesseract] [--tessdata <dir>]
//   system-ocr-pdf --languages            the OCR languages of this machine
import { readFile, writeFile } from 'node:fs/promises'
import { parseArgs } from 'node:util'

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    lang: { type: 'string', short: 'l', multiple: true },
    dpi: { type: 'string', default: '300' },
    fast: { type: 'boolean', default: false },
    force: { type: 'boolean', default: false },
    pages: { type: 'string' },
    password: { type: 'string' },
    engine: { type: 'string' },
    tessdata: { type: 'string' },
    languages: { type: 'boolean', default: false },
    help: { type: 'boolean', short: 'h', default: false },
  },
})

const usage = 'usage: system-ocr-pdf <scan.pdf> [out.pdf] [--lang vi-VN] [--dpi 300] [--fast] [--force] [--pages 1,3-5] [--password ...] [--engine auto|system|tesseract] [--tessdata <dir>]\n       system-ocr-pdf --languages'
if (values.help) {
  console.log(usage)
  process.exit(0)
}
if (values.languages) {
  const { supportedLanguages, engine, tesseractLanguages, tesseractVersion } = await import('@hunghg255/system-ocr')
  if (engine() !== 'tesseract') console.log(`${engine()}: ${supportedLanguages().join(', ') || '(none)'}`)
  const version = tesseractVersion?.()
  if (version) {
    const models = tesseractLanguages(values.tessdata ?? null)
    console.log(`tesseract ${version}: ${models.join(', ') || '(no models: npx system-ocr-tessdata vi-VN en-US)'}`)
  }
  process.exit(0)
}
const [input, output = input.replace(/(\.pdf)?$/i, '.ocr.pdf')] = positionals
if (!input) {
  console.error(usage)
  process.exit(2)
}

function parsePages(spec) {
  if (!spec) return undefined
  return spec.split(',').flatMap((part) => {
    const [a, b = a] = part.split('-').map((n) => Number.parseInt(n, 10))
    return Array.from({ length: b - a + 1 }, (_, i) => a + i - 1)
  })
}

const { makeSearchablePdf } = await import('../searchable-pdf.mjs')
const started = Date.now()
const { pdf, pages } = await makeSearchablePdf(await readFile(input), {
  preferredLangs: values.lang ?? null,
  accuracy: values.fast ? 0 : 1,
  dpi: Number(values.dpi),
  force: values.force,
  pages: parsePages(values.pages),
  password: values.password,
  engine: values.engine,
  tessdata: values.tessdata,
  onPage: ({ index, total, status, lines, ms, error }) => {
    const detail = status === 'ocr' ? `${lines} lines, ${ms} ms` : status === 'failed' ? String(error?.message ?? error) : 'has text already'
    console.error(`page ${index + 1}/${total}: ${status} (${detail})`)
  },
})
await writeFile(output, pdf)
const done = pages.filter((p) => p.status === 'ocr').length
console.error(`${output}: ${done} page(s) recognized in ${((Date.now() - started) / 1000).toFixed(1)} s`)
if (pages.some((p) => p.status === 'failed')) process.exitCode = 1
