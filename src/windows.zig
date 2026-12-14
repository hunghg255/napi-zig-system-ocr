//! Windows backend: `Windows.Media.Ocr`, called through the raw WinRT ABI
//! (COM vtables) from Zig.
//!
//! combase.dll, shlwapi.dll and shcore.dll are loaded with `LoadLibraryW`
//! on first use, so the addon needs no import library beyond kernel32 and
//! cross-compiles from any host. Interface IDs and vtable layouts are those
//! of the Windows SDK metadata (as in the `windows` Rust crate).
//!
//! The image is turned into a WinRT stream without copying it twice: a
//! file through `SHCreateStreamOnFileEx`, bytes through `SHCreateMemStream`,
//! then `CreateRandomAccessStreamOverStream`. `BitmapDecoder.CreateAsync`
//! detects the format itself (PNG, JPEG, BMP, TIFF, GIF, JPEG XR, WebP and
//! HEIF where their codecs are installed).

const std = @import("std");
const napi = @import("napi");
const types = @import("types.zig");
const geometry = @import("geometry.zig");

pub const engine_name = "windows.media.ocr";

const HRESULT = i32;
const HSTRING = ?*anyopaque;
const BOOL = i32;
const WINAPI: std.builtin.CallingConvention = .winapi;

const GUID = extern struct {
    data1: u32,
    data2: u16,
    data3: u16,
    data4: [8]u8,

    /// "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" at comptime.
    fn parse(comptime text: []const u8) GUID {
        @setEvalBranchQuota(10_000);
        const hex = struct {
            fn int(comptime T: type, comptime s: []const u8) T {
                return std.fmt.parseInt(T, s, 16) catch unreachable;
            }
        };
        var data4: [8]u8 = undefined;
        data4[0] = hex.int(u8, text[19..21]);
        data4[1] = hex.int(u8, text[21..23]);
        for (0..6) |i| data4[2 + i] = hex.int(u8, text[24 + 2 * i ..][0..2]);
        return .{
            .data1 = hex.int(u32, text[0..8]),
            .data2 = hex.int(u16, text[9..13]),
            .data3 = hex.int(u16, text[14..18]),
            .data4 = data4,
        };
    }
};

const IID_IAsyncInfo = GUID.parse("00000036-0000-0000-c000-000000000046");
const IID_IRandomAccessStream = GUID.parse("905a0fe1-bc53-11df-8c49-001e4fc686da");
const IID_IBitmapDecoderStatics = GUID.parse("438ccb26-bcef-4e95-bad6-23a822e58d01");
const IID_IBitmapFrameWithSoftwareBitmap = GUID.parse("fe287c9a-420c-4963-87ad-691436e08383");
const IID_IOcrEngineStatics = GUID.parse("5bffa85a-3384-3540-9940-699120d428a8");
const IID_ILanguageFactory = GUID.parse("9b0252ac-0c27-44f8-b792-9793fb66c63e");

// Vtable slots. IUnknown: 0 QueryInterface, 1 AddRef, 2 Release;
// IInspectable adds 3..5; an interface's own methods start at 6.
const slot = struct {
    const query_interface = 0;
    const release = 2;
    // IAsyncInfo
    const async_status = 7;
    const async_error_code = 8;
    const async_cancel = 9;
    const async_close = 10;
    // IAsyncOperation<T>: 6 put_Completed, 7 get_Completed, 8 GetResults
    const async_get_results = 8;
    // IBitmapDecoderStatics
    const decoder_create_async = 14;
    // IBitmapFrameWithSoftwareBitmap
    const get_software_bitmap_async = 6;
    // ISoftwareBitmap
    const pixel_width = 8;
    const pixel_height = 9;
    // ILanguageFactory
    const create_language = 6;
    // IOcrEngineStatics
    const available_recognizer_languages = 7;
    const try_create_from_language = 9;
    const try_create_from_user_profile_languages = 10;
    // IOcrEngine
    const recognize_async = 6;
    // IOcrResult
    const result_lines = 6;
    const result_text_angle = 7;
    const result_text = 8;
    // IVectorView<T>
    const vector_get_at = 6;
    const vector_size = 7;
    // IOcrLine
    const line_words = 6;
    const line_text = 7;
    // IOcrWord
    const word_bounding_rect = 6;
    // ILanguage
    const language_tag = 6;
    // IReference<double>
    const reference_value = 6;
};

const AsyncStatus = enum(i32) { started = 0, completed = 1, canceled = 2, @"error" = 3, _ };
const WinRect = extern struct { x: f32, y: f32, width: f32, height: f32 };

// --- dynamically loaded system functions ---------------------------------------------

extern "kernel32" fn LoadLibraryW(name: [*:0]const u16) callconv(WINAPI) ?*anyopaque;
extern "kernel32" fn GetProcAddress(module: ?*anyopaque, name: [*:0]const u8) callconv(WINAPI) ?*const anyopaque;
extern "kernel32" fn Sleep(ms: u32) callconv(WINAPI) void;
extern "kernel32" fn SwitchToThread() callconv(WINAPI) BOOL;

const Api = struct {
    RoInitialize: *const fn (i32) callconv(WINAPI) HRESULT,
    RoUninitialize: *const fn () callconv(WINAPI) void,
    RoGetActivationFactory: *const fn (HSTRING, *const GUID, *?*anyopaque) callconv(WINAPI) HRESULT,
    WindowsCreateString: *const fn ([*]const u16, u32, *HSTRING) callconv(WINAPI) HRESULT,
    WindowsDeleteString: *const fn (HSTRING) callconv(WINAPI) HRESULT,
    WindowsGetStringRawBuffer: *const fn (HSTRING, ?*u32) callconv(WINAPI) ?[*]const u16,
    SHCreateMemStream: *const fn (?[*]const u8, u32) callconv(WINAPI) ?*anyopaque,
    SHCreateStreamOnFileEx: *const fn ([*:0]const u16, u32, u32, BOOL, ?*anyopaque, *?*anyopaque) callconv(WINAPI) HRESULT,
    CreateRandomAccessStreamOverStream: *const fn (?*anyopaque, u32, *const GUID, *?*anyopaque) callconv(WINAPI) HRESULT,
};

var api: ?Api = null;
const api_once = @import("once.zig").Once(loadApi);

fn loadApi() void {
    const combase = LoadLibraryW(std.unicode.utf8ToUtf16LeStringLiteral("combase.dll")) orelse return;
    const shlwapi = LoadLibraryW(std.unicode.utf8ToUtf16LeStringLiteral("shlwapi.dll")) orelse return;
    const shcore = LoadLibraryW(std.unicode.utf8ToUtf16LeStringLiteral("shcore.dll")) orelse return;
    var loaded: Api = undefined;
    inline for (@typeInfo(Api).@"struct".field_names) |name| {
        const module = if (std.mem.startsWith(u8, name, "SHCreate")) shlwapi else if (std.mem.startsWith(u8, name, "Create")) shcore else combase;
        const proc = GetProcAddress(module, name) orelse return;
        @field(loaded, name) = @ptrCast(@alignCast(proc));
    }
    api = loaded;
}

// --- COM helpers ------------------------------------------------------------------

const Object = *anyopaque;

fn method(comptime F: type, obj: Object, index: usize) *const F {
    const vtable: *const [*]const *const anyopaque = @ptrCast(@alignCast(obj));
    return @ptrCast(@alignCast(vtable.*[index]));
}

fn release(obj: ?Object) void {
    const o = obj orelse return;
    _ = method(fn (Object) callconv(WINAPI) u32, o, slot.release)(o);
}

fn queryInterface(obj: Object, iid: *const GUID) !Object {
    var out: ?*anyopaque = null;
    try check(method(fn (Object, *const GUID, *?*anyopaque) callconv(WINAPI) HRESULT, obj, slot.query_interface)(obj, iid, &out));
    return out orelse error.NoInterface;
}

/// A getter returning an interface pointer: `HRESULT get_X(this, T** out)`.
fn getObject(obj: Object, index: usize) !?Object {
    var out: ?*anyopaque = null;
    try check(method(fn (Object, *?*anyopaque) callconv(WINAPI) HRESULT, obj, index)(obj, &out));
    return out;
}

fn getValue(comptime T: type, obj: Object, index: usize) !T {
    var out: T = undefined;
    try check(method(fn (Object, *T) callconv(WINAPI) HRESULT, obj, index)(obj, &out));
    return out;
}

var last_hresult: std.atomic.Value(u32) = .init(0);

fn check(hr: HRESULT) !void {
    if (hr < 0) {
        last_hresult.store(@bitCast(hr), .monotonic);
        return error.WindowsError;
    }
}

const Strings = struct {
    a: Api,

    fn create(self: Strings, arena: std.mem.Allocator, text: []const u8) !HSTRING {
        const wide = try std.unicode.utf8ToUtf16LeAlloc(arena, text);
        var out: HSTRING = null;
        try check(self.a.WindowsCreateString(wide.ptr, @intCast(wide.len), &out));
        return out;
    }

    fn delete(self: Strings, s: HSTRING) void {
        if (s != null) _ = self.a.WindowsDeleteString(s);
    }

    fn toUtf8(self: Strings, arena: std.mem.Allocator, s: HSTRING) ![]const u8 {
        if (s == null) return "";
        var len: u32 = 0;
        const ptr = self.a.WindowsGetStringRawBuffer(s, &len) orelse return "";
        return std.unicode.utf16LeToUtf8Alloc(arena, ptr[0..len]) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => "",
        };
    }

    fn factory(self: Strings, arena: std.mem.Allocator, class_name: []const u8, iid: *const GUID) !Object {
        const name = try self.create(arena, class_name);
        defer self.delete(name);
        var out: ?*anyopaque = null;
        try check(self.a.RoGetActivationFactory(name, iid, &out));
        return out orelse error.NoInterface;
    }
};

/// Waits for an `IAsyncOperation<T>` and returns its result (the default
/// interface of `T`), polling its `IAsyncInfo`. Cancelling the task
/// cancels the operation.
fn wait(op: Object, token: napi.CancelToken) !?Object {
    const info = try queryInterface(op, &IID_IAsyncInfo);
    defer {
        _ = method(fn (Object) callconv(WINAPI) HRESULT, info, slot.async_close)(info);
        release(info);
    }
    var spins: u32 = 0;
    while (true) {
        const status = try getValue(AsyncStatus, info, slot.async_status);
        switch (status) {
            .started => {
                if (token.isCancelled()) {
                    _ = method(fn (Object) callconv(WINAPI) HRESULT, info, slot.async_cancel)(info);
                    return error.Cancelled;
                }
                spins += 1;
                if (spins < 64) _ = SwitchToThread() else Sleep(1);
            },
            .completed => return getObject(op, slot.async_get_results),
            .canceled => return error.Cancelled,
            else => {
                const code = try getValue(HRESULT, info, slot.async_error_code);
                try check(if (code < 0) code else @bitCast(@as(u32, 0x80004005)));
                return error.WindowsError;
            },
        }
    }
}

// --- OCR ----------------------------------------------------------------------------

const RO_INIT_MULTITHREADED = 1;
const RPC_E_CHANGED_MODE: HRESULT = @bitCast(@as(u32, 0x80010106));
const STGM_READ = 0x0;
const STGM_SHARE_DENY_WRITE = 0x20;

pub fn performOcr(arena: std.mem.Allocator, token: napi.CancelToken, request: types.Request, diag: *types.Diagnostic) !types.OcrResult {
    return performOcrInner(arena, token, request) catch |err| {
        switch (err) {
            error.WindowsError => diag.set(arena, "Windows error 0x{X:0>8}", .{last_hresult.load(.monotonic)}),
            error.ApiUnavailable => diag.message = "Windows.Media.Ocr needs Windows 10 or later (combase/shcore/shlwapi entry points not found)",
            error.LanguageNotAvailable => diag.message = "No OCR engine for this language: install its Windows language pack (OCR feature)",
            error.CouldNotOpenFile => diag.message = "Could not open file",
            error.CouldNotRecognizeFile => diag.message = "Could not recognize file",
            else => {},
        }
        return err;
    };
}

fn performOcrInner(arena: std.mem.Allocator, token: napi.CancelToken, request: types.Request) !types.OcrResult {
    api_once.call();
    const a = api orelse return error.ApiUnavailable;
    const str: Strings = .{ .a = a };

    const init_hr = a.RoInitialize(RO_INIT_MULTITHREADED);
    if (init_hr < 0 and init_hr != RPC_E_CHANGED_MODE) try check(init_hr);
    defer if (init_hr >= 0) a.RoUninitialize();

    // IStream over the file or the bytes, then a WinRT IRandomAccessStream.
    var stream: ?*anyopaque = null;
    switch (request.image) {
        .path => |path| {
            const wide = try std.unicode.utf8ToUtf16LeAllocZ(arena, path);
            if (a.SHCreateStreamOnFileEx(wide.ptr, STGM_READ | STGM_SHARE_DENY_WRITE, 0, 0, null, &stream) < 0)
                return error.CouldNotOpenFile;
        },
        .bytes => |bytes| stream = a.SHCreateMemStream(bytes.ptr, std.math.cast(u32, bytes.len) orelse return error.CouldNotRecognizeFile),
    }
    const istream = stream orelse return error.CouldNotOpenFile;
    defer release(istream);
    var ras_out: ?*anyopaque = null;
    try check(a.CreateRandomAccessStreamOverStream(istream, 0, &IID_IRandomAccessStream, &ras_out));
    const ras = ras_out orelse return error.NoInterface;
    defer release(ras);

    // BitmapDecoder.CreateAsync(stream) -> decoder -> SoftwareBitmap.
    const decoder_statics = try str.factory(arena, "Windows.Graphics.Imaging.BitmapDecoder", &IID_IBitmapDecoderStatics);
    defer release(decoder_statics);
    var decoder_op: ?*anyopaque = null;
    if (method(fn (Object, Object, *?*anyopaque) callconv(WINAPI) HRESULT, decoder_statics, slot.decoder_create_async)(decoder_statics, ras, &decoder_op) < 0)
        return error.CouldNotRecognizeFile;
    defer release(decoder_op);
    const decoder = (wait(decoder_op.?, token) catch |err| switch (err) {
        error.WindowsError => return error.CouldNotRecognizeFile,
        else => return err,
    }) orelse return error.CouldNotRecognizeFile;
    defer release(decoder);

    const frame = try queryInterface(decoder, &IID_IBitmapFrameWithSoftwareBitmap);
    defer release(frame);
    const bitmap_op = (try getObject(frame, slot.get_software_bitmap_async)) orelse return error.NoInterface;
    defer release(bitmap_op);
    const bitmap = (try wait(bitmap_op, token)) orelse return error.NoInterface;
    defer release(bitmap);
    const image_width: f64 = @floatFromInt(try getValue(i32, bitmap, slot.pixel_width));
    const image_height: f64 = @floatFromInt(try getValue(i32, bitmap, slot.pixel_height));

    // OcrEngine for the first preferred language, or the user's languages.
    const engine_statics = try str.factory(arena, "Windows.Media.Ocr.OcrEngine", &IID_IOcrEngineStatics);
    defer release(engine_statics);
    var engine: ?*anyopaque = null;
    if (request.preferred_langs.len > 0) {
        const language_factory = try str.factory(arena, "Windows.Globalization.Language", &IID_ILanguageFactory);
        defer release(language_factory);
        const tag = try str.create(arena, request.preferred_langs[0]);
        defer str.delete(tag);
        var language: ?*anyopaque = null;
        try check(method(fn (Object, HSTRING, *?*anyopaque) callconv(WINAPI) HRESULT, language_factory, slot.create_language)(language_factory, tag, &language));
        defer release(language);
        try check(method(fn (Object, ?*anyopaque, *?*anyopaque) callconv(WINAPI) HRESULT, engine_statics, slot.try_create_from_language)(engine_statics, language, &engine));
    } else {
        engine = try getObject(engine_statics, slot.try_create_from_user_profile_languages);
    }
    const ocr_engine = engine orelse return error.LanguageNotAvailable;
    defer release(ocr_engine);

    if (token.isCancelled()) return error.Cancelled;
    var recognize_op: ?*anyopaque = null;
    try check(method(fn (Object, Object, *?*anyopaque) callconv(WINAPI) HRESULT, ocr_engine, slot.recognize_async)(ocr_engine, bitmap, &recognize_op));
    defer release(recognize_op);
    const result = (try wait(recognize_op.?, token)) orelse return error.NoInterface;
    defer release(result);

    const text_handle = try getValue(HSTRING, result, slot.result_text);
    defer str.delete(text_handle);
    const text = try str.toUtf8(arena, text_handle);

    var text_angle: ?f64 = null;
    if (getObject(result, slot.result_text_angle) catch null) |reference| {
        defer release(reference);
        text_angle = getValue(f64, reference, slot.reference_value) catch null;
    }

    const native_lines = (try getObject(result, slot.result_lines)) orelse return error.NoInterface;
    defer release(native_lines);
    const line_count = try getValue(u32, native_lines, slot.vector_size);
    var lines: std.ArrayList(types.OcrLine) = try .initCapacity(arena, line_count);

    const GetAt = fn (Object, u32, *?*anyopaque) callconv(WINAPI) HRESULT;
    for (0..line_count) |index| {
        var line_out: ?*anyopaque = null;
        try check(method(GetAt, native_lines, slot.vector_get_at)(native_lines, @intCast(index), &line_out));
        const line = line_out orelse continue;
        defer release(line);

        const words = (try getObject(line, slot.line_words)) orelse continue;
        defer release(words);
        const word_count = try getValue(u32, words, slot.vector_size);
        var line_rect: ?geometry.Rect = null;
        for (0..word_count) |word_index| {
            var word_out: ?*anyopaque = null;
            try check(method(GetAt, words, slot.vector_get_at)(words, @intCast(word_index), &word_out));
            const word = word_out orelse continue;
            defer release(word);
            const r = try getValue(WinRect, word, slot.word_bounding_rect);
            const word_rect: geometry.Rect = .{
                .left = r.x,
                .top = r.y,
                .right = @as(f64, r.x) + r.width,
                .bottom = @as(f64, r.y) + r.height,
            };
            line_rect = if (line_rect) |current| current.unionWith(word_rect) else word_rect;
        }

        const rect = line_rect orelse continue;
        if (geometry.normalizedRotatedBoundingBox(rect, image_width, image_height, text_angle)) |box| {
            const line_text_handle = try getValue(HSTRING, line, slot.line_text);
            defer str.delete(line_text_handle);
            lines.appendAssumeCapacity(.{ .text = try str.toUtf8(arena, line_text_handle), .confidence = 1.0, .boundingBox = box });
        }
    }

    return .{ .text = text, .confidence = 1.0, .lines = lines.items };
}

/// The OCR languages installed on this machine (`OcrEngine.AvailableRecognizerLanguages`).
pub fn supportedLanguages(arena: std.mem.Allocator, accuracy: types.OcrAccuracy) ![]const []const u8 {
    _ = accuracy;
    api_once.call();
    const a = api orelse return &.{};
    const str: Strings = .{ .a = a };
    const init_hr = a.RoInitialize(RO_INIT_MULTITHREADED);
    if (init_hr < 0 and init_hr != RPC_E_CHANGED_MODE) try check(init_hr);
    defer if (init_hr >= 0) a.RoUninitialize();

    const statics = try str.factory(arena, "Windows.Media.Ocr.OcrEngine", &IID_IOcrEngineStatics);
    defer release(statics);
    const view = (try getObject(statics, slot.available_recognizer_languages)) orelse return &.{};
    defer release(view);
    const count = try getValue(u32, view, slot.vector_size);
    var out: std.ArrayList([]const u8) = try .initCapacity(arena, count);
    for (0..count) |index| {
        var lang_out: ?*anyopaque = null;
        try check(method(fn (Object, u32, *?*anyopaque) callconv(WINAPI) HRESULT, view, slot.vector_get_at)(view, @intCast(index), &lang_out));
        const lang = lang_out orelse continue;
        defer release(lang);
        const tag = try getValue(HSTRING, lang, slot.language_tag);
        defer str.delete(tag);
        out.appendAssumeCapacity(try str.toUtf8(arena, tag));
    }
    return out.items;
}
