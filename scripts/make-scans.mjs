// Regenerates the scanned-PDF fixtures (image-only pages, no text layer):
//   node scripts/make-scans.mjs            (needs Playwright's Chromium)
// The Vietnamese page is a made-up form: no real patient data.
import { readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const { chromium } = require('playwright')
const dir = new URL('../test/fixtures/', import.meta.url)

const form = `<!doctype html><meta charset="utf-8"><style>
  body { margin: 0; width: 1240px; height: 1754px; background: #fbfaf6; font: 30px/1.6 'Times New Roman', serif; color: #1a1a1a; }
  .page { padding: 110px 120px; } h1 { text-align: center; font-size: 42px; margin: 0 0 8px; } .sub { text-align: center; margin-bottom: 48px; }
  p { margin: 0 0 18px; } b { font-weight: 700; }
</style><div class="page">
  <p>BỆNH VIỆN ĐA KHOA MẪU</p>
  <h1>PHIẾU KHÁM BỆNH</h1>
  <div class="sub">(Mẫu thử nghiệm - dữ liệu giả)</div>
  <p><b>Họ và tên:</b> Nguyễn Văn Mẫu</p>
  <p><b>Ngày sinh:</b> 01/01/1980 &nbsp;&nbsp; <b>Giới tính:</b> Nam</p>
  <p><b>Địa chỉ:</b> Số 1 đường Thử Nghiệm, Hà Nội</p>
  <p><b>Lý do khám:</b> Ho kéo dài, sốt nhẹ về chiều</p>
  <p><b>Chẩn đoán:</b> Viêm phế quản cấp</p>
  <p><b>Hướng điều trị:</b> Điều trị ngoại trú, tái khám sau 7 ngày</p>
</div>`

const browser = await chromium.launch()
const page = await browser.newPage({ viewport: { width: 1240, height: 1754 } })
await page.setContent(form)
const formPng = await page.screenshot({ type: 'jpeg', quality: 85 })
// Where each line is: what a perfect OCR engine would report (tests use it
// as a stand-in where the system has no engine).
const lines = await page.evaluate(() =>
  Array.from(document.querySelectorAll('p, h1, .sub'), (el) => {
    const range = document.createRange()
    range.selectNodeContents(el)
    const r = range.getBoundingClientRect()
    return {
      text: el.textContent.replace(/\s+/g, ' ').trim(),
      confidence: 1,
      boundingBox: { x: r.x / 1240, y: r.y / 1754, width: r.width / 1240, height: r.height / 1754 },
    }
  }),
)
writeFileSync(new URL('scan-vi.lines.json', dir), JSON.stringify(lines, null, 2) + '\n')

async function scanPdf(images) {
  const html = `<!doctype html><style>@page { size: A4; margin: 0 } body { margin: 0 } img { width: 210mm; height: 297mm; object-fit: contain; display: block; page-break-after: always }</style>` +
    images.map((src) => `<img src="data:${src.type};base64,${src.data.toString('base64')}">`).join('')
  await page.setContent(html)
  return page.pdf({ format: 'A4', printBackground: true, margin: { top: 0, right: 0, bottom: 0, left: 0 } })
}

writeFileSync(new URL('scan-vi.pdf', dir), await scanPdf([{ type: 'image/jpeg', data: formPng }]))
writeFileSync(new URL('scan-line-layout.pdf', dir), await scanPdf([{ type: 'image/png', data: readFileSync(new URL('line-layout.png', dir)) }]))
await browser.close()
console.log('wrote scan-vi.pdf, scan-line-layout.pdf')
