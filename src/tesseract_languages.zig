//! Tesseract model names for BCP 47 language tags (the pure part of the
//! Tesseract backend, unit-tested on the host by `zig build test`).

const std = @import("std");

/// BCP 47 language (and script) to Tesseract's model name. Languages not
/// listed here pass through as written, so `"vie"` or `"chi_sim"` work too.
const language_table = [_]struct { []const u8, []const u8 }{
    .{ "af", "afr" },        .{ "am", "amh" },          .{ "ar", "ara" },          .{ "az", "aze" },
    .{ "be", "bel" },        .{ "bg", "bul" },          .{ "bn", "ben" },          .{ "bo", "bod" },
    .{ "bs", "bos" },        .{ "ca", "cat" },          .{ "cs", "ces" },          .{ "cy", "cym" },
    .{ "da", "dan" },        .{ "de", "deu" },          .{ "el", "ell" },          .{ "en", "eng" },
    .{ "eo", "epo" },        .{ "es", "spa" },          .{ "et", "est" },          .{ "eu", "eus" },
    .{ "fa", "fas" },        .{ "fi", "fin" },          .{ "fil", "fil" },         .{ "fr", "fra" },
    .{ "ga", "gle" },        .{ "gl", "glg" },          .{ "gu", "guj" },          .{ "he", "heb" },
    .{ "hi", "hin" },        .{ "hr", "hrv" },          .{ "hu", "hun" },          .{ "hy", "hye" },
    .{ "id", "ind" },        .{ "is", "isl" },          .{ "it", "ita" },          .{ "ja", "jpn" },
    .{ "jv", "jav" },        .{ "ka", "kat" },          .{ "kk", "kaz" },          .{ "km", "khm" },
    .{ "kn", "kan" },        .{ "ko", "kor" },          .{ "ky", "kir" },          .{ "lo", "lao" },
    .{ "lt", "lit" },        .{ "lv", "lav" },          .{ "mk", "mkd" },          .{ "ml", "mal" },
    .{ "mn", "mon" },        .{ "mr", "mar" },          .{ "ms", "msa" },          .{ "my", "mya" },
    .{ "nb", "nor" },        .{ "ne", "nep" },          .{ "nl", "nld" },          .{ "nn", "nor" },
    .{ "no", "nor" },        .{ "pa", "pan" },          .{ "pl", "pol" },          .{ "ps", "pus" },
    .{ "pt", "por" },        .{ "ro", "ron" },          .{ "ru", "rus" },          .{ "si", "sin" },
    .{ "sk", "slk" },        .{ "sl", "slv" },          .{ "sq", "sqi" },          .{ "sr", "srp" },
    .{ "sv", "swe" },        .{ "sw", "swa" },          .{ "ta", "tam" },          .{ "te", "tel" },
    .{ "tg", "tgk" },        .{ "th", "tha" },          .{ "tl", "tgl" },          .{ "tr", "tur" },
    .{ "uk", "ukr" },        .{ "ur", "urd" },          .{ "uz", "uzb" },          .{ "vi", "vie" },
    .{ "yi", "yid" },        .{ "zh-hans", "chi_sim" }, .{ "zh-hant", "chi_tra" }, .{ "zh-cn", "chi_sim" },
    .{ "zh-sg", "chi_sim" }, .{ "zh-tw", "chi_tra" },   .{ "zh-hk", "chi_tra" },   .{ "zh", "chi_sim" },
};

/// `vi-VN` -> `vie`, `zh-Hant-TW` -> `chi_tra`, `vie` -> `vie`.
pub fn modelName(tag: []const u8) []const u8 {
    var buf: [32]u8 = undefined;
    if (tag.len > buf.len) return tag;
    const lower = std.ascii.lowerString(&buf, tag);
    // Longest match first: "zh-hant" before "zh".
    var best: ?[]const u8 = null;
    var best_len: usize = 0;
    for (language_table) |entry| {
        const key = entry[0];
        if (key.len <= best_len) continue;
        if (std.mem.eql(u8, lower, key) or
            (std.mem.startsWith(u8, lower, key) and (lower[key.len] == '-' or lower[key.len] == '_')))
        {
            best = entry[1];
            best_len = key.len;
        }
    }
    return best orelse tag;
}

/// The `+`-joined model names for the requested tags, without repeats;
/// `eng` when none is requested.
pub fn languageString(arena: std.mem.Allocator, tags: []const [:0]const u8) ![:0]u8 {
    var out: std.ArrayList(u8) = .empty;
    var seen: std.ArrayList([]const u8) = .empty;
    for (tags) |tag| {
        const name = modelName(tag);
        for (seen.items) |s| {
            if (std.mem.eql(u8, s, name)) break;
        } else {
            try seen.append(arena, name);
            if (out.items.len > 0) try out.append(arena, '+');
            try out.appendSlice(arena, name);
        }
    }
    if (out.items.len == 0) try out.appendSlice(arena, "eng");
    return out.toOwnedSliceSentinel(arena, 0);
}

test modelName {
    try std.testing.expectEqualStrings("vie", modelName("vi-VN"));
    try std.testing.expectEqualStrings("vie", modelName("vi"));
    try std.testing.expectEqualStrings("vie", modelName("vie"));
    try std.testing.expectEqualStrings("eng", modelName("en-US"));
    try std.testing.expectEqualStrings("chi_tra", modelName("zh-Hant-TW"));
    try std.testing.expectEqualStrings("chi_sim", modelName("zh-Hans"));
    try std.testing.expectEqualStrings("chi_sim", modelName("zh"));
    try std.testing.expectEqualStrings("fil", modelName("fil-PH"));
    try std.testing.expectEqualStrings("fra", modelName("fr_FR"));
}

test languageString {
    const arena = std.testing.allocator;
    var a = std.heap.ArenaAllocator.init(arena);
    defer a.deinit();
    try std.testing.expectEqualStrings("vie+eng", try languageString(a.allocator(), &.{ "vi-VN", "en-US", "vi" }));
    try std.testing.expectEqualStrings("eng", try languageString(a.allocator(), &.{}));
}
