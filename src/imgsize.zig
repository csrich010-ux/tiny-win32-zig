// 画像まとめて縮小
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const gdip = @import("gdip.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const File = struct { path: Str, size: u64, new: u64 = 0, dim: [4]i32 = @splat(0), note: [:0]const u16 = L(""), bad: bool = false };
var files: std.ArrayList(File) = .empty;
var list = app.List{ .text = &cell, .color = &color };
var cMode: w.HANDLE = 0;
var eNum: w.HANDLE = 0;
var hUnit: w.HANDLE = 0;
var cFmt: w.HANDLE = 0;
var cQ: w.HANDLE = 0;
var mode: usize = 0;
var num: i32 = 1600;
var fmt: usize = 0;
var quality: u32 = 85;
var outDir: Str = L("");
const EXTS = [_]Str{ L(".jpg"), L(".jpeg"), L(".png"), L(".bmp"), L(".gif"), L(".tif"), L(".tiff") };

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    gdip.start();
    return app.run(.{
        .name = L("画像まとめて縮小"),
        .sub = L("～ メールに付けやすい大きさに、まとめて小さくします ～"),
        .width = 660,
        .height = 480,
        .resize = true,
        .menu = &.{.{ 101, L("画像を追加(&O)...") }},
        .help = L("1. 画像かフォルダを、この画面に落とします。\n2. 大きさを決めて「縮小する」を押します。\n3. 元の画像と同じ場所の「縮小」フォルダに保存されます。\n\n・元の画像は変わりません。\n・縦横の比はそのままです。もともと小さい画像は、大きくしません。\n・スマホで横向きになってしまう写真も、正しい向きに直します。\n・写真に入っている撮影場所（GPS）などの情報は消えます。\n　（大きさも形式も変わらない画像は、そのままコピーするので残ります）\n・使える形式: JPEG PNG BMP GIF TIFF（iPhone の HEIC は使えません）\n　何ページもある TIFF は、1ページ目だけになります。"),
        .about = app.about("画像まとめて縮小", "たくさんの写真や画像を、まとめて小さくするソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &add,
    });
}

fn build() void {
    app.group(L(" 大きさと形式 "), 8, 60, 644, 78, .wide);
    cMode = app.combo(&.{ L("長いほうの辺を"), L("横幅を"), L("元の大きさの") }, 0, 20, 80, 120, 110, .lt);
    eNum = app.edit(146, 80, 56, 111, w.ES_NUMBER | w.ES_RIGHT, .lt);
    ui.setText(eNum, L("1600"));
    hUnit = app.label(L("ドットまでにする"), 208, 84, 110, .lt);
    _ = app.note(L("目安: メール 1280 ／ 書類 1600 ／ 印刷 2400"), 330, 85, 300, 16, .lt);
    _ = app.label(L("形式："), 20, 112, 44, .lt);
    cFmt = app.combo(&.{ L("元と同じ"), L("JPEG（写真向き）"), L("PNG（文字・図向き）") }, 0, 66, 108, 140, 112, .lt);
    _ = app.label(L("JPEG の画質："), 216, 112, 80, .lt);
    cQ = app.combo(&.{ L("軽い"), L("ふつう"), L("きれい") }, 1, 298, 108, 80, 113, .lt);
    list.create(&.{ .{ L("画像"), 190 }, .{ L("元の大きさ"), 160 }, .{ L("縮小後"), 160 }, .{ L("結果"), 110 } }, 8, 146, 644, 266, 200, .full);
    _ = app.bigButton(L("縮小する(&A)"), 8, 420, 120, 32, 102, .lb);
    _ = app.button(L("追加(&O)..."), 134, 420, 76, 32, 101, .lb);
    _ = app.button(L("空にする"), 214, 420, 66, 32, 103, .lb);
    _ = app.button(L("保存先を開く"), 284, 420, 90, 32, 104, .lb);
    app.progress(384, 427, 176, .wideb);
    _ = app.button(L("中止"), 570, 420, 82, 32, 109, .rb);
    app.status("画像かフォルダをここに落としてください", .{});
}

fn command(id: usize, code: usize) void {
    var m = app.A{};
    defer m.free();
    switch (id) {
        101 => add(app.openFiles(m.a(), L("縮小する画像を選んでください"), L("画像\x00*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff\x00"), true)),
        102 => go(),
        103 => {
            files.clearRetainingCapacity();
            list.setCount(0);
        },
        104 => if (outDir.len > 0) app.openFolder(outDir) else app.warn("まだ何も保存していません。", .{}),
        109 => app.stop(),
        110 => if (code == w.CBN_SELCHANGE) {
            const p = app.sel(cMode) == 2;
            ui.setText(hUnit, if (p) L("％にする") else L("ドットまでにする"));
            ui.setText(eNum, if (p) L("50") else L("1600"));
        },
        else => {},
    }
}

fn add(p: []Str) void {
    const a = app.perm.allocator();
    next: for (app.gather(a, p, &EXTS)) |x| {
        if (ui.eqlIgnoreCase(ui.baseName(ui.dirName(x)), L("縮小"))) continue; // 前に作ったもの
        for (files.items) |f| if (ui.eqlIgnoreCase(f.path, x)) continue :next;
        const s = app.statOf(a, x) orelse continue;
        files.append(app.gpa, .{ .path = a.dupe(u16, x) catch continue, .size = s.size }) catch {};
    }
    list.setCount(files.items.len);
    app.status("{d} 枚の画像", .{files.items.len});
}

fn go() void {
    if (files.items.len == 0) return app.warn("縮小する画像を追加してください。", .{});
    mode = app.sel(cMode);
    const n = app.getInt(eNum) orelse 0;
    if (mode == 2 and (n < 1 or n > 100)) return app.warn("％は 1～100 で入力してください。", .{});
    if (mode != 2 and (n < 16 or n > 20000)) return app.warn("大きさは 16～20000 で入力してください。", .{});
    num = @intCast(n);
    fmt = app.sel(cFmt);
    quality = ([_]u32{ 70, 85, 95 })[app.sel(cQ)];
    app.status("縮小しています...", .{});
    app.start(&work, &done, 109);
}

fn work() void {
    app.setTotal(files.items.len);
    for (files.items) |*f| {
        if (app.stopped()) return;
        defer app.tick();
        var m = app.A{};
        defer m.free();
        f.new = 0;
        f.bad = false;
        one(m.a(), f) catch |e| {
            f.bad = true;
            f.note = if (e == error.Load) L("開けない画像です") else L("保存できませんでした");
        };
    }
}

fn one(a: app.Alloc, f: *File) !void {
    const im = gdip.Image.load(ui.z(a, f.path).ptr) orelse return error.Load;
    defer im.free();
    const dir0 = gdip.orientation(ui.readAll(a, f.path) catch return error.Load);
    const turned = dir0 > 1;
    im.upright(dir0);
    const many = im.pages() > 1 and !ui.eqlIgnoreCase(ui.ext(f.path), L(".gif"));
    const cw = im.width();
    const ch = im.height();
    if (cw <= 0 or ch <= 0) return error.Load;
    const base: f64 = @floatFromInt(if (mode == 1) cw else @max(cw, ch));
    const k = @min(1.0, if (mode == 2) @as(f64, @floatFromInt(num)) / 100 else @as(f64, @floatFromInt(num)) / base);
    const nw = @max(1, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(cw)) * k))));
    const nh = @max(1, @as(i32, @intFromFloat(@round(@as(f64, @floatFromInt(ch)) * k))));
    f.dim = .{ cw, ch, nw, nh };
    const e = ui.ext(f.path);
    const isJ = app.hasExt(f.path, &.{ L(".jpg"), L(".jpeg") });
    const isB = ui.eqlIgnoreCase(e, L(".bmp"));
    const isP = ui.eqlIgnoreCase(e, L(".png"));
    const kind: gdip.Kind = switch (fmt) {
        1 => .jpg,
        2 => .png,
        else => if (isJ) .jpg else if (isB) .bmp else .png,
    };
    const dir = app.join(a, ui.dirName(f.path), L("縮小"));
    if (!app.mkdirs(a, dir)) return error.Save;
    const same = (kind == .jpg and isJ) or (kind == .bmp and isB) or (kind == .png and isP);
    const out = ui.uniquePath(a, dir, ui.stem(f.path), if (same) e else switch (kind) {
        .jpg => L(".jpg"),
        .bmp => L(".bmp"),
        .png => L(".png"),
    });
    if (same and nw == cw and !turned) {
        // 何も変わらないなら、画質が落ちないようにそのままコピー
        if (w.CopyFileW(ui.z(a, f.path).ptr, ui.z(a, out).ptr, 1) == 0) return error.Save;
        f.note = L("そのままコピー");
    } else {
        const r = im.resized(nw, nh, kind != .png) orelse return error.Save;
        defer r.free();
        if (!r.save(ui.z(a, out).ptr, kind, quality)) {
            _ = w.DeleteFileW(ui.z(a, out).ptr);
            return error.Save;
        }
        f.note = if (many) L("1ページ目だけ") else L("OK");
    }
    f.new = if (app.statOf(a, out)) |s| s.size else 0;
    outDir = app.perm.allocator().dupe(u16, dir) catch outDir;
}

fn done() void {
    list.redraw();
    var n: usize = 0;
    var bad: usize = 0;
    var x: u64 = 0;
    var y: u64 = 0;
    for (files.items) |f| {
        if (f.bad) bad += 1 else if (f.new > 0) {
            n += 1;
            x += f.size;
            y += f.new;
        }
    }
    var m = app.A{};
    defer m.free();
    const a = m.a();
    app.status("{d} 枚 ｜ {s} → {s}", .{ n, app.sizeText(a, x), app.sizeText(a, y) });
    if (app.stopped()) return app.warn("中止しました。{d} 枚まで終わっています。", .{n});
    if (bad > 0) return app.warn("{d} 枚を縮小しましたが、{d} 枚できませんでした。\n一覧の赤い行を確認してください。", .{ n, bad });
    app.info("{d} 枚を縮小しました。\n\n{s} → {s}\n「縮小」フォルダに保存してあります。", .{ n, app.sizeText(a, x), app.sizeText(a, y) });
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.items.len) return L("");
    const f = files.items[r];
    return switch (c) {
        0 => ui.baseName(f.path),
        1 => if (f.dim[0] > 0) app.fmt(a, "{d}×{d}  {s}", .{ @as(u32, @intCast(f.dim[0])), @as(u32, @intCast(f.dim[1])), app.sizeText(a, f.size) }) else app.u(a, app.sizeText(a, f.size)),
        2 => if (f.new > 0) app.fmt(a, "{d}×{d}  {s}", .{ @as(u32, @intCast(f.dim[2])), @as(u32, @intCast(f.dim[3])), app.sizeText(a, f.new) }) else L(""),
        else => f.note,
    };
}
fn color(r: usize) ?u32 {
    if (r >= files.items.len) return null;
    return if (files.items[r].bad) w.rgb(0xF8, 0xC8, 0xC8) else null;
}
