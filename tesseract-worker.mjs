// The Web Worker behind tesseract-browser.mjs: runs the WebAssembly build of
// the addon, whose Tesseract recognizes on the calling thread (no threads in
// wasm32-wasi), so the page's main thread stays responsive.
//
// Messages in (from tesseract-browser.mjs):
//   { type: 'init', wasm?, modelUrl, cache }
//   { type: 'model', name, bytes }                  a model given as bytes
//   { id, type: 'preload', langs }
//   { id, type: 'recognize', image, width?, height?, langs }
//       image: an ImageBitmap, RGBA pixels (with width and height), or the
//       bytes of a PNG / JPEG / BMP / GIF
// Messages out: { id, result } | { id, error: { name, code, message } }
//   | { id, progress: { model, loaded, total } }
//
// The import below is the package's own entry ('@hunghg255/system-ocr/wasm32-wasi/load'):
// bundlers resolve it; the docs site copies this file with the path of
// its copy of the loader instead.
import { load } from '@hunghg255/system-ocr/wasm32-wasi/load'

let settings = { modelUrl: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/{name}.traineddata', cache: true }
let addonPromise = null
/** model name -> Promise<void>, settled once it is loaded. */
const models = new Map()

function addon() {
  addonPromise ??= load(settings.wasm ? { wasm: settings.wasm } : {})
  return addonPromise
}

function modelUrl(name) {
  return typeof settings.modelUrl === 'string' && settings.modelUrl.includes('{name}')
    ? settings.modelUrl.replaceAll('{name}', name)
    : `${String(settings.modelUrl).replace(/\/$/, '')}/${name}.traineddata`
}

/** The model's bytes, from the Cache Storage when it was fetched before. */
async function fetchModel(name, report) {
  const url = modelUrl(name)
  const cache = settings.cache && typeof caches !== 'undefined' ? await caches.open('system-ocr-tessdata').catch(() => null) : null
  let response = cache ? await cache.match(url) : undefined
  if (!response) {
    response = await fetch(url)
    if (!response.ok) {
      throw Object.assign(new Error(`system-ocr: could not download the Tesseract model '${name}' from ${url}: HTTP ${response.status}`), {
        code: 'ModelNotFound',
      })
    }
    if (cache) await cache.put(url, response.clone()).catch(() => {})
  }
  const total = Number(response.headers.get('content-length')) || 0
  if (!response.body) return new Uint8Array(await response.arrayBuffer())
  const chunks = []
  let loaded = 0
  const reader = response.body.getReader()
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    chunks.push(value)
    loaded += value.length
    report({ model: name, loaded, total })
  }
  const bytes = new Uint8Array(loaded)
  let offset = 0
  for (const chunk of chunks) {
    bytes.set(chunk, offset)
    offset += chunk.length
  }
  return bytes
}

/** Loads the models for `langs` (language tags or model names). */
async function ensureModels(langs, report) {
  const ocr = await addon()
  const names = [...new Set((langs?.length ? langs : ['en-US']).map((tag) => ocr.tesseractModelName(tag)))]
  await Promise.all(
    names.map((name) => {
      if (!models.has(name)) {
        const loading = fetchModel(name, report).then((bytes) => ocr.tesseractLoadModel(name, bytes))
        models.set(name, loading)
        loading.catch(() => models.delete(name)) // try again next time
      }
      return models.get(name)
    }),
  )
  return ocr
}

function pixelsOf(bitmap) {
  const canvas = new OffscreenCanvas(bitmap.width, bitmap.height)
  const context = canvas.getContext('2d', { willReadFrequently: true })
  context.drawImage(bitmap, 0, 0)
  bitmap.close()
  return context.getImageData(0, 0, canvas.width, canvas.height)
}

async function handle(message, report) {
  switch (message.type) {
    case 'preload':
      await ensureModels(message.langs, report)
      return null
    case 'recognize': {
      const ocr = await ensureModels(message.langs, report)
      const { image } = message
      if (typeof ImageBitmap !== 'undefined' && image instanceof ImageBitmap) {
        const data = pixelsOf(image)
        return ocr.tesseractRecognizePixelsSync(data.data, data.width, data.height, message.langs)
      }
      const bytes = image instanceof ArrayBuffer ? new Uint8Array(image) : image
      if (message.width && message.height) return ocr.tesseractRecognizePixelsSync(bytes, message.width, message.height, message.langs)
      return ocr.tesseractRecognizeSync(bytes, message.langs)
    }
    default:
      throw new Error(`system-ocr: unknown message ${message.type}`)
  }
}

self.addEventListener('message', async ({ data: message }) => {
  if (message.type === 'init') {
    settings = { ...settings, ...message.settings }
    return
  }
  if (message.type === 'model') {
    const loading = addon().then((ocr) => ocr.tesseractLoadModel(message.name, message.bytes))
    models.set(message.name, loading)
    return
  }
  const { id } = message
  try {
    const result = await handle(message, (progress) => self.postMessage({ id, progress }))
    self.postMessage({ id, result })
  } catch (err) {
    self.postMessage({ id, error: { name: err?.name ?? 'Error', code: err?.code, message: err?.message ?? String(err) } })
  }
})
