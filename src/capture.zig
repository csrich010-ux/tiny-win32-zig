// 画面キャプチャツール
//
// 起動すると画面が暗くなるので、マウスでドラッグして範囲を選ぶ。
// 選んだ範囲はプレビュー画面に出るので、そこから
// 「クリップボードにコピー」「ファイル保存」「再キャプチャ」を選ぶ。
// Esc か右クリックでやめられる。

const std = @import("std");
const w = @import("win32.zig");
const lang = @import("lang.zig");
const L = lang.L;
const T = lang.T;

const APP_NAME = T("画面キャプチャツール");
const APP_VER = "ver 1.0.1";

const BG = w.rgb(0xEC, 0xE9, 0xD8); // ルナの色
const DARK_BLUE = w.rgb(0x17, 0x37, 0x5E);
const TIP = w.rgb(0xFF, 0xFF, 0xE1); // ツールチップの黄色

const ID_RETRY = 101;
const ID_COPY = 102;
const ID_SAVE = 103;

const WM_START_CAPTURE = w.WM_APP + 1;

// ---- 全体の状態 ----
var hInst: w.HANDLE = 0;
var bgBrush: w.HANDLE = 0;
var scale: f32 = 1.0;

var fontFace: [32]u16 = @splat(0);
var f8: w.HANDLE = 0;
var f9: w.HANDLE = 0;
var f10b: w.HANDLE = 0;
var f14b: w.HANDLE = 0;

// 範囲選択の画面
var overlay: w.HANDLE = 0;
var vx: i32 = 0;
var vy: i32 = 0;
var vw: i32 = 0;
var vh: i32 = 0;
var screenDC: w.HANDLE = 0; // 撮った画面そのまま
var screenBmp: w.HANDLE = 0;
var dimDC: w.HANDLE = 0; // 暗くした画面
var dimBmp: w.HANDLE = 0;
var backDC: w.HANDLE = 0; // ちらつき防止の裏画面
var backBmp: w.HANDLE = 0;
var dragging = false;
var sx: i32 = 0;
var sy: i32 = 0;
var ex: i32 = 0;
var ey: i32 = 0;

// 切り取った画像
var cropBmp: w.HANDLE = 0;
var cropW: i32 = 0;
var cropH: i32 = 0;

// プレビュー画面
var preview: w.HANDLE = 0;
var btnRetry: w.HANDLE = 0;
var btnCopy: w.HANDLE = 0;
var btnSave: w.HANDLE = 0;
var frame: w.RECT = .{}; // 画像を描く場所
var dispW: i32 = 0;
var dispH: i32 = 0;
var clientW: i32 = 0;
var retrying = false;

var gdipToken: usize = 0;

// ---- 小物 ----

fn s(v: i32) i32 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(v)) * scale));
}

fn mkFont(face: []const u16, h: i32, weight: i32) w.HANDLE {
    var lf = w.LOGFONTW{};
    lf.lfHeight = s(h);
    lf.lfWeight = weight;
    const n = @min(face.len, 31);
    @memcpy(lf.lfFaceName[0..n], face[0..n]);
    return w.CreateFontIndirectW(&lf);
}

fn spanZ(p: []const u16) []const u16 {
    var n: usize = 0;
    while (n < p.len and p[n] != 0) n += 1;
    return p[0..n];
}

fn eqlIgnoreCase(a: []const u16, b: []const u16) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        const lx = if (x >= 'A' and x <= 'Z') x + 32 else x;
        const ly = if (y >= 'A' and y <= 'Z') y + 32 else y;
        if (lx != ly) return false;
    }
    return true;
}

/// 候補の中から入っているフォントを探す (MS UI Gothic が無い PC もあるので)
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

fn utf16(buf: []u16, text: []const u8) [*:0]const u16 {
    const n = std.unicode.utf8ToUtf16Le(buf[0 .. buf.len - 1], text) catch 0;
    buf[n] = 0;
    return buf[0..n :0].ptr;
}

fn textOut(dc: w.HANDLE, x: i32, y: i32, t: []const u16) void {
    _ = w.TextOutW(dc, x, y, t.ptr, @intCast(t.len));
}

fn drawText(dc: w.HANDLE, t: []const u16, r: *w.RECT, fmt: u32) void {
    _ = w.DrawTextW(dc, t.ptr, @intCast(t.len), r, fmt);
}

fn msgBox(owner: w.HANDLE, title: [*:0]const u16, text: [*:0]const u16, icon: u32) void {
    _ = w.MessageBeep(icon);
    _ = w.MessageBoxW(owner, text, title, w.MB_OK | icon);
}

fn loWordSigned(lp: w.LPARAM) i32 {
    const u: usize = @bitCast(lp);
    return @as(i16, @bitCast(@as(u16, @truncate(u))));
}

fn hiWordSigned(lp: w.LPARAM) i32 {
    const u: usize = @bitCast(lp);
    return @as(i16, @bitCast(@as(u16, @truncate(u >> 16))));
}

fn withPenBrush(dc: w.HANDLE, pen_c: u32, pen_w: i32, brush_c: ?u32) struct { pen: w.HANDLE, br: w.HANDLE, op: w.HANDLE, ob: w.HANDLE } {
    const pen = w.CreatePen(w.PS_SOLID, pen_w, pen_c);
    const br = if (brush_c) |c| w.CreateSolidBrush(c) else 0;
    const op = w.SelectObject(dc, pen);
    const ob = w.SelectObject(dc, if (br != 0) br else w.GetStockObject(w.NULL_BRUSH));
    return .{ .pen = pen, .br = br, .op = op, .ob = ob };
}

fn donePenBrush(dc: w.HANDLE, t: anytype) void {
    _ = w.SelectObject(dc, t.ob);
    _ = w.SelectObject(dc, t.op);
    _ = w.DeleteObject(t.pen);
    if (t.br != 0) _ = w.DeleteObject(t.br);
}

// =====================================================================
//  範囲選択 (画面全体を暗くして、ドラッグした所だけ明るく見せる)
// =====================================================================

fn startCapture() void {
    vx = w.GetSystemMetrics(w.SM_XVIRTUALSCREEN);
    vy = w.GetSystemMetrics(w.SM_YVIRTUALSCREEN);
    vw = w.GetSystemMetrics(w.SM_CXVIRTUALSCREEN);
    vh = w.GetSystemMetrics(w.SM_CYVIRTUALSCREEN);

    // まず画面を丸ごと撮る
    const scr = w.GetDC(0);
    screenDC = w.CreateCompatibleDC(scr);
    screenBmp = w.CreateCompatibleBitmap(scr, vw, vh);
    _ = w.SelectObject(screenDC, screenBmp);
    _ = w.BitBlt(screenDC, 0, 0, vw, vh, scr, vx, vy, w.SRCCOPY | w.CAPTUREBLT);

    // 灰色を 40% 重ねた暗い版を作っておく
    dimDC = w.CreateCompatibleDC(scr);
    dimBmp = w.CreateCompatibleBitmap(scr, vw, vh);
    _ = w.SelectObject(dimDC, dimBmp);
    _ = w.BitBlt(dimDC, 0, 0, vw, vh, screenDC, 0, 0, w.SRCCOPY);
    const grayDC = w.CreateCompatibleDC(scr);
    const grayBmp = w.CreateCompatibleBitmap(scr, 1, 1);
    const og = w.SelectObject(grayDC, grayBmp);
    var one = w.RECT{ .right = 1, .bottom = 1 };
    const gb = w.CreateSolidBrush(w.rgb(0x80, 0x80, 0x80));
    _ = w.FillRect(grayDC, &one, gb);
    _ = w.DeleteObject(gb);
    const blend: u32 = @as(u32, 102) << 16; // SourceConstantAlpha = 0.4
    _ = w.AlphaBlend(dimDC, 0, 0, vw, vh, grayDC, 0, 0, 1, 1, blend);
    _ = w.SelectObject(grayDC, og);
    _ = w.DeleteObject(grayBmp);
    _ = w.DeleteDC(grayDC);

    backDC = w.CreateCompatibleDC(scr);
    backBmp = w.CreateCompatibleBitmap(scr, vw, vh);
    _ = w.SelectObject(backDC, backBmp);
    _ = w.ReleaseDC(0, scr);

    dragging = false;
    overlay = w.CreateWindowExW(w.WS_EX_TOPMOST | w.WS_EX_TOOLWINDOW, L("CapOverlay"), L(APP_NAME), w.WS_POPUP | w.WS_VISIBLE, vx, vy, vw, vh, 0, 0, hInst, 0);
    _ = w.SetForegroundWindow(overlay);
    _ = w.SetFocus(overlay);
}

fn freeScreen() void {
    for ([_]w.HANDLE{ screenDC, dimDC, backDC }) |dc| _ = w.DeleteDC(dc);
    for ([_]w.HANDLE{ screenBmp, dimBmp, backBmp }) |b| _ = w.DeleteObject(b);
    screenDC = 0;
    dimDC = 0;
    backDC = 0;
}

fn clampX(v: i32) i32 {
    return std.math.clamp(v, 0, vw);
}

fn clampY(v: i32) i32 {
    return std.math.clamp(v, 0, vh);
}

fn selRect() w.RECT {
    return .{ .left = @min(sx, ex), .top = @min(sy, ey), .right = @max(sx, ex), .bottom = @max(sy, ey) };
}

/// 黄色いツールチップ風の箱に文字を出す
fn tipBox(dc: w.HANDLE, x: i32, y: i32, text: []const u16) void {
    _ = w.SelectObject(dc, f9);
    var r = w.RECT{};
    _ = w.DrawTextW(dc, text.ptr, @intCast(text.len), &r, w.DT_SINGLELINE | 0x400); // DT_CALCRECT
    const tw = r.right + s(10);
    const th = r.bottom + s(6);
    const t = withPenBrush(dc, 0, 1, TIP);
    _ = w.Rectangle(dc, x, y, x + tw, y + th);
    donePenBrush(dc, t);
    _ = w.SetBkMode(dc, w.TRANSPARENT);
    _ = w.SetTextColor(dc, 0);
    textOut(dc, x + s(5), y + s(3), text);
}

fn paintOverlay(hwnd: w.HANDLE) void {
    var ps = w.PAINTSTRUCT{};
    const dc = w.BeginPaint(hwnd, &ps);
    _ = w.BitBlt(backDC, 0, 0, vw, vh, dimDC, 0, 0, w.SRCCOPY);

    // 説明 (メインモニタの左上)
    tipBox(backDC, -vx + s(12), -vy + s(12), L("■ マウスでドラッグして範囲を選んでください。（右クリック・Esc でやめる）"));

    if (dragging) {
        const r = selRect();
        const rw = r.right - r.left;
        const rh = r.bottom - r.top;
        // 選んだ所だけ明るく
        _ = w.BitBlt(backDC, r.left, r.top, rw, rh, screenDC, r.left, r.top, w.SRCCOPY);
        // 赤い枠
        const t = withPenBrush(backDC, w.rgb(0xFF, 0, 0), 2, null);
        _ = w.Rectangle(backDC, r.left, r.top, r.right + 1, r.bottom + 1);
        donePenBrush(backDC, t);
        // 大きさ
        var nb: [64]u8 = undefined;
        var wb: [64]u16 = undefined;
        const txt = std.fmt.bufPrint(&nb, "{d} x {d}", .{ rw, rh }) catch "";
        const z = utf16(&wb, txt);
        var ty = r.bottom + s(6);
        if (ty + s(24) > vh) ty = r.top - s(26);
        tipBox(backDC, r.left, ty, std.mem.span(z));
    }

    _ = w.BitBlt(dc, 0, 0, vw, vh, backDC, 0, 0, w.SRCCOPY);
    _ = w.EndPaint(hwnd, &ps);
}

fn cancelAll() void {
    _ = w.DestroyWindow(overlay);
    overlay = 0;
    freeScreen();
    w.PostQuitMessage(0);
}

fn overlayProc(hwnd: w.HANDLE, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    switch (msg) {
        w.WM_ERASEBKGND => return 1,
        w.WM_PAINT => {
            paintOverlay(hwnd);
            return 0;
        },
        w.WM_LBUTTONDOWN => {
            dragging = true;
            sx = loWordSigned(lp);
            sy = hiWordSigned(lp);
            ex = sx;
            ey = sy;
            _ = w.SetCapture(hwnd);
            _ = w.InvalidateRect(hwnd, null, 0);
            return 0;
        },
        w.WM_MOUSEMOVE => {
            if (dragging) {
                ex = clampX(loWordSigned(lp));
                ey = clampY(hiWordSigned(lp));
                _ = w.InvalidateRect(hwnd, null, 0);
            }
            return 0;
        },
        w.WM_LBUTTONUP => {
            if (!dragging) return 0;
            _ = w.ReleaseCapture();
            ex = clampX(loWordSigned(lp));
            ey = clampY(hiWordSigned(lp));
            dragging = false;
            const r = selRect();
            const rw = r.right - r.left;
            const rh = r.bottom - r.top;
            if (rw < 10 or rh < 10) {
                // 小さすぎるのはクリックの押し間違いとみなして、やり直し
                _ = w.InvalidateRect(hwnd, null, 0);
                return 0;
            }
            // 切り取り
            const scr = w.GetDC(0);
            const mdc = w.CreateCompatibleDC(scr);
            cropBmp = w.CreateCompatibleBitmap(scr, rw, rh);
            _ = w.ReleaseDC(0, scr);
            const old = w.SelectObject(mdc, cropBmp);
            _ = w.BitBlt(mdc, 0, 0, rw, rh, screenDC, r.left, r.top, w.SRCCOPY);
            _ = w.SelectObject(mdc, old);
            _ = w.DeleteDC(mdc);
            cropW = rw;
            cropH = rh;

            _ = w.DestroyWindow(hwnd);
            overlay = 0;
            freeScreen();
            showPreview();
            return 0;
        },
        w.WM_RBUTTONUP => {
            if (dragging) {
                dragging = false;
                _ = w.ReleaseCapture();
                _ = w.InvalidateRect(hwnd, null, 0);
            } else cancelAll();
            return 0;
        },
        w.WM_KEYDOWN => {
            if (wp == w.VK_ESCAPE) {
                if (dragging) {
                    dragging = false;
                    _ = w.ReleaseCapture();
                    _ = w.InvalidateRect(hwnd, null, 0);
                } else cancelAll();
            }
            return 0;
        },
        w.WM_CLOSE => { // Alt+F4
            cancelAll();
            return 0;
        },
        else => {},
    }
    return w.DefWindowProcW(hwnd, msg, wp, lp);
}

// =====================================================================
//  プレビュー画面 (XP 風)
// =====================================================================

fn control(parent: w.HANDLE, cls: [*:0]const u16, text: [*:0]const u16, style: u32, exs: u32, x: i32, y: i32, cw: i32, ch: i32, id: usize, font: w.HANDLE) w.HANDLE {
    const h = w.CreateWindowExW(exs, cls, text, style | w.WS_CHILD | w.WS_VISIBLE, x, y, cw, ch, parent, id, hInst, 0);
    _ = w.SendMessageW(h, w.WM_SETFONT, font, 1);
    return h;
}

fn showPreview() void {
    // 画面に入りきらないときは縮小して見せる (保存は原寸)
    const scrW = w.GetSystemMetrics(w.SM_CXSCREEN);
    const scrH = w.GetSystemMetrics(w.SM_CYSCREEN);
    const maxW = scrW - s(80);
    const maxH = scrH - s(260);
    var k: f32 = 1.0;
    if (cropW > maxW) k = @min(k, @as(f32, @floatFromInt(maxW)) / @as(f32, @floatFromInt(cropW)));
    if (cropH > maxH) k = @min(k, @as(f32, @floatFromInt(maxH)) / @as(f32, @floatFromInt(cropH)));
    dispW = @max(1, @as(i32, @intFromFloat(@as(f32, @floatFromInt(cropW)) * k)));
    dispH = @max(1, @as(i32, @intFromFloat(@as(f32, @floatFromInt(cropH)) * k)));

    const fw = dispW + 4;
    const fh = dispH + 4;
    clientW = @max(fw + s(36), s(480));
    const groupTop = s(62);
    const groupH = fh + s(34);
    const btnY = groupTop + groupH + s(8);
    const btnH = s(30);
    const statY = btnY + btnH + s(10);
    const clientH = statY + s(20);
    frame = .{ .left = @divTrunc(clientW - fw, 2), .top = groupTop + s(22) };
    frame.right = frame.left + fw;
    frame.bottom = frame.top + fh;

    const style = w.WS_CAPTION | w.WS_SYSMENU | w.WS_MINIMIZEBOX;
    var wr = w.RECT{ .right = clientW, .bottom = clientH };
    _ = w.AdjustWindowRectEx(&wr, style, 0, 0);
    const ww = wr.right - wr.left;
    const wh = wr.bottom - wr.top;
    preview = w.CreateWindowExW(0, L("CapPreview"), L(APP_NAME), style, @max(0, @divTrunc(scrW - ww, 2)), @max(0, @divTrunc(scrH - wh, 2)), ww, wh, 0, 0, hInst, 0);

    var gb: [80]u16 = undefined;
    var nb: [80]u8 = undefined;
    const gtitle = if (k < 1.0)
        std.fmt.bufPrint(&nb, T(" プレビュー（縮小表示 {d}%） "), .{@as(i32, @intFromFloat(k * 100))}) catch ""
    else
        T(" プレビュー（原寸） ");
    _ = control(preview, L("BUTTON"), utf16(&gb, gtitle), w.BS_GROUPBOX, 0, s(8), groupTop, clientW - s(16), groupH, 0, f9);

    btnRetry = control(preview, L("BUTTON"), L("再キャプチャ(&R)"), w.BS_OWNERDRAW | w.WS_TABSTOP, 0, s(8), btnY, s(120), btnH, ID_RETRY, f9);
    btnCopy = control(preview, L("BUTTON"), L("クリップボードにコピー(&C)"), w.BS_OWNERDRAW | w.WS_TABSTOP, 0, @divTrunc(clientW - s(190), 2), btnY, s(190), btnH, ID_COPY, f10b);
    btnSave = control(preview, L("BUTTON"), L("ファイル保存(&S)..."), w.BS_OWNERDRAW | w.WS_TABSTOP, 0, clientW - s(8) - s(130), btnY, s(130), btnH, ID_SAVE, f9);

    var sb: [80]u16 = undefined;
    const st = std.fmt.bufPrint(&nb, T("サイズ: {d} x {d} ピクセル　　Esc で閉じる"), .{ cropW, cropH }) catch "";
    _ = control(preview, L("STATIC"), utf16(&sb, st), w.SS_LEFT | w.SS_NOPREFIX | w.SS_CENTERIMAGE, w.WS_EX_STATICEDGE, 0, statY, clientW, s(20), 0, f9);

    _ = w.ShowWindow(preview, w.SW_SHOW);
    _ = w.UpdateWindow(preview);
    _ = w.SetForegroundWindow(preview);
    _ = w.SetFocus(btnCopy);
}

fn closePreview(retry: bool) void {
    retrying = retry;
    _ = w.DestroyWindow(preview);
}

// ---- 上のグラデーションの帯 ----

fn drawCamera(dc: w.HANDLE, x: i32, y: i32) void {
    // 本体
    var t = withPenBrush(dc, w.rgb(0x40, 0x40, 0x40), 1, w.rgb(0x9A, 0xA4, 0xB0));
    _ = w.RoundRect(dc, x + s(2), y + s(10), x + s(38), y + s(36), s(6), s(6));
    _ = w.Rectangle(dc, x + s(12), y + s(5), x + s(24), y + s(11));
    donePenBrush(dc, t);
    // シャッター
    t = withPenBrush(dc, w.rgb(0x7A, 0x00, 0x00), 1, w.rgb(0xDD, 0x22, 0x22));
    _ = w.Rectangle(dc, x + s(29), y + s(7), x + s(35), y + s(11));
    donePenBrush(dc, t);
    // レンズ
    t = withPenBrush(dc, w.rgb(0x20, 0x20, 0x20), 2, w.rgb(0x30, 0x30, 0x40));
    _ = w.Ellipse(dc, x + s(11), y + s(13), x + s(29), y + s(31));
    donePenBrush(dc, t);
    t = withPenBrush(dc, w.rgb(0x3A, 0x6E, 0xA5), 1, w.rgb(0x5A, 0x8E, 0xC5));
    _ = w.Ellipse(dc, x + s(15), y + s(17), x + s(25), y + s(27));
    donePenBrush(dc, t);
    t = withPenBrush(dc, w.rgb(0xFF, 0xFF, 0xFF), 1, w.rgb(0xFF, 0xFF, 0xFF));
    _ = w.Ellipse(dc, x + s(17), y + s(19), x + s(20), y + s(22));
    donePenBrush(dc, t);
}

fn drawHeader(dc: w.HANDLE) void {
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
        _ = w.LineTo(dc, clientW, y);
        _ = w.SelectObject(dc, op);
        _ = w.DeleteObject(pen);
    }
    const pen = w.CreatePen(w.PS_SOLID, 1, w.rgb(0xAC, 0xA8, 0x99));
    const op = w.SelectObject(dc, pen);
    _ = w.MoveToEx(dc, 0, H, null);
    _ = w.LineTo(dc, clientW, H);
    _ = w.SelectObject(dc, op);
    _ = w.DeleteObject(pen);

    drawCamera(dc, s(12), s(8));
    _ = w.SetBkMode(dc, w.TRANSPARENT);
    _ = w.SetTextColor(dc, DARK_BLUE);
    const old = w.SelectObject(dc, f14b);
    textOut(dc, s(58), s(8), L("キャプチャ結果の確認"));
    _ = w.SelectObject(dc, f8);
    textOut(dc, s(60), s(33), L("～ ドラッグした所をすぐ画像にします ～"));
    var vr = w.RECT{ .left = clientW - s(150), .top = s(36), .right = clientW - s(8), .bottom = s(50) };
    drawText(dc, L(APP_VER), &vr, w.DT_RIGHT | w.DT_SINGLELINE);
    _ = w.SelectObject(dc, old);
}

fn paintPreview(hwnd: w.HANDLE) void {
    var ps = w.PAINTSTRUCT{};
    const dc = w.BeginPaint(hwnd, &ps);
    drawHeader(dc);

    // へこんだ枠の中に画像
    var fr = frame;
    _ = w.DrawEdge(dc, &fr, w.EDGE_SUNKEN, w.BF_RECT);
    const mdc = w.CreateCompatibleDC(dc);
    const old = w.SelectObject(mdc, cropBmp);
    if (dispW == cropW and dispH == cropH) {
        _ = w.BitBlt(dc, frame.left + 2, frame.top + 2, dispW, dispH, mdc, 0, 0, w.SRCCOPY);
    } else {
        _ = w.SetStretchBltMode(dc, w.HALFTONE);
        _ = w.SetBrushOrgEx(dc, 0, 0, null);
        _ = w.StretchBlt(dc, frame.left + 2, frame.top + 2, dispW, dispH, mdc, 0, 0, cropW, cropH, w.SRCCOPY);
    }
    _ = w.SelectObject(mdc, old);
    _ = w.DeleteDC(mdc);
    _ = w.EndPaint(hwnd, &ps);
}

// ---- 昔ながらの立体ボタン ----

fn drawButton(lp: w.LPARAM) void {
    const di: *const w.DRAWITEMSTRUCT = @ptrFromInt(@as(usize, @bitCast(lp)));
    const dc = di.hDC;
    var rc = di.rcItem;
    var tb: [128]u16 = undefined;
    const n = w.GetWindowTextW(di.hwndItem, &tb, tb.len);
    const text = tb[0..@intCast(n)];

    _ = w.FillRect(dc, &rc, bgBrush);
    const pressed = di.itemState & w.ODS_SELECTED != 0;
    const focus = di.itemState & w.ODS_FOCUS != 0;
    const disabled = di.itemState & w.ODS_DISABLED != 0;

    var edge = rc;
    if (focus) {
        // フォーカスがあるときは黒枠を1本足す (Win2000 風)
        const t = withPenBrush(dc, 0, 1, null);
        _ = w.Rectangle(dc, rc.left, rc.top, rc.right, rc.bottom);
        donePenBrush(dc, t);
        edge = .{ .left = rc.left + 1, .top = rc.top + 1, .right = rc.right - 1, .bottom = rc.bottom - 1 };
    }
    if (pressed) {
        const t = withPenBrush(dc, w.rgb(0x80, 0x80, 0x80), 1, null);
        _ = w.Rectangle(dc, edge.left, edge.top, edge.right, edge.bottom);
        donePenBrush(dc, t);
    } else {
        _ = w.DrawEdge(dc, &edge, w.EDGE_RAISED, w.BF_RECT);
    }

    var tr = rc;
    if (pressed) {
        tr.left += 2;
        tr.top += 2;
    }
    const font = if (di.hwndItem == btnCopy) f10b else f9;
    const old = w.SelectObject(dc, font);
    _ = w.SetBkMode(dc, w.TRANSPARENT);
    if (disabled) {
        var t2 = w.RECT{ .left = tr.left + 1, .top = tr.top + 1, .right = tr.right + 1, .bottom = tr.bottom + 1 };
        _ = w.SetTextColor(dc, w.rgb(255, 255, 255));
        drawText(dc, text, &t2, w.DT_CENTER | w.DT_VCENTER | w.DT_SINGLELINE);
        _ = w.SetTextColor(dc, w.rgb(0xAC, 0xA8, 0x99));
    } else {
        _ = w.SetTextColor(dc, 0);
    }
    drawText(dc, text, &tr, w.DT_CENTER | w.DT_VCENTER | w.DT_SINGLELINE);
    _ = w.SelectObject(dc, old);
    if (focus and !pressed) {
        const fr = w.RECT{ .left = rc.left + 4, .top = rc.top + 4, .right = rc.right - 4, .bottom = rc.bottom - 4 };
        _ = w.DrawFocusRect(dc, &fr);
    }
}

// ---- クリップボード ----

fn copyToClipboard() bool {
    const stride: usize = @intCast((cropW * 3 + 3) & ~@as(i32, 3));
    const imgSize = stride * @as(usize, @intCast(cropH));
    const hdrSize = @sizeOf(w.BITMAPINFOHEADER);
    const hg = w.GlobalAlloc(w.GMEM_MOVEABLE, hdrSize + imgSize);
    if (hg == 0) return false;
    const p = w.GlobalLock(hg) orelse {
        _ = w.GlobalFree(hg);
        return false;
    };
    var bi = w.BITMAPINFO{ .bmiHeader = .{ .biWidth = cropW, .biHeight = cropH, .biBitCount = 24, .biSizeImage = @intCast(imgSize) } };
    const dc = w.GetDC(0);
    const lines = w.GetDIBits(dc, cropBmp, 0, @intCast(cropH), p + hdrSize, &bi, w.DIB_RGB_COLORS);
    _ = w.ReleaseDC(0, dc);
    @memcpy(p[0..hdrSize], std.mem.asBytes(&bi.bmiHeader));
    _ = w.GlobalUnlock(hg);
    if (lines == 0 or w.OpenClipboard(preview) == 0) {
        _ = w.GlobalFree(hg);
        return false;
    }
    _ = w.EmptyClipboard();
    if (w.SetClipboardData(w.CF_DIB, hg) == 0) {
        _ = w.CloseClipboard();
        _ = w.GlobalFree(hg);
        return false;
    }
    _ = w.CloseClipboard(); // 成功したらメモリは Windows のもの
    return true;
}

// ---- ファイル保存 (GDI+ で PNG / JPEG / BMP) ----

const CLSID_BMP = w.GUID{ .d1 = 0x557cf400, .d2 = 0x1a04, .d3 = 0x11d3, .d4 = .{ 0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e } };
const CLSID_JPEG = w.GUID{ .d1 = 0x557cf401, .d2 = 0x1a04, .d3 = 0x11d3, .d4 = .{ 0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e } };
const CLSID_PNG = w.GUID{ .d1 = 0x557cf406, .d2 = 0x1a04, .d3 = 0x11d3, .d4 = .{ 0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e } };
const ENC_QUALITY = w.GUID{ .d1 = 0x1d5be4b5, .d2 = 0xfa4a, .d3 = 0x452d, .d4 = .{ 0x9c, 0xdd, 0x5d, 0xb3, 0x51, 0x05, 0xe7, 0xeb } };

fn endsWithIgnoreCase(path: []const u16, ext: []const u16) bool {
    if (path.len < ext.len) return false;
    return eqlIgnoreCase(path[path.len - ext.len ..], ext);
}

const SaveResult = enum { ok, cancelled, failed };

fn saveFile() SaveResult {
    var file: [1024]u16 = @splat(0);
    const def = L("スクリーンショット");
    @memcpy(file[0..def.len], def);

    var desk: [300]u16 = @splat(0);
    const initDir: ?[*:0]const u16 = if (w.SHGetFolderPathW(0, w.CSIDL_DESKTOPDIRECTORY, 0, 0, &desk) == 0) @ptrCast(&desk) else null;

    const filter = L("PNG (*.png)\x00*.png\x00JPEG (*.jpg)\x00*.jpg\x00BMP (*.bmp)\x00*.bmp\x00");
    var ofn = w.OPENFILENAMEW{
        .hwndOwner = preview,
        .lpstrFilter = filter,
        .nFilterIndex = 1,
        .lpstrFile = &file,
        .nMaxFile = file.len,
        .lpstrInitialDir = initDir,
        .lpstrTitle = L("キャプチャ画像の保存先を指定"),
        .lpstrDefExt = L("png"),
        .Flags = w.OFN_EXPLORER | w.OFN_OVERWRITEPROMPT | w.OFN_PATHMUSTEXIST | w.OFN_HIDEREADONLY,
    };
    if (w.GetSaveFileNameW(&ofn) == 0) return .cancelled;

    const path = spanZ(&file);
    var clsid = &CLSID_PNG;
    var params: ?*const w.EncoderParameters = null;
    const quality: u32 = 90;
    const ep = w.EncoderParameters{ .Count = 1, .Parameter = .{.{ .Guid = ENC_QUALITY, .NumberOfValues = 1, .Type = 4, .Value = &quality }} };
    if (endsWithIgnoreCase(path, L(".jpg")) or endsWithIgnoreCase(path, L(".jpeg"))) {
        clsid = &CLSID_JPEG;
        params = &ep;
    } else if (endsWithIgnoreCase(path, L(".bmp"))) {
        clsid = &CLSID_BMP;
    }

    var img: usize = 0;
    if (w.GdipCreateBitmapFromHBITMAP(cropBmp, 0, &img) != 0) return .failed;
    defer _ = w.GdipDisposeImage(img);
    if (w.GdipSaveImageToFile(img, @ptrCast(&file), clsid, params) != 0) return .failed;
    return .ok;
}

fn previewProc(hwnd: w.HANDLE, msg: u32, wp: w.WPARAM, lp: w.LPARAM) callconv(.winapi) w.LRESULT {
    switch (msg) {
        w.WM_PAINT => {
            paintPreview(hwnd);
            return 0;
        },
        w.WM_DRAWITEM => {
            drawButton(lp);
            return 1;
        },
        w.WM_CTLCOLORSTATIC, w.WM_CTLCOLORBTN => {
            _ = w.SetBkColor(wp, BG);
            return @bitCast(bgBrush);
        },
        w.WM_COMMAND => {
            var id = wp & 0xFFFF;
            if (id == 1) { // Enter: フォーカスのあるボタンを押したことにする
                const f = w.GetFocus();
                id = if (f == btnRetry or f == btnCopy or f == btnSave) @intCast(w.GetDlgCtrlID(f)) else ID_COPY;
            }
            switch (id) {
                ID_RETRY => closePreview(true),
                ID_COPY => {
                    if (copyToClipboard()) {
                        msgBox(hwnd, L("成功"), L("クリップボードにコピーしました。\nCtrl+Vで貼り付けられます。"), w.MB_ICONASTERISK);
                        closePreview(false);
                    } else {
                        msgBox(hwnd, L("エラー"), L("コピー中にエラーが発生しました。\n他のソフトがクリップボードを使っていないか確認してください。"), w.MB_ICONHAND);
                    }
                },
                ID_SAVE => switch (saveFile()) {
                    .ok => {
                        msgBox(hwnd, L("成功"), L("画像が正常に保存されました。"), w.MB_ICONASTERISK);
                        closePreview(false);
                    },
                    .failed => msgBox(hwnd, L("エラー"), L("保存中にエラーが発生しました。\n保存先のフォルダに書き込めるか確認してください。"), w.MB_ICONHAND),
                    .cancelled => {},
                },
                2 => closePreview(false), // IDCANCEL (Esc)
                else => {},
            }
            return 0;
        },
        w.WM_CLOSE => {
            closePreview(false);
            return 0;
        },
        w.WM_DESTROY => {
            preview = 0;
            _ = w.DeleteObject(cropBmp);
            cropBmp = 0;
            if (retrying) {
                retrying = false;
                _ = w.PostMessageW(0, WM_START_CAPTURE, 0, 0); // スレッドに投げる
            } else {
                w.PostQuitMessage(0);
            }
            return 0;
        },
        else => {},
    }
    return w.DefWindowProcW(hwnd, msg, wp, lp);
}

// =====================================================================

/// モニタごとに拡大率が違っても大丈夫なように (Win10 以降)。古い Windows なら昔のやり方。
fn setDpiAware() void {
    const user32 = w.LoadLibraryW(L("user32.dll"));
    if (user32 != 0) {
        if (w.GetProcAddress(user32, "SetProcessDpiAwarenessContext")) |p| {
            const f: *const fn (isize) callconv(.winapi) w.BOOL = @ptrCast(@alignCast(p));
            if (f(-4) != 0) return; // PER_MONITOR_AWARE_V2
        }
    }
    _ = w.SetProcessDPIAware();
}

fn registerClass(name: [*:0]const u16, proc: w.WNDPROC, cursor: usize, brush: w.HANDLE) void {
    var icon = w.LoadIconW(hInst, 1);
    if (icon == 0) icon = w.LoadIconW(0, w.IDI_APPLICATION);
    const wc = w.WNDCLASSEXW{
        .lpfnWndProc = proc,
        .hInstance = hInst,
        .hIcon = icon,
        .hIconSm = icon,
        .hCursor = w.LoadCursorW(0, cursor),
        .hbrBackground = brush,
        .lpszClassName = name,
    };
    _ = w.RegisterClassExW(&wc);
}

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    // 高DPIの画面でも座標がずれないように
    setDpiAware();
    hInst = w.GetModuleHandleW(null);
    bgBrush = w.CreateSolidBrush(BG);
    const dc = w.GetDC(0);
    scale = @as(f32, @floatFromInt(w.GetDeviceCaps(dc, w.LOGPIXELSX))) / 96.0;
    _ = w.ReleaseDC(0, dc);
    loadFonts();

    const gin = w.GdiplusStartupInput{};
    _ = w.GdiplusStartup(&gdipToken, &gin, null);
    defer w.GdiplusShutdown(gdipToken);

    registerClass(L("CapOverlay"), overlayProc, w.IDC_CROSS, 0);
    registerClass(L("CapPreview"), previewProc, w.IDC_ARROW, bgBrush);

    startCapture();

    var m = w.MSG{};
    while (w.GetMessageW(&m, 0, 0, 0) > 0) {
        if (m.hwnd == 0 and m.message == WM_START_CAPTURE) {
            w.Sleep(250); // プレビュー画面が消えるのを待ってから撮る
            startCapture();
            continue;
        }
        if (preview != 0 and m.message == w.WM_KEYDOWN and m.wParam == w.VK_ESCAPE) {
            closePreview(false);
            continue;
        }
        if (preview != 0 and w.IsDialogMessageW(preview, &m) != 0) continue;
        _ = w.TranslateMessage(&m);
        _ = w.DispatchMessageW(&m);
    }
    return 0;
}
