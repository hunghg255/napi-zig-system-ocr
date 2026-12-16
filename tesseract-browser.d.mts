import type { OcrAccuracy, OcrResult } from './index.js'

/** `https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/{name}.traineddata` */
export declare const DEFAULT_MODEL_URL: string

export type TesseractImage = string | URL | Blob | ArrayBuffer | ArrayBufferView | ImageData | ImageBitmapSource

export interface TesseractRecognizerOptions {
  /** Starts the worker. Default: `new Worker(new URL('./tesseract-worker.mjs', import.meta.url), { type: 'module' })`. */
  worker?: () => Worker
  /** Where the .wasm is, when the loader cannot find it next to itself. */
  wasm?: string | URL
  /** Where models are: `{name}` becomes the model name, or a base URL. Default `DEFAULT_MODEL_URL`. */
  modelUrl?: string
  /** Keep downloaded models in the Cache Storage. Default `true`. */
  cache?: boolean
  onProgress?: (progress: { model: string; loaded: number; total: number }) => void
}

export interface TesseractRecognizer {
  /** Same parameters as the native `recognize` (`accuracy` is ignored); `preferredLangs` are language tags or model names, default `['en-US']`. An abort ends the worker. */
  recognize(image: TesseractImage, accuracy?: OcrAccuracy | null, preferredLangs?: string[] | null, signal?: AbortSignal | null): Promise<OcrResult>
  /** Downloads (or takes from the cache) and loads the models for these languages. */
  preload(preferredLangs: string[], signal?: AbortSignal | null): Promise<void>
  /** Gives a model's bytes (`vie.traineddata` -> `'vie'`) instead of downloading it. */
  loadModel(name: string, bytes: ArrayBuffer | ArrayBufferView): void
  /** Ends the worker; a later call starts another. */
  terminate(): void
}

/** Tesseract (WebAssembly) in a Web Worker. */
export declare function createTesseractRecognizer(options?: TesseractRecognizerOptions): TesseractRecognizer
