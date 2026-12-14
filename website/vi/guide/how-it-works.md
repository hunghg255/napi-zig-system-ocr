# Cách hoạt động

## Binding

`src/lib.zig` là Zig bình thường; `napi.module(@This())` biến các khai báo
`pub` thành module JS và file `.d.ts`:

```zig
pub const OcrAccuracy = enum(u32) {
    Fast = 0,
    Accurate = 1,
    pub const napi_enum = .numeric; // export declare enum, như napi-rs
};

pub fn recognize(
    env: napi.Env,
    alloc: std.mem.Allocator,
    image: napi.Typed(napi.Value, "string | Uint8Array"),
    accuracy: ?OcrAccuracy,
    preferredLangs: ?[]const []const u8,
    signal: ?napi.AbortSignal,
) !napi.Async(napi.Result(OcrResult)) {
    const job = try makeJob(env, alloc, image.value, accuracy, preferredLangs);
    return napi.Async(napi.Result(OcrResult)).spawn(recognizeWork, .{job}).cancelOn(signal);
}
```

- Đầu vào được copy vào một `Job` đánh dấu `napi_task_owned`: napi-zig giải
  phóng nó khi tác vụ kết thúc, dù resolve, reject hay bị huỷ.
- `recognizeWork` chạy trên thread pool với arena riêng cho từng tác vụ
  (chuỗi kết quả nằm ở đó tới khi được chuyển sang JS) và một `CancelToken`.
- `napi.Result` reject với message và `code` do backend trả về.

## macOS: Vision qua Objective-C runtime

Không header, không link framework. Lần đầu dùng, `src/macos.zig` mở
`libobjc.A.dylib` và `Vision.framework` bằng `dlopen`, rồi gửi message qua
`objc_msgSend` được ép về đúng chữ ký C của từng method, dựng lúc biên dịch
từ kiểu của các tham số:

```zig
const request = send(id, rt, send(id, rt, try class(rt, "VNRecognizeTextRequest"), "alloc", .{}), "init", .{});
send(void, rt, request, "setRecognitionLevel:", .{level});
send(void, rt, request, "setMinimumTextHeight:", .{@as(f32, 0.008)});
const bbox = send(CGRect, rt, observation, "boundingBox", .{});
```

Hàm trả về `CGRect` dùng `objc_msgSend_stret` trên x86_64 (struct 32 byte),
`objc_msgSend` thường trên arm64. Bytes ảnh được bọc bằng
`dataWithBytesNoCopy:` — Job giữ chúng tới khi tác vụ xong. Khung của Vision
có gốc dưới-trái; được lật và kẹp lại.

## Windows: WinRT qua vtable COM

`src/windows.zig` nạp `combase.dll`, `shcore.dll`, `shlwapi.dll` bằng
`LoadLibraryW` và gọi WinRT qua ABI: interface ID và vị trí slot trong
vtable lấy từ metadata của Windows.

1. `SHCreateStreamOnFileEx` (đường dẫn) hoặc `SHCreateMemStream` (bytes) →
   `CreateRandomAccessStreamOverStream` → `IRandomAccessStream`.
2. `BitmapDecoder.CreateAsync` → `GetSoftwareBitmapAsync` → `SoftwareBitmap`.
3. `OcrEngine.TryCreateFromLanguage` (hoặc ngôn ngữ của người dùng) →
   `RecognizeAsync`.
4. Dòng và từ lấy từ `IVectorView`; khung của dòng là hợp các khung từ,
   xoay ngược theo `TextAngle` rồi chuẩn hoá.

Thao tác async được chờ bằng cách đọc `IAsyncInfo.Status`; tác vụ bị huỷ
sẽ gọi `IAsyncInfo.Cancel`.

## Hình học dùng chung

`src/geometry.zig` (Zig thuần, test bằng `zig build test`, test port từ crate
Rust) chuẩn hoá và xoay khung cho mọi backend; `src/browser.zig` chuyển kết
quả `TextDetector` thành `OcrResult`. Cả hai biên dịch ra wasm nguyên vẹn.

## Build và test

| | |
| --- | --- |
| `zig build test` | unit test Zig |
| `npm test` | test Node.js: OCR thật trên macOS / Windows, bản wasm, Chromium headless (khi có Playwright) |
| CI | build mọi target trên Linux, test trên `ubuntu`, `macos` (arm64, và x64 qua Rosetta) và `windows` |
