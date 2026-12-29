const std = @import("std");
const L = std.unicode.utf8ToUtf16LeStringLiteral;
const H = usize;
const WNDPROC = *const fn (H, u32, usize, isize) callconv(.winapi) isize;
const WNDCLASS = extern struct { style: u32 = 0, proc: WNDPROC, cls: i32 = 0, wnd: i32 = 0, inst: H = 0, icon: H = 0, cursor: H = 0, brush: H = 16, menu: usize = 0, name: [*:0]const u16 };
const MSG = extern struct { h: H = 0, m: u32 = 0, w: usize = 0, l: isize = 0, t: u32 = 0, x: i32 = 0, y: i32 = 0, p: u32 = 0 };
const FIND = extern struct { attr: u32 = 0, times: [6]u32 = undefined, hi: u32 = 0, lo: u32 = 0, r: [2]u32 = undefined, name: [260]u16 = undefined, alt: [14]u16 = undefined };
extern "user32" fn RegisterClassW(*const WNDCLASS) callconv(.winapi) u16;
extern "user32" fn CreateWindowExW(u32, [*:0]const u16, [*:0]const u16, u32, i32, i32, i32, i32, H, usize, H, usize) callconv(.winapi) H;
extern "user32" fn DefWindowProcW(H, u32, usize, isize) callconv(.winapi) isize;
extern "user32" fn GetMessageW(*MSG, H, u32, u32) callconv(.winapi) i32;
extern "user32" fn DispatchMessageW(*const MSG) callconv(.winapi) isize;
extern "user32" fn PostQuitMessage(i32) callconv(.winapi) void;
extern "user32" fn MessageBoxW(H, [*:0]const u16, [*:0]const u16, u32) callconv(.winapi) i32;
extern "kernel32" fn FindFirstFileW([*:0]const u16, *FIND) callconv(.winapi) H;
extern "kernel32" fn FindNextFileW(H, *FIND) callconv(.winapi) i32;
extern "kernel32" fn FindClose(H) callconv(.winapi) i32;
extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, usize, u32, u32, H) callconv(.winapi) H;
extern "kernel32" fn WriteFile(H, [*]const u8, u32, *u32, usize) callconv(.winapi) i32;
extern "kernel32" fn CloseHandle(H) callconv(.winapi) i32;

fn save(hwnd: H) !void {
    const a = std.heap.page_allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    try out.appendSlice(a, "\xEF\xBB\xBFname,size\r\n");
    var n: usize = 0;
    var d = FIND{};
    var tmp: [900]u8 = undefined;
    const f = FindFirstFileW(L(".\\*"), &d);
    if (f != ~@as(usize, 0)) {
        while (true) {
            if (d.attr & 0x10 == 0) {
                const len = std.mem.indexOfScalar(u16, &d.name, 0) orelse 260;
                const k = std.unicode.utf16LeToUtf8(&tmp, d.name[0..len]) catch 0;
                const quote = std.mem.indexOfScalar(u8, tmp[0..k], ',') != null;
                if (quote) try out.append(a, '"');
                try out.appendSlice(a, tmp[0..k]);
                if (quote) try out.append(a, '"');
                const size = @as(u64, d.hi) << 32 | d.lo;
                try out.appendSlice(a, std.fmt.bufPrint(&tmp, ",{d}\r\n", .{size}) catch unreachable);
                n += 1;
            }
            if (FindNextFileW(f, &d) == 0) break;
        }
        _ = FindClose(f);
    }
    const h = CreateFileW(L("list.csv"), 0x40000000, 0, 0, 2, 0, 0);
    if (h == ~@as(usize, 0)) return error.Open;
    defer _ = CloseHandle(h);
    var put: u32 = 0;
    _ = WriteFile(h, out.items.ptr, @intCast(out.items.len), &put, 0);
    var msg: [32]u16 = @splat(0);
    const t = std.fmt.bufPrint(&tmp, "{d} files", .{n}) catch unreachable;
    for (t, 0..) |c, i| msg[i] = c;
    _ = MessageBoxW(hwnd, msg[0..t.len :0].ptr, L("List files"), 0x40);
}

fn proc(h: H, m: u32, w: usize, l: isize) callconv(.winapi) isize {
    switch (m) {
        0x111 => save(h) catch {
            _ = MessageBoxW(h, L("Could not save"), L("List files"), 0x10);
        },
        0x2 => PostQuitMessage(0),
        else => return DefWindowProcW(h, m, w, l),
    }
    return 0;
}

pub fn wWinMain(_: ?*anyopaque, _: ?*anyopaque, _: [*:0]u16, _: c_int) callconv(.winapi) c_int {
    _ = RegisterClassW(&.{ .proc = &proc, .name = L("w") });
    const h = CreateWindowExW(0, L("w"), L("List files"), 0x10CA0000, 200, 200, 256, 139, 0, 0, 0, 0);
    _ = CreateWindowExW(0, L("BUTTON"), L("Save list.csv"), 0x50000000, 60, 30, 120, 32, h, 1, 0, 0);
    var m = MSG{};
    while (GetMessageW(&m, 0, 0, 0) > 0) _ = DispatchMessageW(&m);
    return 0;
}
