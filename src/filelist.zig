// ファイル一覧作成
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const xl = @import("xlsxw.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

var eDir: w.HANDLE = 0;
var cSub: w.HANDLE = 0;
var cHide: w.HANDLE = 0;
var eExt: w.HANDLE = 0;
var files: []app.File = &.{};
var mem = std.heap.ArenaAllocator.init(app.gpa);
var root: Str = L("");
var denied: usize = 0;
var list = app.List{ .text = &cell, .head = &sortBy, .dbl = &openRow };
var sub = true;
var hide = false;
var exts: []Str = &.{};

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("ファイル一覧作成"),
        .sub = L("～ フォルダの中身を Excel の表にします ～"),
        .width = 720,
        .height = 520,
        .resize = true,
        .menu = &.{ .{ 101, L("フォルダを選ぶ(&O)...") }, .{ 103, L("Excel に保存(&S)...") }, .{ 104, L("CSV に保存(&V)...") } },
        .help = L("1. 一覧にしたいフォルダを、この画面に落とします。（「参照...」でも選べます）\n2. 「Excel に保存」か「CSV に保存」を押します。\n\n・「種類」に pdf xlsx のように書くと、その拡張子だけになります。\n・見出しを押すと並べ替えできます。保存される順番も同じになります。\n・行をダブルクリックすると、そのファイルのフォルダを開きます。\n・「コピー」で、表のまま Excel に貼り付けられます。\n・ファイルの中身は読みません。名前と大きさと日付だけです。"),
        .about = app.about("ファイル一覧作成", "フォルダの中のファイルを一覧表にするソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &drop,
    });
}

fn build() void {
    app.group(L(" 一覧にするフォルダ "), 8, 60, 704, 78, .wide);
    eDir = app.edit(20, 80, 582, 110, 0, .wide);
    _ = app.button(L("参照(&O)..."), 610, 79, 90, 24, 101, .rt);
    cSub = app.check(L("中のフォルダも全部"), 20, 111, 130, 111, true, .lt);
    cHide = app.check(L("隠しファイルも"), 160, 111, 110, 112, false, .lt);
    _ = app.label(L("種類（空なら全部）："), 286, 112, 116, .lt);
    eExt = app.edit(404, 108, 198, 113, 0, .wide);
    _ = app.button(L("一覧にする(&R)"), 610, 107, 90, 24, 102, .rt);
    list.create(&.{ .{ L("ファイル名"), 220 }, .{ L("フォルダ"), 200 }, .{ L("種類"), 50 }, .{ L("大きさ"), 80 }, .{ L("更新日時"), 120 } }, 8, 146, 704, 304, 200, .full);
    _ = app.bigButton(L("Excel に保存(&S)..."), 8, 458, 150, 32, 103, .lb);
    _ = app.button(L("CSV に保存(&V)..."), 164, 458, 120, 32, 104, .lb);
    _ = app.button(L("コピー(&C)"), 290, 458, 80, 32, 105, .lb);
    app.progress(380, 465, 240, .wideb);
    _ = app.button(L("中止"), 630, 458, 82, 32, 109, .rb);
    app.status("フォルダをここに落としてください", .{});
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    switch (id) {
        101 => if (app.pickFolder(a, L("一覧にするフォルダを選んでください"), app.getText(a, eDir))) |p| open(p),
        102, 1 => open(ui.trimQuotes(app.getText(a, eDir))),
        103 => save(true),
        104 => save(false),
        105 => copy(),
        109 => app.stop(),
        else => {},
    }
}

fn drop(p: []Str) void {
    var m = app.A{};
    defer m.free();
    open(if (ui.isDir(m.a(), p[0])) p[0] else ui.dirName(p[0]));
}

fn open(p: Str) void {
    if (p.len == 0) return app.warn("フォルダを選んでください。", .{});
    const pa = app.perm.allocator();
    if (!ui.isDir(pa, p)) return app.err("フォルダが見つかりません。\n\n{s}", .{app.u8s(pa, p)});
    root = std.mem.trimEnd(u16, pa.dupe(u16, p) catch return, L("\\"));
    ui.setText(eDir, ui.cat(pa, &.{p}));
    sub = app.on(cSub);
    hide = app.on(cHide);
    var l: std.ArrayList(Str) = .empty;
    var it = std.mem.tokenizeAny(u8, app.getText8(pa, eExt), " ,;.*、　");
    while (it.next()) |x| l.append(pa, app.fmt(pa, ".{s}", .{x})) catch {};
    exts = l.items;
    files = &.{};
    list.setCount(0);
    _ = mem.reset(.free_all);
    app.status("調べています...", .{});
    app.start(&work, &done, 109);
}

fn work() void {
    const a = mem.allocator();
    var l: std.ArrayList(app.File) = .empty;
    denied = 0;
    app.walk(a, root, sub, &l, &denied);
    var n: usize = 0;
    for (l.items) |f| {
        if (!hide and f.attr & (w.FA_HIDDEN | w.FA_SYSTEM) != 0) continue;
        if (!app.hasExt(f.path, exts)) continue;
        l.items[n] = f;
        n += 1;
    }
    files = l.items[0..n];
    std.mem.sort(app.File, files, {}, struct {
        fn f(_: void, x: app.File, y: app.File) bool {
            return app.natural(x.path, y.path);
        }
    }.f);
}

fn done() void {
    if (app.stopped()) files = &.{};
    list.setCount(files.len);
    var t: u64 = 0;
    for (files) |f| t += f.size;
    var m = app.A{};
    defer m.free();
    if (denied > 0) app.status("{s} 個のファイル ｜ 合計 {s} ｜ 開けないフォルダが {d} 個ありました", .{ app.comma(m.a(), files.len), app.sizeText(m.a(), t), denied }) else app.status("{s} 個のファイル ｜ 合計 {s}", .{ app.comma(m.a(), files.len), app.sizeText(m.a(), t) });
}

fn rel(p: Str) Str {
    const d = ui.dirName(p);
    if (d.len <= root.len) return L("\\");
    return d[root.len..];
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.len) return L("");
    const f = files[r];
    return switch (c) {
        0 => ui.baseName(f.path),
        1 => rel(f.path),
        2 => if (ui.ext(f.path).len > 1) ui.ext(f.path)[1..] else L(""),
        3 => app.u(a, app.sizeText(a, f.size)),
        else => app.u(a, app.timeText(a, f.mtime)),
    };
}

var col: usize = 99;
var desc = false;
fn sortBy(c: usize) void {
    desc = if (col == c) !desc else false;
    col = c;
    std.mem.sort(app.File, files, {}, struct {
        fn f(_: void, p: app.File, q: app.File) bool {
            const x = if (desc) q else p;
            const y = if (desc) p else q;
            return switch (col) {
                0 => app.natural(ui.baseName(x.path), ui.baseName(y.path)),
                2 => app.natural(ui.ext(x.path), ui.ext(y.path)),
                3 => x.size < y.size,
                4 => x.mtime < y.mtime,
                else => app.natural(x.path, y.path),
            };
        }
    }.f);
    list.redraw();
}

fn openRow(r: usize) void {
    if (r < files.len) app.openFolder(ui.dirName(files[r].path));
}

const HEAD = [_][]const u8{ T("ファイル名"), T("フォルダ"), T("種類"), T("大きさ（バイト）"), T("更新日時"), T("場所（フルパス）") };

fn save(excel: bool) void {
    if (files.len == 0) return app.warn("先にフォルダを選んで、一覧を作ってください。", .{});
    if (excel and files.len > 1048575) return app.warn("Excel の行数の上限を超えています。CSV で保存してください。", .{});
    var m = app.A{};
    defer m.free();
    const a = m.a();
    const name = ui.cat(a, &.{ ui.baseName(root), L("_ファイル一覧"), if (excel) L(".xlsx") else L(".csv") });
    for (name) |*c| if (c.* == ':') {
        c.* = '_';
    };
    const p = (if (excel) app.saveFile(a, L("保存先を指定"), L("Excel ブック (*.xlsx)\x00*.xlsx\x00"), L("xlsx"), name) else app.saveFile(a, L("保存先を指定"), L("CSV (*.csv)\x00*.csv\x00"), L("csv"), name)) orelse return;
    const data = make(a, excel) catch return app.err("メモリが足りません。", .{});
    ui.writeAll(a, p, data) catch return app.err("保存できませんでした。\nExcel で開いているときは、閉じてからもう一度お試しください。", .{});
    app.info("{s} 個のファイルの一覧を保存しました。\n\n{s}", .{ app.comma(a, files.len), app.u8s(a, p) });
}

fn make(a: app.Alloc, excel: bool) ![]const u8 {
    if (excel) {
        var s = xl.Sheet{ .a = a };
        var h: [6]xl.Val = undefined;
        for (HEAD, &h) |t, *x| x.* = .{ .text = t };
        try s.add(&h);
        for (files) |f| {
            var l: u64 = 0;
            _ = w.FileTimeToLocalFileTime(&f.mtime, &l);
            const sec = @as(f64, @floatFromInt(l / 10000000));
            try s.add(&.{
                .{ .text = app.u8s(a, ui.baseName(f.path)) },
                .{ .text = app.u8s(a, rel(f.path)) },
                .{ .text = ext8(a, f.path) },
                .{ .num = try std.fmt.allocPrint(a, "{d}", .{f.size}) },
                .{ .datetime = sec / 86400.0 - 109205.0 }, // 1601年 → 1899年
                .{ .text = app.u8s(a, f.path) },
            });
        }
        return s.finish(T("ファイル一覧"));
    }
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "\xEF\xBB\xBF");
    try xl.csvRow(a, &o, &HEAD);
    for (files) |f| try xl.csvRow(a, &o, &.{ app.u8s(a, ui.baseName(f.path)), app.u8s(a, rel(f.path)), ext8(a, f.path), try std.fmt.allocPrint(a, "{d}", .{f.size}), app.timeText(a, f.mtime), app.u8s(a, f.path) });
    return o.items;
}

fn ext8(a: app.Alloc, p: Str) []const u8 {
    const e = ui.ext(p);
    return if (e.len > 1) app.u8s(a, e[1..]) else "";
}

fn copy() void {
    if (files.len == 0) return app.warn("先にフォルダを選んで、一覧を作ってください。", .{});
    var m = app.A{};
    defer m.free();
    const a = m.a();
    var o: std.ArrayList(u16) = .empty;
    o.appendSlice(a, L("ファイル名\tフォルダ\t種類\t大きさ\t更新日時\r\n")) catch return;
    for (0..files.len) |r| for (0..5) |c| {
        o.appendSlice(a, if (c == 3) app.fmt(a, "{d}", .{files[r].size}) else cell(a, r, c)) catch return;
        o.appendSlice(a, if (c == 4) L("\r\n") else L("\t")) catch return;
    };
    if (app.copyText(o.items)) app.status("{d} 行をコピーしました。Excel に貼り付けられます。", .{files.len}) else app.err("コピーできませんでした。", .{});
}
