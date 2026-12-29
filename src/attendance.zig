// 出欠管理ツール ver 1.0.1
// Excel や CSV の名簿を開いて、さがして、出欠を書き込むソフトです。
const std = @import("std");
const w = @import("win32.zig");
const ui = @import("ui.zig");
const book = @import("book.zig");
const L = ui.L;
const lang = @import("lang.zig");
const enc_ = @import("enc.zig");
const T = lang.T;
const Str = ui.Str;
const s = ui.s;
pub const panic = std.debug.FullPanic(ui.panicBox);

const APP = T("出欠管理ツール");
const VER = "ver 1.0.1";
const MAX_MARKS = 6;
const MAX_COLS = 200;
const HEADER_CHOICES = 20;

const ID_REF = 101;
const ID_SHEET = 102;
const ID_HEAD = 103;
const ID_COL = 104;
const ID_ADDCOL = 105;
const ID_SEARCH = 106;
const ID_CLEAR = 107;
const ID_FILTER = 108;
const ID_NEXT = 109;
const ID_LIST = 110;
const ID_ERASE = 111;
const ID_UNDO = 112;
const ID_MARK = 120; // 120～125
const IDM_OPEN = 201;
const IDM_RELOAD = 202;
const IDM_EXIT = 203;
const IDM_MARKS = 204;
const IDM_HELP = 205;
const IDM_ABOUT = 206;

const Mark = struct { sym: []const u8 = "", name: []const u8 = "", key: []const u8 = "" };
const DEF_MARKS = [MAX_MARKS][2][]const u8{ .{ T("○"), T("出席") }, .{ "X", T("欠席") }, .{ T("△"), T("遅刻") }, .{ T("早"), T("早退") }, .{ "", "" }, .{ "", "" } };

var hwnd: w.HANDLE = 0;
var hFile: w.HANDLE = 0;
var hRef: w.HANDLE = 0;
var hSheet: w.HANDLE = 0;
var hHead: w.HANDLE = 0;
var hCol: w.HANDLE = 0;
var hAddCol: w.HANDLE = 0;
var hSearch: w.HANDLE = 0;
var hFilter: w.HANDLE = 0;
var hClear: w.HANDLE = 0;
var hNext: w.HANDLE = 0;
var hList: w.HANDLE = 0;
var hErase: w.HANDLE = 0;
var hUndo: w.HANDLE = 0;
var hStat: w.HANDLE = 0;
var gFile: w.HANDLE = 0;
var hMark: [MAX_MARKS]w.HANDLE = @splat(0);
var ready = false;

var perm = std.heap.ArenaAllocator.init(std.heap.page_allocator); // 終わるまで使う
var ini: [:0]const u16 = undefined;
var marks: [MAX_MARKS]Mark = @splat(.{});

// ---- 開いている名簿 ----
const Enc = enc_.Enc;
var docMem: ?*std.heap.ArenaAllocator = null; // 名簿ごとのメモリ
var bk: ?*book.Book = null;
var path: [:0]const u16 = L("");
var enc: Enc = .utf8;
var stamp = w.FILEATTR{};
var backedUp = false;
var sheet: usize = 0;
var header: u32 = 0;
var target: ?u32 = null; // 出欠を書く列 (null = まだ無いので、最初の記録のときに作る)
var people: []u32 = &.{}; // 名簿の行番号
var index: []([]const u8) = &.{}; // people と同じ並びの、検索用の文字
var view: std.ArrayList(u32) = .empty; // 表示中 (people の番号)
var cols: [MAX_COLS]u32 = undefined; // 一覧の列 → 名簿の列
var ncols: usize = 0;
var sortCol: ?usize = null;
var sortDesc = false;

const Undo = struct { mem: std.heap.ArenaAllocator, edits: []book.Edit };
var undos: std.ArrayList(Undo) = .empty;

const gpa = std.heap.page_allocator;

// =====================================================================

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    ui.init();
    w.InitCommonControls();
    const a = perm.allocator();
    ini = ui.cat(a, &.{ ui.exeDir(a), L("\\"), L(APP), L(".ini") });
    loadMarks();

    ui.registerClass(L("ShukketsuWnd"), &wndProc);
    ui.registerClass(L("ShukketsuForm"), &formProc);
    const cw = s(780);
    const ch = @min(s(600), w.GetSystemMetrics(w.SM_CYSCREEN) - s(60));
    hwnd = w.CreateWindowExW(0, L("ShukketsuWnd"), L(APP), w.WS_OVERLAPPEDWINDOW, @max(0, @divTrunc(w.GetSystemMetrics(0) - cw, 2)), @max(0, @divTrunc(w.GetSystemMetrics(1) - s(40) - ch, 2)), cw, ch, 0, 0, ui.hInst, 0);
    _ = w.SetMenu(hwnd, ui.menu(&.{
        .{ L("ファイル(&F)"), &.{ .{ IDM_OPEN, L("名簿を開く(&O)...") }, .{ IDM_RELOAD, L("読み込み直す(&R)\tF5") }, .{ 0, null }, .{ IDM_EXIT, L("終了(&X)") } } },
        .{ L("設定(&S)"), &.{.{ IDM_MARKS, L("記号の設定(&M)...") }} },
        .{ L("ヘルプ(&H)"), &.{ .{ IDM_HELP, L("使い方(&H)") }, .{ 0, null }, .{ IDM_ABOUT, L("このソフトについて(&A)...") } } },
    }));
    build();
    layout();
    w.DragAcceptFiles(hwnd, 1);
    _ = w.ShowWindow(hwnd, w.SW_SHOW);
    _ = w.UpdateWindow(hwnd);
    _ = w.SetFocus(hRef);

    // exe に名簿を落として起動したとき / 前回の名簿
    var argc: i32 = 0;
    const argv = w.CommandLineToArgvW(w.GetCommandLineW(), &argc);
    if (argv != null and argc > 1) {
        openFile(std.mem.span(argv.?[1]), false);
    } else {
        const last = iniGet(a, L("last"), L("file"), L(""));
        if (last.len > 0 and ui.exists(a, last)) openFile(last, true);
    }
    run();
    return 0;
}

// ---- 設定ファイル ----

fn iniGet(a: std.mem.Allocator, sec: [*:0]const u16, key: [*:0]const u16, def: [*:0]const u16) [:0]const u16 {
    var buf: [1024]u16 = undefined;
    const n = w.GetPrivateProfileStringW(sec, key, def, &buf, buf.len, ini.ptr);
    return ui.cat(a, &.{buf[0..n]});
}

fn iniSet(sec: [*:0]const u16, key: [*:0]const u16, val: [:0]const u16) void {
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    if (std.mem.eql(u16, iniGet(a, sec, key, L("\x01")), val)) return; // 変わっていなければ書かない
    // 先に UTF-16 の印だけのファイルを作っておかないと、記号が ? になる
    if (!ui.exists(a, ini)) ui.writeAll(a, ini, "\xFF\xFE") catch return;
    // 前後の空白が消えないように引用符で囲む
    _ = w.WritePrivateProfileStringW(sec, key, ui.cat(a, &.{ L("\""), val, L("\"") }).ptr, ini.ptr);
}

fn loadMarks() void {
    const a = perm.allocator();
    for (&marks, 0..) |*m, i| {
        const sym = iniGet(a, L("marks"), txt(a, "sym{d}", .{i + 1}), u16z(a, DEF_MARKS[i][0]));
        const name = iniGet(a, L("marks"), txt(a, "name{d}", .{i + 1}), u16z(a, DEF_MARKS[i][1]));
        m.* = .{ .sym = ui.toUtf8(a, sym), .name = ui.toUtf8(a, name) };
        m.key = book.normed(a, m.sym);
    }
}

// ---- 文字 ----

fn u16z(a: std.mem.Allocator, t: []const u8) [:0]u16 {
    const buf = a.alloc(u16, t.len) catch @panic("out of memory");
    const n = std.unicode.utf8ToUtf16Le(buf, t) catch blk: {
        // 壊れた文字が混じっているときは 1 バイトずつ
        for (t, 0..) |c, i| buf[i] = if (c < 128) c else '?';
        break :blk t.len;
    };
    return ui.cat(a, &.{buf[0..n]});
}

fn txt(a: std.mem.Allocator, comptime f: []const u8, args: anytype) [:0]u16 {
    return u16z(a, std.fmt.allocPrint(a, T(f), args) catch @panic("out of memory"));
}

// =====================================================================
//  画面
// =====================================================================

fn combo(id: usize) w.HANDLE {
    return ui.control(hwnd, L("COMBOBOX"), L(""), w.CBS_DROPDOWNLIST | w.WS_VSCROLL | w.WS_TABSTOP, 0, 0, 0, 100, 300, id, ui.f9);
}

fn build() void {
    const p = hwnd;
    gFile = ui.control(p, L("BUTTON"), L(" 名簿 "), w.BS_GROUPBOX, 0, 8, 60, 100, 80, 0, ui.f9);
    hFile = ui.control(p, L("EDIT"), L("（まだ開いていません。ここに名簿を落としてもOKです）"), w.ES_AUTOHSCROLL | w.ES_READONLY, w.WS_EX_CLIENTEDGE, 20, 78, 100, 22, 0, ui.f9);
    hRef = ui.button(p, L("参照(&O)..."), 0, 77, 86, 24, ID_REF, ui.f9);
    _ = ui.label(p, L("シート："), 20, 112, 46, 16, ui.f9, 0);
    hSheet = combo(ID_SHEET);
    _ = ui.label(p, L("見出し："), 214, 112, 46, 16, ui.f9, 0);
    hHead = combo(ID_HEAD);
    _ = ui.label(p, L("記録する列："), 352, 112, 70, 16, ui.f9, 0);
    hCol = combo(ID_COL);
    hAddCol = ui.button(p, L("列を追加(&N)..."), 0, 107, 100, 24, ID_ADDCOL, ui.f9);

    _ = ui.label(p, L("さがす："), 12, 152, 46, 16, ui.f9, 0);
    hSearch = ui.edit(p, 60, 148, 240, 22, ID_SEARCH, false);
    hClear = ui.button(p, L("クリア"), 304, 147, 46, 24, ID_CLEAR, ui.f9);
    _ = ui.label(p, L("表示："), 372, 152, 36, 16, ui.f9, 0);
    hFilter = combo(ID_FILTER);
    hNext = ui.check(p, L("記録したら次の人へ進む"), 550, 150, 170, 18, ID_NEXT, false);
    const a = perm.allocator();
    if (iniGet(a, L("option"), L("next"), L("0"))[0] == '1') _ = w.SendMessageW(hNext, w.BM_SETCHECK, 1, 0);

    hList = ui.control(p, L("SysListView32"), L(""), w.LVS_REPORT | w.LVS_OWNERDATA | w.LVS_SHOWSELALWAYS | w.WS_TABSTOP, w.WS_EX_CLIENTEDGE, 8, 178, 100, 100, ID_LIST, ui.f9);
    _ = w.SendMessageW(hList, w.LVM_SETEXTENDEDLISTVIEWSTYLE, 0x21, 0x21); // 行全体を選択 + 罫線
    for (&hMark, 0..) |*h, i| h.* = ui.button(p, L(""), 0, 0, 92, 34, ID_MARK + i, ui.f10b);
    hErase = ui.button(p, L("記録を消す"), 0, 0, 80, 34, ID_ERASE, ui.f9);
    hUndo = ui.button(p, L("元に戻す(&Z)"), 0, 0, 92, 34, ID_UNDO, ui.f9);
    hStat = ui.statusBar(p, L("「参照...」で名簿（Excel / CSV）を選んでください"), 0, 100);
    setMarkButtons();
    updateEnable();
    ready = true;
}

fn place(h: w.HANDLE, x: i32, y: i32, cw: i32, ch: i32) void {
    _ = w.SetWindowPos(h, 0, x, y, cw, ch, w.SWP_NOZORDER | w.SWP_NOACTIVATE);
}

fn layout() void {
    if (!ready) return;
    var r = w.RECT{};
    _ = w.GetClientRect(hwnd, &r);
    const W = r.right;
    const H = r.bottom;
    place(gFile, s(8), s(60), W - s(16), s(80));
    place(hFile, s(20), s(78), W - s(20 + 8 + 86 + 20), s(22));
    place(hRef, W - s(20 + 86), s(77), s(86), s(24));
    place(hSheet, s(66), s(108), s(138), s(300));
    place(hHead, s(260), s(108), s(82), s(300));
    place(hCol, s(424), s(108), W - s(424 + 8 + 100 + 20), s(300));
    place(hAddCol, W - s(20 + 100), s(107), s(100), s(24));
    place(hFilter, s(408), s(148), s(130), s(300));
    const by = H - s(20 + 8 + 34);
    place(hList, s(8), s(178), W - s(16), by - s(8 + 178));
    var x = s(8);
    for (hMark, 0..) |h, i| {
        const on = marks[i].sym.len > 0;
        _ = w.ShowWindow(h, if (on) w.SW_SHOW else 0);
        if (!on) continue;
        place(h, x, by, s(92), s(34));
        x += s(96);
    }
    place(hErase, W - s(8 + 92 + 6 + 80), by, s(80), s(34));
    place(hUndo, W - s(8 + 92), by, s(92), s(34));
    place(hStat, 0, H - s(20), W, s(20));
    _ = w.InvalidateRect(hwnd, null, 1);
}

fn setMarkButtons() void {
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    for (marks, hMark, 0..) |k, h, i| ui.setText(h, txt(a, "{s} {s}(&{d})", .{ amp(a, k.sym), amp(a, k.name), i + 1 }));
    // 表示の絞り込み
    _ = w.SendMessageW(hFilter, w.CB_RESETCONTENT, 0, 0);
    addItem(a, hFilter, T("全員"));
    addItem(a, hFilter, T("未記録の人だけ"));
    for (marks) |k| if (k.sym.len > 0) addItem(a, hFilter, std.fmt.allocPrint(a, T("{s} {s}だけ"), .{ k.sym, k.name }) catch "");
    _ = w.SendMessageW(hFilter, w.CB_SETCURSEL, 0, 0);
}

/// ボタンの文字に & があると下線になってしまうので && にする
fn amp(a: std.mem.Allocator, t: []const u8) []const u8 {
    var o: std.ArrayList(u8) = .empty;
    for (t) |c| {
        if (c == '&') o.append(a, '&') catch {};
        o.append(a, c) catch {};
    }
    return o.items;
}

fn addItem(a: std.mem.Allocator, h: w.HANDLE, t: []const u8) void {
    _ = w.SendMessageW(h, w.CB_ADDSTRING, 0, @bitCast(@intFromPtr(u16z(a, t).ptr)));
}

fn curSel(h: w.HANDLE) usize {
    const i = w.SendMessageW(h, w.CB_GETCURSEL, 0, 0);
    return if (i < 0) 0 else @intCast(i);
}

fn updateEnable() void {
    const on = bk != null;
    for ([_]w.HANDLE{ hSheet, hHead, hCol, hAddCol, hSearch, hClear, hFilter, hNext, hErase }) |h| ui.enable(h, on);
    for (hMark) |h| ui.enable(h, on);
    ui.enable(hUndo, on and undos.items.len > 0);
}

fn wndProc(h: w.HANDLE, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    switch (msg) {
        w.WM_PAINT => {
            var ps = w.PAINTSTRUCT{};
            const dc = w.BeginPaint(h, &ps);
            var r = w.RECT{};
            _ = w.GetClientRect(h, &r);
            ui.drawHeader(dc, r.right, L(APP), L("～ お手持ちの名簿がそのまま使えます ～"), L(VER), &ui.exeIcon);
            _ = w.EndPaint(h, &ps);
            return 0;
        },
        w.WM_SIZE => {
            if (wp != 1) layout(); // 1 = 最小化
            return 0;
        },
        w.WM_GETMINMAXINFO => {
            const mm: *w.MINMAXINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
            mm.ptMinTrackSize = .{ .x = s(790), .y = s(420) };
            return 0;
        },
        w.WM_DRAWITEM => {
            ui.drawButton(lp, &hMark);
            return 1;
        },
        w.WM_CTLCOLORSTATIC => return ui.ctlColor(wp, null),
        w.WM_NOTIFY => return notify(lp),
        w.WM_COMMAND => {
            command(wp & 0xFFFF, wp >> 16);
            return 0;
        },
        w.WM_DROPFILES => {
            var m = std.heap.ArenaAllocator.init(gpa);
            defer m.deinit();
            const f = ui.dropFiles(m.allocator(), wp);
            if (f.len > 0) openFile(f[0], false);
            return 0;
        },
        w.WM_DESTROY => {
            iniSet(L("option"), L("next"), if (ui.isChecked(hNext)) L("1") else L("0"));
            w.PostQuitMessage(0);
            return 0;
        },
        else => return w.DefWindowProcW(h, msg, wp, lp),
    }
}

fn command(id: usize, code: usize) void {
    switch (id) {
        ID_REF, IDM_OPEN => chooseFile(),
        IDM_RELOAD => reload(),
        IDM_EXIT => _ = w.DestroyWindow(hwnd),
        IDM_MARKS => editMarks(),
        IDM_HELP => showHelp(),
        IDM_ABOUT => showAbout(),
        ID_SHEET => if (code == w.CBN_SELCHANGE) selectSheet(curSel(hSheet), null, null),
        ID_HEAD => if (code == w.CBN_SELCHANGE) setHeader(@intCast(curSel(hHead)), null),
        ID_COL => if (code == w.CBN_SELCHANGE) {
            const i = curSel(hCol);
            target = if (i < bk.?.ncols) @intCast(i) else null;
            remember();
            setupList();
        },
        ID_ADDCOL => addColumn(),
        ID_SEARCH => if (code == w.EN_CHANGE) refresh(null),
        ID_CLEAR => {
            ui.setText(hSearch, L(""));
            _ = w.SetFocus(hSearch);
        },
        ID_FILTER => if (code == w.CBN_SELCHANGE) refresh(null),
        ID_ERASE => record(""),
        ID_UNDO => undo(),
        ID_MARK...ID_MARK + MAX_MARKS - 1 => if (marks[id - ID_MARK].sym.len > 0) record(marks[id - ID_MARK].sym),
        else => {},
    }
}

fn ctrl() bool {
    return w.GetKeyState(w.VK_CONTROL) < 0;
}

fn run() void {
    var m = w.MSG{};
    while (w.GetMessageW(&m, 0, 0, 0) > 0) {
        if (m.message == w.WM_KEYDOWN and onKey(m.hwnd, m.wParam)) continue;
        if (w.IsDialogMessageW(hwnd, &m) != 0) continue;
        _ = w.TranslateMessage(&m);
        _ = w.DispatchMessageW(&m);
    }
}

fn onKey(h: w.HANDLE, k: usize) bool {
    if (k == w.VK_F5) {
        reload();
        return true;
    }
    if (bk == null) return false;
    if (ctrl() and k == 'F') {
        focusSearch();
        return true;
    }
    if (h == hSearch and k == w.VK_RETURN) {
        if (view.items.len == 0) {
            ui.beep(.warn);
        } else {
            select(0);
            _ = w.SetFocus(hList);
        }
        return true;
    }
    if (h != hList) {
        if (k == w.VK_ESCAPE and h == hSearch) {
            ui.setText(hSearch, L(""));
            return true;
        }
        return false;
    }
    if (ctrl()) {
        if (k == 'Z') undo() else if (k == 'A') selectAll() else return false;
        return true;
    }
    if (k == w.VK_ESCAPE) {
        focusSearch();
        return true;
    }
    if (k == w.VK_DELETE) {
        record("");
        return true;
    }
    // 1～6 (テンキーも)
    const n = if (k >= '1' and k <= '6') k - '1' else if (k >= 0x61 and k <= 0x66) k - 0x61 else return false;
    if (marks[n].sym.len > 0) {
        record(marks[n].sym);
        if (w.GetWindowTextLengthW(hSearch) > 0) focusSearch(); // すぐ次の人をさがせるように
    }
    return true;
}

fn focusSearch() void {
    _ = w.SetFocus(hSearch);
    _ = w.SendMessageW(hSearch, w.EM_SETSEL, 0, -1);
}

// =====================================================================
//  名簿を開く
// =====================================================================

fn chooseFile() void {
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    const buf = a.alloc(u16, 4096) catch return;
    @memset(buf, 0);
    const dir = if (path.len > 0) ui.dirName(path) else ui.homeDir(a);
    var ofn = w.OPENFILENAMEW{
        .hwndOwner = hwnd,
        .lpstrFilter = L("名簿 (*.xlsx;*.xlsm;*.csv)\x00*.xlsx;*.xlsm;*.csv;*.tsv;*.txt\x00すべてのファイル (*.*)\x00*.*\x00"),
        .nFilterIndex = 1,
        .lpstrFile = buf.ptr,
        .nMaxFile = @intCast(buf.len),
        .lpstrInitialDir = ui.cat(a, &.{dir}).ptr,
        .lpstrTitle = L("名簿を選んでください"),
        .Flags = w.OFN_EXPLORER | w.OFN_FILEMUSTEXIST | w.OFN_PATHMUSTEXIST | w.OFN_HIDEREADONLY,
    };
    if (w.GetOpenFileNameW(&ofn) != 0) openFile(ui.spanZ(buf), false);
}

fn fail(comptime f: []const u8, args: anytype) void {
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    ui.beep(.err);
    ui.err(hwnd, L("エラー"), txt(m.allocator(), f, args));
}

fn loadError(e: anyerror) void {
    switch (e) {
        error.OldExcel => fail("このファイルは古い形式（.xls）か、パスワード付きの Excel です。\n\nExcel で開いて、パスワードなしの「Excel ブック (*.xlsx)」で保存し直してから、もう一度開いてください。", .{}),
        error.OpenFailed, error.ReadFailed => fail("ファイルを読み込めませんでした。\nファイルがあるか、他のソフトで使っていないか確認してください。", .{}),
        error.OutOfMemory => fail("メモリが足りません。", .{}),
        else => fail("名簿として読めませんでした。\nExcel (.xlsx / .xlsm) か CSV のファイルを選んでください。", .{}),
    }
}

fn getStamp(p: [*:0]const u16) w.FILEATTR {
    var f = w.FILEATTR{};
    _ = w.GetFileAttributesExW(p, 0, &f);
    f.atime = 0;
    f.attr = 0;
    return f;
}

fn sameStamp(x: w.FILEATTR, y: w.FILEATTR) bool {
    return x.mtime == y.mtime and x.sizeLow == y.sizeLow and x.sizeHigh == y.sizeHigh;
}

fn openFile(p: Str, restore: bool) void {
    const wait = w.SetCursor(w.LoadCursorW(0, w.IDC_WAIT));
    defer _ = w.SetCursor(wait);
    // 読めなかったときに今の名簿が消えないよう、別のメモリに読んでから入れ替える
    const mem = gpa.create(std.heap.ArenaAllocator) catch return;
    mem.* = .init(gpa);
    var en: Enc = .utf8;
    var full: [2048]u16 = undefined;
    var pz: [:0]const u16 = ui.cat(perm.allocator(), &.{p});
    const fl = w.GetFullPathNameW(pz.ptr, full.len, &full, 0);
    if (fl > 0 and fl < full.len) pz = ui.cat(perm.allocator(), &.{full[0..fl]});
    const st = getStamp(pz.ptr);
    const nb = readBook(mem.allocator(), pz, &en) catch |e| {
        mem.deinit();
        gpa.destroy(mem);
        if (restore) {
            var m = std.heap.ArenaAllocator.init(gpa);
            defer m.deinit();
            ui.setText(hStat, txt(m.allocator(), "前回の名簿を開けませんでした", .{}));
        } else loadError(e);
        return;
    };
    if (bk) |b| b.close();
    if (docMem) |d| {
        d.deinit();
        gpa.destroy(d);
    }
    docMem = mem;
    bk = nb;
    enc = en;
    backedUp = backedUp and ui.eqlIgnoreCase(path, pz);
    path = pz;
    stamp = st;
    ui.setText(hFile, pz);

    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    _ = w.SendMessageW(hSheet, w.CB_RESETCONTENT, 0, 0);
    for (nb.sheets) |x| addItem(a, hSheet, x.name);
    _ = w.SendMessageW(hSheet, w.CB_SETDROPPEDWIDTH, @intCast(s(240)), 0);

    // 前と同じファイルなら、シート・見出し・列の選び方も前と同じにする
    var sh: usize = 0;
    var hd: ?u32 = null;
    var cn: ?[]const u8 = null;
    if (ui.eqlIgnoreCase(iniGet(a, L("last"), L("file"), L("")), pz)) {
        const name = ui.toUtf8(a, iniGet(a, L("last"), L("sheet"), L("")));
        for (nb.sheets, 0..) |x, i| if (std.mem.eql(u8, x.name, name)) {
            sh = i;
            hd = std.fmt.parseInt(u32, ui.toUtf8(a, iniGet(a, L("last"), L("header"), L(""))), 10) catch null;
            cn = ui.toUtf8(a, iniGet(a, L("last"), L("column"), L("")));
            break;
        };
    }
    selectSheet(sh, hd, cn);
    _ = w.SetFocus(hSearch);
}

fn readBook(a: std.mem.Allocator, p: [:0]const u16, en: *Enc) !*book.Book {
    const d = try ui.readAll(a, p);
    if (std.mem.startsWith(u8, d, "PK") or std.mem.startsWith(u8, d, "\xD0\xCF\x11\xE0")) return book.Book.open(a, d, false);
    if (std.mem.indexOfScalar(u8, d[0..@min(d.len, 4096)], 0) != null and !std.mem.startsWith(u8, d, "\xFF\xFE")) return error.BadFile;
    return book.Book.open(a, try enc_.decode(a, d, en), true);
}

fn reload() void {
    // シート・見出し・列の選び方は設定ファイルに覚えてあるので、同じ状態に戻る
    if (bk != null) openFile(path, false);
}

fn clearUndo() void {
    for (undos.items) |*u| u.mem.deinit();
    undos.clearRetainingCapacity();
}

fn selectSheet(i: usize, hd: ?u32, colName: ?[]const u8) void {
    const b = bk orelse return;
    clearUndo();
    b.loadSheet(i) catch |e| {
        loadError(e);
        b.grid = &.{};
        b.ncols = 0;
    };
    sheet = i;
    _ = w.SendMessageW(hSheet, w.CB_SETCURSEL, i, 0);
    setHeader(hd orelse book.guessHeader(b), colName);
}

fn headText(c: usize) []const u8 {
    return bk.?.get(header, c).text;
}

fn setHeader(h: u32, colName: ?[]const u8) void {
    const b = bk orelse return;
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    header = h;
    const nh = @max(HEADER_CHOICES, h + 1);
    _ = w.SendMessageW(hHead, w.CB_RESETCONTENT, 0, 0);
    for (0..nh) |i| addItem(a, hHead, std.fmt.allocPrint(a, T("{d} 行目"), .{i + 1}) catch "");
    _ = w.SendMessageW(hHead, w.CB_SETCURSEL, header, 0);

    target = book.guessColumn(b, header);
    if (colName) |n| if (n.len > 0) for (0..b.ncols) |c| if (std.mem.eql(u8, headText(c), n)) {
        target = @intCast(c);
    };

    // 名簿の人 (空の行と、合計の行は除く)
    const da = docMem.?.allocator();
    var list: std.ArrayList(u32) = .empty;
    if (header + 1 < b.grid.len) for (b.grid[header + 1 ..], header + 1..) |r, i| {
        if (book.isEmptyRow(r) or isTotal(r)) continue;
        list.append(da, @intCast(i)) catch {};
    };
    people = list.items;
    index = da.alloc([]const u8, people.len) catch @panic("out of memory");
    for (people, index) |r, *x| x.* = makeIndex(r);

    fillColumns(a);
    ui.setText(hSearch, L(""));
    _ = w.SendMessageW(hFilter, w.CB_SETCURSEL, 0, 0);
    remember();
    setupList();
    updateEnable();
}

fn isTotal(r: []const book.Cell) bool {
    for (r) |c| for ([_][]const u8{ "合計", "総計", "小計", "合 計", "합계", "Total", "total" }) |t| {
        if (std.mem.eql(u8, c.text, t)) return true;
    };
    return false;
}

fn makeIndex(r: u32) []const u8 {
    const a = docMem.?.allocator();
    var o: std.ArrayList(u8) = .empty;
    for (bk.?.grid[r]) |c| {
        book.norm(a, &o, c.text) catch {};
        o.append(a, 1) catch {};
        if (c.kana.len > 0) {
            book.norm(a, &o, c.kana) catch {};
            o.append(a, 1) catch {};
        }
    }
    return o.items;
}

fn colLabel(a: std.mem.Allocator, c: usize) []const u8 {
    const t = headText(c);
    if (t.len > 0) return t;
    if (c < 26) return std.fmt.allocPrint(a, T("（{c}列）"), .{@as(u8, 'A') + @as(u8, @intCast(c))}) catch "";
    return std.fmt.allocPrint(a, T("（{d}番目の列）"), .{c + 1}) catch "";
}

fn fillColumns(a: std.mem.Allocator) void {
    const b = bk.?;
    _ = w.SendMessageW(hCol, w.CB_RESETCONTENT, 0, 0);
    for (0..b.ncols) |c| addItem(a, hCol, colLabel(a, c));
    if (target == null) addItem(a, hCol, T("（右端に「出欠」列を新しく作る）"));
    _ = w.SendMessageW(hCol, w.CB_SETCURSEL, if (target) |t| t else b.ncols, 0);
}

fn remember() void {
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    iniSet(L("last"), L("file"), path);
    iniSet(L("last"), L("sheet"), u16z(a, bk.?.sheets[sheet].name));
    iniSet(L("last"), L("header"), txt(a, "{d}", .{header}));
    iniSet(L("last"), L("column"), u16z(a, if (target) |t| headText(t) else ""));
}

// =====================================================================
//  一覧
// =====================================================================

fn setupList() void {
    const b = bk.?;
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    _ = w.SendMessageW(hList, w.WM_SETREDRAW, 0, 0);
    _ = w.SendMessageW(hList, w.LVM_SETITEMCOUNT, 0, 0);
    while (w.SendMessageW(hList, w.LVM_DELETECOLUMN, 0, 0) != 0) {}
    ncols = 0;
    sortCol = null;
    // 記録する列をいつも左端に出す
    const tn = if (target) |t| colLabel(a, t) else T("出欠");
    addListCol(if (target) |t| t else b.ncols, tn, std.math.clamp(strWidth(a, tn) + s(18), s(70), s(160)));
    for (0..b.ncols) |c| {
        if (target != null and target.? == c) continue;
        if (ncols >= MAX_COLS) break;
        // 中身の長さに合わせて幅を決める
        var wide = strWidth(a, headText(c)) + s(18);
        var any = headText(c).len > 0;
        for (people[0..@min(people.len, 200)]) |r| {
            const t = b.get(r, c).text;
            if (t.len == 0) continue;
            any = true;
            wide = @max(wide, strWidth(a, t) + s(14));
        }
        if (any) addListCol(@intCast(c), colLabel(a, c), std.math.clamp(wide, s(40), s(260)));
    }
    _ = w.SendMessageW(hList, w.WM_SETREDRAW, 1, 0);
    refresh(null);
}

fn strWidth(a: std.mem.Allocator, t: []const u8) i32 {
    if (t.len > 400) return s(260);
    return @intCast(w.SendMessageW(hList, w.LVM_GETSTRINGWIDTHW, 0, @bitCast(@intFromPtr(u16z(a, t).ptr))));
}

fn addListCol(c: u32, name: []const u8, width: i32) void {
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const lc = w.LVCOLUMNW{ .mask = 2 | 4 | 8, .cx = width, .pszText = u16z(m.allocator(), name).ptr, .iSubItem = @intCast(ncols) };
    _ = w.SendMessageW(hList, w.LVM_INSERTCOLUMNW, ncols, @bitCast(@intFromPtr(&lc)));
    cols[ncols] = c;
    ncols += 1;
}

fn status(r: u32) []const u8 {
    return if (target) |t| bk.?.get(r, t).text else "";
}

/// 記録がどの記号か。null = 未記録、MAX_MARKS = その他
fn markOf(r: u32) ?usize {
    const t = status(r);
    if (t.len == 0) return null;
    var buf: [256]u8 = undefined;
    var fb = std.heap.FixedBufferAllocator.init(&buf);
    const n = book.normed(fb.allocator(), t);
    if (n.len == 0) return if (t.len > 20) MAX_MARKS else null;
    for (marks, 0..) |k, i| if (k.key.len > 0 and std.mem.eql(u8, k.key, n)) return i;
    return MAX_MARKS;
}

/// 検索と絞り込みをやり直す。keep: 選んだままにしたい人 (名簿の行番号)
fn refresh(keep: ?[]const u32) void {
    if (bk == null) return;
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    const first = nextSel(-1); // 選んでいた人が消えたときは、同じ位置の人を選ぶ

    // 空白で区切った言葉を全部ふくむ人
    var words: std.ArrayList([]const u8) = .empty;
    const q = ui.toUtf8(a, ui.getText(a, hSearch));
    var it = std.mem.tokenizeAny(u8, q, " \t");
    while (it.next()) |x| {
        var it2 = std.mem.tokenizeSequence(u8, x, "　");
        while (it2.next()) |y| {
            const n = book.normed(a, y);
            if (n.len > 0) words.append(a, n) catch {};
        }
    }
    const f = curSel(hFilter);
    var fm: ?usize = null; // 絞り込む記号
    if (f >= 2) {
        var k = f - 2;
        for (marks, 0..) |x, i| if (x.sym.len > 0) {
            if (k == 0) {
                fm = i;
                break;
            }
            k -= 1;
        };
    }
    view.clearRetainingCapacity();
    next: for (people, 0..) |r, i| {
        for (words.items) |x| if (std.mem.indexOf(u8, index[i], x) == null) continue :next;
        if (f == 1 and markOf(r) != null) continue;
        if (fm) |k| if (markOf(r) != k) continue;
        view.append(gpa, @intCast(i)) catch {};
    }
    if (sortCol != null) std.mem.sort(u32, view.items, {}, sortLess);

    selectNone();
    _ = w.SendMessageW(hList, w.LVM_SETITEMCOUNT, view.items.len, 0);
    if (keep) |ks| {
        var hit = false;
        for (view.items, 0..) |v, i| if (std.mem.indexOfScalar(u32, ks, people[v]) != null) {
            setSel(@intCast(i), !hit);
            hit = true;
        };
        if (!hit and view.items.len > 0) select(@intCast(@min(@as(usize, @intCast(@max(first, 0))), view.items.len - 1)));
    }
    _ = w.InvalidateRect(hList, null, 0);
    showCounts(a);
}

fn sortLess(_: void, x: u32, y: u32) bool {
    const c = cols[sortCol.?];
    const p = bk.?.get(people[x], c);
    const q = bk.?.get(people[y], c);
    // 空欄はいつも後ろ
    if ((p.text.len == 0) != (q.text.len == 0)) return p.text.len > 0;
    const pn = std.fmt.parseFloat(f64, p.text) catch null;
    const qn = std.fmt.parseFloat(f64, q.text) catch null;
    if (pn != null and qn != null) return if (sortDesc) pn.? > qn.? else pn.? < qn.?;
    const ps = if (p.kana.len > 0) p.kana else p.text;
    const qs = if (q.kana.len > 0) q.kana else q.text;
    return std.mem.order(u8, ps, qs) == if (sortDesc) std.math.Order.gt else std.math.Order.lt;
}

fn showCounts(a: std.mem.Allocator) void {
    var n: [MAX_MARKS + 1]usize = @splat(0);
    var none: usize = 0;
    for (people) |r| if (markOf(r)) |k| {
        n[k] += 1;
    } else {
        none += 1;
    };
    var o: std.ArrayList(u8) = .empty;
    o.appendSlice(a, std.fmt.allocPrint(a, T(" 全部で {d}人"), .{people.len}) catch "") catch {};
    if (view.items.len != people.len) o.appendSlice(a, std.fmt.allocPrint(a, T("（{d}人を表示中）"), .{view.items.len}) catch "") catch {};
    o.appendSlice(a, T(" ｜ ")) catch {};
    for (marks, 0..) |k, i| if (k.sym.len > 0) o.appendSlice(a, std.fmt.allocPrint(a, T("{s} {s} {d}　"), .{ k.sym, k.name, n[i] }) catch "") catch {};
    if (n[MAX_MARKS] > 0) o.appendSlice(a, std.fmt.allocPrint(a, T("その他 {d}　"), .{n[MAX_MARKS]}) catch "") catch {};
    o.appendSlice(a, std.fmt.allocPrint(a, T("未記録 {d}"), .{none}) catch "") catch {};
    ui.setText(hStat, u16z(a, o.items));
}

const ROW_COLORS = [MAX_MARKS + 1]u32{ w.rgb(0xDC, 0xF0, 0xD0), w.rgb(0xF8, 0xDA, 0xDA), w.rgb(0xFF, 0xF4, 0xC0), w.rgb(0xDC, 0xE6, 0xF8), w.rgb(0xEC, 0xDC, 0xF4), w.rgb(0xD4, 0xF0, 0xF0), w.rgb(0xE8, 0xE8, 0xE8) };

fn notify(lp: w.LPARAM) w.LRESULT {
    const p: usize = @bitCast(lp);
    const h: *const w.NMHDR = @ptrFromInt(p);
    if (h.hwndFrom != hList or bk == null) return 0;
    switch (h.code) {
        w.LVN_GETDISPINFOW => {
            const d: *w.NMLVDISPINFOW = @ptrFromInt(p);
            if (d.item.mask & 1 == 0) return 0;
            const buf = d.item.pszText orelse return 0;
            if (d.item.cchTextMax <= 0) return 0;
            buf[0] = 0;
            const i: usize = @intCast(@max(0, d.item.iItem));
            const c: usize = @intCast(@max(0, d.item.iSubItem));
            if (i >= view.items.len or c >= ncols) return 0;
            // 長い文は途中まで
            const t = bk.?.get(people[view.items[i]], cols[c]).text;
            const max: usize = @intCast(d.item.cchTextMax - 1);
            var n: usize = 0;
            var it = (std.unicode.Utf8View.init(t) catch return 0).iterator();
            while (it.nextCodepoint()) |cp| {
                if (n + 2 > max) break;
                if (cp >= 0x10000) {
                    buf[n] = @intCast(0xD800 + ((cp - 0x10000) >> 10));
                    buf[n + 1] = @intCast(0xDC00 + ((cp - 0x10000) & 0x3FF));
                    n += 2;
                } else {
                    buf[n] = if (cp < 32) ' ' else @intCast(cp);
                    n += 1;
                }
            }
            buf[n] = 0;
        },
        w.NM_CUSTOMDRAW => {
            const d: *w.NMLVCUSTOMDRAW = @ptrFromInt(p);
            if (d.dwDrawStage == 1) return 0x20; // 1行ずつ知らせてもらう
            if (d.dwDrawStage == 0x10001 and d.dwItemSpec < view.items.len) {
                if (markOf(people[view.items[d.dwItemSpec]])) |k| d.clrTextBk = ROW_COLORS[k];
            }
            return 0;
        },
        w.LVN_COLUMNCLICK => {
            const d: *const w.NMLISTVIEW = @ptrFromInt(p);
            const c: usize = @intCast(@max(0, d.iSubItem));
            // 昇順 → 降順 → 元の順番
            if (sortCol == null or sortCol.? != c) {
                sortCol = c;
                sortDesc = false;
            } else if (!sortDesc) sortDesc = true else sortCol = null;
            refresh(null);
        },
        else => {},
    }
    return 0;
}

// ---- 選択 ----

fn setSel(i: i32, focus: bool) void {
    const st: u32 = if (focus) 3 else 2;
    const it = w.LVITEMW{ .state = st, .stateMask = st };
    _ = w.SendMessageW(hList, w.LVM_SETITEMSTATE, @bitCast(@as(isize, i)), @bitCast(@intFromPtr(&it)));
    if (focus and i >= 0) _ = w.SendMessageW(hList, w.LVM_ENSUREVISIBLE, @intCast(i), 0);
}

fn selectNone() void {
    const it = w.LVITEMW{ .state = 0, .stateMask = 2 };
    _ = w.SendMessageW(hList, w.LVM_SETITEMSTATE, @bitCast(@as(isize, -1)), @bitCast(@intFromPtr(&it)));
}

fn select(i: i32) void {
    selectNone();
    setSel(i, true);
}

fn selectAll() void {
    setSel(-1, false);
}

fn nextSel(from: i32) i32 {
    return @intCast(w.SendMessageW(hList, w.LVM_GETNEXTITEM, @bitCast(@as(isize, from)), 2));
}

// =====================================================================
//  記録する
// =====================================================================

/// 変更をファイルに書く。書けたら true。
fn save(edits: []const book.Edit, forUndo: bool) bool {
    const b = bk.?;
    const wait = w.SetCursor(w.LoadCursorW(0, w.IDC_WAIT));
    defer _ = w.SetCursor(wait);
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    if (!sameStamp(getStamp(path.ptr), stamp)) {
        // 行がずれて別の人に記録してしまわないように、必ず読み直す
        ui.beep(.warn);
        ui.warn(hwnd, L("確認"), L("名簿が Excel など他のソフトで変更されています。\n新しい内容を読み込み直しますので、もう一度記録してください。"));
        reload();
        return false;
    }
    const ch = b.apply(a, edits) catch |e| {
        switch (e) {
            error.FormulaCell => fail("この列には数式が入っているため、書き込めません。\n「記録する列」で別の列を選ぶか、「列を追加」してください。", .{}),
            else => fail("記録できませんでした。({s})", .{@errorName(e)}),
        }
        return false;
    };
    const data = if (b.kind == .csv) enc_.encode(a, ch.file, enc) catch {
        fail("この CSV の文字コードでは書けない記号です。\nCSV を UTF-8 で保存し直すか、記号の設定を変えてください。", .{});
        return false;
    } else ch.file;
    if (!backedUp) {
        // 起動して最初に書き込む前に、元の名簿の控えを取る
        backedUp = w.CopyFileW(path.ptr, ui.cat(a, &.{ path, L(".bak") }).ptr, 0) != 0;
        if (!backedUp) {
            fail("名簿の控え（.bak）を作れなかったため、記録を中止しました。\nこのフォルダに書き込めるか確認してください。", .{});
            return false;
        }
    }
    ui.writeAll(a, path, data) catch {
        fail("名簿に書き込めませんでした。\nExcel で開いているときは、閉じてからもう一度お試しください。", .{});
        return false;
    };
    stamp = getStamp(path.ptr);
    if (forUndo) {
        // ch.prev は今の名簿のメモリを指しているので、commit の前に写しておく
        var u = Undo{ .mem = .init(gpa), .edits = undefined };
        const ua = u.mem.allocator();
        u.edits = ua.dupe(book.Edit, ch.prev) catch @panic("out of memory");
        for (u.edits) |*e| if (e.val.raw) |r| {
            e.val = .{ .raw = ua.dupe(u8, r) catch @panic("out of memory") };
        };
        undos.append(gpa, u) catch @panic("out of memory");
    }
    b.commit(ch, edits) catch @panic("out of memory");
    return true;
}

fn record(sym: []const u8) void {
    if (bk == null) return;
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    var rows: std.ArrayList(u32) = .empty;
    var last: i32 = -1;
    var i = nextSel(-1);
    while (i >= 0) : (i = nextSel(i)) {
        if (i < view.items.len) rows.append(a, people[view.items[@intCast(i)]]) catch {};
        last = i;
    }
    if (rows.items.len == 0) {
        ui.beep(.warn);
        ui.warn(hwnd, L("確認"), L("一覧から記録する人を選んでください。"));
        return;
    }
    // 氏名の列などを間違えて選んでいたときに、大事な文字を消さないための確認
    var other: usize = 0;
    for (rows.items) |r| if (markOf(r)) |k| if (k == MAX_MARKS) {
        other += 1;
    };
    if (other > 0) {
        const old = status(for (rows.items) |r| {
            if (markOf(r) == MAX_MARKS) break r;
        } else rows.items[0]);
        ui.beep(.warn);
        if (!ui.yesNo(hwnd, L("上書きの確認"), txt(a, "「{s}」の列には、出欠の記号ではない文字がすでに入っています。\n（例: {s}）\n\n{d}人分を上書きしてもよろしいですか？", .{ if (target) |t| colLabel(a, t) else "", old, other }))) return;
    }
    if (target == null) {
        if (sym.len == 0) return;
        if (!makeColumn(T("出欠"))) return;
    }
    const es = a.alloc(book.Edit, rows.items.len) catch return;
    for (rows.items, es) |r, *e| e.* = .{ .row = r, .col = target.?, .val = .{ .text = sym } };
    if (!save(es, true)) return;
    changed(rows.items);
    if (ui.isChecked(hNext) and rows.items.len == 1 and last >= 0) {
        // 絞り込みで本人が一覧から消えたときは、同じ位置がもう次の人になっている
        const now = nextSel(-1);
        const still = now >= 0 and now < view.items.len and people[view.items[@intCast(now)]] == rows.items[0];
        if (still and now + 1 < view.items.len) select(now + 1);
    }
}

fn changed(rows: []const u32) void {
    for (people, index) |r, *x| if (std.mem.indexOfScalar(u32, rows, r) != null) {
        x.* = makeIndex(r);
    };
    refresh(rows);
    updateEnable();
}

fn undo() void {
    if (bk == null or undos.items.len == 0) return;
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const es = undos.items[undos.items.len - 1].edits;
    const rows = m.allocator().alloc(u32, es.len) catch return;
    for (es, rows) |e, *r| r.* = e.row;
    if (!save(es, false)) return;
    var u = undos.pop().?;
    u.mem.deinit();
    changed(rows);
}

/// 右端に見出しだけの列を作って、記録する列にする
fn makeColumn(name: []const u8) bool {
    const b = bk.?;
    const c = b.ncols;
    if (!save(&.{.{ .row = header, .col = c, .val = .{ .text = name } }}, false)) return false;
    clearUndo();
    target = c;
    b.ncols = @max(b.ncols, c + 1);
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    fillColumns(m.allocator());
    remember();
    // 一覧は同じ並びのまま左端の列だけ差し替わる
    cols[0] = c;
    return true;
}

fn addColumn() void {
    if (bk == null) return;
    var m = std.heap.ArenaAllocator.init(gpa);
    defer m.deinit();
    const a = m.allocator();
    var t = w.SYSTEMTIME{};
    w.GetLocalTime(&t);
    var f = [_]Field{.{ .x = 110, .y = 40, .w = 200, .text = txt(a, "出欠 {d}/{d}", .{ t.wMonth, t.wDay }) }};
    const lb = [_]Lab{ .{ .x = 14, .y = 14, .w = 330, .t = L("名簿の右端に、出欠を書く列を追加します。") }, .{ .x = 14, .y = 44, .w = 94, .t = L("列の名前：") } };
    while (true) {
        if (!form(L("列を追加"), 340, 120, &lb, &f, false)) return;
        const name = std.mem.trim(u8, ui.toUtf8(a, f[0].text), " ");
        if (name.len == 0) {
            ui.warn(hwnd, L("確認"), L("列の名前を入力してください。"));
            continue;
        }
        for (0..bk.?.ncols) |c| if (std.mem.eql(u8, headText(c), name)) {
            ui.warn(hwnd, L("確認"), L("同じ名前の列がすでにあります。別の名前にしてください。"));
            break;
        } else {
            if (makeColumn(name)) setupList();
            updateEnable();
            return;
        };
    }
}

// =====================================================================
//  小さな入力画面 (列の追加と記号の設定で共通)
// =====================================================================

const Field = struct { x: i32, y: i32, w: i32, text: [:0]const u16, limit: usize = 40, h: w.HANDLE = 0 };
const Lab = struct { x: i32, y: i32, w: i32, t: [:0]const u16 };
var formWnd: w.HANDLE = 0;
var formResult: enum { open, ok, cancel, reset } = .open;

fn formProc(h: w.HANDLE, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    switch (msg) {
        w.WM_COMMAND => {
            switch (wp & 0xFFFF) {
                1 => formResult = .ok,
                2 => formResult = .cancel,
                3 => formResult = .reset,
                else => {},
            }
            return 0;
        },
        w.WM_DRAWITEM => {
            ui.drawButton(lp, &.{});
            return 1;
        },
        w.WM_CTLCOLORSTATIC => return ui.ctlColor(wp, null),
        w.WM_CLOSE => {
            formResult = .cancel;
            return 0;
        },
        else => return w.DefWindowProcW(h, msg, wp, lp),
    }
}

/// OK なら true。入力は fields[].text に入る (perm のメモリ)。
fn form(title: [:0]const u16, cw: i32, ch: i32, labels: []const Lab, fields: []Field, canReset: bool) bool {
    const st = w.WS_CAPTION | w.WS_SYSMENU | w.WS_POPUP;
    var r = w.RECT{ .right = s(cw), .bottom = s(ch) };
    _ = w.AdjustWindowRectEx(&r, st, 0, 0);
    var o = w.RECT{};
    _ = w.GetWindowRect(hwnd, &o);
    const fw = r.right - r.left;
    const fh = r.bottom - r.top;
    formWnd = w.CreateWindowExW(0, L("ShukketsuForm"), title.ptr, st, o.left + @divTrunc(o.right - o.left - fw, 2), o.top + @divTrunc(o.bottom - o.top - fh, 2), fw, fh, hwnd, 0, ui.hInst, 0);
    for (labels) |l| _ = ui.label(formWnd, l.t.ptr, l.x, l.y, l.w, 16, ui.f9, 0);
    for (fields) |*f| {
        f.h = ui.edit(formWnd, f.x, f.y, f.w, 22, 0, false);
        _ = w.SendMessageW(f.h, w.EM_LIMITTEXT, f.limit, 0);
        ui.setText(f.h, f.text);
    }
    if (canReset) _ = ui.button(formWnd, L("最初の設定に戻す"), 14, ch - 36, 116, 26, 3, ui.f9);
    _ = ui.button(formWnd, L("OK"), cw - 184, ch - 36, 80, 26, 1, ui.f9);
    _ = ui.button(formWnd, L("キャンセル"), cw - 96, ch - 36, 84, 26, 2, ui.f9);
    formResult = .open;
    _ = w.EnableWindow(hwnd, 0);
    _ = w.ShowWindow(formWnd, w.SW_SHOW);
    _ = w.SetFocus(fields[0].h);
    _ = w.SendMessageW(fields[0].h, w.EM_SETSEL, 0, -1);
    var m = w.MSG{};
    while (formResult == .open and w.GetMessageW(&m, 0, 0, 0) > 0) {
        if (w.IsDialogMessageW(formWnd, &m) == 0) {
            _ = w.TranslateMessage(&m);
            _ = w.DispatchMessageW(&m);
        }
        if (formResult == .reset) {
            for (fields, 0..) |f, i| ui.setText(f.h, u16z(perm.allocator(), DEF_MARKS[i / 2][i % 2]));
            formResult = .open;
        }
    }
    const ok = formResult == .ok;
    if (ok) for (fields) |*f| {
        f.text = ui.cat(perm.allocator(), &.{ui.getText(perm.allocator(), f.h)});
    };
    _ = w.EnableWindow(hwnd, 1);
    _ = w.DestroyWindow(formWnd);
    return ok;
}

fn editMarks() void {
    const a = perm.allocator();
    var f: [MAX_MARKS * 2]Field = undefined;
    var lb: [MAX_MARKS + 3]Lab = undefined;
    lb[0] = .{ .x = 14, .y = 12, .w = 320, .t = L("名簿に書き込む記号と、ボタンの名前を決めてください。") };
    lb[1] = .{ .x = 80, .y = 36, .w = 80, .t = L("記号") };
    lb[2] = .{ .x = 170, .y = 36, .w = 120, .t = L("ボタンの名前") };
    for (0..MAX_MARKS) |i| {
        const y: i32 = 54 + @as(i32, @intCast(i)) * 26;
        lb[3 + i] = .{ .x = 14, .y = y + 3, .w = 60, .t = txt(a, "ボタン{d}", .{i + 1}) };
        f[i * 2] = .{ .x = 80, .y = y, .w = 80, .text = u16z(a, marks[i].sym), .limit = 10 };
        f[i * 2 + 1] = .{ .x = 170, .y = y, .w = 150, .text = u16z(a, marks[i].name), .limit = 6 };
    }
    again: while (true) {
        if (!form(L("記号の設定"), 340, 260, &lb, &f, true)) return;
        var n: usize = 0;
        var ks: [MAX_MARKS][]const u8 = undefined;
        for (0..MAX_MARKS) |i| {
            ks[i] = book.normed(a, ui.toUtf8(a, f[i * 2].text));
            if (ks[i].len == 0) continue;
            n += 1;
            for (ks[0..i]) |x| if (std.mem.eql(u8, x, ks[i])) {
                ui.warn(hwnd, L("確認"), L("同じ記号が2つあります。（× と X は同じ記号として数えます）"));
                continue :again;
            };
        }
        if (n > 0) break;
        ui.warn(hwnd, L("確認"), L("記号を1つ以上入力してください。"));
    }
    for (0..MAX_MARKS) |i| {
        marks[i] = .{ .sym = ui.toUtf8(a, f[i * 2].text), .name = ui.toUtf8(a, f[i * 2 + 1].text), .key = book.normed(a, ui.toUtf8(a, f[i * 2].text)) };
        if (marks[i].key.len == 0) marks[i].sym = "";
    }
    setMarkButtons();
    layout();
    refresh(null);
    _ = w.UpdateWindow(hwnd);
    for (0..MAX_MARKS) |i| {
        iniSet(L("marks"), txt(a, "sym{d}", .{i + 1}), f[i * 2].text);
        iniSet(L("marks"), txt(a, "name{d}", .{i + 1}), f[i * 2 + 1].text);
    }
}

// =====================================================================

fn showHelp() void {
    ui.info(hwnd, L("使い方"), L("【使い方】\n\n" ++
        "1. 「参照...」で名簿（Excel か CSV）を選びます。\n" ++
        "   名簿をこの画面に落としてもOKです。\n" ++
        "2. 「記録する列」に、出欠を書く列を選びます。\n" ++
        "   毎回の出欠を残したいときは「列を追加」で日付の列を作ります。\n" ++
        "3. 名前・会社名・電話番号などでさがします。\n" ++
        "   ひらがな/カタカナ、全角/半角、髙/高 の違いは気にしなくてOKです。\n" ++
        "4. 人を選んで「○ 出席」などのボタンを押すと、すぐ名簿に保存されます。\n" ++
        "   Ctrl や Shift を押しながら選ぶと、まとめて記録できます。\n\n" ++
        "【キーボードだけで受付するとき】\n" ++
        "  名前を入力 → Enter → 1（出席）→ 次の名前を入力 …\n" ++
        "  1～6: 記録　Delete: 記録を消す　Ctrl+Z: 元に戻す\n" ++
        "  Ctrl+F: さがす　Ctrl+A: 全員を選ぶ　F5: 読み込み直す\n\n" ++
        "※ 記号やボタンの名前は「設定」で変えられます。\n" ++
        "※ 名簿を Excel で開いている間は書き込めません。\n" ++
        "※ 最初に書き込む前の名簿は「名簿の名前.bak」に残ります。"));
}

fn showAbout() void {
    ui.info(hwnd, L("このソフトについて"), lang.raw(T(APP) ++ "  " ++ VER ++ "\n\n" ++
        T("お手持ちの名簿に出欠を書き込むソフトです。\n\n■ 使える名簿\nExcel (.xlsx / .xlsm)、CSV\n（古い .xls は .xlsx で保存し直してください）\n\n■ 動作環境\nWindows 10 / 11（64bit）\nExcel が入っていなくても動きます。")));
}
