// 小さな PDF エンジン。
// 読む: xref 表 / xref ストリーム / 圧縮オブジェクト(ObjStm) / 壊れた xref の再構築
// 書く: 必要なオブジェクトだけ拾って番号を振り直し、普通の xref 表で書き出す
// できること: ページの取り出し・結合・ページの箱(MediaBox)の差し替え・AES 128bit 暗号化
const std = @import("std");
const inflate = @import("inflate.zig").inflate;

const Allocator = std.mem.Allocator;

pub const Ref = struct { num: u32, gen: u16 = 0 };

pub const Obj = union(enum) {
    null_,
    boolean: bool,
    int: i64,
    real: f64,
    string: []const u8,
    name: []const u8,
    array: []Obj,
    dict: *Dict,
    ref: Ref,
    stream: *Stream,

    pub fn asNum(self: Obj) ?f64 {
        return switch (self) {
            .int => |v| @floatFromInt(v),
            .real => |v| v,
            else => null,
        };
    }
    pub fn isName(self: Obj, n: []const u8) bool {
        return self == .name and std.mem.eql(u8, self.name, n);
    }
};

pub const Dict = struct {
    keys: std.ArrayList([]const u8) = .empty,
    vals: std.ArrayList(Obj) = .empty,

    pub fn get(self: *const Dict, k: []const u8) ?Obj {
        for (self.keys.items, 0..) |key, i| {
            if (std.mem.eql(u8, key, k)) return self.vals.items[i];
        }
        return null;
    }
    pub fn put(self: *Dict, a: Allocator, k: []const u8, v: Obj) !void {
        for (self.keys.items, 0..) |key, i| {
            if (std.mem.eql(u8, key, k)) {
                self.vals.items[i] = v;
                return;
            }
        }
        try self.keys.append(a, k);
        try self.vals.append(a, v);
    }
    pub fn remove(self: *Dict, k: []const u8) void {
        for (self.keys.items, 0..) |key, i| {
            if (std.mem.eql(u8, key, k)) {
                _ = self.keys.orderedRemove(i);
                _ = self.vals.orderedRemove(i);
                return;
            }
        }
    }
};

pub const Stream = struct {
    dict: *Dict,
    data: []const u8, // フィルタがかかったまま (生のバイト)
};

pub const Error = error{ BadPdf, Encrypted, NoPages, OutOfMemory };

// =====================================================================
//  字句解析
// =====================================================================

fn isWs(c: u8) bool {
    return c == 0 or c == 9 or c == 10 or c == 12 or c == 13 or c == 32;
}
fn isDelim(c: u8) bool {
    return switch (c) {
        '(', ')', '<', '>', '[', ']', '{', '}', '/', '%' => true,
        else => false,
    };
}
fn isRegular(c: u8) bool {
    return !isWs(c) and !isDelim(c);
}
fn hexVal(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

const Parser = struct {
    d: []const u8,
    pos: usize,
    a: Allocator,
    doc: ?*Doc = null,
    depth: u32 = 0,

    fn skipWs(p: *Parser) void {
        while (p.pos < p.d.len) {
            const c = p.d[p.pos];
            if (isWs(c)) {
                p.pos += 1;
            } else if (c == '%') {
                while (p.pos < p.d.len and p.d[p.pos] != '\n' and p.d[p.pos] != '\r') p.pos += 1;
            } else break;
        }
    }

    fn peekKeyword(p: *Parser, kw: []const u8) bool {
        if (!std.mem.startsWith(u8, p.d[p.pos..], kw)) return false;
        const e = p.pos + kw.len;
        return e >= p.d.len or !isRegular(p.d[e]);
    }

    fn readToken(p: *Parser) []const u8 {
        const s = p.pos;
        while (p.pos < p.d.len and isRegular(p.d[p.pos])) p.pos += 1;
        return p.d[s..p.pos];
    }

    fn readUInt(p: *Parser) ?u64 {
        const s = p.pos;
        var v: u64 = 0;
        while (p.pos < p.d.len and p.d[p.pos] >= '0' and p.d[p.pos] <= '9') : (p.pos += 1) {
            v = v *% 10 +% (p.d[p.pos] - '0');
        }
        if (p.pos == s) return null;
        return v;
    }

    fn parse(p: *Parser) Error!Obj {
        p.depth += 1;
        defer p.depth -= 1;
        if (p.depth > 200) return error.BadPdf;
        p.skipWs();
        if (p.pos >= p.d.len) return error.BadPdf;
        const c = p.d[p.pos];
        switch (c) {
            '/' => return .{ .name = try p.parseName() },
            '(' => return .{ .string = try p.parseLiteral() },
            '[' => {
                p.pos += 1;
                var items: std.ArrayList(Obj) = .empty;
                while (true) {
                    p.skipWs();
                    if (p.pos >= p.d.len) return error.BadPdf;
                    if (p.d[p.pos] == ']') {
                        p.pos += 1;
                        break;
                    }
                    const o = try p.parse();
                    try items.append(p.a, o);
                }
                return .{ .array = items.items };
            },
            '<' => {
                if (p.pos + 1 < p.d.len and p.d[p.pos + 1] == '<') {
                    p.pos += 2;
                    const dict = try p.a.create(Dict);
                    dict.* = .{};
                    while (true) {
                        p.skipWs();
                        if (p.pos >= p.d.len) return error.BadPdf;
                        if (p.d[p.pos] == '>') {
                            p.pos += 1;
                            if (p.pos < p.d.len and p.d[p.pos] == '>') p.pos += 1;
                            break;
                        }
                        if (p.d[p.pos] != '/') {
                            // 壊れたキー: 1つ読み飛ばす
                            _ = p.parse() catch {
                                p.pos += 1;
                            };
                            continue;
                        }
                        const k = try p.parseName();
                        p.skipWs();
                        if (p.pos < p.d.len and p.d[p.pos] == '>') {
                            try dict.put(p.a, k, .null_);
                            continue;
                        }
                        const v = try p.parse();
                        try dict.put(p.a, k, v);
                    }
                    // stream?
                    const save = p.pos;
                    p.skipWs();
                    if (p.peekKeyword("stream")) {
                        return .{ .stream = try p.parseStreamBody(dict) };
                    }
                    p.pos = save;
                    return .{ .dict = dict };
                }
                return .{ .string = try p.parseHex() };
            },
            '0'...'9', '+', '-', '.' => return p.parseNumberOrRef(),
            else => {
                const t = p.readToken();
                if (t.len == 0) {
                    p.pos += 1; // ゴミ文字
                    return .null_;
                }
                if (std.mem.eql(u8, t, "true")) return .{ .boolean = true };
                if (std.mem.eql(u8, t, "false")) return .{ .boolean = false };
                return .null_;
            },
        }
    }

    fn parseNumberOrRef(p: *Parser) Error!Obj {
        const s = p.pos;
        const tok = p.readToken();
        const isInt = blk: {
            for (tok, 0..) |ch, i| {
                if (ch == '.' or ((ch == '-' or ch == '+') and i != 0)) break :blk false;
            }
            break :blk true;
        };
        if (isInt) {
            const v = std.fmt.parseInt(i64, tok, 10) catch return .{ .int = 0 };
            if (v >= 0 and tok[0] != '+' and tok[0] != '-') {
                // n g R ?
                const save = p.pos;
                p.skipWs();
                if (p.readUInt()) |g| {
                    p.skipWs();
                    if (p.pos < p.d.len and p.d[p.pos] == 'R' and (p.pos + 1 >= p.d.len or !isRegular(p.d[p.pos + 1]))) {
                        p.pos += 1;
                        return .{ .ref = .{ .num = @intCast(@min(v, std.math.maxInt(u32))), .gen = @intCast(@min(g, 65535)) } };
                    }
                }
                p.pos = save;
            }
            return .{ .int = v };
        }
        // "--5" のような壊れた数字も許す
        var t = tok;
        while (t.len > 1 and (t[0] == '-' or t[0] == '+') and (t[1] == '-' or t[1] == '+')) t = t[1..];
        const f = std.fmt.parseFloat(f64, t) catch {
            p.pos = s + @max(tok.len, 1);
            return .{ .real = 0 };
        };
        return .{ .real = f };
    }

    fn parseName(p: *Parser) Error![]const u8 {
        p.pos += 1; // '/'
        const s = p.pos;
        var hasHash = false;
        while (p.pos < p.d.len and isRegular(p.d[p.pos])) : (p.pos += 1) {
            if (p.d[p.pos] == '#') hasHash = true;
        }
        const raw = p.d[s..p.pos];
        if (!hasHash) return raw;
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 0;
        while (i < raw.len) : (i += 1) {
            if (raw[i] == '#' and i + 2 < raw.len) {
                if (hexVal(raw[i + 1])) |h| if (hexVal(raw[i + 2])) |l| {
                    try out.append(p.a, h * 16 + l);
                    i += 2;
                    continue;
                };
            }
            try out.append(p.a, raw[i]);
        }
        return out.items;
    }

    fn parseLiteral(p: *Parser) Error![]const u8 {
        p.pos += 1;
        var out: std.ArrayList(u8) = .empty;
        var nest: u32 = 1;
        while (p.pos < p.d.len) {
            const c = p.d[p.pos];
            p.pos += 1;
            switch (c) {
                '(' => {
                    nest += 1;
                    try out.append(p.a, c);
                },
                ')' => {
                    nest -= 1;
                    if (nest == 0) return out.items;
                    try out.append(p.a, c);
                },
                '\\' => {
                    if (p.pos >= p.d.len) break;
                    const e = p.d[p.pos];
                    p.pos += 1;
                    switch (e) {
                        'n' => try out.append(p.a, '\n'),
                        'r' => try out.append(p.a, '\r'),
                        't' => try out.append(p.a, '\t'),
                        'b' => try out.append(p.a, 8),
                        'f' => try out.append(p.a, 12),
                        '\r' => {
                            if (p.pos < p.d.len and p.d[p.pos] == '\n') p.pos += 1;
                        },
                        '\n' => {},
                        '0'...'7' => {
                            var v: u32 = e - '0';
                            var k: u32 = 0;
                            while (k < 2 and p.pos < p.d.len and p.d[p.pos] >= '0' and p.d[p.pos] <= '7') : (k += 1) {
                                v = v * 8 + (p.d[p.pos] - '0');
                                p.pos += 1;
                            }
                            try out.append(p.a, @truncate(v));
                        },
                        else => try out.append(p.a, e),
                    }
                },
                else => try out.append(p.a, c),
            }
        }
        return out.items;
    }

    fn parseHex(p: *Parser) Error![]const u8 {
        p.pos += 1;
        var out: std.ArrayList(u8) = .empty;
        var hi: ?u8 = null;
        while (p.pos < p.d.len and p.d[p.pos] != '>') : (p.pos += 1) {
            const v = hexVal(p.d[p.pos]) orelse continue;
            if (hi) |h| {
                try out.append(p.a, h * 16 + v);
                hi = null;
            } else hi = v;
        }
        if (hi) |h| try out.append(p.a, h * 16);
        p.pos += 1;
        return out.items;
    }

    fn parseStreamBody(p: *Parser, dict: *Dict) Error!*Stream {
        p.pos += "stream".len;
        if (p.pos < p.d.len and p.d[p.pos] == '\r') p.pos += 1;
        if (p.pos < p.d.len and p.d[p.pos] == '\n') p.pos += 1;
        const start = p.pos;
        var len: ?usize = null;
        if (dict.get("Length")) |lo| {
            const v = if (lo == .ref) (if (p.doc) |doc| doc.resolve(lo.ref) else Obj.null_) else lo;
            if (v == .int and v.int >= 0) len = @intCast(v.int);
        }
        if (len) |l| {
            if (start + l <= p.d.len) {
                var q = start + l;
                while (q < p.d.len and isWs(p.d[q])) q += 1;
                if (std.mem.startsWith(u8, p.d[q..], "endstream")) {
                    p.pos = q + "endstream".len;
                    return p.mkStream(dict, p.d[start .. start + l]);
                }
            }
        }
        // Length が当てにならないときは endstream を探す
        const e = std.mem.indexOfPos(u8, p.d, start, "endstream") orelse return error.BadPdf;
        var end = e;
        if (end > start and p.d[end - 1] == '\n') end -= 1;
        if (end > start and p.d[end - 1] == '\r') end -= 1;
        p.pos = e + "endstream".len;
        return p.mkStream(dict, p.d[start..end]);
    }

    fn mkStream(p: *Parser, dict: *Dict, data: []const u8) Error!*Stream {
        const s = try p.a.create(Stream);
        s.* = .{ .dict = dict, .data = data };
        return s;
    }
};

// =====================================================================
//  文書
// =====================================================================

const XEntry = struct {
    kind: u8, // 1 = ファイル内の位置, 2 = ObjStm の中
    a: u64, // 位置 または ObjStm の番号
    b: u32 = 0, // ObjStm 内の何番目か
};

pub const Doc = struct {
    a: Allocator,
    data: []const u8,
    xref: std.AutoHashMap(u32, XEntry),
    cache: std.AutoHashMap(u32, Obj),
    objstm: std.AutoHashMap(u32, []const u8),
    busy: std.AutoHashMap(u32, void),
    trailer: *Dict,
    rebuilt: bool = false,

    pub fn load(a: Allocator, data: []const u8) Error!*Doc {
        const d = try a.create(Doc);
        d.* = .{
            .a = a,
            .data = data,
            .xref = .init(a),
            .cache = .init(a),
            .objstm = .init(a),
            .busy = .init(a),
            .trailer = undefined,
        };
        const empty = try a.create(Dict);
        empty.* = .{};
        d.trailer = empty;
        if (!std.mem.startsWith(u8, data, "%PDF") and std.mem.indexOf(u8, data[0..@min(data.len, 1024)], "%PDF") == null) return error.BadPdf;

        const ok = d.readAllXref() catch false;
        if (!ok or d.trailer.get("Root") == null or d.catalog() == null) try d.rebuild();
        if (d.catalog() == null) return error.BadPdf;
        return d;
    }

    pub fn isEncrypted(d: *Doc) bool {
        return d.trailer.get("Encrypt") != null;
    }

    fn readAllXref(d: *Doc) !bool {
        const sx = std.mem.lastIndexOf(u8, d.data, "startxref") orelse return false;
        var p = Parser{ .d = d.data, .pos = sx + 9, .a = d.a, .doc = d };
        p.skipWs();
        var off: u64 = p.readUInt() orelse return false;
        var seen = std.AutoHashMap(u64, void).init(d.a);
        var first = true;
        while (true) {
            if (off >= d.data.len) return false;
            if (seen.contains(off)) break;
            try seen.put(off, {});
            const tr = try d.readXrefAt(off);
            if (first) {
                d.trailer = tr;
                first = false;
            }
            if (tr.get("XRefStm")) |xs| {
                if (xs == .int and xs.int > 0) _ = d.readXrefAt(@intCast(xs.int)) catch {};
            }
            const prev = tr.get("Prev") orelse break;
            if (prev != .int or prev.int < 0) break;
            off = @intCast(prev.int);
        }
        return true;
    }

    fn addEntry(d: *Doc, num: u32, e: XEntry) !void {
        if (!d.xref.contains(num)) try d.xref.put(num, e);
    }

    fn readXrefAt(d: *Doc, off: u64) !*Dict {
        var p = Parser{ .d = d.data, .pos = @intCast(off), .a = d.a, .doc = d };
        p.skipWs();
        if (p.peekKeyword("xref")) {
            p.pos += 4;
            while (true) {
                p.skipWs();
                if (p.peekKeyword("trailer")) {
                    p.pos += 7;
                    const t = try p.parse();
                    if (t != .dict) return error.BadPdf;
                    return t.dict;
                }
                const startN = p.readUInt() orelse return error.BadPdf;
                p.skipWs();
                const count = p.readUInt() orelse return error.BadPdf;
                var i: u64 = 0;
                while (i < count) : (i += 1) {
                    p.skipWs();
                    const o = p.readUInt() orelse return error.BadPdf;
                    p.skipWs();
                    _ = p.readUInt() orelse return error.BadPdf;
                    p.skipWs();
                    const t = p.readToken();
                    const num: u32 = @intCast(startN + i);
                    if (t.len > 0 and t[0] == 'n' and o > 0) {
                        try d.addEntry(num, .{ .kind = 1, .a = o });
                    } else {
                        try d.addEntry(num, .{ .kind = 0, .a = 0 });
                    }
                }
            }
        }
        // xref ストリーム
        _ = p.readUInt() orelse return error.BadPdf;
        p.skipWs();
        _ = p.readUInt() orelse return error.BadPdf;
        p.skipWs();
        if (!p.peekKeyword("obj")) return error.BadPdf;
        p.pos += 3;
        const o = try p.parse();
        if (o != .stream) return error.BadPdf;
        const s = o.stream;
        const raw = try d.decodeStream(s);
        const wv = s.dict.get("W") orelse return error.BadPdf;
        if (wv != .array or wv.array.len < 3) return error.BadPdf;
        var W: [3]usize = undefined;
        for (0..3) |k| W[k] = @intCast(@max(0, if (wv.array[k] == .int) wv.array[k].int else 0));
        const rowLen = W[0] + W[1] + W[2];
        if (rowLen == 0) return error.BadPdf;
        var idx: std.ArrayList(i64) = .empty;
        if (s.dict.get("Index")) |iv| {
            if (iv == .array) for (iv.array) |x| try idx.append(d.a, if (x == .int) x.int else 0);
        }
        if (idx.items.len < 2) {
            idx.clearRetainingCapacity();
            const size = s.dict.get("Size") orelse Obj{ .int = 0 };
            try idx.append(d.a, 0);
            try idx.append(d.a, if (size == .int) size.int else 0);
        }
        var pos: usize = 0;
        var k: usize = 0;
        while (k + 1 < idx.items.len) : (k += 2) {
            const st: u32 = @intCast(@max(0, idx.items[k]));
            const cnt: u32 = @intCast(@max(0, idx.items[k + 1]));
            var j: u32 = 0;
            while (j < cnt and pos + rowLen <= raw.len) : (j += 1) {
                const typ = if (W[0] == 0) 1 else field(raw[pos .. pos + W[0]]);
                const f2 = field(raw[pos + W[0] .. pos + W[0] + W[1]]);
                const f3 = field(raw[pos + W[0] + W[1] .. pos + rowLen]);
                pos += rowLen;
                const num = st + j;
                switch (typ) {
                    1 => try d.addEntry(num, .{ .kind = 1, .a = f2 }),
                    2 => try d.addEntry(num, .{ .kind = 2, .a = f2, .b = @intCast(f3) }),
                    else => try d.addEntry(num, .{ .kind = 0, .a = 0 }),
                }
            }
        }
        return s.dict;
    }

    fn field(b: []const u8) u64 {
        var v: u64 = 0;
        for (b) |c| v = (v << 8) | c;
        return v;
    }

    /// xref が壊れているときは、ファイル全体から "n g obj" を探して作り直す
    fn rebuild(d: *Doc) Error!void {
        d.rebuilt = true;
        d.xref.clearRetainingCapacity();
        d.cache.clearRetainingCapacity();
        var trailer: ?*Dict = null;
        var i: usize = 0;
        while (std.mem.indexOfPos(u8, d.data, i, "obj")) |at| {
            i = at + 3;
            if (at + 3 < d.data.len and isRegular(d.data[at + 3])) continue;
            // 後ろ向きに "num gen " を読む
            var q = at;
            while (q > 0 and isWs(d.data[q - 1])) q -= 1;
            const ge = q;
            while (q > 0 and d.data[q - 1] >= '0' and d.data[q - 1] <= '9') q -= 1;
            if (q == ge) continue;
            while (q > 0 and isWs(d.data[q - 1])) q -= 1;
            const ne = q;
            while (q > 0 and d.data[q - 1] >= '0' and d.data[q - 1] <= '9') q -= 1;
            if (q == ne) continue;
            if (q > 0 and isRegular(d.data[q - 1])) continue;
            const num = std.fmt.parseInt(u32, d.data[q..ne], 10) catch continue;
            try d.xref.put(num, .{ .kind = 1, .a = q }); // 後のものが勝つ
        }
        // 圧縮オブジェクトも拾う
        var it = d.xref.iterator();
        var stms: std.ArrayList(u32) = .empty;
        while (it.next()) |e| try stms.append(d.a, e.key_ptr.*);
        for (stms.items) |num| {
            const o = d.resolve(.{ .num = num });
            if (o == .stream) {
                if (o.stream.dict.get("Type")) |t| {
                    if (t.isName("ObjStm")) d.indexObjStm(num) catch {};
                    if (t.isName("XRef") and trailer == null) trailer = o.stream.dict;
                }
            }
        }
        // trailer 辞書
        if (std.mem.lastIndexOf(u8, d.data, "trailer")) |t| {
            var p = Parser{ .d = d.data, .pos = t + 7, .a = d.a, .doc = d };
            const o = p.parse() catch Obj.null_;
            if (o == .dict and o.dict.get("Root") != null) trailer = o.dict;
        }
        const tr = try d.a.create(Dict);
        tr.* = .{};
        if (trailer) |t| {
            for (t.keys.items, t.vals.items) |k, v| try tr.put(d.a, k, v);
        }
        if (d.catalog() == null) {
            // Root を探す
            var it2 = d.xref.iterator();
            while (it2.next()) |e| {
                const o = d.resolve(.{ .num = e.key_ptr.* });
                if (o == .dict) if (o.dict.get("Type")) |t| if (t.isName("Catalog")) {
                    try tr.put(d.a, "Root", .{ .ref = .{ .num = e.key_ptr.* } });
                    break;
                };
            }
        }
        d.trailer = tr;
        _ = &d.trailer;
        if (d.trailer.get("Root") == null) {
            // trailer の Root が使えなかったとき用
        }
    }

    fn indexObjStm(d: *Doc, num: u32) !void {
        const hdr = try d.objStmHeader(num);
        for (hdr, 0..) |n, k| {
            if (!d.xref.contains(n)) try d.xref.put(n, .{ .kind = 2, .a = num, .b = @intCast(k) });
        }
    }

    fn objStmHeader(d: *Doc, num: u32) ![]u32 {
        const data = try d.objStmData(num);
        const o = d.resolve(.{ .num = num });
        const n = o.stream.dict.get("N") orelse return error.BadPdf;
        var p = Parser{ .d = data, .pos = 0, .a = d.a };
        var out: std.ArrayList(u32) = .empty;
        var k: i64 = 0;
        while (k < (if (n == .int) n.int else 0)) : (k += 1) {
            p.skipWs();
            const on = p.readUInt() orelse break;
            p.skipWs();
            _ = p.readUInt() orelse break;
            try out.append(d.a, @intCast(on));
        }
        return out.items;
    }

    fn objStmData(d: *Doc, num: u32) ![]const u8 {
        if (d.objstm.get(num)) |x| return x;
        const o = d.resolve(.{ .num = num });
        if (o != .stream) return error.BadPdf;
        const data = try d.decodeStream(o.stream);
        try d.objstm.put(num, data);
        return data;
    }

    /// FlateDecode (+PNG 予測子) だけ対応。中身を読む必要があるのは ObjStm と xref だけなので十分。
    pub fn decodeStream(d: *Doc, s: *Stream) ![]const u8 {
        var filters: []const Obj = &.{};
        var one: [1]Obj = undefined;
        if (s.dict.get("Filter")) |f| {
            const fv = d.get(f);
            if (fv == .name) {
                one[0] = fv;
                filters = &one;
            } else if (fv == .array) filters = fv.array;
        }
        var data: []const u8 = s.data;
        for (filters) |f| {
            const fv = d.get(f);
            if (fv.isName("FlateDecode") or fv.isName("Fl")) {
                data = inflate(d.a, data) catch return error.BadPdf;
            } else return error.BadPdf;
        }
        if (s.dict.get("DecodeParms")) |dpo| {
            var dp = d.get(dpo);
            if (dp == .array and dp.array.len > 0) dp = d.get(dp.array[0]);
            if (dp == .dict) {
                const pred = d.get(dp.dict.get("Predictor") orelse Obj{ .int = 1 });
                if (pred == .int and pred.int >= 10) {
                    const cols = d.get(dp.dict.get("Columns") orelse Obj{ .int = 1 });
                    const colors = d.get(dp.dict.get("Colors") orelse Obj{ .int = 1 });
                    const bpc = d.get(dp.dict.get("BitsPerComponent") orelse Obj{ .int = 8 });
                    const c: usize = @intCast(@max(1, if (cols == .int) cols.int else 1));
                    const cl: usize = @intCast(@max(1, if (colors == .int) colors.int else 1));
                    const b: usize = @intCast(@max(1, if (bpc == .int) bpc.int else 8));
                    data = try pngUnpredict(d.a, data, (c * cl * b + 7) / 8, @max(1, (cl * b + 7) / 8));
                }
            }
        }
        return data;
    }

    pub fn get(d: *Doc, o: Obj) Obj {
        return if (o == .ref) d.resolve(o.ref) else o;
    }

    pub fn resolve(d: *Doc, r: Ref) Obj {
        if (d.cache.get(r.num)) |o| return o;
        if (d.busy.contains(r.num)) return .null_;
        d.busy.put(r.num, {}) catch return .null_;
        defer _ = d.busy.remove(r.num);
        const o = d.load1(r.num) catch Obj.null_;
        d.cache.put(r.num, o) catch {};
        return o;
    }

    fn load1(d: *Doc, num: u32) !Obj {
        const e = d.xref.get(num) orelse return .null_;
        switch (e.kind) {
            1 => {
                if (e.a >= d.data.len) return .null_;
                var p = Parser{ .d = d.data, .pos = @intCast(e.a), .a = d.a, .doc = d };
                p.skipWs();
                const n = p.readUInt() orelse return error.BadPdf;
                if (n != num) return error.BadPdf;
                p.skipWs();
                _ = p.readUInt() orelse return error.BadPdf;
                p.skipWs();
                if (!p.peekKeyword("obj")) return error.BadPdf;
                p.pos += 3;
                return try p.parse();
            },
            2 => {
                const stnum: u32 = @intCast(e.a);
                const data = try d.objStmData(stnum);
                const st = d.resolve(.{ .num = stnum });
                const firstO = st.stream.dict.get("First") orelse return error.BadPdf;
                const first: usize = @intCast(@max(0, if (firstO == .int) firstO.int else 0));
                var p = Parser{ .d = data, .pos = 0, .a = d.a, .doc = d };
                var k: u32 = 0;
                var off: u64 = 0;
                var found = false;
                const nObj = st.stream.dict.get("N") orelse Obj{ .int = 0 };
                while (k < (if (nObj == .int) nObj.int else 0)) : (k += 1) {
                    p.skipWs();
                    const on = p.readUInt() orelse break;
                    p.skipWs();
                    const oo = p.readUInt() orelse break;
                    if (on == num and (k == e.b or !found)) {
                        off = oo;
                        found = true;
                        if (k == e.b) break;
                    }
                }
                if (!found) return .null_;
                p.pos = first + @as(usize, @intCast(off));
                if (p.pos >= data.len) return .null_;
                return try p.parse();
            },
            else => return .null_,
        }
    }

    pub fn catalog(d: *Doc) ?*Dict {
        const r = d.trailer.get("Root") orelse return null;
        const c = d.get(r);
        return if (c == .dict) c.dict else null;
    }

    /// ページを順番に集める (継承される属性も一緒に)
    pub fn pages(d: *Doc) Error![]Page {
        const cat = d.catalog() orelse return error.BadPdf;
        const root = cat.get("Pages") orelse return error.NoPages;
        var out: std.ArrayList(Page) = .empty;
        var seen = std.AutoHashMap(u32, void).init(d.a);
        try d.walk(root, .{}, &out, &seen, 0);
        if (out.items.len == 0) return error.NoPages;
        return out.items;
    }

    fn walk(d: *Doc, node: Obj, inh: Inherit, out: *std.ArrayList(Page), seen: *std.AutoHashMap(u32, void), depth: u32) Error!void {
        if (depth > 64) return;
        var ref: ?Ref = null;
        if (node == .ref) {
            if (seen.contains(node.ref.num)) return;
            try seen.put(node.ref.num, {});
            ref = node.ref;
        }
        const o = d.get(node);
        if (o != .dict) return;
        const dict = o.dict;
        var h = inh;
        if (dict.get("Resources")) |v| h.resources = v;
        if (dict.get("MediaBox")) |v| h.mediabox = v;
        if (dict.get("CropBox")) |v| h.cropbox = v;
        if (dict.get("Rotate")) |v| h.rotate = v;
        const kids = dict.get("Kids");
        const typ = dict.get("Type");
        const isPages = (typ != null and typ.?.isName("Pages")) or (kids != null and (typ == null or !typ.?.isName("Page")));
        if (isPages) {
            if (kids) |k| {
                const kv = d.get(k);
                if (kv == .array) for (kv.array) |kid| try d.walk(kid, h, out, seen, depth + 1);
            }
            return;
        }
        try out.append(d.a, .{ .ref = ref, .dict = dict, .inh = h });
    }
};

const Inherit = struct {
    resources: ?Obj = null,
    mediabox: ?Obj = null,
    cropbox: ?Obj = null,
    rotate: ?Obj = null,
};

pub const Page = struct {
    ref: ?Ref,
    dict: *Dict,
    inh: Inherit,
};

fn pngUnpredict(a: Allocator, data: []const u8, rowLen: usize, bpp: usize) ![]u8 {
    const rows = data.len / (rowLen + 1);
    const out = try a.alloc(u8, rows * rowLen);
    const prev = try a.alloc(u8, rowLen);
    @memset(prev, 0);
    var r: usize = 0;
    while (r < rows) : (r += 1) {
        const ft = data[r * (rowLen + 1)];
        const src = data[r * (rowLen + 1) + 1 .. (r + 1) * (rowLen + 1)];
        const dst = out[r * rowLen .. (r + 1) * rowLen];
        for (dst, 0..) |*x, i| {
            const left: u8 = if (i >= bpp) dst[i - bpp] else 0;
            const up: u8 = prev[i];
            const ul: u8 = if (i >= bpp) prev[i - bpp] else 0;
            x.* = switch (ft) {
                1 => src[i] +% left,
                2 => src[i] +% up,
                3 => src[i] +% @as(u8, @intCast((@as(u16, left) + up) / 2)),
                4 => src[i] +% paeth(left, up, ul),
                else => src[i],
            };
        }
        @memcpy(prev, dst);
    }
    return out;
}

fn paeth(a: u8, b: u8, c: u8) u8 {
    const p: i32 = @as(i32, a) + b - c;
    const pa = @abs(p - a);
    const pb = @abs(p - b);
    const pc = @abs(p - c);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

// =====================================================================
//  書き出し
// =====================================================================

pub const Writer = struct {
    a: Allocator,
    objs: std.ArrayList(Obj) = .empty, // 番号 = 添字 + 1

    pub fn reserve(w: *Writer) !Ref {
        try w.objs.append(w.a, .null_);
        return .{ .num = @intCast(w.objs.items.len) };
    }
    pub fn set(w: *Writer, r: Ref, o: Obj) void {
        w.objs.items[r.num - 1] = o;
    }
    pub fn add(w: *Writer, o: Obj) !Ref {
        const r = try w.reserve();
        w.set(r, o);
        return r;
    }
};

/// 元の文書から新しい文書へオブジェクトを移す。参照を辿って必要なものだけ持ってくる。
pub const Importer = struct {
    src: *Doc,
    w: *Writer,
    map: std.AutoHashMap(u32, Ref),
    pageMap: ?*std.AutoHashMap(u32, Ref), // 出力に入れるページ (null なら全部許す)
    queue: std.ArrayList(u32) = .empty,

    pub fn init(src: *Doc, w: *Writer, pageMap: ?*std.AutoHashMap(u32, Ref)) Importer {
        return .{ .src = src, .w = w, .map = .init(w.a), .pageMap = pageMap };
    }

    fn importRef(im: *Importer, r: Ref) Error!Obj {
        if (im.pageMap) |pm| if (pm.get(r.num)) |nr| return .{ .ref = nr };
        if (im.map.get(r.num)) |nr| return .{ .ref = nr };
        const o = im.src.resolve(r);
        if (o == .null_) return .null_;
        if (im.pageMap != null) {
            // 出力に入らないページやページツリーは持ってこない (文書まるごと付いてきてしまうので)
            const d: ?*Dict = if (o == .dict) o.dict else null;
            if (d) |dd| if (dd.get("Type")) |t| {
                if (t.isName("Page") or t.isName("Pages")) return .null_;
            };
        }
        const nr = try im.w.reserve();
        try im.map.put(r.num, nr);
        try im.queue.append(im.w.a, r.num);
        return .{ .ref = nr };
    }

    /// 値をコピーする。参照は新しい番号に置き換える (中身は後で queue から処理)
    pub fn copy(im: *Importer, o: Obj) Error!Obj {
        return switch (o) {
            .ref => |r| try im.importRef(r),
            .array => |arr| blk: {
                const n = try im.w.a.alloc(Obj, arr.len);
                for (arr, 0..) |x, i| n[i] = try im.copy(x);
                break :blk .{ .array = n };
            },
            .dict => |d| .{ .dict = try im.copyDict(d, null) },
            .stream => |s| blk: {
                const ns = try im.w.a.create(Stream);
                ns.* = .{ .dict = try im.copyDict(s.dict, "Length"), .data = s.data };
                break :blk .{ .stream = ns };
            },
            else => o,
        };
    }

    fn copyDict(im: *Importer, d: *Dict, skip: ?[]const u8) Error!*Dict {
        const nd = try im.w.a.create(Dict);
        nd.* = .{};
        for (d.keys.items, d.vals.items) |k, v| {
            if (skip) |s| if (std.mem.eql(u8, k, s)) continue;
            try nd.put(im.w.a, k, try im.copy(v));
        }
        return nd;
    }

    /// queue に溜まったオブジェクトを全部コピーする (再帰しないので深い文書でも大丈夫)
    pub fn drain(im: *Importer) Error!void {
        while (im.queue.pop()) |num| {
            const nr = im.map.get(num).?;
            const o = im.src.resolve(.{ .num = num });
            im.w.set(nr, try im.copy(o));
        }
    }

    /// ページを1枚コピーする。継承属性はページ自身に書き込む。box を渡すと MediaBox/CropBox を差し替える。
    pub fn importPage(im: *Importer, pg: Page, newRef: Ref, parent: Ref, box: ?[4]f64) Error!void {
        const a = im.w.a;
        const nd = try a.create(Dict);
        nd.* = .{};
        for (pg.dict.keys.items, pg.dict.vals.items) |k, v| {
            if (std.mem.eql(u8, k, "Parent")) continue;
            if (box != null and (std.mem.eql(u8, k, "TrimBox") or std.mem.eql(u8, k, "BleedBox") or std.mem.eql(u8, k, "ArtBox"))) continue;
            try nd.put(a, k, try im.copy(v));
        }
        try nd.put(a, "Type", .{ .name = "Page" });
        try nd.put(a, "Parent", .{ .ref = parent });
        if (nd.get("Resources") == null) {
            if (pg.inh.resources) |r| try nd.put(a, "Resources", try im.copy(r)) else try nd.put(a, "Resources", .{ .dict = try emptyDict(a) });
        }
        if (nd.get("MediaBox") == null) {
            if (pg.inh.mediabox) |r| try nd.put(a, "MediaBox", try im.copy(r)) else try nd.put(a, "MediaBox", try boxObj(a, .{ 0, 0, 612, 792 }));
        }
        if (nd.get("CropBox") == null) if (pg.inh.cropbox) |r| try nd.put(a, "CropBox", try im.copy(r));
        if (nd.get("Rotate") == null) if (pg.inh.rotate) |r| try nd.put(a, "Rotate", try im.copy(r));
        if (box) |b| {
            try nd.put(a, "MediaBox", try boxObj(a, b));
            try nd.put(a, "CropBox", try boxObj(a, b));
        }
        im.w.set(newRef, .{ .dict = nd });
    }
};

fn emptyDict(a: Allocator) !*Dict {
    const d = try a.create(Dict);
    d.* = .{};
    return d;
}

fn boxObj(a: Allocator, b: [4]f64) !Obj {
    const arr = try a.alloc(Obj, 4);
    for (b, 0..) |v, i| arr[i] = .{ .real = v };
    return .{ .array = arr };
}

// ---- 文字にする ----

const Out = struct {
    a: Allocator,
    buf: std.ArrayList(u8) = .empty,

    fn s(o: *Out, x: []const u8) !void {
        try o.buf.appendSlice(o.a, x);
    }
    fn c(o: *Out, x: u8) !void {
        try o.buf.append(o.a, x);
    }
    fn f(o: *Out, comptime fmt: []const u8, args: anytype) !void {
        var tmp: [64]u8 = undefined;
        try o.s(std.fmt.bufPrint(&tmp, fmt, args) catch return error.OutOfMemory);
    }
};

fn writeReal(o: *Out, v: f64) !void {
    if (v == @round(v) and @abs(v) < 1e15) return o.f("{d}", .{@as(i64, @intFromFloat(v))});
    // 元の値をできるだけそのまま (丸めると字の位置が少しずれる)
    var tmp: [64]u8 = undefined;
    var t = std.fmt.bufPrint(&tmp, "{d}", .{v}) catch "0";
    if (std.mem.indexOfAny(u8, t, "eE") != null) {
        t = std.fmt.bufPrint(&tmp, "{d:.12}", .{v}) catch "0";
        while (t.len > 1 and t[t.len - 1] == '0') t = t[0 .. t.len - 1];
        if (t.len > 1 and t[t.len - 1] == '.') t = t[0 .. t.len - 1];
    }
    try o.s(t);
}

fn writeStr(o: *Out, x: []const u8) !void {
    try o.c('<');
    const hex = "0123456789ABCDEF";
    for (x) |b| {
        try o.c(hex[b >> 4]);
        try o.c(hex[b & 15]);
    }
    try o.c('>');
}

fn writeName(o: *Out, n: []const u8) !void {
    try o.c('/');
    const hex = "0123456789ABCDEF";
    for (n) |b| {
        if (b <= 0x20 or b >= 0x7F or b == '#' or isDelim(b)) {
            try o.c('#');
            try o.c(hex[b >> 4]);
            try o.c(hex[b & 15]);
        } else try o.c(b);
    }
}

const Crypt = struct {
    key: [16]u8,
    skipNum: u32, // Encrypt 辞書自身は暗号化しない

    fn objKey(cr: *const Crypt, num: u32) [16]u8 {
        var h = std.crypto.hash.Md5.init(.{});
        h.update(&cr.key);
        h.update(&[_]u8{ @truncate(num), @truncate(num >> 8), @truncate(num >> 16), 0, 0 });
        h.update("sAlT");
        var k: [16]u8 = undefined;
        h.final(&k);
        return k;
    }

    fn aes(cr: *const Crypt, a: Allocator, num: u32, plain: []const u8) ![]u8 {
        const k = cr.objKey(num);
        const ctx = std.crypto.core.aes.Aes128.initEnc(k);
        const pad = 16 - (plain.len % 16);
        const out = try a.alloc(u8, 16 + plain.len + pad);
        fillRandom(out[0..16]);
        var prev: [16]u8 = out[0..16].*;
        var i: usize = 0;
        while (i < plain.len + pad) : (i += 16) {
            var blk: [16]u8 = undefined;
            for (0..16) |j| {
                const p = if (i + j < plain.len) plain[i + j] else @as(u8, @intCast(pad));
                blk[j] = p ^ prev[j];
            }
            ctx.encrypt(&prev, &blk);
            @memcpy(out[16 + i .. 16 + i + 16], &prev);
        }
        return out;
    }
};

fn writeObj(o: *Out, v: Obj, cr: ?*const Crypt, num: u32) Error!void {
    switch (v) {
        .null_ => try o.s("null"),
        .boolean => |b| try o.s(if (b) "true" else "false"),
        .int => |i| try o.f("{d}", .{i}),
        .real => |r| try writeReal(o, r),
        .string => |x| {
            if (cr) |c| if (num != c.skipNum) return writeStr(o, try c.aes(o.a, num, x));
            try writeStr(o, x);
        },
        .name => |n| try writeName(o, n),
        .array => |arr| {
            try o.c('[');
            for (arr, 0..) |x, i| {
                if (i > 0) try o.c(' ');
                try writeObj(o, x, cr, num);
            }
            try o.c(']');
        },
        .dict => |d| try writeDict(o, d, cr, num, null),
        .ref => |r| try o.f("{d} {d} R", .{ r.num, r.gen }),
        .stream => |st| {
            var data = st.data;
            if (cr) |c| if (num != c.skipNum) {
                data = try c.aes(o.a, num, st.data);
            };
            try writeDict(o, st.dict, cr, num, data.len);
            try o.s("\nstream\r\n");
            try o.s(data);
            try o.s("\r\nendstream");
        },
    }
}

fn writeDict(o: *Out, d: *Dict, cr: ?*const Crypt, num: u32, length: ?usize) Error!void {
    try o.s("<<");
    for (d.keys.items, d.vals.items) |k, v| {
        if (length != null and std.mem.eql(u8, k, "Length")) continue;
        try writeName(o, k);
        try o.c(' ');
        try writeObj(o, v, cr, num);
    }
    if (length) |l| try o.f("/Length {d}", .{l});
    try o.s(">>");
}

pub var fillRandom: *const fn ([]u8) void = &noRandom;
fn noRandom(b: []u8) void {
    // 呼ぶ側が必ず差し替える。念のため時刻っぽい値で埋める
    for (b, 0..) |*x, i| x.* = @truncate(i *% 131 +% 7);
}

const Trailer = struct {
    root: Ref,
    info: ?Ref = null,
    encrypt: ?Ref = null,
    id: [16]u8,
};

fn serialize(a: Allocator, w: *Writer, t: Trailer, cr: ?*const Crypt) Error![]u8 {
    var o = Out{ .a = a };
    try o.buf.ensureTotalCapacity(a, 1 << 16);
    try o.s("%PDF-1.7\n%\xE2\xE3\xCF\xD3\n");
    var offs = try a.alloc(usize, w.objs.items.len);
    for (w.objs.items, 0..) |v, i| {
        const num: u32 = @intCast(i + 1);
        offs[i] = o.buf.items.len;
        try o.f("{d} 0 obj\n", .{num});
        try writeObj(&o, v, cr, num);
        try o.s("\nendobj\n");
    }
    const xref = o.buf.items.len;
    try o.f("xref\n0 {d}\n0000000000 65535 f\r\n", .{w.objs.items.len + 1});
    for (offs) |off| try o.f("{d:0>10} 00000 n\r\n", .{off});
    try o.f("trailer\n<</Size {d}/Root {d} 0 R", .{ w.objs.items.len + 1, t.root.num });
    if (t.info) |r| try o.f("/Info {d} 0 R", .{r.num});
    if (t.encrypt) |r| try o.f("/Encrypt {d} 0 R", .{r.num});
    try o.s("/ID[");
    try writeStr(&o, &t.id);
    try writeStr(&o, &t.id);
    try o.s("]>>\nstartxref\n");
    try o.f("{d}\n%%EOF\n", .{xref});
    return o.buf.items;
}

fn newId() [16]u8 {
    var id: [16]u8 = undefined;
    fillRandom(&id);
    return id;
}

// =====================================================================
//  操作
// =====================================================================

/// 複数の文書のページを順番に並べて1つにする。from..to を null にすると全ページ。
pub const PageSel = struct { doc: *Doc, pages: []const Page, box: ?[]const ?[4]f64 = null };

pub fn build(a: Allocator, sel: []const PageSel) Error![]u8 {
    var w = Writer{ .a = a };
    const catRef = try w.reserve();
    const pagesRef = try w.reserve();
    var kids: std.ArrayList(Obj) = .empty;
    for (sel) |s| {
        if (s.doc.isEncrypted()) return error.Encrypted;
        var pm = std.AutoHashMap(u32, Ref).init(a);
        var refs = try a.alloc(Ref, s.pages.len);
        for (s.pages, 0..) |pg, i| {
            refs[i] = try w.reserve();
            if (pg.ref) |r| if (!pm.contains(r.num)) try pm.put(r.num, refs[i]);
            try kids.append(a, .{ .ref = refs[i] });
        }
        var im = Importer.init(s.doc, &w, &pm);
        for (s.pages, 0..) |pg, i| {
            const bx: ?[4]f64 = if (s.box) |b| b[i] else null;
            try im.importPage(pg, refs[i], pagesRef, bx);
        }
        try im.drain();
    }
    const pd = try emptyDict(a);
    try pd.put(a, "Type", .{ .name = "Pages" });
    try pd.put(a, "Kids", .{ .array = kids.items });
    try pd.put(a, "Count", .{ .int = @intCast(kids.items.len) });
    w.set(pagesRef, .{ .dict = pd });
    const cd = try emptyDict(a);
    try cd.put(a, "Type", .{ .name = "Catalog" });
    try cd.put(a, "Pages", .{ .ref = pagesRef });
    w.set(catRef, .{ .dict = cd });
    return serialize(a, &w, .{ .root = catRef, .id = newId() }, null);
}

/// ページの見える範囲 (CropBox があればそれ、なければ MediaBox)
pub fn visibleBox(doc: *Doc, pg: Page) [4]f64 {
    var src: ?Obj = pg.dict.get("CropBox") orelse pg.inh.cropbox;
    if (src == null) src = pg.dict.get("MediaBox") orelse pg.inh.mediabox;
    var b = [4]f64{ 0, 0, 612, 792 };
    if (src) |s| {
        const v = doc.get(s);
        if (v == .array and v.array.len >= 4) {
            for (0..4) |i| b[i] = doc.get(v.array[i]).asNum() orelse b[i];
        }
    }
    return .{ @min(b[0], b[2]), @min(b[1], b[3]), @max(b[0], b[2]), @max(b[1], b[3]) };
}

pub fn rotation(doc: *Doc, pg: Page) i64 {
    const r = pg.dict.get("Rotate") orelse pg.inh.rotate orelse return 0;
    const v = doc.get(r);
    const n: i64 = if (v == .int) v.int else if (v == .real) @intFromFloat(v.real) else 0;
    return @mod(n, 360);
}

/// 見た目の左半分/右半分。ページが回転していても画面で見た左右になるようにする。
pub fn halfBox(b: [4]f64, rot: i64, left: bool) [4]f64 {
    const mx = (b[0] + b[2]) / 2;
    const my = (b[1] + b[3]) / 2;
    return switch (rot) {
        90 => if (left) .{ b[0], b[1], b[2], my } else .{ b[0], my, b[2], b[3] },
        180 => if (left) .{ mx, b[1], b[2], b[3] } else .{ b[0], b[1], mx, b[3] },
        270 => if (left) .{ b[0], my, b[2], b[3] } else .{ b[0], b[1], b[2], my },
        else => if (left) .{ b[0], b[1], mx, b[3] } else .{ mx, b[1], b[2], b[3] },
    };
}

// ---- 暗号化 (Standard セキュリティハンドラ R4, AESV2 128bit) ----

const PAD = [32]u8{ 0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08, 0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A };

fn padPw(pw: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    const n = @min(pw.len, 32);
    @memcpy(out[0..n], pw[0..n]);
    @memcpy(out[n..], PAD[0 .. 32 - n]);
    return out;
}

fn rc4(key: []const u8, data: []u8) void {
    var S: [256]u8 = undefined;
    for (&S, 0..) |*x, i| x.* = @intCast(i);
    var j: u8 = 0;
    for (0..256) |i| {
        j = j +% S[i] +% key[i % key.len];
        std.mem.swap(u8, &S[i], &S[j]);
    }
    var i: u8 = 0;
    j = 0;
    for (data) |*b| {
        i +%= 1;
        j +%= S[i];
        std.mem.swap(u8, &S[i], &S[j]);
        b.* ^= S[S[i] +% S[j]];
    }
}

fn md5(parts: []const []const u8) [16]u8 {
    var h = std.crypto.hash.Md5.init(.{});
    for (parts) |p| h.update(p);
    var out: [16]u8 = undefined;
    h.final(&out);
    return out;
}

fn rc4Rounds(key: [16]u8, data: []u8) void {
    var i: u8 = 0;
    while (i < 20) : (i += 1) {
        var k: [16]u8 = undefined;
        for (0..16) |n| k[n] = key[n] ^ i;
        rc4(&k, data);
    }
}

/// 文書全体にパスワードをかける。パスワードは「開く」「権限」どちらも同じ (元のソフトと同じ)。
/// password は Latin-1 / ASCII 想定 (PDF の仕様上、R4 では 32 バイトまで)。
pub fn encrypt(a: Allocator, doc: *Doc, password: []const u8, perms: i32) Error![]u8 {
    if (doc.isEncrypted()) return error.Encrypted;
    var w = Writer{ .a = a };
    var im = Importer.init(doc, &w, null);
    const root = try im.copy(doc.trailer.get("Root") orelse return error.BadPdf);
    if (root != .ref) return error.BadPdf;
    var info: ?Ref = null;
    if (doc.trailer.get("Info")) |iv| {
        const c = try im.copy(iv);
        if (c == .ref) info = c.ref else if (c == .dict) info = try w.add(c);
    }
    try im.drain();

    const id = newId();
    const pw = padPw(password);
    // O (アルゴリズム3)
    var ok = md5(&.{&pw});
    var n: u32 = 0;
    while (n < 50) : (n += 1) ok = md5(&.{&ok});
    var O = pw;
    rc4Rounds(ok, &O);
    // 鍵 (アルゴリズム2)
    const P: u32 = @bitCast(perms);
    const pb = [4]u8{ @truncate(P), @truncate(P >> 8), @truncate(P >> 16), @truncate(P >> 24) };
    var key = md5(&.{ &pw, &O, &pb, &id });
    n = 0;
    while (n < 50) : (n += 1) key = md5(&.{&key});
    // U (アルゴリズム5)
    var U: [32]u8 = @splat(0);
    var u16b = md5(&.{ &PAD, &id });
    rc4Rounds(key, &u16b);
    @memcpy(U[0..16], &u16b);

    const cf = try emptyDict(a);
    try cf.put(a, "Type", .{ .name = "CryptFilter" });
    try cf.put(a, "CFM", .{ .name = "AESV2" });
    try cf.put(a, "AuthEvent", .{ .name = "DocOpen" });
    try cf.put(a, "Length", .{ .int = 16 });
    const cfs = try emptyDict(a);
    try cfs.put(a, "StdCF", .{ .dict = cf });
    const ed = try emptyDict(a);
    try ed.put(a, "Filter", .{ .name = "Standard" });
    try ed.put(a, "V", .{ .int = 4 });
    try ed.put(a, "R", .{ .int = 4 });
    try ed.put(a, "Length", .{ .int = 128 });
    try ed.put(a, "CF", .{ .dict = cfs });
    try ed.put(a, "StmF", .{ .name = "StdCF" });
    try ed.put(a, "StrF", .{ .name = "StdCF" });
    try ed.put(a, "O", .{ .string = try a.dupe(u8, &O) });
    try ed.put(a, "U", .{ .string = try a.dupe(u8, &U) });
    try ed.put(a, "P", .{ .int = perms });
    const encRef = try w.add(.{ .dict = ed });
    const cr = Crypt{ .key = key, .skipNum = encRef.num };
    return serialize(a, &w, .{ .root = root.ref, .info = info, .encrypt = encRef, .id = id }, &cr);
}

/// 「禁止する」チェックから P の値を作る。印刷=4+2048, コピー=16, 編集=8+32+256+1024, 読み上げ=512は常に許可
pub fn permissions(denyPrint: bool, denyCopy: bool, denyModify: bool) i32 {
    var p: u32 = 0xFFFFF0C0; // 予約ビット
    if (!denyPrint) p |= 4 | 2048;
    if (!denyCopy) p |= 16;
    if (!denyModify) p |= 8 | 32 | 256 | 1024;
    p |= 512;
    return @bitCast(p);
}
