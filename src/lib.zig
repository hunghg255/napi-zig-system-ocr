//! system-ocr: OCR through the operating system's own engine, written in
//! Zig with napi-zig. A port of `@napi-rs/system-ocr`:
//!
//! - macOS: Vision (`VNRecognizeTextRequest`) through the Objective-C runtime;
//! - Windows: `Windows.Media.Ocr` through WinRT COM interfaces;
//! - Tesseract 5 (`tesseract.zig`, built from source): Linux, and any
//!   language the system engine lacks (Vietnamese on Windows), with
//!   `engine: 'auto'` (the default) or `'tesseract'`;
//! - WebAssembly (browsers): the post-processing half runs in Zig and the
//!   recognition itself comes from the browser's `TextDetector` (Shape
//!   Detection API), driven by `browser-ocr.mjs`.

const std = @import("std");
const builtin = @import("builtin");
const napi = @import("napi");
const build_options = @import("build_options");

const types = @import("types.zig");
const geometry = @import("geometry.zig");
const browser = @import("browser.zig");

pub const OcrAccuracy = types.OcrAccuracy;
pub const OcrBoundingBox = types.OcrBoundingBox;
pub const OcrLine = types.OcrLine;
pub const OcrResult = types.OcrResult;
pub const TextDetection = browser.TextDetection;
pub const DetectedRect = browser.DetectedRect;

const is_wasm = builtin.cpu.arch.isWasm();
const has_tesseract = build_options.tesseract;
const tesseract = if (has_tesseract) @import("tesseract.zig") else struct {};

/// Which OCR engine `recognize` uses.
pub const OcrEngine = enum {
    /// The system engine, unless it lacks one of the requested languages
    /// (or there is none, as on Linux): then Tesseract.
    auto,
    /// Vision on macOS, Windows.Media.Ocr on Windows.
    system,
    /// Tesseract, with the models found on the tessdata search path.
    tesseract,
};

pub const RecognizeOptions = struct {
    /// Default `'auto'`.
    engine: ?OcrEngine = null,
    /// A directory with Tesseract models (`vie.traineddata`, ...). Searched
    /// before `$SYSTEM_OCR_TESSDATA`, `$TESSDATA_PREFIX` and the usual
    /// install locations.
    tessdata: ?[]const u8 = null,
};

const Resolved = enum { system, tesseract };

const backend = switch (builtin.os.tag) {
    .macos => @import("macos.zig"),
    .windows => @import("windows.zig"),
    else => @import("unsupported.zig"),
};

/// The input of a task, owned by it: freed when the task is over.
const Job = struct {
    image: types.Image,
    accuracy: OcrAccuracy,
    langs: [][:0]u8,
    engine: Resolved,
    tessdata: ?[]u8,

    pub const napi_task_owned = true;

    pub fn deinit(self: *Job) void {
        const gpa = napi.allocator;
        switch (self.image) {
            .path => |p| gpa.free(p),
            .bytes => |b| gpa.free(b),
        }
        for (self.langs) |lang| gpa.free(lang);
        gpa.free(self.langs);
        if (self.tessdata) |dir| gpa.free(dir);
    }
};

fn recognizeWork(arena: std.mem.Allocator, token: napi.CancelToken, job: Job) napi.Result(OcrResult) {
    var diag: types.Diagnostic = .{};
    const request: types.Request = .{
        .image = job.image,
        .accuracy = job.accuracy,
        .preferred_langs = job.langs,
    };
    const outcome = switch (job.engine) {
        .system => backend.performOcr(arena, token, request, &diag),
        .tesseract => if (has_tesseract)
            tesseract.performOcr(arena, token, request, .{ .tessdata = job.tessdata }, &diag)
        else
            unreachable,
    };
    const result = outcome catch |err| {
        const message = diag.message orelse defaultMessage(err);
        return .fail(@errorName(err), message);
    };
    return .{ .ok = result };
}

fn defaultMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.NoTextRecognized => "No text recognized",
        error.UnsupportedPlatform => "system-ocr: no system OCR engine on this platform (macOS and Windows only), and this build has no Tesseract",
        error.Cancelled => "The operation was aborted",
        error.OutOfMemory => "Out of memory",
        else => @errorName(err),
    };
}

fn makeJob(env: napi.Env, alloc: std.mem.Allocator, image: napi.Value, accuracy: ?OcrAccuracy, preferred_langs: ?[]const []const u8, engine_choice: Resolved, tessdata: ?[]const u8) !Job {
    const gpa = napi.allocator;
    const owned_image: types.Image = switch (try image.typeOf()) {
        .string => blk: {
            const path = try image.as([]const u8, alloc);
            if (std.mem.indexOfScalar(u8, path, 0) != null)
                return env.throw(.type_error, "image path must not contain NUL characters", .{});
            break :blk .{ .path = try gpa.dupeSentinel(u8, path, 0) };
        },
        .object => blk: {
            const bytes = image.as(napi.Bytes, alloc) catch
                return env.throw(.type_error, "image must be a file path (string) or the image's bytes (Uint8Array / Buffer / ArrayBuffer)", .{});
            break :blk .{ .bytes = try gpa.dupe(u8, bytes.data) };
        },
        else => return env.throw(.type_error, "image must be a file path (string) or the image's bytes (Uint8Array / Buffer / ArrayBuffer)", .{}),
    };
    errdefer switch (owned_image) {
        .path => |p| gpa.free(p),
        .bytes => |b| gpa.free(b),
    };

    const source = preferred_langs orelse &.{};
    const langs = try gpa.alloc([:0]u8, source.len);
    var filled: usize = 0;
    errdefer {
        for (langs[0..filled]) |lang| gpa.free(lang);
        gpa.free(langs);
    }
    for (source) |lang| {
        langs[filled] = try gpa.dupeSentinel(u8, lang, 0);
        filled += 1;
    }

    const owned_tessdata = if (tessdata) |dir| try gpa.dupe(u8, dir) else null;
    return .{
        .image = owned_image,
        .accuracy = accuracy orelse .Accurate,
        .langs = langs,
        .engine = engine_choice,
        .tessdata = owned_tessdata,
    };
}

/// `'auto'`: the system engine when there is one and it lists every
/// requested language (compared by language subtag: `vi-VN` matches
/// Vision's `vi-VT`), else Tesseract.
fn resolveEngine(env: napi.Env, alloc: std.mem.Allocator, choice: OcrEngine, accuracy: OcrAccuracy, langs: []const []const u8) !Resolved {
    const has_system = !std.mem.eql(u8, backend.engine_name, "none");
    switch (choice) {
        .system => return .system,
        .tesseract => {
            if (!has_tesseract) return env.throw(.@"error", "system-ocr was built without Tesseract", .{});
            return .tesseract;
        },
        .auto => {
            if (!has_tesseract) return .system;
            if (!has_system) return .tesseract;
            if (langs.len == 0) return .system;
            const supported = backend.supportedLanguages(alloc, accuracy) catch return .system;
            for (langs) |lang| {
                if (lang.len == 3 and std.mem.indexOfScalar(u8, lang, '-') == null) return .tesseract; // a Tesseract model name
                for (supported) |s| {
                    if (std.ascii.eqlIgnoreCase(primarySubtag(s), primarySubtag(lang))) break;
                } else return .tesseract;
            }
            return .system;
        },
    }
}

fn primarySubtag(tag: []const u8) []const u8 {
    const end = std.mem.indexOfAny(u8, tag, "-_") orelse tag.len;
    return tag[0..end];
}

/// What `recognize` returns: a promise natively; on WebAssembly a throw,
/// since the single-threaded build has no worker threads and browsers have
/// no system OCR to call from Zig (`browser-ocr.mjs` provides `recognize`
/// there, on top of the browser's `TextDetector`).
const RecognizeResult = if (is_wasm) error{UseBrowserOcr}!void else anyerror!napi.Async(napi.Result(OcrResult));

/// @param image - The image file path or Buffer
/// @param accuracy - The accuracy of the OCR. Default is `Accurate`. Ignored on Windows.
/// @param preferredLangs - The preferred languages for the OCR. Default is `["en-US"]`. On Windows, only the first language is used.
/// @param signal - The signal to abort the OCR.
/// @param options - `engine` (`'auto'`, `'system'` or `'tesseract'`) and `tessdata`, the directory of Tesseract models.
pub fn recognize(
    env: napi.Env,
    alloc: std.mem.Allocator,
    image: napi.Typed(napi.Value, "string | Uint8Array"),
    accuracy: ?OcrAccuracy,
    preferredLangs: ?[]const []const u8,
    signal: ?napi.AbortSignal,
    options: ?RecognizeOptions,
) RecognizeResult {
    if (is_wasm) {
        _ = .{ env, alloc, image, accuracy, preferredLangs, signal, options };
        return error.UseBrowserOcr;
    }
    const opts = options orelse RecognizeOptions{};
    const engine_choice = try resolveEngine(env, alloc, opts.engine orelse .auto, accuracy orelse .Accurate, preferredLangs orelse &.{});
    const job = try makeJob(env, alloc, image.value, accuracy, preferredLangs, engine_choice, opts.tessdata);
    return napi.Async(napi.Result(OcrResult)).spawn(recognizeWork, .{job}).cancelOn(signal);
}

/// Builds an `OcrResult` from what the browser's `TextDetector.detect()`
/// returned (or any engine reporting pixel rectangles): orders the lines
/// for reading, normalizes their boxes to the image and formats the text.
pub fn fromTextDetections(alloc: std.mem.Allocator, detections: []const TextDetection, imageWidth: f64, imageHeight: f64) napi.Result(OcrResult) {
    const result = browser.fromTextDetections(alloc, detections, imageWidth, imageHeight) catch |err|
        return .fail(@errorName(err), defaultMessage(err));
    return .{ .ok = result };
}

/// Normalizes edges already relative to the image (`0..1`) into a clamped
/// box, or `null` for degenerate geometry.
pub fn normalizedBoundingBox(left: f64, top: f64, right: f64, bottom: f64) ?OcrBoundingBox {
    return geometry.normalizedBoundingBox(left, top, right, bottom);
}

/// The languages the system OCR engine recognizes here, as BCP 47 tags:
/// Vision's list for `accuracy` on macOS 12+, the OCR languages installed
/// on Windows, and `[]` where there is no engine.
pub fn supportedLanguages(alloc: std.mem.Allocator, accuracy: ?OcrAccuracy) ![]const []const u8 {
    return backend.supportedLanguages(alloc, accuracy orelse .Accurate);
}

/// The system engine here: `'vision'`, `'windows.media.ocr'`, or, where
/// there is none, `'tesseract'` (or `'none'` in a build without it; in
/// browsers, see `browser-ocr.mjs`).
pub fn engine() []const u8 {
    // (WebAssembly: `recognize` is unavailable there; Tesseract runs through
    // `tesseractRecognizeSync`.)
    if (has_tesseract and !is_wasm and std.mem.eql(u8, backend.engine_name, "none")) return "tesseract";
    return backend.engine_name;
}

/// The Tesseract models found (`['eng', 'vie']`), searching `tessdata`
/// first; on WebAssembly, those given with `tesseractLoadModel`; `[]` in a
/// build without Tesseract.
pub fn tesseractLanguages(alloc: std.mem.Allocator, tessdata: ?[]const u8) ![]const []const u8 {
    if (!has_tesseract) {
        _ = .{ alloc, tessdata };
        return &.{};
    }
    if (is_wasm) return tesseract.loadedModels(alloc); // no files to search
    return tesseract.installedModels(alloc, tessdata);
}

/// The Tesseract model name for a language tag: `'vi-VN'` -> `'vie'`,
/// `'zh-Hant'` -> `'chi_tra'`; other names pass through (`'vie'`).
pub fn tesseractModelName(tag: []const u8) []const u8 {
    return @import("tesseract_languages.zig").modelName(tag);
}

/// Hands Tesseract a model as bytes (`vie.traineddata` -> name `'vie'`),
/// used before the tessdata directories. The only way to give models to the
/// WebAssembly build. Replaces a model of the same name.
pub fn tesseractLoadModel(env: napi.Env, name: []const u8, data: napi.Typed(napi.Bytes, "Uint8Array")) !void {
    if (!has_tesseract) return env.throw(.@"error", "system-ocr was built without Tesseract", .{});
    tesseract.loadModel(name, data.value.data) catch |err| switch (err) {
        error.InvalidModelName => return env.throw(.type_error, "model name must be letters, digits, '_' or '-' (e.g. 'vie', 'chi_sim')", .{}),
        else => |e| return e,
    };
}

/// The models given with `tesseractLoadModel`, sorted.
pub fn tesseractLoadedModels(alloc: std.mem.Allocator) ![]const []const u8 {
    if (!has_tesseract) return &.{};
    return tesseract.loadedModels(alloc);
}

/// Recognizes an encoded image (PNG, JPEG, BMP, GIF) with Tesseract on the
/// calling thread: blocks it, so in browsers call it from a Web Worker
/// (`tesseract-worker.mjs` does).
/// @param image - The image's bytes
/// @param preferredLangs - Language tags or model names. Default `["en-US"]`.
/// @param tessdata - A directory with Tesseract models (not in browsers).
pub fn tesseractRecognizeSync(alloc: std.mem.Allocator, image: napi.Typed(napi.Bytes, "Uint8Array"), preferredLangs: ?[]const []const u8, tessdata: ?[]const u8) !napi.Result(OcrResult) {
    return recognizeSyncWith(alloc, .{ .encoded = image.value.data }, preferredLangs, tessdata);
}

/// Like `tesseractRecognizeSync`, from RGBA pixels (an `ImageData`'s
/// `data`, `width * height * 4` bytes); transparency counts as white.
pub fn tesseractRecognizePixelsSync(alloc: std.mem.Allocator, pixels: napi.Typed(napi.Bytes, "Uint8Array | Uint8ClampedArray"), width: u32, height: u32, preferredLangs: ?[]const []const u8, tessdata: ?[]const u8) !napi.Result(OcrResult) {
    return recognizeSyncWith(alloc, .{ .rgba = .{ .pixels = pixels.value.data, .width = width, .height = height } }, preferredLangs, tessdata);
}

fn recognizeSyncWith(alloc: std.mem.Allocator, input: types.SyncInput, preferred_langs: ?[]const []const u8, tessdata: ?[]const u8) !napi.Result(OcrResult) {
    if (!has_tesseract) {
        _ = .{ alloc, input, preferred_langs, tessdata };
        return .fail("UnsupportedPlatform", "system-ocr was built without Tesseract");
    }
    const langs: []const []const u8 = preferred_langs orelse &.{};
    const tags = try alloc.alloc([:0]const u8, langs.len);
    for (tags, langs) |*tag, lang| tag.* = try alloc.dupeSentinel(u8, lang, 0);
    var diag: types.Diagnostic = .{};
    const result = tesseract.recognizeSync(alloc, input, tags, .{ .tessdata = tessdata }, &diag) catch |err|
        return .fail(@errorName(err), diag.message orelse defaultMessage(err));
    return .{ .ok = result };
}

/// The Tesseract version linked in (`'5.5.5'`), or `null` without it.
pub fn tesseractVersion() ?[]const u8 {
    if (!has_tesseract) return null;
    return tesseract.version();
}

comptime {
    napi.module(@This());
}

test {
    _ = geometry;
    _ = browser;
    if (has_tesseract) _ = tesseract;
}
