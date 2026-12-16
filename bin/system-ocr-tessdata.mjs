#!/usr/bin/env node
// system-ocr-tessdata vi-VN en-US [--best] [--dir <path>] [--force]
// system-ocr-tessdata --list [--dir <path>]
import { parseArgs } from 'node:util'
import { createRequire } from 'node:module'
import { cacheDir, downloadModels } from '../tessdata.mjs'

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    best: { type: 'boolean' },
    dir: { type: 'string' },
    force: { type: 'boolean' },
    list: { type: 'boolean' },
    help: { type: 'boolean', short: 'h' },
  },
})

if (values.help || (!values.list && positionals.length === 0)) {
  console.log(`Downloads Tesseract models for system-ocr.

  system-ocr-tessdata <lang>... [--best] [--dir <path>] [--force]
  system-ocr-tessdata --list [--dir <path>]

  <lang>   vi-VN, en-US, ja, zh-Hant ... or a model name (vie, eng, chi_tra)
  --best   tessdata_best (larger, slower) instead of tessdata_fast
  --dir    where to put them (default ${cacheDir()})
  --list   the models system-ocr finds`)
  process.exit(values.help ? 0 : 1)
}

if (values.list) {
  const addon = createRequire(import.meta.url)('../index.js')
  console.log(`tesseract ${addon.tesseractVersion() ?? '(not in this build)'}`)
  console.log(addon.tesseractLanguages(values.dir ?? null).join('\n') || '(no models found)')
  process.exit(0)
}

try {
  await downloadModels(positionals, {
    dir: values.dir,
    variant: values.best ? 'best' : 'fast',
    force: values.force,
    onProgress: (p) => {
      if (p.status === 'present') console.error(`${p.name}: already in ${p.file}`)
      if (p.status === 'downloaded') console.error(`${p.name}: ${(p.bytes / 1e6).toFixed(1)} MB -> ${p.file}`)
    },
  })
} catch (err) {
  console.error(`system-ocr-tessdata: ${err.message}`)
  process.exit(1)
}
