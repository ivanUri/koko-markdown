// A small tokenizer for HTML fragments. The renderer also accepts external parsers.
const std = @import("std");
const md = @import("root.zig");
const S = []const u8;
const ws = " \t\n\r\x0c";
const eq = std.ascii.eqlIgnoreCase;
fn entity(key: S) ?u21 {
    if (key.len == 0) return null;
    if (key[0] == '#') {
        const hex = key.len > 1 and (key[1] == 'x' or key[1] == 'X');
        const n = std.fmt.parseInt(u21, key[if (hex) @as(usize, 2) else 1..], if (hex) 16 else 10) catch return null;
        return if (n == 0 or n > 0x10ffff or (n >= 0xd800 and n <= 0xdfff)) 0xfffd else n;
    }
    const names = .{ "amp", "quot", "apos", "lt", "gt", "nbsp", "copy", "reg", "hellip", "mdash", "ndash", "bull", "laquo", "raquo" };
    const chars = [_]u21{ '&', '"', '\'', '<', '>', ' ', '©', '®', '…', '—', '–', '•', '«', '»' };
    inline for (names, 0..) |name, i| if (std.mem.eql(u8, key, name)) return chars[i];
    return null;
}
fn decode(a: std.mem.Allocator, s: S) !S {
    if (std.mem.findScalar(u8, s, '&') == null) return s;
    var out: std.Io.Writer.Allocating = .init(a);
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') {
            const tail = s[i + 1 .. @min(i + 16, s.len)];
            if (std.mem.findScalar(u8, tail, ';')) |end| if (entity(tail[0..end])) |cp| {
                var buf: [4]u8 = undefined;
                const n = try std.unicode.utf8Encode(cp, &buf);
                try out.writer.writeAll(buf[0..n]);
                i += end + 2;
                continue;
            };
        }
        try out.writer.writeByte(s[i]);
        i += 1;
    }
    return out.written();
}
fn word(s: S) S {
    var i: usize = 0;
    while (i < s.len and std.mem.findScalar(u8, ws ++ "=/", s[i]) == null) i += 1;
    return s[0..i];
}
fn attrs(a: std.mem.Allocator, raw: S) !md.Attributes {
    var res: md.Attributes = .{};
    var s = std.mem.trimStart(u8, raw, ws);
    while (s.len > 0) {
        const k = word(s);
        if (k.len == 0) break;
        s = std.mem.trimStart(u8, s[k.len..], ws);
        if (s.len == 0 or s[0] != '=') continue;
        s = std.mem.trimStart(u8, s[1..], ws);
        if (s.len == 0) break;
        const q = s[0] == '"' or s[0] == '\'';
        const start: usize = @intFromBool(q);
        var end = start;
        while (end < s.len and (if (q) s[end] != s[0] else !std.ascii.isWhitespace(s[end]))) end += 1;
        const v = try decode(a, s[start..end]);
        if (eq(k, "href")) res.href = v else if (eq(k, "src")) res.src = v else if (eq(k, "alt")) res.alt = v else if (eq(k, "class")) res.class = v else if (eq(k, "start")) res.start = std.fmt.parseInt(usize, v, 10) catch 1;
        s = std.mem.trimStart(u8, s[@min(s.len, end + start)..], ws);
    }
    return res;
}
fn tagEnd(s: S) ?usize {
    var quote: u8 = 0;
    for (s, 0..) |c, i| {
        if (quote != 0) {
            if (c == quote) quote = 0;
        } else if (c == '"' or c == '\'') quote = c else if (c == '>') return i;
    }
    return null;
}
fn voidElement(name: S) bool {
    for ([_]S{ "img", "br", "hr", "input", "link", "meta", "source", "area", "base", "col", "embed", "param", "track", "wbr" }) |v| if (eq(name, v)) return true;
    return false;
}
pub fn parse(r: *md.Renderer, input: S) !void {
    var arena = std.heap.ArenaAllocator.init(r.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var names: std.ArrayList(S) = .empty;
    defer names.deinit(r.allocator);
    var s = input;
    while (s.len > 0) {
        _ = arena.reset(.retain_capacity);
        if (s[0] != '<' or s.len == 1 or (!std.ascii.isAlphabetic(s[1]) and std.mem.findScalar(u8, "/!?", s[1]) == null)) {
            const end = std.mem.findScalarPos(u8, s, 1, '<') orelse s.len;
            try r.text(try decode(a, s[0..end]));
            s = s[end..];
            continue;
        }
        if (std.mem.startsWith(u8, s, "<!--")) {
            const end = std.mem.find(u8, s[4..], "-->") orelse break;
            s = s[end + 7 ..];
            continue;
        }
        const end = tagEnd(s) orelse {
            try r.text(try decode(a, s));
            break;
        };
        const closing = s[1] == '/';
        const body = s[if (closing) @as(usize, 2) else 1..end];
        s = s[end + 1 ..];
        const name = word(body);
        if (name.len == 0 or name[0] == '!' or name[0] == '?') continue;
        if (closing) {
            var i = names.items.len;
            while (i > 0) {
                i -= 1;
                if (eq(names.items[i], name)) {
                    while (names.items.len > i) {
                        _ = names.pop();
                        try r.close();
                    }
                    break;
                }
            }
            continue;
        }
        if (eq(name, "script") or eq(name, "style")) {
            while (s.len != 0) {
                const p = std.mem.find(u8, s, "</") orelse return;
                s = s[p + 2 ..];
                if (s.len > name.len and eq(s[0..name.len], name) and (s[name.len] == '>' or std.ascii.isWhitespace(s[name.len]))) {
                    const j = std.mem.findScalar(u8, s, '>') orelse return;
                    s = s[j + 1 ..];
                    break;
                }
            }
            continue;
        }
        try r.open(name, try attrs(a, body[name.len..]));
        if (voidElement(name) or body[body.len - 1] == '/') try r.close() else try names.append(r.allocator, name);
    }
}
