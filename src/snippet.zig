// 定型文とコピー履歴
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const book = @import("book.zig");
const cal = @import("cal.zig");
const xl = @import("xlsxw.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const Item = struct { name: Str, body: Str };
var items: std.ArrayList(Item) = .empty;
var hist: std.ArrayList(Str) = .empty; // 新しいものが先頭
var lItem = app.List{ .text = &cellItem, .click = &clickItem, .dbl = &editItem };
var lHist = app.List{ .text = &cellHist, .click = &clickHist };
var cTop: w.HANDLE = 0;
var cHist: w.HANDLE = 0;
var file: Str = L("");
var secret: u32 = 0;
var loadBad = false;
const MAX = 50;
const NL = "\r\n";

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("定型文とコピー履歴"),
        .sub = L("～ よく使う文と、前にコピーした文をすぐ使えます ～"),
        .width = 430,
        .height = 560,
        .resize = true,
        .help = L("■ 定型文\n　行を押すとコピーされます。あとは貼り付け（Ctrl+V）るだけです。\n　ダブルクリックで直せます。\n　文の中に次のように書くと、コピーするときに今日の日付などに変わります。\n　　{今日} → 2026年12月28日　　{和暦} → 令和8年12月28日\n　　{曜日} → 月　　{時刻} → 9:30\n\n■ コピー履歴\n　このソフトを開いている間にコピーした文字を、50個まで覚えています。\n　行を押すと、もう一度コピーされます。\n\n・履歴はファイルに保存しません。ソフトを閉じると消えます。\n・パスワード管理ソフトが「残さないで」と印を付けたものは記録しません。\n・定型文は「定型文とコピー履歴.csv」に入っています。Excel でも直せます。\n　定型文にパスワードは入れないでください。（そのまま読める形で保存されます）"),
        .about = app.about("定型文とコピー履歴", "よく使う文章と、コピーした文字の履歴を使うソフトです。"),
        .build = &build,
        .command = &command,
        .message = &message,
    });
}

fn build() void {
    const a = app.perm.allocator();
    app.group(L(" 定型文（押すとコピー） "), 8, 60, 414, 224, .wide);
    lItem.create(&.{ .{ L("名前"), 110 }, .{ L("中身"), 260 } }, 18, 80, 394, 164, 200, .wide);
    _ = app.button(L("新しく作る(&N)..."), 18, 250, 100, 26, 101, .lt);
    _ = app.button(L("直す(&E)..."), 122, 250, 64, 26, 102, .lt);
    _ = app.button(L("消す"), 190, 250, 50, 26, 103, .lt);
    _ = app.button(L("上へ"), 244, 250, 46, 26, 104, .lt);
    _ = app.button(L("下へ"), 294, 250, 46, 26, 105, .lt);
    app.group(L(" コピー履歴（押すともう一度コピー） "), 8, 290, 414, 218, .full);
    lHist.create(&.{.{ L("コピーした文字"), 370 }}, 18, 310, 394, 158, 201, .full);
    _ = app.button(L("定型文に登録(&R)..."), 18, 474, 120, 26, 106, .lb);
    _ = app.button(L("履歴を全部消す"), 142, 474, 100, 26, 107, .lb);
    cHist = app.check(L("履歴を取る"), 254, 478, 90, 109, true, .lb);
    const top = app.iniGet(a, L("top"), L("1"))[0] != '0';
    cTop = app.check(L("いつも手前に表示する"), 12, 516, 160, 108, top, .lb);
    onTop(top);
    file = app.join(a, ui.exeDir(a), L("定型文とコピー履歴.csv"));
    load();
    // パスワード管理ソフトが「履歴に残さないで」と付ける印
    secret = w.RegisterClipboardFormatW(L("ExcludeClipboardContentFromMonitorProcessing"));
    _ = w.AddClipboardFormatListener(app.hwnd);
    show();
}

fn onTop(on: bool) void {
    _ = w.SetWindowPos(app.hwnd, if (on) ~@as(usize, 0) else ~@as(usize, 1), 0, 0, 0, 0, 0x13); // -1 / -2
}

fn load() void {
    const a = app.perm.allocator();
    if (!ui.exists(a, file)) {
        const def = [_][2][]const u8{
            .{ T("お世話になっております"), T("いつもお世話になっております。") },
            .{ T("受け取りました"), T("ご連絡ありがとうございます。" ++ NL ++ "確かに受け取りました。") },
            .{ T("確認お願いします"), T("お手数をおかけしますが、ご確認をお願いいたします。") },
            .{ T("今日の日付"), T("{今日}（{曜日}）") },
            .{ T("今日の日付（和暦）"), T("{和暦}") },
        };
        for (def) |d| items.append(app.gpa, .{ .name = app.u(a, d[0]), .body = app.u(a, d[1]) }) catch {};
        return;
    }
    const d = ui.readAll(a, file) catch {
        loadBad = true;
        return app.err("定型文のファイルを読めませんでした。\nExcel で開いているときは、閉じてからもう一度起動してください。\n（このまま定型文を直しても保存しません）", .{});
    };
    var en: @import("enc.zig").Enc = .utf8;
    const t = @import("enc.zig").decode(a, d, &en) catch "";
    const b = book.Book.open(a, t, true) catch return;
    b.loadSheet(0) catch return;
    for (b.grid, 0..) |_, i| {
        const n = b.get(i, 0).text;
        const x = b.get(i, 1).text;
        if (i == 0 and std.mem.eql(u8, n, T("名前"))) continue;
        if (n.len == 0 and x.len == 0) continue;
        items.append(app.gpa, .{ .name = app.u(a, n), .body = app.u(a, crlf(a, x)) }) catch {};
    }
}

fn crlf(a: app.Alloc, t: []const u8) []const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (t) |c| {
        if (c == '\r') continue;
        o.appendSlice(a, if (c == '\n') NL else &.{c}) catch {};
    }
    return o.items;
}

fn save() void {
    if (loadBad) return app.warn("定型文のファイルを読めていないため、保存しませんでした。", .{});
    var m = app.A{};
    defer m.free();
    const a = m.a();
    var o: std.ArrayList(u8) = .empty;
    o.appendSlice(a, "\xEF\xBB\xBF") catch return;
    xl.csvRow(a, &o, &.{ T("名前"), T("中身") }) catch return;
    for (items.items) |i| xl.csvRow(a, &o, &.{ app.u8s(a, i.name), app.u8s(a, i.body) }) catch return;
    ui.writeAll(a, file, o.items) catch app.err("定型文を保存できませんでした。\nExcel で開いていないか確認してください。", .{});
}

fn show() void {
    lItem.setCount(items.items.len);
    lHist.setCount(hist.items.len);
}

fn cellItem(_: app.Alloc, r: usize, c: usize) Str {
    if (r >= items.items.len) return L("");
    return if (c == 0) items.items[r].name else items.items[r].body;
}
fn cellHist(_: app.Alloc, r: usize, _: usize) Str {
    return if (r < hist.items.len) std.mem.trimStart(u16, hist.items[r], L(" \t\r\n　")) else L("");
}

fn expand(a: app.Alloc, t: Str) Str {
    var s = w.SYSTEMTIME{};
    w.GetLocalTime(&s);
    const n = cal.days(s.wYear, s.wMonth, s.wDay);
    var b: [64]u8 = undefined;
    const map = [_][2][]const u8{
        .{ T("{今日}"), std.fmt.allocPrint(a, T("{d}年{d}月{d}日"), .{ s.wYear, s.wMonth, s.wDay }) catch "" },
        .{ T("{和暦}"), cal.wareki(&b, n) },
        .{ T("{曜日}"), cal.WD[cal.weekday(n)] },
        .{ T("{時刻}"), std.fmt.allocPrint(a, "{d}:{d:0>2}", .{ s.wHour, s.wMinute }) catch "" },
    };
    const x = app.u8s(a, t);
    var o: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    next: while (i < x.len) {
        for (map) |p| if (std.mem.startsWith(u8, x[i..], p[0])) {
            o.appendSlice(a, p[1]) catch {};
            i += p[0].len;
            continue :next;
        };
        o.append(a, x[i]) catch {};
        i += 1;
    }
    return app.u(a, o.items);
}

fn clickItem(r: usize, _: usize) void {
    if (r >= items.items.len) return;
    var m = app.A{};
    defer m.free();
    const a = m.a();
    if (app.copyText(expand(a, items.items[r].body))) app.status("「{s}」をコピーしました。貼り付けてください", .{app.u8s(a, items.items[r].name)}) else app.status("コピーできませんでした", .{});
}
fn clickHist(r: usize, _: usize) void {
    if (r >= hist.items.len) return;
    var m = app.A{};
    defer m.free();
    const t = m.a().dupe(u16, hist.items[r]) catch return;
    if (app.copyText(t)) app.status("もう一度コピーしました。貼り付けてください", .{}) else app.status("コピーできませんでした", .{});
}

fn edit(i: ?usize, body: Str) void {
    const a = app.perm.allocator();
    var f = [_]app.Field{ .{ .label = L("名前："), .wide = 260, .text = if (i) |k| items.items[k].name else L("") }, .{ .label = L("中身："), .wide = 260, .high = 130, .text = if (i) |k| items.items[k].body else body } };
    while (app.form(a, if (i == null) L("新しい定型文") else L("定型文を直す"), &f)) {
        if (f[1].text.len == 0) {
            app.warn("中身を入力してください。", .{});
            continue;
        }
        if (f[0].text.len == 0) f[0].text = f[1].text[0..@min(f[1].text.len, 12)];
        const it = Item{ .name = f[0].text, .body = f[1].text };
        if (i) |k| items.items[k] = it else items.append(app.gpa, it) catch {};
        save();
        show();
        return;
    }
}
fn editItem(r: usize) void {
    if (r < items.items.len) edit(r, L(""));
}

fn command(id: usize, _: usize) void {
    const s = lItem.first();
    switch (id) {
        101 => edit(null, L("")),
        102 => if (s) |i| edit(i, L("")) else app.warn("直す定型文を選んでください。", .{}),
        103 => if (s) |i| {
            var m = app.A{};
            defer m.free();
            if (!app.ask("「{s}」を消します。よろしいですか？", .{app.u8s(m.a(), items.items[i].name)})) return;
            _ = items.orderedRemove(i);
            lItem.select(-1, false);
            save();
            show();
        } else app.warn("消す定型文を選んでください。", .{}),
        104, 105 => if (s) |i| {
            const j = if (id == 104) (if (i == 0) return else i - 1) else (if (i + 1 >= items.items.len) return else i + 1);
            std.mem.swap(Item, &items.items[i], &items.items[j]);
            lItem.select(-1, false);
            lItem.select(@intCast(j), true);
            save();
            show();
        },
        106 => if (lHist.first()) |i| edit(null, hist.items[i]) else app.warn("登録する履歴を選んでください。", .{}),
        107 => {
            for (hist.items) |h| app.gpa.free(h);
            hist.clearRetainingCapacity();
            show();
            app.status("履歴を消しました", .{});
        },
        108 => {
            onTop(app.on(cTop));
            app.iniSet(L("top"), if (app.on(cTop)) L("1") else L("0"));
        },
        else => {},
    }
}

fn message(msg: u32, _: w.WPARAM, _: w.LPARAM) bool {
    if (msg == w.WM_DESTROY) _ = w.RemoveClipboardFormatListener(app.hwnd);
    if (msg != w.WM_CLIPBOARDUPDATE) return false;
    if (!app.on(cHist) or w.IsClipboardFormatAvailable(secret) != 0 or w.IsClipboardFormatAvailable(w.CF_UNICODETEXT) == 0) return true;
    var i: u32 = 0;
    while (w.OpenClipboard(app.hwnd) == 0) : (i += 1) {
        if (i > 5) return true;
        w.Sleep(10);
    }
    defer _ = w.CloseClipboard();
    const h = w.GetClipboardData(w.CF_UNICODETEXT);
    if (h == 0) return true;
    const p: [*]const u16 = @ptrCast(@alignCast(w.GlobalLock(h) orelse return true));
    defer _ = w.GlobalUnlock(h);
    const t = ui.spanZ(p[0 .. w.GlobalSize(h) / 2]);
    if (t.len == 0 or t.len > 1 << 20) return true;
    // 同じものは1つにして先頭へ
    for (hist.items, 0..) |x, k| if (std.mem.eql(u16, x, t)) {
        const y = hist.orderedRemove(k);
        hist.insert(app.gpa, 0, y) catch {};
        lHist.redraw();
        return true;
    };
    hist.insert(app.gpa, 0, app.gpa.dupe(u16, t) catch return true) catch {};
    while (hist.items.len > MAX) app.gpa.free(hist.pop().?);
    show();
    return true;
}
