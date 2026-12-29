// 文字コードの判定と変換 (UTF-8 / UTF-16 / 日本語 932 / 韓国語 949)
const std = @import("std");
const T = @import("lang.zig").T;
const w = @import("win32.zig");
const ui = @import("ui.zig");
const Alloc = std.mem.Allocator;

pub const Enc = union(enum) { utf8, utf8bom, utf16, ansi: u32 };

pub fn decode(a: Alloc, d: []const u8, en: *Enc) ![]const u8 {
    if (std.mem.startsWith(u8, d, "\xEF\xBB\xBF")) {
        en.* = .utf8bom;
        return if (std.unicode.utf8ValidateSlice(d[3..])) d[3..] else error.BadFile;
    }
    if (std.mem.startsWith(u8, d, "\xFF\xFE")) {
        if (d.len % 2 != 0) return error.BadFile;
        en.* = .utf16;
        const u = try a.alloc(u16, (d.len - 2) / 2);
        for (u, 0..) |*x, i| x.* = std.mem.readInt(u16, d[2 + i * 2 ..][0..2], .little);
        return ui.toUtf8(a, u);
    }
    // 0 が入っていれば文字のファイルではない
    if (std.mem.indexOfScalar(u8, d, 0) != null) return error.BadFile;
    if (std.unicode.utf8ValidateSlice(d)) {
        en.* = .utf8;
        return d;
    }
    // 韓国語を日本語として読むと半角カナだらけになるので、それで見分ける
    const ja = try tryCode(a, d, 932);
    if (ja) |u| {
        var half: usize = 0;
        var wide: usize = 0;
        for (u) |c| {
            if (c >= 0xFF61 and c <= 0xFF9F) half += 1 else if (c >= 0x80) wide += 1;
        }
        if (half <= wide) {
            en.* = .{ .ansi = 932 };
            return ui.toUtf8(a, u);
        }
    }
    for ([_]u32{ 949, w.GetACP() }) |cp| if (try tryCode(a, d, cp)) |u| {
        en.* = .{ .ansi = cp };
        return ui.toUtf8(a, u);
    };
    if (ja) |u| {
        en.* = .{ .ansi = 932 };
        return ui.toUtf8(a, u);
    }
    return error.BadFile;
}

fn tryCode(a: Alloc, d: []const u8, cp: u32) !?[]u16 {
    const n = w.MultiByteToWideChar(cp, 8, d.ptr, @intCast(d.len), null, 0);
    if (n <= 0) return null;
    const u = try a.alloc(u16, @intCast(n));
    _ = w.MultiByteToWideChar(cp, 8, d.ptr, @intCast(d.len), u.ptr, n);
    return u;
}

pub fn encode(a: Alloc, t: []const u8, en: Enc) ![]const u8 {
    const u = try a.alloc(u16, t.len);
    const n = std.unicode.utf8ToUtf16Le(u, t) catch return error.BadFile;
    switch (en) {
        .utf8 => return t,
        .utf8bom => return std.mem.concat(a, u8, &.{ "\xEF\xBB\xBF", t }),
        .utf16 => return std.mem.concat(a, u8, &.{ "\xFF\xFE", std.mem.sliceAsBytes(u[0..n]) }),
        .ansi => |cp| {
            if (n == 0) return "";
            var bad: w.BOOL = 0;
            const k = w.WideCharToMultiByte(cp, 0x400, u.ptr, @intCast(n), null, 0, null, &bad);
            if (bad != 0 or k <= 0) return error.CannotEncode;
            const o = try a.alloc(u8, @intCast(k));
            _ = w.WideCharToMultiByte(cp, 0x400, u.ptr, @intCast(n), o.ptr, k, null, null);
            return o;
        },
    }
}

pub fn name(en: Enc) []const u8 {
    return switch (en) {
        .utf8 => "UTF-8",
        .utf8bom => "UTF-8 (BOM)",
        .utf16 => "UTF-16",
        .ansi => |c| if (c == 932) T("シフトJIS") else if (c == 949) T("韓国語") else "ANSI",
    };
}
