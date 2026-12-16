//! The Tesseract backend: Tesseract 5 (LSTM) and Leptonica, built from
//! source by third_party/tesseract.zig and linked statically. It reads more
//! than a hundred languages - Vietnamese among them, which
//! Windows.Media.Ocr does not - and is the only engine on Linux.
//!
//! The language models (`<code>.traineddata`, from tessdata_fast or
//! tessdata_best) are not bundled: they are looked up in the `tessdata`
//! option, then `$SYSTEM_OCR_TESSDATA`, `$TESSDATA_PREFIX`, the download
//! cache of `system-ocr-tessdata` and the usual install locations.

const std = @import("std");
const builtin = @import("builtin");
const napi = @import("napi");
const types = @import("types.zig");
const geometry = @import("geometry.zig");

pub const engine_name = "tesseract";

// --- the C API (include/tesseract/capi.h) --------------------------------

const TessBaseAPI = opaque {};
const TessResultIterator = opaque {};
const ETEXT_DESC = opaque {};
const RIL_TEXTLINE: c_int = 2;
const OEM_LSTM_ONLY: c_int = 1;
const PSM_AUTO: c_int = 3;

extern fn TessBaseAPICreate() ?*TessBaseAPI;
extern fn TessBaseAPIDelete(handle: *TessBaseAPI) void;
extern fn TessBaseAPIInit2(handle: *TessBaseAPI, datapath: [*:0]const u8, language: [*:0]const u8, oem: c_int) c_int;
extern fn TessBaseAPISetVariable(handle: *TessBaseAPI, name: [*:0]const u8, value: [*:0]const u8) c_int;
extern fn TessBaseAPISetPageSegMode(handle: *TessBaseAPI, mode: c_int) void;
extern fn TessBaseAPISetImage(handle: *TessBaseAPI, data: [*]const u8, width: c_int, height: c_int, bytes_per_pixel: c_int, bytes_per_line: c_int) void;
extern fn TessBaseAPIRecognize(handle: *TessBaseAPI, monitor: ?*ETEXT_DESC) c_int;
extern fn TessBaseAPIClear(handle: *TessBaseAPI) void;
extern fn TessBaseAPIGetIterator(handle: *TessBaseAPI) ?*TessResultIterator;
extern fn TessResultIteratorDelete(it: *TessResultIterator) void;
extern fn TessResultIteratorNext(it: *TessResultIterator, level: c_int) c_int;
extern fn TessResultIteratorGetUTF8Text(it: *const TessResultIterator, level: c_int) ?[*:0]u8;
extern fn TessResultIteratorConfidence(it: *const TessResultIterator, level: c_int) f32;
extern fn TessResultIteratorGetPageIteratorConst(it: *const TessResultIterator) *const anyopaque;
extern fn TessPageIteratorBoundingBox(it: *const anyopaque, level: c_int, left: *c_int, top: *c_int, right: *c_int, bottom: *c_int) c_int;
extern fn TessDeleteText(text: [*:0]const u8) void;
extern fn TessMonitorCreate() ?*ETEXT_DESC;
extern fn TessMonitorDelete(monitor: *ETEXT_DESC) void;
extern fn TessMonitorSetCancelFunc(monitor: *ETEXT_DESC, f: *const fn (?*anyopaque, c_int) callconv(.c) bool) void;
extern fn TessMonitorSetCancelThis(monitor: *ETEXT_DESC, this: ?*anyopaque) void;
extern fn TessVersion() [*:0]const u8;
// Leptonica: messages go to stderr unless silenced.
extern fn setMsgSeverity(newsev: c_int) c_int;
const L_SEVERITY_NONE: c_int = 6;

// stb_image (third_party/stb)
extern fn stbi_load_from_memory(buffer: [*]const u8, len: c_int, x: *c_int, y: *c_int, channels: *c_int, desired: c_int) ?[*]u8;
extern fn stbi_image_free(data: ?*anyopaque) void;
extern fn stbi_failure_reason() ?[*:0]const u8;

pub fn version() []const u8 {
    return std.mem.span(TessVersion());
}

const languages_mod = @import("tesseract_languages.zig");
const languageString = languages_mod.languageString;

// --- where the models are --------------------------------------------------

const default_dirs: []const []const u8 = switch (builtin.os.tag) {
    .windows => &.{
        "C:\\Program Files\\Tesseract-OCR\\tessdata",
        "C:\\Program Files (x86)\\Tesseract-OCR\\tessdata",
    },
    .macos => &.{
        "/opt/homebrew/share/tessdata",
        "/usr/local/share/tessdata",
        "/opt/local/share/tessdata",
    },
    else => &.{
        "/usr/share/tesseract-ocr/5/tessdata",
        "/usr/share/tesseract-ocr/4.00/tessdata",
        "/usr/share/tessdata",
        "/usr/local/share/tessdata",
    },
};

fn hasModel(arena: std.mem.Allocator, dir: []const u8, name: []const u8) bool {
    const file = std.fmt.allocPrint(arena, "{s}{c}{s}.traineddata", .{ dir, std.fs.path.sep, name }) catch return false;
    std.Io.Dir.cwd().access(io(), file, .{}) catch return false;
    return true;
}

fn hasModels(arena: std.mem.Allocator, dir: []const u8, languages: []const u8) bool {
    var it = std.mem.splitScalar(u8, languages, '+');
    while (it.next()) |name| if (!hasModel(arena, dir, name)) return false;
    return true;
}

/// The directories searched for models, in order: the explicit one, then
/// `$SYSTEM_OCR_TESSDATA`, `$TESSDATA_PREFIX`, then the install locations.
pub fn searchPath(arena: std.mem.Allocator, explicit: ?[]const u8) ![]const []const u8 {
    var dirs: std.ArrayList([]const u8) = .empty;
    if (explicit) |dir| try dirs.append(arena, dir);
    for ([_][]const u8{ "SYSTEM_OCR_TESSDATA", "TESSDATA_PREFIX" }) |name| {
        if (getenv(arena, name)) |value| {
            try dirs.append(arena, value);
            // TESSDATA_PREFIX may name the parent of tessdata/.
            try dirs.append(arena, try std.fs.path.join(arena, &.{ value, "tessdata" }));
        }
    }
    if (try cacheDir(arena)) |dir| try dirs.append(arena, dir);
    try dirs.appendSlice(arena, default_dirs);
    return dirs.items;
}

/// Where `system-ocr-tessdata` (tessdata.mjs) downloads models:
/// `%LOCALAPPDATA%\system-ocr\tessdata`, `~/Library/Caches/system-ocr/tessdata`,
/// `$XDG_CACHE_HOME/system-ocr/tessdata` or `~/.cache/system-ocr/tessdata`.
pub fn cacheDir(arena: std.mem.Allocator) !?[]const u8 {
    switch (builtin.os.tag) {
        .windows => {
            const base = getenv(arena, "LOCALAPPDATA") orelse return null;
            return try std.fs.path.join(arena, &.{ base, "system-ocr", "tessdata" });
        },
        .macos => {
            const home = getenv(arena, "HOME") orelse return null;
            return try std.fs.path.join(arena, &.{ home, "Library", "Caches", "system-ocr", "tessdata" });
        },
        else => {
            if (getenv(arena, "XDG_CACHE_HOME")) |base| return try std.fs.path.join(arena, &.{ base, "system-ocr", "tessdata" });
            const home = getenv(arena, "HOME") orelse return null;
            return try std.fs.path.join(arena, &.{ home, ".cache", "system-ocr", "tessdata" });
        },
    }
}

/// The first directory with every requested model, or null.
pub fn findModels(arena: std.mem.Allocator, explicit: ?[]const u8, languages: []const u8) !?[]const u8 {
    for (try searchPath(arena, explicit)) |dir| {
        if (hasModels(arena, dir, languages)) return dir;
    }
    return null;
}

/// The models (`<name>.traineddata`) found on the search path, as model
/// names, without repeats.
pub fn installedModels(arena: std.mem.Allocator, explicit: ?[]const u8) ![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (try searchPath(arena, explicit)) |dir_path| {
        var dir = std.Io.Dir.cwd().openDir(io(), dir_path, .{ .iterate = true }) catch continue;
        defer dir.close(io());
        var it = dir.iterate();
        while (it.next(io()) catch null) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".traineddata")) continue;
            const name = entry.name[0 .. entry.name.len - ".traineddata".len];
            if (std.mem.eql(u8, name, "osd")) continue;
            for (names.items) |n| {
                if (std.mem.eql(u8, n, name)) break;
            } else try names.append(arena, try arena.dupe(u8, name));
        }
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    return names.items;
}

fn getenv(arena: std.mem.Allocator, name: []const u8) ?[]const u8 {
    const z = arena.dupeSentinel(u8, name, 0) catch return null;
    const value = std.c.getenv(z) orelse return null;
    const s = std.mem.span(value);
    return if (s.len == 0) null else s;
}

/// File access only (blocking calls on the task's own thread).
fn io() std.Io {
    return std.Io.Threaded.global_single_threaded.io();
}

// --- engines, kept for reuse ----------------------------------------------

/// Loading a model takes a fraction of a second, so initialized engines are
/// kept (a few per language set) and reused by later calls. One engine is
/// used by one thread at a time.
const Pool = struct {
    locked: std.atomic.Value(bool) = .init(false),
    idle: std.ArrayList(Entry) = .empty,

    const Entry = struct { key: []u8, api: *TessBaseAPI };
    const max_idle = 4;

    // Held for a few instructions: a spin lock is enough.
    fn lock(pool: *Pool) void {
        while (pool.locked.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    }

    fn unlock(pool: *Pool) void {
        pool.locked.store(false, .release);
    }

    fn take(pool: *Pool, key: []const u8) ?*TessBaseAPI {
        pool.lock();
        defer pool.unlock();
        for (pool.idle.items, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.key, key)) {
                _ = pool.idle.swapRemove(i);
                napi.allocator.free(entry.key);
                return entry.api;
            }
        }
        return null;
    }

    fn give(pool: *Pool, key: []const u8, api: *TessBaseAPI) void {
        pool.lock();
        defer pool.unlock();
        if (pool.idle.items.len >= max_idle) {
            const old = pool.idle.orderedRemove(0);
            napi.allocator.free(old.key);
            TessBaseAPIDelete(old.api);
        }
        const owned = napi.allocator.dupe(u8, key) catch {
            TessBaseAPIDelete(api);
            return;
        };
        pool.idle.append(napi.allocator, .{ .key = owned, .api = api }) catch {
            napi.allocator.free(owned);
            TessBaseAPIDelete(api);
        };
    }
};

var engines: Pool = .{};

fn createEngine(dir: [:0]const u8, languages: [:0]const u8, diag: *types.Diagnostic, arena: std.mem.Allocator) !*TessBaseAPI {
    _ = setMsgSeverity(L_SEVERITY_NONE);
    const api = TessBaseAPICreate() orelse return error.OutOfMemory;
    errdefer TessBaseAPIDelete(api);
    // Tesseract's own diagnostics ("Estimating resolution as ...") would go
    // to stderr.
    _ = TessBaseAPISetVariable(api, "debug_file", if (builtin.os.tag == .windows) "NUL" else "/dev/null");
    if (TessBaseAPIInit2(api, dir, languages, OEM_LSTM_ONLY) != 0) {
        diag.set(arena, "Tesseract could not load the models '{s}' from {s}", .{ languages, dir });
        return error.LanguageNotAvailable;
    }
    _ = TessBaseAPISetVariable(api, "debug_file", if (builtin.os.tag == .windows) "NUL" else "/dev/null");
    TessBaseAPISetPageSegMode(api, PSM_AUTO);
    return api;
}

// --- recognition -------------------------------------------------------------

pub const Options = struct {
    tessdata: ?[]const u8 = null,
};

fn cancelled(this: ?*anyopaque, words: c_int) callconv(.c) bool {
    _ = words;
    const token: *const napi.CancelToken = @ptrCast(@alignCast(this.?));
    return token.isCancelled();
}

const Gray = struct {
    pixels: [*]u8,
    width: usize,
    height: usize,

    fn deinit(self: Gray) void {
        stbi_image_free(self.pixels);
    }
};

fn decode(arena: std.mem.Allocator, image: types.Image, diag: *types.Diagnostic) !Gray {
    const bytes = switch (image) {
        .bytes => |b| b,
        .path => |path| std.Io.Dir.cwd().readFileAlloc(io(), path, arena, .limited(512 * 1024 * 1024)) catch |err| {
            diag.set(arena, "Could not read {s}: {s}", .{ path, @errorName(err) });
            return error.CouldNotOpenFile;
        },
    };
    if (bytes.len > std.math.maxInt(c_int)) return error.ImageTooLarge;
    var w: c_int = 0;
    var h: c_int = 0;
    var channels: c_int = 0;
    const pixels = stbi_load_from_memory(bytes.ptr, @intCast(bytes.len), &w, &h, &channels, 1) orelse {
        const reason = if (stbi_failure_reason()) |r| std.mem.span(r) else "unknown format";
        diag.set(arena, "Could not decode the image ({s}); PNG, JPEG, BMP and GIF are supported", .{reason});
        return error.CouldNotDecodeImage;
    };
    return .{ .pixels = pixels, .width = @intCast(w), .height = @intCast(h) };
}

pub fn performOcr(arena: std.mem.Allocator, token: napi.CancelToken, request: types.Request, options: Options, diag: *types.Diagnostic) !types.OcrResult {
    if (token.isCancelled()) return error.Cancelled;

    const languages = try languageString(arena, request.preferred_langs);
    const dir = try findModels(arena, options.tessdata, languages) orelse {
        diag.set(arena, "Tesseract language data '{s}' not found: run `npx system-ocr-tessdata {s}` to download it, or pass the directory with {s}.traineddata as `tessdata`", .{ languages, languages, languages });
        return error.LanguageNotAvailable;
    };
    const dir_z = try arena.dupeSentinel(u8, dir, 0);

    const gray = try decode(arena, request.image, diag);
    defer gray.deinit();
    if (token.isCancelled()) return error.Cancelled;

    const key = try std.fmt.allocPrint(arena, "{s}\x00{s}", .{ dir, languages });
    const api = engines.take(key) orelse try createEngine(dir_z, languages, diag, arena);
    var reuse = false;
    defer if (reuse) engines.give(key, api) else TessBaseAPIDelete(api);

    TessBaseAPISetImage(api, gray.pixels, @intCast(gray.width), @intCast(gray.height), 1, @intCast(gray.width));
    const monitor = TessMonitorCreate() orelse return error.OutOfMemory;
    defer TessMonitorDelete(monitor);
    var token_copy = token;
    TessMonitorSetCancelFunc(monitor, cancelled);
    TessMonitorSetCancelThis(monitor, @ptrCast(&token_copy));
    const status = TessBaseAPIRecognize(api, monitor);
    if (token.isCancelled()) {
        TessBaseAPIClear(api);
        reuse = true;
        return error.Cancelled;
    }
    if (status != 0) {
        diag.set(arena, "Tesseract could not recognize the image", .{});
        return error.CouldNotRecognizeFile;
    }

    const result = try collect(arena, api, gray.width, gray.height);
    TessBaseAPIClear(api);
    reuse = true;
    return result;
}

fn collect(arena: std.mem.Allocator, api: *TessBaseAPI, width: usize, height: usize) !types.OcrResult {
    var lines: std.ArrayList(types.OcrLine) = .empty;
    var text: std.ArrayList(u8) = .empty;
    var confidence_sum: f64 = 0;

    const it = TessBaseAPIGetIterator(api) orelse return error.NoTextRecognized;
    defer TessResultIteratorDelete(it);
    const page_it = TessResultIteratorGetPageIteratorConst(it);
    const w: f64 = @floatFromInt(width);
    const h: f64 = @floatFromInt(height);
    while (true) {
        if (TessResultIteratorGetUTF8Text(it, RIL_TEXTLINE)) |raw| {
            defer TessDeleteText(raw);
            const line = std.mem.trim(u8, std.mem.span(raw), " \t\r\n");
            var l: c_int = 0;
            var t: c_int = 0;
            var r: c_int = 0;
            var b: c_int = 0;
            if (line.len > 0 and TessPageIteratorBoundingBox(page_it, RIL_TEXTLINE, &l, &t, &r, &b) != 0) {
                const box = geometry.normalizedBoundingBox(
                    @as(f64, @floatFromInt(l)) / w,
                    @as(f64, @floatFromInt(t)) / h,
                    @as(f64, @floatFromInt(r)) / w,
                    @as(f64, @floatFromInt(b)) / h,
                );
                if (box) |bounding_box| {
                    const confidence = std.math.clamp(@as(f64, TessResultIteratorConfidence(it, RIL_TEXTLINE)) / 100.0, 0, 1);
                    const owned = try arena.dupe(u8, line);
                    try lines.append(arena, .{ .text = owned, .confidence = confidence, .boundingBox = bounding_box });
                    if (text.items.len > 0) try text.append(arena, '\n');
                    try text.appendSlice(arena, owned);
                    confidence_sum += confidence;
                }
            }
        }
        if (TessResultIteratorNext(it, RIL_TEXTLINE) == 0) break;
    }
    if (lines.items.len == 0) return error.NoTextRecognized;
    return .{
        .text = text.items,
        .confidence = confidence_sum / @as(f64, @floatFromInt(lines.items.len)),
        .lines = lines.items,
    };
}
