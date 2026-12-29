// Excel・CSV まとめ
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const book = @import("book.zig");
const enc = @import("enc.zig");
const xl = @import("xlsxw.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const File = struct { path: Str, note: [:0]const u16 = L(""), rows: usize = 0, bad: bool = false };
var files: std.ArrayList(File) = .empty;
var list = app.List{ .text = &cell, .color = &color };
var cSheet: w.HANDLE = 0;
var cHead: w.HANDLE = 0;
var cName: w.HANDLE = 0;
var allSheets = false;
var headMode: usize = 0;
var addName = true;
var out: Str = L("");
var excel = true;
var failed: ?[:0]const u16 = null;
var nRows: usize = 0;
var nCols: usize = 0;
const EXTS = [_]Str{ L(".xlsx"), L(".xlsm"), L(".csv"), L(".tsv"), L(".txt") };

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    return app.run(.{
        .name = L("Excel・CSVまとめ"),
        .sub = L("～ バラバラの表を1つの表にします ～"),
        .width = 640,
        .height = 480,
        .resize = true,
        .menu = &.{.{ 101, L("ファイルを追加(&O)...") }},
        .help = L("1. まとめたい Excel や CSV を、この画面に落とします。（フォルダでも OK）\n2. 「Excel にまとめる」か「CSV にまとめる」を押します。\n\n・見出しの名前が同じ列は、並び順が違っていても同じ列にまとまります。\n・片方にしかない列は、右側に追加されます。\n・「見出しなし」にすると、上から順番にそのままつなげます。\n・上にある題名の行は自動で飛ばします。\n・数式は、計算結果の値だけがまとまります。色や罫線は付きません。\n・1つだけ入れれば、Excel ⇔ CSV の変換にも使えます。\n・元のファイルは変わりません。\n・古い .xls とパスワード付きは読めません（.xlsx で保存し直してください）。"),
        .about = app.about("Excel・CSVまとめ", "たくさんの Excel や CSV を1つの表にまとめるソフトです。\nExcel が入っていなくても動きます。"),
        .build = &build,
        .command = &command,
        .drop = &add,
    });
}

fn build() void {
    app.group(L(" まとめ方 "), 8, 60, 624, 52, .wide);
    cHead = app.combo(&.{ L("見出しの名前で列を合わせる"), L("見出しなし（そのままつなげる）") }, 0, 20, 79, 210, 110, .lt);
    cSheet = app.combo(&.{ L("1枚目のシートだけ"), L("全部のシート") }, 0, 240, 79, 150, 111, .lt);
    cName = app.check(L("左端に元のファイル名を付ける"), 404, 82, 200, 112, true, .lt);
    list.create(&.{ .{ L("ファイル"), 240 }, .{ L("行数"), 60 }, .{ L("結果"), 200 }, .{ L("フォルダ"), 160 } }, 8, 120, 624, 262, 200, .full);
    _ = app.button(L("追加(&O)..."), 8, 388, 80, 26, 101, .lb);
    _ = app.button(L("上へ"), 94, 388, 50, 26, 105, .lb);
    _ = app.button(L("下へ"), 148, 388, 50, 26, 106, .lb);
    _ = app.button(L("選んだ行を外す"), 204, 388, 100, 26, 107, .lb);
    _ = app.button(L("空にする"), 310, 388, 70, 26, 108, .lb);
    _ = app.bigButton(L("Excel にまとめる(&S)..."), 8, 420, 170, 32, 102, .lb);
    _ = app.button(L("CSV にまとめる(&V)..."), 184, 420, 140, 32, 103, .lb);
    app.progress(334, 427, 200, .wideb);
    _ = app.button(L("中止"), 550, 420, 82, 32, 109, .rb);
    app.status("まとめたいファイルをここに落としてください", .{});
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    switch (id) {
        101 => add(app.openFiles(m.a(), L("まとめるファイルを選んでください"), L("Excel / CSV\x00*.xlsx;*.xlsm;*.csv;*.tsv;*.txt\x00"), true)),
        102 => go(true),
        103 => go(false),
        105, 106 => if (list.first()) |i| {
            const j = if (id == 105) (if (i == 0) return else i - 1) else (if (i + 1 >= files.items.len) return else i + 1);
            std.mem.swap(File, &files.items[i], &files.items[j]);
            list.select(-1, false);
            list.select(@intCast(j), true);
            list.redraw();
        },
        107 => {
            var i: i32 = @intCast(files.items.len);
            while (i > 0) {
                i -= 1;
                if (list.next(i - 1) == i) _ = files.orderedRemove(@intCast(i));
            }
            list.select(-1, false);
            show();
        },
        108 => {
            files.clearRetainingCapacity();
            show();
        },
        109 => app.stop(),
        else => {},
    }
}

fn show() void {
    list.setCount(files.items.len);
    app.status("{d} 個のファイル", .{files.items.len});
}

fn add(p: []Str) void {
    const a = app.perm.allocator();
    next: for (app.gather(a, p, &EXTS)) |x| {
        const b = ui.baseName(x);
        if (b.len > 1 and b[0] == '~' and b[1] == '$') continue; // Excel が開いている印のファイル
        for (files.items) |f| if (ui.eqlIgnoreCase(f.path, x)) continue :next;
        files.append(app.gpa, .{ .path = a.dupe(u16, x) catch continue }) catch {};
    }
    show();
}

fn go(e: bool) void {
    if (files.items.len == 0) return app.warn("まとめるファイルを追加してください。", .{});
    const a = app.perm.allocator();
    out = (if (e) app.saveFile(a, L("まとめた表の保存先"), L("Excel ブック (*.xlsx)\x00*.xlsx\x00"), L("xlsx"), L("まとめ.xlsx")) else app.saveFile(a, L("まとめた表の保存先"), L("CSV (*.csv)\x00*.csv\x00"), L("csv"), L("まとめ.csv"))) orelse return;
    for (files.items) |f| if (ui.eqlIgnoreCase(f.path, out)) return app.err("元のファイルと同じ名前には保存できません。\n別の名前にしてください。", .{});
    excel = e;
    allSheets = app.sel(cSheet) == 1;
    headMode = app.sel(cHead);
    addName = app.on(cName);
    app.status("まとめています...", .{});
    app.start(&work, &done, 109);
}

fn work() void {
    failed = null;
    run() catch |e| {
        failed = switch (e) {
            error.Locked, error.WriteFailed => L("保存できませんでした。\nExcel で開いているときは、閉じてからもう一度お試しください。"),
            error.TooMany => L("Excel の上限（1,048,576 行 × 16,384 列）を超えています。\nCSV でまとめてください。"),
            else => L("メモリが足りません。"),
        };
    };
}

fn val(c: book.Cell, a: app.Alloc) xl.Val {
    if (c.num) |n| switch (c.fmt.kind) {
        .plain => return .{ .num = n },
        .zeros => return .{ .text = c.text }, // 00001 の 0 が消えないように文字にする
        else => {
            _ = a;
            const f = std.fmt.parseFloat(f64, n) catch return .{ .text = c.text };
            return switch (c.fmt.kind) {
                .date => .{ .date = f },
                .time => .{ .time = f },
                else => .{ .datetime = f },
            };
        },
    };
    // CSV の数字は、Excel で計算できるように数値にする (0123 や電話番号は文字のまま)
    if (!c.formula and plainNum(c.text)) return .{ .num = c.text };
    return .{ .text = c.text };
}

fn plainNum(t: []const u8) bool {
    if (!csvNow) return false; // Excel で文字にしてある数字は、文字のまま
    const s = if (t.len > 1 and t[0] == '-') t[1..] else t;
    if (s.len == 0 or s.len > 15 or s[0] == '.' or s[s.len - 1] == '.') return false;
    if (s[0] == '0' and s.len > 1 and s[1] != '.') return false;
    var dots: usize = 0;
    for (s) |c| {
        if (c == '.') dots += 1 else if (c < '0' or c > '9') return false;
    }
    return dots <= 1;
}
var csvNow = false;

fn run() !void {
    var keep = app.A{}; // 全部の表を最後まで持っておくメモリ
    defer keep.free();
    const a = keep.a();
    var heads: std.ArrayList([]const u8) = .empty;
    if (addName) try heads.append(a, T("元のファイル"));
    const base = heads.items.len;
    var rows: std.ArrayList([]xl.Val) = .empty;
    app.setTotal(files.items.len);
    for (files.items) |*f| {
        if (app.stopped()) return;
        defer app.tick();
        f.bad = false;
        f.rows = 0;
        f.note = L("OK");
        const b = load(a, f.path) catch |e| {
            f.bad = true;
            f.note = switch (e) {
                error.OldExcel => L("古い .xls かパスワード付き"),
                error.OpenFailed, error.ReadFailed => L("開けませんでした"),
                error.OutOfMemory => return error.OutOfMemory,
                else => L("表として読めませんでした"),
            };
            continue;
        };
        csvNow = b.fromCsv() and excel;
        const n = if (allSheets) b.sheets.len else 1;
        for (0..n) |si| {
            b.loadSheet(si) catch {
                f.bad = true;
                f.note = L("読めないシートがありました");
                continue;
            };
            const label = if (n > 1) try std.fmt.allocPrint(a, "{s} [{s}]", .{ app.u8s(a, ui.baseName(f.path)), b.sheets[si].name }) else app.u8s(a, ui.baseName(f.path));
            const map = try a.alloc(usize, b.ncols);
            var from: usize = 0;
            if (headMode == 0) {
                if (b.grid.len == 0) continue;
                const h = book.guessHeader(b);
                from = h + 1;
                // 同じ名前の見出しが2つあるときは、2つ目どうしで合わせる
                for (map, 0..) |*x, c| {
                    const raw = std.mem.trim(u8, b.get(h, c).text, " \r\n\t");
                    const t = if (raw.len > 0) raw else try std.fmt.allocPrint(a, T("（{d}列目）"), .{c + 1});
                    var nth: usize = 0;
                    for (0..c) |k| {
                        if (std.mem.eql(u8, std.mem.trim(u8, b.get(h, k).text, " \r\n\t"), raw) and raw.len > 0) nth += 1;
                    }
                    x.* = for (heads.items[base..], base..) |y, i| {
                        if (std.mem.eql(u8, y, t)) {
                            if (nth == 0) break i;
                            nth -= 1;
                        }
                    } else blk: {
                        try heads.append(a, t);
                        break :blk heads.items.len - 1;
                    };
                }
            } else {
                for (map, 0..) |*x, c| x.* = base + c;
                while (heads.items.len < base + b.ncols) try heads.append(a, "");
            }
            for (from..b.grid.len) |r| {
                if (book.isEmptyRow(b.grid[r])) continue;
                const v = try a.alloc(xl.Val, heads.items.len);
                @memset(v, .{ .text = "" });
                if (addName) v[0] = .{ .text = label };
                for (b.grid[r], 0..) |c, i| {
                    v[map[i]] = val(c, a);
                    if (b.d1904) switch (v[map[i]]) { // 古い Mac の Excel は日付の数え方が違う
                        .date => |*d| d.* += 1462,
                        .datetime => |*d| d.* += 1462,
                        else => {},
                    };
                }
                try rows.append(a, v);
                f.rows += 1;
            }
        }
    }
    nRows = rows.items.len;
    nCols = heads.items.len;
    if (excel) {
        if (rows.items.len >= 1048576 or heads.items.len > 16384) return error.TooMany;
        var s = xl.Sheet{ .a = a };
        if (headMode == 0) {
            const h = try a.alloc(xl.Val, heads.items.len);
            for (heads.items, h) |t, *x| x.* = .{ .text = t };
            try s.add(h);
        }
        for (rows.items) |r| try s.add(r);
        try ui.writeAll(a, out, try s.finish(T("まとめ")));
        return;
    }
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(a, "\xEF\xBB\xBF");
    if (headMode == 0) try xl.csvRow(a, &o, heads.items);
    const t = try a.alloc([]const u8, heads.items.len);
    for (rows.items) |r| {
        @memset(t, "");
        for (r, 0..) |v, i| t[i] = switch (v) {
            .text => |x| x,
            .num => |x| x,
            .date => |d| book.dateText(a, d, book.Kind2.date) catch "",
            .time => |d| book.dateText(a, d, book.Kind2.time) catch "",
            .datetime => |d| book.dateText(a, d, book.Kind2.datetime) catch "",
        };
        try xl.csvRow(a, &o, t);
    }
    try ui.writeAll(a, out, o.items);
}

fn load(a: app.Alloc, p: Str) !*book.Book {
    const d = try ui.readAll(a, p);
    if (std.mem.startsWith(u8, d, "PK") or std.mem.startsWith(u8, d, "\xD0\xCF\x11\xE0")) return book.Book.open(a, d, false);
    var en: enc.Enc = .utf8;
    return book.Book.open(a, try enc.decode(a, d, &en), true);
}

fn done() void {
    list.redraw();
    if (app.stopped()) return app.status("中止しました", .{});
    var m = app.A{};
    defer m.free();
    const a = m.a();
    if (failed) |t| {
        app.status("できませんでした", .{});
        return app.err("{s}", .{app.u8s(a, t)});
    }
    var bad: usize = 0;
    for (files.items) |f| {
        if (f.bad) bad += 1;
    }
    app.status("{s} 行 × {d} 列にまとめました", .{ app.comma(a, nRows), nCols });
    if (bad > 0) return app.warn("{s} 行をまとめましたが、読めないファイルが {d} 個ありました。\n一覧の赤い行を確認してください。", .{ app.comma(a, nRows), bad });
    app.info("{d} 個のファイルを {s} 行の表にまとめました。\n\n{s}", .{ files.items.len, app.comma(a, nRows), app.u8s(a, out) });
}

fn cell(a: app.Alloc, r: usize, c: usize) Str {
    if (r >= files.items.len) return L("");
    const f = files.items[r];
    return switch (c) {
        0 => ui.baseName(f.path),
        1 => if (f.rows > 0) app.fmt(a, "{d}", .{f.rows}) else L(""),
        2 => f.note,
        else => ui.dirName(f.path),
    };
}
fn color(r: usize) ?u32 {
    if (r >= files.items.len) return null;
    return if (files.items[r].bad) w.rgb(0xF8, 0xC8, 0xC8) else null;
}
