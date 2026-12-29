// GDI+ (Windows に最初から入っている画像の部品) の薄い包み
const std = @import("std");
const w = @import("win32.zig");

const TAIL = [8]u8{ 0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e };
pub const Kind = enum { bmp, jpg, png };
const CLSID = [3]w.GUID{
    .{ .d1 = 0x557cf400, .d2 = 0x1a04, .d3 = 0x11d3, .d4 = TAIL },
    .{ .d1 = 0x557cf401, .d2 = 0x1a04, .d3 = 0x11d3, .d4 = TAIL },
    .{ .d1 = 0x557cf406, .d2 = 0x1a04, .d3 = 0x11d3, .d4 = TAIL },
};
const QUALITY = w.GUID{ .d1 = 0x1d5be4b5, .d2 = 0xfa4a, .d3 = 0x452d, .d4 = .{ 0x9c, 0xdd, 0x5d, 0xb3, 0x51, 0x05, 0xe7, 0xeb } };
var token: usize = 0;
pub const RGB24: u32 = 0x21808;
pub const ARGB32: u32 = 0x26200A;

pub fn start() void {
    if (token != 0) return;
    const in = w.GdiplusStartupInput{};
    _ = w.GdiplusStartup(&token, &in, null);
}

pub const Image = struct {
    h: usize,
    pub fn load(path: [*:0]const u16) ?Image {
        var h: usize = 0;
        if (w.GdipLoadImageFromFile(path, &h) != 0) return null;
        return .{ .h = h };
    }
    pub fn free(i: Image) void {
        _ = w.GdipDisposeImage(i.h);
    }
    const PAGE = w.GUID{ .d1 = 0x7462dc86, .d2 = 0x6180, .d3 = 0x4c7e, .d4 = .{ 0x8e, 0x3f, 0xee, 0x73, 0x33, 0xa7, 0xa4, 0x83 } };
    /// FAX やスキャナの TIFF は1つのファイルに何ページも入っている
    pub fn pages(i: Image) u32 {
        var n: u32 = 0;
        return if (w.GdipImageGetFrameCount(i.h, &PAGE, &n) == 0 and n > 0) n else 1;
    }
    pub fn page(i: Image, n: u32) bool {
        return w.GdipImageSelectActiveFrame(i.h, &PAGE, n) == 0;
    }
    pub fn width(i: Image) i32 {
        var v: u32 = 0;
        _ = w.GdipGetImageWidth(i.h, &v);
        return @intCast(v);
    }
    pub fn height(i: Image) i32 {
        var v: u32 = 0;
        _ = w.GdipGetImageHeight(i.h, &v);
        return @intCast(v);
    }
    /// 回転の印 (1～8) のとおりに向きを直す
    pub fn upright(i: Image, o: u16) void {
        const f = [_]u32{ 0, 0, 4, 2, 6, 5, 1, 7, 3 }; // 印 → RotateFlip の番号
        if (o > 1 and o <= 8) _ = w.GdipImageRotateFlip(i.h, f[o]);
    }
    /// きれいに縮小した新しい画像を作る。white: 透明な所を白くする (JPEG 用)
    pub fn resized(i: Image, cw: i32, ch: i32, white: bool) ?Image {
        var h: usize = 0;
        if (w.GdipCreateBitmapFromScan0(cw, ch, 0, if (white) RGB24 else ARGB32, null, &h) != 0) return null;
        const r = Image{ .h = h };
        var g: usize = 0;
        if (w.GdipGetImageGraphicsContext(h, &g) != 0) {
            r.free();
            return null;
        }
        defer _ = w.GdipDeleteGraphics(g);
        _ = w.GdipGraphicsClear(g, if (white) 0xFFFFFFFF else 0);
        _ = w.GdipSetInterpolationMode(g, 7); // 高品質
        _ = w.GdipSetPixelOffsetMode(g, 2);
        var at: usize = 0;
        _ = w.GdipCreateImageAttributes(&at);
        defer _ = w.GdipDisposeImageAttributes(at);
        _ = w.GdipSetImageAttributesWrapMode(at, 3, 0, 0); // 端がにじまないように
        if (w.GdipDrawImageRectRectI(g, i.h, 0, 0, cw, ch, 0, 0, i.width(), i.height(), 2, at, 0, 0) != 0) {
            r.free();
            return null;
        }
        return r;
    }
    pub fn save(i: Image, path: [*:0]const u16, k: Kind, quality: u32) bool {
        const q = quality;
        const ep = w.EncoderParameters{ .Count = 1, .Parameter = .{.{ .Guid = QUALITY, .NumberOfValues = 1, .Type = 4, .Value = &q }} };
        return w.GdipSaveImageToFile(i.h, path, &CLSID[@backingInt(k)], if (k == .jpg) &ep else null) == 0;
    }
};

/// スマホの写真の「回転」の印 (EXIF Orientation) を JPEG から直接読む。1 = そのまま
pub fn orientation(d: []const u8) u16 {
    if (d.len < 4 or d[0] != 0xFF or d[1] != 0xD8) return 1;
    var i: usize = 2;
    while (i + 4 <= d.len and d[i] == 0xFF) {
        const m = d[i + 1];
        const l = @as(usize, d[i + 2]) << 8 | d[i + 3];
        if (m == 0xDA or m == 0xD9 or l < 2 or i + 2 + l > d.len) return 1;
        const s = d[i + 4 .. i + 2 + l];
        i += 2 + l;
        if (m != 0xE1 or s.len < 14 or !std.mem.startsWith(u8, s, "Exif\x00\x00")) continue;
        const t = s[6..];
        const e: std.builtin.Endian = if (t[0] == 'I') .little else .big;
        const at: usize = std.mem.readInt(u32, t[4..8], e);
        if (at + 2 > t.len) return 1;
        const n = std.mem.readInt(u16, t[at..][0..2], e);
        for (0..n) |k| {
            const p = at + 2 + k * 12;
            if (p + 12 > t.len) return 1;
            if (std.mem.readInt(u16, t[p..][0..2], e) != 0x0112) continue;
            const v = std.mem.readInt(u16, t[p + 8 ..][0..2], e);
            return if (v >= 1 and v <= 8) v else 1;
        }
        return 1;
    }
    return 1;
}
