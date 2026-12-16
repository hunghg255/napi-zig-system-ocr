// The demo page's script. It imports the addon as an app would, by the
// package's name - '@hunghg255/system-ocr/wasm32-wasi/load' - and demo/serve.mjs,
// standing in for a bundler, resolves that to the local build.
import { load } from '@hunghg255/system-ocr/wasm32-wasi/load'
import { createRecognizer } from '../browser-ocr.mjs'
import { createTesseractRecognizer } from '../tesseract-browser.mjs'

const $ = (id) => document.getElementById(id)
const status = (text, state) => {
  $('status').textContent = text
  if (state) document.body.dataset.status = state
}

const addon = await load()
const system = createRecognizer(addon)
// `?models=<url>` serves the Tesseract models from elsewhere (the tests).
const modelUrl = new URLSearchParams(location.search).get('models') ?? undefined
const tesseract = createTesseractRecognizer({
  modelUrl,
  onProgress: ({ model, loaded, total }) => status(`downloading ${model}.traineddata ${total ? Math.round((loaded / total) * 100) + '%' : (loaded / 1e6).toFixed(1) + ' MB'}`),
})
$('engine').textContent = system.isSupported()
  ? `TextDetector found: recognition by the browser (system OCR), post-processing in Zig/WebAssembly. Tesseract ${addon.tesseractVersion()} (WebAssembly, in a worker) is there too.`
  : `This browser has no TextDetector: Tesseract ${addon.tesseractVersion()} (WebAssembly, in a worker) recognizes. Its models are downloaded once from tessdata_fast.`

function recognize(image, langs) {
  const choice = $('engine-choice').value
  const useSystem = choice === 'system' || (choice === 'auto' && system.isSupported())
  return useSystem ? system.recognize(image, addon.OcrAccuracy.Accurate, langs) : tesseract.recognize(image, null, langs)
}

async function run(source) {
  status('recognizing...')
  const canvas = $('canvas')
  const bitmap = await createImageBitmap(source instanceof Blob ? source : await (await fetch(source)).blob())
  canvas.width = bitmap.width
  canvas.height = bitmap.height
  const ctx = canvas.getContext('2d')
  ctx.drawImage(bitmap, 0, 0)
  try {
    const t0 = performance.now()
    const langs = $('langs').value.split(/[\s,]+/).filter(Boolean)
    const result = await recognize(bitmap, langs)
    ctx.strokeStyle = '#e5484d'
    ctx.lineWidth = Math.max(2, bitmap.width / 400)
    for (const { boundingBox: b } of result.lines) {
      ctx.strokeRect(b.x * bitmap.width, b.y * bitmap.height, b.width * bitmap.width, b.height * bitmap.height)
    }
    $('output').textContent = result.text
    $('json').textContent = JSON.stringify(result, null, 2)
    status(`${result.lines.length} lines in ${(performance.now() - t0).toFixed(0)} ms`, 'ok')
  } catch (err) {
    $('output').textContent = ''
    status(`failed: ${err?.message ?? err}`, 'failed')
  } finally {
    bitmap.close()
  }
}

$('file').addEventListener('change', (event) => {
  const [file] = event.target.files
  if (file) run(file)
})
$('sample').addEventListener('click', () => run(new URL('../test/fixtures/line-layout.png', import.meta.url)))
$('sample-vi').addEventListener('click', () => {
  $('langs').value = 'vi-VN'
  run(new URL('../test/fixtures/scan-vi.png', import.meta.url))
})
document.body.dataset.ready = 'true'
