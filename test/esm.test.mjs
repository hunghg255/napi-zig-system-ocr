// The ES module entry (index.mjs, which "napi-zig build" writes): the
// addon's exports by name, and as the default export.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import addon, { recognize, OcrAccuracy } from '@hunghg255/system-ocr'

test('named imports', () => {
  assert.equal(typeof recognize, 'function')
  assert.equal(OcrAccuracy.Accurate, 1)
})

test('the default export is the addon', () => {
  assert.equal(addon.recognize, recognize)
})
