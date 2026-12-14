import type { OcrAccuracy, OcrResult, TextDetection } from './index.js'

/** What `TextDetector.detect()` gives, or a stand-in's equivalent. */
export interface Detector {
  detect(image: ImageBitmap): Promise<ArrayLike<{ rawValue: string; boundingBox: { x: number; y: number; width: number; height: number } }>>
}

export type BrowserImage = string | URL | Blob | ArrayBuffer | ArrayBufferView | ImageBitmapSource

export interface Recognizer {
  /** Same shape as the native `recognize`; `accuracy` and `preferredLangs` are accepted but TextDetector takes no hints. */
  recognize(image: BrowserImage, accuracy?: OcrAccuracy | null, preferredLangs?: string[] | null, signal?: AbortSignal | null): Promise<OcrResult>
  /** Whether a TextDetector (or the given detector) is there. Chromium on Linux has one behind a flag that cannot detect. */
  isSupported(): boolean
}

export declare function createRecognizer(
  addon: { fromTextDetections(detections: TextDetection[], imageWidth: number, imageHeight: number): OcrResult },
  options?: { detector?: Detector },
): Recognizer
