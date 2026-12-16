# PDF scan có lớp chữ (EmbedPDF)

PDF scan chỉ là ảnh của từng trang nên trình xem không có gì để bôi đen, copy hay tìm kiếm.
`@hunghg255/system-ocr/searchable-pdf` chạy OCR của hệ điều hành trên từng trang rồi chèn chữ nhận được thành
**một lớp văn bản vô hình** đúng vị trí. Trang trông y hệt bản gốc. Trong mọi trình xem PDF, kể cả
[EmbedPDF](https://www.embedpdf.com), bạn bôi đen, copy và tìm kiếm được mà không cần plugin gì.

Phần xử lý PDF dùng [`@embedpdf/pdfium`](https://www.npmjs.com/package/@embedpdf/pdfium), chính bản
PDFium mà EmbedPDF dùng. OCR chạy ngay trên máy (Vision trên macOS, Windows.Media.Ocr trên Windows, hoặc Tesseract có sẵn, chạy cả trên Linux):
không trang nào bị gửi ra ngoài.

## Dòng lệnh

```sh
npm i @hunghg255/system-ocr @embedpdf/pdfium
npx system-ocr-pdf scan.pdf                 # tạo scan.ocr.pdf
npx system-ocr-pdf scan.pdf out.pdf --lang vi-VN --dpi 300
npx system-ocr-pdf --languages              # máy này đọc được những ngôn ngữ nào
```

Tuỳ chọn: `--lang` (lặp lại được), `--dpi` (mặc định 300), `--fast`, `--force` (OCR cả trang đã có chữ),
`--pages 1,3-5`, `--password`.

## API

```js
import { makeSearchablePdf, extractText } from '@hunghg255/system-ocr/searchable-pdf'

const { pdf, pages } = await makeSearchablePdf(readFileSync('scan.pdf'), {
  preferredLangs: ['vi-VN'],
  onPage: (p) => console.log(p.index, p.status, p.lines),
})
writeFileSync('scan.ocr.pdf', pdf)
console.log(await extractText(pdf))
```

| Tuỳ chọn | Mặc định | |
| --- | --- | --- |
| `preferredLangs` | mặc định của engine | thẻ BCP-47, ví dụ `['vi-VN', 'en-US']` |
| `accuracy` | `Accurate` | `OcrAccuracy.Fast` nhanh hơn |
| `dpi` | `300` | độ phân giải render trang để OCR |
| `force` | `false` | trang đã có từ 32 ký tự trở lên sẽ được bỏ qua, trừ khi bật |
| `pages` | tất cả | chỉ số trang, đếm từ 0 |
| `concurrency` | `2` | số trang OCR cùng lúc |
| `recognize` | `@hunghg255/system-ocr` | hàm OCR riêng `(png, accuracy, langs) => OcrResult`, ví dụ gọi dịch vụ OCR khác |
| `signal` | | `AbortSignal` |

Mỗi trang trả về `status`: `ocr`, `skipped` (đã có chữ sẵn) hoặc `failed` (kèm `error`).

## Dùng với EmbedPDF

Không phải sửa gì ở trình xem: chỉ cần trả về file đã xử lý.

```js
EmbedPDF.init({ type: 'container', target, src: '/records/123.ocr.pdf' })
```

Cách làm thường gặp trong HIS: khi có file scan được tải lên, một job trên máy Windows hoặc macOS tạo
`*.ocr.pdf` cạnh file gốc (file gốc giữ nguyên); trình xem mở `.ocr.pdf` nếu đã có.

## Giới hạn

- Lớp chữ được đặt theo **dòng**: vùng bôi đen chạy theo dòng, nhưng các ký tự trong một dòng được dàn
  đều chứ không khớp từng nét chữ.
- Chữ viết tay nhận rất kém hoặc không nhận được.
- Ngôn ngữ dùng được tuỳ hệ điều hành: kiểm tra bằng `system-ocr-pdf --languages`. Thẻ ngôn ngữ được
  tự khớp với tên engine dùng (`vi-VN` thành `vi-VT` trên Vision).
- **Tiếng Việt** (đã thử trên CI với phiếu khám giả): Vision trên macOS đọc đúng hoàn toàn, đủ dấu,
  ở chế độ `Accurate` (`Fast` không có tiếng Việt). Windows.Media.Ocr không có tiếng
  Việt (mất dấu: `Chän doån: Viém phé quån cäp`), nên trên Windows và Linux
  [engine Tesseract](./tesseract) sẽ đọc thay (chạy `npx system-ocr-tessdata vi-VN` một lần). Tesseract đọc
  đúng phiếu mẫu, chỉ sai một chữ ("Chấn" thay vì "Chẩn").
- Font kèm theo (`fonts/SystemOCRSans-Regular.ttf`, tập con của Noto Sans, giấy phép OFL) có đủ chữ
  Latin và tiếng Việt. Với chữ viết khác, truyền `font: readFileSync('font.ttf')`. Font không bao giờ
  được vẽ ra, nó chỉ để ánh xạ ký tự khi copy và tìm kiếm.
