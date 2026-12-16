// The declarations of browser.mjs, which TypeScript reads for
// '@hunghg255/system-ocr' with a bundler's module resolution ("moduleResolution":
// "bundler") or the "browser" condition; with Node.js's ("node16",
// "nodenext") it reads index.d.mts (index.d.ts for a require).
//
// A bundler's resolution does not say whether the bundle is for the web or
// for Node.js, so this declares what either gives: the browser entry's
// default export and load() (from the WebAssembly package browser.mjs
// loads: `napi-zig artifacts` keeps the lines below in step with it), and
// index.js's named exports (Node.js only; in a browser, use the default
// export).
export { default, load } from '@hunghg255/system-ocr-wasm32-wasi'
export type { Addon, LoadOptions } from '@hunghg255/system-ocr-wasm32-wasi'
export * from './index.js'
export { createRecognizer } from './browser-ocr.mjs'
export type { Detector, BrowserImage, Recognizer } from './browser-ocr.mjs'
export { createTesseractRecognizer } from './tesseract-browser.mjs'
export type { TesseractRecognizer, TesseractRecognizerOptions, TesseractImage } from './tesseract-browser.mjs'
/** Browsers: whether TextDetector is there (browser-ocr.mjs); Tesseract always is. */
export declare const isSupported: () => boolean
