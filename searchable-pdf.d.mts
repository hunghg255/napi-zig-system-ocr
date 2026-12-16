import type { OcrAccuracy, OcrResult } from './index.js'

export interface SearchablePdfOptions {
  /** Passed to `recognize`, e.g. `['vi-VN']`. */
  preferredLangs?: string[] | null
  accuracy?: OcrAccuracy
  /** Render resolution for OCR. Default 300. */
  dpi?: number
  /** Longest side of a rendered page, in pixels. Default 8000. */
  maxPixels?: number
  /** Also OCR pages that already have text. Default false. */
  force?: boolean
  /** 0-based page indexes. Default: all. */
  pages?: number[]
  /** Pages recognized at once. Default 2. */
  concurrency?: number
  /** TrueType font for the text layer. Default: System OCR Sans (Latin + Vietnamese). */
  font?: Uint8Array
  password?: string
  /** OCR engine. Default `'auto'`: the system one unless it lacks a requested language (or there is none, Linux), then Tesseract. */
  engine?: 'auto' | 'system' | 'tesseract'
  /** Directory with Tesseract models (`vie.traineddata`, ...); see `@hunghg255/system-ocr/tessdata`. */
  tessdata?: string
  /** Replaces the system OCR (another engine, a test). */
  recognize?: (image: Uint8Array, accuracy?: OcrAccuracy | null, preferredLangs?: string[] | null, signal?: AbortSignal | null) => Promise<Pick<OcrResult, 'lines'>>
  onPage?: (progress: PageProgress) => void
  signal?: AbortSignal
}

export interface PageProgress {
  index: number
  total: number
  status: 'ocr' | 'skipped' | 'failed'
  lines?: number
  ms?: number
  error?: unknown
}

export interface PageReport {
  index: number
  /** `skipped`: the page has text already. */
  status: 'ocr' | 'skipped' | 'failed'
  /** Lines added to the text layer. */
  lines: number
  ms?: number
  error?: unknown
}

/** Adds an invisible OCR text layer to the scanned pages of a PDF. */
export declare function makeSearchablePdf(input: Uint8Array, options?: SearchablePdfOptions): Promise<{ pdf: Uint8Array; pages: PageReport[] }>

/** The text of each page, as PDF viewers extract it. */
export declare function extractText(input: Uint8Array, options?: { password?: string }): Promise<string[]>

/** The @embedpdf/pdfium module this uses, loaded once. */
export declare function loadPdfium(): Promise<unknown>

/** Swaps each tag the engine does not list for one it lists with the same language (vi-VN -> vi-VT on Vision). */
export declare function matchLanguages(
  addon: { supportedLanguages?: (accuracy?: number | null) => string[] },
  accuracy: number | null | undefined,
  langs: string[] | null | undefined,
): string[] | null | undefined
