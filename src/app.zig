// 道具箱の全ソフト共通の骨組み。
// 画面の大きさ変更・一覧・別スレッド・設定ファイル・ファイル選びなどをここにまとめてある。
const std = @import("std");
pub const w = @import("win32.zig");
pub const ui = @import("ui.zig");
pub const L = ui.L;
pub const lang = @import("lang.zig");
pub const T = lang.T;
pub const Str = ui.Str;
pub const gpa = std.heap.page_allocator;
pub const Alloc = std.mem.Allocator;

pub const Item = struct { usize, ?[*:0]const u16 };
pub const Spec = struct {
    name: [:0]const u16, // 画面と設定ファイルの名前
    sub: [:0]const u16,
    width: i32,
    height: i32,
    resize: bool = false,
    menu: []const Item = &.{},
    help: [:0]const u16,
    about: [:0]const u16,
    build: *const fn () void,
    command: *const fn (usize, usize) void,
    drop: ?*const fn ([]Str) void = null,
    message: ?*const fn (u32, w.WPARAM, w.LPARAM) bool = null,
    key: ?*const fn (w.HANDLE, usize) bool = null,
    paint: ?*const fn (w.HANDLE) void = null,
    close: ?*const fn () bool = null,
};

pub const Anchor = enum { lt, wide, rt, lb, rb, wideb, full };
const Placed = struct { h: w.HANDLE, r: [4]i32, an: Anchor };

pub var hwnd: w.HANDLE = 0;
pub var spec: Spec = undefined;
pub var perm = std.heap.ArenaAllocator.init(gpa);
pub var prog = ui.Progress{};
var placed: std.ArrayList(Placed) = .empty;
var progAt: ?Placed = null;
var bold: std.ArrayList(w.HANDLE) = .empty;
var red: std.ArrayList(w.HANDLE) = .empty;
var hStat: w.HANDLE = 0;
var ini: [:0]const u16 = undefined;
var built = false;

const IDM_EXIT = 9001;
const IDM_HELP = 9002;
const IDM_ABOUT = 9003;
const WM_DONE = w.WM_APP + 1;
const BOTTOM = 20; // ステータスバー

pub const A = struct { // 1回の処理だけで使うメモリ
    m: std.heap.ArenaAllocator = .init(gpa),
    pub fn a(self: *A) Alloc {
        return self.m.allocator();
    }
    pub fn free(self: *A) void {
        self.m.deinit();
    }
};

pub fn run(sp: Spec) c_int {
    spec = sp;
    ui.init();
    w.InitCommonControls();
    _ = w.CoInitialize(0);
    const a = perm.allocator();
    ini = ui.cat(a, &.{ ui.exeDir(a), L("\\"), sp.name, L(".ini") });
    ui.registerClass(L("XpToolWnd"), &wndProc);
    ui.registerClass(L("XpToolForm"), &formProc);
    const st: u32 = if (sp.resize) w.WS_OVERLAPPEDWINDOW else w.WS_CAPTION | w.WS_SYSMENU | w.WS_MINIMIZEBOX;
    var r = w.RECT{ .right = ui.s(sp.width), .bottom = ui.s(sp.height) };
    _ = w.AdjustWindowRectEx(&r, st, 1, 0);
    const cw = r.right - r.left;
    const ch = r.bottom - r.top;
    hwnd = w.CreateWindowExW(0, L("XpToolWnd"), sp.name.ptr, st, @max(0, @divTrunc(w.GetSystemMetrics(0) - cw, 2)), @max(0, @divTrunc(w.GetSystemMetrics(1) - ui.s(40) - ch, 2)), cw, ch, 0, 0, ui.hInst, 0);
    var items: std.ArrayList(Item) = .empty;
    items.appendSlice(a, sp.menu) catch {};
    if (sp.menu.len > 0) items.append(a, .{ 0, null }) catch {};
    items.append(a, .{ IDM_EXIT, L("終了(&X)") }) catch {};
    const bar = w.CreateMenu();
    for ([_]struct { [*:0]const u16, []const Item }{
        .{ L("ファイル(&F)"), items.items },
        .{ L("ヘルプ(&H)"), &.{ .{ IDM_HELP, L("使い方(&H)") }, .{ 0, null }, .{ IDM_ABOUT, L("このソフトについて(&A)...") } } },
    }) |g| {
        const pm = w.CreatePopupMenu();
        for (g[1]) |i| _ = w.AppendMenuW(pm, if (i[1] != null) w.MF_STRING else w.MF_SEPARATOR, i[0], i[1]);
        _ = w.AppendMenuW(bar, w.MF_POPUP, pm, g[0]);
    }
    _ = w.SetMenu(hwnd, bar);
    hStat = ui.control(hwnd, L("STATIC"), L("準備完了"), w.SS_LEFT | w.SS_NOPREFIX | w.SS_CENTERIMAGE | w.SS_ENDELLIPSIS, w.WS_EX_STATICEDGE, 0, sp.height - BOTTOM, sp.width, BOTTOM, 0, ui.f9);
    placed.append(gpa, .{ .h = hStat, .r = .{ 0, sp.height - BOTTOM, sp.width, BOTTOM }, .an = .wideb }) catch {};
    sp.build();
    built = true;
    layout();
    if (sp.drop != null) w.DragAcceptFiles(hwnd, 1);
    _ = w.ShowWindow(hwnd, w.SW_SHOW);
    _ = w.UpdateWindow(hwnd);
    for (placed.items) |p| if (focusable(p.h)) {
        _ = w.SetFocus(p.h);
        break;
    };
    if (sp.drop) |f| {
        var argc: i32 = 0;
        if (w.CommandLineToArgvW(w.GetCommandLineW(), &argc)) |argv| if (argc > 1) {
            const l = a.alloc(Str, @intCast(argc - 1)) catch return 1;
            for (l, 1..) |*x, i| x.* = fullPath(a, std.mem.span(argv[i]));
            f(l);
        };
    }
    var m = w.MSG{};
    while (w.GetMessageW(&m, 0, 0, 0) > 0) {
        if (editKey(hwnd, &m)) continue;
        if (m.message == w.WM_KEYDOWN) if (sp.key) |k| if (k(m.hwnd, m.wParam)) continue;
        if (w.IsDialogMessageW(hwnd, &m) != 0) continue;
        _ = w.TranslateMessage(&m);
        _ = w.DispatchMessageW(&m);
    }
    return 0;
}

/// 昔の入力欄の足りない所を補う: Ctrl+A で全部選ぶ、何行も書ける欄から Tab で次へ移る
fn editKey(top: w.HANDLE, m: *const w.MSG) bool {
    if (m.message != w.WM_KEYDOWN) return false;
    const all = m.wParam == 'A' and w.GetKeyState(w.VK_CONTROL) < 0 and w.GetKeyState(0x12) >= 0;
    const tab = m.wParam == 9 and w.GetKeyState(w.VK_CONTROL) >= 0;
    if (!all and !tab) return false;
    var b: [32]u16 = undefined;
    const n = w.GetClassNameW(m.hwnd, &b, b.len);
    if (!ui.eqlIgnoreCase(b[0..@intCast(n)], L("Edit"))) return false;
    if (all) {
        _ = w.SendMessageW(m.hwnd, w.EM_SETSEL, 0, -1);
        return true;
    }
    if (w.GetWindowLongW(m.hwnd, -16) & 0x4 == 0) return false; // 1行の欄は普通の動きに任せる
    _ = w.SetFocus(w.GetNextDlgTabItem(top, m.hwnd, @intFromBool(w.GetKeyState(0x10) < 0)));
    return true;
}

fn focusable(h: w.HANDLE) bool {
    return w.GetWindowLongW(h, -16) & 0x00010000 != 0;
}

fn move(p: Placed) [4]i32 {
    var r = w.RECT{};
    _ = w.GetClientRect(hwnd, &r);
    const s = ui.s;
    const dx = r.right - s(spec.width);
    const dy = r.bottom - s(spec.height);
    var o = [4]i32{ s(p.r[0]), s(p.r[1]), s(p.r[2]), s(p.r[3]) };
    switch (p.an) {
        .lt => {},
        .wide => o[2] += dx,
        .rt => o[0] += dx,
        .lb => o[1] += dy,
        .rb => {
            o[0] += dx;
            o[1] += dy;
        },
        .wideb => {
            o[1] += dy;
            o[2] += dx;
        },
        .full => {
            o[2] += dx;
            o[3] += dy;
        },
    }
    return o;
}

fn layout() void {
    if (!built) return;
    for (placed.items) |p| {
        const o = move(p);
        _ = w.SetWindowPos(p.h, 0, o[0], o[1], o[2], o[3], w.SWP_NOZORDER | w.SWP_NOACTIVATE);
    }
    if (progAt) |p| {
        const o = move(p);
        prog.rect = .{ .left = o[0], .top = o[1], .right = o[0] + o[2], .bottom = o[1] + o[3] };
    }
    _ = w.InvalidateRect(hwnd, null, 1);
}

fn wndProc(h: w.HANDLE, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    if (built) if (spec.message) |f| if (f(msg, wp, lp)) return 0;
    switch (msg) {
        w.WM_PAINT => {
            var ps = w.PAINTSTRUCT{};
            const dc = w.BeginPaint(h, &ps);
            var r = w.RECT{};
            _ = w.GetClientRect(h, &r);
            ui.drawHeader(dc, r.right, spec.name, spec.sub, L("ver 1.0.1"), &ui.exeIcon);
            if (progAt != null) prog.draw(dc);
            if (spec.paint) |f| f(dc);
            _ = w.EndPaint(h, &ps);
            return 0;
        },
        w.WM_SIZE => {
            if (wp != 1) layout();
            return 0;
        },
        w.WM_GETMINMAXINFO => {
            if (spec.resize) {
                const mm: *w.MINMAXINFO = @ptrFromInt(@as(usize, @bitCast(lp)));
                var r = w.RECT{ .right = ui.s(spec.width), .bottom = ui.s(spec.height) };
                _ = w.AdjustWindowRectEx(&r, w.WS_OVERLAPPEDWINDOW, 1, 0);
                mm.ptMinTrackSize = .{ .x = r.right - r.left, .y = r.bottom - r.top };
            }
            return 0;
        },
        w.WM_DRAWITEM => {
            ui.drawButton(lp, bold.items);
            return 1;
        },
        w.WM_CTLCOLORSTATIC => {
            const c: w.HANDLE = @bitCast(lp);
            if (std.mem.indexOfScalar(w.HANDLE, red.items, c) != null) return ui.ctlColor(wp, w.rgb(0xAA, 0, 0));
            return ui.ctlColor(wp, null);
        },
        w.WM_NOTIFY => return notify(lp),
        w.WM_COMMAND => {
            const id = wp & 0xFFFF;
            switch (id) {
                IDM_EXIT => _ = w.SendMessageW(h, w.WM_CLOSE, 0, 0),
                IDM_HELP => ui.info(h, L("使い方"), spec.help),
                IDM_ABOUT => ui.info(h, L("このソフトについて"), spec.about),
                0, 2 => {},
                else => if (built and (!busy or id == stopId)) spec.command(id, wp >> 16),
            }
            return 0;
        },
        w.WM_DROPFILES => {
            const f = ui.dropFiles(perm.allocator(), wp);
            if (!busy) spec.drop.?(f);
            return 0;
        },
        w.WM_TIMER => if (wp == 77) {
            const t = total.load(.monotonic);
            if (t == 0) prog.step() else {
                prog.busy = false;
                prog.frac = @as(f32, @floatFromInt(@min(count.load(.monotonic), t))) / @as(f32, @floatFromInt(t));
            }
            _ = w.InvalidateRect(h, &prog.rect, 0);
            return 0;
        },
        WM_DONE => {
            _ = w.KillTimer(h, 77);
            busy = false;
            prog.busy = false;
            prog.frac = if (stopFlag.load(.monotonic)) 0 else 1;
            for (wasOn.items) |c| ui.enable(c, true);
            wasOn.clearRetainingCapacity();
            _ = w.InvalidateRect(h, &prog.rect, 0);
            jobDone();
            return 0;
        },
        w.WM_CLOSE => {
            if (busy) {
                if (!ask("まだ処理中です。\n中止して終了してもよろしいですか？", .{})) return 0;
                stopFlag.store(true, .monotonic);
            }
            if (spec.close) |f| if (!f()) return 0;
            _ = w.DestroyWindow(h);
            return 0;
        },
        w.WM_DESTROY => {
            w.PostQuitMessage(0);
            return 0;
        },
        else => {},
    }
    return w.DefWindowProcW(h, msg, wp, lp);
}

// =====================================================================
//  部品を置く (座標は 96dpi 換算、最後の引数は大きさを変えたときの付き方)
// =====================================================================

fn put(h: w.HANDLE, x: i32, y: i32, cw: i32, ch: i32, an: Anchor) w.HANDLE {
    placed.append(gpa, .{ .h = h, .r = .{ x, y, cw, ch }, .an = an }) catch {};
    return h;
}

pub fn group(t: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, an: Anchor) void {
    _ = put(ui.control(hwnd, L("BUTTON"), t, w.BS_GROUPBOX, 0, x, y, cw, ch, 0, ui.f9), x, y, cw, ch, an);
}
pub fn label(t: [*:0]const u16, x: i32, y: i32, cw: i32, an: Anchor) w.HANDLE {
    return put(ui.label(hwnd, t, x, y, cw, 16, ui.f9, 0), x, y, cw, 16, an);
}
/// 直前に置いた部品の高さを変える
pub fn resizeLast(ch: i32) void {
    placed.items[placed.items.len - 1].r[3] = ch;
}
pub fn note(t: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, an: Anchor) w.HANDLE {
    const h = ui.label(hwnd, t, x, y, cw, ch, ui.f8, 0);
    red.append(gpa, h) catch {};
    return put(h, x, y, cw, ch, an);
}
pub fn button(t: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, id: usize, an: Anchor) w.HANDLE {
    return put(ui.button(hwnd, t, x, y, cw, ch, id, ui.f9), x, y, cw, ch, an);
}
pub fn bigButton(t: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, id: usize, an: Anchor) w.HANDLE {
    const h = ui.button(hwnd, t, x, y, cw, ch, id, ui.f10b);
    bold.append(gpa, h) catch {};
    return put(h, x, y, cw, ch, an);
}
pub fn edit(x: i32, y: i32, cw: i32, id: usize, style: u32, an: Anchor) w.HANDLE {
    return put(ui.control(hwnd, L("EDIT"), L(""), w.ES_AUTOHSCROLL | w.WS_TABSTOP | style, w.WS_EX_CLIENTEDGE, x, y, cw, 22, id, ui.f9), x, y, cw, 22, an);
}
pub fn memo(x: i32, y: i32, cw: i32, ch: i32, id: usize, style: u32, an: Anchor) w.HANDLE {
    return put(ui.control(hwnd, L("EDIT"), L(""), w.ES_MULTILINE | w.ES_AUTOVSCROLL | w.ES_WANTRETURN | w.WS_VSCROLL | w.WS_TABSTOP | style, w.WS_EX_CLIENTEDGE, x, y, cw, ch, id, ui.f9), x, y, cw, ch, an);
}
pub fn check(t: [*:0]const u16, x: i32, y: i32, cw: i32, id: usize, checked: bool, an: Anchor) w.HANDLE {
    return put(ui.check(hwnd, t, x, y, cw, 18, id, checked), x, y, cw, 18, an);
}
pub fn combo(items: []const [:0]const u16, first: usize, x: i32, y: i32, cw: i32, id: usize, an: Anchor) w.HANDLE {
    const h = ui.control(hwnd, L("COMBOBOX"), L(""), w.CBS_DROPDOWNLIST | w.WS_VSCROLL | w.WS_TABSTOP, 0, x, y, cw, 300, id, ui.f9);
    for (items) |t| _ = w.SendMessageW(h, w.CB_ADDSTRING, 0, @bitCast(@intFromPtr(t.ptr)));
    _ = w.SendMessageW(h, w.CB_SETCURSEL, first, 0);
    return put(h, x, y, cw, 300, an);
}
pub fn sel(h: w.HANDLE) usize {
    const i = w.SendMessageW(h, w.CB_GETCURSEL, 0, 0);
    return if (i < 0) 0 else @intCast(i);
}
pub fn setSel(h: w.HANDLE, i: usize) void {
    _ = w.SendMessageW(h, w.CB_SETCURSEL, i, 0);
}
pub fn progress(x: i32, y: i32, cw: i32, an: Anchor) void {
    progAt = .{ .h = 0, .r = .{ x, y, cw, 18 }, .an = an };
}
pub fn on(h: w.HANDLE) bool {
    return ui.isChecked(h);
}

// ---- 一覧 ----

pub const Col = struct { [:0]const u16, i32 };
pub const List = struct {
    h: w.HANDLE = 0,
    text: *const fn (Alloc, usize, usize) Str = undefined,
    color: ?*const fn (usize) ?u32 = null,
    click: ?*const fn (usize, usize) void = null,
    dbl: ?*const fn (usize) void = null,
    head: ?*const fn (usize) void = null,

    pub fn create(self: *List, cols: []const Col, x: i32, y: i32, cw: i32, ch: i32, id: usize, an: Anchor) void {
        self.h = put(ui.control(hwnd, L("SysListView32"), L(""), w.LVS_REPORT | w.LVS_OWNERDATA | w.LVS_SHOWSELALWAYS | w.WS_TABSTOP | @as(u32, if (self.head == null) 0x8000 else 0), w.WS_EX_CLIENTEDGE, x, y, cw, ch, id, ui.f9), x, y, cw, ch, an);
        _ = w.SendMessageW(self.h, w.LVM_SETEXTENDEDLISTVIEWSTYLE, 0x21, 0x21);
        for (cols, 0..) |c, i| {
            const lc = w.LVCOLUMNW{ .mask = 2 | 4 | 8, .cx = ui.s(c[1]), .pszText = c[0].ptr, .iSubItem = @intCast(i) };
            _ = w.SendMessageW(self.h, w.LVM_INSERTCOLUMNW, i, @bitCast(@intFromPtr(&lc)));
        }
        lists.append(gpa, self) catch {};
    }
    pub fn setCount(self: *List, n: usize) void {
        _ = w.SendMessageW(self.h, w.LVM_SETITEMCOUNT, n, 0);
        _ = w.InvalidateRect(self.h, null, 0);
    }
    pub fn redraw(self: *List) void {
        _ = w.InvalidateRect(self.h, null, 0);
    }
    pub fn next(self: *List, from: i32) i32 {
        return @intCast(w.SendMessageW(self.h, w.LVM_GETNEXTITEM, @bitCast(@as(isize, from)), 2));
    }
    pub fn first(self: *List) ?usize {
        const i = self.next(-1);
        return if (i < 0) null else @intCast(i);
    }
    pub fn select(self: *List, i: i32, on_: bool) void { // -1 = 全部
        const st: u32 = if (on_ and i >= 0) 3 else if (on_) 2 else 0;
        const it = w.LVITEMW{ .state = st, .stateMask = if (on_) st else 3 };
        _ = w.SendMessageW(self.h, w.LVM_SETITEMSTATE, @bitCast(@as(isize, i)), @bitCast(@intFromPtr(&it)));
        if (i >= 0 and on_) _ = w.SendMessageW(self.h, w.LVM_ENSUREVISIBLE, @intCast(i), 0);
    }
};
var lists: std.ArrayList(*List) = .empty;
var cellMem = std.heap.ArenaAllocator.init(gpa);

fn notify(lp: w.LPARAM) w.LRESULT {
    const p: usize = @bitCast(lp);
    const h: *const w.NMHDR = @ptrFromInt(p);
    const l = for (lists.items) |x| {
        if (x.h == h.hwndFrom) break x;
    } else return 0;
    switch (h.code) {
        w.LVN_GETDISPINFOW => {
            const d: *w.NMLVDISPINFOW = @ptrFromInt(p);
            const buf = d.item.pszText orelse return 0;
            if (d.item.mask & 1 == 0 or d.item.cchTextMax <= 0 or d.item.iItem < 0) return 0;
            _ = cellMem.reset(.retain_capacity);
            const t = l.text(cellMem.allocator(), @intCast(d.item.iItem), @intCast(d.item.iSubItem));
            const n = @min(t.len, @as(usize, @intCast(d.item.cchTextMax - 1)));
            for (t[0..n], 0..) |c, i| buf[i] = if (c < 32) ' ' else c;
            buf[n] = 0;
        },
        w.NM_CUSTOMDRAW => {
            const f = l.color orelse return 0;
            const d: *w.NMLVCUSTOMDRAW = @ptrFromInt(p);
            if (d.dwDrawStage == 1) return 0x20;
            if (d.dwDrawStage == 0x10001) if (f(d.dwItemSpec)) |c| {
                d.clrTextBk = c;
            };
        },
        w.NM_CLICK => if (l.click) |f| {
            const d: *const w.NMLISTVIEW = @ptrFromInt(p);
            if (d.iItem >= 0 and !busy) f(@intCast(d.iItem), @intCast(@max(0, d.iSubItem)));
        },
        w.NM_DBLCLK => if (l.dbl) |f| {
            const d: *const w.NMLISTVIEW = @ptrFromInt(p);
            if (d.iItem >= 0 and !busy) f(@intCast(d.iItem));
        },
        w.LVN_COLUMNCLICK => if (l.head) |f| {
            const d: *const w.NMLISTVIEW = @ptrFromInt(p);
            if (!busy) f(@intCast(@max(0, d.iSubItem)));
        },
        else => {},
    }
    return 0;
}

// =====================================================================
//  文字とメッセージ
// =====================================================================

/// UTF-8 → UTF-16
pub fn u(a: Alloc, t: []const u8) [:0]u16 {
    const buf = a.alloc(u16, t.len) catch @panic("out of memory");
    const n = std.unicode.utf8ToUtf16Le(buf, t) catch blk: {
        for (t, 0..) |c, i| buf[i] = if (c < 128) c else '?';
        break :blk t.len;
    };
    return ui.cat(a, &.{buf[0..n]});
}
pub fn u8s(a: Alloc, t: Str) []const u8 {
    return ui.toUtf8(a, t);
}
pub fn fmt(a: Alloc, comptime f: []const u8, args: anytype) [:0]u16 {
    return u(a, print(a, f, args));
}
/// 訳してから組み立てる (UTF-8)
pub fn print(a: Alloc, comptime f: []const u8, args: anytype) []const u8 {
    return std.fmt.allocPrint(a, T(f), args) catch @panic("out of memory");
}
pub fn status(comptime f: []const u8, args: anytype) void {
    var m = A{};
    defer m.free();
    ui.setText(hStat, ui.cat(m.a(), &.{ L(" "), fmt(m.a(), f, args) }));
}
pub fn info(comptime f: []const u8, args: anytype) void {
    var m = A{};
    defer m.free();
    ui.beep(.ok);
    ui.info(hwnd, L("完了"), fmt(m.a(), f, args));
}
pub fn warn(comptime f: []const u8, args: anytype) void {
    var m = A{};
    defer m.free();
    ui.beep(.warn);
    ui.warn(hwnd, L("確認"), fmt(m.a(), f, args));
}
pub fn err(comptime f: []const u8, args: anytype) void {
    var m = A{};
    defer m.free();
    ui.beep(.err);
    ui.err(hwnd, L("エラー"), fmt(m.a(), f, args));
}
pub fn ask(comptime f: []const u8, args: anytype) bool {
    var m = A{};
    defer m.free();
    return ui.yesNo(hwnd, L("確認"), fmt(m.a(), f, args));
}
pub fn getText(a: Alloc, h: w.HANDLE) Str {
    return ui.getText(a, h);
}
pub fn getText8(a: Alloc, h: w.HANDLE) []const u8 {
    return u8s(a, ui.getText(a, h));
}
pub fn getInt(h: w.HANDLE) ?i64 {
    var m = A{};
    defer m.free();
    return std.fmt.parseInt(i64, std.mem.trim(u8, getText8(m.a(), h), " "), 10) catch null;
}
pub fn setText(h: w.HANDLE, comptime f: []const u8, args: anytype) void {
    var m = A{};
    defer m.free();
    ui.setText(h, fmt(m.a(), f, args));
}
/// 1234567 → "1,234,567"
pub fn comma(a: Alloc, n: u64) []const u8 {
    const t = std.fmt.allocPrint(a, "{d}", .{n}) catch return "";
    var o: std.ArrayList(u8) = .empty;
    for (t, 0..) |c, i| {
        if (i > 0 and (t.len - i) % 3 == 0) o.append(a, ',') catch {};
        o.append(a, c) catch {};
    }
    return o.items;
}
pub fn sizeText(a: Alloc, n: u64) []const u8 {
    const f: f64 = @floatFromInt(n);
    if (n >= 1 << 30) return std.fmt.allocPrint(a, "{d:.2} GB", .{f / 1073741824.0}) catch "";
    if (n >= 1 << 20) return std.fmt.allocPrint(a, "{d:.1} MB", .{f / 1048576.0}) catch "";
    if (n >= 1 << 10) return std.fmt.allocPrint(a, "{d:.1} KB", .{f / 1024.0}) catch "";
    return std.fmt.allocPrint(a, "{d} B", .{n}) catch "";
}

// ---- 設定ファイル ----

pub fn iniGet(a: Alloc, key: [*:0]const u16, def: [*:0]const u16) [:0]const u16 {
    var buf: [2048]u16 = undefined;
    const n = w.GetPrivateProfileStringW(L("option"), key, def, &buf, buf.len, ini.ptr);
    return ui.cat(a, &.{buf[0..n]});
}
pub fn iniSet(key: [*:0]const u16, val: Str) void {
    var m = A{};
    defer m.free();
    const a = m.a();
    if (std.mem.eql(u16, iniGet(a, key, L("\x01")), val)) return;
    if (!ui.exists(a, ini)) ui.writeAll(a, ini, "\xFF\xFE") catch return;
    _ = w.WritePrivateProfileStringW(L("option"), key, ui.cat(a, &.{ L("\""), val, L("\"") }).ptr, ini.ptr);
}

// ---- クリップボード ----

pub fn copyText(t: Str) bool {
    const h = w.GlobalAlloc(w.GMEM_MOVEABLE, (t.len + 1) * 2);
    if (h == 0) return false;
    const p: [*]u16 = @ptrCast(@alignCast(w.GlobalLock(h) orelse return false));
    @memcpy(p[0..t.len], t);
    p[t.len] = 0;
    _ = w.GlobalUnlock(h);
    var i: u32 = 0;
    while (w.OpenClipboard(hwnd) == 0) : (i += 1) { // 他のソフトが使っているときは少し待つ
        if (i > 10) {
            _ = w.GlobalFree(h);
            return false;
        }
        w.Sleep(20);
    }
    _ = w.EmptyClipboard();
    const ok = w.SetClipboardData(w.CF_UNICODETEXT, h) != 0;
    if (!ok) _ = w.GlobalFree(h);
    _ = w.CloseClipboard();
    return ok;
}

// =====================================================================
//  別スレッドで重い処理
// =====================================================================

pub var busy = false;
var stopId: usize = 0;
var stopFlag = std.atomic.Value(bool).init(false);
var count = std.atomic.Value(usize).init(0);
var total = std.atomic.Value(usize).init(0);
var jobRun: *const fn () void = undefined;
var jobDone: *const fn () void = undefined;
var wasOn: std.ArrayList(w.HANDLE) = .empty;

/// stopButton: 処理中も押せる「中止」ボタンの ID
pub fn start(work: *const fn () void, done: *const fn () void, stopButton: usize) void {
    if (busy) return;
    busy = true;
    stopId = stopButton;
    stopFlag.store(false, .monotonic);
    count.store(0, .monotonic);
    total.store(0, .monotonic);
    jobRun = work;
    jobDone = done;
    prog.busy = true;
    prog.pos = 0;
    for (placed.items) |p| {
        if (!focusable(p.h) or w.IsWindowEnabled(p.h) == 0 or w.GetDlgCtrlID(p.h) == stopButton) continue;
        wasOn.append(gpa, p.h) catch {};
        ui.enable(p.h, false);
    }
    _ = w.SetTimer(hwnd, 77, 60, 0);
    const h = w.CreateThread(0, 16 << 20, &thread, null, 0, null);
    if (h == 0) {
        _ = w.PostMessageW(hwnd, WM_DONE, 0, 0);
    } else _ = w.CloseHandle(h);
}
fn thread(_: ?*anyopaque) callconv(.winapi) u32 {
    _ = w.CoInitialize(0);
    jobRun();
    _ = w.PostMessageW(hwnd, WM_DONE, 0, 0);
    return 0;
}
pub fn stop() void {
    stopFlag.store(true, .monotonic);
}
pub fn stopped() bool {
    return stopFlag.load(.monotonic);
}
pub fn setTotal(n: usize) void {
    total.store(n, .monotonic);
}
pub fn tick() void {
    _ = count.fetchAdd(1, .monotonic);
}

// =====================================================================
//  ファイルとフォルダ
// =====================================================================

pub fn fullPath(a: Alloc, p: Str) Str {
    const buf = a.alloc(u16, 32768) catch return p;
    const n = w.GetFullPathNameW(ui.cat(a, &.{p}).ptr, 32768, buf.ptr, 0);
    return if (n > 0 and n < 32768) buf[0..n] else p;
}

/// filter は L("名前\x00*.xxx\x00") の形
pub fn openFiles(a: Alloc, title: [*:0]const u16, filter: [*]const u16, multi: bool) []Str {
    const buf = a.alloc(u16, 1 << 17) catch return &.{};
    @memset(buf, 0);
    const dir = iniGet(a, L("dir"), ui.cat(a, &.{ui.homeDir(a)}).ptr);
    var ofn = w.OPENFILENAMEW{
        .hwndOwner = hwnd,
        .lpstrFilter = filter,
        .nFilterIndex = 1,
        .lpstrFile = buf.ptr,
        .nMaxFile = @intCast(buf.len),
        .lpstrInitialDir = dir.ptr,
        .lpstrTitle = title,
        .Flags = w.OFN_EXPLORER | w.OFN_FILEMUSTEXIST | w.OFN_PATHMUSTEXIST | w.OFN_HIDEREADONLY | (if (multi) w.OFN_ALLOWMULTISELECT else 0),
    };
    if (w.GetOpenFileNameW(&ofn) == 0) return &.{};
    var parts: std.ArrayList(Str) = .empty;
    var s: usize = 0;
    for (buf, 0..) |c, i| if (c == 0) {
        if (i == s) break;
        parts.append(a, buf[s..i]) catch {};
        s = i + 1;
    };
    if (parts.items.len == 0) return &.{};
    if (parts.items.len == 1) {
        iniSet(L("dir"), ui.dirName(parts.items[0]));
        return parts.items;
    }
    iniSet(L("dir"), parts.items[0]);
    var out: std.ArrayList(Str) = .empty;
    for (parts.items[1..]) |p| out.append(a, join(a, parts.items[0], p)) catch {};
    return out.items;
}

pub fn saveFile(a: Alloc, title: [*:0]const u16, filter: [*]const u16, ext: [*:0]const u16, name: Str) ?Str {
    const buf = a.alloc(u16, 4096) catch return null;
    @memset(buf, 0);
    @memcpy(buf[0..name.len], name);
    var ofn = w.OPENFILENAMEW{
        .hwndOwner = hwnd,
        .lpstrFilter = filter,
        .nFilterIndex = 1,
        .lpstrFile = buf.ptr,
        .nMaxFile = 4096,
        .lpstrInitialDir = iniGet(a, L("dir"), ui.cat(a, &.{ui.homeDir(a)}).ptr).ptr,
        .lpstrTitle = title,
        .lpstrDefExt = ext,
        .Flags = w.OFN_EXPLORER | w.OFN_OVERWRITEPROMPT | w.OFN_PATHMUSTEXIST | w.OFN_HIDEREADONLY,
    };
    if (w.GetSaveFileNameW(&ofn) == 0) return null;
    const p = ui.spanZ(buf);
    iniSet(L("dir"), ui.dirName(p));
    return p;
}

var browseDir: [*:0]const u16 = undefined;
fn browseProc(h: w.HANDLE, msg: u32, _: w.LPARAM, _: w.LPARAM) callconv(.winapi) i32 {
    if (msg == 1) _ = w.SendMessageW(h, 0x400 + 103, 1, @bitCast(@intFromPtr(browseDir))); // 前回のフォルダを選んでおく
    return 0;
}
pub fn pickFolder(a: Alloc, title: [*:0]const u16, cur: Str) ?Str {
    browseDir = ui.cat(a, &.{cur}).ptr;
    var bi = w.BROWSEINFO{ .hwndOwner = hwnd, .title = title, .flags = 0x1 | 0x40, .lpfn = &browseProc };
    const id = w.SHBrowseForFolderW(&bi);
    if (id == 0) return null;
    defer w.CoTaskMemFree(id);
    var buf: [1024]u16 = @splat(0);
    if (w.SHGetPathFromIDListW(id, &buf) == 0) return null;
    return a.dupe(u16, ui.spanZ(&buf)) catch null;
}

pub fn join(a: Alloc, dir: Str, name: Str) Str {
    if (dir.len > 0 and dir[dir.len - 1] == '\\') return ui.cat(a, &.{ dir, name });
    return ui.cat(a, &.{ dir, L("\\"), name });
}

pub const File = struct { path: Str, size: u64, mtime: u64, attr: u32 };

/// フォルダの中を全部たどる。リンク(ジャンクション)の先には入らない。読めないフォルダは数だけ数える。
pub fn walk(a: Alloc, root: Str, sub: bool, out: *std.ArrayList(File), denied: *usize) void {
    var todo: std.ArrayList(Str) = .empty;
    todo.append(a, root) catch return;
    while (todo.pop()) |dir| {
        if (stopped() and busy) return;
        var d = w.FIND_DATA{};
        const h = w.FindFirstFileW(ui.z(a, join(a, dir, L("*"))).ptr, &d);
        if (h == w.INVALID_HANDLE) {
            denied.* += 1;
            continue;
        }
        defer _ = w.FindClose(h);
        while (true) {
            const n = ui.spanZ(&d.name);
            if (!(n.len > 0 and n[0] == '.' and (n.len == 1 or (n.len == 2 and n[1] == '.')))) {
                const p = join(a, dir, n);
                if (d.attr & w.FILE_ATTRIBUTE_DIRECTORY != 0) {
                    if (sub and d.attr & w.FA_REPARSE == 0) todo.append(a, p) catch {};
                } else out.append(a, .{ .path = p, .size = (@as(u64, d.sizeHigh) << 32) | d.sizeLow, .mtime = d.mtime, .attr = d.attr }) catch {};
            }
            if (w.FindNextFileW(h, &d) == 0) break;
        }
    }
}

/// 落とされた物の中からファイルを集める (フォルダは中身を見る)
pub fn gather(a: Alloc, paths: []const Str, exts: []const Str) []Str {
    var out: std.ArrayList(Str) = .empty;
    for (paths) |p| {
        if (ui.isDir(a, p)) {
            var l: std.ArrayList(File) = .empty;
            var no: usize = 0;
            walk(a, p, true, &l, &no);
            std.mem.sort(File, l.items, {}, struct {
                fn f(_: void, x: File, y: File) bool {
                    return natural(x.path, y.path);
                }
            }.f);
            for (l.items) |f| if (f.attr & (w.FA_HIDDEN | w.FA_SYSTEM) == 0 and hasExt(f.path, exts)) out.append(a, f.path) catch {};
        } else if (hasExt(p, exts)) out.append(a, p) catch {};
    }
    return out.items;
}
pub fn hasExt(p: Str, exts: []const Str) bool {
    if (exts.len == 0) return true;
    for (exts) |e| if (ui.eqlIgnoreCase(ui.ext(p), e)) return true;
    return false;
}
/// 「写真2」が「写真10」より前に来る並べ方
pub fn natural(x: Str, y: Str) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < x.len and j < y.len) {
        if (dig(x[i]) and dig(y[j])) {
            var p = i;
            var q = j;
            while (p < x.len and x[p] == '0') p += 1;
            while (q < y.len and y[q] == '0') q += 1;
            var pe = p;
            var qe = q;
            while (pe < x.len and dig(x[pe])) pe += 1;
            while (qe < y.len and dig(y[qe])) qe += 1;
            if (pe - p != qe - q) return pe - p < qe - q;
            const o = std.mem.order(u16, x[p..pe], y[q..qe]);
            if (o != .eq) return o == .lt;
            i = pe;
            j = qe;
        } else {
            const c = low(x[i]);
            const d = low(y[j]);
            if (c != d) return c < d;
            i += 1;
            j += 1;
        }
    }
    return x.len - i < y.len - j;
}
fn dig(c: u16) bool {
    return c >= '0' and c <= '9';
}
fn low(c: u16) u16 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

pub fn statOf(a: Alloc, p: Str) ?File {
    var f = w.FILEATTR{};
    if (w.GetFileAttributesExW(ui.z(a, p).ptr, 0, &f) == 0) return null;
    return .{ .path = p, .size = (@as(u64, f.sizeHigh) << 32) | f.sizeLow, .mtime = f.mtime, .attr = f.attr };
}
pub fn localTime(ft: u64) w.SYSTEMTIME {
    var l: u64 = 0;
    var t = w.SYSTEMTIME{};
    _ = w.FileTimeToLocalFileTime(&ft, &l);
    _ = w.FileTimeToSystemTime(&l, &t);
    return t;
}
pub fn timeText(a: Alloc, ft: u64) []const u8 {
    const t = localTime(ft);
    return std.fmt.allocPrint(a, "{d}/{d:0>2}/{d:0>2} {d:0>2}:{d:0>2}", .{ t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute }) catch "";
}
pub fn mkdirs(a: Alloc, p: Str) bool {
    if (ui.isDir(a, p)) return true;
    const up = ui.dirName(p);
    if (up.len > 2 and up.len < p.len and !mkdirs(a, up)) return false;
    return w.CreateDirectoryW(ui.z(a, p).ptr, 0) != 0 or ui.isDir(a, p);
}
pub fn openFolder(p: Str) void {
    var m = A{};
    defer m.free();
    _ = w.ShellExecuteW(hwnd, L("open"), ui.cat(m.a(), &.{p}).ptr, null, null, 1);
}

// =====================================================================
//  小さな入力画面
// =====================================================================

pub const Field = struct { label: [:0]const u16, text: Str = &.{}, wide: i32 = 200, high: i32 = 22, h: w.HANDLE = 0 };
var formWnd: w.HANDLE = 0;
var formState: enum { open, ok, cancel } = .open;

fn formProc(h: w.HANDLE, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    switch (msg) {
        w.WM_COMMAND => {
            if (wp & 0xFFFF == 1) formState = .ok;
            if (wp & 0xFFFF == 2) formState = .cancel;
            return 0;
        },
        w.WM_DRAWITEM => {
            ui.drawButton(lp, &.{});
            return 1;
        },
        w.WM_CTLCOLORSTATIC => return ui.ctlColor(wp, null),
        w.WM_CLOSE => {
            formState = .cancel;
            return 0;
        },
        else => return w.DefWindowProcW(h, msg, wp, lp),
    }
}

/// OK なら true。入力した文字は text に入る (a のメモリ)
pub fn form(a: Alloc, title: [:0]const u16, fields: []Field) bool {
    var cw: i32 = 0;
    var ch: i32 = 14;
    for (fields) |f| {
        cw = @max(cw, f.wide + 124);
        ch += f.high + 6;
    }
    ch += 44;
    const st = w.WS_CAPTION | w.WS_SYSMENU | w.WS_POPUP;
    var r = w.RECT{ .right = ui.s(cw), .bottom = ui.s(ch) };
    _ = w.AdjustWindowRectEx(&r, st, 0, 0);
    var o = w.RECT{};
    _ = w.GetWindowRect(hwnd, &o);
    const fw = r.right - r.left;
    const fh = r.bottom - r.top;
    formWnd = w.CreateWindowExW(0, L("XpToolForm"), title.ptr, st, o.left + @divTrunc(o.right - o.left - fw, 2), o.top + @divTrunc(o.bottom - o.top - fh, 2), fw, fh, hwnd, 0, ui.hInst, 0);
    var y: i32 = 14;
    for (fields) |*f| {
        _ = ui.label(formWnd, f.label.ptr, 14, y + 4, 92, 16, ui.f9, 0);
        const ml: u32 = if (f.high > 30) w.ES_MULTILINE | w.ES_AUTOVSCROLL | w.ES_WANTRETURN | w.WS_VSCROLL else w.ES_AUTOHSCROLL;
        f.h = ui.control(formWnd, L("EDIT"), L(""), ml | w.WS_TABSTOP, w.WS_EX_CLIENTEDGE, 110, y, f.wide, f.high, 0, ui.f9);
        ui.setText(f.h, ui.cat(a, &.{f.text}));
        y += f.high + 6;
    }
    _ = ui.button(formWnd, L("OK"), cw - 184, ch - 38, 80, 26, 1, ui.f9);
    _ = ui.button(formWnd, L("キャンセル"), cw - 98, ch - 38, 84, 26, 2, ui.f9);
    formState = .open;
    _ = w.EnableWindow(hwnd, 0);
    _ = w.ShowWindow(formWnd, w.SW_SHOW);
    _ = w.SetFocus(fields[0].h);
    _ = w.SendMessageW(fields[0].h, w.EM_SETSEL, 0, -1);
    var m = w.MSG{};
    while (formState == .open and w.GetMessageW(&m, 0, 0, 0) > 0) {
        if (editKey(formWnd, &m)) continue;
        if (w.IsDialogMessageW(formWnd, &m) != 0) continue;
        _ = w.TranslateMessage(&m);
        _ = w.DispatchMessageW(&m);
    }
    const ok = formState == .ok;
    if (ok) for (fields) |*f| {
        f.text = ui.getText(a, f.h);
    };
    _ = w.EnableWindow(hwnd, 1);
    _ = w.DestroyWindow(formWnd);
    _ = w.SetForegroundWindow(hwnd);
    return ok;
}

/// このソフトについて、の決まり文句
pub fn about(comptime name: []const u8, comptime what: []const u8) [:0]const u16 {
    return lang.raw(T(name) ++ "  ver 1.0.1\n\n" ++ T(what) ++ "\n\n" ++
        T("■ 動作環境\nWindows 10 / 11（64bit）\nインストール不要。消すときは exe を捨てるだけです。\n\n■ 免責事項\nこのソフトを使って何が起きても作者は責任を\n負いません。大切なファイルは必ずバックアップ\nを取ってから使用してください。"));
}
