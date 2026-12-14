//! Platform-independent geometry shared by every backend: turning the
//! rectangles each OCR engine reports into normalized, top-left-origin
//! bounding boxes. Pure Zig, so it is unit-tested on any host and runs
//! unchanged in the WebAssembly build.

const std = @import("std");

/// An axis-aligned box relative to the input image, all values in `0..=1`.
pub const OcrBoundingBox = struct {
    /// Horizontal position relative to the input image, normalized to `0.0..=1.0`.
    x: f64,
    /// Vertical position from the top of the input image, normalized to `0.0..=1.0`.
    y: f64,
    /// Width relative to the input image, normalized to `0.0..=1.0`.
    width: f64,
    /// Height relative to the input image, normalized to `0.0..=1.0`.
    height: f64,
};

/// A rectangle in pixels (or any unit), by its edges.
pub const Rect = struct {
    left: f64,
    top: f64,
    right: f64,
    bottom: f64,

    pub fn unionWith(self: Rect, other: Rect) Rect {
        return .{
            .left = @min(self.left, other.left),
            .top = @min(self.top, other.top),
            .right = @max(self.right, other.right),
            .bottom = @max(self.bottom, other.bottom),
        };
    }
};

fn allFinite(values: []const f64) bool {
    for (values) |v| if (!std.math.isFinite(v)) return false;
    return true;
}

/// Edges already normalized to the image (`0..1`, top-left origin) -> a box
/// clamped to the image, or null for degenerate or non-finite geometry.
pub fn normalizedBoundingBox(left: f64, top: f64, right: f64, bottom: f64) ?OcrBoundingBox {
    if (!allFinite(&.{ left, top, right, bottom }) or right <= left or bottom <= top) return null;
    const l = std.math.clamp(left, 0.0, 1.0);
    const t = std.math.clamp(top, 0.0, 1.0);
    const r = std.math.clamp(right, 0.0, 1.0);
    const b = std.math.clamp(bottom, 0.0, 1.0);
    if (r <= l or b <= t) return null;
    return .{ .x = l, .y = t, .width = r - l, .height = b - t };
}

/// A pixel rectangle measured in an image that the engine deskewed by
/// `clockwise_degrees` (Windows reports `OcrResult.TextAngle`) -> the
/// normalized axis-aligned box of the rectangle rotated back around the
/// image centre.
pub fn normalizedRotatedBoundingBox(
    rect: Rect,
    image_width: f64,
    image_height: f64,
    clockwise_degrees: ?f64,
) ?OcrBoundingBox {
    if (!allFinite(&.{ rect.left, rect.top, rect.right, rect.bottom, image_width, image_height }) or
        rect.right <= rect.left or rect.bottom <= rect.top or image_width <= 0 or image_height <= 0)
        return null;

    var corners = [4][2]f64{
        .{ rect.left, rect.top },
        .{ rect.right, rect.top },
        .{ rect.right, rect.bottom },
        .{ rect.left, rect.bottom },
    };

    if (clockwise_degrees) |angle| {
        if (std.math.isFinite(angle) and angle != 0) {
            const radians = std.math.degreesToRadians(angle);
            const sin = @sin(radians);
            const cos = @cos(radians);
            const cx = image_width / 2.0;
            const cy = image_height / 2.0;
            for (&corners) |*p| {
                const dx = p[0] - cx;
                const dy = p[1] - cy;
                p[0] = cx + cos * dx - sin * dy;
                p[1] = cy + sin * dx + cos * dy;
            }
        }
    }

    var bounds = Rect{
        .left = std.math.inf(f64),
        .top = std.math.inf(f64),
        .right = -std.math.inf(f64),
        .bottom = -std.math.inf(f64),
    };
    for (corners) |p| bounds = bounds.unionWith(.{ .left = p[0], .top = p[1], .right = p[0], .bottom = p[1] });

    return normalizedBoundingBox(
        bounds.left / image_width,
        bounds.top / image_height,
        bounds.right / image_width,
        bounds.bottom / image_height,
    );
}

// --- tests (ported from the Rust crate) -----------------------------------------------

const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;

fn expectBoxClose(actual: OcrBoundingBox, expected: OcrBoundingBox) !void {
    try expect(@abs(actual.x - expected.x) < 1e-10);
    try expect(@abs(actual.y - expected.y) < 1e-10);
    try expect(@abs(actual.width - expected.width) < 1e-10);
    try expect(@abs(actual.height - expected.height) < 1e-10);
}

test "normalized box clamps edges" {
    const b = normalizedBoundingBox(-0.1, 0.2, 1.1, 0.8).?;
    try expectEqual(0.0, b.x);
    try expectEqual(0.2, b.y);
    try expectEqual(1.0, b.width);
    try expect(@abs(b.height - 0.6) < std.math.floatEps(f64));
}

test "normalized box rejects invalid geometry" {
    try expectEqual(null, normalizedBoundingBox(0.4, 0.2, 0.4, 0.8));
    try expectEqual(null, normalizedBoundingBox(std.math.nan(f64), 0.2, 0.8, 0.8));
}

test "normalizes unrotated pixel box" {
    const b = normalizedRotatedBoundingBox(.{ .left = 10, .top = 20, .right = 50, .bottom = 40 }, 100, 200, null).?;
    try expectBoxClose(b, .{ .x = 0.1, .y = 0.1, .width = 0.4, .height = 0.1 });
}

test "rotates pixel box clockwise around image center" {
    const b = normalizedRotatedBoundingBox(.{ .left = 10, .top = 20, .right = 30, .bottom = 40 }, 100, 100, 90).?;
    try expectBoxClose(b, .{ .x = 0.6, .y = 0.1, .width = 0.2, .height = 0.2 });
}

test "clamps rotated pixel box to image edges" {
    const b = normalizedRotatedBoundingBox(.{ .left = -20, .top = 10, .right = 20, .bottom = 30 }, 100, 100, 90).?;
    try expect(b.x >= 0 and b.y >= 0);
    try expect(b.x + b.width <= 1 and b.y + b.height <= 1);
}

test "rejects degenerate pixel box" {
    try expectEqual(null, normalizedRotatedBoundingBox(.{ .left = 10, .top = 10, .right = 10, .bottom = 30 }, 100, 100, null));
}
