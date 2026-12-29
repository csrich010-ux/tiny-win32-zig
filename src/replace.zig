// 文字まとめて置き換え
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const enc = @import("enc.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const File = struct { path: Str, hits: usize = 0, note: []const u8 = "", bad: bool = false, done: bool = false };
var files: std.ArrayList(File) = .empty;
var list = app.List{ .text = &cell, .color = &color };
var eExt: w.HANDLE = 0;
var eFind: w.HANDLE = 0;
var eRep: w.HANDLE = 0;
var cCase: w.HANDLE = 0;
var cBak: w.HANDLE = 0;
var find: []const u8 = "";
var rep: []const u8 = "";
var noCase = false;
var bak = true;
var apply = false;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("文字まとめて置き換え"),
        .sub = L("～ たくさんの文書の同じ言葉を一度に直します ～"),
        .width = 660,
        .height = 540,
        .resize = true,
        .menu = &.{.{ 101, L("ファイルを追加(&O)...") }},
        .help = L("1. 直したいファイルかフォルダを、この画面に落とします。\n2. 「さがす文字」と「置き換え後」を入力します。改行も入れられます。\n3. 「何か所あるか調べる」で確かめてから、「置き換える」を押します。\n\n・使えるのは文字だけのファイルです（.txt .csv .html .xml .ini など）。\n　Word や Excel のファイルは対象外です。\n・文字コード（シフトJIS、UTF-8 など）は、元のファイルと同じまま保存します。\n・直す前のファイルは「名前.bak」に残します。\n・その文字コードで書けない文字があるときは、そのファイルは変えません。"),
        .about = app.about("文字まとめて置き換え", "たくさんのテキストファイルの言葉を、一度に置き換えるソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &add,
    });
}

fn build() void {
    app.group(L(" 置き換え方 "), 8, 60, 644, 136, .wide);
    _ = app.label(L("さがす文字："), 20, 80, 80, .lt);
    eFind = app.memo(104, 78, 536, 38, 110, 0, .wide);
    _ = app.label(L("置き換え後："), 20, 122, 80, .lt);
    eRep = app.memo(104, 120, 536, 38, 111, 0, .wide);
    cCase = app.check(L("大文字と小文字を区別しない"), 104, 168, 180, 112, false, .lt);
    cBak = app.check(L("直す前のファイルを .bak に残す"), 296, 168, 200, 113, true, .lt);
    _ = app.label(L("フォルダを落としたとき集める種類："), 12, 208, 200, .lt);
    eExt = app.edit(214, 204, 300, 114, 0, .wide);
    ui.setText(eExt, L("txt csv tsv html htm css js xml json ini md log bat"));
    list.create(&.{ .{ L("ファイル"), 220 }, .{ L("見つかった数"), 84 }, .{ L("文字コードなど"), 150 }, .{ L("フォルダ"), 220 } }, 8, 234, 644, 238, 200, .full);
    _ = app.bigButton(L("置き換える(&A)"), 8, 480, 130, 32, 102, .lb);
    _ = app.button(L("何か所あるか調べる(&T)"), 144, 480, 140, 32, 103, .lb);
    _ = app.button(L("追加(&O)..."), 290, 480, 74, 32, 101, .lb);
    _ = app.button(L("空にする"), 368, 480, 64, 32, 108, .lb);
    app.progress(440, 487, 120, .wideb);
    _ = app.button(L("中止"), 570, 480, 82, 32, 109, .rb);
    app.status("直したいファイルかフォルダをここに落としてください", .{});
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    switch (id) {
        101 => add(app.openFiles(m.a(), L("直すファイルを選んでください"), L("すべてのファイル (*.*)\x00*.*\x00"), true)),
        102 => go(true),
        103 => go(false),
        108 => {
            files.clearRetainingCapacity();
            list.setCount(0);
        },
        109 => app.stop(),
        else => {},
    }
}

fn add(p: []Str) void {
    const a = app.perm.allocator();
    var ex: std.ArrayList(Str) = .empty;
    var it = std.mem.tokenizeAny(u8, app.getText8(a, eExt), " ,;.*、　");
    while (it.next()) |x| ex.append(a, app.fmt(a, ".{s}", .{x})) catch {};
    for (p) |x| {
        const l = if (ui.isDir(a, x)) app.gather(a, &.{x}, ex.items) else a.dupe(Str, &.{x}) catch return;
        next: for (l) |y| {
            for (files.items) |f| if (ui.eqlIgnoreCase(f.path, y)) continue :next;
            files.append(app.gpa, .{ .path = a.dupe(u16, y) catch continue }) catch {};
        }
    }
    list.setCount(files.items.len);
    app.status("{d} 個のファイル", .{files.items.len});
}

fn go(ap: bool) void {
    const a = app.perm.allocator();
    if (files.items.len == 0) return app.warn("直すファイルを追加してください。", .{});
    find = app.getText8(a, eFind); // 入力欄の改行は CR+LF
    rep = app.getText8(a, eRep);
    if (find.len == 0) return app.warn("さがす文字を入力してください。", .{});
    noCase = app.on(cCase);
    bak = app.on(cBak);
    if (ap and !app.ask("{d} 個のファイルを調べて、置き換えて保存します。\nよろしいですか？{s}", .{ files.items.len, if (bak) "" else T("\n\n※ .bak を残さないので、元には戻せません。") })) return;
    apply = ap;
    app.status("{s}", .{if (ap) T("置き換えています...") else T("調べています...")});
    app.start(&work, &done, 109);
}

fn lf(a: app.Alloc, t: []const u8) []const u8 { // CR+LF → LF
    var o: std.ArrayList(u8) = .empty;
    for (t, 0..) |c, i| {
        if (c == '\r' and i + 1 < t.len and t[i + 1] == '\n') continue;
        o.append(a, c) catch {};
    }
    return o.items;
}

fn eq(x: []const u8, y: []const u8) bool {
    if (!noCase) return std.mem.eql(u8, x, y);
    return std.ascii.eqlIgnoreCase(x, y);
}

fn work() void {
    app.setTotal(files.items.len);
    for (files.items) |*f| {
        if (app.stopped()) return;
        defer app.tick();
        var m = app.A{};
        defer m.free();
        f.bad = false;
        f.done = false;
        f.hits = 0;
        one(m.a(), f) catch |e| {
            f.bad = true;
            f.note = switch (e) {
                error.BadFile => T("文字のファイルではない"),
                error.CannotEncode => T("書けない文字がある"),
                error.Locked => T("使用中"),
                error.NoBak => T(".bak を作れない"),
                else => T("読み書きできない"),
            };
        };
    }
}

fn one(a: app.Alloc, f: *File) !void {
    const s = app.statOf(a, f.path) orelse return error.OpenFailed;
    if (s.size > 200 << 20) return error.BadFile;
    const d = try ui.readAll(a, f.path);
    var en: enc.Enc = .utf8;
    const t = try enc.decode(a, d, &en);
    f.note = enc.name(en);
    // 改行が LF だけのファイルなら、さがす文字の改行も合わせる
    const crlf = std.mem.indexOf(u8, t, "\r\n") != null or std.mem.indexOfScalar(u8, t, '\n') == null;
    const x = if (crlf) find else lf(a, find);
    const y = if (crlf) rep else lf(a, rep);
    var o: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    var from: usize = 0;
    while (i + x.len <= t.len) {
        if (eq(t[i .. i + x.len], x)) {
            f.hits += 1;
            if (apply) {
                try o.appendSlice(a, t[from..i]);
                try o.appendSlice(a, y);
            }
            i += x.len;
            from = i;
        } else i += 1;
    }
    if (!apply or f.hits == 0) return;
    try o.appendSlice(a, t[from..]);
    // 読んで書き直しただけで元と違ってしまうファイルは、壊すかもしれないので触らない
    if (!std.mem.eql(u8, try enc.encode(a, t, en), d)) return error.BadFile;
    const n = try enc.encode(a, o.items, en);
    if (bak and w.CopyFileW(ui.z(a, f.path).ptr, ui.z(a, ui.cat(a, &.{ f.path, L(".bak") })).ptr, 0) == 0) return error.NoBak;
    try ui.writeAll(a, f.path, n);
    f.done = true;
}

fn done() void {
    list.redraw();
    var hits: usize = 0;
    var nf: usize = 0;
    var bad: usize = 0;
    for (files.items) |f| {
        if (f.bad) bad += 1 else if (f.hits > 0) {
            hits += f.hits;
            nf += 1;
        }
    }
    app.status("{d} 個のファイルに {d} か所 ｜ できなかったもの {d} 個", .{ nf, hits, bad });
    if (app.stopped()) return app.warn("中止しました。", .{});
    if (!apply) return;
    if (bad > 0) return app.warn("{d} 個のファイルの {d} か所を置き換えました。\n{d} 個はできませんでした（赤い行）。元のままです。", .{ nf, hits, bad });
    app.info("{d} 個のファイルの {d} か所を置き換えました。", .{ nf, hits });
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.items.len) return L("");
    const f = files.items[r];
    return switch (c) {
        0 => ui.baseName(f.path),
        1 => if (f.note.len == 0 or f.bad) L("") else app.fmt(a, "{d}{s}", .{ f.hits, if (f.done) T(" 済") else "" }),
        2 => app.u(a, f.note),
        else => ui.dirName(f.path),
    };
}
fn color(r: usize) ?u32 {
    if (r >= files.items.len) return null;
    const f = files.items[r];
    if (f.bad) return w.rgb(0xF8, 0xC8, 0xC8);
    return if (f.hits > 0) w.rgb(0xDC, 0xF0, 0xD0) else null;
}
