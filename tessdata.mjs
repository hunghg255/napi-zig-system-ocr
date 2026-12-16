// Tesseract models (`<name>.traineddata`) for the Tesseract engine:
// where system-ocr looks for them and a downloader for the official ones
// (github.com/tesseract-ocr/tessdata_fast, Apache-2.0).
//
//   import { downloadModels } from 'system-ocr/tessdata'
//   await downloadModels(['vi-VN', 'en-US'])      // vie + eng, into cacheDir()
import { createRequire } from 'node:module'
import { mkdir, rename, rm, stat, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'

const require = createRequire(import.meta.url)

/** Where models are downloaded by default; the addon searches it too. */
export function cacheDir() {
  const env = process.env
  if (process.platform === 'win32') return join(env.LOCALAPPDATA || join(homedir(), 'AppData', 'Local'), 'system-ocr', 'tessdata')
  if (process.platform === 'darwin') return join(env.HOME || homedir(), 'Library', 'Caches', 'system-ocr', 'tessdata')
  return join(env.XDG_CACHE_HOME || join(env.HOME || homedir(), '.cache'), 'system-ocr', 'tessdata')
}

/** `vi-VN` -> `vie`, `zh-Hant` -> `chi_tra`; `vie+eng` -> [`vie`, `eng`]. */
export function modelNames(langs) {
  const addon = require('./index.js')
  const names = []
  for (const lang of [langs].flat()) {
    for (const part of String(lang).split('+')) {
      const name = addon.tesseractModelName(part.trim())
      if (name && !names.includes(name)) names.push(name)
    }
  }
  return names
}

const sources = {
  fast: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main',
  best: 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_best/main',
}

/**
 * Downloads the models for `langs` into `dir` (default `cacheDir()`),
 * skipping those already there. Returns the file paths.
 */
export async function downloadModels(langs, { dir = cacheDir(), variant = 'fast', force = false, signal, onProgress } = {}) {
  const base = sources[variant]
  if (!base) throw new TypeError(`variant must be 'fast' or 'best', not ${variant}`)
  await mkdir(dir, { recursive: true })
  const files = []
  for (const name of modelNames(langs)) {
    if (!/^[A-Za-z0-9_]+$/.test(name)) throw new TypeError(`not a Tesseract model name: ${name}`)
    const file = join(dir, `${name}.traineddata`)
    files.push(file)
    if (!force && (await stat(file).catch(() => null))?.size > 0) {
      onProgress?.({ name, file, status: 'present' })
      continue
    }
    onProgress?.({ name, file, status: 'downloading' })
    const response = await fetch(`${base}/${name}.traineddata`, { signal })
    if (!response.ok) {
      throw Object.assign(new Error(`could not download ${name}.traineddata (HTTP ${response.status}): is '${name}' a Tesseract language?`), { code: 'ModelNotFound' })
    }
    const bytes = Buffer.from(await response.arrayBuffer())
    const tmp = `${file}.${process.pid}.tmp`
    try {
      await writeFile(tmp, bytes)
      await rename(tmp, file)
    } finally {
      await rm(tmp, { force: true })
    }
    onProgress?.({ name, file, status: 'downloaded', bytes: bytes.length })
  }
  return files
}
