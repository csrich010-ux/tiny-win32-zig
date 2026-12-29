// 新しい xlsx を作る (1シートだけの、いちばん簡単な形)
const std = @import("std");
const zip = @import("zip.zig");
const Alloc = std.mem.Allocator;

pub const Val = union(enum) {
    text: []const u8,
    num: []const u8, // Excel の数値の書き方そのまま
    date: f64,
    datetime: f64,
    time: f64,
};

pub const Sheet = struct {
    a: Alloc,
    x: std.ArrayList(u8) = .empty,
    row: usize = 0,
    widths: std.ArrayList(usize) = .empty,

    pub fn add(s: *Sheet, cells: []const Val) !void {
        s.row += 1;
        try s.p("<row r=\"{d}\">", .{s.row});
        for (cells, 0..) |c, i| {
            var cb: [8]u8 = undefined;
            const ref = name(&cb, i);
            const st: u8 = if (s.row == 1) 4 else 0;
            var wide: usize = 10;
            switch (c) {
                .text => |t| {
                    if (t.len == 0) continue;
                    try s.p("<c r=\"{s}{d}\" s=\"{d}\" t=\"inlineStr\"><is><t xml:space=\"preserve\">", .{ ref, s.row, st });
                    try esc(s.a, &s.x, t[0..cut(t, 32767)]);
                    try s.x.appendSlice(s.a, "</t></is></c>");
                    wide = textWidth(t);
                },
                .num => |t| {
                    try s.p("<c r=\"{s}{d}\"><v>{s}</v></c>", .{ ref, s.row, t });
                    wide = t.len;
                },
                .date => |d| try s.p("<c r=\"{s}{d}\" s=\"1\"><v>{d}</v></c>", .{ ref, s.row, d }),
                .datetime => |d| {
                    try s.p("<c r=\"{s}{d}\" s=\"2\"><v>{d}</v></c>", .{ ref, s.row, d });
                    wide = 16;
                },
                .time => |d| try s.p("<c r=\"{s}{d}\" s=\"3\"><v>{d}</v></c>", .{ ref, s.row, d }),
            }
            while (s.widths.items.len <= i) try s.widths.append(s.a, 6);
            s.widths.items[i] = @max(s.widths.items[i], @min(wide, 50));
        }
        try s.x.appendSlice(s.a, "</row>");
    }

    fn p(s: *Sheet, comptime f: []const u8, args: anytype) !void {
        var b: [160]u8 = undefined;
        try s.x.appendSlice(s.a, std.fmt.bufPrint(&b, f, args) catch return error.OutOfMemory);
    }

    pub fn finish(s: *Sheet, title: []const u8) ![]u8 {
        const a = s.a;
        var h: std.ArrayList(u8) = .empty;
        try h.appendSlice(a, HEAD ++ "<worksheet xmlns=\"" ++ NS ++ "\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>");
        if (s.widths.items.len > 0) {
            try h.appendSlice(a, "<cols>");
            for (s.widths.items, 1..) |v, i| try h.appendSlice(a, try std.fmt.allocPrint(a, "<col min=\"{d}\" max=\"{d}\" width=\"{d}\" customWidth=\"1\"/>", .{ i, i, v + 2 }));
            try h.appendSlice(a, "</cols>");
        }
        try h.appendSlice(a, "<sheetData>");
        const sheet = try std.mem.concat(a, u8, &.{ h.items, s.x.items, "</sheetData></worksheet>" });
        var wb: std.ArrayList(u8) = .empty;
        try wb.appendSlice(a, HEAD ++ "<workbook xmlns=\"" ++ NS ++ "\" xmlns:r=\"" ++ REL ++ "\"><sheets><sheet name=\"");
        try esc(a, &wb, title);
        try wb.appendSlice(a, "\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>");
        const parts = [_][2][]const u8{
            .{ "[Content_Types].xml", HEAD ++ "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>" },
            .{ "_rels/.rels", HEAD ++ "<Relationships xmlns=\"" ++ PREL ++ "\"><Relationship Id=\"rId1\" Type=\"" ++ REL ++ "/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>" },
            .{ "xl/workbook.xml", wb.items },
            .{ "xl/_rels/workbook.xml.rels", HEAD ++ "<Relationships xmlns=\"" ++ PREL ++ "\"><Relationship Id=\"rId1\" Type=\"" ++ REL ++ "/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"" ++ REL ++ "/styles\" Target=\"styles.xml\"/></Relationships>" },
            .{ "xl/styles.xml", HEAD ++ "<styleSheet xmlns=\"" ++ NS ++ "\"><numFmts count=\"3\"><numFmt numFmtId=\"164\" formatCode=\"yyyy/mm/dd\"/><numFmt numFmtId=\"165\" formatCode=\"yyyy/mm/dd\\ h:mm\"/><numFmt numFmtId=\"166\" formatCode=\"[h]:mm\"/></numFmts><fonts count=\"2\"><font><sz val=\"11\"/><name val=\"" ++ FONT ++ "\"/></font><font><b/><sz val=\"11\"/><name val=\"" ++ FONT ++ "\"/></font></fonts><fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFDCE6F1\"/></patternFill></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"5\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/><xf numFmtId=\"165\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/><xf numFmtId=\"166\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/><xf numFmtId=\"0\" fontId=\"1\" fillId=\"2\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\"/></cellXfs></styleSheet>" },
            .{ "xl/worksheets/sheet1.xml", sheet },
        };
        var es: [parts.len]zip.Entry = undefined;
        for (parts, &es) |q, *e| e.* = try zip.make(a, .{ .name = q[0], .flags = 0, .method = 8, .time = 0x21 << 16, .crc = 0, .size = 0, .attr = 0, .raw = "" }, q[1]);
        return zip.write(a, &es);
    }
};

const FONT = if (@import("lang.zig").english) "Calibri" else "MS PGothic";
const HEAD = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n";
const NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const PREL = "http://schemas.openxmlformats.org/package/2006/relationships";

fn esc(a: Alloc, o: *std.ArrayList(u8), t: []const u8) !void {
    for (t) |c| switch (c) {
        '&' => try o.appendSlice(a, "&amp;"),
        '<' => try o.appendSlice(a, "&lt;"),
        '>' => try o.appendSlice(a, "&gt;"),
        '"' => try o.appendSlice(a, "&quot;"),
        0...8, 11, 12, 14...31 => {},
        else => try o.append(a, c),
    };
}
fn cut(t: []const u8, max: usize) usize { // 文字の途中で切らない
    if (t.len <= max) return t.len;
    var n = max;
    while (n > 0 and t[n] & 0xC0 == 0x80) n -= 1;
    return n;
}
fn textWidth(t: []const u8) usize {
    var n: usize = 0;
    for (t) |c| {
        if (c == '\n') break;
        if (c < 0x80) n += 1 else if (c >= 0xC0) n += 2;
    }
    return n;
}
fn name(b: *[8]u8, col: usize) []const u8 {
    var i: usize = 8;
    var c = col + 1;
    while (c > 0) : (c = (c - 1) / 26) {
        i -= 1;
        b[i] = 'A' + @as(u8, @intCast((c - 1) % 26));
    }
    return b[i..];
}

/// CSV の1行
pub fn csvRow(a: Alloc, o: *std.ArrayList(u8), cells: []const []const u8) !void {
    for (cells, 0..) |c, i| {
        if (i > 0) try o.append(a, ',');
        if (std.mem.indexOfAny(u8, c, ",\"\r\n") == null) {
            try o.appendSlice(a, c);
        } else {
            try o.append(a, '"');
            for (c) |x| {
                if (x == '"') try o.append(a, '"');
                try o.append(a, x);
            }
            try o.append(a, '"');
        }
    }
    try o.appendSlice(a, "\r\n");
}
