// OCR in browsers, on top of the WebAssembly build of the addon.
//
// Browsers cannot reach the operating system's OCR engine from WebAssembly,
// but some expose it themselves: the Shape Detection API's `TextDetector`
// (Chromium; backed by Vision on macOS and Windows.Media.Ocr on Windows - the
// same engines the native addon calls - and behind
// chrome://flags/#enable-experimental-web-platform-features for now).
// This module decodes the image, runs the detector and hands the raw
// detections to the Zig code (`fromTextDetections`), which orders them for
// reading, normalizes the boxes and formats the text: the result has the
// same shape as the native `recognize`.
//
//   import { createRecognizer } from './browser-ocr.mjs'
//   const { recognize } = createRecognizer(addon)
//   const result = await recognize(fileOrBytesOrUrl)
//
// `detector` replaces TextDetector with any object that has
// `detect(ImageBitmap) -> Promise<{ rawValue, boundingBox }[]>`, for
// browsers without one (a WebAssembly OCR engine, a server call, a test).

/** @param {unknown} reason */
function abortError(reason) {
  if (reason instanceof Error) return reason
  return new DOMException('This operation was aborted', 'AbortError')
}

function unavailable() {
  const error = new Error(
    'system-ocr: this browser has no working TextDetector (Shape Detection API). ' +
      'Chromium on macOS, Windows, ChromeOS and Android has one behind ' +
      'chrome://flags/#enable-experimental-web-platform-features; elsewhere ' +
      'pass a `detector` to createRecognizer().',
  )
  error.code = 'TextDetectorUnavailable'
  return error
}

/** Anything `recognize` accepts -> an ImageBitmap (and whether we own it). */
async function toBitmap(image, signal) {
  if (typeof image === 'string' || image instanceof URL) {
    const response = await fetch(image, { signal })
    if (!response.ok) throw new Error(`system-ocr: could not fetch ${image}: HTTP ${response.status}`)
    image = await response.blob()
  }
  if (image instanceof ArrayBuffer || ArrayBuffer.isView(image)) image = new Blob([image])
  if (typeof ImageBitmap !== 'undefined' && image instanceof ImageBitmap) return { bitmap: image, owned: false }
  if (typeof createImageBitmap === 'function') return { bitmap: await createImageBitmap(image), owned: true }
  // Outside browsers (a custom detector in Node.js, say): anything with a
  // size goes to the detector as it is.
  if (typeof image?.width === 'number' && typeof image?.height === 'number') return { bitmap: image, owned: false }
  throw new TypeError('system-ocr: createImageBitmap is not available to decode this image')
}

/**
 * @param {any} addon the loaded WebAssembly addon (its `fromTextDetections`)
 * @param {{ detector?: { detect(image: ImageBitmap): Promise<any[]> } }} [options]
 */
export function createRecognizer(addon, options = {}) {
  let detector = options.detector ?? null

  function getDetector() {
    if (detector) return detector
    if (typeof globalThis.TextDetector !== 'function') throw unavailable()
    detector = new globalThis.TextDetector()
    return detector
  }

  /** Whether `recognize` can run here (a TextDetector or a given detector). */
  function isSupported() {
    return Boolean(options.detector) || typeof globalThis.TextDetector === 'function'
  }

  /**
   * Same parameters as the native `recognize`. `accuracy` and
   * `preferredLangs` are accepted for compatibility: TextDetector takes no
   * hints (it uses the system's languages).
   * @param {string | URL | Blob | ArrayBuffer | ArrayBufferView | ImageBitmapSource} image
   */
  async function recognize(image, accuracy, preferredLangs, signal) {
    void accuracy
    void preferredLangs
    if (signal?.aborted) throw abortError(signal.reason)
    const engine = getDetector()
    const { bitmap, owned } = await toBitmap(image, signal ?? undefined)
    try {
      if (signal?.aborted) throw abortError(signal.reason)
      let detections
      try {
        detections = await engine.detect(bitmap)
      } catch (err) {
        // Chromium on Linux exposes TextDetector behind the flag, but
        // detect() rejects with NotSupportedError: there is no backend.
        if (!options.detector && err?.name === 'NotSupportedError') throw Object.assign(unavailable(), { cause: err })
        throw err
      }
      if (signal?.aborted) throw abortError(signal.reason)
      // Plain copies: a DOMRect's fields are getters on its prototype.
      const plain = Array.from(detections, (d) => ({
        rawValue: String(d.rawValue ?? ''),
        boundingBox: {
          x: Number(d.boundingBox.x),
          y: Number(d.boundingBox.y),
          width: Number(d.boundingBox.width),
          height: Number(d.boundingBox.height),
        },
      }))
      return addon.fromTextDetections(plain, bitmap.width, bitmap.height)
    } finally {
      if (owned) bitmap.close()
    }
  }

  return { recognize, isSupported }
}
