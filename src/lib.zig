//! system-ocr: OCR through the operating system's own engine, written in
//! Zig with napi-zig. A port of `@napi-rs/system-ocr`:
//!
//! - macOS: Vision (`VNRecognizeTextRequest`) through the Objective-C runtime;
//! - Windows: `Windows.Media.Ocr` through WinRT COM interfaces;
//! - WebAssembly (browsers): the post-processing half runs in Zig and the
//!   recognition itself comes from the browser's `TextDetector` (Shape
//!   Detection API), driven by `browser-ocr.mjs`.

const std = @import("std");
const builtin = @import("builtin");
const napi = @import("napi");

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

    pub const napi_task_owned = true;

    pub fn deinit(self: *Job) void {
        const gpa = napi.allocator;
        switch (self.image) {
            .path => |p| gpa.free(p),
            .bytes => |b| gpa.free(b),
        }
        for (self.langs) |lang| gpa.free(lang);
        gpa.free(self.langs);
    }
};

fn recognizeWork(arena: std.mem.Allocator, token: napi.CancelToken, job: Job) napi.Result(OcrResult) {
    var diag: types.Diagnostic = .{};
    const result = backend.performOcr(arena, token, .{
        .image = job.image,
        .accuracy = job.accuracy,
        .preferred_langs = job.langs,
    }, &diag) catch |err| {
        const message = diag.message orelse defaultMessage(err);
        return .fail(@errorName(err), message);
    };
    return .{ .ok = result };
}

fn defaultMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.NoTextRecognized => "No text recognized",
        error.UnsupportedPlatform => "system-ocr: no system OCR engine on this platform (macOS and Windows only)",
        error.Cancelled => "The operation was aborted",
        error.OutOfMemory => "Out of memory",
        else => @errorName(err),
    };
}

fn makeJob(env: napi.Env, alloc: std.mem.Allocator, image: napi.Value, accuracy: ?OcrAccuracy, preferred_langs: ?[]const []const u8) !Job {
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

    return .{ .image = owned_image, .accuracy = accuracy orelse .Accurate, .langs = langs };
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
pub fn recognize(
    env: napi.Env,
    alloc: std.mem.Allocator,
    image: napi.Typed(napi.Value, "string | Uint8Array"),
    accuracy: ?OcrAccuracy,
    preferredLangs: ?[]const []const u8,
    signal: ?napi.AbortSignal,
) RecognizeResult {
    if (is_wasm) {
        _ = .{ env, alloc, image, accuracy, preferredLangs, signal };
        return error.UseBrowserOcr;
    }
    const job = try makeJob(env, alloc, image.value, accuracy, preferredLangs);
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

/// Which engine `recognize` uses here: `'vision'`, `'windows.media.ocr'`,
/// or `'none'` (Linux and others; in browsers, see `browser-ocr.mjs`).
pub fn engine() []const u8 {
    return backend.engine_name;
}

comptime {
    napi.module(@This());
}

test {
    _ = geometry;
    _ = browser;
}
