// The demo page (demo/) in a real browser: headless Chromium through
// Playwright, when it is installed. Loads the wasm32-wasi build through
// emnapi, decodes the sample image with createImageBitmap, runs the
// TextDetector and the Zig post-processing, and draws the boxes.
//
// Linux browsers ship no TextDetector backend (only macOS, Windows,
// ChromeOS and Android do), so where the page has none, the test installs
// a stand-in that reports fixed boxes: it checks everything around the
// recognition itself.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
let playwright = null
try {
  playwright = require('playwright')
} catch {}
const root = fileURLToPath(new URL('..', import.meta.url))
const built = existsSync(new URL('../system-ocr.wasm32-wasi.wasm', import.meta.url))
const skip = !playwright ? 'playwright is not installed' : !built && 'run npm run build:wasm first'

function startServer() {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, ['demo/serve.mjs', '--port', '0'], { cwd: root, stdio: ['ignore', 'pipe', 'inherit'] })
    child.stdout.on('data', (chunk) => {
      const match = /http:\/\/localhost:(\d+)\//.exec(String(chunk))
      if (match) resolve({ child, url: `http://localhost:${match[1]}/demo/` })
    })
    child.on('error', reject)
  })
}

const fakeTextDetector = () => {
  if (typeof globalThis.TextDetector === 'function') return
  globalThis.__fakeTextDetector = true
  globalThis.TextDetector = class {
    async detect(bitmap) {
      if (!(bitmap instanceof ImageBitmap)) throw new TypeError('expected an ImageBitmap')
      const w = bitmap.width
      const h = bitmap.height
      // DOMRectReadOnly, as the real API returns.
      return [
        { rawValue: 'second row', boundingBox: new DOMRectReadOnly(w * 0.1, h * 0.55, w * 0.5, h * 0.2) },
        { rawValue: 'world', boundingBox: new DOMRectReadOnly(w * 0.45, h * 0.12, w * 0.3, h * 0.2) },
        { rawValue: 'Hello', boundingBox: new DOMRectReadOnly(w * 0.1, h * 0.1, w * 0.3, h * 0.22) },
      ]
    }
  }
}

test('demo page in headless Chromium', { skip, timeout: 60_000 }, async () => {
  const { child, url } = await startServer()
  const browser = await playwright.chromium.launch()
  try {
    const page = await browser.newPage()
    const errors = []
    page.on('pageerror', (err) => errors.push(err))
    await page.addInitScript(fakeTextDetector)
    await page.goto(url)
    await page.waitForSelector('body[data-ready="true"]')
    await page.click('#sample')
    await page.waitForSelector('body[data-status]')
    const status = await page.textContent('#status')
    assert.equal(await page.getAttribute('body', 'data-status'), 'ok', status)
    const fake = await page.evaluate(() => Boolean(globalThis.__fakeTextDetector))
    const result = JSON.parse(await page.textContent('#json'))
    if (fake) {
      assert.equal(result.text, 'Hello world\nsecond row')
      assert.deepEqual(result.lines.map((l) => l.text), ['Hello', 'world', 'second row'])
      const box = result.lines[0].boundingBox
      assert.ok(Math.abs(box.x - 0.1) < 1e-9 && Math.abs(box.y - 0.1) < 1e-9)
    } else {
      assert.ok(result.lines.length > 0)
    }
    if (process.env.SCREENSHOT) await page.screenshot({ path: process.env.SCREENSHOT, fullPage: true })
    assert.deepEqual(errors, [])
  } finally {
    await browser.close()
    child.kill()
  }
})

test('a TextDetector without a backend gives TextDetectorUnavailable', { skip: (skip || process.platform !== 'linux') && (skip || 'Linux only'), timeout: 60_000 }, async () => {
  const { child, url } = await startServer()
  // The flag exposes TextDetector; Linux has nothing behind it.
  const browser = await playwright.chromium.launch({ args: ['--enable-experimental-web-platform-features'] })
  try {
    const page = await browser.newPage()
    await page.goto(url)
    await page.waitForSelector('body[data-ready="true"]')
    const outcome = await page.evaluate(async () => {
      const { load } = await import('/system-ocr.wasm32-wasi.browser-load.mjs')
      const { createRecognizer } = await import('/browser-ocr.mjs')
      const { recognize, isSupported } = createRecognizer(await load())
      try {
        await recognize(new URL('/test/fixtures/line-layout.png', location.href))
        return { isSupported: isSupported(), code: null }
      } catch (err) {
        return { isSupported: isSupported(), code: err.code, cause: err.cause?.name }
      }
    })
    assert.deepEqual(outcome, { isSupported: true, code: 'TextDetectorUnavailable', cause: 'NotSupportedError' })
  } finally {
    await browser.close()
    child.kill()
  }
})
