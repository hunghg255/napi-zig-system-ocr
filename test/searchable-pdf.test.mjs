// makeSearchablePdf: an invisible text layer over scanned pages.
// Everywhere: with a stand-in OCR that reports where each line really is
// (test/fixtures/scan-vi.lines.json). On macOS and Windows also with the
// system OCR - its output on the Vietnamese page is printed, for the record.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { extractText, loadPdfium, makeSearchablePdf } from '../searchable-pdf.mjs'

const require = createRequire(import.meta.url)
const fixture = (name) => readFileSync(new URL(`./fixtures/${name}`, import.meta.url))
const scanVi = fixture('scan-vi.pdf')
const truth = JSON.parse(fixture('scan-vi.lines.json'))
const standIn = async () => ({ text: '', confidence: 1, lines: truth })

const addon = require('..')
const native = Object.keys(require.cache).some((file) => file.endsWith('.node'))
const hasEngine = native && ['vision', 'windows.media.ocr'].includes(addon.engine())

async function render(pdf) {
  const m = await loadPdfium()
  const ptr = m.pdfium.wasmExports.malloc(pdf.length)
  m.pdfium.HEAPU8.set(pdf, ptr)
  const doc = m.FPDF_LoadMemDocument(ptr, pdf.length, '')
  const page = m.FPDF_LoadPage(doc, 0)
  const [w, h] = [300, 424]
  const bmp = m.FPDFBitmap_CreateEx(w, h, 4, 0, 0)
  m.FPDFBitmap_FillRect(bmp, 0, 0, w, h, 0xffffffff)
  m.FPDF_RenderPageBitmap(bmp, page, 0, 0, w, h, 0, 0)
  const buf = m.FPDFBitmap_GetBuffer(bmp)
  const pixels = m.pdfium.HEAPU8.slice(buf, buf + m.FPDFBitmap_GetStride(bmp) * h)
  // Where PDFium puts each character, normalized like the OCR boxes.
  const textPage = m.FPDFText_LoadPage(page)
  const W = m.FPDF_GetPageWidthF(page)
  const H = m.FPDF_GetPageHeightF(page)
  const box = m.pdfium.wasmExports.malloc(32)
  const chars = []
  for (let i = 0, n = m.FPDFText_CountChars(textPage); i < n; i++) {
    if (!m.FPDFText_GetCharBox(textPage, i, box, box + 8, box + 16, box + 24)) continue
    const [l, r, b, t] = [0, 1, 2, 3].map((k) => m.pdfium.getValue(box + 8 * k, 'double'))
    chars.push({ ch: String.fromCodePoint(m.FPDFText_GetUnicode(textPage, i)), cx: (l + r) / 2 / W, cy: 1 - (t + b) / 2 / H })
  }
  m.pdfium.wasmExports.free(box)
  m.FPDFText_ClosePage(textPage)
  m.FPDFBitmap_Destroy(bmp)
  m.FPDF_ClosePage(page)
  m.FPDF_CloseDocument(doc)
  m.pdfium.wasmExports.free(ptr)
  return { pixels, chars }
}

test('the fixture is a scan: no text', async () => {
  assert.deepEqual(await extractText(scanVi), [''])
})

test('adds the recognized Vietnamese text, selectable where it is printed', async () => {
  let seen = null
  const { pdf, pages } = await makeSearchablePdf(scanVi, {
    preferredLangs: ['vi-VN'],
    recognize: async (image, accuracy, langs) => {
      seen = { png: image.subarray(1, 4).toString(), accuracy, langs }
      return standIn()
    },
  })
  assert.deepEqual(seen, { png: 'PNG', accuracy: 1, langs: ['vi-VN'] })
  assert.deepEqual(pages, [{ index: 0, status: 'ocr', lines: truth.length, ms: pages[0].ms }])

  const [text] = await extractText(pdf)
  assert.equal(text.split(/\r?\n/).join('\n'), truth.map((l) => l.text).join('\n'))
  assert.match(text, /Chẩn đoán: Viêm phế quản cấp/)

  const before = await render(scanVi)
  const after = await render(pdf)
  assert.ok(Buffer.compare(Buffer.from(before.pixels), Buffer.from(after.pixels)) === 0, 'the page must look the same')

  // Every character sits inside the box of its line.
  const glyphs = after.chars.filter((c) => c.ch.trim())
  assert.ok(glyphs.length > 150)
  let inside = 0
  for (const c of glyphs) {
    const hit = truth.some(({ boundingBox: b }) => c.cx >= b.x - 0.002 && c.cx <= b.x + b.width + 0.002 && c.cy >= b.y - 0.005 && c.cy <= b.y + b.height + 0.005)
    if (hit) inside++
  }
  assert.equal(inside, glyphs.length)
  // Adds about the font subset, not the 600 KB font.
  assert.ok(pdf.length - scanVi.length < 80_000, `grew by ${pdf.length - scanVi.length} bytes`)
})

test('pages that have text already are left alone', async () => {
  const { pdf } = await makeSearchablePdf(scanVi, { recognize: standIn })
  let called = false
  const again = await makeSearchablePdf(pdf, { recognize: async () => ((called = true), standIn()) })
  assert.equal(called, false)
  assert.equal(again.pages[0].status, 'skipped')
  const forced = await makeSearchablePdf(pdf, { recognize: standIn, force: true })
  assert.equal(forced.pages[0].status, 'ocr')
})

test('a failing page is reported, a blank one is not an error', async () => {
  const failed = await makeSearchablePdf(scanVi, { recognize: async () => Promise.reject(new Error('engine exploded')) })
  assert.equal(failed.pages[0].status, 'failed')
  assert.match(String(failed.pages[0].error), /engine exploded/)
  const blank = await makeSearchablePdf(scanVi, { recognize: async () => Promise.reject(Object.assign(new Error('none'), { code: 'NoTextRecognized' })) })
  assert.equal(blank.pages[0].status, 'ocr')
  assert.equal(blank.pages[0].lines, 0)
})

test('not a PDF', async () => {
  await assert.rejects(makeSearchablePdf(Buffer.from('hello'), { recognize: standIn }), { code: 'InvalidPdf' })
})

test('with the system OCR', { skip: !hasEngine && 'no system OCR engine here' }, async () => {
  console.log(`# ${addon.engine()} languages (Accurate): ${addon.supportedLanguages().join(', ')}`)
  console.log(`# ${addon.engine()} languages (Fast): ${addon.supportedLanguages(addon.OcrAccuracy.Fast).join(', ')}`)

  const { pdf } = await makeSearchablePdf(fixture('scan-line-layout.pdf'))
  const [text] = await extractText(pdf)
  assert.match(text, /TOP/)
  assert.match(text, /BOTTOM/)
  assert.ok(text.indexOf('TOP') < text.indexOf('BOTTOM'))

  // Vietnamese: printed, not asserted - it depends on the engine and on the
  // languages installed.
  // vi-VN is matched to the engine's own tag (vi-VT on Vision).
  const langs = addon.supportedLanguages().filter((l) => /^vi/i.test(l))
  const vi = await makeSearchablePdf(scanVi, { preferredLangs: langs.length ? ['vi-VN'] : null })
  const [viText] = await extractText(vi.pdf)
  console.log(`# Vietnamese page (${langs.length ? langs.join(',') : 'no vi language, default'}):\n${viText.split(/\r?\n/).map((l) => `#   ${l}`).join('\n')}`)
  assert.ok(viText.length > 0)
  if (langs.length) assert.match(viText, /Chẩn đoán: Viêm phế quản cấp/)
})

test('language tags are matched to what the engine lists', async () => {
  const { matchLanguages } = await import('../searchable-pdf.mjs')
  const vision = { supportedLanguages: () => ['en-US', 'vi-VT', 'zh-Hans'] }
  assert.deepEqual(matchLanguages(vision, 1, ['vi-VN', 'en-US', 'fr-FR']), ['vi-VT', 'en-US', 'fr-FR'])
  assert.deepEqual(matchLanguages(vision, 1, ['zh-hans']), ['zh-hans'])
  assert.equal(matchLanguages(vision, 1, null), null)
  assert.deepEqual(matchLanguages({ supportedLanguages: () => [] }, 1, ['vi-VN']), ['vi-VN'])
})
