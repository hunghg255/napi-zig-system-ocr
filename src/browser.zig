//! The Zig half of OCR in browsers. `TextDetector.detect()` (Shape
//! Detection API) reports blocks of text with pixel rectangles in no
//! particular order; this turns them into the same `OcrResult` the native
//! backends produce. Pure Zig: it runs in the WebAssembly build, and on
//! every native target too (exported as `fromTextDetections`).

const std = @import("std");
const geometry = @import("geometry.zig");
const types = @import("types.zig");

/// A `DOMRectReadOnly` (or any `{ x, y, width, height }`), in pixels.
pub const DetectedRect = struct {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
};

/// One entry of what `TextDetector.detect()` resolves to.
pub const TextDetection = struct {
    /// The recognized text.
    rawValue: []const u8,
    /// Its bounds in image pixels.
    boundingBox: DetectedRect,
};

const Item = struct {
    text: []const u8,
    rect: geometry.Rect,

    fn centerY(self: Item) f64 {
        return (self.rect.top + self.rect.bottom) / 2;
    }
    fn height(self: Item) f64 {
        return self.rect.bottom - self.rect.top;
    }
};

fn byTop(_: void, a: Item, b: Item) bool {
    return a.rect.top < b.rect.top or (a.rect.top == b.rect.top and a.rect.left < b.rect.left);
}

fn byLeft(_: void, a: Item, b: Item) bool {
    return a.rect.left < b.rect.left;
}

/// Whether `item` sits on the row whose first member is `anchor`: its
/// vertical centre falls within the anchor's band (half its height).
fn sameRow(anchor: Item, item: Item) bool {
    const tolerance = @max(anchor.height(), item.height()) / 2;
    return @abs(item.centerY() - anchor.centerY()) <= tolerance;
}

pub fn fromTextDetections(
    arena: std.mem.Allocator,
    detections: []const TextDetection,
    image_width: f64,
    image_height: f64,
) !types.OcrResult {
    var items: std.ArrayList(Item) = .empty;
    for (detections) |d| {
        const text = std.mem.trim(u8, d.rawValue, " \t\r\n");
        if (text.len == 0) continue;
        const r = d.boundingBox;
        if (!std.math.isFinite(r.x) or !std.math.isFinite(r.y) or !(r.width > 0) or !(r.height > 0)) continue;
        try items.append(arena, .{ .text = text, .rect = .{ .left = r.x, .top = r.y, .right = r.x + r.width, .bottom = r.y + r.height } });
    }
    if (items.items.len == 0) return error.NoTextRecognized;

    // Reading order: rows from top to bottom, left to right within a row.
    std.mem.sort(Item, items.items, {}, byTop);
    var start: usize = 0;
    while (start < items.items.len) {
        var end = start + 1;
        while (end < items.items.len and sameRow(items.items[start], items.items[end])) end += 1;
        std.mem.sort(Item, items.items[start..end], {}, byLeft);
        start = end;
    }

    var text: std.ArrayList(u8) = .empty;
    var lines: std.ArrayList(types.OcrLine) = .empty;
    var row_anchor: ?Item = null;
    for (items.items) |item| {
        if (row_anchor) |anchor| {
            if (sameRow(anchor, item)) {
                try text.append(arena, ' ');
            } else {
                try text.append(arena, '\n');
                row_anchor = item;
            }
        } else row_anchor = item;
        try text.appendSlice(arena, item.text);

        if (geometry.normalizedRotatedBoundingBox(item.rect, image_width, image_height, null)) |box| {
            try lines.append(arena, .{ .text = item.text, .confidence = 1.0, .boundingBox = box });
        }
    }

    return .{ .text = text.items, .confidence = 1.0, .lines = lines.items };
}

test "orders detections into rows and normalizes boxes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const detections = [_]TextDetection{
        .{ .rawValue = "world", .boundingBox = .{ .x = 60, .y = 12, .width = 40, .height = 18 } },
        .{ .rawValue = "second line", .boundingBox = .{ .x = 10, .y = 50, .width = 90, .height = 20 } },
        .{ .rawValue = "Hello", .boundingBox = .{ .x = 10, .y = 10, .width = 40, .height = 20 } },
        .{ .rawValue = "  ", .boundingBox = .{ .x = 0, .y = 0, .width = 5, .height = 5 } },
    };
    const result = try fromTextDetections(arena, &detections, 200, 100);
    try std.testing.expectEqualStrings("Hello world\nsecond line", result.text);
    try std.testing.expectEqual(@as(usize, 3), result.lines.len);
    try std.testing.expectEqualStrings("Hello", result.lines[0].text);
    try std.testing.expectApproxEqAbs(@as(f64, 0.05), result.lines[0].boundingBox.x, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.1), result.lines[0].boundingBox.y, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2), result.lines[0].boundingBox.width, 1e-12);
}

test "no detections is an error" {
    try std.testing.expectError(error.NoTextRecognized, fromTextDetections(std.testing.allocator, &.{}, 10, 10));
}
