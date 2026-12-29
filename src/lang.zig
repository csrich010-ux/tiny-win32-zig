// 日本語版と英語版の切り替え。
// ソースの文は日本語で書いておき、英語版を作るときだけ en.zig の表で置き換える。
// 表に無い文があると英語版のコンパイルが止まるので、訳し忘れは起きない。
const std = @import("std");
pub const english = @import("options").english;
const en = @import("en.zig");

pub fn T(comptime s: []const u8) []const u8 {
    if (!english) return s;
    return comptime blk: {
        @setEvalBranchQuota(1_000_000);
        for (s) |c| {
            if (c >= 0x80) break;
        } else break :blk s;
        var key = s[0..].*;
        for (&key) |*c| if (c.* == 0) {
            c.* = '|';
        };
        const k = key;
        if (!@hasDecl(en, &k)) @compileError("en.zig に訳がありません: " ++ s);
        break :blk @field(en, &k);
    };
}

/// UTF-16 にした画面用の文字
pub fn L(comptime text: []const u8) *const [len16(T(text)):0]u16 {
    return raw(T(text));
}

/// 訳さない文字 (ファイルの中身を調べるときなど)
pub fn raw(comptime text: []const u8) *const [len16(text):0]u16 {
    const v = comptime blk: {
        @setEvalBranchQuota(50_000_000);
        break :blk std.unicode.utf8ToUtf16LeStringLiteral(text);
    };
    return v;
}

fn len16(comptime text: []const u8) usize {
    @setEvalBranchQuota(50_000_000);
    return std.unicode.calcUtf16LeLen(text) catch unreachable;
}
