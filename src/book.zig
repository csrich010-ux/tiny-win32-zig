// 名簿ファイル (Excel の xlsx / xlsm と CSV) を読み書きする。
// 書き込みは「変えたセルだけ」差し替える。書式・他のシート・数式などには触らない。
const std = @import("std");
const zip = @import("zip.zig");
const Allocator = std.mem.Allocator;

pub const Error = error{ BadFile, OldExcel, NoSheet, FormulaCell, OutOfMemory };

pub const Cell = struct {
    text: []const u8 = "",
    kana: []const u8 = "", // Excel が覚えているふりがな (検索用)
    formula: bool = false,
    num: ?[]const u8 = null, // 数値ならファイルに書いてあるそのままの値
    fmt: Fmt = .{},
};

pub const Edit = struct {
    row: u32, // 0 から
    col: u32,
    val: Val,
    pub const Val = union(enum) {
        text: []const u8, // "" なら中身を消す (書式は残す)
        raw: ?[]const u8, // 元に戻す用: 元の <c ...> や CSV の欄そのまま (null = 欄が無かった)
    };
};

const Kind = enum { xlsx, csv };
const Sheet = struct { name: []const u8, path: []const u8 };

pub const Book = struct {
    a: Allocator, // このファイルを閉じるまで生きているメモリ
    kind: Kind,
    entries: []zip.Entry = &.{},
    sheets: []Sheet = &.{},
    strings: []Cell = &.{},
    dateFmt: []Fmt = &.{},
    d1904: bool = false,
    cur: usize = 0, // 開いているシート
    src: []const u8 = "", // 今のシートの XML、または CSV 全体
    grid: [][]Cell = &.{},
    ncols: u32 = 0,
    delim: u8 = ',',
    own: [2]?[]u8 = .{ null, null }, // 保存のたびに入れ替わる大きなメモリ (溜まらないように自分で返す)

    const big = std.heap.page_allocator;

    pub fn close(b: *Book) void {
        for (b.own) |o| if (o) |x| big.free(x);
        b.own = .{ null, null };
    }

    pub fn open(a: Allocator, data: []const u8, isCsv: bool) !*Book {
        const b = try a.create(Book);
        b.* = .{ .a = a, .kind = if (isCsv) .csv else .xlsx };
        if (isCsv) {
            b.src = data;
            const s = try a.alloc(Sheet, 1);
            s[0] = .{ .name = "CSV", .path = "" };
            b.sheets = s;
            b.sniffCsv();
            return b;
        }
        if (std.mem.startsWith(u8, data, "\xD0\xCF\x11\xE0")) return error.OldExcel; // xls かパスワード付き
        b.entries = try zip.read(a, data);
        try b.readWorkbook();
        return b;
    }

    pub fn fromCsv(b: *const Book) bool {
        return b.kind == .csv;
    }

    fn entry(b: *Book, name: []const u8) ?usize {
        for (b.entries, 0..) |e, i| if (std.ascii.eqlIgnoreCase(e.name, name)) return i;
        return null;
    }

    fn part(b: *Book, name: []const u8) !?[]const u8 {
        const i = b.entry(name) orelse return null;
        const x = try zip.extract(b.a, b.entries[i]);
        if (std.mem.startsWith(u8, x, "\xFF\xFE") or std.mem.startsWith(u8, x, "\xFE\xFF")) return error.BadFile;
        return x;
    }

    fn readWorkbook(b: *Book) !void {
        // 本体の場所は _rels/.rels に書いてある (たいてい xl/workbook.xml)
        var wbPath: []const u8 = "xl/workbook.xml";
        if (try b.part("_rels/.rels")) |rels| {
            var it = Xml{ .d = rels };
            while (it.next()) |t| if (t.open and t.is("Relationship")) {
                if (std.mem.endsWith(u8, t.attr("Type") orelse "", "/officeDocument")) wbPath = try resolve(b.a, "", t.attr("Target") orelse continue);
            };
        }
        const wb = (try b.part(wbPath)) orelse return error.BadFile;
        const dir = if (std.mem.lastIndexOfScalar(u8, wbPath, '/')) |i| wbPath[0..i] else "";
        const base = if (dir.len > 0) wbPath[dir.len + 1 ..] else wbPath;
        const rels = (try b.part(try std.mem.concat(b.a, u8, &.{ dir, if (dir.len > 0) "/" else "", "_rels/", base, ".rels" }))) orelse return error.BadFile;

        var sheets: std.ArrayList(Sheet) = .empty;
        var it = Xml{ .d = wb };
        while (it.next()) |t| {
            if (!t.open) continue;
            if (t.is("workbookPr")) {
                const v = t.attr("date1904") orelse "0";
                b.d1904 = std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true");
            } else if (t.is("sheet")) {
                const id = t.attrNs("id") orelse continue;
                var rt = Xml{ .d = rels };
                while (rt.next()) |r| if (r.open and r.is("Relationship") and std.mem.eql(u8, r.attr("Id") orelse "", id)) {
                    if (!std.mem.endsWith(u8, r.attr("Type") orelse "", "/worksheet")) break; // グラフシートなど
                    try sheets.append(b.a, .{
                        .name = try unescape(b.a, t.attr("name") orelse "?"),
                        .path = try resolve(b.a, dir, r.attr("Target") orelse break),
                    });
                    break;
                };
            }
        }
        if (sheets.items.len == 0) return error.NoSheet;
        b.sheets = sheets.items;

        var ssPath: ?[]const u8 = null;
        var stPath: ?[]const u8 = null;
        var rt = Xml{ .d = rels };
        while (rt.next()) |r| if (r.open and r.is("Relationship")) {
            const ty = r.attr("Type") orelse "";
            const tg = r.attr("Target") orelse continue;
            if (std.mem.endsWith(u8, ty, "/sharedStrings")) ssPath = try resolve(b.a, dir, tg);
            if (std.mem.endsWith(u8, ty, "/styles")) stPath = try resolve(b.a, dir, tg);
        };
        if (ssPath) |p| if (try b.part(p)) |x| {
            b.strings = try readStrings(b.a, x);
        };
        if (stPath) |p| if (try b.part(p)) |x| {
            b.dateFmt = try readFormats(b.a, x);
        };
    }

    pub fn loadSheet(b: *Book, i: usize) !void {
        if (b.kind == .csv) return b.parseCsv();
        const x = (try b.part(b.sheets[i].path)) orelse return error.BadFile;
        b.cur = i;
        b.src = x;
        try b.parseSheet();
    }

    pub fn get(b: *const Book, r: usize, c: usize) Cell {
        if (r >= b.grid.len or c >= b.grid[r].len) return .{};
        return b.grid[r][c];
    }

    fn setCell(b: *Book, r: usize, c: usize, v: Cell) !void {
        if (r >= b.grid.len) {
            const g = try b.a.alloc([]Cell, r + 1);
            @memcpy(g[0..b.grid.len], b.grid);
            for (g[b.grid.len..]) |*x| x.* = &.{};
            b.grid = g;
        }
        if (c >= b.grid[r].len) {
            const n = try b.a.alloc(Cell, c + 1);
            @memcpy(n[0..b.grid[r].len], b.grid[r]);
            for (n[b.grid[r].len..]) |*x| x.* = .{};
            b.grid[r] = n;
        }
        b.grid[r][c] = v;
        b.ncols = @max(b.ncols, @as(u32, @intCast(c + 1)));
    }

    // ---------------- xlsx のシート ----------------

    fn parseSheet(b: *Book) !void {
        const a = b.a;
        var rows: std.ArrayList([]Cell) = .empty;
        b.ncols = 0;
        var it = Xml{ .d = b.src };
        var row: i64 = -1;
        var col: i64 = -1;
        var cells: std.ArrayList(Cell) = .empty;
        while (it.next()) |t| {
            if (t.is("row")) {
                if (t.open) {
                    row = if (t.attr("r")) |r| (std.fmt.parseInt(i64, r, 10) catch return error.BadFile) - 1 else row + 1;
                    if (row < 0 or row >= 1048576) return error.BadFile;
                    col = -1;
                    cells = .empty;
                }
                if (!t.open or t.selfClose) {
                    // 後ろの空っぽの欄は数えない (書式だけのセルが何千列もあるファイル対策)
                    while (cells.items.len > 0 and cells.items[cells.items.len - 1].text.len == 0 and !cells.items[cells.items.len - 1].formula) _ = cells.pop();
                    if (cells.items.len > 0) {
                        while (rows.items.len <= row) try rows.append(a, &.{});
                        rows.items[@intCast(row)] = cells.items;
                        b.ncols = @max(b.ncols, @as(u32, @intCast(cells.items.len)));
                    }
                }
            } else if (t.open and t.is("c") and row >= 0) {
                col = if (t.attr("r")) |r| colOf(r) orelse return error.BadFile else col + 1;
                const style = std.fmt.parseInt(usize, t.attr("s") orelse "0", 10) catch 0;
                const ty = t.attr("t") orelse "n";
                const cell = if (t.selfClose) Cell{} else try b.readCell(&it, ty, style);
                if (cell.text.len == 0 and !cell.formula) continue;
                while (cells.items.len <= col) try cells.append(a, .{});
                cells.items[@intCast(col)] = cell;
            } else if (!t.open and t.is("sheetData")) break;
        }
        b.grid = rows.items;
    }

    fn readCell(b: *Book, it: *Xml, ty: []const u8, style: usize) !Cell {
        var out = Cell{};
        var v: []const u8 = "";
        while (it.next()) |t| {
            if (!t.open) {
                if (t.is("c")) break;
                continue;
            }
            if (t.is("f")) out.formula = true;
            if (t.is("v") and !t.selfClose) v = try unescape(b.a, it.text());
            if (t.is("is") and !t.selfClose) {
                const s = try readRich(b.a, it, "is");
                out.text = s.text;
                out.kana = s.kana;
            }
        }
        if (std.mem.eql(u8, ty, "s")) {
            const n = std.fmt.parseInt(usize, std.mem.trim(u8, v, " \r\n\t"), 10) catch return out;
            if (n < b.strings.len) {
                out.text = b.strings[n].text;
                out.kana = b.strings[n].kana;
            }
        } else if (std.mem.eql(u8, ty, "b")) {
            out.text = if (std.mem.eql(u8, v, "1")) "TRUE" else if (v.len > 0) "FALSE" else "";
        } else if (std.mem.eql(u8, ty, "n")) {
            out.text = try b.number(v, style);
            if (v.len > 0) out.num = v;
            if (style < b.dateFmt.len) out.fmt = b.dateFmt[style];
        } else if (v.len > 0) out.text = v;
        return out;
    }

    fn number(b: *Book, v: []const u8, style: usize) ![]const u8 {
        if (v.len == 0) return "";
        const f = std.fmt.parseFloat(f64, v) catch return v;
        const fm: Fmt = if (style < b.dateFmt.len) b.dateFmt[style] else .{};
        switch (fm.kind) {
            .date, .time, .datetime => return dateText(b.a, f + @as(f64, if (b.d1904) 1462 else 0), fm.kind) catch v,
            .zeros => if (f == @floor(f) and f >= 0 and f < 1e15) {
                const t = try std.fmt.allocPrint(b.a, "{d}", .{@as(u64, @intFromFloat(f))});
                if (t.len >= fm.width) return t;
                const o = try b.a.alloc(u8, fm.width);
                @memset(o, '0');
                @memcpy(o[fm.width - t.len ..], t);
                return o;
            },
            .plain => {},
        }
        // 電話番号などの大きな整数が 9.01234E+10 にならないように
        if (f == @floor(f) and @abs(f) < 1e15) return std.fmt.allocPrint(b.a, "{d}", .{@as(i64, @intFromFloat(f))});
        if (std.mem.indexOfAny(u8, v, "eE") == null and v.len <= 16) return v;
        const r = @round(f * 1e9) / 1e9; // 0.30000000000000004 → 0.3
        return std.fmt.allocPrint(b.a, "{d}", .{r});
    }

    // ---------------- 書き込み ----------------

    /// 変更後のファイル全体を作る (まだ何も確定しない)。書き込めたら commit を呼ぶ。
    pub const Change = struct { file: []const u8, src: []const u8, prev: []Edit, part: ?zip.Entry = null };

    /// a: この変更だけで使うメモリ。edits は (row, col) が重ならないこと。
    pub fn apply(b: *Book, a: Allocator, edits: []const Edit) !Change {
        const es = try a.dupe(Edit, edits);
        std.mem.sort(Edit, es, {}, struct {
            fn lt(_: void, x: Edit, y: Edit) bool {
                return if (x.row != y.row) x.row < y.row else x.col < y.col;
            }
        }.lt);
        const prev = try a.alloc(Edit, es.len);
        if (b.kind == .csv) {
            const s = try b.editCsv(a, es, prev);
            return .{ .file = s, .src = s, .prev = prev };
        }
        const s = try b.editSheet(a, es, prev);
        const ents = try a.dupe(zip.Entry, b.entries);
        const i = b.entry(b.sheets[b.cur].path) orelse return error.BadFile;
        ents[i] = try zip.make(a, ents[i], s);
        try b.recalcOnOpen(a, ents);
        return .{ .file = try zip.write(a, ents), .src = s, .prev = prev, .part = ents[i] };
    }

    /// ファイルに書けたので、手元のデータも新しくする
    pub fn commit(b: *Book, ch: Change, edits: []const Edit) !void {
        const src = try big.dupe(u8, ch.src);
        const raw: ?[]u8 = if (ch.part) |x| try big.dupe(u8, x.raw) else null;
        if (raw) |r| {
            const i = b.entry(b.sheets[b.cur].path).?;
            const name = b.entries[i].name;
            b.entries[i] = ch.part.?;
            b.entries[i].name = name;
            b.entries[i].raw = r;
        }
        b.src = src;
        b.close();
        b.own = .{ src, raw };
        for (edits) |e| try b.setCell(e.row, e.col, switch (e.val) {
            .text => |t| .{ .text = try b.a.dupe(u8, t) },
            .raw => |r| if (r) |x| try b.cellFromRaw(try b.a.dupe(u8, x)) else .{},
        });
    }

    fn cellFromRaw(b: *Book, raw: []const u8) !Cell {
        if (b.kind == .csv) return .{ .text = try unquote(b.a, raw) };
        var it = Xml{ .d = raw };
        const t = it.next() orelse return .{};
        if (t.selfClose) return .{};
        return b.readCell(&it, t.attr("t") orelse "n", std.fmt.parseInt(usize, t.attr("s") orelse "0", 10) catch 0);
    }

    fn editSheet(b: *Book, a: Allocator, es: []const Edit, prev: []Edit) ![]const u8 {
        const d = b.src;
        var out: std.ArrayList(u8) = .empty;
        try out.ensureTotalCapacity(a, d.len + es.len * 80 + 64);
        var it = Xml{ .d = d };
        var done: usize = 0; // d のここまで書き写した
        var n: usize = 0; // 次の es
        var row: i64 = -1;
        var pfx: []const u8 = "";
        var maxCol: u32 = 0;
        for (es) |e| maxCol = @max(maxCol, e.col);
        while (it.next()) |t| {
            if (t.open and t.is("dimension")) {
                // 使っている範囲を広げておく
                const ref = t.attr("ref") orelse continue;
                const last = if (std.mem.indexOfScalar(u8, ref, ':')) |i| ref[i + 1 ..] else ref;
                const lc = colOf(last) orelse continue;
                if (lc >= maxCol) continue;
                var k: usize = 0;
                while (k < last.len and std.ascii.isAlphabetic(last[k])) k += 1;
                const at = @intFromPtr(ref.ptr) - @intFromPtr(d.ptr);
                try out.appendSlice(a, d[done..at]);
                const first = if (std.mem.indexOfScalar(u8, ref, ':')) |i| ref[0..i] else ref;
                try out.appendSlice(a, first);
                try out.append(a, ':');
                try colName(a, &out, maxCol);
                try out.appendSlice(a, last[k..]);
                done = at + ref.len;
            } else if (t.is("sheetData")) {
                pfx = t.prefix();
                if (!t.open or t.selfClose) {
                    // 残りの行は最後に足す
                    try out.appendSlice(a, d[done..t.start]);
                    done = t.start;
                    if (t.selfClose and n < es.len) {
                        try tag(a, &out, "<", pfx, "sheetData>");
                    }
                    while (n < es.len) try newRow(a, &out, pfx, es, prev, &n);
                    if (t.selfClose and es.len > 0 and out.items[out.items.len - 1] == '>') {
                        try tag(a, &out, "</", pfx, "sheetData>");
                        done = t.end;
                    }
                    break;
                }
            } else if (t.open and t.is("row")) {
                row = if (t.attr("r")) |r| (std.fmt.parseInt(i64, r, 10) catch return error.BadFile) - 1 else row + 1;
                if (n >= es.len) {
                    // もう直す所はない。閉じタグまで飛ばす必要もない
                    break;
                }
                if (es[n].row < row) {
                    try out.appendSlice(a, d[done..t.start]);
                    done = t.start;
                    while (n < es.len and es[n].row < row) try newRow(a, &out, pfx, es, prev, &n);
                }
                if (n >= es.len or es[n].row != row) continue;
                // 行の開きタグ (spans は合わなくなるので外す)
                try out.appendSlice(a, d[done..t.start]);
                done = t.end;
                try openRow(a, &out, d[t.start..t.end], t.selfClose);
                var leftStyle: ?[]const u8 = null;
                if (!t.selfClose) {
                    var col: i64 = -1;
                    while (it.next()) |c| {
                        if (!c.open and c.is("row")) {
                            try out.appendSlice(a, d[done..c.start]);
                            done = c.start;
                            break;
                        }
                        if (!(c.open and c.is("c"))) continue;
                        col = if (c.attr("r")) |r| colOf(r) orelse return error.BadFile else col + 1;
                        if (n < es.len and es[n].row == row and es[n].col < col) {
                            try out.appendSlice(a, d[done..c.start]);
                            done = c.start;
                            while (n < es.len and es[n].row == row and es[n].col < col) : (n += 1) {
                                prev[n] = .{ .row = es[n].row, .col = es[n].col, .val = .{ .raw = null } };
                                try writeCell(a, &out, pfx, es[n], leftStyle);
                            }
                        }
                        // セルの終わりまで進む
                        var end = c.end;
                        var hasF = false;
                        if (!c.selfClose) while (it.next()) |x| {
                            if (x.open and x.is("f")) hasF = true;
                            if (!x.open and x.is("c")) {
                                end = x.end;
                                break;
                            }
                        };
                        if (n < es.len and es[n].row == row and es[n].col == col) {
                            // 数式を消すと calcChain と食い違って「修復」と言われるので触らない
                            if (hasF) return error.FormulaCell;
                            try out.appendSlice(a, d[done..c.start]);
                            done = end;
                            prev[n] = .{ .row = es[n].row, .col = es[n].col, .val = .{ .raw = d[c.start..end] } };
                            try writeCell(a, &out, pfx, es[n], c.attr("s"));
                            n += 1;
                        }
                        leftStyle = c.attr("s");
                    }
                }
                while (n < es.len and es[n].row == row) : (n += 1) {
                    prev[n] = .{ .row = es[n].row, .col = es[n].col, .val = .{ .raw = null } };
                    try writeCell(a, &out, pfx, es[n], leftStyle);
                }
                if (t.selfClose) try tag(a, &out, "</", pfx, "row>");
            }
        }
        if (n < es.len) return error.BadFile;
        try out.appendSlice(a, d[done..]);
        return out.items;
    }

    /// 出席数を数える数式 (COUNTIF など) があるかもしれないので、Excel が開いたときに計算し直させる
    fn recalcOnOpen(b: *Book, a: Allocator, ents: []zip.Entry) !void {
        const i = b.entry("xl/calcChain.xml") orelse return; // 数式が無いファイル
        _ = i;
        const w = b.entry("xl/workbook.xml") orelse return;
        const x = try zip.extract(a, ents[w]);
        var it = Xml{ .d = x };
        while (it.next()) |t| if (t.open and t.is("calcPr")) {
            if (t.attr("fullCalcOnLoad") != null) return;
            const at = t.end - @as(usize, if (t.selfClose) 2 else 1);
            ents[w] = try zip.make(a, ents[w], try std.mem.concat(a, u8, &.{ x[0..at], " fullCalcOnLoad=\"1\"", x[at..] }));
            return;
        };
    }

    // ---------------- CSV ----------------

    fn sniffCsv(b: *Book) void {
        const end = std.mem.indexOfScalar(u8, b.src, '\n') orelse b.src.len;
        const l = b.src[0..end];
        if (std.mem.count(u8, l, "\t") > std.mem.count(u8, l, ",")) b.delim = '\t';
        if (std.mem.count(u8, l, ";") > std.mem.count(u8, l, ",") and b.delim == ',') b.delim = ';';
    }

    const Field = struct { s: usize, e: usize, last: bool };

    /// p から1つ分の欄を読む。last なら行の終わり (e は改行の手前)
    fn field(b: *const Book, p: usize) Field {
        const d = b.src;
        var i = p;
        if (i < d.len and d[i] == '"') {
            i += 1;
            while (i < d.len) : (i += 1) if (d[i] == '"') {
                if (i + 1 < d.len and d[i + 1] == '"') i += 1 else break;
            };
        }
        while (i < d.len and d[i] != b.delim and d[i] != '\n' and d[i] != '\r') i += 1;
        return .{ .s = p, .e = i, .last = i >= d.len or d[i] != b.delim };
    }

    fn afterEol(b: *const Book, p: usize) usize {
        const d = b.src;
        if (p < d.len and d[p] == '\r') return if (p + 1 < d.len and d[p + 1] == '\n') p + 2 else p + 1;
        return @min(p + 1, d.len);
    }

    fn parseCsv(b: *Book) !void {
        var rows: std.ArrayList([]Cell) = .empty;
        var p: usize = 0;
        b.ncols = 0;
        while (p < b.src.len) {
            var cells: std.ArrayList(Cell) = .empty;
            while (true) {
                const f = b.field(p);
                try cells.append(b.a, .{ .text = try unquote(b.a, b.src[f.s..f.e]) });
                if (f.last) {
                    p = b.afterEol(f.e);
                    break;
                }
                p = f.e + 1;
            }
            while (cells.items.len > 0 and cells.items[cells.items.len - 1].text.len == 0) _ = cells.pop();
            b.ncols = @max(b.ncols, @as(u32, @intCast(cells.items.len)));
            try rows.append(b.a, cells.items);
        }
        b.grid = rows.items;
    }

    fn editCsv(b: *Book, a: Allocator, es: []const Edit, prev: []Edit) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var p: usize = 0;
        var n: usize = 0;
        var row: u32 = 0;
        while (p < b.src.len) : (row += 1) {
            var col: u32 = 0;
            while (true) : (col += 1) {
                const f = b.field(p);
                if (n < es.len and es[n].row == row and es[n].col == col) {
                    prev[n] = .{ .row = row, .col = col, .val = .{ .raw = b.src[f.s..f.e] } };
                    try b.csvVal(a, &out, es[n].val);
                    n += 1;
                } else try out.appendSlice(a, b.src[f.s..f.e]);
                if (f.last) {
                    // 足りない欄は区切りを足して伸ばす
                    while (n < es.len and es[n].row == row) : (n += 1) {
                        prev[n] = .{ .row = row, .col = es[n].col, .val = .{ .raw = "" } };
                        while (col < es[n].col) : (col += 1) try out.append(a, b.delim);
                        try b.csvVal(a, &out, es[n].val);
                    }
                    p = b.afterEol(f.e);
                    try out.appendSlice(a, b.src[f.e..p]);
                    break;
                }
                try out.append(a, b.delim);
                p = f.e + 1;
            }
        }
        if (n < es.len) return error.BadFile;
        return out.items;
    }

    fn csvVal(b: *const Book, a: Allocator, out: *std.ArrayList(u8), v: Edit.Val) !void {
        const t = switch (v) {
            .raw => |r| return out.appendSlice(a, r orelse ""),
            .text => |t| t,
        };
        if (std.mem.indexOfAny(u8, t, &.{ b.delim, '"', '\n', '\r' }) == null) return out.appendSlice(a, t);
        try out.append(a, '"');
        for (t) |c| {
            if (c == '"') try out.append(a, '"');
            try out.append(a, c);
        }
        try out.append(a, '"');
    }
};

fn unquote(a: Allocator, f: []const u8) ![]const u8 {
    if (f.len < 2 or f[0] != '"') return f;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 1;
    while (i < f.len) : (i += 1) {
        if (f[i] == '"') {
            if (i + 1 < f.len and f[i + 1] == '"') i += 1 else {
                try out.appendSlice(a, f[i + 1 ..]);
                break;
            }
        }
        try out.append(a, f[i]);
    }
    return out.items;
}

// =====================================================================
//  セルを書く
// =====================================================================

fn tag(a: Allocator, out: *std.ArrayList(u8), lead: []const u8, pfx: []const u8, name: []const u8) !void {
    try out.appendSlice(a, lead);
    try out.appendSlice(a, pfx);
    try out.appendSlice(a, name);
}

fn colName(a: Allocator, out: *std.ArrayList(u8), col: u32) !void {
    var b: [8]u8 = undefined;
    var i: usize = b.len;
    var c = col + 1;
    while (c > 0) : (c = (c - 1) / 26) {
        i -= 1;
        b[i] = 'A' + @as(u8, @intCast((c - 1) % 26));
    }
    try out.appendSlice(a, b[i..]);
}

/// "AB12" → 27
fn colOf(ref: []const u8) ?u32 {
    var v: u32 = 0;
    for (ref) |ch| {
        const c = std.ascii.toUpper(ch);
        if (c < 'A' or c > 'Z') break;
        v = v * 26 + (c - 'A' + 1);
        if (v > 16384) return null;
    }
    return if (v == 0) null else v - 1;
}

/// 数字だけの記号 (1 / 0 など) は、合計できるように数値として書く
fn isNumber(t: []const u8) bool {
    if (t.len == 0 or t.len > 9 or (t[0] == '0' and t.len > 1)) return false;
    for (t) |c| if (c < '0' or c > '9') return false;
    return true;
}

fn writeCell(a: Allocator, out: *std.ArrayList(u8), pfx: []const u8, e: Edit, style: ?[]const u8) !void {
    const t = switch (e.val) {
        .raw => |r| return out.appendSlice(a, r orelse ""),
        .text => |t| t,
    };
    try tag(a, out, "<", pfx, "c r=\"");
    try colName(a, out, e.col);
    var nb: [16]u8 = undefined;
    try out.appendSlice(a, std.fmt.bufPrint(&nb, "{d}\"", .{e.row + 1}) catch unreachable);
    if (style) |s| {
        try out.appendSlice(a, " s=\"");
        try out.appendSlice(a, s);
        try out.append(a, '"');
    }
    if (t.len == 0) return out.appendSlice(a, "/>");
    if (isNumber(t)) {
        try tag(a, out, "><", pfx, "v>");
        try out.appendSlice(a, t);
        try tag(a, out, "</", pfx, "v></");
    } else {
        try tag(a, out, " t=\"inlineStr\"><", pfx, "is><");
        try out.appendSlice(a, pfx);
        try out.appendSlice(a, "t xml:space=\"preserve\">");
        for (t) |c| switch (c) {
            '&' => try out.appendSlice(a, "&amp;"),
            '<' => try out.appendSlice(a, "&lt;"),
            '>' => try out.appendSlice(a, "&gt;"),
            0...8, 11, 12, 14...31 => {}, // XML に書けない文字
            else => try out.append(a, c),
        };
        try tag(a, out, "</", pfx, "t></");
        try tag(a, out, "", pfx, "is></");
    }
    try tag(a, out, "", pfx, "c>");
}

fn openRow(a: Allocator, out: *std.ArrayList(u8), t: []const u8, selfClose: bool) !void {
    var s = t;
    if (std.mem.indexOf(u8, t, " spans=\"")) |i| {
        const e = std.mem.indexOfScalarPos(u8, t, i + 8, '"') orelse t.len - 1;
        s = try std.mem.concat(a, u8, &.{ t[0..i], t[e + 1 ..] });
    }
    if (!selfClose) return out.appendSlice(a, s);
    try out.appendSlice(a, std.mem.trimEnd(u8, s[0 .. s.len - 2], " "));
    try out.append(a, '>');
}

fn newRow(a: Allocator, out: *std.ArrayList(u8), pfx: []const u8, es: []const Edit, prev: []Edit, n: *usize) !void {
    const r = es[n.*].row;
    try tag(a, out, "<", pfx, "row r=\"");
    var nb: [16]u8 = undefined;
    try out.appendSlice(a, std.fmt.bufPrint(&nb, "{d}\">", .{r + 1}) catch unreachable);
    while (n.* < es.len and es[n.*].row == r) : (n.* += 1) {
        prev[n.*] = .{ .row = r, .col = es[n.*].col, .val = .{ .raw = null } };
        try writeCell(a, out, pfx, es[n.*], null);
    }
    try tag(a, out, "</", pfx, "row>");
}

// =====================================================================
//  XML を上から順に読むだけのもの
// =====================================================================

const Tag = struct {
    name: []const u8, // 名前空間つき
    body: []const u8, // 属性の部分
    open: bool,
    selfClose: bool,
    start: usize,
    end: usize,

    fn local(t: Tag) []const u8 {
        return if (std.mem.indexOfScalar(u8, t.name, ':')) |i| t.name[i + 1 ..] else t.name;
    }
    fn prefix(t: Tag) []const u8 {
        return if (std.mem.indexOfScalar(u8, t.name, ':')) |i| t.name[0 .. i + 1] else "";
    }
    fn is(t: Tag, n: []const u8) bool {
        return std.mem.eql(u8, t.local(), n);
    }
    fn attr(t: Tag, n: []const u8) ?[]const u8 {
        return t.find(n, false);
    }
    fn attrNs(t: Tag, n: []const u8) ?[]const u8 { // r:id のような、接頭辞つきのもの
        return t.find(n, true);
    }
    fn find(t: Tag, n: []const u8, ns: bool) ?[]const u8 {
        const b = t.body;
        var i: usize = 0;
        while (i < b.len) {
            while (i < b.len and std.ascii.isWhitespace(b[i])) i += 1;
            const s = i;
            while (i < b.len and b[i] != '=' and !std.ascii.isWhitespace(b[i])) i += 1;
            var k = b[s..i];
            while (i < b.len and b[i] != '"' and b[i] != '\'') i += 1;
            if (i >= b.len) return null;
            const q = b[i];
            const e = std.mem.indexOfScalarPos(u8, b, i + 1, q) orelse return null;
            if (ns) {
                if (std.mem.indexOfScalar(u8, k, ':')) |c| k = k[c + 1 ..] else k = "";
            }
            if (std.mem.eql(u8, k, n)) return b[i + 1 .. e];
            i = e + 1;
        }
        return null;
    }
};

const Xml = struct {
    d: []const u8,
    p: usize = 0,

    fn next(x: *Xml) ?Tag {
        while (std.mem.indexOfScalarPos(u8, x.d, x.p, '<')) |s| {
            const r = x.d[s..];
            if (std.mem.startsWith(u8, r, "<!--")) {
                x.p = (std.mem.indexOfPos(u8, x.d, s, "-->") orelse return null) + 3;
                continue;
            }
            if (std.mem.startsWith(u8, r, "<![CDATA[")) {
                x.p = (std.mem.indexOfPos(u8, x.d, s, "]]>") orelse return null) + 3;
                continue;
            }
            // 属性の中に > があってもいいように、引用符の中は飛ばす
            var e = s + 1;
            var q: u8 = 0;
            while (e < x.d.len) : (e += 1) {
                const c = x.d[e];
                if (q != 0) {
                    if (c == q) q = 0;
                } else if (c == '"' or c == '\'') q = c else if (c == '>') break;
            }
            if (e >= x.d.len) return null;
            x.p = e + 1;
            if (r[1] == '?' or r[1] == '!') continue;
            const close = r[1] == '/';
            const self = x.d[e - 1] == '/' and !close;
            const in = x.d[s + 1 + @as(usize, @intFromBool(close)) .. e - @as(usize, @intFromBool(self))];
            var n: usize = 0;
            while (n < in.len and !std.ascii.isWhitespace(in[n])) n += 1;
            return .{ .name = in[0..n], .body = in[n..], .open = !close, .selfClose = self, .start = s, .end = e + 1 };
        }
        return null;
    }

    /// 今のタグの直後の文字
    fn text(x: *Xml) []const u8 {
        const e = std.mem.indexOfScalarPos(u8, x.d, x.p, '<') orelse x.d.len;
        return x.d[x.p..e];
    }
};

fn unescape(a: Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') if (std.mem.indexOfScalarPos(u8, s, i, ';')) |e| {
            const n = s[i + 1 .. e];
            const known = [_]struct { []const u8, u8 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "quot", '"' }, .{ "apos", '\'' } };
            var cp: ?u21 = null;
            for (known) |k| if (std.mem.eql(u8, k[0], n)) {
                cp = k[1];
            };
            if (n.len > 1 and n[0] == '#') cp = if (n[1] == 'x' or n[1] == 'X') std.fmt.parseInt(u21, n[2..], 16) catch null else std.fmt.parseInt(u21, n[1..], 10) catch null;
            if (cp) |c| {
                var u: [4]u8 = undefined;
                const l = std.unicode.utf8Encode(c, &u) catch 0;
                try out.appendSlice(a, u[0..l]);
                i = e + 1;
                continue;
            }
        };
        try out.append(a, s[i]);
        i += 1;
    }
    return out.items;
}

/// 飾り文字つきの文字列をつなげる。<rPh> はふりがななので別にする。
fn readRich(a: Allocator, it: *Xml, end: []const u8) !Cell {
    var text: std.ArrayList(u8) = .empty;
    var kana: std.ArrayList(u8) = .empty;
    var ph = false;
    while (it.next()) |t| {
        if (!t.open and t.is(end)) break;
        if (t.is("rPh")) ph = t.open and !t.selfClose;
        if (t.open and !t.selfClose and t.is("t")) try (if (ph) &kana else &text).appendSlice(a, try unescape(a, it.text()));
    }
    return .{ .text = text.items, .kana = kana.items };
}

fn readStrings(a: Allocator, x: []const u8) ![]Cell {
    var out: std.ArrayList(Cell) = .empty;
    var it = Xml{ .d = x };
    while (it.next()) |t| if (t.open and t.is("si")) {
        try out.append(a, if (t.selfClose) .{} else try readRich(a, &it, "si"));
    };
    return out.items;
}

/// "../x/y.xml" や "/xl/y.xml" を zip の中の名前に直す
fn resolve(a: Allocator, dir: []const u8, target: []const u8) ![]const u8 {
    if (target.len > 0 and target[0] == '/') return target[1..];
    var d = dir;
    var t = target;
    while (std.mem.startsWith(u8, t, "../")) {
        t = t[3..];
        d = if (std.mem.lastIndexOfScalar(u8, d, '/')) |i| d[0..i] else "";
    }
    if (std.mem.startsWith(u8, t, "./")) t = t[2..];
    return std.mem.concat(a, u8, &.{ d, if (d.len > 0) "/" else "", t });
}

// =====================================================================
//  日付などの表示形式
// =====================================================================

pub const Kind2 = enum { plain, date, time, datetime, zeros };
pub const Fmt = struct {
    kind: Kind2 = .plain,
    width: usize = 0,
};

fn classify(id: u32, code: ?[]const u8) Fmt {
    if (code) |c| {
        var n: usize = 0;
        for (c) |ch| {
            if (ch == '0') n += 1;
        }
        if (n == c.len and n > 1) return .{ .kind = .zeros, .width = n };
        if (has(c, "General") or std.mem.eql(u8, c, "@")) return .{};
        var date = false;
        var time = false;
        var i: usize = 0;
        while (i < c.len and c[i] != ';') : (i += 1) switch (c[i]) {
            '"' => i = std.mem.indexOfScalarPos(u8, c, i + 1, '"') orelse c.len,
            '\\', '_', '*' => i += 1,
            '[' => {
                const e = std.mem.indexOfScalarPos(u8, c, i + 1, ']') orelse c.len;
                if (e == i + 2 and std.mem.indexOfScalar(u8, "hHmMsS", c[i + 1]) != null) time = true;
                i = e;
            },
            'y', 'Y', 'd', 'D', 'e', 'g' => date = true,
            'h', 'H', 's', 'S' => time = true,
            'E', '#', '0', '?' => if (!time and !date) return .{},
            else => {},
        };
        if (!date and !time) for (c) |ch| if (ch == 'm' or ch == 'M') {
            date = true;
        };
        return .{ .kind = if (date and time) .datetime else if (date) .date else if (time) .time else .plain };
    }
    return switch (id) {
        14...17, 27...31, 34...36, 50...54, 57, 58 => .{ .kind = .date },
        18...21, 32, 33, 45...47, 55, 56 => .{ .kind = .time },
        22 => .{ .kind = .datetime },
        else => .{},
    };
}

fn readFormats(a: Allocator, x: []const u8) ![]Fmt {
    var codes = std.AutoHashMap(u32, []const u8).init(a);
    var out: std.ArrayList(Fmt) = .empty;
    var it = Xml{ .d = x };
    var in = false;
    while (it.next()) |t| {
        if (t.is("cellXfs")) in = t.open and !t.selfClose;
        if (!t.open) continue;
        const id = std.fmt.parseInt(u32, t.attr("numFmtId") orelse continue, 10) catch 0;
        if (t.is("numFmt")) try codes.put(id, try unescape(a, t.attr("formatCode") orelse ""));
        if (in and t.is("xf")) try out.append(a, classify(id, codes.get(id)));
    }
    return out.items;
}

pub fn dateText(a: Allocator, serial: f64, kind: anytype) ![]const u8 {
    if (serial < 0 or serial > 2958466) return error.BadFile;
    var days: i64 = @intFromFloat(@floor(serial));
    var sec: i64 = @intFromFloat(@round((serial - @floor(serial)) * 86400));
    if (sec >= 86400) {
        sec = 0;
        days += 1;
    }
    const hh: u32 = @intCast(@divTrunc(sec, 3600));
    const mm: u32 = @intCast(@mod(@divTrunc(sec, 60), 60));
    if (kind == .time) return std.fmt.allocPrint(a, "{d}:{d:0>2}", .{ hh, mm });
    if (days < 60) days += 1; // Excel は 1900/2/29 があると思っている
    // 1899-12-30 からの日数 → 年月日
    const z = days - 25569 + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d: u32 = @intCast(doy - @divFloor(153 * mp + 2, 5) + 1);
    const m: u32 = @intCast(if (mp < 10) mp + 3 else mp - 9);
    const y: u32 = @intCast(yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0));
    if (kind == .date) return std.fmt.allocPrint(a, "{d}/{d:0>2}/{d:0>2}", .{ y, m, d });
    return std.fmt.allocPrint(a, "{d}/{d:0>2}/{d:0>2} {d}:{d:0>2}", .{ y, m, d, hh, mm });
}

// =====================================================================
//  名簿として見る
// =====================================================================

/// 見出しの行を当てる。上に「○○会 名簿」のような題名があっても飛ばす。
pub fn guessHeader(b: *const Book) u32 {
    const n = @min(b.grid.len, 30);
    var most: usize = 0;
    for (b.grid[0..n]) |r| most = @max(most, filled(r));
    for (b.grid[0..n], 0..) |r, i| if (filled(r) > 0 and filled(r) * 5 >= most * 3) return @intCast(i);
    return 0;
}

fn filled(r: []const Cell) usize {
    var n: usize = 0;
    for (r) |c| {
        if (c.text.len > 0) n += 1;
    }
    return n;
}

pub fn isEmptyRow(r: []const Cell) bool {
    return filled(r) == 0;
}

/// 出欠を書く列を見出しの名前から当てる
pub fn guessColumn(b: *const Book, header: u32) ?u32 {
    if (header >= b.grid.len) return null;
    const words = [_][]const u8{ "出欠", "出席", "出缺", "参加", "受付", "출석", "출결", "참석", "attend", "present", "status" };
    for (words) |w| for (b.grid[header], 0..) |c, i| {
        if (has(c.text, w)) return @intCast(i);
    };
    return null;
}

/// 検索のために文字をそろえる。
/// 全角半角・大文字小文字・ひらがなカタカナ・空白・よくある異体字 (髙/高 など) の違いをなくす。
pub fn norm(a: Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    var i: usize = 0;
    while (i < s.len) {
        const n = std.unicode.utf8ByteSequenceLength(s[i]) catch 1;
        if (i + n > s.len) break;
        var c: u21 = std.unicode.utf8Decode(s[i .. i + n]) catch s[i];
        i += n;
        if (c <= ' ' or c == 0x3000 or c == 0xA0) continue;
        if (c >= 0xFF01 and c <= 0xFF5E) c -= 0xFEE0;
        if (c >= 0xFF61 and c <= 0xFF9F) {
            const half = [_]u21{ '。', '「', '」', '、', '・', 'ヲ', 'ァ', 'ィ', 'ゥ', 'ェ', 'ォ', 'ャ', 'ュ', 'ョ', 'ッ', 'ー', 'ア', 'イ', 'ウ', 'エ', 'オ', 'カ', 'キ', 'ク', 'ケ', 'コ', 'サ', 'シ', 'ス', 'セ', 'ソ', 'タ', 'チ', 'ツ', 'テ', 'ト', 'ナ', 'ニ', 'ヌ', 'ネ', 'ノ', 'ハ', 'ヒ', 'フ', 'ヘ', 'ホ', 'マ', 'ミ', 'ム', 'メ', 'モ', 'ヤ', 'ユ', 'ヨ', 'ラ', 'リ', 'ル', 'レ', 'ロ', 'ワ', 'ン', '゛', '゜' };
            c = half[c - 0xFF61];
            // 濁点・半濁点は後ろの1文字
            if (i + 3 <= s.len and s[i] == 0xEF and s[i + 1] == 0xBE) {
                if (s[i + 2] == 0x9E and (c == 'ウ' or (c >= 'カ' and c <= 'ホ'))) {
                    c = if (c == 'ウ') 'ヴ' else c + 1;
                    i += 3;
                } else if (s[i + 2] == 0x9F and c >= 'ハ' and c <= 'ホ') {
                    c += 2;
                    i += 3;
                }
            }
        }
        if (c < 128) c = std.ascii.toLower(@intCast(c));
        if (c >= 'ァ' and c <= 'ヶ') c -= 0x60;
        c = switch (c) {
            '髙' => '高',
            '﨑', '嵜' => '崎',
            '濵', '濱' => '浜',
            '邊', '邉' => '辺',
            '齋', '齊', '斉' => '斎',
            '澤' => '沢',
            '廣' => '広',
            '櫻' => '桜',
            '嶋', '嶌' => '島',
            '德' => '徳',
            '國' => '国',
            '眞' => '真',
            '惠' => '恵',
            '龍' => '竜',
            '瀨' => '瀬',
            '槇' => '槙',
            '冨' => '富',
            '栁' => '柳',
            '〇', '◯', '◎' => '○',
            '×', '✕', '✖', '╳', '❌' => 'x',
            '―', '‐', '−', '–', '—' => '-',
            else => c,
        };
        var u: [4]u8 = undefined;
        const l = std.unicode.utf8Encode(c, &u) catch continue;
        try out.appendSlice(a, u[0..l]);
    }
}

pub fn normed(a: Allocator, s: []const u8) []const u8 {
    var o: std.ArrayList(u8) = .empty;
    norm(a, &o, s) catch {};
    return o.items;
}

fn has(s: []const u8, w: []const u8) bool {
    var i: usize = 0;
    while (i + w.len <= s.len) : (i += 1) if (std.ascii.eqlIgnoreCase(s[i .. i + w.len], w)) return true;
    return false;
}
