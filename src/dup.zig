// 重複ファイル探し
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const Row = struct { f: app.File, g: u32, del: bool = false };
var eDir: w.HANDLE = 0;
var cMin: w.HANDLE = 0;
var cKeep: w.HANDLE = 0;
var rows: []Row = &.{};
var groups: usize = 0;
var mem = std.heap.ArenaAllocator.init(app.gpa);
var root: Str = L("");
var min: u64 = 1;
var denied: usize = 0;
var unread: usize = 0;
var list = app.List{ .text = &cell, .color = &color, .click = &click, .dbl = &openRow };

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("重複ファイル探し"),
        .sub = L("～ 中身がまったく同じファイルを見つけます ～"),
        .width = 720,
        .height = 520,
        .resize = true,
        .menu = &.{.{ 101, L("フォルダを選ぶ(&O)...") }},
        .help = L("1. 調べたいフォルダを、この画面に落とします。（「参照...」でも選べます）\n2. 中身がまったく同じファイルが、色分けされて並びます。\n3. 左端に「レ」が付いたものが、ごみ箱へ入れる候補です。行を押すと付け外しできます。\n4. 「レの付いた物をごみ箱へ」を押します。\n\n・名前が違っていても、中身が同じなら見つかります。\n・同じ組のファイルを全部消すことはできません。必ず1つは残ります。\n・消したファイルは、ごみ箱から戻せます。\n　（USB メモリやネットワークの場所は、ごみ箱に入らないので消せません）\n・行をダブルクリックすると、そのフォルダを開きます。"),
        .about = app.about("重複ファイル探し", "中身が同じファイルを見つけて、ごみ箱へ片付けるソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &drop,
    });
}

fn build() void {
    app.group(L(" 調べるフォルダ "), 8, 60, 704, 78, .wide);
    eDir = app.edit(20, 80, 582, 110, 0, .wide);
    _ = app.button(L("参照(&O)..."), 610, 79, 90, 24, 101, .rt);
    _ = app.label(L("調べる大きさ："), 20, 112, 80, .lt);
    cMin = app.combo(&.{ L("全部"), L("100 KB 以上"), L("1 MB 以上"), L("10 MB 以上") }, 0, 102, 108, 110, 111, .lt);
    _ = app.label(L("残すファイル："), 230, 112, 80, .lt);
    cKeep = app.combo(&.{ L("いちばん古いもの"), L("いちばん新しいもの"), L("場所の浅いもの") }, 0, 312, 108, 140, 112, .lt);
    _ = app.button(L("探す(&R)"), 610, 107, 90, 24, 102, .rt);
    list.create(&.{ .{ L("消す"), 52 }, .{ L("組"), 38 }, .{ L("ファイル名"), 200 }, .{ L("大きさ"), 74 }, .{ L("更新日時"), 112 }, .{ L("フォルダ"), 230 } }, 8, 146, 704, 304, 200, .full);
    _ = app.bigButton(L("レの付いた物をごみ箱へ(&D)"), 8, 458, 210, 32, 103, .lb);
    _ = app.button(L("レを全部外す"), 224, 458, 90, 32, 104, .lb);
    app.progress(324, 465, 296, .wideb);
    _ = app.button(L("中止"), 630, 458, 82, 32, 109, .rb);
    app.status("フォルダをここに落としてください", .{});
}

fn command(id: usize, code: usize) void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    switch (id) {
        101 => if (app.pickFolder(a, L("調べるフォルダを選んでください"), app.getText(a, eDir))) |p| open(p),
        102, 1 => open(ui.trimQuotes(app.getText(a, eDir))),
        103 => trash(),
        104 => {
            for (rows) |*r| r.del = false;
            show();
        },
        109 => app.stop(),
        112 => if (code == w.CBN_SELCHANGE) mark(),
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
    root = pa.dupe(u16, p) catch return;
    ui.setText(eDir, ui.cat(pa, &.{p}));
    min = ([_]u64{ 1, 100 << 10, 1 << 20, 10 << 20 })[app.sel(cMin)];
    rows = &.{};
    list.setCount(0);
    _ = mem.reset(.free_all);
    app.status("調べています...（ファイルの中身を比べるので、時間がかかることがあります）", .{});
    app.start(&work, &done, 109);
}

const Cand = struct { f: app.File, h: [32]u8 = @splat(0), ok: bool = true };

fn hash(a: app.Alloc, p: Str, max: u64) ?[32]u8 {
    const h = w.CreateFileW(ui.z(a, p).ptr, w.GENERIC_READ, 1 | 2 | 4, 0, w.OPEN_EXISTING, 0x08000000, 0);
    if (h == w.INVALID_HANDLE) return null;
    defer _ = w.CloseHandle(h);
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    const buf = a.alloc(u8, 1 << 18) catch return null;
    var left = max;
    while (left > 0) {
        var n: u32 = 0;
        if (w.ReadFile(h, buf.ptr, @intCast(@min(buf.len, left)), &n, 0) == 0) return null;
        if (n == 0) break;
        sha.update(buf[0..n]);
        left -= n;
        if (app.stopped()) return null;
    }
    var o: [32]u8 = undefined;
    sha.final(&o);
    return o;
}

fn less(_: void, x: Cand, y: Cand) bool {
    if (x.f.size != y.f.size) return x.f.size > y.f.size;
    const o = std.mem.order(u8, &x.h, &y.h);
    return if (o == .eq) app.natural(x.f.path, y.f.path) else o == .lt;
}

/// 同じ (大きさ + ハッシュ) が2つ以上あるものだけ残す
fn squeeze(c: []Cand) []Cand {
    std.mem.sort(Cand, c, {}, less);
    var n: usize = 0;
    var i: usize = 0;
    while (i < c.len) {
        var j = i;
        while (j < c.len and c[j].f.size == c[i].f.size and std.mem.eql(u8, &c[j].h, &c[i].h)) j += 1;
        if (j - i > 1) for (i..j) |k| {
            c[n] = c[k];
            n += 1;
        };
        i = j;
    }
    return c[0..n];
}

fn work() void {
    const a = mem.allocator();
    denied = 0;
    unread = 0;
    var l: std.ArrayList(app.File) = .empty;
    app.walk(a, root, true, &l, &denied);
    var c: std.ArrayList(Cand) = .empty;
    for (l.items) |f| {
        // 中身がネット上にしか無いファイル (OneDrive など) は、読むと全部ダウンロードされてしまうので飛ばす
        if (f.size < min or f.attr & (w.FA_SYSTEM | w.FA_REPARSE | 0x1000 | 0x400000) != 0) continue;
        c.append(a, .{ .f = f }) catch return;
    }
    var s = squeeze(c.items); // まず大きさだけで絞る
    for ([_]u64{ 16384, std.math.maxInt(u64) }, 0..) |max, pass| { // 先頭だけ → 全部
        app.setTotal(s.len * 2);
        var n: usize = 0;
        for (s) |*x| {
            if (app.stopped()) return;
            var m = app.A{};
            defer m.free();
            if (pass == 1 and x.f.size <= 16384) {
                s[n] = x.*;
                n += 1;
            } else if (hash(m.a(), x.f.path, max)) |h| {
                x.h = h;
                s[n] = x.*;
                n += 1;
            } else unread += 1;
            app.tick();
        }
        s = squeeze(s[0..n]);
    }
    const r = a.alloc(Row, s.len) catch return;
    var g: u32 = 0;
    for (s, r, 0..) |x, *y, i| {
        if (i == 0 or s[i - 1].f.size != x.f.size or !std.mem.eql(u8, &s[i - 1].h, &x.h)) g += 1;
        y.* = .{ .f = x.f, .g = g };
    }
    groups = g;
    rows = r;
}

fn done() void {
    if (app.stopped()) {
        rows = &.{};
        list.setCount(0);
        return app.status("中止しました", .{});
    }
    mark();
}

fn end(i: usize) usize {
    var j = i;
    while (j < rows.len and rows[j].g == rows[i].g) j += 1;
    return j;
}

/// 残す1つ以外に「レ」を付ける
fn mark() void {
    const k = app.sel(cKeep);
    var i: usize = 0;
    while (i < rows.len) {
        const e = end(i);
        var best = i;
        for (i..e) |j| {
            const x = rows[j].f;
            const y = rows[best].f;
            if (switch (k) {
                0 => x.mtime < y.mtime,
                1 => x.mtime > y.mtime,
                else => std.mem.count(u16, x.path, L("\\")) < std.mem.count(u16, y.path, L("\\")),
            }) best = j;
        }
        for (i..e) |j| rows[j].del = j != best;
        i = e;
    }
    show();
}

fn show() void {
    list.setCount(rows.len);
    var n: usize = 0;
    var t: u64 = 0;
    for (rows) |r| if (r.del) {
        n += 1;
        t += r.f.size;
    };
    var m = app.A{};
    defer m.free();
    const a = m.a();
    if (rows.len == 0) return app.status("同じファイルはありませんでした", .{});
    app.status("同じファイルが {d} 組 ｜ レは {d} 個（片付けると {s} 空きます）{s}", .{ groups, n, app.sizeText(a, t), if (denied + unread > 0) std.fmt.allocPrint(a, T(" ｜ 読めなかったもの {d}"), .{denied + unread}) catch "" else "" });
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= rows.len) return L("");
    const x = rows[r];
    return switch (c) {
        0 => if (x.del) L(" レ") else L(""),
        1 => app.fmt(a, "{d}", .{x.g}),
        2 => ui.baseName(x.f.path),
        3 => app.u(a, app.sizeText(a, x.f.size)),
        4 => app.u(a, app.timeText(a, x.f.mtime)),
        else => ui.dirName(x.f.path),
    };
}

fn color(r: usize) ?u32 {
    if (r >= rows.len) return null;
    return if (rows[r].g % 2 == 1) w.rgb(0xE6, 0xEE, 0xFA) else w.rgb(0xFF, 0xF8, 0xE0);
}

fn click(r: usize, _: usize) void {
    if (r >= rows.len) return;
    if (!rows[r].del) {
        // 全部に付けようとしたら止める
        var s = r;
        while (s > 0 and rows[s - 1].g == rows[r].g) s -= 1;
        var left: usize = 0;
        for (s..end(s)) |i| {
            if (!rows[i].del) left += 1;
        }
        if (left <= 1) {
            ui.beep(.warn);
            return app.status("同じ組のうち、必ず1つは残します", .{});
        }
    }
    rows[r].del = !rows[r].del;
    show();
}

fn openRow(r: usize) void {
    if (r < rows.len) app.openFolder(ui.dirName(rows[r].f.path));
}

fn trash() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    var n: usize = 0;
    for (rows) |r| {
        if (r.del) n += 1;
    }
    if (n == 0) return app.warn("ごみ箱へ入れるファイルに「レ」を付けてください。", .{});
    if (!app.ask("{d} 個のファイルをごみ箱へ入れます。よろしいですか？", .{n})) return;
    var ok: usize = 0;
    var skip: usize = 0;
    var i: usize = 0;
    while (i < rows.len) {
        const e = end(i);
        // 残すファイルが今もちゃんとあって、大きさも同じことを確かめてから消す
        const keep = for (rows[i..e]) |r| {
            if (!r.del) if (app.statOf(a, r.f.path)) |s| if (s.size == r.f.size and s.mtime == r.f.mtime) break true;
        } else false;
        for (rows[i..e]) |*r| if (r.del) {
            const s = app.statOf(a, r.f.path);
            if (!keep or s == null or s.?.size != r.f.size or s.?.mtime != r.f.mtime) {
                skip += 1;
                continue;
            }
            const from = ui.cat(a, &.{ r.f.path, &[_]u16{0} });
            var op = w.SHFILEOP{ .hwnd = app.hwnd, .func = 3, .from = from.ptr, .flags = 0x40 | 0x10 | 0x4 | 0x4000 };
            // 0x4000: ごみ箱に入らないときは、黙って消さずに聞く
            if (w.SHFileOperationW(&op) == 0 and op.aborted == 0 and !ui.exists(a, r.f.path)) ok += 1 else skip += 1;
        };
        i = e;
    }
    // 消えたものを一覧から外す
    var k: usize = 0;
    for (rows) |r| if (!r.del or ui.exists(a, r.f.path)) {
        rows[k] = r;
        k += 1;
    };
    rows = rows[0..k];
    var o: usize = 0;
    var q: usize = 0;
    var g: u32 = 0;
    while (o < rows.len) {
        const e = end(o);
        if (e - o > 1) {
            g += 1;
            for (o..e) |j| {
                const og = rows[j];
                rows[q] = og;
                q += 1;
            }
        }
        o = e;
    }
    rows = rows[0..q];
    groups = g;
    show();
    if (skip > 0) app.warn("{d} 個をごみ箱へ入れました。\n{d} 個は、変更されていたか使用中のため、そのままにしました。", .{ ok, skip }) else app.info("{d} 個をごみ箱へ入れました。", .{ok});
}
