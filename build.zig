const std = @import("std");
const napi = @import("napi");

pub fn build(b: *std.Build) void {
    // -Ddynamic-host: resolve every Node-API function in the host process
    // when the addon is loaded instead of binding them as imports (the
    // setup tested with Electron).
    const dynamic_host = b.option(bool, "dynamic-host", "Bind Node-API at load time (Electron, renamed hosts)") orelse false;

    const addon = napi.addAddon(b, .{
        .name = "system-ocr",
        .root_source_file = b.path("src/lib.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
        .napi = b.dependency("napi", .{}),
        .host_binding = if (dynamic_host) .dynamic else .import,
    });
    // Installs system-ocr.node and index.d.ts into the prefix (zig-out/).
    addon.install(b);

    // zig build test: the platform-independent Zig (geometry, the browser
    // post-processing), on the host.
    const unit_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/browser.zig"),
        .target = b.graph.host,
    }) });
    b.step("test", "Run the Zig unit tests").dependOn(&b.addRunArtifact(unit_tests).step);
}
