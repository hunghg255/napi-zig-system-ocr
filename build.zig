const std = @import("std");
const napi = @import("napi");
const tesseract = @import("third_party/tesseract.zig");

pub fn build(b: *std.Build) void {
    // -Ddynamic-host: resolve every Node-API function in the host process
    // when the addon is loaded instead of binding them as imports (the
    // setup tested with Electron).
    const dynamic_host = b.option(bool, "dynamic-host", "Bind Node-API at load time (Electron, renamed hosts)") orelse false;

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // -Dtesseract=false: only the system OCR engine (Vision, Windows.Media.Ocr).
    const want_tesseract = b.option(bool, "tesseract", "Include the Tesseract OCR engine (default: native targets)") orelse
        (target.result.cpu.arch != .wasm32);

    const options = b.addOptions();
    const tess_lib = if (want_tesseract) tesseract.build(b, .{ .target = target, .optimize = optimize }) else null;
    options.addOption(bool, "tesseract", tess_lib != null);

    const addon = napi.addAddon(b, .{
        .name = "system-ocr",
        .root_source_file = b.path("src/lib.zig"),
        .target = target,
        .optimize = optimize,
        .napi = b.dependency("napi", .{}),
        .host_binding = if (dynamic_host) .dynamic else .import,
    });
    addon.module.addOptions("build_options", options);
    if (tess_lib) |lib| addon.module.linkLibrary(lib);
    // Installs system-ocr.node and index.d.ts into the prefix (zig-out/).
    addon.install(b);

    // zig build test: the platform-independent Zig (geometry, the browser
    // post-processing), on the host.
    const unit_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/browser.zig"),
        .target = b.graph.host,
    }) });
    const language_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tesseract_languages.zig"),
        .target = b.graph.host,
    }) });
    const test_step = b.step("test", "Run the Zig unit tests");
    test_step.dependOn(&b.addRunArtifact(unit_tests).step);
    test_step.dependOn(&b.addRunArtifact(language_tests).step);
}
