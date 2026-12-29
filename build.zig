const std = @import("std");

const Tool = struct { src: []const u8, ja: []const u8, en: []const u8 };

const tools = [_]Tool{
    .{ .src = "rename", .ja = "ファイル名一括変更", .en = "Bulk Renamer" },
    .{ .src = "filelist", .ja = "ファイル一覧作成", .en = "File Lister" },
    .{ .src = "dup", .ja = "重複ファイル探し", .en = "Duplicate Finder" },
    .{ .src = "backup", .ja = "かんたんバックアップ", .en = "Simple Backup" },
    .{ .src = "replace", .ja = "文字まとめて置き換え", .en = "Bulk Text Replace" },
    .{ .src = "merge", .ja = "Excel・CSVまとめ", .en = "Sheet Merger" },
    .{ .src = "attendance", .ja = "出欠管理ツール", .en = "Attendance Sheet" },
    .{ .src = "timecard", .ja = "かんたんタイムカード", .en = "Time Card" },
    .{ .src = "date", .ja = "日付計算", .en = "Date Calculator" },
    .{ .src = "snippet", .ja = "定型文とコピー履歴", .en = "Snippets and Clipboard" },
    .{ .src = "pdftool", .ja = "PDF結合・分割ツール", .en = "PDF Merge and Split" },
    .{ .src = "pdflock", .ja = "PDF暗号化ツール", .en = "PDF Locker" },
    .{ .src = "img2pdf", .ja = "画像をPDFに", .en = "Images to PDF" },
    .{ .src = "imgsize", .ja = "画像まとめて縮小", .en = "Image Shrinker" },
    .{ .src = "capture", .ja = "画面キャプチャツール", .en = "Screen Capture" },
    .{ .src = "qr", .ja = "QRコード作成", .en = "QR Code Maker" },
};

// zig build             全部作る (zig-out/ja と zig-out/en)
// zig build -Dtool=qr   1つだけ作る
// zig build -Darm64     ARM64 版 (Snapdragon の Surface など)
// zig build test        計算部分のテスト
pub fn build(b: *std.Build) void {
    const only = b.option([]const u8, "tool", "Build a single tool, e.g. qr");
    const arm64 = b.option(bool, "arm64", "Build for Windows on ARM64 instead of x64") orelse false;
    const target = b.resolveTargetQuery(.{ .cpu_arch = if (arm64) .aarch64 else .x86_64, .os_tag = .windows, .abi = .gnu });

    for ([_]bool{ false, true }) |english| {
        const opt = b.addOptions();
        opt.addOption(bool, "english", english);
        for (tools) |t| {
            if (only) |o| if (!std.mem.eql(u8, o, t.src)) continue;
            const name = if (english) t.en else t.ja;
            const m = b.createModule(.{
                .root_source_file = b.path(b.fmt("src/{s}.zig", .{t.src})),
                .target = target,
                .optimize = .ReleaseSmall,
                .strip = true,
            });
            m.addOptions("options", opt);
            const wf = b.addWriteFiles();
            _ = wf.addCopyFile(b.path(b.fmt("res/{s}.ico", .{t.src})), "app.ico");
            m.addWin32ResourceFile(.{ .file = wf.add("app.rc", rc(b, name, english)) });
            const exe = b.addExecutable(.{ .name = t.src, .root_module = m });
            exe.subsystem = .windows;
            const put = b.addInstallFile(exe.getEmittedBin(), b.fmt("{s}/{s}.exe", .{ if (english) "en" else "ja", name }));
            b.getInstallStep().dependOn(&put.step);
        }
    }

    const step = b.step("test", "Run the tests");
    const opt = b.addOptions();
    opt.addOption(bool, "english", false);
    for ([_][2][]const u8{ .{ "cal", "test/cal.zig" }, .{ "book", "test/book.zig" } }) |x| {
        const lib = b.createModule(.{ .root_source_file = b.path(b.fmt("src/{s}.zig", .{x[0]})) });
        lib.addOptions("options", opt);
        const m = b.createModule(.{ .root_source_file = b.path(x[1]), .target = b.graph.host });
        m.addImport(x[0], lib);
        step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = m })).step);
    }
}

fn rc(b: *std.Build, name: []const u8, english: bool) []const u8 {
    return b.fmt(
        \\#pragma code_page(65001)
        \\1 ICON "app.ico"
        \\1 VERSIONINFO
        \\FILEVERSION 1,0,1,0
        \\PRODUCTVERSION 1,0,1,0
        \\FILEOS 0x40004
        \\FILETYPE 0x1
        \\BEGIN
        \\  BLOCK "StringFileInfo"
        \\  BEGIN
        \\    BLOCK "{0s}04B0"
        \\    BEGIN
        \\      VALUE "FileDescription", "{1s}"
        \\      VALUE "FileVersion", "1.0.1"
        \\      VALUE "OriginalFilename", "{1s}.exe"
        \\      VALUE "ProductName", "{1s}"
        \\      VALUE "ProductVersion", "1.0.1"
        \\    END
        \\  END
        \\  BLOCK "VarFileInfo"
        \\  BEGIN
        \\    VALUE "Translation", 0x{0s}, 1200
        \\  END
        \\END
        \\
    , .{ if (english) "0409" else "0411", name });
}
