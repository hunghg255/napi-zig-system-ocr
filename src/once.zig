//! Runs a function exactly once, from any thread (std.once is gone from
//! Zig 0.17's standard library). Late callers spin until it finished.

const std = @import("std");

pub fn Once(comptime f: fn () void) type {
    return struct {
        var state: std.atomic.Value(u8) = .init(0); // 0 idle, 1 running, 2 done

        pub fn call() void {
            if (state.load(.acquire) == 2) return;
            if (state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null) {
                f();
                state.store(2, .release);
                return;
            }
            while (state.load(.acquire) != 2) std.atomic.spinLoopHint();
        }
    };
}
