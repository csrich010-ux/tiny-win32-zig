# tiny-win32-zig

[日本語](README.ja.md)

![QR Code Maker](docs/demo.gif)

Sixteen native Windows apps in pure Zig and raw Win32. 2.2 MB for all of them, 73 to 218 KB each. No libc, no GUI toolkit, no third-party packages, not even a bindings library.

They are real tools for office chores (Excel files, PDFs, renaming, QR codes, screenshots), and they look like Windows XP freeware on purpose.

To build it yourself (Zig 0.17.1, also works from Linux or macOS):

```
git clone https://github.com/csrich010-ux/tiny-win32-zig
cd tiny-win32-zig
zig build
```

The exes end up in zig-out/en and zig-out/ja. If you only want to use them, the zips below are enough.

![screenshots](docs/screenshots-en.png)

## Download

| | x64 | ARM64 |
|---|---|---|
| English | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-en-x64.zip) | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-en-arm64.zip) |
| Japanese | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-ja-x64.zip) | [zip](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest/download/tiny-win32-zig-ja-arm64.zip) |

Most PCs are x64. ARM64 is for Snapdragon machines, such as the newer Surface Pro. Unzip it and run whichever one you need.

Changes are listed on the [releases page](https://github.com/csrich010-ux/tiny-win32-zig/releases/latest).

The programs are not code-signed, so Windows may show a "Windows protected your PC" screen the first time. Click "More info", then "Run anyway".

Windows 10 / 11, 64-bit.

## What's in it

Files

- Bulk Renamer: replace text, add dates and numbers, with undo
- File Lister: turn a folder into an Excel or CSV list
- Duplicate Finder: find identical files and send the extras to the Recycle Bin
- Simple Backup: copy only what changed and keep the overwritten versions
- Bulk Text Replace: fix the same words in many text files

Tables and records

- Sheet Merger: combine Excel and CSV files, matching columns by heading
- Attendance Sheet: open your own roster, search, mark people present
- Time Card: clock in and out, hours are added up
- Date Calculator: Japanese eras, business days, ages
- Snippets and Clipboard: stock phrases and a copy history

PDF and images

- PDF Merge and Split
- PDF Locker: put a password on a PDF (AES 128-bit)
- Images to PDF
- Image Shrinker
- Screen Capture
- QR Code Maker

Nothing connects to the internet. Settings go into an ini file next to the exe, so deleting the folder removes everything.

## How it's built

About 12,000 lines of Zig on top of the DLLs Windows already ships. If you are looking for examples of something specific:

- `src/win32.zig`: the Win32 declarations, written by hand, only the ones in use
- `src/app.zig`, `src/ui.zig`: window, layout, virtual lists, worker threads, DPI, owner-drawn buttons
- `src/pdf.zig`: PDF parser and writer with AES encryption
- `src/book.zig`, `src/zip.zig`, `src/inflate.zig`: edits xlsx files in place, with its own zip and DEFLATE
- `src/qrcode.zig`: QR encoder
- `src/lang.zig`: translation at compile time. Each string is looked up with `@hasDecl` and `@field`, so the other language is never in the exe and a missing translation is a compile error
- `build.zig`: cross-compiles 32 exes with icons and version info from any OS

Cryptographic primitives (AES, MD5, SHA-256) come from Zig's standard library.

[ZIG.md](ZIG.md) has the same small program built in Zig, Rust, Go and Python (57 KB, 254 KB, 1.7 MB, 10.3 MB), and what was painful about using Zig for this.

## Known limits

- Old `.xls` files, password-protected workbooks and iPhone HEIC photos can't be opened.
- Merging or splitting a PDF drops bookmarks and form fields.
- Public holidays in Date Calculator are Japanese ones.
- Most of the testing so far was under Wine. CI starts every program on Windows (x64 and ARM64), but it has not been used on a wide range of real machines. If something looks wrong, please open an issue. Try the renaming, replacing and deleting tools on a copy first.

## Building

Needs Zig 0.17. No other dependencies. It cross-compiles from Linux or macOS too.

```
zig build              # everything, into zig-out/en and zig-out/ja
zig build -Dtool=qr    # just one
zig build -Darm64      # for Windows on ARM64
zig build test
```

The strings in the source are Japanese; `src/en.zig` holds the English ones.

## License

[MIT](LICENSE)
