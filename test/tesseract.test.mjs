// The Tesseract engine, built into the native addon. Needs the vie and eng
// models: `npx system-ocr-tessdata vi-VN en-US` (CI downloads them), or a
// directory in SYSTEM_OCR_TESSDATA. Without them only the checks that need
// no model run.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const addon = require('..')
const native = Object.keys(require.cache).some((file) => file.endsWith('.node'))
const version = native && typeof addon.tesseractVersion === 'function' ? addon.tesseractVersion() : null
const skip = !version && 'no Tesseract in this build'
const models = version ? addon.tesseractLanguages(null) : []
const noModels = skip || (!['vie', 'eng'].every((m) => models.includes(m)) && `vie and eng models not found (have: ${models.join(', ') || 'none'})`)
const fixture = (name) => new URL(`./fixtures/${name}`, import.meta.url)
const tesseract = { engine: 'tesseract' }

test('Tesseract is linked in', { skip }, () => {
  assert.equal(version, '5.5.5')
  assert.ok(['vision', 'windows.media.ocr', 'tesseract'].includes(addon.engine()))
})

test('language tags map to Tesseract models', { skip }, () => {
  assert.equal(addon.tesseractModelName('vi-VN'), 'vie')
  assert.equal(addon.tesseractModelName('en-US'), 'eng')
  assert.equal(addon.tesseractModelName('zh-Hant-TW'), 'chi_tra')
  assert.equal(addon.tesseractModelName('vie'), 'vie')
})

test('reads lines with boxes and confidence', { skip: noModels }, async () => {
  for (const image of [fileURLToPath(fixture('line-layout.png')), readFileSync(fixture('line-layout.png'))]) {
    const result = await addon.recognize(image, null, ['en-US'], null, tesseract)
    assert.deepEqual(result.lines.map((l) => l.text), ['TOP', 'BOTTOM'])
    assert.equal(result.text, 'TOP\nBOTTOM')
    const [top, bottom] = result.lines
    assert.ok(top.boundingBox.y < bottom.boundingBox.y)
    for (const { confidence, boundingBox: b } of result.lines) {
      assert.ok(confidence > 0.5 && confidence <= 1)
      assert.ok(b.x >= 0 && b.y >= 0 && b.width > 0 && b.height > 0 && b.x + b.width <= 1 && b.y + b.height <= 1)
    }
  }
})

test('reads the Vietnamese form, accents included', { skip: noModels }, async () => {
  const { makeSearchablePdf, extractText } = await import('../searchable-pdf.mjs')
  const { pdf, pages } = await makeSearchablePdf(readFileSync(fixture('scan-vi.pdf')), { preferredLangs: ['vi-VN'], engine: 'tesseract' })
  assert.equal(pages[0].status, 'ocr', String(pages[0].error))
  const [text] = await extractText(pdf)
  console.log(`# Tesseract, vie:\n${text.split(/\r?\n/).map((l) => `#   ${l}`).join('\n')}`)
  assert.match(text, /Họ và tên: Nguyễn Văn Mẫu/)
  assert.match(text, /Viêm phế quản cấp/)
  assert.match(text, /Hướng điều trị: Điều trị ngoại trú/)
})

test("'auto' reads Vietnamese on every platform", { skip: noModels }, async () => {
  // Vision has Vietnamese; Windows.Media.Ocr does not, so 'auto' picks
  // Tesseract there - as on Linux, which has no system engine.
  const { makeSearchablePdf, extractText } = await import('../searchable-pdf.mjs')
  const { pdf } = await makeSearchablePdf(readFileSync(fixture('scan-vi.pdf')), { preferredLangs: ['vi-VN'] })
  const [text] = await extractText(pdf)
  assert.match(text, /Nguyễn Văn Mẫu/)
})

test('a missing model is reported with how to get it', { skip }, async () => {
  const empty = await mkdtemp(join(tmpdir(), 'tessdata-'))
  try {
    await assert.rejects(addon.recognize(fileURLToPath(fixture('line-layout.png')), null, ['qqq'], null, { engine: 'tesseract', tessdata: empty }), (err) => {
      assert.equal(err.code, 'LanguageNotAvailable')
      assert.match(err.message, /system-ocr-tessdata qqq/)
      return true
    })
  } finally {
    await rm(empty, { recursive: true })
  }
})

test('an image it cannot decode', { skip: noModels }, async () => {
  await assert.rejects(addon.recognize(Buffer.from('not an image'), null, ['en-US'], null, tesseract), { code: 'CouldNotDecodeImage' })
})

test('engines are reused across calls in parallel', { skip: noModels }, async () => {
  const image = readFileSync(fixture('line-layout.png'))
  const results = await Promise.all(Array.from({ length: 6 }, () => addon.recognize(image, null, ['en-US'], null, tesseract)))
  for (const r of results) assert.equal(r.text, 'TOP\nBOTTOM')
})

test('models given as bytes, and the synchronous calls', { skip: noModels }, async () => {
  // eng.traineddata under another name: only memory can have it.
  const eng = readFileSync(join(process.env.SYSTEM_OCR_TESSDATA ?? (await import('../tessdata.mjs')).cacheDir(), 'eng.traineddata'))
  addon.tesseractLoadModel('zzz_test', eng)
  assert.ok(addon.tesseractLoadedModels().includes('zzz_test'))
  const empty = await mkdtemp(join(tmpdir(), 'tessdata-'))
  try {
    const result = await addon.recognize(readFileSync(fixture('line-layout.png')), null, ['zzz_test'], null, { engine: 'tesseract', tessdata: empty })
    assert.equal(result.text, 'TOP\nBOTTOM')
  } finally {
    await rm(empty, { recursive: true })
  }
  assert.equal(addon.tesseractRecognizeSync(readFileSync(fixture('line-layout.png')), ['zzz_test']).text, 'TOP\nBOTTOM')
  assert.equal(addon.tesseractRecognizeSync(readFileSync(fixture('line-layout.png')), ['en-US']).text, 'TOP\nBOTTOM')
  assert.throws(() => addon.tesseractLoadModel('a/b', eng), TypeError)
})
