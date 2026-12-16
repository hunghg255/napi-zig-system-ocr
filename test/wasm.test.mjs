// The WebAssembly build (`npm run build:wasm`), in Node.js through emnapi
// and through the loader browsers use. Recognition itself needs a browser
// TextDetector (test/browser.test.mjs); this checks the Zig half.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
import { createRecognizer } from '../browser-ocr.mjs'

const require = createRequire(import.meta.url)
const file = (name) => fileURLToPath(new URL(`../${name}`, import.meta.url))
const wasm = file('system-ocr.wasm32-wasi.wasm')
const skip = !existsSync(wasm) && 'system-ocr.wasm32-wasi.wasm is not built yet (npm run build:wasm)'

const detections = [
  { rawValue: 'BOTTOM', boundingBox: { x: 20, y: 150, width: 120, height: 30 } },
  { rawValue: 'TOP', boundingBox: { x: 20, y: 20, width: 80, height: 30 } },
]

function check(addon) {
  assert.deepEqual({ ...addon.OcrAccuracy }, { Fast: 0, Accurate: 1 })
  assert.equal(addon.engine(), 'none')
  const result = addon.fromTextDetections(detections, 400, 200)
  assert.equal(result.text, 'TOP\nBOTTOM')
  assert.deepEqual(result.lines[0].boundingBox, { x: 0.05, y: 0.1, width: 0.2, height: 0.15 })
  // No threads and no system OCR reachable from wasm: recognize throws.
  assert.throws(() => addon.recognize('x.png'), { code: 'UseBrowserOcr' })
}

test('wasm32-wasi in Node.js', { skip }, () => {
  check(require(file('system-ocr.wasm32-wasi.cjs')))
})

test('wasm32-wasi through the browser loader', { skip }, async () => {
  const { load } = await import(new URL('../system-ocr.wasm32-wasi.browser-load.mjs', import.meta.url))
  check(await load({ wasm: readFileSync(wasm) }))
})

test('createRecognizer with a custom detector', { skip }, async () => {
  const { load } = await import(new URL('../system-ocr.wasm32-wasi.browser-load.mjs', import.meta.url))
  const addon = await load({ wasm: readFileSync(wasm) })
  const bitmap = { width: 400, height: 200 } // what the detector sees; an ImageBitmap in browsers
  const { recognize, isSupported } = createRecognizer(addon, { detector: { detect: async () => detections } })
  assert.equal(isSupported(), true)
  const result = await recognize(bitmap)
  assert.equal(result.text, 'TOP\nBOTTOM')
})

// Tesseract compiled to WebAssembly: the models come as bytes. Needs the vie
// and eng models in SYSTEM_OCR_TESSDATA (CI downloads them).
const tessdata = process.env.SYSTEM_OCR_TESSDATA
const noModels =
  skip || ((!tessdata || !['vie', 'eng'].every((m) => existsSync(`${tessdata}/${m}.traineddata`))) && 'set SYSTEM_OCR_TESSDATA to a directory with vie and eng models')

test('wasm32-wasi: Tesseract without models says how to load them', { skip }, () => {
  const addon = require(file('system-ocr.wasm32-wasi.cjs'))
  assert.equal(addon.tesseractVersion(), '5.5.5')
  assert.throws(() => addon.tesseractRecognizeSync(readFileSync(file('test/fixtures/line-layout.png')), ['qqq']), {
    code: 'LanguageNotAvailable',
    message: /tesseractLoadModel/,
  })
  assert.throws(() => addon.tesseractLoadModel('../vie', new Uint8Array(1)), TypeError)
})

test('wasm32-wasi: Tesseract reads Vietnamese from models in memory', { skip: noModels, timeout: 120_000 }, () => {
  const addon = require(file('system-ocr.wasm32-wasi.cjs'))
  for (const name of ['vie', 'eng']) addon.tesseractLoadModel(name, readFileSync(`${tessdata}/${name}.traineddata`))
  assert.deepEqual(addon.tesseractLanguages(), ['eng', 'vie'])
  assert.deepEqual(addon.tesseractLoadedModels(), ['eng', 'vie'])

  const lines = addon.tesseractRecognizeSync(readFileSync(file('test/fixtures/line-layout.png')), ['en-US'])
  assert.equal(lines.text, 'TOP\nBOTTOM')

  const result = addon.tesseractRecognizeSync(readFileSync(file('test/fixtures/scan-vi.png')), ['vi-VN'])
  const expected = JSON.parse(readFileSync(file('test/fixtures/scan-vi.lines.json'), 'utf8'))
  assert.equal(result.lines.length, expected.length, result.text)
  assert.match(result.text, /Họ và tên: Nguyễn Văn Mẫu/)

  // RGBA pixels (an ImageData's data): checked, and blank paper has no text.
  const width = 64
  const height = 32
  assert.throws(() => addon.tesseractRecognizePixelsSync(new Uint8Array(10), width, height, ['en-US']), { code: 'InvalidImage' })
  assert.throws(() => addon.tesseractRecognizePixelsSync(new Uint8Array(width * height * 4), width, height, ['en-US']), {
    code: 'NoTextRecognized',
  })
})
