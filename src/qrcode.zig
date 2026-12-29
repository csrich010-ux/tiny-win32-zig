// QR コードの中身を作る (ISO/IEC 18004)。文字は UTF-8 / 英数字 / 数字の3通りから小さくなるものを選ぶ。
const std = @import("std");

pub const Ecc = enum(u2) { l, m, q, h };

const EC_LEN = [4][41]u8{
    .{ 0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 },
    .{ 0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28 },
    .{ 0, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 },
    .{ 0, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30 },
};
const EC_BLK = [4][41]u8{
    .{ 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25 },
    .{ 0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49 },
    .{ 0, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68 },
    .{ 0, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81 },
};

pub const Qr = struct {
    n: usize = 0, // 一辺のマスの数
    ver: usize = 0,
    m: [177][177]bool = undefined, // true = 黒
    f: [177][177]bool = undefined, // 決まった模様の場所

    pub fn dark(q: *const Qr, x: usize, y: usize) bool {
        return q.m[y][x];
    }

    fn set(q: *Qr, x: usize, y: usize, v: bool) void {
        q.m[y][x] = v;
        q.f[y][x] = true;
    }

    /// 入りきらないときは null のまま false
    pub fn make(q: *Qr, a: std.mem.Allocator, text: []const u8, want: Ecc) !bool {
        const mode: u8 = blk: {
            var num = true;
            var an = true;
            for (text) |c| {
                if (c < '0' or c > '9') num = false;
                if (alnum(c) == null) an = false;
            }
            break :blk if (num) 1 else if (an) 2 else 4;
        };
        var ver: usize = 1;
        var cap: usize = 0;
        var need: usize = 0;
        while (true) : (ver += 1) {
            if (ver > 40) return false;
            cap = dataLen(ver, want) * 8;
            need = 4 + countBits(mode, ver) + switch (mode) {
                1 => text.len / 3 * 10 + ([_]usize{ 0, 4, 7 })[text.len % 3],
                2 => text.len / 2 * 11 + (text.len % 2) * 6,
                else => text.len * 8,
            };
            if (need <= cap) break;
        }
        // 同じ大きさのままで直す力を上げられるなら上げる
        var ecc = want;
        while (ecc != .h) {
            const up: Ecc = @fromBackingInt(@intCast(@backingInt(ecc) + 1));
            if (need > dataLen(ver, up) * 8) break;
            ecc = up;
        }
        cap = dataLen(ver, ecc) * 8;

        var b: std.ArrayList(u1) = .empty;
        try put(a, &b, mode, 4);
        try put(a, &b, @intCast(text.len), @intCast(countBits(mode, ver)));
        var i: usize = 0;
        switch (mode) {
            1 => while (i < text.len) : (i += 3) {
                const s = text[i..@min(i + 3, text.len)];
                try put(a, &b, try std.fmt.parseInt(u32, s, 10), @intCast(s.len * 3 + 1));
            },
            2 => while (i < text.len) : (i += 2) {
                if (i + 1 < text.len) try put(a, &b, alnum(text[i]).? * 45 + alnum(text[i + 1]).?, 11) else try put(a, &b, alnum(text[i]).?, 6);
            },
            else => for (text) |c| try put(a, &b, c, 8),
        }
        try put(a, &b, 0, @intCast(@min(4, cap - b.items.len)));
        try put(a, &b, 0, @intCast((8 - b.items.len % 8) % 8));
        var data = try a.alloc(u8, cap / 8);
        @memset(data, 0);
        for (b.items, 0..) |v, k| data[k / 8] |= @as(u8, v) << @intCast(7 - k % 8);
        var pad: u8 = 0xEC;
        for (data[b.items.len / 8 ..]) |*x| {
            x.* = pad;
            pad ^= 0xEC ^ 0x11;
        }

        q.ver = ver;
        q.n = ver * 4 + 17;
        for (&q.m) |*r| @memset(r, false);
        for (&q.f) |*r| @memset(r, false);
        q.pattern();
        q.place(try interleave(a, data, ver, ecc));
        // 8通りの模様を試して、いちばん読みやすいもの
        var best: u32 = 0;
        var low: usize = std.math.maxInt(usize);
        for (0..8) |k| {
            q.mask(@intCast(k));
            q.format(ecc, @intCast(k));
            const p = q.penalty();
            if (p < low) {
                low = p;
                best = @intCast(k);
            }
            q.mask(@intCast(k));
        }
        q.mask(best);
        q.format(ecc, best);
        return true;
    }

    fn pattern(q: *Qr) void {
        const n = q.n;
        for (0..n) |i| {
            q.set(6, i, i % 2 == 0);
            q.set(i, 6, i % 2 == 0);
        }
        for ([_][2]usize{ .{ 3, 3 }, .{ n - 4, 3 }, .{ 3, n - 4 } }) |c| {
            var dy: i32 = -4;
            while (dy <= 4) : (dy += 1) {
                var dx: i32 = -4;
                while (dx <= 4) : (dx += 1) {
                    const x = @as(i32, @intCast(c[0])) + dx;
                    const y = @as(i32, @intCast(c[1])) + dy;
                    if (x < 0 or y < 0 or x >= n or y >= n) continue;
                    const d = @max(@abs(dx), @abs(dy));
                    q.set(@intCast(x), @intCast(y), d != 2 and d != 4);
                }
            }
        }
        if (q.ver > 1) {
            var al: [7]usize = undefined;
            const cnt = q.ver / 7 + 2;
            const step = if (q.ver == 32) 26 else (q.ver * 4 + cnt * 2 + 1) / (cnt * 2 - 2) * 2;
            al[0] = 6;
            for (1..cnt) |i| al[cnt - i] = n - 7 - (i - 1) * step;
            for (al[0..cnt], 0..) |x, i| for (al[0..cnt], 0..) |y, j| {
                if ((i == 0 and j == 0) or (i == 0 and j == cnt - 1) or (i == cnt - 1 and j == 0)) continue;
                for (0..5) |dy| for (0..5) |dx| {
                    const d = @max(@abs(@as(i32, @intCast(dx)) - 2), @abs(@as(i32, @intCast(dy)) - 2));
                    q.set(x + dx - 2, y + dy - 2, d != 1);
                };
            };
        }
        q.format(.l, 0); // 場所だけ取っておく
        if (q.ver >= 7) {
            var r: u32 = @intCast(q.ver);
            for (0..12) |_| r = (r << 1) ^ ((r >> 11) * 0x1F25);
            const v = @as(u32, @intCast(q.ver)) << 12 | r;
            for (0..18) |i| {
                const on = (v >> @intCast(i)) & 1 != 0;
                q.set(n - 11 + i % 3, i / 3, on);
                q.set(i / 3, n - 11 + i % 3, on);
            }
        }
    }

    fn format(q: *Qr, ecc: Ecc, mk: u32) void {
        const n = q.n;
        const d = ([_]u32{ 1, 0, 3, 2 })[@backingInt(ecc)] << 3 | mk;
        var r = d;
        for (0..10) |_| r = (r << 1) ^ ((r >> 9) * 0x537);
        const v = (d << 10 | r) ^ 0x5412;
        const bit = struct {
            fn f(x: u32, i: usize) bool {
                return (x >> @intCast(i)) & 1 != 0;
            }
        }.f;
        for (0..6) |i| q.set(8, i, bit(v, i));
        q.set(8, 7, bit(v, 6));
        q.set(8, 8, bit(v, 7));
        q.set(7, 8, bit(v, 8));
        for (9..15) |i| q.set(14 - i, 8, bit(v, i));
        for (0..8) |i| q.set(n - 1 - i, 8, bit(v, i));
        for (8..15) |i| q.set(8, n - 15 + i, bit(v, i));
        q.set(8, n - 8, true);
    }

    fn place(q: *Qr, d: []const u8) void {
        var i: usize = 0;
        var right: i32 = @as(i32, @intCast(q.n)) - 1;
        while (right >= 1) : (right -= 2) {
            if (right == 6) right = 5;
            for (0..q.n) |v| for (0..2) |j| {
                const x: usize = @intCast(right - @as(i32, @intCast(j)));
                const y = if ((right + 1) & 2 == 0) q.n - 1 - v else v;
                if (!q.f[y][x] and i < d.len * 8) {
                    q.m[y][x] = (d[i / 8] >> @intCast(7 - i % 8)) & 1 != 0;
                    i += 1;
                }
            };
        }
    }

    fn mask(q: *Qr, k: u32) void {
        for (0..q.n) |y| for (0..q.n) |x| {
            if (q.f[y][x]) continue;
            if (switch (k) {
                0 => (x + y) % 2,
                1 => y % 2,
                2 => x % 3,
                3 => (x + y) % 3,
                4 => (x / 3 + y / 2) % 2,
                5 => x * y % 2 + x * y % 3,
                6 => (x * y % 2 + x * y % 3) % 2,
                else => ((x + y) % 2 + x * y % 3) % 2,
            } == 0) q.m[y][x] = !q.m[y][x];
        };
    }

    fn penalty(q: *const Qr) usize {
        const n = q.n;
        var p: usize = 0;
        var black: usize = 0;
        for (0..2) |dir| for (0..n) |i| {
            var run: usize = 0;
            var last = false;
            var h: u32 = 0;
            for (0..n) |j| {
                const c = if (dir == 0) q.m[i][j] else q.m[j][i];
                if (dir == 0 and c) black += 1;
                if (j > 0 and c == last) run += 1 else run = 1;
                if (run == 5) p += 3 else if (run > 5) p += 1;
                last = c;
                h = (h << 1 | @intFromBool(c)) & 0x7FF;
                if (j >= 10 and (h == 0x5D0 or h == 0x05D)) p += 40;
            }
        };
        for (0..n - 1) |y| for (0..n - 1) |x| {
            const c = q.m[y][x];
            if (c == q.m[y][x + 1] and c == q.m[y + 1][x] and c == q.m[y + 1][x + 1]) p += 3;
        };
        const pc = black * 100 / (n * n);
        return p + (if (pc > 50) pc - 50 else 50 - pc) / 5 * 10;
    }
};

fn alnum(c: u8) ?u32 {
    return if (std.mem.indexOfScalar(u8, "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:", c)) |i| @intCast(i) else null;
}
fn countBits(mode: u8, ver: usize) usize {
    const k: usize = if (ver < 10) 0 else if (ver < 27) 1 else 2;
    return switch (mode) {
        1 => ([_]usize{ 10, 12, 14 })[k],
        2 => ([_]usize{ 9, 11, 13 })[k],
        else => ([_]usize{ 8, 16, 16 })[k],
    };
}
fn put(a: std.mem.Allocator, b: *std.ArrayList(u1), v: u32, n: u6) !void {
    var i = n;
    while (i > 0) {
        i -= 1;
        try b.append(a, @truncate(v >> @intCast(i)));
    }
}
fn rawLen(ver: usize) usize {
    var r = (16 * ver + 128) * ver + 64;
    if (ver >= 2) {
        const al = ver / 7 + 2;
        r -= (25 * al - 10) * al - 55;
        if (ver >= 7) r -= 36;
    }
    return r / 8;
}
fn dataLen(ver: usize, e: Ecc) usize {
    const k = @backingInt(e);
    return rawLen(ver) - @as(usize, EC_LEN[k][ver]) * EC_BLK[k][ver];
}
fn mul(x: u8, y: u8) u8 {
    var z: u32 = 0;
    var i: u5 = 8;
    while (i > 0) {
        i -= 1;
        z = (z << 1) ^ ((z >> 7) * 0x11D);
        z ^= ((@as(u32, y) >> i) & 1) * x;
    }
    return @truncate(z);
}
fn interleave(a: std.mem.Allocator, d: []const u8, ver: usize, e: Ecc) ![]u8 {
    const k = @backingInt(e);
    const nb: usize = EC_BLK[k][ver];
    const el: usize = EC_LEN[k][ver];
    const raw = rawLen(ver);
    const short = nb - raw % nb;
    const sl = raw / nb;
    var gen: [30]u8 = @splat(0);
    gen[el - 1] = 1;
    var root: u8 = 1;
    for (0..el) |_| {
        for (0..el) |j| {
            gen[j] = mul(gen[j], root);
            if (j + 1 < el) gen[j] ^= gen[j + 1];
        }
        root = mul(root, 2);
    }
    const ec = try a.alloc([30]u8, nb);
    const st = try a.alloc(usize, nb + 1);
    st[0] = 0;
    for (0..nb) |i| {
        st[i + 1] = st[i] + sl - el + @intFromBool(i >= short);
        var r: [30]u8 = @splat(0);
        for (d[st[i]..st[i + 1]]) |c| {
            const f = c ^ r[0];
            std.mem.copyForwards(u8, r[0 .. el - 1], r[1..el]);
            r[el - 1] = 0;
            for (0..el) |j| r[j] ^= mul(gen[j], f);
        }
        ec[i] = r;
    }
    var o: std.ArrayList(u8) = .empty;
    for (0..sl - el + 1) |i| for (0..nb) |j| {
        if (st[j] + i < st[j + 1]) try o.append(a, d[st[j] + i]);
    };
    for (0..el) |i| for (0..nb) |j| try o.append(a, ec[j][i]);
    return o.items;
}
