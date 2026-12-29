// かんたんタイムカード
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const book = @import("book.zig");
const cal = @import("cal.zig");
const enc = @import("enc.zig");
const xl = @import("xlsxw.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const Day = struct { in: ?u32 = null, out: ?u32 = null, rest: ?u32 = null, note: []const u8 = "" }; // 分。24:00 を超えたら日をまたいだ勤務
const Month = struct { y: i32, m: u32, d: [31]Day = @splat(.{}) };
var mon: Month = undefined;
var list = app.List{ .text = &cell, .color = &color, .dbl = &editDay };
var hClock: w.HANDLE = 0;
var hMonth: w.HANDLE = 0;
var hSum: w.HANDLE = 0;
var bIn: w.HANDLE = 0;
var bOut: w.HANDLE = 0;
var fClock: w.HANDLE = 0;
var bad = false; // 今月のファイルが読めなかった (上書きして消さないため)
var stdMin: u32 = 480;
var restMin: u32 = 60;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("かんたんタイムカード"),
        .sub = L("～ 出勤・退勤を押すだけ。勤務時間を自動で集計します ～"),
        .width = 600,
        .height = 600,
        .resize = true,
        .menu = &.{ .{ 107, L("1日の時間と休憩の設定(&T)...") }, .{ 106, L("Excel に保存(&S)...") } },
        .help = L("・来たら「出勤」、帰るときに「退勤」を押すだけです。\n・押し忘れや休憩の時間は、その日の行をダブルクリックすると直せます。\n\n■ 計算のしかた\n　実働 = 退勤 － 出勤 － 休憩\n　残業 = 1日の実働のうち、決めた時間（最初は 8:00）を超えた分\n　休憩は、6時間を超えて働いた日に自動で 1:00 引きます。（設定で変えられます）\n\n・夜中の 0 時を過ぎて退勤しても、前の日の勤務になります。\n　（25:30 は、次の日の 1:30 のことです）\n・記録は「タイムカード_2026-12.csv」のように、月ごとに残ります。\n・このパソコンの1人分を記録するソフトです。正式な勤怠の記録や給与の計算には、\n　会社の決まりに合っているか確認してから使ってください。"),
        .about = app.about("かんたんタイムカード", "自分の出勤・退勤を記録して、勤務時間を集計するソフトです。"),
        .build = &build,
        .command = &command,
        .message = &message,
    });
}

fn now() struct { y: i32, m: u32, d: u32, min: u32, s: u32, n: i32 } {
    var t = w.SYSTEMTIME{};
    w.GetLocalTime(&t);
    return .{ .y = t.wYear, .m = t.wMonth, .d = t.wDay, .min = @as(u32, t.wHour) * 60 + t.wMinute, .s = t.wSecond, .n = cal.days(t.wYear, t.wMonth, t.wDay) };
}

fn build() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    stdMin = parseTime(app.u8s(a, app.iniGet(a, L("std"), L("8:00")))) orelse 480;
    restMin = parseTime(app.u8s(a, app.iniGet(a, L("rest"), L("1:00")))) orelse 60;
    var lf = w.LOGFONTW{ .lfHeight = ui.s(-34), .lfWeight = 700 };
    const fc = L("Courier New");
    @memcpy(lf.lfFaceName[0..fc.len], fc);
    fClock = w.CreateFontIndirectW(&lf);
    app.group(L(" 今の時刻 "), 8, 60, 584, 74, .wide);
    hClock = app.label(L(""), 22, 80, 190, .lt);
    app.resizeLast(44);
    _ = w.SendMessageW(hClock, w.WM_SETFONT, fClock, 1);
    bIn = app.bigButton(L("出勤(&I)"), 230, 80, 120, 42, 101, .lt);
    bOut = app.bigButton(L("退勤(&O)"), 358, 80, 120, 42, 102, .lt);
    _ = app.button(L("< 前の月"), 8, 142, 70, 26, 103, .lt);
    hMonth = app.label(L(""), 90, 148, 170, .lt);
    _ = app.button(L("次の月 >"), 262, 142, 70, 26, 104, .lt);
    _ = app.button(L("今月"), 338, 142, 50, 26, 105, .lt);
    _ = app.button(L("この日を直す(&E)..."), 398, 142, 110, 26, 108, .lt);
    list.create(&.{ .{ L("日にち"), 74 }, .{ L("出勤"), 54 }, .{ L("退勤"), 54 }, .{ L("休憩"), 50 }, .{ L("実働"), 54 }, .{ L("残業"), 50 }, .{ L("備考"), 210 } }, 8, 174, 584, 344, 200, .full);
    hSum = app.label(L(""), 12, 528, 380, .wideb);
    _ = app.button(L("設定(&T)..."), 408, 524, 70, 30, 107, .rb);
    _ = app.bigButton(L("Excel に保存(&S)"), 482, 524, 110, 30, 106, .rb);
    const n = now();
    open(n.y, n.m);
    tick();
    _ = w.SetTimer(app.hwnd, 5, 500, 0);
}

fn message(msg: u32, wp: w.WPARAM, _: w.LPARAM) bool {
    if (msg == w.WM_TIMER and wp == 5) {
        tick();
        return true;
    }
    return false;
}

var shown: u32 = 99;
fn tick() void {
    const n = now();
    if (n.s == shown) return;
    shown = n.s;
    app.setText(hClock, "{d:0>2}:{d:0>2}:{d:0>2}", .{ n.min / 60, n.min % 60, n.s });
}

fn path(a: app.Alloc, y: i32, m: u32) Str {
    return app.join(a, ui.exeDir(a), app.fmt(a, "タイムカード_{d}-{d:0>2}.csv", .{ @as(u32, @intCast(y)), m }));
}

pub fn parseTime(t0: []const u8) ?u32 {
    var b: [8]u8 = undefined; // 全角でも OK にする
    var n: usize = 0;
    var it = (std.unicode.Utf8View.init(t0) catch return null).iterator();
    while (it.nextCodepoint()) |c0| {
        var c = c0;
        if (c >= 0xFF01 and c <= 0xFF5E) c -= 0xFEE0;
        if (c == ' ' or c == 0x3000) continue;
        if (n >= b.len or c > 127) return null;
        b[n] = @intCast(c);
        n += 1;
    }
    const t = b[0..n];
    var h: u32 = 0;
    var m: u32 = 0;
    if (std.mem.indexOfScalar(u8, t, ':')) |i| {
        h = std.fmt.parseInt(u32, t[0..i], 10) catch return null;
        m = std.fmt.parseInt(u32, t[i + 1 ..], 10) catch return null;
    } else {
        const v = std.fmt.parseInt(u32, t, 10) catch return null;
        if (t.len >= 3) { // 930 → 9:30
            h = v / 100;
            m = v % 100;
        } else h = v;
    }
    return if (m < 60 and h < 48) h * 60 + m else null;
}

fn time(a: app.Alloc, m: u32) []const u8 {
    return std.fmt.allocPrint(a, "{d}:{d:0>2}", .{ m / 60, m % 60 }) catch "";
}

fn read(a: app.Alloc, y: i32, m: u32) !Month {
    var r = Month{ .y = y, .m = m };
    const p = path(a, y, m);
    if (!ui.exists(a, p)) return r;
    var en: enc.Enc = .utf8;
    const b = try book.Book.open(a, try enc.decode(a, try ui.readAll(a, p), &en), true);
    try b.loadSheet(0);
    for (0..b.grid.len) |i| {
        const n = cal.parse(b.get(i, 0).text, y) orelse continue;
        const c = cal.civil(n);
        if (c.y != y or c.m != m) continue;
        r.d[c.d - 1] = .{ .in = parseTime(b.get(i, 1).text), .out = parseTime(b.get(i, 2).text), .rest = parseTime(b.get(i, 3).text), .note = b.get(i, 4).text };
    }
    return r;
}

fn write(r: *const Month) bool {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    var o: std.ArrayList(u8) = .empty;
    o.appendSlice(a, "\xEF\xBB\xBF") catch return false;
    xl.csvRow(a, &o, &.{ T("日付"), T("出勤"), T("退勤"), T("休憩"), T("備考") }) catch return false;
    for (0..cal.lastDay(r.y, r.m)) |i| {
        const d = r.d[i];
        if (d.in == null and d.out == null and d.rest == null and d.note.len == 0) continue;
        xl.csvRow(a, &o, &.{ std.fmt.allocPrint(a, "{d}/{d:0>2}/{d:0>2}", .{ @as(u32, @intCast(r.y)), r.m, i + 1 }) catch return false, if (d.in) |x| time(a, x) else "", if (d.out) |x| time(a, x) else "", if (d.rest) |x| time(a, x) else "", d.note }) catch return false;
    }
    ui.writeAll(a, path(a, r.y, r.m), o.items) catch {
        app.err("記録を保存できませんでした。\n\nタイムカードの CSV を Excel で開いているときは、閉じてからもう一度お試しください。", .{});
        return false;
    };
    return true;
}

fn open(y: i32, m: u32) void {
    bad = false;
    mon = read(app.perm.allocator(), y, m) catch blk: {
        bad = true;
        break :blk Month{ .y = y, .m = m };
    };
    show();
    if (bad) app.err("この月の記録を読めませんでした。\nExcel で開いているときは、閉じてから「今月」を押してください。\n（読めるまで、この月には記録しません）", .{});
}

fn rest(d: Day) u32 {
    if (d.rest) |r| return r;
    const i = d.in orelse return 0;
    const o = d.out orelse return 0;
    return if (o > i and o - i > 360) restMin else 0;
}
fn work(d: Day) ?u32 {
    const i = d.in orelse return null;
    const o = d.out orelse return null;
    const r = rest(d);
    return if (o >= i + r) o - i - r else 0;
}
fn over(d: Day) u32 {
    const x = work(d) orelse return 0;
    return if (x > stdMin) x - stdMin else 0;
}

fn show() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    app.setText(hMonth, "{d}年 {d}月", .{ mon.y, mon.m });
    list.setCount(cal.lastDay(mon.y, mon.m));
    var n: usize = 0;
    var t: u32 = 0;
    var o: u32 = 0;
    for (mon.d) |d| if (work(d)) |x| {
        n += 1;
        t += x;
        o += over(d);
    };
    app.setText(hSum, "出勤 {d} 日　　実働の合計 {s}　　残業の合計 {s}", .{ n, time(a, t), time(a, o) });
    const c = now();
    // 今日の状態に合わせてボタンを押せるようにする
    const cur = if (mon.y == c.y and mon.m == c.m) mon.d[c.d - 1] else (read(a, c.y, c.m) catch Month{ .y = c.y, .m = c.m }).d[c.d - 1];
    ui.enable(bIn, cur.in == null);
    if (cur.in) |x| {
        if (cur.out) |y| app.status("今日は {s} に出勤、{s} に退勤しました。おつかれさまでした", .{ time(a, x), time(a, y) }) else app.status("今日は {s} に出勤しました", .{time(a, x)});
    } else app.status("今日はまだ出勤していません", .{});
}

fn punch(in: bool) void {
    const c = now();
    // 0時をまたいでいるかもしれないので、押したときに今日の月を読み直す
    const pa = app.perm.allocator();
    if (mon.y != c.y or mon.m != c.m or bad) open(c.y, c.m);
    if (bad) return;
    var r = mon;
    const d = &r.d[c.d - 1];
    var m = app.A{};
    defer m.free();
    if (in) {
        if (d.in != null) return;
        d.in = c.min;
    } else if (d.in != null) {
        if (d.out) |o| if (!app.ask("今日はもう {s} に退勤しています。\n今の時刻に直しますか？", .{time(m.a(), o)})) return;
        d.out = c.min;
    } else {
        // 前の日に出勤したまま、夜中に退勤したとき
        const y = cal.civil(c.n - 1);
        var pm = if (y.m == c.m) r else read(pa, y.y, y.m) catch return app.err("前の日の記録を読めませんでした。", .{});
        const pd = &pm.d[y.d - 1];
        if (pd.in == null or pd.out != null or c.min >= 720) return app.warn("まだ「出勤」を押していません。\n\n押し忘れたときは、その日の行をダブルクリックして直してください。", .{});
        if (!app.ask("昨日（{d}日）の勤務の退勤として記録します。よろしいですか？", .{y.d})) return;
        pd.out = c.min + 1440;
        if (write(&pm)) open(y.y, y.m);
        return;
    }
    if (!write(&r)) return;
    mon = r;
    show();
    list.select(-1, false);
    list.select(@intCast(c.d - 1), true);
    ui.beep(.ok);
}

fn editDay(i: usize) void {
    if (bad) return app.warn("この月の記録を読めていないため、直せません。", .{});
    if (i >= cal.lastDay(mon.y, mon.m)) return;
    const a = app.perm.allocator();
    const d = mon.d[i];
    var f = [_]app.Field{
        .{ .label = L("出勤："), .wide = 80, .text = if (d.in) |x| app.u(a, time(a, x)) else L("") },
        .{ .label = L("退勤："), .wide = 80, .text = if (d.out) |x| app.u(a, time(a, x)) else L("") },
        .{ .label = L("休憩（空=自動）："), .wide = 80, .text = if (d.rest) |x| app.u(a, time(a, x)) else L("") },
        .{ .label = L("備考："), .wide = 230, .text = app.u(a, d.note) },
    };
    again: while (app.form(a, app.fmt(a, "{d}月{d}日を直す", .{ mon.m, i + 1 }), &f)) {
        var v: [3]?u32 = @splat(null);
        for (0..3) |k| {
            const t = std.mem.trim(u8, app.u8s(a, f[k].text), " ");
            if (t.len == 0) continue;
            v[k] = parseTime(t) orelse {
                app.warn("時刻は「9:00」のように入力してください。\n次の日の 1:30 は「25:30」と書きます。", .{});
                continue :again;
            };
        }
        if (v[0] != null and v[1] != null and v[1].? < v[0].?) {
            app.warn("退勤が出勤より前になっています。\n夜中の 0 時を過ぎたときは、1:30 を「25:30」のように書いてください。", .{});
            continue;
        }
        var r = mon;
        r.d[i] = .{ .in = v[0], .out = v[1], .rest = v[2], .note = app.u8s(a, f[3].text) };
        if (!write(&r)) return;
        mon = r;
        return show();
    }
}

fn command(id: usize, _: usize) void {
    switch (id) {
        101 => punch(true),
        102 => punch(false),
        103 => if (mon.m == 1) open(mon.y - 1, 12) else open(mon.y, mon.m - 1),
        104 => if (mon.m == 12) open(mon.y + 1, 1) else open(mon.y, mon.m + 1),
        105 => {
            const c = now();
            open(c.y, c.m);
        },
        106 => save(),
        107 => {
            const a = app.perm.allocator();
            var f = [_]app.Field{ .{ .label = L("1日の時間："), .wide = 100, .text = app.u(a, time(a, stdMin)) }, .{ .label = L("自動の休憩："), .wide = 100, .text = app.u(a, time(a, restMin)) } };
            while (app.form(a, L("時間の設定"), &f)) {
                const x = parseTime(app.u8s(a, f[0].text));
                const y = parseTime(app.u8s(a, f[1].text));
                if (x == null or y == null) {
                    app.warn("「8:00」のように入力してください。", .{});
                    continue;
                }
                stdMin = x.?;
                restMin = y.?;
                app.iniSet(L("std"), app.u(a, time(a, stdMin)));
                app.iniSet(L("rest"), app.u(a, time(a, restMin)));
                return show();
            }
        },
        108 => if (list.first()) |i| editDay(i) else app.warn("直す日を選んでください。", .{}),
        else => {},
    }
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= 31) return L("");
    const d = mon.d[r];
    const n = cal.days(mon.y, mon.m, @intCast(r + 1));
    return switch (c) {
        0 => app.fmt(a, "{d}（{s}）", .{ r + 1, cal.WD[cal.weekday(n)] }),
        1 => if (d.in) |x| app.u(a, time(a, x)) else L(""),
        2 => if (d.out) |x| app.u(a, time(a, x)) else L(""),
        3 => if (work(d) != null or d.rest != null) app.u(a, time(a, rest(d))) else L(""),
        4 => if (work(d)) |x| app.u(a, time(a, x)) else L(""),
        5 => if (over(d) > 0) app.u(a, time(a, over(d))) else L(""),
        else => if (d.note.len > 0) app.u(a, d.note) else if (cal.holiday(n)) |h| app.fmt(a, "（{s}）", .{h}) else L(""),
    };
}
fn color(r: usize) ?u32 {
    if (r >= 31) return null;
    const n = cal.days(mon.y, mon.m, @intCast(r + 1));
    const c = now();
    if (n == c.n) return w.rgb(0xFF, 0xF4, 0xB0);
    const k = cal.weekday(n);
    if (k == 0 or cal.holiday(n) != null) return w.rgb(0xFB, 0xE4, 0xE4);
    return if (k == 6) w.rgb(0xE4, 0xEC, 0xFA) else null;
}

fn save() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    const p = app.saveFile(a, L("保存先を指定"), L("Excel ブック (*.xlsx)\x00*.xlsx\x00"), L("xlsx"), app.fmt(a, "勤務表_{d}-{d:0>2}.xlsx", .{ @as(u32, @intCast(mon.y)), mon.m })) orelse return;
    const d = make(a) catch return app.err("メモリが足りません。", .{});
    ui.writeAll(a, p, d) catch return app.err("保存できませんでした。\nExcel で開いているときは、閉じてからもう一度お試しください。", .{});
    app.info("保存しました。\n\n{s}", .{app.u8s(a, p)});
}
fn make(a: app.Alloc) ![]u8 {
    var s = xl.Sheet{ .a = a };
    try s.add(&.{ .{ .text = T("日付") }, .{ .text = T("曜日") }, .{ .text = T("出勤") }, .{ .text = T("退勤") }, .{ .text = T("休憩") }, .{ .text = T("実働") }, .{ .text = T("残業") }, .{ .text = T("備考") } });
    const f = struct {
        fn t(x: ?u32) xl.Val {
            return if (x) |v| .{ .time = @as(f64, @floatFromInt(v)) / 1440.0 } else .{ .text = "" };
        }
    }.t;
    var t: u32 = 0;
    var o: u32 = 0;
    for (0..cal.lastDay(mon.y, mon.m)) |i| {
        const d = mon.d[i];
        const n = cal.days(mon.y, mon.m, @intCast(i + 1));
        const wk = work(d);
        t += wk orelse 0;
        o += over(d);
        try s.add(&.{ .{ .date = @floatFromInt(n + 25569) }, .{ .text = cal.WD[cal.weekday(n)] }, f(d.in), f(d.out), if (wk != null) f(rest(d)) else f(d.rest), f(wk), if (over(d) > 0) f(over(d)) else .{ .text = "" }, .{ .text = if (d.note.len > 0) d.note else cal.holiday(n) orelse "" } });
    }
    try s.add(&.{ .{ .text = T("合計") }, .{ .text = "" }, .{ .text = "" }, .{ .text = "" }, .{ .text = "" }, f(t), f(o) });
    return s.finish(try std.fmt.allocPrint(a, T("{d}年{d}月"), .{ mon.y, mon.m }));
}
