// 画像をPDFに
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const gdip = @import("gdip.zig");
const zip = @import("zip.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const File = struct { path: Str, size: u64, note: [:0]const u16 = L(""), bad: bool = false };
var files: std.ArrayList(File) = .empty;
var list = app.List{ .text = &cell, .color = &color };
var cPage: w.HANDLE = 0;
var cQual: w.HANDLE = 0;
var cEach: w.HANDLE = 0;
var page: usize = 0;
var light = false;
var each = false;
var out: Str = L("");
var failed = false;
var nPages: usize = 0;
var outSize: u64 = 0;
const EXTS = [_]Str{ L(".jpg"), L(".jpeg"), L(".png"), L(".bmp"), L(".gif"), L(".tif"), L(".tiff") };

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    gdip.start();
    return app.run(.{
        .name = L("画像をPDFに"),
        .sub = L("～ 写真やスキャンした画像を1つの PDF にまとめます ～"),
        .width = 600,
        .height = 480,
        .resize = true,
        .menu = &.{.{ 101, L("画像を追加(&O)...") }},
        .help = L("1. 画像かフォルダを、この画面に落とします。\n2. 「上へ」「下へ」でページの順番を直します。\n3. 「PDF を作る」を押して、保存先を決めます。\n\n■ 画質\n　そのまま: 元の画像の画質のまま PDF に入れます。\n　軽くする: 長い辺を 2000 ドットまでにします。メールで送るときに。\n\n・スマホで横向きになってしまう写真も、正しい向きに直します。\n・何ページもある TIFF（FAX やスキャナ）は、全部のページが入ります。\n・元の画像は変わりません。\n・使える形式: JPEG PNG BMP GIF TIFF（iPhone の HEIC は使えません）"),
        .about = app.about("画像をPDFに", "たくさんの画像を1つの PDF にまとめるソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &add,
    });
}

fn build() void {
    app.group(L(" PDF の作り方 "), 8, 60, 584, 52, .wide);
    _ = app.label(L("用紙："), 20, 83, 36, .lt);
    cPage = app.combo(&.{ L("A4（余白あり）"), L("A4（余白なし）"), L("画像の大きさに合わせる") }, 0, 58, 79, 160, 110, .lt);
    _ = app.label(L("画質："), 232, 83, 44, .lt);
    cQual = app.combo(&.{ L("そのまま"), L("軽くする") }, 0, 278, 79, 100, 111, .lt);
    cEach = app.check(L("1枚ずつ別の PDF にする"), 386, 82, 170, 112, false, .lt);
    list.create(&.{ .{ L("順番"), 44 }, .{ L("画像"), 220 }, .{ L("大きさ"), 80 }, .{ L("結果"), 110 }, .{ L("フォルダ"), 110 } }, 8, 120, 584, 262, 200, .full);
    _ = app.button(L("追加(&O)..."), 8, 388, 80, 26, 101, .lb);
    _ = app.button(L("上へ"), 94, 388, 50, 26, 105, .lb);
    _ = app.button(L("下へ"), 148, 388, 50, 26, 106, .lb);
    _ = app.button(L("名前順にする"), 202, 388, 90, 26, 104, .lb);
    _ = app.button(L("選んだ行を外す"), 296, 388, 100, 26, 107, .lb);
    _ = app.button(L("空にする"), 400, 388, 70, 26, 108, .lb);
    _ = app.bigButton(L("PDF を作る(&S)..."), 8, 420, 150, 32, 102, .lb);
    app.progress(168, 427, 330, .wideb);
    _ = app.button(L("中止"), 510, 420, 82, 32, 109, .rb);
    app.status("画像かフォルダをここに落としてください", .{});
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    switch (id) {
        101 => add(app.openFiles(m.a(), L("PDF にする画像を選んでください"), L("画像\x00*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff\x00"), true)),
        102 => go(),
        104 => {
            std.mem.sort(File, files.items, {}, struct {
                fn f(_: void, x: File, y: File) bool {
                    return app.natural(ui.baseName(x.path), ui.baseName(y.path));
                }
            }.f);
            list.redraw();
        },
        105, 106 => if (list.first()) |i| {
            const j = if (id == 105) (if (i == 0) return else i - 1) else (if (i + 1 >= files.items.len) return else i + 1);
            std.mem.swap(File, &files.items[i], &files.items[j]);
            list.select(-1, false);
            list.select(@intCast(j), true);
            list.redraw();
        },
        107 => {
            var i: i32 = @intCast(files.items.len);
            while (i > 0) {
                i -= 1;
                if (list.next(i - 1) == i) _ = files.orderedRemove(@intCast(i));
            }
            list.select(-1, false);
            show();
        },
        108 => {
            files.clearRetainingCapacity();
            show();
        },
        109 => app.stop(),
        else => {},
    }
}

fn show() void {
    list.setCount(files.items.len);
    app.status("{d} 枚の画像", .{files.items.len});
}

fn add(p: []Str) void {
    const a = app.perm.allocator();
    next: for (app.gather(a, p, &EXTS)) |x| {
        for (files.items) |f| if (ui.eqlIgnoreCase(f.path, x)) continue :next;
        const s = app.statOf(a, x) orelse continue;
        files.append(app.gpa, .{ .path = a.dupe(u16, x) catch continue, .size = s.size }) catch {};
    }
    show();
}

fn go() void {
    if (files.items.len == 0) return app.warn("PDF にする画像を追加してください。", .{});
    const a = app.perm.allocator();
    each = app.on(cEach);
    page = app.sel(cPage);
    light = app.sel(cQual) == 1;
    if (each) {
        if (!app.ask("{d} 枚の画像を、それぞれ元の画像と同じ場所に PDF で保存します。\nよろしいですか？", .{files.items.len})) return;
    } else out = app.saveFile(a, L("PDF の保存先"), L("PDF (*.pdf)\x00*.pdf\x00"), L("pdf"), ui.cat(a, &.{ ui.stem(files.items[0].path), L(".pdf") })) orelse return;
    app.status("PDF を作っています...", .{});
    app.start(&work, &done, 109);
}

const Pdf = struct {
    a: app.Alloc,
    o: std.ArrayList(u8) = .empty,
    at: std.ArrayList(usize) = .empty, // 各オブジェクトの位置
    kids: std.ArrayList(u8) = .empty,
    n: usize = 0,

    fn begin(p: *Pdf) !void {
        try p.o.appendSlice(p.a, "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n");
        try p.at.appendSlice(p.a, &.{ 0, 0 }); // 1: 目次, 2: ページの一覧 (最後に書く)
    }
    fn f(p: *Pdf, comptime t: []const u8, args: anytype) !void {
        const s = try std.fmt.allocPrint(p.a, t, args);
        defer p.a.free(s);
        try p.o.appendSlice(p.a, s);
    }
    fn obj(p: *Pdf) !usize {
        try p.at.append(p.a, p.o.items.len);
        try p.f("{d} 0 obj\n", .{p.at.items.len});
        return p.at.items.len;
    }
    /// 画像1枚 = 1ページ
    fn add(p: *Pdf, pw: usize, ph: usize, dict: []const u8, data: []const u8) !void {
        const im = try p.obj();
        try p.f("<</Type/XObject/Subtype/Image/Width {d}/Height {d}/BitsPerComponent 8{s}/Length {d}>>\nstream\n", .{ pw, ph, dict, data.len });
        try p.o.appendSlice(p.a, data);
        try p.o.appendSlice(p.a, "\nendstream\nendobj\n");
        const iw: f64 = @floatFromInt(pw);
        const ih: f64 = @floatFromInt(ph);
        var W: f64 = 595.28;
        var H: f64 = 841.89;
        if (iw > ih) std.mem.swap(f64, &W, &H);
        const mg: f64 = if (page == 0) 28.35 else 0; // 10mm
        if (page == 2) { // 150dpi とみなす。PDF の上限 (14400) は超えないように
            const k = @min(0.48, 14000 / @max(iw, ih));
            W = iw * k;
            H = ih * k;
        }
        const k = @min((W - mg * 2) / iw, (H - mg * 2) / ih);
        const s = try std.fmt.allocPrint(p.a, "q {d:.3} 0 0 {d:.3} {d:.3} {d:.3} cm /I Do Q", .{ iw * k, ih * k, (W - iw * k) / 2, (H - ih * k) / 2 });
        const c = try p.obj();
        try p.f("<</Length {d}>>\nstream\n{s}\nendstream\nendobj\n", .{ s.len, s });
        const g = try p.obj();
        try p.f("<</Type/Page/Parent 2 0 R/MediaBox[0 0 {d:.2} {d:.2}]/Resources<</XObject<</I {d} 0 R>>>>/Contents {d} 0 R>>\nendobj\n", .{ W, H, im, c });
        const kid = try std.fmt.allocPrint(p.a, "{d} 0 R ", .{g});
        try p.kids.appendSlice(p.a, kid);
        p.n += 1;
    }
    fn finish(p: *Pdf) ![]const u8 {
        p.at.items[1] = p.o.items.len;
        try p.f("2 0 obj\n<</Type/Pages/Count {d}/Kids[{s}]>>\nendobj\n", .{ p.n, p.kids.items });
        p.at.items[0] = p.o.items.len;
        try p.f("1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n", .{});
        const x = p.o.items.len;
        try p.f("xref\n0 {d}\n0000000000 65535 f\r\n", .{p.at.items.len + 1});
        for (p.at.items) |q| try p.f("{d:0>10} 00000 n\r\n", .{q});
        try p.f("trailer\n<</Size {d}/Root 1 0 R>>\nstartxref\n{d}\n%%EOF\n", .{ p.at.items.len + 1, x });
        return p.o.items;
    }
};

const Jpeg = struct { w: usize, h: usize, comps: u8 };
/// JPEG の大きさと色の種類を読む
fn jpeg(d: []const u8) ?Jpeg {
    if (d.len < 4 or d[0] != 0xFF or d[1] != 0xD8) return null;
    var i: usize = 2;
    while (i + 9 < d.len) {
        if (d[i] != 0xFF) return null;
        const m = d[i + 1];
        if (m == 0xFF) {
            i += 1;
            continue;
        }
        if (m == 0x01 or (m >= 0xD0 and m <= 0xD8)) {
            i += 2;
            continue;
        }
        if (m == 0xD9 or m == 0xDA) return null;
        const l = @as(usize, d[i + 2]) << 8 | d[i + 3];
        if (m >= 0xC0 and m <= 0xCF and m != 0xC4 and m != 0xC8 and m != 0xCC) {
            if (m > 0xC2 or d[i + 4] != 8) return null; // PDF で使えない特別な JPEG
            return .{ .h = @as(usize, d[i + 5]) << 8 | d[i + 6], .w = @as(usize, d[i + 7]) << 8 | d[i + 8], .comps = d[i + 9] };
        }
        i += 2 + l;
    }
    return null;
}

fn work() void {
    failed = false;
    nPages = 0;
    outSize = 0;
    app.setTotal(files.items.len);
    var m = app.A{};
    defer m.free();
    var pdf = Pdf{ .a = m.a() };
    pdf.begin() catch return fail();
    for (files.items) |*x| {
        if (app.stopped()) return;
        defer app.tick();
        x.bad = false;
        x.note = L("OK");
        var t = app.A{};
        defer t.free();
        if (each) {
            pdf = Pdf{ .a = t.a() };
            pdf.begin() catch return fail();
        }
        const before = pdf.n;
        put(t.a(), &pdf, x.path) catch |e| {
            x.bad = true;
            x.note = if (e == error.Load) L("開けない画像です") else L("メモリが足りません");
            if (each or pdf.n == before) continue;
        };
        if (pdf.n - before > 1) x.note = app.fmt(app.perm.allocator(), "OK（{d} ページ）", .{pdf.n - before});
        if (each) {
            const p = ui.uniquePath(t.a(), ui.dirName(x.path), ui.stem(x.path), L(".pdf"));
            const d = pdf.finish() catch return fail();
            ui.writeAll(t.a(), p, d) catch {
                x.bad = true;
                x.note = L("保存できませんでした");
                continue;
            };
            nPages += 1;
            outSize += d.len;
        }
    }
    if (each or pdf.n == 0) return;
    const d = pdf.finish() catch return fail();
    ui.writeAll(m.a(), out, d) catch return fail();
    nPages = pdf.n;
    outSize = d.len;
}
fn fail() void {
    failed = true;
}

fn put(a: app.Alloc, pdf: *Pdf, path: Str) !void {
    const im = gdip.Image.load(ui.z(a, path).ptr) orelse return error.Load;
    defer im.free();
    const n = im.pages();
    const isJ = app.hasExt(path, &.{ L(".jpg"), L(".jpeg") });
    // 向きが正しくて普通の JPEG なら、画質を落とさずそのまま入れる
    const d0 = if (isJ) ui.readAll(a, path) catch return error.Load else "";
    const o = gdip.orientation(d0);
    if (isJ and o == 1 and !(light and @max(im.width(), im.height()) > 2000)) {
        if (jpeg(d0)) |j| if (j.comps == 1 or j.comps == 3)
            return pdf.add(j.w, j.h, if (j.comps == 3) "/ColorSpace/DeviceRGB/Filter/DCTDecode" else "/ColorSpace/DeviceGray/Filter/DCTDecode", d0);
    }
    for (0..n) |i| {
        if (n > 1 and !im.page(@intCast(i))) return error.Load;
        im.upright(o);
        const cw = im.width();
        const ch = im.height();
        if (cw <= 0 or ch <= 0) return error.Load;
        var k: f64 = 1;
        if (light) k = @min(1, 2000.0 / @as(f64, @floatFromInt(@max(cw, ch))));
        const nw: i32 = @max(1, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(cw)) * k))));
        const nh: i32 = @max(1, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(ch)) * k))));
        const r = im.resized(nw, nh, true) orelse return error.OutOfMemory; // 透明な所は白に
        defer r.free();
        if (isJ) {
            // いったん JPEG にして読み直す
            var tb: [300]u16 = undefined;
            const tl = w.GetTempPathW(tb.len, &tb);
            const tmp = ui.cat(a, &.{ tb[0..tl], app.fmt(a, "xptool_{d}.jpg", .{w.GetCurrentProcessId()}) });
            defer _ = w.DeleteFileW(tmp.ptr);
            if (!r.save(tmp.ptr, .jpg, if (light) 82 else 95)) return error.OutOfMemory;
            const d = ui.readAll(a, tmp) catch return error.OutOfMemory;
            const j = jpeg(d) orelse return error.Load;
            try pdf.add(j.w, j.h, "/ColorSpace/DeviceRGB/Filter/DCTDecode", d);
            continue;
        }
        // 文字や図がにじまないように、JPEG にしないで入れる
        var bd = w.BitmapData{};
        if (w.GdipBitmapLockBits(r.h, &.{ 0, 0, nw, nh }, 1, @bitCast(gdip.RGB24), &bd) != 0) return error.OutOfMemory;
        defer _ = w.GdipBitmapUnlockBits(r.h, &bd);
        const W: usize = @intCast(nw);
        const H: usize = @intCast(nh);
        var t = app.A{};
        defer t.free();
        const b = t.a();
        const px = try b.alloc(u8, (W * 3 + 1) * H);
        var old = try b.alloc(u8, W * 3);
        var cur = try b.alloc(u8, W * 3);
        @memset(old, 0);
        for (0..H) |y| {
            const s: [*]const u8 = @ptrFromInt(@as(usize, @intCast(@as(isize, @bitCast(bd.scan0)) + @as(isize, bd.stride) * @as(isize, @intCast(y)))));
            for (0..W) |x| {
                cur[x * 3] = s[x * 3 + 2]; // BGR → RGB
                cur[x * 3 + 1] = s[x * 3 + 1];
                cur[x * 3 + 2] = s[x * 3];
            }
            const row = px[y * (W * 3 + 1) ..][0 .. W * 3 + 1];
            row[0] = 2; // 上の行との差にすると、よく縮む
            for (cur, old, row[1..]) |c, u, *q| q.* = c -% u;
            std.mem.swap([]u8, &old, &cur);
        }
        const z = try std.mem.concat(b, u8, &.{ "\x78\x01", try zip.deflate(b, px), &std.mem.toBytes(std.mem.nativeToBig(u32, adler(px))) });
        try pdf.add(W, H, try std.fmt.allocPrint(b, "/ColorSpace/DeviceRGB/Filter/FlateDecode/DecodeParms<</Predictor 15/Colors 3/Columns {d}>>", .{W}), z);
    }
}

fn adler(d: []const u8) u32 {
    var x: u32 = 1;
    var y: u32 = 0;
    var i: usize = 0;
    while (i < d.len) {
        const e = @min(d.len, i + 5552);
        for (d[i..e]) |c| {
            x += c;
            y += x;
        }
        x %= 65521;
        y %= 65521;
        i = e;
    }
    return y << 16 | x;
}

fn done() void {
    list.redraw();
    if (app.stopped()) return app.status("中止しました", .{});
    var m = app.A{};
    defer m.free();
    const a = m.a();
    if (failed) {
        app.status("できませんでした", .{});
        return app.err("PDF を保存できませんでした。\n\n同じ名前の PDF を開いているときは、閉じてからもう一度お試しください。\n画像がとても多いときは、「軽くする」にするか、何回かに分けてください。", .{});
    }
    var bad: usize = 0;
    for (files.items) |f| {
        if (f.bad) bad += 1;
    }
    app.status("{d} {s} ｜ {s}", .{ nPages, if (each) T("個の PDF") else T("ページ"), app.sizeText(a, outSize) });
    if (bad > 0) return app.warn("{d} 枚の画像は入れられませんでした。\n一覧の赤い行を確認してください。", .{bad});
    if (each) app.info("{d} 個の PDF を作りました。", .{nPages}) else app.info("{d} ページの PDF を作りました。（{s}）\n\n{s}", .{ nPages, app.sizeText(a, outSize), app.u8s(a, out) });
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.items.len) return L("");
    const f = files.items[r];
    return switch (c) {
        0 => app.fmt(a, "{d}", .{r + 1}),
        1 => ui.baseName(f.path),
        2 => app.u(a, app.sizeText(a, f.size)),
        3 => f.note,
        else => ui.dirName(f.path),
    };
}
fn color(r: usize) ?u32 {
    if (r >= files.items.len) return null;
    return if (files.items[r].bad) w.rgb(0xF8, 0xC8, 0xC8) else null;
}
