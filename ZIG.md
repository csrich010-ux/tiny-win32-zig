# Is Zig a good fit for small Windows tools?

[日本語](ZIG.ja.md)

Short answer: yes, if you care about small exes and can live with doing a lot yourself. For most in-house tools, Python or Go will get you there sooner.

## Same program, four languages

To compare sizes fairly, `compare/` has one tiny program written four times. It opens a window with one button. Pressing it writes the names and sizes of the files in the folder to a CSV and tells you how many there were.

| | exe size | source lines | time until the window appears |
|---|---|---|---|
| Zig 0.17, ReleaseSmall | 57 KB | 77 | 0.1 s |
| Rust 1.97, size-optimised | 254 KB | 61 | 0.1 s |
| Zig 0.17, ReleaseSafe | 556 KB | 77 | 0.1 s |
| Go 1.24, `-s -w` | 1.7 MB | 104 | 0.1 s |
| Python 3.13 + PyInstaller | 10.3 MB | 17 | 2 s |

Startup was measured under Wine, so read it as "instant" versus "you notice it". Python is slow here because a one-file PyInstaller exe unpacks itself to a temp folder every time it starts.

The Zig, Go and Rust versions call Win32 directly. The Python one uses tkinter. Rust could go lower without its standard library, but then you are writing something closer to C.

The gap grows in real programs. Attendance Sheet is 218 KB here. An earlier Python version of the same idea, which pulled in pandas, was 85 MB. PDF Locker is 181 KB, and an earlier Go version was 11.5 MB, nearly all of it a PDF library. That second one is not a language comparison so much as a comparison between using a full library and writing only the part you need.

## What worked well

- The output is one small file that you can attach to an e-mail.
- Cross-compiling just works. The Windows exes, icons and version info are all built on Linux with one 100-odd-line `build.zig`.
- Calling Win32 is easy. You write the function's signature and call it. There is no binding generator and no wrapper.
- Compile-time code is useful for real things. The English and Japanese versions come from the same source, and the build stops if a translation is missing.

## What hurt

**The language keeps moving.** Code from a couple of versions ago often won't compile. In 0.17 even the array repeat operator `**` is gone, and standard library modules shift around between releases. Search results and tutorials are frequently out of date. This project is pinned to 0.17 and will need work for the next version.

**There is no GUI toolkit to lean on.** Buttons, resizing, lists, dialogs and high-DPI scaling all had to be built from raw Win32. That part is only written once, but it is over a thousand lines before the first tool does anything.

**Few libraries.** Reading xlsx, writing PDFs and making QR codes were all written from scratch. That is why the files are small. It also means this code has seen far fewer strange files than openpyxl or pdfcpu have.

**Memory is your job.** One bug here crashed the attendance tool right after saving: an allocator lived in a function's local variable and was still used after the function returned. Rust would have refused to compile that, and in Go or Python it can't happen. A Zig debug build pointed straight at the line, but you have to run into it first.

**The smallest build has no seat belts.** ReleaseSmall drops the overflow and bounds checks that ReleaseSafe keeps. That is most of the difference between 57 KB and 556 KB. The downloads here are ReleaseSmall, so a bug would misbehave instead of stopping with a message.

## Which one to pick

- Python, if the tool is for you or a few colleagues, or needs Excel and data libraries. Nobody minds 10 MB.
- Go, if several people will maintain it. It is boring in a good way, and the standard library covers most office work.
- Rust, if it handles untrusted files or has to be right. At 254 KB, size is hardly an argument against it.
- Zig, if you want the smallest exe, you talk to the OS directly, and you don't mind maintaining it as the language changes.

Zig suits this project because the tools are small, mostly talk to Windows, and are meant to be passed around as single files. For anything that parses files from strangers, Rust is the safer choice.

## Still to do

- Test on more real Windows 10 and 11 machines, and with files saved by many versions of Excel
- Fuzz the xlsx and PDF readers
- Code signing, so the SmartScreen warning goes away
- Try shipping ReleaseSafe with a smaller panic handler
- Better screen reader support, since the buttons are drawn by hand
- Keep PDF bookmarks and form fields when merging
- ARM64 build
- Follow Zig until 1.0
