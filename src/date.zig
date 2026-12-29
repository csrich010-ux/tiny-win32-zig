// 日付計算
const std = @import("std");
const lang = @import("lang.zig");
const T = lang.T;
const app = @import("app.zig");
const cal = @import("cal.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
pub const panic = std.debug.FullPanic(ui.panicBox);

var e1: w.HANDLE = 0;
var o1: w.HANDLE = 0;
var a1: w.HANDLE = 0;
var a2: w.HANDLE = 0;
var o2: w.HANDLE = 0;
var b1: w.HANDLE = 0;
var bn: w.HANDLE = 0;
var bu: w.HANDLE = 0;
var bd: w.HANDLE = 0;
var o3: w.HANDLE = 0;
var c1: w.HANDLE = 0;
var c2: w.HANDLE = 0;
var o4: w.HANDLE = 0;
var kSat: w.HANDLE = 0;
var kNew: w.HANDLE = 0;
var eOff: w.HANDLE = 0;
var today: i32 = 0;
var offs: std.ArrayList([2]u32) = .empty; // 会社の休み (月, 日)
var up = false;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("日付計算"),
        .sub = L("～ 和暦・営業日・年齢・勤続年数をすぐ計算します ～"),
        .width = 560,
        .height = 462,
        .help = L("日付を入力すると、すぐに答えが出ます。\n\n【日付の書き方】どれでも読めます\n　2026/12/28　　20261228　　R8.12.28　　令和8年12月28日\n　12/28（今年になります）\n\n【営業日】\n　土日・祝日・振替休日を除いて数えます。\n　会社の休みは「8/13 8/14 8/15」のように書いておくと、次からも覚えています。\n\n・答えの文字は、なぞってコピーできます。\n・祝日が分かるのは 2000年～2099年です。\n　法律が変わると、これから先の祝日は変わることがあります。"),
        .about = app.about("日付計算", "和暦・営業日・年齢などを計算するソフトです。"),
        .build = &build,
        .command = &command,
    });
}

fn out(x: i32, y: i32, cw: i32) w.HANDLE {
    return app.edit(x, y, cw, 0, w.ES_READONLY, .lt);
}

fn build() void {
    var t = w.SYSTEMTIME{};
    w.GetLocalTime(&t);
    today = cal.days(t.wYear, t.wMonth, t.wDay);
    var m = app.A{};
    defer m.free();
    const now = app.fmt(m.a(), "{d}/{d}/{d}", .{ t.wYear, t.wMonth, t.wDay });
    app.group(L(" ① 西暦 ⇔ 和暦・曜日 "), 8, 60, 544, 76, .lt);
    e1 = app.edit(20, 80, 150, 100, 0, .lt);
    o1 = out(20, 106, 520);
    app.group(L(" ② 2つの日の間 "), 8, 142, 544, 76, .lt);
    a1 = app.edit(20, 162, 150, 100, 0, .lt);
    _ = app.label(L("から"), 176, 166, 28, .lt);
    a2 = app.edit(206, 162, 150, 100, 0, .lt);
    _ = app.label(L("まで"), 362, 166, 28, .lt);
    o2 = out(20, 188, 520);
    app.group(L(" ③ ○日後・○日前 "), 8, 224, 544, 76, .lt);
    b1 = app.edit(20, 244, 150, 100, 0, .lt);
    _ = app.label(L("の"), 176, 248, 14, .lt);
    bn = app.edit(194, 244, 50, 100, w.ES_NUMBER | w.ES_RIGHT, .lt);
    bu = app.combo(&.{ L("日"), L("営業日"), L("週間"), L("か月"), L("年") }, 1, 250, 244, 106, 101, .lt);
    bd = app.combo(&.{ L("後"), L("前") }, 0, 362, 244, 66, 101, .lt);
    o3 = out(20, 270, 520);
    app.group(L(" ④ 年齢・勤続年数 "), 8, 306, 544, 76, .lt);
    c1 = app.edit(20, 326, 150, 100, 0, .lt);
    _ = app.label(L("生まれ（入社）の人は、"), 176, 330, 124, .lt);
    c2 = app.edit(302, 326, 150, 100, 0, .lt);
    _ = app.label(L("の時点で"), 458, 330, 60, .lt);
    o4 = out(20, 352, 520);
    app.group(L(" 休みの決め方 "), 8, 388, 544, 48, .lt);
    const a = m.a();
    kSat = app.check(L("土曜も休み"), 20, 408, 90, 102, app.iniGet(a, L("sat"), L("1"))[0] != '0', .lt);
    kNew = app.check(L("12/29～1/3 も休み"), 116, 408, 126, 102, app.iniGet(a, L("newyear"), L("1"))[0] != '0', .lt);
    _ = app.label(L("会社の休み："), 252, 409, 74, .lt);
    eOff = app.edit(328, 405, 212, 103, 0, .lt);
    ui.setText(eOff, app.iniGet(a, L("off"), L("")));
    for ([_]w.HANDLE{ e1, a1, b1, c2 }) |h| ui.setText(h, now);
    ui.setText(bn, L("5"));
    up = true;
    calc();
}

fn command(id: usize, code: usize) void {
    if (!up) return;
    if ((id == 100 or id == 103) and code != w.EN_CHANGE) return;
    if (id == 101 and code != w.CBN_SELCHANGE) return;
    if (id == 102) {
        app.iniSet(L("sat"), if (app.on(kSat)) L("1") else L("0"));
        app.iniSet(L("newyear"), if (app.on(kNew)) L("1") else L("0"));
    }
    if (id == 103) {
        var m = app.A{};
        defer m.free();
        app.iniSet(L("off"), app.getText(m.a(), eOff));
    }
    if (id >= 100 and id <= 103) calc();
}

fn off(n: i32) bool {
    const d = cal.weekday(n);
    if (d == 0 or (d == 6 and app.on(kSat)) or cal.holiday(n) != null) return true;
    const c = cal.civil(n);
    if (app.on(kNew) and ((c.m == 12 and c.d >= 29) or (c.m == 1 and c.d <= 3))) return true;
    for (offs.items) |o| if (o[0] == c.m and o[1] == c.d) return true;
    return false;
}

fn full(a: app.Alloc, n: i32) []const u8 {
    const c = cal.civil(n);
    var b: [64]u8 = undefined;
    const h = cal.holiday(n);
    return std.fmt.allocPrint(a, T("{d}年{d}月{d}日（{s}）　{s}{s}{s}"), .{ c.y, c.m, c.d, cal.WD[cal.weekday(n)], cal.wareki(&b, n), if (h != null) T("　") else "", h orelse "" }) catch "";
}

fn get(a: app.Alloc, h: w.HANDLE) ?i32 {
    return cal.parse(app.getText8(a, h), cal.civil(today).y);
}
fn hint(a: app.Alloc, h: w.HANDLE) []const u8 {
    return if (std.mem.trim(u8, app.getText8(a, h), " ").len == 0) T("日付を入力してください") else T("この日付は読めません（例: 2026/12/28、R8.12.28）");
}

/// 何年何か月何日か
fn span(from: i32, to: i32) [3]i32 {
    const f = cal.civil(from);
    const t = cal.civil(to);
    var mo = (t.y - f.y) * 12 + @as(i32, @intCast(t.m)) - @as(i32, @intCast(f.m));
    // 2/29 生まれは、うるう年でない年は 3/1 に1つ増える
    if (t.d < f.d) mo -= 1;
    return .{ @divFloor(mo, 12), @mod(mo, 12), to - cal.addMonths(from, mo) };
}

fn calc() void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    offs.clearRetainingCapacity();
    var it = std.mem.tokenizeAny(u8, app.getText8(a, eOff), " ,、　");
    while (it.next()) |x| if (cal.parse(x, cal.civil(today).y)) |n| {
        const c = cal.civil(n);
        offs.append(app.gpa, .{ c.m, c.d }) catch {};
    };
    app.status("今日は {s}", .{full(a, today)});

    if (get(a, e1)) |n| {
        const k = n - today;
        app.setText(o1, "{s}　{s}", .{ full(a, n), if (k == 0) T("今日") else std.fmt.allocPrint(a, T("今日から {d} 日{s}"), .{ @abs(k), if (k > 0) T("後") else T("前") }) catch "" });
    } else app.setText(o1, "{s}", .{hint(a, e1)});

    const x = get(a, a1);
    const y = get(a, a2);
    if (x != null and y != null) {
        const f = @min(x.?, y.?);
        const t = @max(x.?, y.?);
        if (t - f > 40000) app.setText(o2, "{d} 日", .{t - f}) else {
            var n: i32 = 0;
            var i = f;
            while (i <= t) : (i += 1) {
                if (!off(i)) n += 1;
            }
            const s = span(f, t);
            app.setText(o2, "{d} 日（両方の日を含めると {d} 日）　営業日は {d} 日　{d}年{d}か月{d}日", .{ t - f, t - f + 1, n, s[0], s[1], s[2] });
        }
    } else app.setText(o2, "{s}", .{hint(a, if (x == null) a1 else a2)});

    const num = app.getInt(bn);
    if (get(a, b1)) |n| {
        if (num == null or num.? > 40000) app.setText(o3, "数を入力してください（40000 まで）", .{}) else {
            const k: i32 = @intCast(num.?);
            const sg: i32 = if (app.sel(bd) == 0) 1 else -1;
            const r: ?i32 = switch (app.sel(bu)) {
                0 => n + sg * k,
                2 => n + sg * k * 7,
                3 => cal.addMonths(n, sg * k),
                4 => if (k > 2000) null else cal.addMonths(n, sg * k * 12),
                else => blk: {
                    var i = n;
                    var left = k;
                    while (left > 0) {
                        i += sg;
                        if (!off(i)) left -= 1;
                    }
                    break :blk i;
                },
            };
            if (r != null and cal.civil(r.?).y >= 1868 and cal.civil(r.?).y <= 9999) app.setText(o3, "{s}", .{full(a, r.?)}) else app.setText(o3, "計算できる範囲を超えています", .{});
        }
    } else app.setText(o3, "{s}", .{hint(a, b1)});

    const p = get(a, c1);
    const q = get(a, c2);
    if (p != null and q != null) {
        if (p.? > q.?) app.setText(o4, "まだその日になっていません", .{}) else {
            const s = span(p.?, q.?);
            const eto = if (lang.english) [_][]const u8{ "Rat", "Ox", "Tiger", "Rabbit", "Dragon", "Snake", "Horse", "Sheep", "Monkey", "Rooster", "Dog", "Boar" } else [_][]const u8{ "子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥" };
            app.setText(o4, "満 {d} 歳（{d}年{d}か月{d}日）　{d} 日目　{s}年", .{ s[0], s[0], s[1], s[2], q.? - p.? + 1, eto[@intCast(@mod(cal.civil(p.?).y - 4, 12))] });
        }
    } else app.setText(o4, "{s}", .{hint(a, if (p == null) c1 else c2)});
}
