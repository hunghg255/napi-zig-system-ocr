// The demo page's script. It imports the addon as an app would, by the
// package's name - 'system-ocr/wasm32-wasi/load' - and demo/serve.mjs,
// standing in for a bundler, resolves that to the local build.
import { load } from 'system-ocr/wasm32-wasi/load'
import { createRecognizer } from '../browser-ocr.mjs'

const $ = (id) => document.getElementById(id)
const status = (text, state) => {
  $('status').textContent = text
  if (state) document.body.dataset.status = state
}

const addon = await load()
const { recognize, isSupported } = createRecognizer(addon)
$('engine').textContent = isSupported()
  ? 'TextDetector found: recognition by the browser (system OCR), post-processing in Zig/WebAssembly.'
  : 'This browser has no TextDetector. In Chrome on macOS / Windows enable chrome://flags/#enable-experimental-web-platform-features.'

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
    const result = await recognize(bitmap, addon.OcrAccuracy.Accurate, ['en-US'])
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
document.body.dataset.ready = 'true'
