// Tesseract in browsers: the WebAssembly build of the addon (Tesseract 5 and
// Leptonica compiled to wasm32-wasi with Zig) running in a Web Worker.
// Recognition stays on the user's machine; only the models are downloaded
// (once, then kept in the Cache Storage), by default from
// github.com/tesseract-ocr/tessdata_fast.
//
//   import { createTesseractRecognizer } from '@hunghg255/system-ocr/tesseract-browser'
//   const ocr = createTesseractRecognizer()
//   const { text, lines } = await ocr.recognize(file, null, ['vi-VN'])
//   ocr.terminate()
//
// `recognize` takes the parameters of the native one and gives the same
// `OcrResult`. Images: a File / Blob, a URL, encoded bytes, an ImageBitmap,
// ImageData, a canvas or an <img>.

/** Where models come from: `{name}` becomes the model name (`vie`, `eng`). */
export const DEFAULT_MODEL_URL = 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/{name}.traineddata'

function abortError(reason) {
  if (reason instanceof Error) return reason
  return new DOMException('This operation was aborted', 'AbortError')
}

function defaultWorker() {
  return new Worker(new URL('./tesseract-worker.mjs', import.meta.url), { type: 'module', name: 'system-ocr tesseract' })
}

/** What goes to the worker for an image, and what to transfer with it. */
async function toMessage(image, signal) {
  if (typeof image === 'string' || image instanceof URL) {
    const response = await fetch(image, { signal })
    if (!response.ok) throw new Error(`system-ocr: could not fetch ${image}: HTTP ${response.status}`)
    image = await response.blob()
  }
  if (typeof ImageData !== 'undefined' && image instanceof ImageData) {
    const pixels = new Uint8Array(image.data) // a copy, transferred
    return { message: { image: pixels, width: image.width, height: image.height }, transfer: [pixels.buffer] }
  }
  if (image instanceof ArrayBuffer || ArrayBuffer.isView(image)) {
    const view = image instanceof ArrayBuffer ? new Uint8Array(image) : new Uint8Array(image.buffer, image.byteOffset, image.byteLength)
    image = new Blob([view])
  }
  // Decoding by the browser: every format it knows, EXIF orientation applied.
  // (An ImageBitmap of the caller's is copied: transferring would detach it.)
  const bitmap = await createImageBitmap(image)
  return { message: { image: bitmap }, transfer: [bitmap] }
}

/**
 * @param {{
 *   worker?: () => Worker,
 *   wasm?: string | URL,
 *   modelUrl?: string,
 *   cache?: boolean,
 *   onProgress?: (progress: { model: string, loaded: number, total: number }) => void,
 * }} [options]
 */
export function createTesseractRecognizer(options = {}) {
  let worker = null
  let nextId = 1
  /** id -> { resolve, reject } */
  const pending = new Map()
  /** One recognition at a time: the worker is busy until it answers. */
  let queue = Promise.resolve()
  /** Models given as bytes, kept to hand to a restarted worker. */
  const given = new Map()

  function start() {
    if (worker) return worker
    worker = (options.worker ?? defaultWorker)()
    worker.addEventListener('message', ({ data }) => {
      const job = pending.get(data.id)
      if (!job) return
      if (data.progress) return options.onProgress?.(data.progress)
      pending.delete(data.id)
      if (data.error) job.reject(Object.assign(new Error(data.error.message), { name: data.error.name, code: data.error.code }))
      else job.resolve(data.result)
    })
    worker.addEventListener('error', (event) => {
      const error = new Error(`system-ocr: the Tesseract worker failed: ${event.message ?? 'could not start it'}`)
      for (const job of pending.values()) job.reject(error)
      pending.clear()
      stop()
    })
    const settings = { modelUrl: String(options.modelUrl ?? DEFAULT_MODEL_URL), cache: options.cache ?? true }
    if (options.wasm) settings.wasm = String(options.wasm)
    worker.postMessage({ type: 'init', settings })
    for (const [name, bytes] of given) worker.postMessage({ type: 'model', name, bytes })
    return worker
  }

  function stop() {
    worker?.terminate()
    worker = null
  }

  function call(message, transfer = [], signal) {
    return new Promise((resolve, reject) => {
      const id = nextId++
      const onAbort = () => {
        if (!pending.has(id)) return
        pending.delete(id)
        // Tesseract cannot be interrupted from outside its thread: end it.
        // The next call starts a new worker (models come from the cache).
        stop()
        for (const job of pending.values()) job.reject(abortError(signal.reason))
        pending.clear()
        reject(abortError(signal.reason))
      }
      pending.set(id, {
        resolve: (value) => (signal?.removeEventListener('abort', onAbort), resolve(value)),
        reject: (error) => (signal?.removeEventListener('abort', onAbort), reject(error)),
      })
      signal?.addEventListener('abort', onAbort, { once: true })
      start().postMessage({ ...message, id }, transfer)
    })
  }

  function serial(task) {
    const run = queue.then(task, task)
    queue = run.catch(() => {})
    return run
  }

  /**
   * Same parameters as the native `recognize`; `accuracy` is ignored.
   * @param {string | URL | Blob | ArrayBuffer | ArrayBufferView | ImageData | ImageBitmapSource} image
   * @param {unknown} [accuracy]
   * @param {string[]} [preferredLangs] language tags or model names, default `['en-US']`
   * @param {AbortSignal} [signal]
   */
  function recognize(image, accuracy, preferredLangs, signal) {
    void accuracy
    if (signal?.aborted) return Promise.reject(abortError(signal.reason))
    const langs = preferredLangs?.length ? [...preferredLangs] : ['en-US']
    return serial(async () => {
      if (signal?.aborted) throw abortError(signal.reason)
      const { message, transfer } = await toMessage(image, signal ?? undefined)
      return call({ type: 'recognize', langs, ...message }, transfer, signal ?? undefined)
    })
  }

  /** Downloads (or takes from the cache) and loads the models for `langs`. */
  function preload(langs, signal) {
    return serial(() => call({ type: 'preload', langs: [...langs] }, [], signal ?? undefined))
  }

  /** Gives a model as bytes (`vie.traineddata` -> `'vie'`), instead of downloading it. */
  function loadModel(name, bytes) {
    const copy = new Uint8Array(bytes)
    given.set(name, copy)
    if (worker) worker.postMessage({ type: 'model', name, bytes: copy })
  }

  /** Ends the worker; a later call starts a new one. */
  function terminate() {
    stop()
    for (const job of pending.values()) job.reject(new DOMException('The Tesseract worker was terminated', 'AbortError'))
    pending.clear()
  }

  return { recognize, preload, loadModel, terminate }
}
