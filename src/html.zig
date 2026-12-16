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
        const n = std.fmt.parseInt(u32, key[if (hex) @as(usize, 2) else 1..], if (hex) 16 else 10) catch return null;
        if (n == 0 or n > 0x10ffff or (n >= 0xd800 and n <= 0xdfff)) return 0xfffd;
        const legacy = [_]u21{ 0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d, 0x8f, 0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d, 0x17e, 0x178 };
        if (n >= 0x80 and n <= 0x9f) return legacy[n - 0x80];
        return @intCast(n);
    }
    return null;
}
pub fn named(key: S) ?S {
    const entries = &@import("entities.zig").entries;
    var lo: usize = 0;
    var hi: usize = entries.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (std.mem.order(u8, key, entries[mid][0])) {
            .eq => return entries[mid][1],
            .lt => hi = mid,
            .gt => lo = mid + 1,
        }
    }
    return null;
}

const LegacyMatch = struct { value: S, name_len: usize };

fn legacyNamed(input: S, attribute: bool, source: S, after_amp: usize) ?LegacyMatch {
    const entries = &@import("entities.zig").legacy_entries;
    var best: ?LegacyMatch = null;
    for (entries) |entry| {
        if (!std.mem.startsWith(u8, input, entry[0])) continue;
        const after = after_amp + entry[0].len;
        if (attribute and after < source.len and (std.ascii.isAlphanumeric(source[after]) or source[after] == '=')) continue;
        if (best == null or entry[0].len > best.?.name_len) best = .{ .value = entry[1], .name_len = entry[0].len };
    }
    return best;
}

fn decode(a: std.mem.Allocator, s: S, attribute: bool) !S {
    if (std.mem.findScalar(u8, s, '&') == null) return s;
    var out: std.Io.Writer.Allocating = .init(a);
    errdefer out.deinit();
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '&') {
            const tail = s[i + 1 .. @min(i + 34, s.len)];
            if (std.mem.findScalar(u8, tail, ';')) |end| {
                const key = tail[0..end];
                if (named(key)) |v| {
                    try out.writer.writeAll(if (std.mem.eql(u8, v, " ")) " " else v);
                    i += end + 2;
                    continue;
                }
                if (entity(key)) |cp| {
                    var buf: [4]u8 = undefined;
                    const n = try std.unicode.utf8Encode(cp, &buf);
                    try out.writer.writeAll(if (cp == 0xa0) " " else buf[0..n]);
                    i += end + 2;
                    continue;
                }
            }
            if (tail.len > 1 and tail[0] == '#') {
                const hex = tail.len > 2 and (tail[1] == 'x' or tail[1] == 'X');
                const first: usize = if (hex) 2 else 1;
                var end = first;
                while (end < tail.len and (if (hex) (std.ascii.isDigit(tail[end]) or (std.ascii.toLower(tail[end]) >= 'a' and std.ascii.toLower(tail[end]) <= 'f')) else std.ascii.isDigit(tail[end]))) end += 1;
                if (end > first) {
                    if (entity(tail[0..end])) |cp| {
                        var buf: [4]u8 = undefined;
                        const n = try std.unicode.utf8Encode(cp, &buf);
                        try out.writer.writeAll(if (cp == 0xa0) " " else buf[0..n]);
                        i += end + 1;
                        continue;
                    }
                }
            }
            if (legacyNamed(tail, attribute, s, i + 1)) |match| {
                try out.writer.writeAll(if (std.mem.eql(u8, match.value, "\xc2\xa0")) " " else match.value);
                i += match.name_len + 1;
                continue;
            }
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
        if (eq(k, "checked")) res.checked = true;
        if (eq(k, "hidden")) res.hidden = true;
        s = std.mem.trimStart(u8, s[k.len..], ws);
        if (s.len == 0 or s[0] != '=') continue;
        s = std.mem.trimStart(u8, s[1..], ws);
        if (s.len == 0) break;
        const q = s[0] == '"' or s[0] == '\'';
        const start: usize = @intFromBool(q);
        var end = start;
        while (end < s.len and (if (q) s[end] != s[0] else !std.ascii.isWhitespace(s[end]))) end += 1;
        const recognized = matches(k, &.{ "type", "aria-hidden", "align", "href", "src", "alt", "class", "start", "colspan", "rowspan", "role" });
        const v = if (recognized) try decode(a, s[start..end], true) else "";
        if (eq(k, "type")) res.checkbox = eq(v, "checkbox") else if (eq(k, "aria-hidden")) res.aria_hidden = eq(v, "true") else if (eq(k, "align")) res.alignment = if (eq(v, "right")) .right else if (eq(v, "center")) .center else if (eq(v, "left")) .left else .none else if (eq(k, "href")) res.href = v else if (eq(k, "src")) res.src = v else if (eq(k, "alt")) res.alt = v else if (eq(k, "class")) res.class = v else if (eq(k, "role")) res.role = v else if (eq(k, "rowspan")) res.rowspan = std.fmt.parseInt(usize, v, 10) catch 1 else if (eq(k, "colspan")) res.colspan = std.fmt.parseInt(usize, v, 10) catch 1 else if (eq(k, "start")) res.start = std.fmt.parseInt(usize, v, 10) catch 1;
        s = std.mem.trimStart(u8, s[@min(s.len, end + @as(usize, @intFromBool(q and end < s.len)))..], ws);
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
fn matches(name: S, group: []const S) bool {
    for (group) |item| if (eq(name, item)) return true;
    return false;
}
// Close optional end tags only within their list/table scope.
fn implicitEnd(r: *md.Renderer, names: *std.ArrayList(S), tags: []const S, boundaries: []const S) !void {
    var i = names.items.len;
    while (i > 0) {
        i -= 1;
        if (matches(names.items[i], boundaries)) break;
        if (matches(names.items[i], tags)) {
            while (names.items.len > i) {
                r.allocator.free(names.pop().?);
                try r.close();
            }
            break;
        }
    }
}
pub const Parser = struct {
    arena: std.heap.ArenaAllocator,
    names: std.ArrayList(S) = .empty,
    pub fn init(a: std.mem.Allocator) Parser {
        return .{ .arena = std.heap.ArenaAllocator.init(a) };
    }
    pub fn deinit(p: *Parser, a: std.mem.Allocator) void {
        for (p.names.items) |name| a.free(name);
        p.names.deinit(a);
        p.arena.deinit();
    }
    pub fn consume(p: *Parser, r: *md.Renderer, input: S) !void {
        const a = p.arena.allocator();
        var s = input;
        while (s.len > 0) {
            _ = p.arena.reset(.retain_capacity);
            if (s[0] != '<' or s.len == 1 or (!std.ascii.isAlphabetic(s[1]) and std.mem.findScalar(u8, "/!?", s[1]) == null)) {
                const end = std.mem.findScalarPos(u8, s, 1, '<') orelse s.len;
                try r.text(try decode(a, s[0..end], false));
                s = s[end..];
                continue;
            }
            if (std.mem.startsWith(u8, s, "<!--")) {
                const end = std.mem.find(u8, s[4..], "-->") orelse break;
                s = s[end + 7 ..];
                continue;
            }
            const end = tagEnd(s) orelse {
                try r.text(try decode(a, s, false));
                break;
            };
            const closing = s[1] == '/';
            const body = s[if (closing) @as(usize, 2) else 1..end];
            s = s[end + 1 ..];
            const name = word(body);
            if (name.len == 0 or name[0] == '!' or name[0] == '?') continue;
            if (closing) {
                var i = p.names.items.len;
                while (i > 0) {
                    i -= 1;
                    if (eq(p.names.items[i], name)) {
                        while (p.names.items.len > i) {
                            r.allocator.free(p.names.pop().?);
                            try r.close();
                        }
                        break;
                    }
                }
                continue;
            }
            if (matches(name, &.{ "script", "style", "xmp", "iframe", "noembed", "noframes", "textarea", "title" })) {
                const rcdata = eq(name, "textarea") or eq(name, "title");
                const literal = eq(name, "xmp");
                const raw = s;
                var content_end = raw.len;
                while (s.len != 0) {
                    const close_pos = std.mem.find(u8, s, "</") orelse {
                        s = s[s.len..];
                        break;
                    };
                    s = s[close_pos + 2 ..];
                    if (s.len > name.len and eq(s[0..name.len], name) and (s[name.len] == '>' or std.ascii.isWhitespace(s[name.len]))) {
                        const j = std.mem.findScalar(u8, s, '>') orelse {
                            s = s[s.len..];
                            break;
                        };
                        content_end = raw.len - s.len - 2;
                        s = s[j + 1 ..];
                        break;
                    }
                }
                if (rcdata or literal) {
                    try r.open(if (literal) "pre" else name, try attrs(a, body[name.len..]));
                    try r.text(if (literal) raw[0..content_end] else try decode(a, raw[0..content_end], false));
                    try r.close();
                }
                continue;
            }
            if (matches(name, &.{ "p", "div", "section", "article", "h1", "h2", "h3", "h4", "h5", "h6", "ol", "ul", "pre", "blockquote", "table", "hr" }))
                try implicitEnd(r, &p.names, &.{"p"}, &.{ "td", "th", "li", "table", "template" });
            if (eq(name, "dt") or eq(name, "dd")) try implicitEnd(r, &p.names, &.{ "dt", "dd" }, &.{ "dl", "template" });
            if (eq(name, "option")) try implicitEnd(r, &p.names, &.{"option"}, &.{ "select", "datalist", "template" });
            if (eq(name, "li")) try implicitEnd(r, &p.names, &.{"li"}, &.{ "ol", "ul", "template" });
            if (eq(name, "tr")) try implicitEnd(r, &p.names, &.{"tr"}, &.{ "table", "template" });
            if (eq(name, "td") or eq(name, "th")) try implicitEnd(r, &p.names, &.{ "td", "th" }, &.{ "tr", "table", "template" });
            if (eq(name, "body")) try implicitEnd(r, &p.names, &.{"head"}, &.{"template"});
            try r.open(name, try attrs(a, body[name.len..]));
            if (voidElement(name) or (body[body.len - 1] == '/' and (eq(name, "svg") or eq(name, "math")))) try r.close() else {
                const owned = try r.allocator.dupe(u8, name);
                errdefer r.allocator.free(owned);
                try p.names.append(r.allocator, owned);
            }
        }
    }
};
pub fn parse(r: *md.Renderer, input: S) !void {
    var p = Parser.init(r.allocator);
    defer p.deinit(r.allocator);
    try p.consume(r, input);
}

test "legacy numeric references" {
    try std.testing.expectEqual(@as(?u21, 0x20ac), entity("#128"));
    try std.testing.expectEqual(@as(?u21, 0xfffd), entity("#1114112"));
}

test "all WHATWG legacy named references and attribute ambiguity" {
    const entries = &@import("entities.zig").legacy_entries;
    try std.testing.expectEqual(@as(usize, 106), entries.len);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    for (entries) |entry| {
        var input: std.ArrayList(u8) = .empty;
        defer input.deinit(arena.allocator());
        try input.appendSlice(arena.allocator(), "&");
        try input.appendSlice(arena.allocator(), entry[0]);
        const decoded = try decode(arena.allocator(), input.items, false);
        const expected = if (std.mem.eql(u8, entry[0], "nbsp")) " " else entry[1];
        try std.testing.expectEqualStrings(expected, decoded);
    }
    const attribute = try decode(arena.allocator(), "x&copy=y", true);
    try std.testing.expectEqualStrings("x&copy=y", attribute);
}

// Conservative opt-in fallback: preserve the complete source if a complex table is detected.
pub fn hasComplexTable(input: S) bool {
    var depth: usize = 0;
    var rest = input;
    while (std.mem.findScalar(u8, rest, '<')) |start| {
        rest = rest[start..];
        if (std.mem.startsWith(u8, rest, "<!--")) {
            const end = std.mem.find(u8, rest[4..], "-->") orelse break;
            rest = rest[end + 7 ..];
            continue;
        }
        const end = tagEnd(rest) orelse break;
        const closing = rest.len > 1 and rest[1] == '/';
        const body = rest[if (closing) @as(usize, 2) else 1..end];
        const name = word(body);
        if (!closing and matches(name, &.{ "script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes" })) {
            // Raw text may contain markup-looking bytes; do not treat them as tables.
            var raw = rest[end + 1 ..];
            while (std.mem.findScalar(u8, raw, '<')) |pos| {
                raw = raw[pos..];
                if (raw.len > name.len + 2 and raw[1] == '/' and eq(raw[2 .. 2 + name.len], name) and
                    (raw[2 + name.len] == '>' or std.ascii.isWhitespace(raw[2 + name.len])))
                {
                    const close_end = tagEnd(raw) orelse return false;
                    rest = raw[close_end + 1 ..];
                    break;
                }
                raw = raw[1..];
            } else return false;
            continue;
        }
        if (eq(name, "table")) {
            if (closing) {
                depth -|= 1;
            } else {
                if (depth > 0) return true;
                depth += 1;
            }
        } else if (depth > 0 and !closing and matches(name, &.{ "td", "th" })) {
            var tail = std.mem.trimStart(u8, body[name.len..], ws);
            while (tail.len > 0) {
                const key = word(tail);
                if (key.len == 0) break;
                tail = std.mem.trimStart(u8, tail[key.len..], ws);
                if (eq(key, "rowspan") or eq(key, "colspan")) return true;
                if (tail.len == 0 or tail[0] != '=') continue;
                tail = std.mem.trimStart(u8, tail[1..], ws);
                if (tail.len == 0) break;
                const quoted = tail[0] == '"' or tail[0] == 39;
                var i: usize = @intFromBool(quoted);
                while (i < tail.len and (if (quoted) tail[i] != tail[0] else !std.ascii.isWhitespace(tail[i]))) i += 1;
                if (quoted and i < tail.len) i += 1;
                tail = std.mem.trimStart(u8, tail[i..], ws);
            }
        }
        rest = rest[end + 1 ..];
    }
    return false;
}

test "complex table detection respects tag and attribute boundaries" {
    try std.testing.expect(!hasComplexTable("<table><tr><td title='rowspan'>colspan</td></tr></table>"));
    try std.testing.expect(!hasComplexTable("<!-- <table><td rowspan=2> -->"));
    try std.testing.expect(hasComplexTable("<TABLE><tr><td ROWSPAN='2'>x</td></tr></TABLE>"));
    try std.testing.expect(hasComplexTable("<table><tr><td><table></table></td></tr></table>"));
}

test "quoted attributes continue after closing quote" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = try attrs(arena.allocator(), "href='x' role='navigation' hidden");
    try std.testing.expectEqualStrings("x", a.href.?);
    try std.testing.expectEqualStrings("navigation", a.role);
    try std.testing.expect(a.hidden);
}

test "complex table detection ignores raw text markup" {
    try std.testing.expect(!hasComplexTable("<script>const x = '<table><td rowspan=2>';</script><p>Text</p>"));
    try std.testing.expect(!hasComplexTable("<textarea><table><td colspan=2></textarea>"));
    try std.testing.expect(hasComplexTable("<style>/* <table> */</style><table><tr><td colspan=2>x</td></tr></table>"));
}
