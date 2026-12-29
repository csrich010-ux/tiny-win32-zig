#![windows_subsystem = "windows"]
use std::{fs, io};

type H = usize;
#[repr(C)]
struct WndClass { style: u32, proc: extern "system" fn(H, u32, usize, isize) -> isize, cls: i32, wnd: i32, inst: H, icon: H, cursor: H, brush: H, menu: usize, name: *const u16 }
#[repr(C)]
#[derive(Default)]
struct Msg { h: H, m: u32, w: usize, l: isize, t: u32, x: i32, y: i32, p: u32 }

#[link(name = "user32")]
extern "system" {
    fn RegisterClassW(c: *const WndClass) -> u16;
    fn CreateWindowExW(ex: u32, c: *const u16, t: *const u16, s: u32, x: i32, y: i32, w: i32, h: i32, p: H, m: usize, i: H, l: usize) -> H;
    fn DefWindowProcW(h: H, m: u32, w: usize, l: isize) -> isize;
    fn GetMessageW(m: *mut Msg, h: H, a: u32, b: u32) -> i32;
    fn DispatchMessageW(m: *const Msg) -> isize;
    fn PostQuitMessage(c: i32);
    fn MessageBoxW(h: H, t: *const u16, c: *const u16, f: u32) -> i32;
}

fn s(t: &str) -> Vec<u16> { t.encode_utf16().chain(Some(0)).collect() }

fn save() -> io::Result<usize> {
    let mut out = String::from("\u{feff}name,size\r\n");
    let mut n = 0;
    for e in fs::read_dir(".")? {
        let e = e?;
        let m = e.metadata()?;
        if m.is_dir() { continue; }
        let name = e.file_name().to_string_lossy().into_owned();
        if name.contains(',') { out += &format!("\"{}\",{}\r\n", name, m.len()) } else { out += &format!("{},{}\r\n", name, m.len()) }
        n += 1;
    }
    fs::write("list.csv", out)?;
    Ok(n)
}

extern "system" fn proc(h: H, m: u32, w: usize, l: isize) -> isize {
    unsafe {
        match m {
            0x111 => { match save() {
                Ok(n) => MessageBoxW(h, s(&format!("{n} files")).as_ptr(), s("List files").as_ptr(), 0x40),
                Err(e) => MessageBoxW(h, s(&e.to_string()).as_ptr(), s("List files").as_ptr(), 0x10),
            }; 0 }
            0x2 => { PostQuitMessage(0); 0 }
            _ => DefWindowProcW(h, m, w, l),
        }
    }
}

fn main() {
    let name = s("w");
    unsafe {
        RegisterClassW(&WndClass { style: 0, proc, cls: 0, wnd: 0, inst: 0, icon: 0, cursor: 0, brush: 16, menu: 0, name: name.as_ptr() });
        let h = CreateWindowExW(0, name.as_ptr(), s("List files").as_ptr(), 0x10CA0000, 200, 200, 256, 139, 0, 0, 0, 0);
        CreateWindowExW(0, s("BUTTON").as_ptr(), s("Save list.csv").as_ptr(), 0x50000000, 60, 30, 120, 32, h, 1, 0, 0);
        let mut m = Msg::default();
        while GetMessageW(&mut m, 0, 0, 0) > 0 { DispatchMessageW(&m); }
    }
}
