'use strict'

// Ported from @napi-rs/system-ocr's __test__/index.spec.ts. The OCR tests
// need a system engine: they run on macOS and Windows and are skipped
// elsewhere, where `recognize` must reject with UnsupportedPlatform.
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { readFile } = require('node:fs/promises')
const { join } = require('node:path')
const { OcrAccuracy, recognize, engine, fromTextDetections, normalizedBoundingBox, tesseractVersion } = require('..')

// index.js falls back to the WebAssembly build where no native binary fits
// (Linux in CI: the package ships macOS and Windows binaries only). That
// build has no `recognize` (browsers use browser-ocr.mjs): see wasm.test.mjs.
const native = Object.keys(require.cache).some((file) => file.endsWith('.node'))
const hasEngine = native && (process.platform === 'darwin' || process.platform === 'win32')
const skip = !hasEngine && `no system OCR engine here (${process.platform}, ${native ? 'native' : 'wasm fallback'})`
const nativeOnly = !native && 'loaded the WebAssembly fallback'
// Native builds include Tesseract (test/tesseract.test.mjs).
const hasTesseract = native && typeof tesseractVersion === 'function' && tesseractVersion() != null
const fixture = (name) => join(__dirname, 'fixtures', name)
const lineFixture = fixture('line-layout.png')

function assertLineLayout(result) {
  const topIndex = result.lines.findIndex((line) => line.text.includes('TOP'))
  const bottomIndex = result.lines.findIndex((line) => line.text.includes('BOTTOM'))
  assert.ok(topIndex >= 0, `TOP line missing from ${JSON.stringify(result.lines)}`)
  assert.ok(bottomIndex >= 0, `BOTTOM line missing from ${JSON.stringify(result.lines)}`)
  assert.ok(topIndex < bottomIndex, 'lines should preserve the engine reading order')
  assert.ok(result.lines[topIndex].boundingBox.y < result.lines[bottomIndex].boundingBox.y)
  assertBoxes(result)
}

function assertBoxes(result) {
  for (const line of result.lines) {
    const b = line.boundingBox
    assert.ok(line.text)
    assert.ok(line.confidence >= 0 && line.confidence <= 1)
    assert.ok(b.x >= 0 && b.x <= 1 && b.y >= 0 && b.y <= 1)
    assert.ok(b.width > 0 && b.width <= 1 && b.height > 0 && b.height <= 1)
    assert.ok(b.x + b.width <= 1 && b.y + b.height <= 1)
  }
}

test('OcrAccuracy is the numeric enum of napi-rs', () => {
  assert.deepEqual({ ...OcrAccuracy }, { Fast: 0, Accurate: 1 })
})

test('engine', () => {
  const expected = (native && { darwin: 'vision', win32: 'windows.media.ocr' }[process.platform]) || (hasTesseract ? 'tesseract' : 'none')
  assert.equal(engine(), expected)
})

test('recognize text from image', { skip }, async () => {
  assert.equal((await recognize(fixture('sample.png'), OcrAccuracy.Accurate)).text, 'Sample Text')
})

test('recognize normalized line boxes from image path', { skip }, async () => {
  assertLineLayout(await recognize(lineFixture, OcrAccuracy.Accurate, ['en-US']))
})

test('recognize normalized line boxes from image bytes', { skip }, async () => {
  assertLineLayout(await recognize(await readFile(lineFixture), OcrAccuracy.Accurate, ['en-US']))
})

test('recognize with legacy fast mode', { skip: process.platform !== 'darwin' && 'macOS only' }, async () => {
  assertLineLayout(await recognize(lineFixture, OcrAccuracy.Fast, ['en-US']))
})

test('a missing file rejects', { skip }, async () => {
  await assert.rejects(recognize(fixture('missing.png')))
})

test('recognize rejects where there is no engine', { skip: nativeOnly || ((hasEngine || hasTesseract) && 'has an engine') }, async () => {
  await assert.rejects(recognize(lineFixture), { code: 'UnsupportedPlatform' })
  await assert.rejects(recognize(await readFile(lineFixture), OcrAccuracy.Fast, ['fr']), { code: 'UnsupportedPlatform' })
})

test('recognize validates the image argument', { skip: nativeOnly }, () => {
  assert.throws(() => recognize(42), TypeError)
  assert.throws(() => recognize('a\0b'), TypeError)
})

test('an aborted signal rejects with AbortError', { skip: nativeOnly }, async () => {
  const controller = new AbortController()
  controller.abort()
  await assert.rejects(recognize(lineFixture, undefined, undefined, controller.signal), { name: 'AbortError' })
  if (hasTesseract) {
    await assert.rejects(recognize(lineFixture, undefined, undefined, controller.signal, { engine: 'tesseract' }), { name: 'AbortError' })
  }
})

test('fromTextDetections orders rows and normalizes boxes', () => {
  const result = fromTextDetections(
    [
      { rawValue: 'BOTTOM', boundingBox: { x: 20, y: 150, width: 120, height: 30 } },
      { rawValue: 'world', boundingBox: { x: 120, y: 22, width: 80, height: 28 } },
      { rawValue: 'TOP', boundingBox: { x: 20, y: 20, width: 80, height: 30 } },
    ],
    400,
    200,
  )
  assert.equal(result.text, 'TOP world\nBOTTOM')
  assert.deepEqual(
    result.lines.map((l) => l.text),
    ['TOP', 'world', 'BOTTOM'],
  )
  assert.deepEqual(result.lines[0].boundingBox, { x: 0.05, y: 0.1, width: 0.2, height: 0.15 })
  assertBoxes(result)
})

test('fromTextDetections with nothing detected', () => {
  assert.throws(() => fromTextDetections([], 10, 10), { code: 'NoTextRecognized' })
})

test('normalizedBoundingBox', () => {
  assert.deepEqual(normalizedBoundingBox(-0.1, 0.25, 1.1, 0.75), { x: 0, y: 0.25, width: 1, height: 0.5 })
  assert.equal(normalizedBoundingBox(0.4, 0.2, 0.4, 0.8), null)
})
