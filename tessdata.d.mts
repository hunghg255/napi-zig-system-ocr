/** Where models are downloaded by default; the addon searches it too. */
export declare function cacheDir(): string
/** `vi-VN` -> `vie`, `zh-Hant` -> `chi_tra`; `vie+eng` -> [`vie`, `eng`]. */
export declare function modelNames(langs: string | string[]): string[]
export interface DownloadProgress {
  name: string
  file: string
  status: 'present' | 'downloading' | 'downloaded'
  bytes?: number
}
/** Downloads the models for `langs` into `dir` (default `cacheDir()`), skipping those already there. */
export declare function downloadModels(
  langs: string | string[],
  options?: {
    dir?: string
    /** `'fast'` (default, tessdata_fast) or `'best'` (tessdata_best: larger, slower). */
    variant?: 'fast' | 'best'
    force?: boolean
    signal?: AbortSignal
    onProgress?: (progress: DownloadProgress) => void
  },
): Promise<string[]>
