<script setup lang="ts">
// The playground: the real wasm32-wasi build of the addon (through emnapi)
// and browser-ocr.mjs / tesseract-browser.mjs, as an app would use them.
// Two tools:
//  - OCR an image with Tesseract compiled to WebAssembly (in a Web Worker),
//    or with the browser's TextDetector finished in Zig;
//  - run the Zig post-processing (fromTextDetections) on detections you
//    edit, which works in every browser.
import { computed, onBeforeUnmount, onMounted, reactive, ref, shallowRef, watch } from 'vue'

const props = withDefaults(defineProps<{ lang?: 'en' | 'vi' }>(), { lang: 'en' })

const messages = {
  en: {
    wasm: 'WebAssembly module',
    loading: 'loading…',
    loaded: 'loaded',
    failed: 'failed to load',
    engine: 'Recognition engine',
    probing: 'checking…',
    ready: 'TextDetector ready',
    missing: 'no TextDetector in this browser',
    notImplemented: 'TextDetector present, but no backend on this OS',
    tabOcr: 'Recognize an image',
    tabZig: 'Zig post-processing',
    drop: 'Drop an image here, paste one (Ctrl/⌘+V), or',
    browse: 'choose a file',
    samples: 'Samples',
    accuracy: 'Accuracy',
    langs: 'Preferred languages',
    langsHint: 'Tesseract downloads the models for these once (tessdata_fast, cached by the browser); TextDetector takes no hints.',
    use: 'Engine',
    tesseract: 'Tesseract (WebAssembly)',
    textDetector: 'TextDetector (system OCR)',
    tesseractReady: 'Tesseract {v} (WebAssembly, in a worker)',
    downloading: 'Downloading {model}.traineddata',
    recognizeMs: 'recognition',
    run: 'Recognize',
    running: 'Recognizing…',
    text: 'Text',
    lines: 'Lines',
    copy: 'Copy',
    copied: 'Copied',
    json: 'OcrResult (JSON)',
    timing: 'Timing',
    decode: 'decode + detect',
    zig: 'Zig post-processing',
    total: 'total',
    node: 'Same call in Node.js (native addon)',
    sendToZig: 'Open these detections in the Zig tab',
    noEngineTitle: 'No TextDetector here: Tesseract recognizes',
    noEngineBody:
      'Browsers cannot reach the system OCR from WebAssembly; Chromium exposes it as TextDetector on macOS, Windows, ChromeOS and Android, behind chrome://flags/#enable-experimental-web-platform-features. Everywhere else, Tesseract 5 compiled to WebAssembly runs in a Web Worker: the image never leaves this page, only the language models are downloaded (once).',
    zigIntro:
      'TextDetector reports boxes in pixels and in no particular order. The Zig code (compiled to wasm) orders them into rows, normalizes each box to the image and formats the text. Edit the detections and watch the result update.',
    detections: 'Input: image size and detections',
    reset: 'Example',
    shuffle: 'Shuffle order',
    result: 'Output: OcrResult',
    preview: 'Preview: input boxes (dashed) and reading order',
    invalidJson: 'Invalid JSON',
    noImage: 'Choose an image first.',
    error: 'Error',
  },
  vi: {
    wasm: 'Module WebAssembly',
    loading: 'đang tải…',
    loaded: 'đã tải',
    failed: 'không tải được',
    engine: 'Engine nhận dạng',
    probing: 'đang kiểm tra…',
    ready: 'TextDetector sẵn sàng',
    missing: 'trình duyệt này không có TextDetector',
    notImplemented: 'có TextDetector nhưng hệ điều hành này không có backend',
    tabOcr: 'Nhận dạng ảnh',
    tabZig: 'Hậu xử lý bằng Zig',
    drop: 'Thả ảnh vào đây, dán (Ctrl/⌘+V), hoặc',
    browse: 'chọn file',
    samples: 'Ảnh mẫu',
    accuracy: 'Độ chính xác',
    langs: 'Ngôn ngữ ưu tiên',
    langsHint: 'Tesseract tải model cho các ngôn ngữ này một lần (tessdata_fast, trình duyệt lưu cache); TextDetector không nhận gợi ý.',
    use: 'Engine',
    tesseract: 'Tesseract (WebAssembly)',
    textDetector: 'TextDetector (OCR hệ thống)',
    tesseractReady: 'Tesseract {v} (WebAssembly, chạy trong worker)',
    downloading: 'Đang tải {model}.traineddata',
    recognizeMs: 'nhận dạng',
    run: 'Nhận dạng',
    running: 'Đang nhận dạng…',
    text: 'Văn bản',
    lines: 'Các dòng',
    copy: 'Sao chép',
    copied: 'Đã chép',
    json: 'OcrResult (JSON)',
    timing: 'Thời gian',
    decode: 'giải mã + nhận dạng',
    zig: 'hậu xử lý Zig',
    total: 'tổng',
    node: 'Lời gọi tương ứng trong Node.js (addon native)',
    sendToZig: 'Mở các detection này ở tab Zig',
    noEngineTitle: 'Không có TextDetector: Tesseract nhận dạng',
    noEngineBody:
      'Từ WebAssembly không gọi được OCR của hệ điều hành; Chromium cung cấp nó qua TextDetector trên macOS, Windows, ChromeOS và Android, sau cờ chrome://flags/#enable-experimental-web-platform-features. Ở mọi nơi khác, Tesseract 5 biên dịch ra WebAssembly chạy trong Web Worker: ảnh không rời khỏi trang, chỉ tải model ngôn ngữ (một lần).',
    zigIntro:
      'TextDetector trả về các khung theo pixel, không theo thứ tự nào. Code Zig (biên dịch ra wasm) xếp chúng thành hàng, chuẩn hoá khung theo kích thước ảnh và ghép văn bản. Sửa dữ liệu bên dưới và xem kết quả cập nhật ngay.',
    detections: 'Đầu vào: kích thước ảnh và detection',
    reset: 'Ví dụ',
    shuffle: 'Đảo thứ tự',
    result: 'Đầu ra: OcrResult',
    preview: 'Xem trước: khung đầu vào (nét đứt) và thứ tự đọc',
    invalidJson: 'JSON không hợp lệ',
    noImage: 'Hãy chọn ảnh trước.',
    error: 'Lỗi',
  },
} as const
const t = computed(() => messages[props.lang])

// --- the addon ---------------------------------------------------------------------

type Box = { x: number; y: number; width: number; height: number }
type Line = { text: string; confidence: number; boundingBox: Box }
type Result = { text: string; confidence: number; lines: Line[] }
type Detection = { rawValue: string; boundingBox: Box }

const addon = shallowRef<any>(null)
const createRecognizer = shallowRef<any>(null)
const tesseract = shallowRef<any>(null)
const useEngine = ref<'tesseract' | 'system'>('tesseract')
const progress = ref('')
const wasm = reactive({ state: 'loading' as 'loading' | 'loaded' | 'failed', ms: 0, kb: 0, exports: [] as string[], error: '' })
const engineState = ref<'probing' | 'ready' | 'missing' | 'notImplemented'>('probing')

async function probeEngine() {
  const TD = (globalThis as any).TextDetector
  if (typeof TD !== 'function') return 'missing'
  try {
    const canvas = new OffscreenCanvas(16, 16)
    canvas.getContext('2d')!.fillRect(0, 0, 16, 16)
    await new TD().detect(await createImageBitmap(canvas))
    return 'ready'
  } catch (err: any) {
    return err?.name === 'NotSupportedError' ? 'notImplemented' : 'ready'
  }
}

onMounted(async () => {
  const start = performance.now()
  try {
    const [{ load }, glue, tess, { default: wasmUrl }] = await Promise.all([
      import('../wasm/system-ocr.wasm32-wasi.browser-load.mjs'),
      import('../wasm/browser-ocr.mjs'),
      import('../wasm/tesseract-browser.mjs'),
      import('../wasm/system-ocr.wasm32-wasi.wasm?url'),
    ])
    // (One .wasm for the page and the worker: fetched once.)
    addon.value = await load({ wasm: wasmUrl })
    createRecognizer.value = glue.createRecognizer
    tesseract.value = tess.createTesseractRecognizer({
      wasm: new URL(wasmUrl, location.href).href,
      onProgress: ({ model, loaded, total }: { model: string; loaded: number; total: number }) => {
        const amount = total ? `${Math.round((loaded / total) * 100)}%` : `${(loaded / 1e6).toFixed(1)} MB`
        progress.value = `${t.value.downloading.replace('{model}', model)} · ${amount}`
      },
    })
    wasm.ms = performance.now() - start
    const entry = performance.getEntriesByType('resource').find((e) => e.name.endsWith('.wasm')) as PerformanceResourceTiming | undefined
    wasm.kb = entry ? (entry.decodedBodySize || entry.encodedBodySize) / 1024 : 0
    wasm.exports = Object.keys(addon.value)
    wasm.state = 'loaded'
    runZig()
  } catch (err: any) {
    wasm.state = 'failed'
    wasm.error = String(err?.message ?? err)
  }
  engineState.value = await probeEngine()
  useEngine.value = engineState.value === 'ready' ? 'system' : 'tesseract'
  window.addEventListener('paste', onPaste)
})

// --- tab 1: recognize an image ----------------------------------------------------------

const tab = ref<'ocr' | 'zig'>('ocr')
const image = shallowRef<{ name: string; blob: Blob; url: string; width: number; height: number } | null>(null)
const accuracy = ref(1)
const langs = ref('en-US')
const running = ref(false)
const ocr = shallowRef<Result | null>(null)
const ocrError = ref('')
const timing = reactive({ detect: 0, zig: 0, total: 0 })
const lastDetections = shallowRef<{ imageWidth: number; imageHeight: number; detections: Detection[] } | null>(null)
const hovered = ref(-1)
const dragging = ref(false)
const copied = ref(false)
const base = import.meta.env.BASE_URL
const samples = [
  { name: 'line-layout.png', url: `${base}samples/line-layout.png` },
  { name: 'sample.png', url: `${base}samples/sample.png` },
  { name: 'scan-vi.png', url: `${base}samples/scan-vi.png`, langs: 'vi-VN' },
]

async function setImage(blob: Blob, name: string) {
  if (image.value) URL.revokeObjectURL(image.value.url)
  const bitmap = await createImageBitmap(blob)
  image.value = { name, blob, url: URL.createObjectURL(blob), width: bitmap.width, height: bitmap.height }
  bitmap.close()
  ocr.value = null
  ocrError.value = ''
  if (canRecognize.value) recognizeImage()
}

const canRecognize = computed(() => wasm.state === 'loaded' && (useEngine.value === 'tesseract' || engineState.value === 'ready'))

async function loadSample(sample: { name: string; url: string; langs?: string }) {
  if (sample.langs) langs.value = sample.langs
  setImage(await (await fetch(sample.url)).blob(), sample.name)
}

function onFile(event: Event) {
  const file = (event.target as HTMLInputElement).files?.[0]
  if (file) setImage(file, file.name)
}

function onDrop(event: DragEvent) {
  dragging.value = false
  const file = event.dataTransfer?.files?.[0]
  if (file && file.type.startsWith('image/')) setImage(file, file.name)
}

function onPaste(event: ClipboardEvent) {
  if (tab.value !== 'ocr') return
  const item = Array.from(event.clipboardData?.items ?? []).find((i) => i.type.startsWith('image/'))
  const file = item?.getAsFile()
  if (file) setImage(file, 'pasted image')
}

onBeforeUnmount(() => {
  window.removeEventListener('paste', onPaste)
  tesseract.value?.terminate()
  if (image.value) URL.revokeObjectURL(image.value.url)
})

const plain = (d: any): Detection => ({
  rawValue: String(d.rawValue ?? ''),
  boundingBox: { x: +d.boundingBox.x, y: +d.boundingBox.y, width: +d.boundingBox.width, height: +d.boundingBox.height },
})

async function recognizeImage() {
  if (!image.value) {
    ocrError.value = t.value.noImage
    return
  }
  running.value = true
  ocrError.value = ''
  ocr.value = null
  if (useEngine.value === 'tesseract') return recognizeWithTesseract()
  const native = new (globalThis as any).TextDetector()
  let raw: Detection[] = []
  let detectEnd = 0
  // Wraps the real detector to time it and keep what it reported.
  const detector = {
    async detect(bitmap: ImageBitmap) {
      const found = await native.detect(bitmap)
      detectEnd = performance.now()
      raw = Array.from(found, plain)
      return found
    },
  }
  const { recognize } = createRecognizer.value(addon.value, { detector })
  const start = performance.now()
  try {
    const languages = langs.value.split(',').map((s) => s.trim()).filter(Boolean)
    const result: Result = await recognize(image.value.blob, accuracy.value, languages)
    const end = performance.now()
    timing.total = end - start
    timing.detect = detectEnd - start
    timing.zig = end - detectEnd
    ocr.value = result
    lastDetections.value = { imageWidth: image.value.width, imageHeight: image.value.height, detections: raw }
  } catch (err: any) {
    ocrError.value = `${err?.code ?? err?.name ?? t.value.error}: ${err?.message ?? err}`
    if (raw.length) lastDetections.value = { imageWidth: image.value.width, imageHeight: image.value.height, detections: raw }
  } finally {
    running.value = false
  }
}

async function recognizeWithTesseract() {
  const start = performance.now()
  try {
    const languages = langs.value.split(',').map((s) => s.trim()).filter(Boolean)
    const result: Result = await tesseract.value.recognize(image.value!.blob, accuracy.value, languages)
    timing.total = performance.now() - start
    timing.detect = timing.total
    timing.zig = 0
    ocr.value = result
    lastDetections.value = null
  } catch (err: any) {
    ocrError.value = `${err?.code ?? err?.name ?? t.value.error}: ${err?.message ?? err}`
  } finally {
    progress.value = ''
    running.value = false
  }
}

async function copyText() {
  if (!ocr.value) return
  await navigator.clipboard.writeText(ocr.value.text)
  copied.value = true
  setTimeout(() => (copied.value = false), 1200)
}

const nodeSnippet = computed(() => {
  const languages = langs.value.split(',').map((s) => s.trim()).filter(Boolean)
  const acc = accuracy.value === 0 ? 'OcrAccuracy.Fast' : 'OcrAccuracy.Accurate'
  const name = image.value?.name ?? 'image.png'
  return `import { recognize, OcrAccuracy } from '@hunghg255/system-ocr'

// Node.js: the system OCR, or Tesseract where it lacks a language.
// In browsers the same call runs this playground's engines.
const { text, lines } = await recognize(
  './${name}',
  ${acc},
  ${JSON.stringify(languages)},
)`
})

const pct = (v: number) => `${(v * 100).toFixed(1)}%`
const fmt = (v: number) => v.toFixed(3)

// --- tab 2: the Zig post-processing -------------------------------------------------------

const example = {
  imageWidth: 640,
  imageHeight: 360,
  detections: [
    { rawValue: 'BOTTOM', boundingBox: { x: 180, y: 250, width: 280, height: 60 } },
    { rawValue: 'world', boundingBox: { x: 330, y: 64, width: 170, height: 56 } },
    { rawValue: 'second line', boundingBox: { x: 120, y: 150, width: 300, height: 48 } },
    { rawValue: 'Hello', boundingBox: { x: 120, y: 60, width: 180, height: 60 } },
  ],
}
const source = ref(JSON.stringify(example, null, 2))
const zigResult = shallowRef<Result | null>(null)
const zigInput = shallowRef<typeof example | null>(null)
const zigError = ref('')
const zigMs = ref(0)

function runZig() {
  if (!addon.value) return
  let input: any
  try {
    input = JSON.parse(source.value)
  } catch (err: any) {
    zigError.value = `${t.value.invalidJson}: ${err.message}`
    zigResult.value = null
    return
  }
  zigInput.value = input
  try {
    const start = performance.now()
    zigResult.value = addon.value.fromTextDetections(input.detections ?? [], Number(input.imageWidth), Number(input.imageHeight))
    zigMs.value = performance.now() - start
    zigError.value = ''
  } catch (err: any) {
    zigResult.value = null
    zigError.value = `${err?.code ?? t.value.error}: ${err?.message ?? err}`
  }
}

let timer: ReturnType<typeof setTimeout> | undefined
watch(source, () => {
  clearTimeout(timer)
  timer = setTimeout(runZig, 120)
})

function resetExample() {
  source.value = JSON.stringify(example, null, 2)
}

function shuffle() {
  try {
    const input = JSON.parse(source.value)
    const list = [...(input.detections ?? [])]
    for (let i = list.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      ;[list[i], list[j]] = [list[j], list[i]]
    }
    source.value = JSON.stringify({ ...input, detections: list }, null, 2)
  } catch {}
}

function openInZig() {
  if (!lastDetections.value) return
  source.value = JSON.stringify(lastDetections.value, null, 2)
  tab.value = 'zig'
}

const viewBox = computed(() => {
  const w = Number(zigInput.value?.imageWidth) || 1
  const h = Number(zigInput.value?.imageHeight) || 1
  return { w, h }
})
</script>

<template>
  <div class="pg" :data-wasm="wasm.state" :data-engine="engineState">
    <div class="pg-status">
      <div class="pg-chip" :class="wasm.state">
        <span class="dot" />
        <span class="label">{{ t.wasm }}</span>
        <span class="value" v-if="wasm.state === 'loading'">{{ t.loading }}</span>
        <span class="value" v-else-if="wasm.state === 'loaded'">
          {{ t.loaded }} · {{ wasm.ms.toFixed(0) }} ms<template v-if="wasm.kb"> · {{ wasm.kb.toFixed(0) }} KB</template>
        </span>
        <span class="value" v-else>{{ t.failed }}: {{ wasm.error }}</span>
      </div>
      <div class="pg-chip" :class="engineState === 'ready' ? 'loaded' : engineState === 'probing' ? 'loading' : 'warn'">
        <span class="dot" />
        <span class="label">TextDetector</span>
        <span class="value">{{ t[engineState] }}</span>
      </div>
      <div class="pg-chip" :class="wasm.state" v-if="wasm.state === 'loaded' && addon?.tesseractVersion?.()">
        <span class="dot" />
        <span class="label">{{ t.engine }}</span>
        <span class="value">{{ t.tesseractReady.replace('{v}', addon.tesseractVersion()) }}</span>
      </div>
      <div class="pg-exports" v-if="wasm.exports.length">
        <code v-for="name in wasm.exports" :key="name">{{ name }}</code>
      </div>
    </div>

    <div class="pg-tabs" role="tablist">
      <button role="tab" :aria-selected="tab === 'ocr'" :class="{ active: tab === 'ocr' }" @click="tab = 'ocr'">{{ t.tabOcr }}</button>
      <button role="tab" :aria-selected="tab === 'zig'" :class="{ active: tab === 'zig' }" @click="tab = 'zig'">{{ t.tabZig }}</button>
    </div>

    <!-- Tab 1 -->
    <section v-show="tab === 'ocr'" class="pg-panel">
      <div v-if="(engineState === 'missing' || engineState === 'notImplemented') && useEngine === 'tesseract'" class="pg-callout">
        <strong>{{ t.noEngineTitle }}</strong>
        <p>{{ t.noEngineBody }}</p>
      </div>

      <div class="pg-grid">
        <div class="pg-col">
          <label
            class="pg-drop"
            :class="{ dragging, has: image }"
            @dragover.prevent="dragging = true"
            @dragleave="dragging = false"
            @drop.prevent="onDrop"
          >
            <template v-if="image">
              <div class="pg-stage" :style="{ aspectRatio: `${image.width} / ${image.height}`, maxWidth: `${(480 * image.width) / image.height}px` }">
                <img :src="image.url" :alt="image.name" />
                <svg v-if="ocr" viewBox="0 0 1 1" preserveAspectRatio="none" class="pg-overlay">
                  <rect
                    v-for="(line, i) in ocr.lines"
                    :key="i"
                    :x="line.boundingBox.x"
                    :y="line.boundingBox.y"
                    :width="line.boundingBox.width"
                    :height="line.boundingBox.height"
                    :class="{ hot: hovered === i }"
                    vector-effect="non-scaling-stroke"
                    @mouseenter="hovered = i"
                    @mouseleave="hovered = -1"
                  />
                </svg>
              </div>
              <div class="pg-meta">{{ image.name }} · {{ image.width }}×{{ image.height }}</div>
            </template>
            <span v-else class="pg-drop-text">{{ t.drop }} <u>{{ t.browse }}</u></span>
            <input type="file" accept="image/*" @change="onFile" />
          </label>

          <div class="pg-row">
            <span class="pg-muted">{{ t.samples }}:</span>
            <button v-for="s in samples" :key="s.name" class="pg-btn ghost" :data-sample="s.name" @click="loadSample(s)">{{ s.name }}</button>
          </div>

          <div class="pg-options">
            <label>
              <span>{{ t.use }}</span>
              <select v-model="useEngine" data-testid="engine">
                <option value="tesseract">{{ t.tesseract }}</option>
                <option value="system" :disabled="engineState !== 'ready'">{{ t.textDetector }}</option>
              </select>
            </label>
            <label v-if="useEngine === 'system'">
              <span>{{ t.accuracy }}</span>
              <select v-model.number="accuracy">
                <option :value="1">Accurate</option>
                <option :value="0">Fast</option>
              </select>
            </label>
            <label class="grow">
              <span>{{ t.langs }}</span>
              <input v-model="langs" placeholder="en-US, fr" />
            </label>
          </div>
          <p class="pg-hint">{{ t.langsHint }}</p>

          <button
            class="pg-btn primary"
            :disabled="!image || running || !canRecognize"
            @click="recognizeImage"
          >
            {{ running ? t.running : t.run }}
          </button>
          <p v-if="progress" class="pg-hint" data-testid="progress">{{ progress }}</p>
        </div>

        <div class="pg-col">
          <div v-if="ocrError" class="pg-error">{{ ocrError }}</div>

          <template v-if="ocr">
            <div class="pg-card">
              <div class="pg-card-head">
                <span>{{ t.text }}</span>
                <button class="pg-btn ghost small" @click="copyText">{{ copied ? t.copied : t.copy }}</button>
              </div>
              <pre class="pg-text" data-testid="ocr-text">{{ ocr.text }}</pre>
            </div>

            <div class="pg-card">
              <div class="pg-card-head"><span>{{ t.lines }} ({{ ocr.lines.length }})</span></div>
              <ol class="pg-lines">
                <li
                  v-for="(line, i) in ocr.lines"
                  :key="i"
                  :class="{ hot: hovered === i }"
                  @mouseenter="hovered = i"
                  @mouseleave="hovered = -1"
                >
                  <span class="txt">{{ line.text }}</span>
                  <span class="num">{{ line.confidence.toFixed(2) }}</span>
                  <span class="box">x {{ fmt(line.boundingBox.x) }} y {{ fmt(line.boundingBox.y) }} w {{ fmt(line.boundingBox.width) }} h {{ fmt(line.boundingBox.height) }}</span>
                </li>
              </ol>
            </div>

            <div class="pg-timing">
              <span>{{ t.timing }}:</span>
              <template v-if="lastDetections">
                <span>{{ t.decode }} <b>{{ timing.detect.toFixed(1) }} ms</b></span>
                <span>{{ t.zig }} <b>{{ timing.zig.toFixed(2) }} ms</b></span>
              </template>
              <span v-else>Tesseract · {{ langs }}</span>
              <span>{{ t.total }} <b>{{ timing.total.toFixed(1) }} ms</b></span>
            </div>

            <button v-if="lastDetections" class="pg-btn ghost" @click="openInZig">{{ t.sendToZig }} →</button>

            <details class="pg-card">
              <summary>{{ t.json }}</summary>
              <pre class="pg-json">{{ JSON.stringify(ocr, null, 2) }}</pre>
            </details>
          </template>

          <div class="pg-card">
            <div class="pg-card-head"><span>{{ t.node }}</span></div>
            <pre class="pg-code"><code>{{ nodeSnippet }}</code></pre>
          </div>
        </div>
      </div>
    </section>

    <!-- Tab 2 -->
    <section v-show="tab === 'zig'" class="pg-panel">
      <p class="pg-intro">{{ t.zigIntro }}</p>
      <div class="pg-grid">
        <div class="pg-col">
          <div class="pg-card-head">
            <span>{{ t.detections }}</span>
            <span class="pg-row tight">
              <button class="pg-btn ghost small" @click="shuffle">{{ t.shuffle }}</button>
              <button class="pg-btn ghost small" @click="resetExample">{{ t.reset }}</button>
            </span>
          </div>
          <textarea v-model="source" class="pg-editor" spellcheck="false" data-testid="zig-input" />
        </div>
        <div class="pg-col">
          <div v-if="zigError" class="pg-error" data-testid="zig-error">{{ zigError }}</div>
          <div class="pg-card">
            <div class="pg-card-head"><span>{{ t.preview }}</span></div>
            <svg
              class="pg-preview"
              :viewBox="`0 0 ${viewBox.w} ${viewBox.h}`"
              :style="{ aspectRatio: `${viewBox.w} / ${viewBox.h}` }"
            >
              <rect x="0" y="0" :width="viewBox.w" :height="viewBox.h" class="paper" />
              <rect
                v-for="(d, i) in zigInput?.detections ?? []"
                :key="'d' + i"
                :x="d.boundingBox.x"
                :y="d.boundingBox.y"
                :width="d.boundingBox.width"
                :height="d.boundingBox.height"
                class="input"
                vector-effect="non-scaling-stroke"
              />
              <g v-for="(line, i) in zigResult?.lines ?? []" :key="'l' + i">
                <rect
                  :x="line.boundingBox.x * viewBox.w"
                  :y="line.boundingBox.y * viewBox.h"
                  :width="line.boundingBox.width * viewBox.w"
                  :height="line.boundingBox.height * viewBox.h"
                  class="output"
                  vector-effect="non-scaling-stroke"
                />
                <text
                  :x="(line.boundingBox.x + line.boundingBox.width / 2) * viewBox.w"
                  :y="(line.boundingBox.y + line.boundingBox.height / 2) * viewBox.h"
                  :font-size="Math.max(10, line.boundingBox.height * viewBox.h * 0.5)"
                  dominant-baseline="central"
                  text-anchor="middle"
                >
                  {{ i + 1 }}. {{ line.text }}
                </text>
              </g>
            </svg>
          </div>
          <div class="pg-card" v-if="zigResult">
            <div class="pg-card-head">
              <span>{{ t.result }}</span>
              <span class="pg-muted">{{ zigMs.toFixed(3) }} ms</span>
            </div>
            <pre class="pg-text" data-testid="zig-text">{{ zigResult.text }}</pre>
            <pre class="pg-json">{{ JSON.stringify(zigResult, null, 2) }}</pre>
          </div>
        </div>
      </div>
    </section>
  </div>
</template>

<style scoped>
.pg { margin: 24px 0 8px; }
.pg-status { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-bottom: 20px; }
.pg-chip {
  display: inline-flex; align-items: center; gap: 8px; padding: 6px 12px; border-radius: 999px;
  border: 1px solid var(--vp-c-divider); background: var(--vp-c-bg-soft); font-size: 13px;
}
.pg-chip .label { font-weight: 600; }
.pg-chip .value { color: var(--vp-c-text-2); }
.pg-chip .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--vp-c-text-3); }
.pg-chip.loaded .dot { background: #3c873a; box-shadow: 0 0 0 3px rgba(60, 135, 58, 0.18); }
.pg-chip.loading .dot { background: var(--vp-c-brand-3); animation: pulse 1s infinite alternate; }
.pg-chip.warn .dot, .pg-chip.failed .dot { background: #d6532b; }
@keyframes pulse { to { opacity: 0.3; } }
.pg-exports { display: flex; flex-wrap: wrap; gap: 4px; }
.pg-exports code { font-size: 12px; }

.pg-tabs { display: flex; gap: 4px; border-bottom: 1px solid var(--vp-c-divider); margin-bottom: 20px; }
.pg-tabs button {
  padding: 8px 14px; font-size: 14px; font-weight: 500; color: var(--vp-c-text-2);
  border-bottom: 2px solid transparent; margin-bottom: -1px; transition: color 0.2s, border-color 0.2s;
}
.pg-tabs button:hover { color: var(--vp-c-text-1); }
.pg-tabs button.active { color: var(--vp-c-brand-1); border-bottom-color: var(--vp-c-brand-1); }

.pg-grid { display: grid; gap: 20px; grid-template-columns: minmax(0, 1fr); }
@media (min-width: 900px) { .pg-grid { grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); } }
.pg-col { display: flex; flex-direction: column; gap: 12px; min-width: 0; }

.pg-callout {
  border-left: 4px solid var(--vp-c-warning-1); background: var(--vp-c-warning-soft);
  padding: 12px 16px; border-radius: 8px; margin-bottom: 20px; font-size: 14px;
}
.pg-callout p { margin: 4px 0 0; line-height: 1.6; }

.pg-drop {
  position: relative; display: flex; flex-direction: column; align-items: center; justify-content: center;
  min-height: 220px; border: 2px dashed var(--vp-c-divider); border-radius: 12px; cursor: pointer;
  background: var(--vp-c-bg-soft); transition: border-color 0.2s, background 0.2s; padding: 12px;
}
.pg-drop:hover, .pg-drop.dragging { border-color: var(--vp-c-brand-2); background: var(--vp-c-brand-soft); }
.pg-drop.has { min-height: 0; border-style: solid; }
.pg-drop input { position: absolute; inset: 0; opacity: 0; cursor: pointer; }
.pg-drop-text { color: var(--vp-c-text-2); font-size: 14px; text-align: center; padding: 0 16px; }
.pg-drop-text u { color: var(--vp-c-brand-1); }
/* (max-width keeps the height within 480px at the image's aspect ratio, so the overlay matches the picture.) */
.pg-stage { position: relative; width: 100%; margin: 0 auto; }
.pg-stage img { width: 100%; height: 100%; object-fit: contain; display: block; border-radius: 6px; background: #fff; }
.pg-overlay { position: absolute; inset: 0; width: 100%; height: 100%; z-index: 1; }
.pg-overlay rect { fill: rgba(214, 83, 43, 0.08); stroke: #d6532b; stroke-width: 2; pointer-events: all; }
.pg-overlay rect.hot { fill: rgba(247, 164, 29, 0.3); stroke: #f7a41d; stroke-width: 3; }
.pg-meta { font-size: 12px; color: var(--vp-c-text-3); margin-top: 6px; }

.pg-row { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.pg-row.tight { gap: 4px; }
.pg-muted { color: var(--vp-c-text-3); font-size: 13px; }
.pg-hint { font-size: 12px; color: var(--vp-c-text-3); margin: -4px 0 0; }
.pg-options { display: flex; gap: 12px; flex-wrap: wrap; }
.pg-options label { display: flex; flex-direction: column; gap: 4px; font-size: 13px; color: var(--vp-c-text-2); }
.pg-options label.grow { flex: 1; min-width: 160px; }
.pg-options select, .pg-options input {
  border: 1px solid var(--vp-c-divider); border-radius: 6px; padding: 6px 10px; background: var(--vp-c-bg);
  color: var(--vp-c-text-1); font-size: 14px;
}

.pg-btn {
  border-radius: 8px; padding: 6px 14px; font-size: 14px; font-weight: 500; border: 1px solid var(--vp-c-divider);
  transition: background 0.2s, border-color 0.2s, opacity 0.2s; align-self: flex-start;
}
.pg-btn.small { padding: 2px 10px; font-size: 12px; }
.pg-btn.ghost:hover { border-color: var(--vp-c-brand-2); color: var(--vp-c-brand-1); }
.pg-btn.primary { background: var(--vp-c-brand-3); border-color: var(--vp-c-brand-3); color: #fff; padding: 8px 22px; }
.pg-btn.primary:hover:not(:disabled) { background: var(--vp-c-brand-2); }
.pg-btn:disabled { opacity: 0.45; cursor: not-allowed; }

.pg-card { border: 1px solid var(--vp-c-divider); border-radius: 10px; padding: 12px 14px; background: var(--vp-c-bg-soft); }
.pg-card summary { cursor: pointer; font-size: 13px; font-weight: 600; color: var(--vp-c-text-2); }
.pg-card-head {
  display: flex; justify-content: space-between; align-items: center; gap: 8px;
  font-size: 13px; font-weight: 600; color: var(--vp-c-text-2); margin-bottom: 8px;
}
.pg-text { margin: 0; white-space: pre-wrap; font-size: 15px; line-height: 1.6; font-family: var(--vp-font-family-base); }
.pg-json, .pg-code {
  margin: 8px 0 0; font-size: 12px; line-height: 1.5; max-height: 320px; overflow: auto;
  font-family: var(--vp-font-family-mono); white-space: pre;
}
.pg-code { margin: 0; }
.pg-error {
  border: 1px solid var(--vp-c-danger-2); background: var(--vp-c-danger-soft); color: var(--vp-c-danger-1);
  padding: 10px 14px; border-radius: 8px; font-size: 13px; font-family: var(--vp-font-family-mono); white-space: pre-wrap;
}
.pg-lines { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: 2px; }
.pg-lines li {
  display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 2px 12px; padding: 6px 8px; border-radius: 6px;
  transition: background 0.15s;
}
.pg-lines li.hot { background: var(--vp-c-brand-soft); }
.pg-lines .txt { font-weight: 500; overflow-wrap: anywhere; }
.pg-lines .num { font-family: var(--vp-font-family-mono); font-size: 12px; color: var(--vp-c-text-2); }
.pg-lines .box { grid-column: 1 / -1; font-family: var(--vp-font-family-mono); font-size: 11px; color: var(--vp-c-text-3); }
.pg-timing { display: flex; flex-wrap: wrap; gap: 4px 14px; font-size: 13px; color: var(--vp-c-text-2); }
.pg-timing b { color: var(--vp-c-text-1); font-family: var(--vp-font-family-mono); font-weight: 500; }

.pg-intro { color: var(--vp-c-text-2); font-size: 14px; margin: 0 0 16px; line-height: 1.6; }
.pg-editor {
  width: 100%; min-height: 460px; flex: 1; resize: vertical; border: 1px solid var(--vp-c-divider); border-radius: 10px;
  padding: 12px; font-family: var(--vp-font-family-mono); font-size: 12.5px; line-height: 1.55;
  background: var(--vp-c-bg-soft); color: var(--vp-c-text-1); tab-size: 2;
}
.pg-editor:focus { outline: none; border-color: var(--vp-c-brand-2); }
.pg-preview { width: 100%; height: auto; display: block; max-height: 360px; }
.pg-preview .paper { fill: var(--vp-c-bg); stroke: var(--vp-c-divider); }
.pg-preview .input { fill: none; stroke: var(--vp-c-text-3); stroke-width: 1.5; stroke-dasharray: 5 4; }
.pg-preview .output { fill: rgba(247, 164, 29, 0.14); stroke: #d6532b; stroke-width: 2; }
.pg-preview text { fill: var(--vp-c-text-1); font-family: var(--vp-font-family-base); font-weight: 600; }
</style>
