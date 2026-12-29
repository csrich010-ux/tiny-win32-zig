const std = @import("std");
const cal = @import("cal");

test "読み方" {
    const e = std.testing.expectEqual;
    const d = cal.days(2026, 12, 28);
    for ([_][]const u8{ "2026/12/28", "20261228", "R8.12.28", "r8/12/28", "令和8年12月28日", "２０２６年１２月２８日（月）", "2026-12-28", "12/28", "R081228", " 2026 12 28 " }) |t| try e(d, cal.parse(t, 2026));
    try e(cal.days(2019, 5, 1), cal.parse("令和元年5月1日", 2026));
    try e(cal.days(1985, 4, 1), cal.parse("S60.4.1", 2026));
    for ([_][]const u8{ "", "2026/2/29", "abc", "2026", "13/1", "2026/1/1/1" }) |t| try e(null, cal.parse(t, 2026));
    try e(cal.days(2024, 2, 29), cal.addMonths(cal.days(2024, 1, 31), 1));
    var b: [64]u8 = undefined;
    try std.testing.expectEqualStrings("平成31年4月30日", cal.wareki(&b, cal.days(2019, 4, 30)));
    try std.testing.expectEqualStrings("昭和64年1月7日", cal.wareki(&b, cal.days(1989, 1, 7)));
}
