// deflate の展開だけを手で書いたもの。xlsx (中身は zip) と PDF を読むのに使う。
const std = @import("std");

pub const Error = error{ BadData, OutOfMemory };

const Huff = struct {
    counts: [16]u16 = @splat(0),
    symbols: [288]u16 = @splat(0),

    fn build(self: *Huff, lengths: []const u8) void {
        self.counts = @splat(0);
        for (lengths) |l| self.counts[l] += 1;
        self.counts[0] = 0;
        var offs: [16]u16 = undefined;
        offs[1] = 0;
        var i: usize = 1;
        while (i < 15) : (i += 1) offs[i + 1] = offs[i] + self.counts[i];
        for (lengths, 0..) |l, sym| {
            if (l != 0) {
                self.symbols[offs[l]] = @intCast(sym);
                offs[l] += 1;
            }
        }
    }
};

const State = struct {
    src: []const u8,
    pos: usize = 0,
    bit: u32 = 0,
    nbits: u5 = 0,
    out: std.ArrayList(u8) = .empty,
    a: std.mem.Allocator,

    fn getBit(self: *State) Error!u32 {
        if (self.nbits == 0) {
            if (self.pos >= self.src.len) return error.BadData;
            self.bit = self.src[self.pos];
            self.pos += 1;
            self.nbits = 8;
        }
        const b = self.bit & 1;
        self.bit >>= 1;
        self.nbits -= 1;
        return b;
    }

    fn bits(self: *State, n: u32) Error!u32 {
        var v: u32 = 0;
        var i: u5 = 0;
        while (i < n) : (i += 1) v |= (try self.getBit()) << i;
        return v;
    }

    fn decode(self: *State, h: *const Huff) Error!u32 {
        var code: i32 = 0;
        var first: i32 = 0;
        var index: i32 = 0;
        var len: usize = 1;
        while (len < 16) : (len += 1) {
            code |= @intCast(try self.getBit());
            const count: i32 = h.counts[len];
            if (code - count < first) return h.symbols[@intCast(index + (code - first))];
            index += count;
            first += count;
            first <<= 1;
            code <<= 1;
        }
        return error.BadData;
    }
};

const len_base = [_]u16{ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
const len_extra = [_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
const dist_base = [_]u16{ 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };
const dist_extra = [_]u8{ 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };

fn block(st: *State, lit: *const Huff, dist: *const Huff) Error!void {
    while (true) {
        const sym = try st.decode(lit);
        if (sym < 256) {
            try st.out.append(st.a, @intCast(sym));
        } else if (sym == 256) {
            return;
        } else {
            const li = sym - 257;
            if (li >= 29) return error.BadData;
            const len = len_base[li] + try st.bits(len_extra[li]);
            const di = try st.decode(dist);
            if (di >= 30) return error.BadData;
            const d = dist_base[di] + try st.bits(dist_extra[di]);
            if (d > st.out.items.len) return error.BadData;
            var k: usize = 0;
            while (k < len) : (k += 1) {
                const c = st.out.items[st.out.items.len - d];
                try st.out.append(st.a, c);
            }
        }
    }
}

fn fixedTrees(lit: *Huff, dist: *Huff) void {
    var l: [288]u8 = undefined;
    for (&l, 0..) |*x, i| x.* = if (i < 144) 8 else if (i < 256) 9 else if (i < 280) 7 else 8;
    lit.build(&l);
    var d: [30]u8 = @splat(5);
    dist.build(&d);
}

fn dynamicTrees(st: *State, lit: *Huff, dist: *Huff) Error!void {
    const order = [_]u8{ 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };
    const hlit = try st.bits(5) + 257;
    const hdist = try st.bits(5) + 1;
    const hclen = try st.bits(4) + 4;
    var cl: [19]u8 = @splat(0);
    var i: usize = 0;
    while (i < hclen) : (i += 1) cl[order[i]] = @intCast(try st.bits(3));
    var clh = Huff{};
    clh.build(&cl);
    var lens: [320]u8 = @splat(0);
    var n: usize = 0;
    while (n < hlit + hdist) {
        const sym = try st.decode(&clh);
        if (sym < 16) {
            lens[n] = @intCast(sym);
            n += 1;
        } else {
            var rep: u32 = 0;
            var val: u8 = 0;
            if (sym == 16) {
                if (n == 0) return error.BadData;
                val = lens[n - 1];
                rep = 3 + try st.bits(2);
            } else if (sym == 17) {
                rep = 3 + try st.bits(3);
            } else {
                rep = 11 + try st.bits(7);
            }
            if (n + rep > hlit + hdist) return error.BadData;
            while (rep > 0) : (rep -= 1) {
                lens[n] = val;
                n += 1;
            }
        }
    }
    lit.build(lens[0..hlit]);
    dist.build(lens[hlit .. hlit + hdist]);
}

/// zip の中身 (ヘッダなしの deflate) を展開する。size は zip に書いてある展開後の大きさ。
pub fn inflateRaw(a: std.mem.Allocator, data: []const u8, size: usize) Error![]u8 {
    var st = State{ .src = data, .a = a };
    try st.out.ensureTotalCapacity(a, @min(size, data.len * 1100 + 64));
    while (true) {
        const last = try st.getBit();
        switch (try st.bits(2)) {
            0 => {
                st.nbits = 0;
                if (st.pos + 4 > st.src.len) return error.BadData;
                const len = @as(usize, st.src[st.pos]) | (@as(usize, st.src[st.pos + 1]) << 8);
                st.pos += 4;
                if (st.pos + len > st.src.len) return error.BadData;
                try st.out.appendSlice(a, st.src[st.pos .. st.pos + len]);
                st.pos += len;
            },
            1 => {
                var lit = Huff{};
                var dist = Huff{};
                fixedTrees(&lit, &dist);
                try block(&st, &lit, &dist);
            },
            2 => {
                var lit = Huff{};
                var dist = Huff{};
                try dynamicTrees(&st, &lit, &dist);
                try block(&st, &lit, &dist);
            },
            else => return error.BadData,
        }
        if (last == 1) break;
    }
    if (st.out.items.len != size) return error.BadData;
    return st.out.items;
}

/// zlib 形式 (先頭2バイトのヘッダ付き) を展開する。ヘッダが無くても生の deflate として試す。
pub fn inflate(a: std.mem.Allocator, data: []const u8) Error![]u8 {
    var start: usize = 0;
    if (data.len >= 2 and (data[0] & 0x0F) == 8 and ((@as(u16, data[0]) << 8) | data[1]) % 31 == 0) start = 2;
    var st = State{ .src = data[start..], .a = a };
    try st.out.ensureTotalCapacity(a, data.len * 4 + 64);
    while (true) {
        const last = st.getBit() catch break;
        const typ = try st.bits(2);
        switch (typ) {
            0 => {
                st.nbits = 0;
                if (st.pos + 4 > st.src.len) return error.BadData;
                const len = @as(usize, st.src[st.pos]) | (@as(usize, st.src[st.pos + 1]) << 8);
                st.pos += 4;
                if (st.pos + len > st.src.len) return error.BadData;
                try st.out.appendSlice(a, st.src[st.pos .. st.pos + len]);
                st.pos += len;
            },
            1 => {
                var lit = Huff{};
                var dist = Huff{};
                fixedTrees(&lit, &dist);
                try block(&st, &lit, &dist);
            },
            2 => {
                var lit = Huff{};
                var dist = Huff{};
                try dynamicTrees(&st, &lit, &dist);
                try block(&st, &lit, &dist);
            },
            else => return error.BadData,
        }
        if (last == 1) break;
    }
    return st.out.items;
}
