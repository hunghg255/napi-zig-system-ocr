// Browsers and bundlers (the "browser" export of package.json): the
// WebAssembly build of the addon, instantiated on import, plus `recognize`
// on top of the browser's own OCR (TextDetector, see browser-ocr.mjs) or,
// where there is none, Tesseract compiled to WebAssembly in a Web Worker
// (tesseract-browser.mjs; models downloaded once from tessdata_fast).
// Node.js, Bun and Deno load index.js instead (native binary first,
// WebAssembly as the fallback).
//
//   import { recognize, OcrAccuracy } from '@hunghg255/system-ocr'
//   const { text, lines } = await recognize(file)
//   await recognize(file, null, ['vi-VN'], null, { engine: 'tesseract' })
//
// The line below is kept in step with "napi.targets" by `napi-zig artifacts`.
export { default, load } from '@hunghg255/system-ocr-wasm32-wasi'
import addon from '@hunghg255/system-ocr-wasm32-wasi'
import { createRecognizer } from './browser-ocr.mjs'
import { createTesseractRecognizer } from './tesseract-browser.mjs'

export { createRecognizer, createTesseractRecognizer }
const system = createRecognizer(addon)
let tesseract = null

/**
 * `options.engine`: `'auto'` (default: TextDetector when the browser has a
 * working one, else Tesseract), `'system'` (TextDetector) or `'tesseract'`.
 */
export async function recognize(image, accuracy, preferredLangs, signal, options = {}) {
  const engine = options?.engine ?? 'auto'
  if (engine === 'system' || (engine === 'auto' && system.isSupported())) {
    try {
      return await system.recognize(image, accuracy, preferredLangs, signal)
    } catch (err) {
      if (engine === 'system' || err?.code !== 'TextDetectorUnavailable') throw err
    }
  }
  tesseract ??= createTesseractRecognizer()
  return tesseract.recognize(image, accuracy, preferredLangs, signal)
}

/** Whether TextDetector is there (Tesseract always is). */
export const isSupported = system.isSupported
export const { OcrAccuracy, fromTextDetections, normalizedBoundingBox } = addon
