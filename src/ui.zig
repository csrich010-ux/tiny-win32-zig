// 画面の部品。(ルナ色の背景、立体ボタン、グラデーションの帯)
const std = @import("std");
const w = @import("win32.zig");
const lang = @import("lang.zig");
pub const L = lang.L;
const raw = lang.raw;

pub const BG = w.rgb(0xEC, 0xE9, 0xD8);
pub const DARK_BLUE = w.rgb(0x17, 0x37, 0x5E);

pub var hInst: w.HANDLE = 0;
pub var bgBrush: w.HANDLE = 0;
pub var scale: f32 = 1.0;
pub var f8: w.HANDLE = 0;
pub var f9: w.HANDLE = 0;
pub var f10b: w.HANDLE = 0;
pub var f14b: w.HANDLE = 0;
var whiteBrush: w.HANDLE = 0;

pub fn s(v: i32) i32 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(v)) * scale));
}

// =====================================================================
//  初期化
// =====================================================================

fn setDpiAware() void {
    const user32 = w.LoadLibraryW(L("user32.dll"));
    if (user32 != 0) {
        if (w.GetProcAddress(user32, "SetProcessDpiAwarenessContext")) |p| {
            const f: *const fn (isize) callconv(.winapi) w.BOOL = @ptrCast(@alignCast(p));
            if (f(-4) != 0) return;
        }
    }
    _ = w.SetProcessDPIAware();
}

pub fn init() void {
    setDpiAware();
    hInst = w.GetModuleHandleW(null);
    bgBrush = w.CreateSolidBrush(BG);
    whiteBrush = w.CreateSolidBrush(w.rgb(255, 255, 255));
    const dc = w.GetDC(0);
    scale = @as(f32, @floatFromInt(w.GetDeviceCaps(dc, w.LOGPIXELSX))) / 96.0;
    _ = w.ReleaseDC(0, dc);
    loadFonts();
}

fn mkFont(face: []const u16, h: i32, weight: i32) w.HANDLE {
    var lf = w.LOGFONTW{};
    lf.lfHeight = s(h);
    lf.lfWeight = weight;
    const n = @min(face.len, 31);
    @memcpy(lf.lfFaceName[0..n], face[0..n]);
    return w.CreateFontIndirectW(&lf);
}

pub fn spanZ(p: []const u16) []const u16 {
    var n: usize = 0;
    while (n < p.len and p[n] != 0) n += 1;
    return p[0..n];
}

fn lower(c: u16) u16 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

pub fn eqlIgnoreCase(a: []const u16, b: []const u16) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (lower(x) != lower(y)) return false;
    return true;
}

var fontFace: [32]u16 = @splat(0);

/// MS UI Gothic が無い PC もあるので、候補を順番に試す
fn loadFonts() void {
    const cands = if (lang.english) [_][]const u16{ L("Tahoma"), L("Segoe UI"), L("Arial") } else [_][]const u16{ L("MS UI Gothic"), L("MS PGothic"), L("Yu Gothic UI"), L("Meiryo UI"), L("Meiryo"), L("Tahoma") };
    const dc = w.GetDC(0);
    defer _ = w.ReleaseDC(0, dc);
    var chosen: []const u16 = L("MS Shell Dlg");
    for (cands) |c| {
        const f = mkFont(c, -12, w.FW_NORMAL);
        const old = w.SelectObject(dc, f);
        var buf: [64]u16 = undefined;
        _ = w.GetTextFaceW(dc, buf.len, &buf);
        _ = w.SelectObject(dc, old);
        _ = w.DeleteObject(f);
        if (eqlIgnoreCase(spanZ(&buf), c)) {
            chosen = c;
            break;
        }
    }
    @memcpy(fontFace[0..chosen.len], chosen);
    const face = spanZ(&fontFace);
    f8 = mkFont(face, -11, w.FW_NORMAL);
    f9 = mkFont(face, -12, w.FW_NORMAL);
    f10b = mkFont(face, -13, w.FW_BOLD);
    f14b = mkFont(face, -19, w.FW_BOLD);
}

// =====================================================================
//  UTF-16 の小物 (パスも全部 UTF-16 のまま扱う)
// =====================================================================

pub const Str = []const u16;

pub fn cat(a: std.mem.Allocator, parts: []const Str) [:0]u16 {
    var n: usize = 0;
    for (parts) |p| n += p.len;
    const out = a.allocSentinel(u16, n, 0) catch @panic("out of memory");
    var i: usize = 0;
    for (parts) |p| {
        @memcpy(out[i .. i + p.len], p);
        i += p.len;
    }
    return out;
}

/// ASCII の書式文字列を UTF-16 にする (数字用)
pub fn fmt16(a: std.mem.Allocator, comptime f: []const u8, args: anytype) Str {
    var tmp: [128]u8 = undefined;
    const t = std.fmt.bufPrint(&tmp, f, args) catch "";
    const out = a.alloc(u16, t.len) catch @panic("メモリ不足");
    for (t, 0..) |c, i| out[i] = c;
    return out;
}

pub fn lastSep(p: Str) ?usize {
    var i = p.len;
    while (i > 0) : (i -= 1) if (p[i - 1] == '\\' or p[i - 1] == '/') return i - 1;
    return null;
}

pub fn dirName(p: Str) Str {
    return if (lastSep(p)) |i| p[0..i] else p[0..0];
}

pub fn baseName(p: Str) Str {
    return if (lastSep(p)) |i| p[i + 1 ..] else p;
}

/// "a\\b\\c.pdf" -> "c"
pub fn stem(p: Str) Str {
    const b = baseName(p);
    var i = b.len;
    while (i > 0) : (i -= 1) if (b[i - 1] == '.') return b[0 .. i - 1];
    return b;
}

pub fn ext(p: Str) Str {
    const b = baseName(p);
    var i = b.len;
    while (i > 0) : (i -= 1) if (b[i - 1] == '.') return b[i - 1 ..];
    return b[b.len..];
}

pub fn trimQuotes(p: Str) Str {
    var x = p;
    while (x.len > 0 and (x[0] == ' ' or x[0] == '"')) x = x[1..];
    while (x.len > 0 and (x[x.len - 1] == ' ' or x[x.len - 1] == '"')) x = x[0 .. x.len - 1];
    return x;
}

// =====================================================================
//  ファイル
// =====================================================================

pub const FileError = error{ OpenFailed, ReadFailed, WriteFailed, Locked, OutOfMemory };

/// 260 文字を超える長いパスでも使えるようにする
pub fn z(a: std.mem.Allocator, p: Str) [:0]u16 {
    if (p.len < 240 or p.len < 3) return cat(a, &.{p});
    if (p[0] == '\\' and p[1] == '\\') return if (p[2] == '?') cat(a, &.{p}) else cat(a, &.{ L("\\\\?\\UNC\\"), p[2..] });
    if (p[1] == ':') return cat(a, &.{ L("\\\\?\\"), p });
    return cat(a, &.{p});
}

pub fn exists(a: std.mem.Allocator, p: Str) bool {
    return w.GetFileAttributesW(z(a, p)) != w.INVALID_FILE_ATTRIBUTES;
}

pub fn isDir(a: std.mem.Allocator, p: Str) bool {
    const at = w.GetFileAttributesW(z(a, p));
    return at != w.INVALID_FILE_ATTRIBUTES and at & w.FILE_ATTRIBUTE_DIRECTORY != 0;
}

pub fn readAll(a: std.mem.Allocator, p: Str) FileError![]u8 {
    const h = w.CreateFileW(z(a, p), w.GENERIC_READ, w.FILE_SHARE_READ | 2, 0, w.OPEN_EXISTING, 0, 0);
    if (h == w.INVALID_HANDLE) return error.OpenFailed;
    defer _ = w.CloseHandle(h);
    var size: i64 = 0;
    if (w.GetFileSizeEx(h, &size) == 0 or size < 0) return error.ReadFailed;
    const buf = try a.alloc(u8, @intCast(size));
    var done: usize = 0;
    while (done < buf.len) {
        var got: u32 = 0;
        const want: u32 = @intCast(@min(buf.len - done, 1 << 30));
        if (w.ReadFile(h, buf.ptr + done, want, &got, 0) == 0 or got == 0) return error.ReadFailed;
        done += got;
    }
    return buf;
}

pub fn fileSize(a: std.mem.Allocator, p: Str) ?i64 {
    const h = w.CreateFileW(z(a, p), 0, w.FILE_SHARE_READ | 2, 0, w.OPEN_EXISTING, 0, 0);
    if (h == w.INVALID_HANDLE) return null;
    defer _ = w.CloseHandle(h);
    var size: i64 = 0;
    if (w.GetFileSizeEx(h, &size) == 0) return null;
    return size;
}

fn writeRaw(path: [*:0]const u16, data: []const u8) FileError!void {
    const h = w.CreateFileW(path, w.GENERIC_WRITE, 0, 0, w.CREATE_ALWAYS, 0, 0);
    if (h == w.INVALID_HANDLE) {
        const e = w.GetLastError();
        return if (e == w.ERROR_SHARING_VIOLATION or e == w.ERROR_ACCESS_DENIED) error.Locked else error.WriteFailed;
    }
    defer _ = w.CloseHandle(h);
    var done: usize = 0;
    while (done < data.len) {
        var put: u32 = 0;
        const want: u32 = @intCast(@min(data.len - done, 1 << 30));
        if (w.WriteFile(h, data.ptr + done, want, &put, 0) == 0) return error.WriteFailed;
        done += put;
    }
}

/// いったん .tmp に書いてから置き換える (途中で失敗しても元のファイルは壊れない)
pub fn writeAll(a: std.mem.Allocator, p: Str, data: []const u8) FileError!void {
    const dst = z(a, p);
    const tmp = z(a, cat(a, &.{ p, L(".tmp") }));
    writeRaw(tmp, data) catch |e| {
        _ = w.DeleteFileW(tmp);
        return e;
    };
    if (w.MoveFileExW(tmp, dst, w.MOVEFILE_REPLACE_EXISTING) == 0) {
        const e = w.GetLastError();
        _ = w.DeleteFileW(tmp);
        return if (e == w.ERROR_SHARING_VIOLATION or e == w.ERROR_ACCESS_DENIED) error.Locked else error.WriteFailed;
    }
}

/// 同じ名前があれば「名前(1).pdf」「名前(2).pdf」…にする
pub fn uniquePath(a: std.mem.Allocator, dir: Str, name: Str, extension: Str) Str {
    const sep: Str = if (dir.len > 0) L("\\") else L("");
    const first = cat(a, &.{ dir, sep, name, extension });
    if (!exists(a, first)) return first;
    var i: u32 = 1;
    while (true) : (i += 1) {
        const c = cat(a, &.{ dir, sep, name, L("("), fmt16(a, "{d}", .{i}), L(")"), extension });
        if (!exists(a, c)) return c;
    }
}

pub fn exeDir(a: std.mem.Allocator) Str {
    var buf: [1024]u16 = undefined;
    const n = w.GetModuleFileNameW(0, &buf, buf.len);
    return a.dupe(u16, dirName(buf[0..n])) catch L("");
}

/// UTF-16 → UTF-8 (ログ用)
pub fn toUtf8(a: std.mem.Allocator, x: Str) []u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.unicode.Utf16LeIterator.init(x);
    while (it.nextCodepoint() catch null) |cp| {
        var b: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &b) catch continue;
        out.appendSlice(a, b[0..n]) catch {};
    }
    return out.items;
}

// =====================================================================
//  ウィンドウとコントロール
// =====================================================================

pub fn registerClass(name: [*:0]const u16, proc: w.WNDPROC) void {
    var icon = w.LoadIconW(hInst, 1);
    if (icon == 0) icon = w.LoadIconW(0, w.IDI_APPLICATION);
    const wc = w.WNDCLASSEXW{
        .lpfnWndProc = proc,
        .hInstance = hInst,
        .hIcon = icon,
        .hIconSm = icon,
        .hCursor = w.LoadCursorW(0, w.IDC_ARROW),
        .hbrBackground = bgBrush,
        .lpszClassName = name,
    };
    _ = w.RegisterClassExW(&wc);
}

/// 座標は 96dpi 換算で渡す
pub fn control(parent: w.HANDLE, cls: [*:0]const u16, text: [*:0]const u16, style: u32, exs: u32, x: i32, y: i32, cw: i32, ch: i32, id: usize, font: w.HANDLE) w.HANDLE {
    const h = w.CreateWindowExW(exs, cls, text, style | w.WS_CHILD | w.WS_VISIBLE, s(x), s(y), s(cw), s(ch), parent, id, hInst, 0);
    _ = w.SendMessageW(h, w.WM_SETFONT, font, 1);
    return h;
}

pub fn button(parent: w.HANDLE, text: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, id: usize, font: w.HANDLE) w.HANDLE {
    return control(parent, L("BUTTON"), text, w.BS_OWNERDRAW | w.WS_TABSTOP, 0, x, y, cw, ch, id, font);
}

pub fn group(parent: w.HANDLE, text: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32) void {
    _ = control(parent, L("BUTTON"), text, w.BS_GROUPBOX, 0, x, y, cw, ch, 0, f9);
}

pub fn label(parent: w.HANDLE, text: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, font: w.HANDLE, extra: u32) w.HANDLE {
    return control(parent, L("STATIC"), text, w.SS_LEFT | w.SS_NOPREFIX | extra, 0, x, y, cw, ch, 0, font);
}

pub fn edit(parent: w.HANDLE, x: i32, y: i32, cw: i32, ch: i32, id: usize, password: bool) w.HANDLE {
    var st = w.ES_AUTOHSCROLL | w.WS_TABSTOP;
    if (password) st |= w.ES_PASSWORD;
    const e = control(parent, L("EDIT"), L(""), st, w.WS_EX_CLIENTEDGE, x, y, cw, ch, id, f9);
    if (password) _ = w.SendMessageW(e, w.EM_SETPASSWORDCHAR, '*', 0);
    return e;
}

pub fn check(parent: w.HANDLE, text: [*:0]const u16, x: i32, y: i32, cw: i32, ch: i32, id: usize, on: bool) w.HANDLE {
    const c = control(parent, L("BUTTON"), text, w.BS_AUTOCHECKBOX | w.WS_TABSTOP, 0, x, y, cw, ch, id, f9);
    if (on) _ = w.SendMessageW(c, w.BM_SETCHECK, 1, 0);
    return c;
}

pub fn isChecked(h: w.HANDLE) bool {
    return w.SendMessageW(h, w.BM_GETCHECK, 0, 0) == 1;
}

pub fn statusBar(parent: w.HANDLE, text: [*:0]const u16, y: i32, cw: i32) w.HANDLE {
    return control(parent, L("STATIC"), text, w.SS_LEFT | w.SS_NOPREFIX | w.SS_CENTERIMAGE, w.WS_EX_STATICEDGE, 0, y, cw, 20, 0, f9);
}

pub fn getText(a: std.mem.Allocator, h: w.HANDLE) Str {
    const n = w.GetWindowTextLengthW(h);
    const buf = a.alloc(u16, @intCast(n + 1)) catch return L("");
    const got = w.GetWindowTextW(h, buf.ptr, n + 1);
    return buf[0..@intCast(got)];
}

pub fn setText(h: w.HANDLE, t: [:0]const u16) void {
    _ = w.SetWindowTextW(h, t.ptr);
}

pub fn enable(h: w.HANDLE, on: bool) void {
    _ = w.EnableWindow(h, @intFromBool(on));
}

pub fn menu(items: []const struct { [*:0]const u16, []const struct { usize, ?[*:0]const u16 } }) w.HANDLE {
    const bar = w.CreateMenu();
    for (items) |it| {
        const pm = w.CreatePopupMenu();
        for (it[1]) |m| {
            if (m[1]) |t| {
                _ = w.AppendMenuW(pm, w.MF_STRING, m[0], t);
            } else _ = w.AppendMenuW(pm, w.MF_SEPARATOR, 0, null);
        }
        _ = w.AppendMenuW(bar, w.MF_POPUP, pm, it[0]);
    }
    return bar;
}

// ---- 色 ----

pub fn ctlColor(wp: w.WPARAM, textColor: ?u32) w.LRESULT {
    _ = w.SetBkColor(wp, BG);
    if (textColor) |c| _ = w.SetTextColor(wp, c);
    return @bitCast(bgBrush);
}

// =====================================================================
//  絵を描く
// =====================================================================

const PB = struct { pen: w.HANDLE, br: w.HANDLE, op: w.HANDLE, ob: w.HANDLE };

fn penBrush(dc: w.HANDLE, pen_c: u32, pen_w: i32, brush_c: ?u32) PB {
    const pen = w.CreatePen(w.PS_SOLID, pen_w, pen_c);
    const br = if (brush_c) |c| w.CreateSolidBrush(c) else 0;
    const op = w.SelectObject(dc, pen);
    const ob = w.SelectObject(dc, if (br != 0) br else w.GetStockObject(w.NULL_BRUSH));
    return .{ .pen = pen, .br = br, .op = op, .ob = ob };
}

fn donePB(dc: w.HANDLE, t: PB) void {
    _ = w.SelectObject(dc, t.ob);
    _ = w.SelectObject(dc, t.op);
    _ = w.DeleteObject(t.pen);
    if (t.br != 0) _ = w.DeleteObject(t.br);
}

pub fn textOut(dc: w.HANDLE, x: i32, y: i32, t: Str) void {
    _ = w.TextOutW(dc, x, y, t.ptr, @intCast(t.len));
}

fn drawText(dc: w.HANDLE, t: Str, r: *w.RECT, f: u32) void {
    _ = w.DrawTextW(dc, t.ptr, @intCast(t.len), r, f);
}

/// 昔ながらの立体ボタン (オーナードロー)
pub fn drawButton(lp: w.LPARAM, boldFor: []const w.HANDLE) void {
    const di: *const w.DRAWITEMSTRUCT = @ptrFromInt(@as(usize, @bitCast(lp)));
    const dc = di.hDC;
    const rc = di.rcItem;
    var tb: [128]u16 = undefined;
    const n = w.GetWindowTextW(di.hwndItem, &tb, tb.len);
    const text = tb[0..@intCast(n)];
    _ = w.FillRect(dc, &rc, bgBrush);
    const pressed = di.itemState & w.ODS_SELECTED != 0;
    const focus = di.itemState & w.ODS_FOCUS != 0;
    const disabled = di.itemState & w.ODS_DISABLED != 0;
    var edge = rc;
    if (focus) {
        const t = penBrush(dc, 0, 1, null);
        _ = w.Rectangle(dc, rc.left, rc.top, rc.right, rc.bottom);
        donePB(dc, t);
        edge = .{ .left = rc.left + 1, .top = rc.top + 1, .right = rc.right - 1, .bottom = rc.bottom - 1 };
    }
    if (pressed) {
        const t = penBrush(dc, w.rgb(0x80, 0x80, 0x80), 1, null);
        _ = w.Rectangle(dc, edge.left, edge.top, edge.right, edge.bottom);
        donePB(dc, t);
    } else {
        _ = w.DrawEdge(dc, &edge, w.EDGE_RAISED, w.BF_RECT);
    }
    var tr = rc;
    if (pressed) {
        tr.left += 2;
        tr.top += 2;
    }
    var font = f9;
    for (boldFor) |b| if (b == di.hwndItem) {
        font = f10b;
    };
    const old = w.SelectObject(dc, font);
    _ = w.SetBkMode(dc, w.TRANSPARENT);
    const fl = w.DT_CENTER | w.DT_VCENTER | w.DT_SINGLELINE;
    if (disabled) {
        var t2 = w.RECT{ .left = tr.left + 1, .top = tr.top + 1, .right = tr.right + 1, .bottom = tr.bottom + 1 };
        _ = w.SetTextColor(dc, w.rgb(255, 255, 255));
        drawText(dc, text, &t2, fl);
        _ = w.SetTextColor(dc, w.rgb(0xAC, 0xA8, 0x99));
    } else _ = w.SetTextColor(dc, 0);
    drawText(dc, text, &tr, fl);
    _ = w.SelectObject(dc, old);
    if (focus and !pressed) {
        const fr = w.RECT{ .left = rc.left + 4, .top = rc.top + 4, .right = rc.right - 4, .bottom = rc.bottom - 4 };
        _ = w.DrawFocusRect(dc, &fr);
    }
}

pub fn drawHeader(dc: w.HANDLE, W: i32, title: Str, sub: Str, ver: Str, icon: *const fn (w.HANDLE, i32, i32) void) void {
    const H = s(55);
    const top = [3]f32{ 180, 200, 232 };
    const bot = [3]f32{ 236, 233, 216 };
    var y: i32 = 0;
    while (y < H) : (y += 1) {
        const t = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(H));
        const c = w.rgb(
            @intFromFloat(top[0] + (bot[0] - top[0]) * t),
            @intFromFloat(top[1] + (bot[1] - top[1]) * t),
            @intFromFloat(top[2] + (bot[2] - top[2]) * t),
        );
        const pen = w.CreatePen(w.PS_SOLID, 1, c);
        const op = w.SelectObject(dc, pen);
        _ = w.MoveToEx(dc, 0, y, null);
        _ = w.LineTo(dc, W, y);
        _ = w.SelectObject(dc, op);
        _ = w.DeleteObject(pen);
    }
    const pen = w.CreatePen(w.PS_SOLID, 1, w.rgb(0xAC, 0xA8, 0x99));
    const op = w.SelectObject(dc, pen);
    _ = w.MoveToEx(dc, 0, H, null);
    _ = w.LineTo(dc, W, H);
    _ = w.SelectObject(dc, op);
    _ = w.DeleteObject(pen);

    icon(dc, s(12), s(9));
    _ = w.SetBkMode(dc, w.TRANSPARENT);
    _ = w.SetTextColor(dc, DARK_BLUE);
    const old = w.SelectObject(dc, f14b);
    textOut(dc, s(58), s(8), title);
    _ = w.SelectObject(dc, f8);
    textOut(dc, s(60), s(33), sub);
    var vr = w.RECT{ .left = W - s(150), .top = s(36), .right = W - s(8), .bottom = s(50) };
    drawText(dc, ver, &vr, w.DT_RIGHT | w.DT_SINGLELINE);
    _ = w.SelectObject(dc, old);
}

/// exe に入っているドット絵アイコンを、見出しの帯に描く
pub fn exeIcon(dc: w.HANDLE, x: i32, y: i32) void {
    const h = w.LoadImageW(hInst, 1, 1, s(32), s(32), 0);
    if (h == 0) return;
    _ = w.DrawIconEx(dc, x + s(4), y + s(3), h, s(32), s(32), 0, 0, 3);
    _ = w.DestroyIcon(h);
}

// ---- ブロック型プログレスバー ----

pub const Progress = struct {
    rect: w.RECT = .{}, // 実ピクセル
    busy: bool = false,
    pos: i32 = 0,
    frac: f32 = 0,

    pub fn place(self: *Progress, x: i32, y: i32, cw: i32, ch: i32) void {
        self.rect = .{ .left = s(x), .top = s(y), .right = s(x + cw), .bottom = s(y + ch) };
    }

    pub fn draw(self: *const Progress, dc: w.HANDLE) void {
        var r = self.rect;
        _ = w.FillRect(dc, &r, whiteBrush);
        _ = w.DrawEdge(dc, &r, w.EDGE_SUNKEN, w.BF_RECT);
        const inL = r.left + 3;
        const width = r.right - r.left - 6;
        const blk = s(8);
        const gap = s(2);
        var from: i32 = 0;
        var to: i32 = 0;
        if (self.busy) {
            from = self.pos - @divTrunc(width, 4);
            to = self.pos;
        } else {
            to = @intFromFloat(@as(f32, @floatFromInt(width)) * self.frac);
        }
        const blue = w.CreateSolidBrush(w.rgb(0x3A, 0x6E, 0xA5));
        var x: i32 = 0;
        while (x < width) : (x += blk + gap) {
            if (x + blk <= from or x >= to) continue;
            const bx = w.RECT{ .left = inL + x, .top = r.top + 3, .right = inL + @min(x + blk, width), .bottom = r.bottom - 3 };
            _ = w.FillRect(dc, &bx, blue);
        }
        _ = w.DeleteObject(blue);
    }

    pub fn step(self: *Progress) void {
        const width = self.rect.right - self.rect.left - 6;
        self.pos += s(10);
        if (self.pos > width + @divTrunc(width, 4)) self.pos = 0;
    }
};

// =====================================================================
//  メッセージボックス・ダイアログ
// =====================================================================

pub fn beep(kind: enum { ok, warn, err }) void {
    _ = w.MessageBeep(switch (kind) {
        .ok => w.MB_OK,
        .warn => w.MB_ICONEXCLAMATION,
        .err => w.MB_ICONHAND,
    });
}

pub fn info(owner: w.HANDLE, title: [:0]const u16, text: [:0]const u16) void {
    _ = w.MessageBoxW(owner, text.ptr, title.ptr, w.MB_OK | w.MB_ICONASTERISK);
}
pub fn warn(owner: w.HANDLE, title: [:0]const u16, text: [:0]const u16) void {
    _ = w.MessageBoxW(owner, text.ptr, title.ptr, w.MB_OK | w.MB_ICONEXCLAMATION);
}
pub fn err(owner: w.HANDLE, title: [:0]const u16, text: [:0]const u16) void {
    _ = w.MessageBoxW(owner, text.ptr, title.ptr, w.MB_OK | w.MB_ICONHAND);
}
pub fn yesNo(owner: w.HANDLE, title: [:0]const u16, text: [:0]const u16) bool {
    return w.MessageBoxW(owner, text.ptr, title.ptr, w.MB_YESNO | w.MB_ICONQUESTION | w.MB_DEFBUTTON2) == w.IDYES;
}

pub fn homeDir(a: std.mem.Allocator) Str {
    var buf: [300]u16 = @splat(0);
    if (w.SHGetFolderPathW(0, w.CSIDL_PROFILE, 0, 0, &buf) != 0) return L("");
    return a.dupe(u16, spanZ(&buf)) catch L("");
}

pub fn dropFiles(a: std.mem.Allocator, hdrop: w.HANDLE) []Str {
    var out: std.ArrayList(Str) = .empty;
    const n = w.DragQueryFileW(hdrop, 0xFFFFFFFF, null, 0);
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const l = w.DragQueryFileW(hdrop, i, null, 0);
        const buf = a.alloc(u16, l + 1) catch break;
        _ = w.DragQueryFileW(hdrop, i, buf.ptr, l + 1);
        out.append(a, buf[0..l]) catch {};
    }
    w.DragFinish(hdrop);
    return out.items;
}

// =====================================================================
//  もしもの時 (プログラムの不具合) はメッセージを出して終わる
// =====================================================================

pub fn panicBox(msg: []const u8, _: ?usize) noreturn {
    var buf: [512]u16 = undefined;
    const head = L("予期せぬエラーが発生したため、終了します。\n\n");
    @memcpy(buf[0..head.len], head);
    var n: usize = head.len;
    for (msg) |c| {
        if (n >= buf.len - 1) break;
        buf[n] = if (c < 0x80) c else '?';
        n += 1;
    }
    buf[n] = 0;
    _ = w.MessageBoxW(0, buf[0..n :0].ptr, L("エラー"), w.MB_OK | w.MB_ICONHAND);
    w.ExitProcess(1);
}
