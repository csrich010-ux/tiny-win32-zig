// PDF暗号化ツール
const std = @import("std");
const T = @import("lang.zig").T;
const app = @import("app.zig");
const pdf = @import("pdf.zig");
const w = app.w;
const ui = app.ui;
const L = app.L;
const Str = app.Str;
pub const panic = std.debug.FullPanic(ui.panicBox);

const Row = struct { text: Str, bad: bool };
var rows: std.ArrayList(Row) = .empty;
var list = app.List{ .text = &cell, .color = &color };
var eFile: w.HANDLE = 0;
var hInfo: w.HANDLE = 0;
var ePw1: w.HANDLE = 0;
var ePw2: w.HANDLE = 0;
var cPrint: w.HANDLE = 0;
var cCopy: w.HANDLE = 0;
var cEdit: w.HANDLE = 0;
var src: Str = L("");
var dst: Str = L("");
var pw: []const u8 = "";
var perms: i32 = 0;
var failed: ?anyerror = null;

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    pdf.fillRandom = &random;
    return app.run(.{
        .name = L("PDF暗号化ツール"),
        .sub = L("～ 大事な PDF にパスワードをかけよう ～"),
        .width = 520,
        .height = 498,
        .menu = &.{.{ 101, L("PDFファイルを開く(&O)...") }},
        .help = L("1. 「参照...」で PDF を選びます。（この画面に落としても OK です）\n2. パスワードを2回入力します。（半角で4文字以上）\n3. 必要なら「禁止する項目」にチェックを入れます。\n4. 「暗号化する」を押すと、元の PDF と同じフォルダに\n　「○○_暗号化.pdf」という名前で保存されます。\n\n・元の PDF はそのまま残ります。\n・暗号化の方式は AES 128bit です。\n・パスワードを忘れると、二度と開けません。\n・このソフトでは暗号化を解除できません。"),
        .about = app.about("PDF暗号化ツール", "PDF ファイルにパスワードをかけるソフトです。"),
        .build = &build,
        .command = &command,
        .drop = &drop,
    });
}

fn random(b: []u8) void {
    _ = w.SystemFunction036(b.ptr, @intCast(b.len));
}

fn build() void {
    app.group(L(" ① 暗号化する PDF ファイル "), 8, 60, 504, 74, .lt);
    eFile = app.edit(20, 80, 386, 110, 0, .lt);
    _ = app.button(L("参照(&O)..."), 414, 79, 86, 24, 101, .lt);
    hInfo = app.label(L("（ファイルが選ばれていません）"), 20, 110, 480, .lt);
    app.group(L(" ② パスワード "), 8, 140, 504, 96, .lt);
    _ = app.label(L("パスワード："), 20, 164, 130, .lt);
    ePw1 = app.edit(156, 160, 200, 111, w.ES_PASSWORD, .lt);
    _ = app.label(L("確認のためもう一度："), 20, 190, 130, .lt);
    ePw2 = app.edit(156, 186, 200, 112, w.ES_PASSWORD, .lt);
    for ([_]w.HANDLE{ ePw1, ePw2 }) |h| _ = w.SendMessageW(h, w.EM_SETPASSWORDCHAR, '*', 0);
    _ = app.note(L("※ 半角英数字で4文字以上入力してください。忘れると二度と開けません。"), 20, 214, 480, 16, .lt);
    app.group(L(" ③ 禁止する項目 "), 8, 242, 504, 46, .lt);
    cPrint = app.check(L("印刷を禁止する"), 24, 262, 150, 113, true, .lt);
    cCopy = app.check(L("コピーを禁止する"), 186, 262, 150, 114, true, .lt);
    cEdit = app.check(L("編集を禁止する"), 348, 262, 150, 115, true, .lt);
    _ = app.bigButton(L("暗号化する(&A)"), 8, 298, 140, 32, 102, .lt);
    app.progress(158, 305, 354, .lt);
    list.create(&.{.{ L("処理履歴"), 480 }}, 8, 340, 504, 130, 200, .lt);
}

fn drop(p: []Str) void {
    open(p[0]);
}

fn command(id: usize, _: usize) void {
    var m = app.A{};
    defer m.free();
    switch (id) {
        101 => {
            const f = app.openFiles(m.a(), L("暗号化する PDF を選んでください"), L("PDF (*.pdf)\x00*.pdf\x00"), false);
            if (f.len > 0) open(f[0]);
        },
        102, 1 => go(),
        else => {},
    }
}

fn open(p: Str) void {
    var m = app.A{};
    defer m.free();
    const a = m.a();
    ui.setText(eFile, ui.cat(a, &.{p}));
    ui.setText(ePw1, L(""));
    ui.setText(ePw2, L(""));
    _ = w.SetFocus(ePw1);
    const s = app.statOf(a, p) orelse return app.setText(hInfo, "（ファイルが見つかりません）", .{});
    const sz = app.sizeText(a, s.size);
    const d = ui.readAll(a, p) catch return app.setText(hInfo, "（ファイルを読めません）", .{});
    const doc = pdf.Doc.load(a, d) catch return app.setText(hInfo, "（PDF として読めません）", .{});
    if (doc.isEncrypted()) return app.setText(hInfo, "サイズ: {s}　※この PDF はすでに暗号化されています", .{sz});
    const pg = doc.pages() catch return app.setText(hInfo, "（PDF として読めません）", .{});
    app.setText(hInfo, "ページ数: {d} ／ サイズ: {s}", .{ pg.len, sz });
}

fn go() void {
    const a = app.perm.allocator();
    src = ui.trimQuotes(app.getText(a, eFile));
    if (src.len == 0) return app.warn("暗号化する PDF ファイルを選んでください。", .{});
    if (!ui.exists(a, src) or ui.isDir(a, src)) return app.err("ファイルが見つかりません。\n\n{s}", .{app.u8s(a, src)});
    var m = app.A{};
    defer m.free();
    const p1 = app.getText(m.a(), ePw1);
    const p2 = app.getText(m.a(), ePw2);
    if (p1.len < 4) return app.warn("パスワードは4文字以上にしてください。", .{});
    // 128bit の暗号は全角のパスワードを正しく扱えない。33文字目からは無視されるので、長すぎるのも断る
    if (p1.len > 32) return app.warn("パスワードは32文字までにしてください。", .{});
    for (p1) |c| if (c < 0x21 or c > 0x7E) return app.warn("パスワードは半角の英数字・記号で入力してください。\n（全角文字やスペースは使えません）", .{});
    if (!std.mem.eql(u16, p1, p2)) return app.warn("パスワードが一致しません。\n確認用の欄をもう一度見直してください。", .{});
    const base = src[0 .. src.len - ui.ext(src).len];
    dst = ui.cat(a, &.{ base, L("_暗号化"), L(".pdf") });
    if (ui.eqlIgnoreCase(dst, src)) dst = ui.cat(a, &.{ base, L("_暗号化"), L("2.pdf") });
    if (ui.exists(a, dst) and !app.ask("同じ名前のファイルがすでにあります。\n上書きしてもよろしいですか？\n\n{s}", .{app.u8s(a, dst)})) return;
    pw = app.gpa.dupe(u8, app.u8s(m.a(), p1)) catch return;
    perms = pdf.permissions(app.on(cPrint), app.on(cCopy), app.on(cEdit));
    app.status("暗号化しています... しばらくお待ちください", .{});
    app.start(&work, &done, 0);
}

fn work() void {
    var m = app.A{};
    defer m.free();
    failed = null;
    one(m.a()) catch |e| {
        failed = e;
    };
}
fn one(a: app.Alloc) !void {
    const doc = try pdf.Doc.load(a, try ui.readAll(a, src));
    if (doc.isEncrypted()) return error.Encrypted;
    try ui.writeAll(a, dst, try pdf.encrypt(a, doc, pw, perms));
}

fn done() void {
    app.gpa.free(pw);
    pw = "";
    const a = app.perm.allocator();
    var t = w.SYSTEMTIME{};
    w.GetLocalTime(&t);
    rows.insert(app.gpa, 0, .{ .bad = failed != null, .text = app.fmt(a, "[{d:0>2}:{d:0>2}] {s} → {s}", .{ t.wHour, t.wMinute, app.u8s(a, ui.baseName(src)), if (failed == null) app.u8s(a, ui.baseName(dst)) else T("失敗") }) }) catch {};
    list.setCount(rows.items.len);
    if (failed) |e| {
        app.status("エラーが発生しました", .{});
        return switch (e) {
            error.Encrypted => app.err("この PDF はすでに暗号化されています。\nこのソフトでは解除できないので処理できません。", .{}),
            error.Locked, error.WriteFailed => app.err("ファイルに書き込めませんでした。\n同じ PDF を他のソフトで開いていないか確認してください。", .{}),
            else => app.err("暗号化に失敗しました。\n\nファイルが壊れているか、PDF ではないのかもしれません。", .{}),
        };
    }
    ui.setText(ePw1, L(""));
    ui.setText(ePw2, L(""));
    app.status("完了しました", .{});
    app.info("暗号化が終わりました。\n\n{s}\n\n※ このパスワードは絶対に忘れないでください。", .{app.u8s(a, dst)});
}

fn cell(_: app.Alloc, r: usize, _: usize) Str {
    return if (r < rows.items.len) rows.items[r].text else L("");
}
fn color(r: usize) ?u32 {
    return if (r < rows.items.len and rows.items[r].bad) w.rgb(0xF8, 0xC8, 0xC8) else null;
}
