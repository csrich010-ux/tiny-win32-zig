// QRコード作成
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const gdip = @import("gdip.zig");
const Qr = @import("qrcode.zig").Qr;
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

var eText: w.HANDLE = 0;
var cEcc: w.HANDLE = 0;
var cSize: w.HANDLE = 0;
var cLines: w.HANDLE = 0;
var qr = Qr{};
var state: enum { empty, ok, long } = .empty;
var built = false;
const BOX = 236;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    gdip.start();
    return app.run(.{
        .name = L("QRコード作成"),
        .sub = L("～ 文字を入れるだけで、すぐ QR コードになります ～"),
        .width = 620,
        .height = 392,
        .menu = &.{ .{ 104, L("Wi-Fi の QR コードを作る(&W)...") }, .{ 102, L("画像で保存(&S)...") } },
        .help = L("1. 左の欄に URL や文字を入力すると、右に QR コードが出ます。\n2. 「画像で保存」か「コピー」を押します。Word や Excel にそのまま貼れます。\n\n■ 1行ごとに1個ずつ\n　URL などを1行に1つずつ書いて、チェックを入れて「画像で保存」を押すと、\n　行の数だけ画像ができます。（連番が付きます）\n\n■ 汚れに強くする\n　「強い」ほど、少し汚れても読めますが、模様が細かくなります。\n\n・ネットにはつなぎません。入力した文字がどこかに送られることはありません。\n・期限はありません。ずっと使えます。\n・印刷する前に、必ずスマホで読めるか試してください。\n\n「QRコード」は株式会社デンソーウェーブの登録商標です。"),
        .about = app.about("QRコード作成", "QR コードの画像を作るソフトです。"),
        .build = &build,
        .command = &command,
        .paint = &paint,
    });
}

fn build() void {
    app.group(L(" QR コードにする文字 "), 8, 60, 356, 176, .lt);
    eText = app.memo(20, 80, 332, 120, 110, 0, .lt);
    _ = app.button(L("Wi-Fi 用(&W)..."), 20, 205, 90, 24, 104, .lt);
    cLines = app.check(L("1行ごとに1個ずつ作る（保存のとき）"), 122, 208, 220, 111, false, .lt);
    app.group(L(" 設定 "), 8, 242, 356, 76, .lt);
    _ = app.label(L("汚れに強くする："), 20, 266, 96, .lt);
    cEcc = app.combo(&.{ L("弱い（小さい模様）"), L("ふつう"), L("強い"), L("とても強い") }, 1, 118, 262, 150, 112, .lt);
    _ = app.label(L("画像の大きさ："), 20, 292, 96, .lt);
    cSize = app.combo(&.{ L("小（画面・メール用）"), L("中（書類用）"), L("大（ポスター用）") }, 1, 118, 288, 150, 113, .lt);
    app.group(L(" できあがり "), 372, 60, 240, 258, .lt);
    _ = app.bigButton(L("画像で保存(&S)..."), 8, 328, 140, 34, 102, .lt);
    _ = app.button(L("コピー(&C)"), 154, 328, 100, 34, 103, .lt);
    built = true;
    make();
}

fn text(a: app.Alloc) []const u8 {
    // 入力欄の改行 (CR+LF) は LF だけにする
    const t = app.getText8(a, eText);
    var o: std.ArrayList(u8) = .empty;
    for (t) |c| if (c != '\r') o.append(a, c) catch {};
    return std.mem.trimEnd(u8, o.items, "\n");
}

fn make() void {
    var m = app.A{};
    defer m.free();
    const t = text(m.a());
    state = if (t.len == 0) .empty else if (qr.make(m.a(), t, @fromBackingInt(@intCast(app.sel(cEcc)))) catch false) .ok else .long;
    const r = w.RECT{ .left = ui.s(376), .top = ui.s(76), .right = ui.s(608), .bottom = ui.s(314) };
    _ = w.InvalidateRect(app.hwnd, &r, 0);
    switch (state) {
        .empty => app.status("文字を入力してください", .{}),
        .long => app.status("文字が長すぎて、QR コードに入りません", .{}),
        .ok => app.status("バージョン {d}（{d} × {d} マス） ｜ {d} バイト", .{ qr.ver, qr.n, qr.n, t.len }),
    }
}

fn paint(dc: w.HANDLE) void {
    if (!built) return;
    var r = w.RECT{ .left = ui.s(378), .top = ui.s(78), .right = ui.s(606), .bottom = ui.s(310) };
    const wb = w.CreateSolidBrush(w.rgb(255, 255, 255));
    defer _ = w.DeleteObject(wb);
    _ = w.FillRect(dc, &r, wb);
    _ = w.DrawEdge(dc, &r, w.EDGE_SUNKEN, w.BF_RECT);
    if (state != .ok) return;
    const side = @min(r.right - r.left, r.bottom - r.top) - ui.s(8);
    const n: i32 = @intCast(qr.n + 8);
    const px = @max(1, @divTrunc(side, n));
    const x0 = @divTrunc(r.left + r.right - px * n, 2) + px * 4;
    const y0 = @divTrunc(r.top + r.bottom - px * n, 2) + px * 4;
    const bb = w.CreateSolidBrush(0);
    defer _ = w.DeleteObject(bb);
    for (0..qr.n) |y| for (0..qr.n) |x| if (qr.dark(x, y)) {
        const l = x0 + @as(i32, @intCast(x)) * px;
        const t = y0 + @as(i32, @intCast(y)) * px;
        const c = w.RECT{ .left = l, .top = t, .right = l + px, .bottom = t + px };
        _ = w.FillRect(dc, &c, bb);
    };
}

const Pic = struct { side: usize, stride: usize, px: []u8 };
/// 24bit の絵にする (上から順、まわりに4マスの余白つき)
fn pic(a: app.Alloc) !Pic {
    const k: usize = ([_]usize{ 4, 10, 30 })[app.sel(cSize)];
    const side = (qr.n + 8) * k;
    const st = (side * 3 + 3) & ~@as(usize, 3);
    const p = try a.alloc(u8, st * side);
    @memset(p, 255);
    for (0..qr.n) |y| for (0..qr.n) |x| if (qr.dark(x, y)) for (0..k) |i| {
        const o = ((y + 4) * k + i) * st + (x + 4) * k * 3;
        @memset(p[o .. o + k * 3], 0);
    };
    return .{ .side = side, .stride = st, .px = p };
}

fn write(a: app.Alloc, path: Str) bool {
    const p = pic(a) catch return false;
    var h: usize = 0;
    if (w.GdipCreateBitmapFromScan0(@intCast(p.side), @intCast(p.side), @intCast(p.stride), gdip.RGB24, p.px.ptr, &h) != 0) return false;
    const im = gdip.Image{ .h = h };
    defer im.free();
    _ = w.GdipBitmapSetResolution(h, 300, 300);
    return im.save(ui.z(a, path).ptr, if (ui.eqlIgnoreCase(ui.ext(path), L(".bmp"))) .bmp else .png, 0);
}

fn command(id: usize, code: usize) void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    switch (id) {
        110 => if (code == w.EN_CHANGE) make(),
        112 => if (code == w.CBN_SELCHANGE) make(),
        102 => save(a),
        103 => {
            if (state != .ok) return app.warn("QR コードにする文字を入力してください。", .{});
            if (copy(a)) app.status("コピーしました。Word や Excel に貼り付けられます。", .{}) else app.err("コピーできませんでした。", .{});
        },
        104 => {
            var f = [_]app.Field{ .{ .label = L("名前（SSID）：") }, .{ .label = L("パスワード：") } };
            if (!app.form(a, L("Wi-Fi の QR コード"), &f)) return;
            const n = app.u8s(a, f[0].text);
            const p = app.u8s(a, f[1].text);
            if (n.len == 0) return;
            if (p.len == 0) app.setText(eText, "WIFI:T:nopass;S:{s};;", .{esc(a, n)}) else app.setText(eText, "WIFI:T:WPA;S:{s};P:{s};;", .{ esc(a, n), esc(a, p) });
        },
        else => {},
    }
}

fn esc(a: app.Alloc, t: []const u8) []const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (t) |c| {
        if (std.mem.indexOfScalar(u8, "\\;,\":", c) != null) o.append(a, '\\') catch {};
        o.append(a, c) catch {};
    }
    return o.items;
}

fn save(a: app.Alloc) void {
    const many = app.on(cLines);
    if (state == .empty or (state == .long and !many)) return app.warn("QR コードにする文字を入力してください。\n（長すぎる場合は短くしてください）", .{});
    const p = app.saveFile(a, L("QR コードの保存先"), L("PNG 画像 (*.png)\x00*.png\x00ビットマップ (*.bmp)\x00*.bmp\x00"), L("png"), L("QRコード.png")) orelse return;
    if (!many) {
        if (!write(a, p)) return app.err("保存できませんでした。", .{});
        return app.info("保存しました。\n印刷する前に、スマホで読めるか試してください。\n\n{s}", .{app.u8s(a, p)});
    }
    const base = p[0 .. p.len - ui.ext(p).len];
    var it = std.mem.tokenizeScalar(u8, text(a), '\n');
    var n: usize = 0;
    var bad: usize = 0;
    while (it.next()) |x| {
        const l = std.mem.trim(u8, x, " \t");
        if (l.len == 0) continue;
        var one = app.A{};
        defer one.free();
        n += 1;
        const ok = qr.make(one.a(), l, @fromBackingInt(@intCast(app.sel(cEcc)))) catch false;
        const f = ui.uniquePath(one.a(), ui.dirName(base), app.fmt(one.a(), "{s}_{d:0>3}", .{ app.u8s(one.a(), ui.baseName(base)), n }), ui.ext(p));
        if (!ok or !write(one.a(), f)) bad += 1;
    }
    make();
    if (bad > 0) return app.warn("{d} 個のうち {d} 個は作れませんでした。\n（文字が長すぎるか、書き込めない場所です）", .{ n, bad });
    app.info("{d} 個の QR コードを保存しました。", .{n});
}

fn copy(a: app.Alloc) bool {
    const p = pic(a) catch return false;
    const h = w.GlobalAlloc(w.GMEM_MOVEABLE, 40 + p.px.len);
    if (h == 0) return false;
    const d = w.GlobalLock(h) orelse return false;
    const bi = w.BITMAPINFOHEADER{ .biWidth = @intCast(p.side), .biHeight = @intCast(p.side), .biBitCount = 24, .biSizeImage = @intCast(p.px.len) };
    @memcpy(d[0..40], std.mem.asBytes(&bi));
    for (0..p.side) |y| @memcpy(d[40 + y * p.stride ..][0..p.stride], p.px[(p.side - 1 - y) * p.stride ..][0..p.stride]); // 下から順
    _ = w.GlobalUnlock(h);
    if (w.OpenClipboard(app.hwnd) == 0) {
        _ = w.GlobalFree(h);
        return false;
    }
    defer _ = w.CloseClipboard();
    _ = w.EmptyClipboard();
    if (w.SetClipboardData(w.CF_DIB, h) != 0) return true;
    _ = w.GlobalFree(h);
    return false;
}
