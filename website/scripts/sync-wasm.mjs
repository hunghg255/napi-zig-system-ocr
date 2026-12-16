// Copies the WebAssembly build of the addon (npm run build:wasm in the
// repository root) and the browser glue next to the site's theme, where
// the playground imports them and Vite bundles them (the .wasm as an
// asset, emnapi from this site's node_modules).
import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../', import.meta.url))
const out = fileURLToPath(new URL('../.vitepress/wasm/', import.meta.url))
const files = [
  'system-ocr.wasm32-wasi.wasm',
  'system-ocr.wasm32-wasi.browser-load.mjs',
  'browser-ocr.mjs',
  'tesseract-browser.mjs',
  'tesseract-worker.mjs',
]

const missing = files.filter((f) => !existsSync(root + f))
if (missing.length) {
  console.error(`sync-wasm: missing ${missing.join(', ')}: run "npm run build:wasm" in the repository root first`)
  process.exit(1)
}
mkdirSync(out, { recursive: true })
for (const f of files) copyFileSync(root + f, out + f)
// The worker imports the loader by the package's name; here it is a file.
const worker = out + 'tesseract-worker.mjs'
writeFileSync(worker, readFileSync(worker, 'utf8').replace("from '@hunghg255/system-ocr/wasm32-wasi/load'", "from './system-ocr.wasm32-wasi.browser-load.mjs'"))
mkdirSync(fileURLToPath(new URL('../public/samples/', import.meta.url)), { recursive: true })
for (const f of ['sample.png', 'line-layout.png', 'scan-vi.png']) {
  copyFileSync(`${root}test/fixtures/${f}`, fileURLToPath(new URL(`../public/samples/${f}`, import.meta.url)))
}
console.log(`sync-wasm: copied ${files.length} files to .vitepress/wasm/`)
