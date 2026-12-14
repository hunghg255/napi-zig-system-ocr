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
