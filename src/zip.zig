// xlsx の入れ物 (zip) の読み書き。
// 変えたファイルだけ圧縮し直して、他は圧縮されたままの中身をそのまま書き戻す。
const std = @import("std");
const inflateRaw = @import("inflate.zig").inflateRaw;
const Allocator = std.mem.Allocator;

pub const Entry = struct {
    name: []const u8,
    flags: u16,
    method: u16,
    time: u32,
    crc: u32,
    size: u32,
    attr: u32,
    raw: []const u8, // 圧縮されたまま
};

fn rd16(d: []const u8, p: usize) u16 {
    return std.mem.readInt(u16, d[p..][0..2], .little);
}
fn rd32(d: []const u8, p: usize) u32 {
    return std.mem.readInt(u32, d[p..][0..4], .little);
}

const crcTable: [256]u32 = blk: {
    @setEvalBranchQuota(10000);
    var t: [256]u32 = undefined;
    for (0..256) |i| {
        var c: u32 = i;
        for (0..8) |_| c = if (c & 1 != 0) 0xEDB88320 ^ (c >> 1) else c >> 1;
        t[i] = c;
    }
    break :blk t;
};

pub fn crc32(d: []const u8) u32 {
    var c: u32 = 0xFFFFFFFF;
    for (d) |b| c = crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    return ~c;
}

pub fn read(a: Allocator, d: []const u8) ![]Entry {
    if (d.len < 22) return error.BadFile;
    // 終わりの目印を後ろから探す
    var e = d.len - 22;
    const limit = d.len -| (65535 + 22);
    while (rd32(d, e) != 0x06054b50) {
        if (e <= limit or e == 0) return error.BadFile;
        e -= 1;
    }
    const count = rd16(d, e + 10);
    var p: usize = rd32(d, e + 16);
    if (count == 0xFFFF or p == 0xFFFFFFFF) return error.BadFile; // zip64 は対象外
    const out = try a.alloc(Entry, count);
    for (out) |*x| {
        if (p + 46 > d.len or rd32(d, p) != 0x02014b50) return error.BadFile;
        const csize: usize = rd32(d, p + 20);
        const nlen: usize = rd16(d, p + 28);
        const skip: usize = @as(usize, rd16(d, p + 30)) + rd16(d, p + 32);
        const local: usize = rd32(d, p + 42);
        if (p + 46 + nlen + skip > d.len or local + 30 > d.len or rd32(d, local) != 0x04034b50) return error.BadFile;
        const start = local + 30 + rd16(d, local + 26) + rd16(d, local + 28);
        if (start + csize > d.len) return error.BadFile;
        x.* = .{
            .name = d[p + 46 .. p + 46 + nlen],
            .flags = rd16(d, p + 8),
            .method = rd16(d, p + 10),
            .time = rd32(d, p + 12),
            .crc = rd32(d, p + 16),
            .size = rd32(d, p + 24),
            .attr = rd32(d, p + 38),
            .raw = d[start .. start + csize],
        };
        if (x.flags & 1 != 0) return error.BadFile; // 暗号化 zip
        p += 46 + nlen + skip;
    }
    return out;
}

pub fn extract(a: Allocator, e: Entry) ![]const u8 {
    const out: []const u8 = switch (e.method) {
        0 => e.raw,
        8 => inflateRaw(a, e.raw, e.size) catch |x| return if (x == error.OutOfMemory) x else error.BadFile,
        else => return error.BadFile,
    };
    if (crc32(out) != e.crc) return error.BadFile;
    return out;
}

pub fn make(a: Allocator, old: Entry, data: []const u8) !Entry {
    var e = old;
    e.crc = crc32(data);
    e.size = @intCast(data.len);
    e.raw = try deflate(a, data);
    e.method = 8;
    e.flags = old.flags & 0x0800;
    return e;
}

const Out = struct {
    a: Allocator,
    l: std.ArrayList(u8) = .empty,
    fn w16(o: *Out, v: usize) !void {
        try o.l.appendSlice(o.a, &.{ @truncate(v), @truncate(v >> 8) });
    }
    fn w32(o: *Out, v: usize) !void {
        try o.w16(v & 0xFFFF);
        try o.w16(v >> 16);
    }
    fn common(o: *Out, e: Entry) !void {
        try o.w16(e.flags & 0x0800); // 名前が UTF-8 の印だけ残す
        try o.w16(e.method);
        try o.w32(e.time);
        try o.w32(e.crc);
        try o.w32(e.raw.len);
        try o.w32(e.size);
        try o.w16(e.name.len);
    }
};

pub fn write(a: Allocator, entries: []const Entry) ![]u8 {
    var o = Out{ .a = a };
    var total: usize = 22;
    for (entries) |e| total += e.raw.len + 76 + e.name.len * 2;
    try o.l.ensureTotalCapacity(a, total);
    const offs = try a.alloc(usize, entries.len);
    for (entries, offs) |e, *off| {
        off.* = o.l.items.len;
        try o.w32(0x04034b50);
        try o.w16(20);
        try o.common(e);
        try o.w16(0);
        try o.l.appendSlice(a, e.name);
        try o.l.appendSlice(a, e.raw);
    }
    const cd = o.l.items.len;
    for (entries, offs) |e, off| {
        try o.w32(0x02014b50);
        try o.w16(20);
        try o.w16(20);
        try o.common(e);
        try o.w32(0); // 追加情報・コメントなし
        try o.w32(0);
        try o.w32(e.attr);
        try o.w32(off);
        try o.l.appendSlice(a, e.name);
    }
    const cdLen = o.l.items.len - cd;
    try o.w32(0x06054b50);
    try o.w32(0);
    try o.w16(entries.len);
    try o.w16(entries.len);
    try o.w32(cdLen);
    try o.w32(cd);
    try o.w16(0);
    return o.l.items;
}

// ---- 圧縮 (固定ハフマン + 簡単な一致検索) ----

const Bits = struct {
    a: Allocator,
    l: std.ArrayList(u8) = .empty,
    acc: u64 = 0,
    n: u6 = 0,
    fn put(b: *Bits, v: u32, len: u6) !void {
        b.acc |= @as(u64, v) << b.n;
        b.n += len;
        while (b.n >= 8) {
            try b.l.append(b.a, @truncate(b.acc));
            b.acc >>= 8;
            b.n -= 8;
        }
    }
    fn code(b: *Bits, v: u32, len: u6) !void { // ハフマン符号は上のビットから
        var r: u32 = 0;
        for (0..len) |i| r |= ((v >> @intCast(i)) & 1) << @intCast(len - 1 - i);
        try b.put(r, len);
    }
    fn sym(b: *Bits, s: u32) !void {
        if (s < 144) return b.code(0x30 + s, 8);
        if (s < 256) return b.code(0x190 + s - 144, 9);
        if (s < 280) return b.code(s - 256, 7);
        return b.code(0xC0 + s - 280, 8);
    }
};

const lenBase = [_]u16{ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
const lenExtra = [_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
const distBase = [_]u16{ 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };

fn find(base: []const u16, v: usize) usize {
    var i = base.len;
    while (i > 0) : (i -= 1) if (base[i - 1] <= v) return i - 1;
    return 0;
}

pub fn deflate(a: Allocator, d: []const u8) ![]u8 {
    var b = Bits{ .a = a };
    try b.l.ensureTotalCapacity(a, d.len / 4 + 64);
    const head = try a.alloc(u32, 1 << 15);
    defer a.free(head);
    @memset(head, 0);
    const prev = try a.alloc(u32, 1 << 15);
    defer a.free(prev);
    @memset(prev, 0);
    try b.put(1, 1);
    try b.put(1, 2);
    var i: usize = 0;
    while (i < d.len) {
        var best: usize = 0;
        var bestD: usize = 0;
        if (i + 4 <= d.len) {
            var c: usize = head[hash(d, i)];
            var tries: u32 = 0;
            while (c > 0 and tries < 24) : (tries += 1) {
                const q = c - 1;
                if (q >= i or i - q > 32000) break;
                const max = @min(258, d.len - i);
                var n: usize = 0;
                while (n < max and d[q + n] == d[i + n]) n += 1;
                if (n > best) {
                    best = n;
                    bestD = i - q;
                }
                const nx = prev[q & 0x7FFF];
                if (nx >= c) break;
                c = nx;
            }
        }
        var step: usize = 1;
        if (best >= 4) {
            const li = find(&lenBase, best);
            try b.sym(@intCast(257 + li));
            try b.put(@intCast(best - lenBase[li]), @intCast(lenExtra[li]));
            const di = find(&distBase, bestD);
            try b.code(@intCast(di), 5);
            try b.put(@intCast(bestD - distBase[di]), if (di < 4) 0 else @intCast(di / 2 - 1));
            step = best;
        } else try b.sym(d[i]);
        for (0..step) |_| {
            if (i + 4 <= d.len) {
                const h = hash(d, i);
                prev[i & 0x7FFF] = head[h];
                head[h] = @intCast(i + 1);
            }
            i += 1;
        }
    }
    try b.sym(256);
    if (b.n > 0) try b.put(0, 8 - b.n);
    return b.l.items;
}

fn hash(d: []const u8, i: usize) usize {
    return (rd32(d, i) *% 2654435761) >> 17;
}
