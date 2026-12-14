//! macOS backend: Vision's `VNRecognizeTextRequest`, driven through the
//! Objective-C runtime from Zig.
//!
//! Nothing is linked at build time: libobjc and Vision.framework are opened
//! with `dlopen` the first time OCR runs and every message is sent through
//! `objc_msgSend` cast to the method's C signature. So the addon builds from
//! any host (no macOS SDK, no Xcode, no Swift) - `zig build
//! -Dtarget=aarch64-macos` on Linux is enough - and it loads on any macOS;
//! Vision itself needs macOS 10.15+.

const std = @import("std");
const builtin = @import("builtin");
const napi = @import("napi");
const types = @import("types.zig");
const geometry = @import("geometry.zig");

pub const engine_name = "vision";

const id = ?*anyopaque;
const SEL = ?*anyopaque;
const Class = ?*anyopaque;
const NSInteger = isize;
const NSUInteger = usize;
/// `BOOL` is `signed char` on x86_64 and `bool` on arm64; both travel in
/// the low byte of a register, and YES is 1 in either.
const BOOL = if (builtin.cpu.arch == .x86_64) i8 else bool;
const YES: BOOL = if (BOOL == bool) true else 1;
const NO: BOOL = if (BOOL == bool) false else 0;

const CGPoint = extern struct { x: f64, y: f64 };
const CGSize = extern struct { width: f64, height: f64 };
const CGRect = extern struct { origin: CGPoint, size: CGSize };

const RTLD_NOW: c_int = 0x2;
const RTLD_GLOBAL: c_int = 0x8;
extern "c" fn dlopen(path: ?[*:0]const u8, mode: c_int) ?*anyopaque;
extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
extern "c" fn dlerror() ?[*:0]const u8;

/// The pieces of the Objective-C runtime we call, resolved once.
const Runtime = struct {
    getClass: *const fn ([*:0]const u8) callconv(.c) Class,
    registerName: *const fn ([*:0]const u8) callconv(.c) SEL,
    msgSend: *const anyopaque,
    /// x86_64 returns structs larger than 16 bytes (CGRect) through
    /// `objc_msgSend_stret`; arm64 has no such variant.
    msgSendStret: ?*const anyopaque,
    poolPush: *const fn () callconv(.c) ?*anyopaque,
    poolPop: *const fn (?*anyopaque) callconv(.c) void,
};

var runtime: ?Runtime = null;
var load_error: ?[]const u8 = null;
const load_once = @import("once.zig").Once(loadRuntime);

fn sym(comptime T: type, handle: ?*anyopaque, name: [*:0]const u8) ?T {
    return @ptrCast(@alignCast(dlsym(handle, name) orelse return null));
}

fn loadRuntime() void {
    const objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW | RTLD_GLOBAL) orelse {
        load_error = "could not load libobjc";
        return;
    };
    // Loading Vision registers its classes (and Foundation's, its dependency).
    if (dlopen("/System/Library/Frameworks/Vision.framework/Vision", RTLD_NOW | RTLD_GLOBAL) == null) {
        load_error = "could not load Vision.framework (macOS 10.15 or later is needed)";
        return;
    }
    runtime = .{
        .getClass = sym(@FieldType(Runtime, "getClass"), objc, "objc_getClass") orelse return missing(),
        .registerName = sym(@FieldType(Runtime, "registerName"), objc, "sel_registerName") orelse return missing(),
        .msgSend = sym(*const anyopaque, objc, "objc_msgSend") orelse return missing(),
        .msgSendStret = if (builtin.cpu.arch == .x86_64) sym(*const anyopaque, objc, "objc_msgSend_stret") orelse return missing() else null,
        .poolPush = sym(@FieldType(Runtime, "poolPush"), objc, "objc_autoreleasePoolPush") orelse return missing(),
        .poolPop = sym(@FieldType(Runtime, "poolPop"), objc, "objc_autoreleasePoolPop") orelse return missing(),
    };
}

fn missing() void {
    load_error = "libobjc lacks an expected symbol";
}

/// Sends `selector` to `target` with `args`, as a method returning `R`.
/// The function type of `objc_msgSend` is built from the argument types,
/// which must be exactly the method's C parameter types.
fn send(comptime R: type, rt: Runtime, target: id, selector: [*:0]const u8, args: anytype) R {
    const Args = @TypeOf(args);
    const fields = @typeInfo(Args).@"struct".field_types;
    const Fn = switch (fields.len) {
        0 => fn (id, SEL) callconv(.c) R,
        1 => fn (id, SEL, fields[0]) callconv(.c) R,
        2 => fn (id, SEL, fields[0], fields[1]) callconv(.c) R,
        3 => fn (id, SEL, fields[0], fields[1], fields[2]) callconv(.c) R,
        else => @compileError("send: too many arguments"),
    };
    const big_struct = @typeInfo(R) == .@"struct" and @sizeOf(R) > 16;
    const entry = if (big_struct and builtin.cpu.arch == .x86_64) rt.msgSendStret.? else rt.msgSend;
    const f: *const Fn = @ptrCast(@alignCast(entry));
    return @call(.auto, f, .{ target, rt.registerName(selector) } ++ args);
}

fn class(rt: Runtime, name: [*:0]const u8) !id {
    return rt.getClass(name) orelse error.VisionUnavailable;
}

fn nsString(rt: Runtime, text: [*:0]const u8) !id {
    return send(id, rt, try class(rt, "NSString"), "stringWithUTF8String:", .{text}) orelse error.OutOfMemory;
}

fn utf8(rt: Runtime, ns_string: id) []const u8 {
    if (ns_string == null) return "";
    const ptr = send(?[*:0]const u8, rt, ns_string, "UTF8String", .{}) orelse return "";
    return std.mem.span(ptr);
}

pub fn performOcr(arena: std.mem.Allocator, token: napi.CancelToken, request: types.Request, diag: *types.Diagnostic) !types.OcrResult {
    load_once.call();
    const rt = runtime orelse {
        diag.message = load_error;
        return error.VisionUnavailable;
    };

    const pool = rt.poolPush();
    defer rt.poolPop(pool);

    // Everything below is autoreleased into `pool`, except what we alloc.
    const options = send(id, rt, try class(rt, "NSDictionary"), "dictionary", .{});
    const handler_class = try class(rt, "VNImageRequestHandler");
    const handler = switch (request.image) {
        .path => |path| blk: {
            const url = send(id, rt, try class(rt, "NSURL"), "fileURLWithPath:", .{try nsString(rt, path.ptr)});
            break :blk send(id, rt, send(id, rt, handler_class, "alloc", .{}), "initWithURL:options:", .{ url, options });
        },
        .bytes => |bytes| blk: {
            // No copy: the job owns `bytes` until the task is over.
            const data = send(id, rt, try class(rt, "NSData"), "dataWithBytesNoCopy:length:freeWhenDone:", .{ @as(?*const anyopaque, bytes.ptr), @as(NSUInteger, bytes.len), NO });
            break :blk send(id, rt, send(id, rt, handler_class, "alloc", .{}), "initWithData:options:", .{ data, options });
        },
    } orelse return error.VisionUnavailable;
    defer send(void, rt, handler, "release", .{});

    const text_request = send(id, rt, send(id, rt, try class(rt, "VNRecognizeTextRequest"), "alloc", .{}), "init", .{}) orelse
        return error.VNRecognizeTextRequest;
    defer send(void, rt, text_request, "release", .{});

    // VNRequestTextRecognitionLevelAccurate = 0, ...Fast = 1.
    const level: NSInteger = switch (request.accuracy) {
        .Accurate => 0,
        .Fast => 1,
    };
    send(void, rt, text_request, "setRecognitionLevel:", .{level});

    // The documented default: ["en-US"].
    const default_langs = [_][:0]const u8{"en-US"};
    const langs = if (request.preferred_langs.len == 0) &default_langs else request.preferred_langs;
    const lang_objects = try arena.alloc(id, langs.len);
    for (langs, lang_objects) |lang, *obj| obj.* = try nsString(rt, lang.ptr);
    const lang_array = send(id, rt, try class(rt, "NSArray"), "arrayWithObjects:count:", .{ @as([*]const id, lang_objects.ptr), @as(NSUInteger, lang_objects.len) });
    send(void, rt, text_request, "setRecognitionLanguages:", .{lang_array});
    send(void, rt, text_request, "setUsesLanguageCorrection:", .{YES});
    send(void, rt, text_request, "setMinimumTextHeight:", .{@as(f32, 0.008)});
    // macOS 13+.
    if (send(BOOL, rt, text_request, "respondsToSelector:", .{rt.registerName("setAutomaticallyDetectsLanguage:")}) == YES)
        send(void, rt, text_request, "setAutomaticallyDetectsLanguage:", .{YES});

    if (token.isCancelled()) return error.Cancelled;

    const requests = send(id, rt, try class(rt, "NSArray"), "arrayWithObject:", .{text_request});
    var ns_error: id = null;
    if (send(BOOL, rt, handler, "performRequests:error:", .{ requests, &ns_error }) != YES) {
        const description = if (ns_error != null) utf8(rt, send(id, rt, ns_error, "localizedDescription", .{})) else "Unknown Vision error";
        diag.set(arena, "Error {s}", .{description});
        return error.VisionError;
    }
    if (token.isCancelled()) return error.Cancelled;

    const results = send(id, rt, text_request, "results", .{}) orelse return error.NoTextRecognized;
    const count = send(NSUInteger, rt, results, "count", .{});
    if (count == 0) return error.NoTextRecognized;

    const min_confidence: f32 = 0.0;
    var text: std.ArrayList(u8) = .empty;
    var lines: std.ArrayList(types.OcrLine) = .empty;
    var total_confidence: f32 = 0;
    var used: usize = 0;

    for (0..count) |i| {
        const observation = send(id, rt, results, "objectAtIndex:", .{@as(NSUInteger, i)});
        // Up to 5 candidates; the first that meets the confidence threshold.
        const candidates = send(id, rt, observation, "topCandidates:", .{@as(NSUInteger, 5)}) orelse continue;
        const candidate_count = send(NSUInteger, rt, candidates, "count", .{});
        var chosen: id = null;
        var confidence: f32 = 0;
        for (0..candidate_count) |j| {
            const candidate = send(id, rt, candidates, "objectAtIndex:", .{@as(NSUInteger, j)});
            const c = send(f32, rt, candidate, "confidence", .{});
            if (c >= min_confidence) {
                chosen = candidate;
                confidence = c;
                break;
            }
        }
        if (chosen == null) continue;

        const string = utf8(rt, send(id, rt, chosen, "string", .{}));
        // Vision's boxes are normalized with a bottom-left origin.
        const bbox = send(CGRect, rt, observation, "boundingBox", .{});
        if (string.len > 0) {
            if (text.items.len > 0) try text.append(arena, if (bbox.origin.y < 0.1) '\n' else ' ');
            try text.appendSlice(arena, string);

            const left = bbox.origin.x;
            const top = 1.0 - bbox.origin.y - bbox.size.height;
            if (geometry.normalizedBoundingBox(left, top, left + bbox.size.width, top + bbox.size.height)) |box| {
                try lines.append(arena, .{ .text = try arena.dupe(u8, string), .confidence = confidence, .boundingBox = box });
            }
        }
        total_confidence += confidence;
        used += 1;
    }

    return .{
        .text = text.items,
        .confidence = if (used > 0) total_confidence / @as(f32, @floatFromInt(used)) else 0,
        .lines = lines.items,
    };
}

/// The languages `VNRecognizeTextRequest` recognizes at `accuracy`
/// (BCP 47 tags; macOS 12+, empty before).
pub fn supportedLanguages(arena: std.mem.Allocator, accuracy: types.OcrAccuracy) ![]const []const u8 {
    load_once.call();
    const rt = runtime orelse return &.{};
    const pool = rt.poolPush();
    defer rt.poolPop(pool);

    const request = send(id, rt, send(id, rt, try class(rt, "VNRecognizeTextRequest"), "alloc", .{}), "init", .{}) orelse return &.{};
    defer send(void, rt, request, "release", .{});
    send(void, rt, request, "setRecognitionLevel:", .{@as(NSInteger, if (accuracy == .Fast) 1 else 0)});

    const selector = "supportedRecognitionLanguagesAndReturnError:";
    if (send(BOOL, rt, request, "respondsToSelector:", .{rt.registerName(selector)}) != YES) return &.{};
    var ns_error: id = null;
    const languages = send(id, rt, request, selector, .{&ns_error}) orelse return &.{};
    const count = send(NSUInteger, rt, languages, "count", .{});
    const out = try arena.alloc([]const u8, count);
    for (out, 0..) |*tag, i| tag.* = try arena.dupe(u8, utf8(rt, send(id, rt, languages, "objectAtIndex:", .{@as(NSUInteger, i)})));
    return out;
}
