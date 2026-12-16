// Searchable PDFs from scans: renders each page with PDFium (the WebAssembly
// build EmbedPDF uses, @embedpdf/pdfium), recognizes it with the system OCR
// and adds the recognized text as an invisible layer at the same place
// (text render mode 3, as OCRmyPDF and Acrobat do). The page looks exactly
// the same; in any viewer - EmbedPDF included - the text can be selected,
// copied and searched.
//
//   import { makeSearchablePdf } from '@hunghg255/system-ocr/searchable-pdf'
//   const { pdf, pages } = await makeSearchablePdf(await readFile('scan.pdf'), { preferredLangs: ['vi-VN'] })
//   await writeFile('scan.ocr.pdf', pdf)
//
// Needs the optional dependency @embedpdf/pdfium. The text layer uses System
// OCR Sans (fonts/: Noto Sans cut down to Latin and Vietnamese, SIL OFL);
// pass `font` (a TrueType file) for other scripts.

import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { deflateSync } from 'node:zlib'

const require = createRequire(import.meta.url)

const FPDF_FONT_TRUETYPE = 2
const FPDF_TEXTRENDERMODE_INVISIBLE = 3
const FPDFBitmap_BGRA = 4
const FPDF_ANNOT = 0x01
// Ignore the scanner's existing text below this many characters (page
// numbers, a stamp): such a page is still treated as a scan.
const TEXT_PAGE_MIN_CHARS = 32

// --- PDFium ----------------------------------------------------------------------

let pdfiumPromise = null

/** The PDFium module, loaded once. */
export function loadPdfium() {
  pdfiumPromise ??= (async () => {
    let pkg
    try {
      pkg = await import('@embedpdf/pdfium')
    } catch (err) {
      throw Object.assign(new Error('@hunghg255/system-ocr/searchable-pdf needs @embedpdf/pdfium: npm install @embedpdf/pdfium'), { cause: err })
    }
    const wasmBinary = readFileSync(require.resolve('@embedpdf/pdfium/pdfium.wasm'))
    const m = await pkg.init({ wasmBinary })
    m.PDFiumExt_Init()
    return m
  })()
  return pdfiumPromise
}

function memory(m) {
  const allocated = []
  return {
    alloc(size) {
      const ptr = m.pdfium.wasmExports.malloc(size)
      if (!ptr) throw new Error('PDFium: out of memory')
      allocated.push(ptr)
      return ptr
    },
    bytes(data) {
      const ptr = this.alloc(data.length)
      m.pdfium.HEAPU8.set(data, ptr)
      return ptr
    },
    utf16(text) {
      const size = (text.length + 1) * 2
      const ptr = this.alloc(size)
      m.pdfium.stringToUTF16(text, ptr, size)
      return ptr
    },
    floats(ptr, count) {
      return Array.from({ length: count }, (_, i) => m.pdfium.getValue(ptr + 4 * i, 'float'))
    },
    freeAll() {
      for (const ptr of allocated.splice(0)) m.pdfium.wasmExports.free(ptr)
    },
  }
}

function saveDocument(m, doc) {
  const writer = m.PDFiumExt_OpenFileWriter()
  try {
    if (!m.PDFiumExt_SaveAsCopy(doc, writer)) throw new Error('PDFium: saving the document failed')
    const size = m.PDFiumExt_GetFileWriterSize(writer)
    const ptr = m.pdfium.wasmExports.malloc(size)
    try {
      m.PDFiumExt_GetFileWriterData(writer, ptr, size)
      return m.pdfium.HEAPU8.slice(ptr, ptr + size)
    } finally {
      m.pdfium.wasmExports.free(ptr)
    }
  } finally {
    m.PDFiumExt_CloseFileWriter(writer)
  }
}

function openDocument(m, mem, data, password) {
  const ptr = mem.bytes(data)
  const doc = m.FPDF_LoadMemDocument(ptr, data.length, password ?? '')
  if (!doc) {
    const code = m.FPDF_GetLastError()
    const reason = { 2: 'file not found or could not be opened', 3: 'not a PDF or corrupted', 4: 'password required or incorrect', 5: 'unsupported security scheme' }[code] ?? `error ${code}`
    throw Object.assign(new Error(`PDFium could not open the PDF: ${reason}`), { code: 'InvalidPdf' })
  }
  // FPDF_LoadMemDocument reads `ptr` lazily: it lives until the document closes.
  return doc
}

/** The page's visible box in PDF points: [left, bottom, right, top]. */
function pageBox(m, mem, page) {
  const rect = mem.alloc(16)
  if (m.FPDF_GetPageBoundingBox(page, rect)) {
    const [left, top, right, bottom] = mem.floats(rect, 4) // FS_RECTF
    return [left, Math.min(top, bottom), right, Math.max(top, bottom)]
  }
  return [0, 0, m.FPDF_GetPageWidthF(page), m.FPDF_GetPageHeightF(page)]
}

function textCharCount(m, page) {
  const textPage = m.FPDFText_LoadPage(page)
  if (!textPage) return 0
  try {
    return m.FPDFText_CountChars(textPage)
  } finally {
    m.FPDFText_ClosePage(textPage)
  }
}

// --- PNG ---------------------------------------------------------------------------

const CRC_TABLE = Array.from({ length: 256 }, (_, n) => {
  let c = n
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
  return c >>> 0
})

function crc32(bytes) {
  let c = 0xffffffff
  for (const b of bytes) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8)
  return (c ^ 0xffffffff) >>> 0
}

function chunk(type, data) {
  const out = Buffer.alloc(12 + data.length)
  out.writeUInt32BE(data.length, 0)
  out.write(type, 4, 'latin1')
  data.copy(out, 8)
  out.writeUInt32BE(crc32(out.subarray(4, 8 + data.length)), 8 + data.length)
  return out
}

/** BGRA rows (PDFium's bitmap) -> an 8-bit grayscale PNG, what OCR needs. */
function encodePng(bgra, width, height, stride) {
  const raw = Buffer.alloc((width + 1) * height)
  for (let y = 0; y < height; y++) {
    const row = y * stride
    const out = y * (width + 1) // filter byte 0
    for (let x = 0; x < width; x++) {
      const p = row + x * 4
      raw[out + 1 + x] = (bgra[p + 2] * 77 + bgra[p + 1] * 150 + bgra[p] * 29) >> 8
    }
  }
  const header = Buffer.alloc(13)
  header.writeUInt32BE(width, 0)
  header.writeUInt32BE(height, 4)
  header[8] = 8 // bit depth
  header[9] = 0 // grayscale
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', header),
    chunk('IDAT', deflateSync(raw, { level: 1 })),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

function renderPage(m, page, width, height) {
  const bitmap = m.FPDFBitmap_CreateEx(width, height, FPDFBitmap_BGRA, 0, 0)
  if (!bitmap) throw new Error(`PDFium: cannot allocate a ${width}×${height} bitmap`)
  try {
    m.FPDFBitmap_FillRect(bitmap, 0, 0, width, height, 0xffffffff)
    m.FPDF_RenderPageBitmap(bitmap, page, 0, 0, width, height, 0, FPDF_ANNOT)
    const stride = m.FPDFBitmap_GetStride(bitmap)
    const ptr = m.FPDFBitmap_GetBuffer(bitmap)
    return encodePng(m.pdfium.HEAPU8.subarray(ptr, ptr + stride * height), width, height, stride)
  } finally {
    m.FPDFBitmap_Destroy(bitmap)
  }
}

// --- the text layer --------------------------------------------------------------------

/**
 * Adds `lines` (normalized, top-left origin boxes) to `page` as invisible
 * text, each stretched to fill its box: selecting it highlights the very
 * place the words are printed.
 */
function addTextLayer(m, mem, doc, page, font, box, lines) {
  const [left, bottom, right, top] = box
  const pageWidth = right - left
  const pageHeight = top - bottom
  const boundsPtr = mem.alloc(16)
  let added = 0
  for (const line of lines) {
    const text = line.text.replace(/\s+/g, ' ').trim()
    const b = line.boundingBox
    if (!text || !(b.width > 0) || !(b.height > 0)) continue
    const targetW = b.width * pageWidth
    const targetH = b.height * pageHeight
    const x = left + b.x * pageWidth
    const y = top - (b.y + b.height) * pageHeight

    const obj = m.FPDFPageObj_CreateTextObj(doc, font, targetH)
    if (!obj) continue
    if (!m.FPDFText_SetText(obj, mem.utf16(text))) {
      m.FPDFPageObj_Destroy(obj)
      continue
    }
    m.FPDFTextObj_SetTextRenderMode(obj, FPDF_TEXTRENDERMODE_INVISIBLE)
    // The glyphs' own box at the origin, then scaled and moved onto the line.
    if (!m.FPDFPageObj_GetBounds(obj, boundsPtr, boundsPtr + 4, boundsPtr + 8, boundsPtr + 12)) {
      m.FPDFPageObj_Destroy(obj)
      continue
    }
    const [l, bt, r, t] = mem.floats(boundsPtr, 4)
    const sx = r > l ? targetW / (r - l) : 1
    const sy = t > bt ? targetH / (t - bt) : 1
    m.FPDFPageObj_Transform(obj, sx, 0, 0, sy, x - l * sx, y - bt * sy)
    m.FPDFPage_InsertObject(page, obj)
    added++
  }
  if (added && !m.FPDFPage_GenerateContent(page)) throw new Error('PDFium: writing the page content failed')
  return added
}

/** System OCR Sans: Noto Sans cut down to Latin and Vietnamese (73 KB). */
function defaultFont() {
  return readFileSync(new URL('./fonts/SystemOCRSans-Regular.ttf', import.meta.url))
}

async function defaultRecognize({ engine, tessdata } = {}) {
  const mod = await import('@hunghg255/system-ocr')
  const addon = mod.recognize ? mod : mod.default
  const engineOptions = engine || tessdata ? { engine: engine ?? null, tessdata: tessdata ?? null } : null
  return (image, accuracy, langs, signal) =>
    addon.recognize(image, accuracy, matchLanguages(addon, accuracy, langs), signal ?? null, engineOptions)
}

// Engines name languages their own way (Vision says vi-VT for Vietnamese):
// a tag the engine does not list is swapped for one it lists with the same
// language, e.g. vi-VN -> vi-VT.
export function matchLanguages(addon, accuracy, langs) {
  if (!langs?.length || typeof addon.supportedLanguages !== 'function') return langs
  let supported
  try {
    supported = addon.supportedLanguages(accuracy)
  } catch {
    return langs
  }
  if (!supported.length) return langs
  const primary = (tag) => tag.toLowerCase().split(/[-_]/)[0]
  return langs.map((tag) => {
    if (supported.some((s) => s.toLowerCase() === tag.toLowerCase())) return tag
    return supported.find((s) => primary(s) === primary(tag)) ?? tag
  })
}

// --- public API ----------------------------------------------------------------------

/**
 * @param {Uint8Array} input the PDF
 * @param {object} [options]
 * @param {string[]} [options.preferredLangs] passed to `recognize` (e.g. ['vi-VN'])
 * @param {number} [options.accuracy] OcrAccuracy (default Accurate)
 * @param {number} [options.dpi] render resolution for OCR (default 300)
 * @param {number} [options.maxPixels] longest side of a rendered page (default 8000)
 * @param {boolean} [options.force] OCR pages that already have text too (default false)
 * @param {number[]} [options.pages] 0-based page indexes to process (default all)
 * @param {number} [options.concurrency] pages recognized at once (default 2)
 * @param {Uint8Array} [options.font] TrueType font for the text layer (default Noto Sans)
 * @param {string} [options.password]
 * @param {'auto'|'system'|'tesseract'} [options.engine] OCR engine (default 'auto': the system one unless it lacks a language, then Tesseract)
 * @param {string} [options.tessdata] directory with Tesseract models (vie.traineddata, ...)
 * @param {(image: Uint8Array, accuracy?: number, langs?: string[], signal?: AbortSignal) => Promise<{lines: {text: string, boundingBox: {x:number,y:number,width:number,height:number}}[]}>} [options.recognize]
 * @param {(progress: {index: number, total: number, status: 'ocr'|'skipped'|'failed', lines?: number, ms?: number, error?: unknown}) => void} [options.onPage]
 * @param {AbortSignal} [options.signal]
 */
export async function makeSearchablePdf(input, options = {}) {
  const {
    preferredLangs = null,
    accuracy = 1,
    dpi = 300,
    maxPixels = 8000,
    force = false,
    concurrency = 2,
    password,
    onPage,
    signal,
  } = options
  const recognize = options.recognize ?? (await defaultRecognize(options))
  const fontData = options.font ?? defaultFont()

  const m = await loadPdfium()
  const mem = memory(m)
  let doc = 0
  try {
    doc = openDocument(m, mem, input, password)
    const fontPtr = mem.bytes(fontData)
    const font = m.FPDFText_LoadFont(doc, fontPtr, fontData.length, FPDF_FONT_TRUETYPE, true)
    if (!font) throw new Error('PDFium could not load the font for the text layer')

    const total = m.FPDF_GetPageCount(doc)
    const wanted = options.pages ?? Array.from({ length: total }, (_, i) => i)
    const report = []

    // Render on this thread (PDFium is single-threaded), recognize a few
    // pages at once on the OCR engine's threads.
    const jobs = wanted.filter((index) => index >= 0 && index < total)

    const render = (index) => {
      const page = m.FPDF_LoadPage(doc, index)
      try {
        if (!force && textCharCount(m, page) >= TEXT_PAGE_MIN_CHARS) return null
        const rotation = m.FPDFPage_GetRotation(page)
        if (rotation) m.FPDFPage_SetRotation(page, 0)
        const box = pageBox(m, mem, page)
        let scale = dpi / 72
        const longest = Math.max(box[2] - box[0], box[3] - box[1]) * scale
        if (longest > maxPixels) scale *= maxPixels / longest
        const width = Math.max(1, Math.round((box[2] - box[0]) * scale))
        const height = Math.max(1, Math.round((box[3] - box[1]) * scale))
        const png = renderPage(m, page, width, height)
        if (rotation) m.FPDFPage_SetRotation(page, rotation)
        return png
      } finally {
        m.FPDF_ClosePage(page)
      }
    }

    let next = 0
    const results = new Map()
    const worker = async () => {
      while (next < jobs.length) {
        if (signal?.aborted) throw signal.reason ?? new DOMException('This operation was aborted', 'AbortError')
        const index = jobs[next++]
        const png = render(index)
        if (!png) {
          results.set(index, { index, status: 'skipped' })
          onPage?.({ index, total, status: 'skipped' })
          continue
        }
        const start = Date.now()
        try {
          const result = await recognize(png, accuracy, preferredLangs, signal)
          results.set(index, { index, status: 'ocr', lines: result.lines, ms: Date.now() - start })
        } catch (error) {
          if (error?.name === 'AbortError') throw error
          // A blank page is not an error.
          const status = error?.code === 'NoTextRecognized' ? 'ocr' : 'failed'
          results.set(index, { index, status, lines: [], error: status === 'failed' ? error : undefined, ms: Date.now() - start })
        }
        const r = results.get(index)
        onPage?.({ index, total, status: r.status, lines: r.lines.length, ms: r.ms, error: r.error })
      }
    }
    await Promise.all(Array.from({ length: Math.max(1, Math.min(concurrency, jobs.length)) }, worker))

    // Write the text layers (PDFium again, on this thread).
    for (const index of jobs) {
      const r = results.get(index)
      if (r.status !== 'ocr' || !r.lines.length) {
        report.push({ index, status: r.status, lines: 0, ms: r.ms, error: r.error })
        continue
      }
      const page = m.FPDF_LoadPage(doc, index)
      try {
        const rotation = m.FPDFPage_GetRotation(page)
        if (rotation) m.FPDFPage_SetRotation(page, 0)
        const added = addTextLayer(m, mem, doc, page, font, pageBox(m, mem, page), r.lines)
        if (rotation) m.FPDFPage_SetRotation(page, rotation)
        report.push({ index, status: 'ocr', lines: added, ms: r.ms })
      } finally {
        m.FPDF_ClosePage(page)
      }
    }

    return { pdf: saveDocument(m, doc), pages: report }
  } finally {
    if (doc) m.FPDF_CloseDocument(doc)
    mem.freeAll()
  }
}

/** The text PDFium extracts from each page (what a viewer selects and searches). */
export async function extractText(input, { password } = {}) {
  const m = await loadPdfium()
  const mem = memory(m)
  let doc = 0
  try {
    doc = openDocument(m, mem, input, password)
    const out = []
    for (let i = 0, n = m.FPDF_GetPageCount(doc); i < n; i++) {
      const page = m.FPDF_LoadPage(doc, i)
      const textPage = m.FPDFText_LoadPage(page)
      const count = m.FPDFText_CountChars(textPage)
      const buf = mem.alloc((count + 1) * 2)
      const written = m.FPDFText_GetText(textPage, 0, count, buf)
      out.push(written > 0 ? m.pdfium.UTF16ToString(buf) : '')
      m.FPDFText_ClosePage(textPage)
      m.FPDF_ClosePage(page)
    }
    return out
  } finally {
    if (doc) m.FPDF_CloseDocument(doc)
    mem.freeAll()
  }
}
