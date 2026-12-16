//! The data model shared by the exported API and every backend.

const std = @import("std");
const geometry = @import("geometry.zig");

pub const OcrBoundingBox = geometry.OcrBoundingBox;

pub const OcrAccuracy = enum(u32) {
    Fast = 0,
    Accurate = 1,

    pub const napi_enum = .numeric;
};

pub const OcrLine = struct {
    /// Recognized text content of the line.
    text: []const u8,
    /// Always 1.0 on Windows and in browsers.
    confidence: f64,
    /// Axis-aligned line bounds in normalized, top-left-origin image coordinates.
    boundingBox: OcrBoundingBox,
};

pub const OcrResult = struct {
    text: []const u8,
    /// Always 1.0 on Windows and in browsers. On macOS, the averaged
    /// per-observation confidence returned by `VNRecognizeTextRequest`.
    confidence: f64,
    /// Recognized lines in reading order. The formatted `text` is not
    /// guaranteed to equal these lines joined together.
    lines: []const OcrLine,
};

/// What to recognize: a file path, or the encoded bytes of an image.
pub const Image = union(enum) {
    path: [:0]const u8,
    bytes: []const u8,
};

/// What a backend reports besides a Zig error: a human-readable message
/// (allocated in the task's arena), becoming the JS error's `message`.
pub const Diagnostic = struct {
    message: ?[]const u8 = null,

    pub fn set(self: *Diagnostic, arena: std.mem.Allocator, comptime fmt: []const u8, args: anytype) void {
        self.message = std.fmt.allocPrint(arena, fmt, args) catch null;
    }
};

pub const Request = struct {
    image: Image,
    accuracy: OcrAccuracy,
    /// Never empty for macOS (defaults to `en-US`); may be empty on Windows
    /// (then the user profile languages are used).
    preferred_langs: []const [:0]const u8,
};

/// The input of Tesseract's synchronous recognition: encoded image bytes,
/// or RGBA pixels (`ImageData`).
pub const SyncInput = union(enum) {
    encoded: []const u8,
    rgba: struct { pixels: []const u8, width: usize, height: usize },
};
