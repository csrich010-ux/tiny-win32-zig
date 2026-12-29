// かんたんバックアップ
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const Row = struct { path: Str, what: [:0]const u16, bad: bool = false };
var eFrom: w.HANDLE = 0;
var eTo: w.HANDLE = 0;
var cMode: w.HANDLE = 0;
var cOld: w.HANDLE = 0;
var from: Str = L("");
var to: Str = L("");
var old: ?Str = null; // 前の版を入れるフォルダ
var full = false;
var dry = false;
var rows: std.ArrayList(Row) = .empty;
var mem = std.heap.ArenaAllocator.init(app.gpa);
var nCopy: usize = 0;
var nSame: usize = 0;
var nBad: usize = 0;
var bytes: u64 = 0;
var list = app.List{ .text = &cell, .color = &color };

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("かんたんバックアップ"),
        .sub = L("～ 変わったファイルだけ、さっとコピーします ～"),
        .width = 640,
        .height = 520,
        .resize = true,
        .help = L("1. 「大事なフォルダ」と「コピー先」を選びます。（次からは覚えています）\n2. 「バックアップする」を押します。\n\n■ 変わったファイルだけ\n　前回から変わったファイルと新しいファイルだけをコピーします。2回目からは速く終わります。\n　上書きされる前のファイルは「_前の版」フォルダに日付ごとに残ります。\n\n■ 日付のフォルダに丸ごと\n　「2026-12-28_0930」のようなフォルダを作って、毎回全部コピーします。\n\n・大事なフォルダのほうは、読むだけで絶対に変えません。\n・大事なフォルダで消したファイルも、コピー先からは消しません。\n・「試しに調べる」は、何がコピーされるかを見るだけです。"),
        .about = app.about("かんたんバックアップ", "大事なフォルダを、別の場所にコピーして守るソフトです。"),
        .build = &build,
        .command = &command,
    });
}

fn build() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    app.group(L(" ① 大事なフォルダ（コピー元） "), 8, 60, 624, 50, .wide);
    eFrom = app.edit(20, 78, 504, 110, 0, .wide);
    _ = app.button(L("参照..."), 532, 77, 88, 24, 101, .rt);
    app.group(L(" ② コピー先（USB メモリや外付けディスクなど） "), 8, 116, 624, 50, .wide);
    eTo = app.edit(20, 134, 504, 111, 0, .wide);
    _ = app.button(L("参照..."), 532, 133, 88, 24, 102, .rt);
    ui.setText(eFrom, app.iniGet(a, L("from"), L("")));
    ui.setText(eTo, app.iniGet(a, L("to"), L("")));
    cMode = app.combo(&.{ L("変わったファイルだけコピー"), L("日付のフォルダに丸ごとコピー") }, if (app.iniGet(a, L("mode"), L("0"))[0] == '1') 1 else 0, 8, 174, 200, 112, .lt);
    cOld = app.check(L("上書きされる前のファイルを「_前の版」に残す"), 222, 176, 300, 113, app.iniGet(a, L("old"), L("1"))[0] != '0', .lt);
    _ = app.bigButton(L("バックアップする(&A)"), 8, 204, 170, 34, 103, .lt);
    _ = app.button(L("試しに調べる(&T)"), 184, 204, 110, 34, 104, .lt);
    _ = app.button(L("コピー先を開く"), 300, 204, 100, 34, 105, .lt);
    _ = app.button(L("中止"), 550, 204, 82, 34, 109, .rt);
    app.progress(8, 246, 624, .wide);
    list.create(&.{ .{ L("結果"), 90 }, .{ L("ファイル"), 500 } }, 8, 272, 624, 220, 200, .full);
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    switch (id) {
        101 => if (app.pickFolder(a, L("大事なフォルダを選んでください"), app.getText(a, eFrom))) |p| ui.setText(eFrom, ui.cat(a, &.{p})),
        102 => if (app.pickFolder(a, L("コピー先のフォルダを選んでください"), app.getText(a, eTo))) |p| ui.setText(eTo, ui.cat(a, &.{p})),
        103 => go(false),
        104 => go(true),
        105 => {
            const p = ui.trimQuotes(app.getText(a, eTo));
            if (ui.isDir(a, p)) app.openFolder(p) else app.warn("コピー先のフォルダがまだありません。", .{});
        },
        109 => app.stop(),
        else => {},
    }
}

fn trimSep(p: Str) Str {
    var x = p;
    while (x.len > 3 and x[x.len - 1] == '\\') x = x[0 .. x.len - 1];
    return x;
}

fn inside(x: Str, y: Str) bool { // x が y と同じか、その中
    if (x.len < y.len or !ui.eqlIgnoreCase(x[0..y.len], y)) return false;
    return x.len == y.len or x[y.len] == '\\' or y[y.len - 1] == '\\';
}

fn go(test_: bool) void {
    const a = app.perm.allocator();
    const f = trimSep(ui.trimQuotes(app.getText(a, eFrom)));
    const t = trimSep(ui.trimQuotes(app.getText(a, eTo)));
    if (f.len == 0 or t.len == 0) return app.warn("「大事なフォルダ」と「コピー先」を両方選んでください。", .{});
    if (!ui.isDir(a, f)) return app.err("大事なフォルダが見つかりません。\n\n{s}", .{app.u8s(a, f)});
    from = app.fullPath(a, f);
    to = app.fullPath(a, t);
    if (inside(to, from) or inside(from, to)) return app.err("コピー先が大事なフォルダの中（または外側）にあります。\n別の場所を選んでください。", .{});
    if (!ui.isDir(a, to) and !test_) {
        if (!app.ask("コピー先のフォルダがありません。作りますか？\n\n{s}", .{app.u8s(a, to)})) return;
        if (!app.mkdirs(a, to)) return app.err("コピー先を作れませんでした。\nUSB メモリなどがつながっているか確認してください。", .{});
    }
    app.iniSet(L("from"), from);
    app.iniSet(L("to"), to);
    full = app.sel(cMode) == 1;
    app.iniSet(L("mode"), if (full) L("1") else L("0"));
    app.iniSet(L("old"), if (app.on(cOld)) L("1") else L("0"));
    var tm = w.SYSTEMTIME{};
    w.GetLocalTime(&tm);
    const stamp = app.fmt(a, "{d}-{d:0>2}-{d:0>2}_{d:0>2}{d:0>2}", .{ tm.wYear, tm.wMonth, tm.wDay, tm.wHour, tm.wMinute });
    old = null;
    // 大事なフォルダの名前のフォルダを作って、その中に入れる
    const name = if (ui.baseName(from).len > 0) ui.baseName(from) else app.fmt(a, "{c}ドライブ", .{@as(u8, @truncate(from[0]))});
    if (full) {
        to = ui.uniquePath(a, app.join(a, to, name), stamp, L(""));
    } else {
        if (app.on(cOld)) old = app.join(a, app.join(a, app.join(a, to, L("_前の版")), stamp), name);
        to = app.join(a, to, name);
    }
    dry = test_;
    rows.clearRetainingCapacity();
    list.setCount(0);
    _ = mem.reset(.free_all);
    app.status("{s}", .{if (dry) T("調べています...") else T("コピーしています...")});
    app.start(&work, &done, 109);
}

fn row(p: Str, what: [:0]const u16, bad: bool) void {
    rows.append(app.gpa, .{ .path = p, .what = what, .bad = bad }) catch {};
}

fn work() void {
    const a = mem.allocator();
    nCopy = 0;
    nSame = 0;
    nBad = 0;
    bytes = 0;
    var l: std.ArrayList(app.File) = .empty;
    var denied: usize = 0;
    app.walk(a, from, true, &l, &denied);
    nBad = denied;
    if (denied > 0) row(L("（開けないフォルダがありました）"), L("読めない"), true);
    app.setTotal(l.items.len);
    for (l.items) |f| {
        if (app.stopped()) return;
        defer app.tick();
        var m = app.A{};
        defer m.free();
        const t = m.a();
        const r = f.path[from.len..];
        const rr = if (r.len > 0 and r[0] == '\\') r[1..] else r;
        const dst = app.join(t, to, rr);
        const was = app.statOf(t, dst);
        // FAT の USB メモリは時刻が2秒きざみなので、その差は同じとみなす
        if (was) |x| if (x.size == f.size and (if (x.mtime > f.mtime) x.mtime - f.mtime else f.mtime - x.mtime) <= 20_000_000) {
            nSame += 1;
            continue;
        };
        const what: [:0]const u16 = if (was == null) L("新しい") else L("変わった");
        if (!dry) {
            if (!app.mkdirs(t, ui.dirName(dst))) {
                nBad += 1;
                row(rr, L("失敗"), true);
                continue;
            }
            // 途中で抜かれても壊れたファイルが残らないように、仮の名前でコピーしてから置き換える
            const tmp = ui.cat(t, &.{ dst, L(".~copy") });
            if (w.CopyFileW(ui.z(t, f.path).ptr, ui.z(t, tmp).ptr, 0) == 0) {
                const e = w.GetLastError();
                _ = w.DeleteFileW(ui.z(t, tmp).ptr);
                nBad += 1;
                row(rr, if (e == w.ERROR_SHARING_VIOLATION) L("使用中") else L("失敗"), true);
                continue;
            }
            if (was != null) if (old) |o| {
                const keep = app.join(t, o, rr);
                if (!app.mkdirs(t, ui.dirName(keep)) or w.MoveFileExW(ui.z(t, dst).ptr, ui.z(t, keep).ptr, 1) == 0) {
                    _ = w.DeleteFileW(ui.z(t, tmp).ptr);
                    nBad += 1;
                    row(rr, L("失敗"), true);
                    continue;
                }
            };
            if (w.MoveFileExW(ui.z(t, tmp).ptr, ui.z(t, dst).ptr, 1) == 0) {
                _ = w.SetFileAttributesW(ui.z(t, dst).ptr, 0x80); // 読み取り専用だった場合
                if (w.MoveFileExW(ui.z(t, tmp).ptr, ui.z(t, dst).ptr, 1) == 0) {
                    _ = w.DeleteFileW(ui.z(t, tmp).ptr);
                    nBad += 1;
                    row(rr, L("失敗"), true);
                    continue;
                }
            }
        }
        nCopy += 1;
        bytes += f.size;
        row(rr, what, false);
    }
}

fn done() void {
    // 失敗したものを上に
    std.mem.sort(Row, rows.items, {}, struct {
        fn f(_: void, x: Row, y: Row) bool {
            if (x.bad != y.bad) return x.bad;
            return app.natural(x.path, y.path);
        }
    }.f);
    list.setCount(rows.items.len);
    var m = app.A{};
    defer m.free();
    const sz = app.sizeText(m.a(), bytes);
    app.status("コピー {d} 個（{s}） ｜ 変わっていない {d} 個 ｜ できなかった {d} 個", .{ nCopy, sz, nSame, nBad });
    if (app.stopped()) return app.warn("中止しました。\nここまでに {d} 個をコピーしました。", .{nCopy});
    if (dry) return app.info("{d} 個（{s}）がコピーされます。\n（まだ何もコピーしていません）", .{ nCopy, sz });
    if (nBad > 0) return app.warn("{d} 個をコピーしましたが、{d} 個できませんでした。\n一覧の赤い行を確認してください。", .{ nCopy, nBad });
    app.info("バックアップが終わりました。\n\nコピーしたファイル: {d} 個（{s}）\n変わっていないファイル: {d} 個", .{ nCopy, sz, nSame });
}

fn cell(_: app.Alloc, r: usize, c: usize) Str {
    if (app.busy or r >= rows.items.len) return L("");
    return if (c == 0) rows.items[r].what else rows.items[r].path;
}
fn color(r: usize) ?u32 {
    if (app.busy or r >= rows.items.len) return null;
    return if (rows.items[r].bad) w.rgb(0xF8, 0xC8, 0xC8) else null;
}
