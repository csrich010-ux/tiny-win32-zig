// PDF結合・分割ツール
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const pdf = @import("pdf.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const File = struct { path: Str, pages: usize = 0, note: [:0]const u16 = L(""), bad: bool = false };
const Kind = enum { merge, split, half };
var files: std.ArrayList(File) = .empty;
var list = app.List{ .text = &cell, .color = &color };
var kind: Kind = .merge;
var out: Str = L("");
var saved: usize = 0;
var failed: ?anyerror = null;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("PDF結合・分割ツール"),
        .sub = L("～ PDF をまとめたり、分けたりします ～"),
        .width = 600,
        .height = 460,
        .resize = true,
        .menu = &.{.{ 101, L("PDF を追加(&O)...") }},
        .help = L("1. PDF かフォルダを、この画面に落とします。\n2. 下のボタンを押します。\n\n■ 結合する\n　一覧の上から順に、1つの PDF にまとめます。順番は「上へ」「下へ」で直せます。\n\n■ 1ページずつ分ける\n　「○○_p1.pdf」「○○_p2.pdf」…という名前で、元と同じフォルダに保存します。\n\n■ 左右半分に分ける\n　見開きのページを真ん中で切って「○○_p1_左.pdf」「○○_p1_右.pdf」…にします。\n\n・元の PDF はそのまま残ります。\n・同じ名前のファイルがあるときは (1) (2) … が付きます。\n・しおり（目次）と入力フォームは引き継ぎません。\n・パスワード付きの PDF は使えません。"),
        .about = app.about("PDF結合・分割ツール", "PDF をまとめたり、分けたりするソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &add,
    });
}

fn build() void {
    list.create(&.{ .{ L("順番"), 44 }, .{ L("ファイル"), 220 }, .{ L("ページ数"), 60 }, .{ L("結果"), 130 }, .{ L("フォルダ"), 130 } }, 8, 64, 584, 262, 200, .full);
    _ = app.button(L("追加(&O)..."), 8, 334, 80, 26, 101, .lb);
    _ = app.button(L("上へ"), 94, 334, 50, 26, 105, .lb);
    _ = app.button(L("下へ"), 148, 334, 50, 26, 106, .lb);
    _ = app.button(L("選んだ行を外す"), 202, 334, 100, 26, 107, .lb);
    _ = app.button(L("空にする"), 306, 334, 70, 26, 108, .lb);
    _ = app.bigButton(L("結合する(&M)..."), 8, 368, 140, 34, 102, .lb);
    _ = app.bigButton(L("1ページずつ分ける(&S)"), 154, 368, 170, 34, 103, .lb);
    _ = app.bigButton(L("左右半分に分ける(&L)"), 330, 368, 170, 34, 104, .lb);
    app.progress(8, 412, 490, .wideb);
    _ = app.button(L("中止"), 510, 408, 82, 26, 109, .rb);
    app.status("PDF をここに落としてください", .{});
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    switch (id) {
        101 => add(app.openFiles(m.a(), L("PDF を選んでください"), L("PDF (*.pdf)\x00*.pdf\x00"), true)),
        102 => go(.merge),
        103 => go(.split),
        104 => go(.half),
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
    var n: usize = 0;
    for (files.items) |f| n += f.pages;
    app.status("{d} 個の PDF ｜ 全部で {d} ページ", .{ files.items.len, n });
}

fn add(p: []Str) void {
    const a = app.perm.allocator();
    for (app.gather(a, p, &.{L(".pdf")})) |x| {
        var f = File{ .path = a.dupe(u16, x) catch continue };
        var m = app.A{};
        defer m.free();
        if (load(m.a(), x)) |r| {
            f.pages = r.pages.len;
        } else |e| {
            f.bad = true;
            f.note = text(e);
        }
        files.append(app.gpa, f) catch {};
    }
    show();
}

fn text(e: anyerror) [:0]const u16 {
    return switch (e) {
        error.Encrypted => L("パスワード付き"),
        error.OpenFailed, error.ReadFailed => L("開けません"),
        error.Locked, error.WriteFailed => L("書き込めません"),
        error.OutOfMemory => L("メモリが足りません"),
        else => L("PDF として読めません"),
    };
}

const Loaded = struct { doc: *pdf.Doc, pages: []pdf.Page };
fn load(a: app.Alloc, p: Str) !Loaded {
    const doc = try pdf.Doc.load(a, try ui.readAll(a, p));
    if (doc.isEncrypted()) return error.Encrypted;
    return .{ .doc = doc, .pages = try doc.pages() };
}

fn go(k: Kind) void {
    if (files.items.len == 0) return app.warn("PDF を追加してください。", .{});
    const a = app.perm.allocator();
    if (k == .merge) {
        for (files.items) |f| if (f.bad) return app.warn("読めない PDF（赤い行）があります。\n一覧から外してから、もう一度押してください。", .{});
        out = app.saveFile(a, L("結合した PDF の保存先"), L("PDF (*.pdf)\x00*.pdf\x00"), L("pdf"), L("結合.pdf")) orelse return;
    } else if (!app.ask("{d} 個の PDF を分けて、それぞれ元と同じフォルダに保存します。\nよろしいですか？", .{files.items.len})) return;
    kind = k;
    app.status("処理しています... しばらくお待ちください", .{});
    app.start(&work, &done, 109);
}

fn work() void {
    failed = null;
    saved = 0;
    if (kind == .merge) {
        merge() catch |e| {
            failed = e;
        };
        return;
    }
    var n: usize = 0;
    for (files.items) |f| n += f.pages;
    app.setTotal(n);
    for (files.items) |*f| {
        if (app.stopped()) return;
        const before = saved;
        split(f.path) catch |e| {
            f.bad = true;
            f.note = text(e);
            continue;
        };
        f.bad = false;
        f.note = app.fmt(app.perm.allocator(), "{d} 個に分けました", .{saved - before});
    }
}

fn merge() !void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    var sel: std.ArrayList(pdf.PageSel) = .empty;
    app.setTotal(files.items.len + 1);
    for (files.items) |f| {
        if (app.stopped()) return;
        const r = try load(a, f.path);
        try sel.append(a, .{ .doc = r.doc, .pages = r.pages });
        app.tick();
    }
    try ui.writeAll(a, out, try pdf.build(a, sel.items));
}

fn split(path: Str) !void {
    var keep = app.A{};
    defer keep.free();
    const r = try load(keep.a(), path);
    var wide: usize = 1;
    var n = r.pages.len;
    while (n >= 10) : (n /= 10) wide += 1;
    for (r.pages, 0..) |pg, i| {
        if (app.stopped()) return;
        var m = app.A{}; // ページごとに片付けて、大きな PDF でもメモリが増え続けないようにする
        defer m.free();
        const a = m.a();
        var num = app.fmt(a, "{d}", .{i + 1});
        while (num.len < wide) num = ui.cat(a, &.{ L("0"), num });
        const base = ui.cat(a, &.{ ui.stem(path), L("_p"), num });
        if (kind == .split) {
            try ui.writeAll(a, ui.uniquePath(a, ui.dirName(path), base, L(".pdf")), try pdf.build(a, &.{.{ .doc = r.doc, .pages = &.{pg} }}));
            saved += 1;
        } else for ([_]bool{ true, false }) |left| {
            const box = [_]?[4]f64{pdf.halfBox(pdf.visibleBox(r.doc, pg), pdf.rotation(r.doc, pg), left)};
            const name = ui.cat(a, &.{ base, if (left) @as(Str, L("_左")) else L("_右") });
            try ui.writeAll(a, ui.uniquePath(a, ui.dirName(path), name, L(".pdf")), try pdf.build(a, &.{.{ .doc = r.doc, .pages = &.{pg}, .box = &box }}));
            saved += 1;
        }
        app.tick();
    }
}

fn done() void {
    list.redraw();
    var m = app.A{};
    defer m.free();
    const a = m.a();
    if (app.stopped()) return app.status("中止しました", .{});
    if (failed) |e| {
        app.status("できませんでした", .{});
        return app.err("結合できませんでした。（{s}）\n\n同じ名前の PDF を開いているときは、閉じてからもう一度お試しください。", .{app.u8s(a, text(e))});
    }
    app.status("完了しました", .{});
    if (kind == .merge) return app.info("{d} 個の PDF を結合しました。\n\n{s}", .{ files.items.len, app.u8s(a, out) });
    var bad: usize = 0;
    for (files.items) |f| {
        if (f.bad) bad += 1;
    }
    if (bad > 0) return app.warn("{d} 個のファイルを作りましたが、{d} 個の PDF はできませんでした。\n一覧の赤い行を確認してください。", .{ saved, bad });
    app.info("{d} 個のファイルを作りました。\n元の PDF と同じフォルダにあります。", .{saved});
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.items.len) return L("");
    const f = files.items[r];
    return switch (c) {
        0 => app.fmt(a, "{d}", .{r + 1}),
        1 => ui.baseName(f.path),
        2 => if (f.pages > 0) app.fmt(a, "{d}", .{f.pages}) else L(""),
        3 => f.note,
        else => ui.dirName(f.path),
    };
}
fn color(r: usize) ?u32 {
    if (r >= files.items.len) return null;
    return if (files.items[r].bad) w.rgb(0xF8, 0xC8, 0xC8) else null;
}
