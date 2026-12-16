//! Builds Tesseract (Apache-2.0) and Leptonica (BSD-2-Clause) from their
//! release sources (the `tesseract` and `leptonica` dependencies in
//! build.zig.zon) as static libraries, for the Tesseract OCR backend.
//!
//! Only what OCR from pixels needs: the LSTM engine (the legacy engine is
//! left out, the tessdata_fast / tessdata_best models are LSTM-only), no
//! image codecs in Leptonica (images are decoded with stb_image), no
//! OpenMP, no ScrollView, no libcurl / libarchive.
const std = @import("std");

pub const tesseract_version = .{ .major = 5, .minor = 5, .micro = 5 };

pub const Options = struct {
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
};

/// The static library with Tesseract, Leptonica and stb_image, or null when
/// the dependencies are not fetched yet (zig fetches lazy dependencies on
/// the next run).
pub fn build(b: *std.Build, options: Options) ?*std.Build.Step.Compile {
    const tess = b.lazyDependency("tesseract", .{}) orelse return null;
    const lept = b.lazyDependency("leptonica", .{}) orelse return null;
    const target = options.target;
    const t = target.result;
    // Tesseract is slow unoptimized; Debug builds of the addon still get an
    // optimized OCR engine.
    const optimize: std.builtin.OptimizeMode = if (options.optimize == .debug) .fast else options.optimize;

    const is_wasm = t.cpu.arch.isWasm();
    const module = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
        .pic = if (is_wasm) null else true,
        // The addon's single-threaded wasm32-wasi build (no wasi-threads).
        .single_threaded = if (is_wasm) true else null,
    });
    const lib = b.addLibrary(.{ .name = "tesseract", .linkage = .static, .root_module = module });
    if (is_wasm) {
        // libc++ for wasm32-wasi has no threads and no filesystem: small
        // stand-ins for what Tesseract uses (third_party/wasm/include), and
        // wasi-libc's emulations of clock() / signal().
        module.addIncludePath(b.path("third_party/wasm/include"));
        module.addCMacro("_WASI_EMULATED_PROCESS_CLOCKS", "1");
        module.addCMacro("_WASI_EMULATED_SIGNAL", "1");
        module.linkSystemLibrary("wasi-emulated-process-clocks", .{});
        module.linkSystemLibrary("wasi-emulated-signal", .{});
        module.addCSourceFile(.{ .file = b.path("third_party/wasm/cxa_stubs.c") });
    }

    // --- Leptonica -------------------------------------------------------
    const endianness = b.addConfigHeader(.{
        .style = .{ .cmake = lept.path("src/endianness.h.in") },
        .include_path = "endianness.h",
    }, .{
        .APPLE_UNIVERSAL_BUILD = 0,
        .ENDIANNESS = if (t.cpu.arch.endian() == .little) "L_LITTLE_ENDIAN" else "L_BIG_ENDIAN",
    });
    module.addConfigHeader(endianness);
    module.addIncludePath(lept.path("src"));
    module.addCSourceFiles(.{
        .root = lept.path("src"),
        .files = leptonica_sources,
        .flags = &.{
            "-std=gnu99",
            "-DHAVE_LIBJPEG=0",
            "-DHAVE_LIBTIFF=0",
            "-DHAVE_LIBPNG=0",
            "-DHAVE_LIBZ=0",
            "-DHAVE_LIBGIF=0",
            "-DHAVE_LIBUNGIF=0",
            "-DHAVE_LIBWEBP=0",
            "-DHAVE_LIBWEBP_ANIM=0",
            "-DHAVE_LIBJP2K=0",
            "-Wno-everything",
        },
    });

    // --- Tesseract -------------------------------------------------------
    const version = b.addConfigHeader(.{
        .style = .{ .cmake = tess.path("include/tesseract/version.h.in") },
        .include_path = "tesseract/version.h",
    }, .{
        .GENERIC_MAJOR_VERSION = tesseract_version.major,
        .GENERIC_MINOR_VERSION = tesseract_version.minor,
        .GENERIC_MICRO_VERSION = tesseract_version.micro,
        .PACKAGE_VERSION = std.fmt.comptimePrint("{d}.{d}.{d}", .{ tesseract_version.major, tesseract_version.minor, tesseract_version.micro }),
    });
    module.addConfigHeader(version);
    module.addIncludePath(tess.path("include"));
    for (tesseract_include_dirs) |dir| module.addIncludePath(tess.path(dir));

    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{
        "-std=c++17",
        "-DDISABLED_LEGACY_ENGINE",
        "-DGRAPHICS_DISABLED",
        "-DFAST_FLOAT",
        "-DNDEBUG",
        "-Wno-everything",
    }) catch @panic("OOM");
    // SIMD kernels: each group is compiled for a CPU with the features it
    // needs (a library of its own, since Zig sets the CPU per module) and
    // picked at run time by simddetect.cpp, as in Tesseract's CMake build.
    const simd: []const Simd = switch (t.cpu.arch) {
        .x86_64 => &.{
            .{ .name = "sse41", .define = "-DHAVE_SSE4_1", .features = &.{.sse4_1}, .files = &.{ "src/arch/dotproductsse.cpp", "src/arch/intsimdmatrixsse.cpp" } },
            .{ .name = "avx", .define = "-DHAVE_AVX", .features = &.{.avx}, .files = &.{"src/arch/dotproductavx.cpp"} },
            .{ .name = "avx2", .define = "-DHAVE_AVX2", .features = &.{ .avx2, .fma }, .files = &.{ "src/arch/intsimdmatrixavx2.cpp", "src/arch/functionsavx2.cpp" } },
            .{ .name = "fma", .define = "-DHAVE_FMA", .features = &.{ .avx, .fma }, .files = &.{"src/arch/dotproductfma.cpp"} },
            .{ .name = "avx512", .define = "-DHAVE_AVX512F", .features = &.{ .avx512f, .fma }, .files = &.{"src/arch/dotproductavx512.cpp"} },
        },
        .aarch64 => &.{
            .{ .name = "neon", .define = "-DHAVE_NEON", .features = &.{}, .files = &.{ "src/arch/dotproductneon.cpp", "src/arch/functionsneon.cpp", "src/arch/intsimdmatrixneon.cpp" } },
        },
        else => &.{},
    };
    if (t.cpu.arch == .x86_64) flags.append(b.allocator, "-DHAS_CPUID") catch @panic("OOM");
    for (simd) |group| flags.append(b.allocator, group.define) catch @panic("OOM");
    for (simd) |group| {
        var query = target.query;
        if (t.cpu.arch == .x86_64) {
            for (group.features) |f| query.cpu_features_add.addFeature(@backingInt(f));
        }
        const simd_module = b.createModule(.{
            .target = b.resolveTargetQuery(query),
            .optimize = optimize,
            .link_libc = true,
            .link_libcpp = true,
            .pic = true,
        });
        simd_module.addConfigHeader(version);
        simd_module.addIncludePath(tess.path("include"));
        for (tesseract_include_dirs) |dir| simd_module.addIncludePath(tess.path(dir));
        simd_module.addIncludePath(lept.path("src"));
        simd_module.addConfigHeader(endianness);
        if (is_wasm) simd_module.addIncludePath(b.path("third_party/wasm/include"));
        simd_module.addCSourceFiles(.{ .root = tess.path(""), .files = group.files, .flags = flags.items });
        const simd_lib = b.addLibrary(.{
            .name = b.fmt("tesseract-{s}", .{group.name}),
            .linkage = .static,
            .root_module = simd_module,
        });
        module.linkLibrary(simd_lib);
    }
    module.addCSourceFiles(.{
        .root = tess.path(""),
        .files = &(tesseract_sources ++ [_][]const u8{
            "src/arch/dotproduct.cpp",
            "src/arch/simddetect.cpp",
            "src/arch/intsimdmatrix.cpp",
        }),
        .flags = flags.items,
    });

    // Init from models held in memory (src/tesseract.zig: loadModel).
    module.addCSourceFile(.{ .file = b.path("third_party/tess_memory.cpp"), .flags = flags.items });

    // --- stb_image -------------------------------------------------------
    module.addIncludePath(b.path("third_party/stb"));
    module.addCSourceFile(.{ .file = b.path("third_party/stb/stb_image.c"), .flags = &.{"-Wno-everything"} });

    return lib;
}

const Simd = struct {
    name: []const u8,
    define: []const u8,
    features: []const std.Target.x86.Feature,
    files: []const []const u8,
};

const tesseract_include_dirs = [_][]const u8{
    "src/api",      "src/arch",    "src/ccmain", "src/ccstruct", "src/ccutil",
    "src/classify", "src/cutil",   "src/dict",   "src/lstm",     "src/textord",
    "src/viewer",   "src/wordrec",
};

/// cmake/SourceLists.cmake: TESSERACT_SRC_CORE without TESSERACT_SRC_LEGACY.
const tesseract_sources = [_][]const u8{
    "src/api/altorenderer.cpp",
    "src/api/baseapi.cpp",
    "src/api/capi.cpp",
    "src/api/hocrrenderer.cpp",
    "src/api/lstmboxrenderer.cpp",
    "src/api/pagerenderer.cpp",
    "src/api/pdfrenderer.cpp",
    "src/api/renderer.cpp",
    "src/api/wordstrboxrenderer.cpp",
    "src/ccmain/applybox.cpp",
    "src/ccmain/control.cpp",
    "src/ccmain/fontstyle.cpp",
    "src/ccmain/linerec.cpp",
    "src/ccmain/ltrresultiterator.cpp",
    "src/ccmain/mutableiterator.cpp",
    "src/ccmain/output.cpp",
    "src/ccmain/pageiterator.cpp",
    "src/ccmain/pagesegmain.cpp",
    "src/ccmain/pagewalk.cpp",
    "src/ccmain/paragraphs.cpp",
    "src/ccmain/paramsd.cpp",
    "src/ccmain/pgedit.cpp",
    "src/ccmain/reject.cpp",
    "src/ccmain/resultiterator.cpp",
    "src/ccmain/tessedit.cpp",
    "src/ccmain/tesseractclass.cpp",
    "src/ccmain/tessvars.cpp",
    "src/ccmain/thresholder.cpp",
    "src/ccmain/werdit.cpp",
    "src/ccstruct/blamer.cpp",
    "src/ccstruct/blobbox.cpp",
    "src/ccstruct/blobs.cpp",
    "src/ccstruct/blread.cpp",
    "src/ccstruct/boxread.cpp",
    "src/ccstruct/boxword.cpp",
    "src/ccstruct/coutln.cpp",
    "src/ccstruct/detlinefit.cpp",
    "src/ccstruct/dppoint.cpp",
    "src/ccstruct/image.cpp",
    "src/ccstruct/imagedata.cpp",
    "src/ccstruct/linlsq.cpp",
    "src/ccstruct/matrix.cpp",
    "src/ccstruct/mod128.cpp",
    "src/ccstruct/normalis.cpp",
    "src/ccstruct/ocrblock.cpp",
    "src/ccstruct/ocrpara.cpp",
    "src/ccstruct/ocrrow.cpp",
    "src/ccstruct/otsuthr.cpp",
    "src/ccstruct/pageres.cpp",
    "src/ccstruct/pdblock.cpp",
    "src/ccstruct/points.cpp",
    "src/ccstruct/polyblk.cpp",
    "src/ccstruct/quadlsq.cpp",
    "src/ccstruct/quspline.cpp",
    "src/ccstruct/ratngs.cpp",
    "src/ccstruct/rect.cpp",
    "src/ccstruct/rejctmap.cpp",
    "src/ccstruct/seam.cpp",
    "src/ccstruct/split.cpp",
    "src/ccstruct/statistc.cpp",
    "src/ccstruct/stepblob.cpp",
    "src/ccstruct/werd.cpp",
    "src/ccutil/ccutil.cpp",
    "src/ccutil/errcode.cpp",
    "src/ccutil/params.cpp",
    "src/ccutil/scanutils.cpp",
    "src/ccutil/serialis.cpp",
    "src/ccutil/tessdatamanager.cpp",
    "src/ccutil/tprintf.cpp",
    "src/ccutil/unichar.cpp",
    "src/ccutil/unicharcompress.cpp",
    "src/ccutil/unicharmap.cpp",
    "src/ccutil/unicharset.cpp",
    "src/classify/classify.cpp",
    "src/cutil/oldlist.cpp",
    "src/dict/context.cpp",
    "src/dict/dawg.cpp",
    "src/dict/dawg_cache.cpp",
    "src/dict/dict.cpp",
    "src/dict/stopper.cpp",
    "src/dict/trie.cpp",
    "src/lstm/convolve.cpp",
    "src/lstm/dropout.cpp",
    "src/lstm/fullyconnected.cpp",
    "src/lstm/functions.cpp",
    "src/lstm/input.cpp",
    "src/lstm/lstm.cpp",
    "src/lstm/lstmrecognizer.cpp",
    "src/lstm/maxpool.cpp",
    "src/lstm/network.cpp",
    "src/lstm/networkio.cpp",
    "src/lstm/parallel.cpp",
    "src/lstm/plumbing.cpp",
    "src/lstm/recodebeam.cpp",
    "src/lstm/reconfig.cpp",
    "src/lstm/reversed.cpp",
    "src/lstm/series.cpp",
    "src/lstm/stridemap.cpp",
    "src/lstm/weightmatrix.cpp",
    "src/textord/alignedblob.cpp",
    "src/textord/baselinedetect.cpp",
    "src/textord/bbgrid.cpp",
    "src/textord/blkocc.cpp",
    "src/textord/blobgrid.cpp",
    "src/textord/ccnontextdetect.cpp",
    "src/textord/cjkpitch.cpp",
    "src/textord/colfind.cpp",
    "src/textord/colpartition.cpp",
    "src/textord/colpartitiongrid.cpp",
    "src/textord/colpartitionset.cpp",
    "src/textord/devanagari_processing.cpp",
    "src/textord/drawtord.cpp",
    "src/textord/edgblob.cpp",
    "src/textord/edgloop.cpp",
    "src/textord/equationdetectbase.cpp",
    "src/textord/fpchop.cpp",
    "src/textord/gap_map.cpp",
    "src/textord/imagefind.cpp",
    "src/textord/linefind.cpp",
    "src/textord/makerow.cpp",
    "src/textord/oldbasel.cpp",
    "src/textord/pithsync.cpp",
    "src/textord/pitsync1.cpp",
    "src/textord/scanedg.cpp",
    "src/textord/sortflts.cpp",
    "src/textord/strokewidth.cpp",
    "src/textord/tabfind.cpp",
    "src/textord/tablefind.cpp",
    "src/textord/tablerecog.cpp",
    "src/textord/tabvector.cpp",
    "src/textord/textlineprojection.cpp",
    "src/textord/textord.cpp",
    "src/textord/topitch.cpp",
    "src/textord/tordmain.cpp",
    "src/textord/tospace.cpp",
    "src/textord/tovars.cpp",
    "src/textord/underlin.cpp",
    "src/textord/wordseg.cpp",
    "src/textord/workingpartset.cpp",
    "src/viewer/scrollview.cpp",
    "src/viewer/svmnode.cpp",
    "src/viewer/svutil.cpp",
    "src/wordrec/tface.cpp",
    "src/wordrec/wordrec.cpp",
};

/// Every Leptonica source file (src/CMakeLists.txt globs src/*.c).
const leptonica_sources: []const []const u8 = &.{
    "adaptmap.c",
    "affine.c",
    "affinecompose.c",
    "arrayaccess.c",
    "bardecode.c",
    "baseline.c",
    "bbuffer.c",
    "bilateral.c",
    "bilinear.c",
    "binarize.c",
    "binexpand.c",
    "binreduce.c",
    "blend.c",
    "bmf.c",
    "bmpio.c",
    "bmpiostub.c",
    "bootnumgen1.c",
    "bootnumgen2.c",
    "bootnumgen3.c",
    "bootnumgen4.c",
    "boxbasic.c",
    "boxfunc1.c",
    "boxfunc2.c",
    "boxfunc3.c",
    "boxfunc4.c",
    "boxfunc5.c",
    "bytearray.c",
    "ccbord.c",
    "ccthin.c",
    "checkerboard.c",
    "classapp.c",
    "colorcontent.c",
    "colorfill.c",
    "coloring.c",
    "colormap.c",
    "colormorph.c",
    "colorquant1.c",
    "colorquant2.c",
    "colorseg.c",
    "colorspace.c",
    "compare.c",
    "conncomp.c",
    "convertfiles.c",
    "convolve.c",
    "correlscore.c",
    "dewarp1.c",
    "dewarp2.c",
    "dewarp3.c",
    "dewarp4.c",
    "dnabasic.c",
    "dnafunc1.c",
    "dnahash.c",
    "dwacomb.2.c",
    "dwacomblow.2.c",
    "edge.c",
    "encoding.c",
    "enhance.c",
    "fhmtauto.c",
    "fhmtgen.1.c",
    "fhmtgenlow.1.c",
    "finditalic.c",
    "flipdetect.c",
    "fmorphauto.c",
    "fmorphgen.1.c",
    "fmorphgenlow.1.c",
    "fpix1.c",
    "fpix2.c",
    "gifio.c",
    "gifiostub.c",
    "gplot.c",
    "graphics.c",
    "graymorph.c",
    "grayquant.c",
    "hashmap.c",
    "heap.c",
    "jbclass.c",
    "jp2kheader.c",
    "jp2kheaderstub.c",
    "jp2kio.c",
    "jp2kiostub.c",
    "jpegio.c",
    "jpegiostub.c",
    "kernel.c",
    "leptwin.c",
    "libversions.c",
    "list.c",
    "map.c",
    "maze.c",
    "morph.c",
    "morphapp.c",
    "morphdwa.c",
    "morphseq.c",
    "numabasic.c",
    "numafunc1.c",
    "numafunc2.c",
    "pageseg.c",
    "paintcmap.c",
    "parseprotos.c",
    "partify.c",
    "partition.c",
    "pdfapp.c",
    "pdfappstub.c",
    "pdfio1.c",
    "pdfio1stub.c",
    "pdfio2.c",
    "pdfio2stub.c",
    "pix1.c",
    "pix2.c",
    "pix3.c",
    "pix4.c",
    "pix5.c",
    "pixabasic.c",
    "pixacc.c",
    "pixafunc1.c",
    "pixafunc2.c",
    "pixalloc.c",
    "pixarith.c",
    "pixcomp.c",
    "pixconv.c",
    "pixlabel.c",
    "pixtiling.c",
    "pngio.c",
    "pngiostub.c",
    "pnmio.c",
    "pnmiostub.c",
    "projective.c",
    "psio1.c",
    "psio1stub.c",
    "psio2.c",
    "psio2stub.c",
    "ptabasic.c",
    "ptafunc1.c",
    "ptafunc2.c",
    "ptra.c",
    "quadtree.c",
    "queue.c",
    "rank.c",
    "rbtree.c",
    "readbarcode.c",
    "readfile.c",
    "recogbasic.c",
    "recogdid.c",
    "recogident.c",
    "recogtrain.c",
    "regutils.c",
    "renderpdf.c",
    "rop.c",
    "roplow.c",
    "rotate.c",
    "rotateam.c",
    "rotateorth.c",
    "rotateshear.c",
    "runlength.c",
    "sarray1.c",
    "sarray2.c",
    "scale1.c",
    "scale2.c",
    "seedfill.c",
    "sel1.c",
    "sel2.c",
    "selgen.c",
    "shear.c",
    "skew.c",
    "spixio.c",
    "stack.c",
    "stringcode.c",
    "strokes.c",
    "sudoku.c",
    "textops.c",
    "tiffio.c",
    "tiffiostub.c",
    "utils1.c",
    "utils2.c",
    "warper.c",
    "watershed.c",
    "webpanimio.c",
    "webpanimiostub.c",
    "webpio.c",
    "webpiostub.c",
    "writefile.c",
    "zlibmem.c",
    "zlibmemstub.c",
};
