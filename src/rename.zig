// ファイル名一括変更
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const File = struct { path: Str, new: Str = &.{}, bad: ?[:0]const u16 = null };
var files: std.ArrayList(File) = .empty;
var newMem = std.heap.ArenaAllocator.init(app.gpa);
const Done = struct { from: Str, to: Str };
var last: std.ArrayList(Done) = .empty; // 元に戻す用
var list = app.List{ .text = &cell, .color = &color };
var eFind: w.HANDLE = 0;
var eRep: w.HANDLE = 0;
var ePre: w.HANDLE = 0;
var eSuf: w.HANDLE = 0;
var cNum: w.HANDLE = 0;
var eStart: w.HANDLE = 0;
var eDigits: w.HANDLE = 0;
var cConv: w.HANDLE = 0;
var cDate: w.HANDLE = 0;
var bGo: w.HANDLE = 0;
var bUndo: w.HANDLE = 0;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("ファイル名一括変更"),
        .sub = L("～ たくさんのファイルの名前をまとめて変えます ～"),
        .width = 720,
        .height = 560,
        .resize = true,
        .menu = &.{ .{ 101, L("ファイルを追加(&O)...") }, .{ 103, L("一覧を空にする(&C)") } },
        .help = L("1. ファイルかフォルダを、この画面に落とします。（「追加...」でも選べます）\n2. 変え方を入力すると、右の「新しい名前」にすぐ出ます。\n3. よければ「名前を変える」を押します。\n\n・上から順に「置き換え → 文字の変換 → 前後に付ける → 日付 → 連番」の順で変わります。\n・拡張子（.pdf など）は変わりません。\n・連番は一覧の並び順です。見出しを押すと並べ替えできます。\n・赤い行は、そのままでは変えられないものです。\n・間違えたときは「元に戻す」で戻せます。"),
        .about = app.about("ファイル名一括変更", "ファイル名を、まとめて置き換え・連番付けするソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &add,
    });
}

fn build() void {
    app.group(L(" 変え方 "), 8, 60, 704, 116, .wide);
    _ = app.label(L("この文字を："), 20, 84, 76, .lt);
    eFind = app.edit(98, 80, 170, 110, 0, .lt);
    _ = app.label(L("これに置き換え："), 282, 84, 92, .lt);
    eRep = app.edit(376, 80, 170, 111, 0, .lt);
    _ = app.label(L("（空なら消す）"), 552, 84, 140, .lt);
    _ = app.label(L("前に付ける："), 20, 112, 76, .lt);
    ePre = app.edit(98, 108, 170, 112, 0, .lt);
    _ = app.label(L("後ろに付ける："), 282, 112, 92, .lt);
    eSuf = app.edit(376, 108, 170, 113, 0, .lt);
    cNum = app.combo(&.{ L("連番なし"), L("後ろに連番"), L("前に連番"), L("名前を連番だけにする") }, 0, 98, 138, 170, 114, .lt);
    _ = app.label(L("連番："), 20, 142, 76, .lt);
    _ = app.label(L("開始"), 282, 142, 30, .lt);
    eStart = app.edit(314, 138, 44, 115, w.ES_NUMBER, .lt);
    ui.setText(eStart, L("1"));
    _ = app.label(L("桁数"), 366, 142, 28, .lt);
    eDigits = app.edit(396, 138, 32, 116, w.ES_NUMBER, .lt);
    ui.setText(eDigits, L("3"));
    cConv = app.combo(&.{ L("文字の変換なし"), L("全角英数 → 半角"), L("英字を小文字に"), L("英字を大文字に") }, 0, 440, 138, 130, 117, .lt);
    cDate = app.combo(&.{ L("日付なし"), L("更新日を前に"), L("更新日を後ろに") }, 0, 576, 138, 124, 118, .lt);
    list.head = &sortBy;
    list.create(&.{ .{ L("今の名前"), 230 }, .{ L("新しい名前"), 230 }, .{ L("フォルダ"), 210 } }, 8, 184, 704, 306, 200, .full);
    bGo = app.bigButton(L("名前を変える(&A)"), 8, 498, 140, 32, 102, .lb);
    bUndo = app.button(L("元に戻す(&Z)"), 154, 498, 90, 32, 104, .lb);
    _ = app.button(L("追加(&O)..."), 436, 498, 86, 32, 101, .rb);
    _ = app.button(L("選んだ行を外す"), 526, 498, 96, 32, 105, .rb);
    _ = app.button(L("空にする"), 626, 498, 86, 32, 103, .rb);
    ui.enable(bUndo, false);
    refresh();
    app.status("ここにファイルかフォルダを落としてください", .{});
}

fn command(id: usize, code: usize) void {
    switch (id) {
        101 => {
            var m = app.A{};
            defer m.free();
            add(app.openFiles(m.a(), L("名前を変えるファイルを選んでください"), L("すべてのファイル (*.*)\x00*.*\x00"), true));
        },
        102 => go(),
        103 => {
            files.clearRetainingCapacity();
            refresh();
        },
        104 => undo(),
        105 => {
            var i = files.items.len;
            var sel: std.ArrayList(usize) = .empty;
            var k = list.next(-1);
            while (k >= 0) : (k = list.next(k)) sel.append(app.gpa, @intCast(k)) catch {};
            defer sel.deinit(app.gpa);
            while (i > 0) {
                i -= 1;
                if (std.mem.indexOfScalar(usize, sel.items, i) != null) _ = files.orderedRemove(i);
            }
            refresh();
            list.select(-1, false);
        },
        110...113, 115, 116 => if (code == w.EN_CHANGE) refresh(),
        114, 117, 118 => if (code == w.CBN_SELCHANGE) refresh(),
        else => {},
    }
}

fn add(paths: []Str) void {
    const a = app.perm.allocator();
    next: for (app.gather(a, paths, &.{})) |p| {
        for (files.items) |f| if (ui.eqlIgnoreCase(f.path, p)) continue :next;
        files.append(app.gpa, .{ .path = a.dupe(u16, p) catch continue }) catch {};
    }
    refresh();
}

fn build1(a: app.Alloc, f: File, no: usize) Str {
    const st = ui.stem(f.path);
    // ".gitignore" のような名前は全体を名前とみなす
    const ext = if (st.len == 0) L("")[0..0] else ui.ext(f.path);
    var n: Str = if (st.len == 0) ui.baseName(f.path) else st;
    const find = app.getText(a, eFind);
    if (find.len > 0) n = replace(a, n, find, app.getText(a, eRep));
    const cv = app.sel(cConv);
    if (cv > 0) {
        const o = a.dupe(u16, n) catch return n;
        for (o) |*c| c.* = switch (cv) {
            1 => if (c.* >= 0xFF01 and c.* <= 0xFF5E and !wrong(c.* - 0xFEE0)) c.* - 0xFEE0 else if (c.* == 0x3000) ' ' else c.*,
            2 => if ((c.* >= 'A' and c.* <= 'Z') or (c.* >= 0xFF21 and c.* <= 0xFF3A)) c.* + 32 else c.*,
            else => if ((c.* >= 'a' and c.* <= 'z') or (c.* >= 0xFF41 and c.* <= 0xFF5A)) c.* - 32 else c.*,
        };
        n = o;
    }
    n = ui.cat(a, &.{ app.getText(a, ePre), n, app.getText(a, eSuf) });
    if (app.sel(cDate) > 0) if (app.statOf(a, f.path)) |s| {
        const t = app.localTime(s.mtime);
        const d = app.fmt(a, "{d}{d:0>2}{d:0>2}", .{ t.wYear, t.wMonth, t.wDay });
        n = if (app.sel(cDate) == 1) ui.cat(a, &.{ d, L("_"), n }) else ui.cat(a, &.{ n, L("_"), d });
    };
    const k = app.sel(cNum);
    if (k > 0) {
        const s: usize = @intCast(std.math.clamp(app.getInt(eStart) orelse 1, 0, 99999999));
        const w_: usize = @intCast(std.math.clamp(app.getInt(eDigits) orelse 1, 1, 9));
        var num = app.fmt(a, "{d}", .{s + no});
        while (num.len < w_) num = ui.cat(a, &.{ L("0"), num });
        n = switch (k) {
            1 => ui.cat(a, &.{ n, L("_"), num }),
            2 => ui.cat(a, &.{ num, L("_"), n }),
            else => num,
        };
    }
    return ui.cat(a, &.{ n, ext });
}

fn replace(a: app.Alloc, s: Str, f: Str, r: Str) Str {
    var o: std.ArrayList(u16) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (i + f.len <= s.len and std.mem.eql(u16, s[i .. i + f.len], f)) {
            o.appendSlice(a, r) catch {};
            i += f.len;
        } else {
            o.append(a, s[i]) catch {};
            i += 1;
        }
    }
    return o.items;
}

fn wrong(c: u16) bool {
    return switch (c) {
        '\\', '/', ':', '*', '?', '"', '<', '>', '|' => true,
        else => c < 32,
    };
}

fn check(n: Str) ?[:0]const u16 {
    const st = ui.stem(n);
    if (n.len == 0 or st.len == 0 and n[0] == '.' and ui.ext(n).len == n.len and n.len < 2) return L("名前が空です");
    for (n) |c| if (wrong(c)) return L("使えない文字です  \\ / : * ? \" < > |");
    if (n[n.len - 1] == ' ' or n[n.len - 1] == '.') return L("最後が空白か . です");
    if (n.len > 240) return L("名前が長すぎます");
    const res = [_]Str{ L("CON"), L("PRN"), L("AUX"), L("NUL"), L("COM1"), L("COM2"), L("COM3"), L("COM4"), L("LPT1"), L("LPT2"), L("LPT3") };
    for (res) |r| if (ui.eqlIgnoreCase(st, r)) return L("Windows が使う名前です");
    return null;
}

fn refresh() void {
    _ = newMem.reset(.retain_capacity);
    const a = newMem.allocator();
    var bad: usize = 0;
    var chg: usize = 0;
    // 大文字小文字を区別せずに、同じフォルダで名前がぶつかっていないか調べる
    var seen = std.StringHashMap(usize).init(a);
    var old = std.StringHashMap(void).init(a);
    for (files.items) |f| old.put(lowKey(a, f.path), {}) catch {};
    for (files.items, 0..) |*f, i| {
        f.new = build1(a, f.*, i);
        f.bad = check(f.new);
        const to = app.join(a, ui.dirName(f.path), f.new);
        const k = lowKey(a, to);
        if (f.bad == null) {
            const g = seen.getOrPut(k) catch continue;
            if (g.found_existing) {
                f.bad = L("同じ名前になります");
                files.items[g.value_ptr.*].bad = L("同じ名前になります");
            } else g.value_ptr.* = i;
            if (!old.contains(k) and ui.exists(a, to)) f.bad = L("同じ名前のファイルがもうあります");
        }
    }
    for (files.items) |f| {
        if (f.bad != null) bad += 1;
        if (!std.mem.eql(u16, f.new, ui.baseName(f.path))) chg += 1;
    }
    list.setCount(files.items.len);
    ui.enable(bGo, chg > 0 and bad == 0);
    if (bad > 0) app.status("全部で {d} 個 ｜ 変えられないものが {d} 個あります（赤い行）", .{ files.items.len, bad }) else app.status("全部で {d} 個 ｜ 名前が変わるのは {d} 個", .{ files.items.len, chg });
}

fn lowKey(a: app.Alloc, p: Str) []const u8 {
    const o = a.dupe(u16, p) catch return "";
    for (o) |*c| if (c.* >= 'A' and c.* <= 'Z') {
        c.* += 32;
    };
    return app.u8s(a, o);
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.items.len) return L("");
    const f = files.items[r];
    return switch (c) {
        0 => ui.baseName(f.path),
        1 => if (f.bad) |b| ui.cat(a, &.{ f.new, L("  ← "), b }) else f.new,
        else => ui.dirName(f.path),
    };
}

fn color(r: usize) ?u32 {
    if (r >= files.items.len) return null;
    const f = files.items[r];
    if (f.bad != null) return w.rgb(0xF8, 0xC8, 0xC8);
    if (!std.mem.eql(u16, f.new, ui.baseName(f.path))) return w.rgb(0xDC, 0xF0, 0xD0);
    return null;
}

var desc = false;
var sortCol: usize = 99;
fn sortBy(c: usize) void {
    desc = if (sortCol == c) !desc else false;
    sortCol = c;
    std.mem.sort(File, files.items, {}, struct {
        fn f(_: void, x: File, y: File) bool {
            const p = if (sortCol == 2) x.path else ui.baseName(x.path);
            const q = if (sortCol == 2) y.path else ui.baseName(y.path);
            return if (desc) app.natural(q, p) else app.natural(p, q);
        }
    }.f);
    refresh();
}

/// 入れ替え (a→b, b→a) でもぶつからないように、いったん仮の名前にしてから変える
fn moveAll(a: app.Alloc, l: []const Done) ?usize {
    const tmp = a.alloc(Str, l.len) catch return 0;
    for (l, tmp, 0..) |d, *t, i| {
        t.* = ui.cat(a, &.{ d.from, app.fmt(a, ".~{d}~", .{i}) });
        if (w.MoveFileExW(ui.z(a, d.from).ptr, ui.z(a, t.*).ptr, 0) == 0) {
            for (l[0..i], tmp[0..i]) |e, u| _ = w.MoveFileExW(ui.z(a, u).ptr, ui.z(a, e.from).ptr, 0);
            return i;
        }
    }
    for (l, tmp, 0..) |d, t, i| if (w.MoveFileExW(ui.z(a, t).ptr, ui.z(a, d.to).ptr, 0) == 0) {
        // 途中で失敗したら全部元の名前に戻す
        for (l[0..i]) |e| _ = w.MoveFileExW(ui.z(a, e.to).ptr, ui.z(a, ui.cat(a, &.{ e.to, L(".~r~") })).ptr, 0);
        for (l[0..i]) |e| _ = w.MoveFileExW(ui.z(a, ui.cat(a, &.{ e.to, L(".~r~") })).ptr, ui.z(a, e.from).ptr, 0);
        for (l[i..], tmp[i..]) |e, u| _ = w.MoveFileExW(ui.z(a, u).ptr, ui.z(a, e.from).ptr, 0);
        return i;
    };
    return null;
}

fn go() void {
    refresh();
    var m = app.A{};
    defer m.free();
    const a = m.a();
    const p = app.perm.allocator();
    var l: std.ArrayList(Done) = .empty;
    for (files.items) |f| {
        if (f.bad != null) return;
        if (std.mem.eql(u16, f.new, ui.baseName(f.path))) continue;
        l.append(a, .{ .from = f.path, .to = p.dupe(u16, app.join(a, ui.dirName(f.path), f.new)) catch return }) catch return;
    }
    if (l.items.len == 0) return;
    if (moveAll(a, l.items)) |i| {
        app.err("名前を変えられなかったため、全部元のままにしました。\n\n{s}\n\n他のソフトで開いていないか確認してください。", .{app.u8s(a, l.items[i].from)});
        refresh();
        return;
    }
    last.clearRetainingCapacity();
    last.appendSlice(app.gpa, l.items) catch {};
    for (files.items) |*f| for (l.items) |d| if (f.path.ptr == d.from.ptr) {
        f.path = d.to;
        break;
    };
    ui.enable(bUndo, true);
    for ([_]w.HANDLE{ eFind, eRep, ePre, eSuf }) |h| ui.setText(h, L(""));
    for ([_]w.HANDLE{ cNum, cConv, cDate }) |h| app.setSel(h, 0);
    refresh();
    app.info("{d} 個のファイルの名前を変えました。", .{l.items.len});
}

fn undo() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    const l = a.alloc(Done, last.items.len) catch return;
    for (last.items, l) |d, *x| x.* = .{ .from = d.to, .to = d.from };
    for (l) |d| if (ui.exists(a, d.to) and for (l) |e| {
        if (ui.eqlIgnoreCase(e.from, d.to)) break false;
    } else true) return app.err("元の名前のファイルが新しくできているため、戻せません。\n\n{s}", .{app.u8s(a, d.to)});
    if (moveAll(a, l) != null) return app.err("元に戻せませんでした。ファイルを開いていないか確認してください。", .{});
    for (files.items) |*f| for (l) |d| if (std.mem.eql(u16, f.path, d.from)) {
        f.path = d.to;
        break;
    };
    last.clearRetainingCapacity();
    ui.enable(bUndo, false);
    refresh();
    app.info("{d} 個の名前を元に戻しました。", .{l.len});
}
