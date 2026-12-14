// Browsers and bundlers (the "browser" export of package.json): the
// WebAssembly build of the addon, instantiated on import, plus `recognize`
// on top of the browser's own OCR (TextDetector, see browser-ocr.mjs).
// Node.js, Bun and Deno load index.js instead (native binary first,
// WebAssembly as the fallback).
//
//   import { recognize, OcrAccuracy } from 'system-ocr'
//   const { text, lines } = await recognize(file)
//
// The line below is kept in step with "napi.targets" by `napi-zig artifacts`.
export { default, load } from 'system-ocr-wasm32-wasi'
import addon from 'system-ocr-wasm32-wasi'
import { createRecognizer } from './browser-ocr.mjs'

export { createRecognizer }
export const { recognize, isSupported } = createRecognizer(addon)
export const { OcrAccuracy, fromTextDetections, normalizedBoundingBox } = addon
