// 日付の計算・和暦・祝日 (祝日は 2000年～2099年。法律が変わると将来の分は変わることがある)
const std = @import("std");
const lang = @import("lang.zig");
const T = lang.T;

pub const Date = struct { y: i32, m: u32, d: u32 };

/// 1970/1/1 からの日数
pub fn days(y0: i32, m: u32, d: u32) i32 {
    const y = if (m <= 2) y0 - 1 else y0;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp: i32 = @intCast((m + 9) % 12);
    const doy = @divFloor(153 * mp + 2, 5) + @as(i32, @intCast(d)) - 1;
    return era * 146097 + yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy - 719468;
}
pub fn civil(n: i32) Date {
    const z = n + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const m: u32 = @intCast(if (mp < 10) mp + 3 else mp - 9);
    return .{ .y = yoe + era * 400 + @as(i32, if (m <= 2) 1 else 0), .m = m, .d = @intCast(doy - @divFloor(153 * mp + 2, 5) + 1) };
}
pub fn lastDay(y: i32, m: u32) u32 {
    return @intCast((if (m == 12) days(y + 1, 1, 1) else days(y, m + 1, 1)) - days(y, m, 1));
}
pub fn valid(y: i32, m: u32, d: u32) bool {
    return y >= 1868 and y <= 9999 and m >= 1 and m <= 12 and d >= 1 and d <= lastDay(y, m);
}
/// 0 = 日曜
pub fn weekday(n: i32) u32 {
    return @intCast(@mod(n + 4, 7));
}
pub const WD = if (lang.english) [_][]const u8{ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" } else [_][]const u8{ "日", "月", "火", "水", "木", "金", "土" };

/// n か月後 (31日が無い月は月末にする)
pub fn addMonths(n: i32, k: i32) i32 {
    const c = civil(n);
    const t = c.y * 12 + @as(i32, @intCast(c.m)) - 1 + k;
    const y = @divFloor(t, 12);
    const m: u32 = @intCast(@mod(t, 12) + 1);
    return days(y, m, @min(c.d, lastDay(y, m)));
}

pub const ERAS = [_]struct { name: []const u8, en: []const u8, ab: u8, start: i32, first: i32 }{
    .{ .name = "令和", .en = "Reiwa", .ab = 'R', .start = days(2019, 5, 1), .first = 2019 },
    .{ .name = "平成", .en = "Heisei", .ab = 'H', .start = days(1989, 1, 8), .first = 1989 },
    .{ .name = "昭和", .en = "Showa", .ab = 'S', .start = days(1926, 12, 25), .first = 1926 },
    .{ .name = "大正", .en = "Taisho", .ab = 'T', .start = days(1912, 7, 30), .first = 1912 },
    .{ .name = "明治", .en = "Meiji", .ab = 'M', .start = days(1868, 1, 25), .first = 1868 },
};

pub fn wareki(b: []u8, n: i32) []const u8 {
    const c = civil(n);
    for (ERAS) |e| if (n >= e.start) {
        const y = c.y - e.first + 1;
        if (y == 1) return std.fmt.bufPrint(b, T("{s}元年{d}月{d}日"), .{ if (lang.english) e.en else e.name, c.m, c.d }) catch "";
        return std.fmt.bufPrint(b, T("{s}{d}年{d}月{d}日"), .{ if (lang.english) e.en else e.name, y, c.m, c.d }) catch "";
    };
    return "";
}

fn nthMon(y: i32, m: u32, k: u32) u32 {
    return 1 + (8 - weekday(days(y, m, 1))) % 7 + (k - 1) * 7;
}

fn base(y: i32, m: u32, d: u32) ?[]const u8 {
    if (y < 2000 or y > 2099) return null;
    const t = y - 1980;
    switch (m) {
        1 => {
            if (d == 1) return T("元日");
            if (d == nthMon(y, 1, 2)) return T("成人の日");
        },
        2 => {
            if (d == 11) return T("建国記念の日");
            if (d == 23 and y >= 2020) return T("天皇誕生日");
        },
        3 => if (d == @as(u32, @intFromFloat(20.8431 + 0.242194 * @as(f64, @floatFromInt(t)) - @as(f64, @floatFromInt(@divFloor(t, 4)))))) return T("春分の日"),
        4 => if (d == 29) return if (y >= 2007) T("昭和の日") else T("みどりの日"),
        5 => {
            if (d == 1 and y == 2019) return T("天皇の即位の日");
            if (d == 3) return T("憲法記念日");
            if (d == 4 and y >= 2007) return T("みどりの日");
            if (d == 5) return T("こどもの日");
        },
        7 => {
            const u = if (y == 2020) 23 else if (y == 2021) 22 else if (y >= 2003) nthMon(y, 7, 3) else 20;
            if (d == u) return T("海の日");
            if ((y == 2020 and d == 24) or (y == 2021 and d == 23)) return T("スポーツの日");
        },
        8 => if (y >= 2016 and d == @as(u32, if (y == 2020) 10 else if (y == 2021) 8 else 11)) return T("山の日"),
        9 => {
            if (d == (if (y >= 2003) nthMon(y, 9, 3) else 15)) return T("敬老の日");
            if (d == @as(u32, @intFromFloat(23.2488 + 0.242194 * @as(f64, @floatFromInt(t)) - @as(f64, @floatFromInt(@divFloor(t, 4)))))) return T("秋分の日");
        },
        10 => {
            if (d == 22 and y == 2019) return T("即位礼正殿の儀");
            if (y != 2020 and y != 2021 and d == nthMon(y, 10, 2)) return if (y >= 2020) T("スポーツの日") else T("体育の日");
        },
        11 => {
            if (d == 3) return T("文化の日");
            if (d == 23) return T("勤労感謝の日");
        },
        12 => if (d == 23 and y <= 2018) return T("天皇誕生日"),
        else => {},
    }
    return null;
}
fn baseN(n: i32) ?[]const u8 {
    const c = civil(n);
    return base(c.y, c.m, c.d);
}

pub fn holiday(n: i32) ?[]const u8 {
    if (baseN(n)) |h| return h;
    const c = civil(n);
    if (c.y < 2000 or c.y > 2099) return null;
    // 振替休日: 日曜の祝日のあと、最初の祝日でない日
    var k = n - 1;
    while (baseN(k) != null) : (k -= 1) {
        if (weekday(k) == 0) {
            if (c.y >= 2007 or k == n - 1) return T("振替休日");
            break;
        }
    }
    if (weekday(n) != 0 and baseN(n - 1) != null and baseN(n + 1) != null) return T("国民の休日");
    return null;
}

/// "2026/12/28" "20261228" "R8.12.28" "令和8年12月28日" "12/28" などを読む
pub fn parse(t: []const u8, thisYear: i32) ?i32 {
    var s: [64]u8 = undefined; // 全角の数字と英字を半角に
    var n: usize = 0;
    var i: usize = 0;
    var era: ?usize = null;
    while (i < t.len) {
        const l = std.unicode.utf8ByteSequenceLength(t[i]) catch return null;
        if (i + l > t.len or n + 1 >= s.len) return null;
        var c: u21 = std.unicode.utf8Decode(t[i .. i + l]) catch return null;
        for (ERAS, 0..) |e, k| if (std.mem.startsWith(u8, t[i..], e.name)) {
            era = k;
        };
        i += l;
        if (c >= 0xFF01 and c <= 0xFF5E) c -= 0xFEE0;
        if (c == '元') {
            s[n] = '1';
            n += 1;
            continue;
        }
        if (c < 128 and std.ascii.isAlphabetic(@intCast(c))) {
            const u = std.ascii.toUpper(@intCast(c));
            era = for (ERAS, 0..) |e, k| {
                if (e.ab == u) break k;
            } else return null;
            continue;
        }
        if (c == '(' or c == '（') break; // 「(月)」などは読まない
        s[n] = if (c >= '0' and c <= '9') @intCast(c) else ' ';
        n += 1;
    }
    var it = std.mem.tokenizeScalar(u8, s[0..n], ' ');
    var p: [3]u32 = undefined;
    var k: usize = 0;
    var first: []const u8 = "";
    while (it.next()) |x| {
        if (k == 3) return null;
        if (k == 0) first = x;
        p[k] = std.fmt.parseInt(u32, x, 10) catch return null;
        k += 1;
    }
    if (k == 1) {
        const v = p[0];
        if (first.len == 8 and era == null) p = .{ v / 10000, v / 100 % 100, v % 100 } else if (first.len == 6 and era != null) p = .{ v / 10000, v / 100 % 100, v % 100 } else return null;
    } else if (k == 2) {
        if (era != null) return null;
        const q = p;
        p = .{ @intCast(thisYear), q[0], q[1] };
    } else if (k != 3) return null;
    if (p[0] > 9999) return null;
    var y: i32 = @intCast(p[0]);
    if (era) |e| {
        if (y == 0) return null;
        y += ERAS[e].first - 1;
    }
    if (!valid(y, p[1], p[2])) return null;
    const r = days(y, p[1], p[2]);
    return r;
}
