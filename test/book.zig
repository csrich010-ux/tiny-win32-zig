const std = @import("std");
const book = @import("book");

test "検索の文字そろえ" {
    var ar = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer ar.deinit();
    const a = ar.allocator();
    try std.testing.expectEqualStrings("がぱう゛"[0..6], book.normed(a, "ｶﾞ　ﾊﾟ"));
    try std.testing.expectEqualStrings(book.normed(a, "髙橋 タロウ"), book.normed(a, "高橋　たろう"));
    try std.testing.expectEqualStrings("abc1x○", book.normed(a, "ＡＢc１×◯"));
}
