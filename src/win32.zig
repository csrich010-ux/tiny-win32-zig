// 使う Win32 API だけ手で並べたもの。
// ハンドル類は全部 usize で受け渡ししている(手抜き)。

pub const HANDLE = usize;
pub const WPARAM = usize;
pub const LPARAM = isize;
pub const LRESULT = isize;
pub const BOOL = i32;
pub const WNDPROC = *const fn (HANDLE, u32, WPARAM, LPARAM) callconv(.winapi) LRESULT;

pub const POINT = extern struct { x: i32 = 0, y: i32 = 0 };
pub const RECT = extern struct { left: i32 = 0, top: i32 = 0, right: i32 = 0, bottom: i32 = 0 };

pub const MSG = extern struct {
    hwnd: HANDLE = 0,
    message: u32 = 0,
    wParam: WPARAM = 0,
    lParam: LPARAM = 0,
    time: u32 = 0,
    pt: POINT = .{},
    lPrivate: u32 = 0,
};

pub const WNDCLASSEXW = extern struct {
    cbSize: u32 = @sizeOf(WNDCLASSEXW),
    style: u32 = 0,
    lpfnWndProc: WNDPROC,
    cbClsExtra: i32 = 0,
    cbWndExtra: i32 = 0,
    hInstance: HANDLE = 0,
    hIcon: HANDLE = 0,
    hCursor: HANDLE = 0,
    hbrBackground: HANDLE = 0,
    lpszMenuName: ?[*:0]const u16 = null,
    lpszClassName: [*:0]const u16,
    hIconSm: HANDLE = 0,
};

pub const PAINTSTRUCT = extern struct {
    hdc: HANDLE = 0,
    fErase: BOOL = 0,
    rcPaint: RECT = .{},
    fRestore: BOOL = 0,
    fIncUpdate: BOOL = 0,
    rgbReserved: [32]u8 = @splat(0),
};

pub const LOGFONTW = extern struct {
    lfHeight: i32 = 0,
    lfWidth: i32 = 0,
    lfEscapement: i32 = 0,
    lfOrientation: i32 = 0,
    lfWeight: i32 = 0,
    lfItalic: u8 = 0,
    lfUnderline: u8 = 0,
    lfStrikeOut: u8 = 0,
    lfCharSet: u8 = 1, // DEFAULT_CHARSET
    lfOutPrecision: u8 = 0,
    lfClipPrecision: u8 = 0,
    lfQuality: u8 = 0,
    lfPitchAndFamily: u8 = 0,
    lfFaceName: [32]u16 = @splat(0),
};

pub const DRAWITEMSTRUCT = extern struct {
    CtlType: u32,
    CtlID: u32,
    itemID: u32,
    itemAction: u32,
    itemState: u32,
    hwndItem: HANDLE,
    hDC: HANDLE,
    rcItem: RECT,
    itemData: usize,
};

pub const OPENFILENAMEW = extern struct {
    lStructSize: u32 = @sizeOf(OPENFILENAMEW),
    hwndOwner: HANDLE = 0,
    hInstance: HANDLE = 0,
    lpstrFilter: ?[*]const u16 = null,
    lpstrCustomFilter: ?[*]u16 = null,
    nMaxCustFilter: u32 = 0,
    nFilterIndex: u32 = 0,
    lpstrFile: [*]u16,
    nMaxFile: u32,
    lpstrFileTitle: ?[*]u16 = null,
    nMaxFileTitle: u32 = 0,
    lpstrInitialDir: ?[*:0]const u16 = null,
    lpstrTitle: ?[*:0]const u16 = null,
    Flags: u32 = 0,
    nFileOffset: u16 = 0,
    nFileExtension: u16 = 0,
    lpstrDefExt: ?[*:0]const u16 = null,
    lCustData: usize = 0,
    lpfnHook: usize = 0,
    lpTemplateName: ?[*:0]const u16 = null,
    pvReserved: usize = 0,
    dwReserved: u32 = 0,
    FlagsEx: u32 = 0,
};

pub const BITMAPINFOHEADER = extern struct {
    biSize: u32 = @sizeOf(BITMAPINFOHEADER),
    biWidth: i32,
    biHeight: i32,
    biPlanes: u16 = 1,
    biBitCount: u16,
    biCompression: u32 = 0, // BI_RGB
    biSizeImage: u32 = 0,
    biXPelsPerMeter: i32 = 0,
    biYPelsPerMeter: i32 = 0,
    biClrUsed: u32 = 0,
    biClrImportant: u32 = 0,
};

pub const BITMAPINFO = extern struct {
    bmiHeader: BITMAPINFOHEADER,
    bmiColors: [1]u32 = .{0},
};

pub const GUID = extern struct { d1: u32, d2: u16, d3: u16, d4: [8]u8 };

pub const GdiplusStartupInput = extern struct {
    GdiplusVersion: u32 = 1,
    DebugEventCallback: usize = 0,
    SuppressBackgroundThread: BOOL = 0,
    SuppressExternalCodecs: BOOL = 0,
};

pub const EncoderParameter = extern struct {
    Guid: GUID,
    NumberOfValues: u32,
    Type: u32,
    Value: *const anyopaque,
};

pub const EncoderParameters = extern struct {
    Count: u32,
    Parameter: [1]EncoderParameter,
};

// ---- 定数 ----
pub const WS_POPUP: u32 = 0x80000000;
pub const WS_CHILD: u32 = 0x40000000;
pub const WS_VISIBLE: u32 = 0x10000000;
pub const WS_CAPTION: u32 = 0x00C00000;
pub const WS_SYSMENU: u32 = 0x00080000;
pub const WS_MINIMIZEBOX: u32 = 0x00020000;
pub const WS_TABSTOP: u32 = 0x00010000;
pub const WS_EX_TOPMOST: u32 = 0x00000008;
pub const WS_EX_TOOLWINDOW: u32 = 0x00000080;
pub const WS_EX_STATICEDGE: u32 = 0x00020000;

pub const BS_GROUPBOX: u32 = 0x7;
pub const BS_OWNERDRAW: u32 = 0xB;
pub const SS_LEFT: u32 = 0x0;
pub const SS_NOPREFIX: u32 = 0x80;
pub const SS_CENTERIMAGE: u32 = 0x200;

pub const WM_DESTROY: u32 = 0x0002;
pub const WM_PAINT: u32 = 0x000F;
pub const WM_CLOSE: u32 = 0x0010;
pub const WM_ERASEBKGND: u32 = 0x0014;
pub const WM_SETFONT: u32 = 0x0030;
pub const WM_DRAWITEM: u32 = 0x002B;
pub const WM_KEYDOWN: u32 = 0x0100;
pub const WM_COMMAND: u32 = 0x0111;
pub const WM_CTLCOLORBTN: u32 = 0x0135;
pub const WM_CTLCOLORSTATIC: u32 = 0x0138;
pub const WM_MOUSEMOVE: u32 = 0x0200;
pub const WM_LBUTTONDOWN: u32 = 0x0201;
pub const WM_LBUTTONUP: u32 = 0x0202;
pub const WM_RBUTTONUP: u32 = 0x0205;
pub const WM_APP: u32 = 0x8000;

pub const VK_ESCAPE: usize = 0x1B;

pub const SW_SHOW: i32 = 5;

pub const SM_CXSCREEN: i32 = 0;
pub const SM_CYSCREEN: i32 = 1;
pub const SM_XVIRTUALSCREEN: i32 = 76;
pub const SM_YVIRTUALSCREEN: i32 = 77;
pub const SM_CXVIRTUALSCREEN: i32 = 78;
pub const SM_CYVIRTUALSCREEN: i32 = 79;

pub const IDC_ARROW: usize = 32512;
pub const IDC_CROSS: usize = 32515;
pub const IDI_APPLICATION: usize = 32512;

pub const MB_OK: u32 = 0x0;
pub const MB_ICONHAND: u32 = 0x10;
pub const MB_ICONEXCLAMATION: u32 = 0x30;
pub const MB_ICONASTERISK: u32 = 0x40;

pub const SRCCOPY: u32 = 0x00CC0020;
pub const CAPTUREBLT: u32 = 0x40000000;
pub const HALFTONE: i32 = 4;
pub const TRANSPARENT: i32 = 1;
pub const PS_SOLID: i32 = 0;
pub const NULL_BRUSH: i32 = 5;
pub const LOGPIXELSX: i32 = 88;
pub const DIB_RGB_COLORS: u32 = 0;

pub const DT_CENTER: u32 = 0x1;
pub const DT_RIGHT: u32 = 0x2;
pub const DT_VCENTER: u32 = 0x4;
pub const DT_SINGLELINE: u32 = 0x20;

pub const EDGE_RAISED: u32 = 0x5;
pub const EDGE_SUNKEN: u32 = 0xA;
pub const BF_RECT: u32 = 0xF;

pub const ODS_SELECTED: u32 = 0x1;
pub const ODS_DISABLED: u32 = 0x4;
pub const ODS_FOCUS: u32 = 0x10;

pub const OFN_OVERWRITEPROMPT: u32 = 0x2;
pub const OFN_HIDEREADONLY: u32 = 0x4;
pub const OFN_PATHMUSTEXIST: u32 = 0x800;
pub const OFN_EXPLORER: u32 = 0x80000;

pub const CF_DIB: u32 = 8;
pub const GMEM_MOVEABLE: u32 = 0x2;
pub const CSIDL_DESKTOPDIRECTORY: i32 = 0x10;
pub const FW_NORMAL: i32 = 400;
pub const FW_BOLD: i32 = 700;

pub fn rgb(r: u8, g: u8, b: u8) u32 {
    return @as(u32, r) | (@as(u32, g) << 8) | (@as(u32, b) << 16);
}

// ---- user32 ----
pub extern "user32" fn RegisterClassExW(*const WNDCLASSEXW) callconv(.winapi) u16;
pub extern "user32" fn CreateWindowExW(ex: u32, cls: [*:0]const u16, title: [*:0]const u16, style: u32, x: i32, y: i32, w: i32, h: i32, parent: HANDLE, menu: usize, inst: HANDLE, param: usize) callconv(.winapi) HANDLE;
pub extern "user32" fn DefWindowProcW(HANDLE, u32, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub extern "user32" fn GetMessageW(*MSG, HANDLE, u32, u32) callconv(.winapi) BOOL;
pub extern "user32" fn TranslateMessage(*const MSG) callconv(.winapi) BOOL;
pub extern "user32" fn DispatchMessageW(*const MSG) callconv(.winapi) LRESULT;
pub extern "user32" fn IsDialogMessageW(HANDLE, *MSG) callconv(.winapi) BOOL;
pub extern "user32" fn PostQuitMessage(i32) callconv(.winapi) void;
pub extern "user32" fn PostMessageW(HANDLE, u32, WPARAM, LPARAM) callconv(.winapi) BOOL;
pub extern "user32" fn SendMessageW(HANDLE, u32, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub extern "user32" fn ShowWindow(HANDLE, i32) callconv(.winapi) BOOL;
pub extern "user32" fn UpdateWindow(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn DestroyWindow(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn MessageBoxW(HANDLE, [*:0]const u16, [*:0]const u16, u32) callconv(.winapi) i32;
pub extern "user32" fn MessageBeep(u32) callconv(.winapi) BOOL;
pub extern "user32" fn LoadCursorW(HANDLE, usize) callconv(.winapi) HANDLE;
pub extern "user32" fn LoadIconW(HANDLE, usize) callconv(.winapi) HANDLE;
pub extern "user32" fn BeginPaint(HANDLE, *PAINTSTRUCT) callconv(.winapi) HANDLE;
pub extern "user32" fn EndPaint(HANDLE, *const PAINTSTRUCT) callconv(.winapi) BOOL;
pub extern "user32" fn InvalidateRect(HANDLE, ?*const RECT, BOOL) callconv(.winapi) BOOL;
pub extern "user32" fn FillRect(HANDLE, *const RECT, HANDLE) callconv(.winapi) i32;
pub extern "user32" fn DrawEdge(HANDLE, *RECT, u32, u32) callconv(.winapi) BOOL;
pub extern "user32" fn DrawTextW(HANDLE, [*]const u16, i32, *RECT, u32) callconv(.winapi) i32;
pub extern "user32" fn DrawFocusRect(HANDLE, *const RECT) callconv(.winapi) BOOL;
pub extern "user32" fn GetWindowTextW(HANDLE, [*]u16, i32) callconv(.winapi) i32;
pub extern "user32" fn SetWindowTextW(HANDLE, [*:0]const u16) callconv(.winapi) BOOL;
pub extern "user32" fn SetFocus(HANDLE) callconv(.winapi) HANDLE;
pub extern "user32" fn SetForegroundWindow(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn GetDC(HANDLE) callconv(.winapi) HANDLE;
pub extern "user32" fn ReleaseDC(HANDLE, HANDLE) callconv(.winapi) i32;
pub extern "user32" fn GetSystemMetrics(i32) callconv(.winapi) i32;
pub extern "user32" fn AdjustWindowRectEx(*RECT, u32, BOOL, u32) callconv(.winapi) BOOL;
pub extern "user32" fn SetCapture(HANDLE) callconv(.winapi) HANDLE;
pub extern "user32" fn ReleaseCapture() callconv(.winapi) BOOL;
pub extern "user32" fn SetProcessDPIAware() callconv(.winapi) BOOL;
pub extern "user32" fn GetFocus() callconv(.winapi) HANDLE;
pub extern "user32" fn GetDlgCtrlID(HANDLE) callconv(.winapi) i32;
pub extern "user32" fn OpenClipboard(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn EmptyClipboard() callconv(.winapi) BOOL;
pub extern "user32" fn SetClipboardData(u32, HANDLE) callconv(.winapi) HANDLE;
pub extern "user32" fn CloseClipboard() callconv(.winapi) BOOL;

// ---- gdi32 ----
pub extern "gdi32" fn CreateCompatibleDC(HANDLE) callconv(.winapi) HANDLE;
pub extern "gdi32" fn CreateCompatibleBitmap(HANDLE, i32, i32) callconv(.winapi) HANDLE;
pub extern "gdi32" fn BitBlt(HANDLE, i32, i32, i32, i32, HANDLE, i32, i32, u32) callconv(.winapi) BOOL;
pub extern "gdi32" fn StretchBlt(HANDLE, i32, i32, i32, i32, HANDLE, i32, i32, i32, i32, u32) callconv(.winapi) BOOL;
pub extern "gdi32" fn SetStretchBltMode(HANDLE, i32) callconv(.winapi) i32;
pub extern "gdi32" fn SetBrushOrgEx(HANDLE, i32, i32, ?*POINT) callconv(.winapi) BOOL;
pub extern "gdi32" fn DeleteDC(HANDLE) callconv(.winapi) BOOL;
pub extern "gdi32" fn DeleteObject(HANDLE) callconv(.winapi) BOOL;
pub extern "gdi32" fn SelectObject(HANDLE, HANDLE) callconv(.winapi) HANDLE;
pub extern "gdi32" fn GetStockObject(i32) callconv(.winapi) HANDLE;
pub extern "gdi32" fn CreateSolidBrush(u32) callconv(.winapi) HANDLE;
pub extern "gdi32" fn CreatePen(i32, i32, u32) callconv(.winapi) HANDLE;
pub extern "gdi32" fn MoveToEx(HANDLE, i32, i32, ?*POINT) callconv(.winapi) BOOL;
pub extern "gdi32" fn LineTo(HANDLE, i32, i32) callconv(.winapi) BOOL;
pub extern "gdi32" fn Rectangle(HANDLE, i32, i32, i32, i32) callconv(.winapi) BOOL;
pub extern "gdi32" fn RoundRect(HANDLE, i32, i32, i32, i32, i32, i32) callconv(.winapi) BOOL;
pub extern "gdi32" fn Ellipse(HANDLE, i32, i32, i32, i32) callconv(.winapi) BOOL;
pub extern "gdi32" fn SetBkMode(HANDLE, i32) callconv(.winapi) i32;
pub extern "gdi32" fn SetBkColor(HANDLE, u32) callconv(.winapi) u32;
pub extern "gdi32" fn SetTextColor(HANDLE, u32) callconv(.winapi) u32;
pub extern "gdi32" fn TextOutW(HANDLE, i32, i32, [*]const u16, i32) callconv(.winapi) BOOL;
pub extern "gdi32" fn CreateFontIndirectW(*const LOGFONTW) callconv(.winapi) HANDLE;
pub extern "gdi32" fn GetTextFaceW(HANDLE, i32, [*]u16) callconv(.winapi) i32;
pub extern "gdi32" fn GetDeviceCaps(HANDLE, i32) callconv(.winapi) i32;
pub extern "gdi32" fn GetDIBits(HANDLE, HANDLE, u32, u32, ?*anyopaque, *BITMAPINFO, u32) callconv(.winapi) i32;

// ---- msimg32 ----
pub extern "msimg32" fn AlphaBlend(HANDLE, i32, i32, i32, i32, HANDLE, i32, i32, i32, i32, u32) callconv(.winapi) BOOL;

// ---- kernel32 ----
pub extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) HANDLE;
pub extern "kernel32" fn GlobalAlloc(u32, usize) callconv(.winapi) HANDLE;
pub extern "kernel32" fn GlobalLock(HANDLE) callconv(.winapi) ?[*]u8;
pub extern "kernel32" fn GlobalUnlock(HANDLE) callconv(.winapi) BOOL;
pub extern "kernel32" fn GlobalFree(HANDLE) callconv(.winapi) HANDLE;
pub extern "kernel32" fn Sleep(u32) callconv(.winapi) void;
pub extern "kernel32" fn ExitProcess(u32) callconv(.winapi) noreturn;
pub extern "kernel32" fn LoadLibraryW([*:0]const u16) callconv(.winapi) HANDLE;
pub extern "kernel32" fn GetProcAddress(HANDLE, [*:0]const u8) callconv(.winapi) ?*const anyopaque;

// ---- comdlg32 / shell32 ----
pub extern "comdlg32" fn GetSaveFileNameW(*OPENFILENAMEW) callconv(.winapi) BOOL;
pub extern "shell32" fn SHGetFolderPathW(HANDLE, i32, HANDLE, u32, [*]u16) callconv(.winapi) i32;

// ---- gdiplus (XP から入っている) ----
pub extern "gdiplus" fn GdiplusStartup(*usize, *const GdiplusStartupInput, ?*anyopaque) callconv(.winapi) i32;
pub extern "gdiplus" fn GdiplusShutdown(usize) callconv(.winapi) void;
pub extern "gdiplus" fn GdipCreateBitmapFromHBITMAP(HANDLE, HANDLE, *usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSaveImageToFile(usize, [*:0]const u16, *const GUID, ?*const EncoderParameters) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDisposeImage(usize) callconv(.winapi) i32;

// ---- PDF ツール用に追加 ----
pub const WS_VSCROLL: u32 = 0x00200000;
pub const WS_EX_CLIENTEDGE: u32 = 0x00000200;
pub const BS_AUTOCHECKBOX: u32 = 0x3;
pub const ES_AUTOHSCROLL: u32 = 0x80;
pub const ES_PASSWORD: u32 = 0x20;
pub const SS_RIGHT: u32 = 0x2;
pub const SS_ENDELLIPSIS: u32 = 0x4000;
pub const LBS_NOINTEGRALHEIGHT: u32 = 0x100;
pub const BM_GETCHECK: u32 = 0xF0;
pub const BM_SETCHECK: u32 = 0xF1;
pub const LB_ADDSTRING: u32 = 0x180;
pub const LB_DELETESTRING: u32 = 0x182;
pub const LB_RESETCONTENT: u32 = 0x184;
pub const LB_GETCOUNT: u32 = 0x18B;
pub const LB_SETTOPINDEX: u32 = 0x197;
pub const EM_SETPASSWORDCHAR: u32 = 0xCC;
pub const WM_TIMER: u32 = 0x0113;
pub const WM_DROPFILES: u32 = 0x0233;
pub const MF_STRING: u32 = 0x0;
pub const MF_POPUP: u32 = 0x10;
pub const MF_SEPARATOR: u32 = 0x800;
pub const MB_YESNO: u32 = 0x4;
pub const MB_ICONQUESTION: u32 = 0x20;
pub const MB_DEFBUTTON2: u32 = 0x100;
pub const IDYES: i32 = 6;
pub const OFN_ALLOWMULTISELECT: u32 = 0x200;
pub const OFN_FILEMUSTEXIST: u32 = 0x1000;
pub const GENERIC_READ: u32 = 0x80000000;
pub const GENERIC_WRITE: u32 = 0x40000000;
pub const FILE_SHARE_READ: u32 = 1;
pub const OPEN_EXISTING: u32 = 3;
pub const CREATE_ALWAYS: u32 = 2;
pub const OPEN_ALWAYS: u32 = 4;
pub const FILE_APPEND_DATA: u32 = 4;
pub const INVALID_HANDLE: usize = ~@as(usize, 0);
pub const INVALID_FILE_ATTRIBUTES: u32 = 0xFFFFFFFF;
pub const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x10;
pub const MOVEFILE_REPLACE_EXISTING: u32 = 1;
pub const ERROR_ACCESS_DENIED: u32 = 5;
pub const ERROR_SHARING_VIOLATION: u32 = 32;
pub const CSIDL_PROFILE: i32 = 0x28;

pub const SYSTEMTIME = extern struct { wYear: u16 = 0, wMonth: u16 = 0, wDayOfWeek: u16 = 0, wDay: u16 = 0, wHour: u16 = 0, wMinute: u16 = 0, wSecond: u16 = 0, wMilliseconds: u16 = 0 };

pub extern "comdlg32" fn GetOpenFileNameW(*OPENFILENAMEW) callconv(.winapi) BOOL;
pub extern "user32" fn CreateMenu() callconv(.winapi) HANDLE;
pub extern "user32" fn CreatePopupMenu() callconv(.winapi) HANDLE;
pub extern "user32" fn AppendMenuW(HANDLE, u32, usize, ?[*:0]const u16) callconv(.winapi) BOOL;
pub extern "user32" fn SetMenu(HANDLE, HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn SetTimer(HANDLE, usize, u32, usize) callconv(.winapi) usize;
pub extern "user32" fn KillTimer(HANDLE, usize) callconv(.winapi) BOOL;
pub extern "user32" fn EnableWindow(HANDLE, BOOL) callconv(.winapi) BOOL;
pub extern "user32" fn GetWindowTextLengthW(HANDLE) callconv(.winapi) i32;
pub extern "shell32" fn DragAcceptFiles(HANDLE, BOOL) callconv(.winapi) void;
pub extern "shell32" fn DragQueryFileW(HANDLE, u32, ?[*]u16, u32) callconv(.winapi) u32;
pub extern "shell32" fn DragFinish(HANDLE) callconv(.winapi) void;
pub extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, usize, u32, u32, usize) callconv(.winapi) HANDLE;
pub extern "kernel32" fn ReadFile(HANDLE, [*]u8, u32, *u32, usize) callconv(.winapi) BOOL;
pub extern "kernel32" fn WriteFile(HANDLE, [*]const u8, u32, *u32, usize) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetFileSizeEx(HANDLE, *i64) callconv(.winapi) BOOL;
pub extern "kernel32" fn CloseHandle(HANDLE) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetFileAttributesW([*:0]const u16) callconv(.winapi) u32;
pub extern "kernel32" fn DeleteFileW([*:0]const u16) callconv(.winapi) BOOL;
pub extern "kernel32" fn MoveFileExW([*:0]const u16, [*:0]const u16, u32) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetLastError() callconv(.winapi) u32;
pub extern "kernel32" fn CreateThread(usize, usize, *const fn (?*anyopaque) callconv(.winapi) u32, ?*anyopaque, u32, ?*u32) callconv(.winapi) HANDLE;
pub extern "kernel32" fn GetModuleFileNameW(HANDLE, [*]u16, u32) callconv(.winapi) u32;
pub extern "kernel32" fn GetLocalTime(*SYSTEMTIME) callconv(.winapi) void;
pub extern "advapi32" fn SystemFunction036([*]u8, u32) callconv(.winapi) u8; // RtlGenRandom

// ---- 出欠ツール用に追加 ----
pub const WS_OVERLAPPEDWINDOW: u32 = 0x00CF0000;
pub const ES_READONLY: u32 = 0x800;
pub const CBS_DROPDOWNLIST: u32 = 0x3;
pub const CB_ADDSTRING: u32 = 0x143;
pub const CB_GETCURSEL: u32 = 0x147;
pub const CB_RESETCONTENT: u32 = 0x14B;
pub const CB_SETCURSEL: u32 = 0x14E;
pub const CB_SETDROPPEDWIDTH: u32 = 0x160;
pub const CB_GETDROPPEDSTATE: u32 = 0x157;
pub const EM_SETSEL: u32 = 0xB1;
pub const EM_LIMITTEXT: u32 = 0xC5;
pub const WM_SIZE: u32 = 0x5;
pub const WM_SETREDRAW: u32 = 0xB;
pub const WM_GETMINMAXINFO: u32 = 0x24;
pub const WM_NOTIFY: u32 = 0x4E;
pub const WM_CHAR: u32 = 0x102;
pub const EN_CHANGE: usize = 0x300;
pub const CBN_SELCHANGE: usize = 1;
pub const VK_RETURN: usize = 0x0D;
pub const VK_CONTROL: i32 = 0x11;
pub const VK_DELETE: usize = 0x2E;
pub const VK_F5: usize = 0x74;
pub const SW_SHOWNORMAL: i32 = 1;
pub const IDC_WAIT: usize = 32514;
pub const SWP_NOZORDER: u32 = 4;
pub const SWP_NOACTIVATE: u32 = 0x10;
pub const LVS_REPORT: u32 = 0x1;
pub const LVS_SHOWSELALWAYS: u32 = 0x8;
pub const LVS_OWNERDATA: u32 = 0x1000;
pub const LVM_DELETECOLUMN: u32 = 0x101C;
pub const LVM_GETNEXTITEM: u32 = 0x100C;
pub const LVM_ENSUREVISIBLE: u32 = 0x1013;
pub const LVM_REDRAWITEMS: u32 = 0x1015;
pub const LVM_SETITEMSTATE: u32 = 0x102B;
pub const LVM_SETITEMCOUNT: u32 = 0x102F;
pub const LVM_SETEXTENDEDLISTVIEWSTYLE: u32 = 0x1036;
pub const LVM_INSERTCOLUMNW: u32 = 0x1061;
pub const LVM_GETSTRINGWIDTHW: u32 = 0x1057;
pub const LVN_COLUMNCLICK: i32 = -108;
pub const LVN_GETDISPINFOW: i32 = -177;
pub const NM_CUSTOMDRAW: i32 = -12;

pub const NMHDR = extern struct { hwndFrom: HANDLE, idFrom: usize, code: i32 };
pub const LVCOLUMNW = extern struct { mask: u32 = 0, fmt: i32 = 0, cx: i32 = 0, pszText: ?[*:0]const u16 = null, cchTextMax: i32 = 0, iSubItem: i32 = 0, iImage: i32 = 0, iOrder: i32 = 0, cxMin: i32 = 0, cxDefault: i32 = 0, cxIdeal: i32 = 0 };
pub const LVITEMW = extern struct { mask: u32 = 0, iItem: i32 = 0, iSubItem: i32 = 0, state: u32 = 0, stateMask: u32 = 0, pszText: ?[*]u16 = null, cchTextMax: i32 = 0, iImage: i32 = 0, lParam: isize = 0, iIndent: i32 = 0, iGroupId: i32 = 0, cColumns: u32 = 0, puColumns: usize = 0, piColFmt: usize = 0, iGroup: i32 = 0 };
pub const NMLVDISPINFOW = extern struct { hdr: NMHDR, item: LVITEMW };
pub const NMLISTVIEW = extern struct { hdr: NMHDR, iItem: i32, iSubItem: i32, uNewState: u32, uOldState: u32, uChanged: u32, ptAction: POINT, lParam: isize };
pub const NMLVCUSTOMDRAW = extern struct { hdr: NMHDR, dwDrawStage: u32, hdc: HANDLE, rc: RECT, dwItemSpec: usize, uItemState: u32, lItemlParam: isize, clrText: u32, clrTextBk: u32 };
pub const MINMAXINFO = extern struct { ptReserved: POINT, ptMaxSize: POINT, ptMaxPosition: POINT, ptMinTrackSize: POINT, ptMaxTrackSize: POINT };
pub const FILEATTR = extern struct { attr: u32 = 0, ctime: u64 align(4) = 0, atime: u64 align(4) = 0, mtime: u64 align(4) = 0, sizeHigh: u32 = 0, sizeLow: u32 = 0 };

pub extern "comctl32" fn InitCommonControls() callconv(.winapi) void;
pub extern "user32" fn GetClientRect(HANDLE, *RECT) callconv(.winapi) BOOL;
pub extern "user32" fn GetWindowRect(HANDLE, *RECT) callconv(.winapi) BOOL;
pub extern "user32" fn SetWindowPos(HANDLE, HANDLE, i32, i32, i32, i32, u32) callconv(.winapi) BOOL;
pub extern "user32" fn GetKeyState(i32) callconv(.winapi) i16;
pub extern "user32" fn GetParent(HANDLE) callconv(.winapi) HANDLE;
pub extern "user32" fn SetCursor(HANDLE) callconv(.winapi) HANDLE;
pub extern "kernel32" fn GetFileAttributesExW([*:0]const u16, i32, *FILEATTR) callconv(.winapi) BOOL;
pub extern "kernel32" fn CopyFileW([*:0]const u16, [*:0]const u16, BOOL) callconv(.winapi) BOOL;
pub extern "kernel32" fn GetPrivateProfileStringW([*:0]const u16, [*:0]const u16, [*:0]const u16, [*]u16, u32, [*:0]const u16) callconv(.winapi) u32;
pub extern "kernel32" fn WritePrivateProfileStringW([*:0]const u16, [*:0]const u16, [*:0]const u16, [*:0]const u16) callconv(.winapi) BOOL;
pub extern "kernel32" fn MultiByteToWideChar(u32, u32, [*]const u8, i32, ?[*]u16, i32) callconv(.winapi) i32;
pub extern "kernel32" fn WideCharToMultiByte(u32, u32, [*]const u16, i32, ?[*]u8, i32, ?[*:0]const u8, ?*BOOL) callconv(.winapi) i32;
pub extern "kernel32" fn GetFullPathNameW([*:0]const u16, u32, [*]u16, usize) callconv(.winapi) u32;
pub extern "kernel32" fn GetACP() callconv(.winapi) u32;
pub extern "kernel32" fn GetCommandLineW() callconv(.winapi) [*:0]const u16;
pub extern "shell32" fn CommandLineToArgvW([*:0]const u16, *i32) callconv(.winapi) ?[*][*:0]const u16;

// ---- 道具箱用に追加 ----
pub const ES_MULTILINE: u32 = 0x4;
pub const ES_AUTOVSCROLL: u32 = 0x40;
pub const ES_WANTRETURN: u32 = 0x1000;
pub const ES_NUMBER: u32 = 0x2000;
pub const ES_RIGHT: u32 = 0x2;
pub const NM_CLICK: i32 = -2;
pub const NM_DBLCLK: i32 = -3;
pub const WM_CLIPBOARDUPDATE: u32 = 0x031D;
pub const WM_ACTIVATE: u32 = 0x6;
pub const CF_UNICODETEXT: u32 = 13;
pub const FA_REPARSE: u32 = 0x400;
pub const FA_HIDDEN: u32 = 0x2;
pub const FA_SYSTEM: u32 = 0x4;

pub const FIND_DATA = extern struct { attr: u32 = 0, ctime: u64 align(4) = 0, atime: u64 align(4) = 0, mtime: u64 align(4) = 0, sizeHigh: u32 = 0, sizeLow: u32 = 0, r0: u32 = 0, r1: u32 = 0, name: [260]u16 = @splat(0), alt: [14]u16 = @splat(0) };
pub const BROWSEINFO = extern struct { hwndOwner: HANDLE = 0, root: usize = 0, name: ?[*]u16 = null, title: ?[*:0]const u16 = null, flags: u32 = 0, lpfn: ?*const fn (HANDLE, u32, LPARAM, LPARAM) callconv(.winapi) i32 = null, lParam: LPARAM = 0, image: i32 = 0 };
pub const SHFILEOP = extern struct { hwnd: HANDLE = 0, func: u32, from: [*]const u16, to: ?[*]const u16 = null, flags: u16, aborted: BOOL = 0, map: usize = 0, title: ?[*:0]const u16 = null };
pub const RECTF = extern struct { x: f32, y: f32, w: f32, h: f32 };

pub extern "user32" fn GetWindowLongW(HANDLE, i32) callconv(.winapi) i32;
pub extern "user32" fn IsWindowEnabled(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn GetClassNameW(HANDLE, [*]u16, i32) callconv(.winapi) i32;
pub extern "kernel32" fn GetTempPathW(u32, [*]u16) callconv(.winapi) u32;
pub extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;
pub extern "gdiplus" fn GdipImageGetFrameCount(usize, *const GUID, *u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipImageSelectActiveFrame(usize, *const GUID, u32) callconv(.winapi) i32;
pub extern "user32" fn GetNextDlgTabItem(HANDLE, HANDLE, BOOL) callconv(.winapi) HANDLE;
pub extern "user32" fn LoadImageW(HANDLE, usize, u32, i32, i32, u32) callconv(.winapi) HANDLE;
pub extern "user32" fn DrawIconEx(HANDLE, i32, i32, HANDLE, i32, i32, u32, HANDLE, u32) callconv(.winapi) BOOL;
pub extern "user32" fn DestroyIcon(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn GetClipboardData(u32) callconv(.winapi) HANDLE;
pub extern "user32" fn IsClipboardFormatAvailable(u32) callconv(.winapi) BOOL;
pub extern "user32" fn RegisterClipboardFormatW([*:0]const u16) callconv(.winapi) u32;
pub extern "user32" fn AddClipboardFormatListener(HANDLE) callconv(.winapi) BOOL;
pub extern "user32" fn RemoveClipboardFormatListener(HANDLE) callconv(.winapi) BOOL;
pub extern "kernel32" fn FindFirstFileW([*:0]const u16, *FIND_DATA) callconv(.winapi) HANDLE;
pub extern "kernel32" fn FindNextFileW(HANDLE, *FIND_DATA) callconv(.winapi) BOOL;
pub extern "kernel32" fn FindClose(HANDLE) callconv(.winapi) BOOL;
pub extern "kernel32" fn SetFileAttributesW([*:0]const u16, u32) callconv(.winapi) BOOL;
pub extern "kernel32" fn CreateDirectoryW([*:0]const u16, usize) callconv(.winapi) BOOL;
pub extern "kernel32" fn FileTimeToLocalFileTime(*const u64, *u64) callconv(.winapi) BOOL;
pub extern "kernel32" fn FileTimeToSystemTime(*const u64, *SYSTEMTIME) callconv(.winapi) BOOL;
pub extern "kernel32" fn GlobalSize(HANDLE) callconv(.winapi) usize;
pub extern "shell32" fn SHBrowseForFolderW(*BROWSEINFO) callconv(.winapi) usize;
pub extern "shell32" fn SHGetPathFromIDListW(usize, [*]u16) callconv(.winapi) BOOL;
pub extern "shell32" fn SHFileOperationW(*SHFILEOP) callconv(.winapi) i32;
pub extern "shell32" fn ShellExecuteW(HANDLE, ?[*:0]const u16, [*:0]const u16, ?[*:0]const u16, ?[*:0]const u16, i32) callconv(.winapi) usize;
pub extern "ole32" fn CoTaskMemFree(usize) callconv(.winapi) void;
pub extern "ole32" fn CoInitialize(usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipLoadImageFromFile([*:0]const u16, *usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGetImageWidth(usize, *u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGetImageHeight(usize, *u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGetPropertyItemSize(usize, u32, *u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGetPropertyItem(usize, u32, u32, *anyopaque) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipImageRotateFlip(usize, u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateBitmapFromScan0(i32, i32, i32, u32, ?*anyopaque, *usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGetImageGraphicsContext(usize, *usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetInterpolationMode(usize, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetPixelOffsetMode(usize, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGraphicsClear(usize, u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateImageAttributes(*usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetImageAttributesWrapMode(usize, i32, u32, BOOL) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDisposeImageAttributes(usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDrawImageRectRectI(usize, usize, i32, i32, i32, i32, i32, i32, i32, i32, i32, usize, usize, usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeleteGraphics(usize) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipBitmapSetResolution(usize, f32, f32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipBitmapLockBits(usize, *const [4]i32, u32, i32, *BitmapData) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipBitmapUnlockBits(usize, *BitmapData) callconv(.winapi) i32;
pub const BitmapData = extern struct { w: u32 = 0, h: u32 = 0, stride: i32 = 0, fmt: i32 = 0, scan0: usize = 0, r: usize = 0 };

// 64bit Windows の構造体の大きさと合っているか、コンパイル時に確認する
comptime {
    const std = @import("std");
    std.debug.assert(@sizeOf(MSG) == 48);
    std.debug.assert(@sizeOf(FIND_DATA) == 592);
    std.debug.assert(@sizeOf(SHFILEOP) == 56);
    std.debug.assert(@sizeOf(BROWSEINFO) == 64);
    std.debug.assert(@sizeOf(NMHDR) == 24);
    std.debug.assert(@sizeOf(LVCOLUMNW) == 56);
    std.debug.assert(@sizeOf(LVITEMW) == 88);
    std.debug.assert(@offsetOf(NMLVCUSTOMDRAW, "clrText") == 80);
    std.debug.assert(@sizeOf(MINMAXINFO) == 40);
    std.debug.assert(@sizeOf(FILEATTR) == 36);
    std.debug.assert(@sizeOf(WNDCLASSEXW) == 80);
    std.debug.assert(@sizeOf(PAINTSTRUCT) == 72);
    std.debug.assert(@sizeOf(LOGFONTW) == 92);
    std.debug.assert(@sizeOf(DRAWITEMSTRUCT) == 64);
    std.debug.assert(@offsetOf(DRAWITEMSTRUCT, "hwndItem") == 24);
    std.debug.assert(@sizeOf(OPENFILENAMEW) == 152);
    std.debug.assert(@sizeOf(BITMAPINFOHEADER) == 40);
    std.debug.assert(@sizeOf(GdiplusStartupInput) == 24);
    std.debug.assert(@offsetOf(EncoderParameters, "Parameter") == 8);
    std.debug.assert(@sizeOf(EncoderParameter) == 32);
}
