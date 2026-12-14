//! Platforms without a system OCR engine (Linux, FreeBSD, ...): `recognize`
//! rejects with `UnsupportedPlatform`.

const std = @import("std");
const napi = @import("napi");
const types = @import("types.zig");

pub const engine_name = "none";

pub fn performOcr(arena: std.mem.Allocator, token: napi.CancelToken, request: types.Request, diag: *types.Diagnostic) !types.OcrResult {
    _ = arena;
    _ = token;
    _ = request;
    _ = diag;
    return error.UnsupportedPlatform;
}

pub fn supportedLanguages(arena: std.mem.Allocator, accuracy: types.OcrAccuracy) ![]const []const u8 {
    _ = arena;
    _ = accuracy;
    return &.{};
}
