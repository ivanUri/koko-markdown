const std = @import("std");
const md = @import("root.zig");
const html = @import("html.zig");
/// Incremental fragment conversion. Buffers only unfinished lexical units.
/// Raw text elements are buffered until their closing tag. Limits are explicit.
pub const Stream = struct {
    const Blocked = enum { none, text, tag, comment, raw };
    renderer: md.Renderer,
    parser: html.Parser,
    pending: std.ArrayList(u8) = .empty,
    total: usize = 0,
    done: bool = false,
    failed: bool = false,
    blocked: Blocked = .none,
    max_token: usize = 16 * 1024 * 1024,
    pub fn init(a: std.mem.Allocator, w: *std.Io.Writer, options: md.Options) !Stream {
        if (options.extract_main or options.preserve_complex_html) return error.RequiresWholeDocument;
        return .{ .renderer = .{ .allocator = a, .writer = w, .options = options }, .parser = html.Parser.init(a) };
    }
    pub fn deinit(s: *Stream) void {
        const a = s.renderer.allocator;
        s.pending.deinit(a);
        s.parser.deinit(a);
        s.renderer.deinit();
    }
    pub fn feed(s: *Stream, chunk: []const u8) !void {
        if (s.done or s.failed) return error.StreamClosed;
        errdefer s.failed = true;
        if (chunk.len > s.renderer.options.max_input_bytes -| s.total) return error.InputTooLarge;
        s.total += chunk.len;
        for (chunk) |c| {
            if (s.pending.items.len >= s.max_token) return error.TokenTooLarge;
            try s.pending.append(s.renderer.allocator, c);
            if (s.shouldScan(c)) try s.drain();
        }
        // Flush ordinary text at feed boundaries while retaining incomplete
        // tags, entities and raw-text elements for the next chunk.
        if (s.blocked == .none or chunkContainsTerminator(chunk, s.blocked)) try s.drain();
    }
    fn drain(s: *Stream) !void {
        const p = s.pending.items;
        const boundary = safePrefix(p);
        if (boundary == 0) return;
        try s.parser.consume(&s.renderer, p[0..boundary]);
        const left = p.len - boundary;
        std.mem.copyForwards(u8, p[0..left], p[boundary..]);
        s.pending.items.len = left;
        s.blocked = classifyBlocked(s.pending.items);
    }

    fn shouldScan(s: *const Stream, c: u8) bool {
        return switch (s.blocked) {
            .none, .tag => c == '>' or s.pending.items.len == s.max_token,
            .text => (!std.ascii.isDigit(c) and c != '.' and c != ')') or s.pending.items.len == s.max_token,
            .comment => c == '>' or s.pending.items.len == s.max_token,
            .raw => (c == '/' and s.pending.items.len >= 2 and s.pending.items[s.pending.items.len - 2] == '<') or s.pending.items.len == s.max_token,
        };
    }
    pub fn finish(s: *Stream) !void {
        if (s.done or s.failed) return error.StreamClosed;
        errdefer s.failed = true;
        try s.parser.consume(&s.renderer, s.pending.items);
        try s.renderer.finish();
        s.done = true;
    }
};
fn safePrefix(p: []const u8) usize {
    var i: usize = 0;
    var safe: usize = 0;
    while (i < p.len) {
        if (p[i] != '<') {
            const end = std.mem.findScalarPos(u8, p, i, '<') orelse p.len;
            safe = safeTextEnd(p, i, end);
            if (safe != end) break;
            i = end;
            continue;
        }
        if (i + 1 >= p.len) break;
        if (std.mem.startsWith(u8, p[i..], "<!--")) {
            const end = std.mem.find(u8, p[i + 4 ..], "-->") orelse break;
            i += end + 7;
            safe = i;
            continue;
        }
        if (!std.ascii.isAlphabetic(p[i + 1]) and p[i + 1] != '/' and p[i + 1] != '!' and p[i + 1] != '?') {
            i += 1;
            continue;
        }
        var j = i + 1;
        var quote: u8 = 0;
        while (j < p.len) : (j += 1) {
            const c = p[j];
            if (quote != 0) {
                if (c == quote) quote = 0;
            } else if (c == '"' or c == 39) quote = c else if (c == '>') break;
        }
        if (j == p.len) break;
        const body = p[i + 1 .. j];
        var raw: ?[]const u8 = null;
        for ([_][]const u8{ "script", "style", "xmp", "iframe", "noembed", "noframes", "textarea", "title" }) |tag| {
            if (body.len >= tag.len and std.ascii.eqlIgnoreCase(body[0..tag.len], tag) and (body.len == tag.len or std.ascii.isWhitespace(body[tag.len]))) {
                raw = tag;
                break;
            }
        }
        if (raw) |tag| {
            var found = false;
            var k = j + 1;
            while (k < p.len) : (k += 1) {
                if (p.len - k < tag.len + 3) break;
                if (p[k] == '<' and p[k + 1] == '/' and std.ascii.eqlIgnoreCase(p[k + 2 ..][0..tag.len], tag) and (p[k + 2 + tag.len] == '>' or std.ascii.isWhitespace(p[k + 2 + tag.len]))) {
                    j = std.mem.findScalarPos(u8, p, k + 2 + tag.len, '>') orelse break;
                    found = true;
                    break;
                }
            }
            if (!found) break;
        }
        i = j + 1;
        safe = i;
    }
    return safe;
}

fn safeTextEnd(p: []const u8, start: usize, end: usize) usize {
    var amp: ?usize = null;
    var i = start;
    while (i < end) : (i += 1) {
        if (p[i] == '&') amp = i;
        if (p[i] == ';') amp = null;
    }
    if (amp) |at| {
        const tail = p[at + 1 .. end];
        if (tail.len <= 34 and (tail.len == 0 or (tail[0] == '#' or std.ascii.isAlphabetic(tail[0])))) return at;
    }
    // Renderer.text needs one byte of look-ahead before escaping a numeric
    // ordered-list marker. Retain a trailing line-start digit run so a later
    // chunk containing ".", ")" or ordinary text cannot change the output.
    var digits = end;
    while (digits > start and std.ascii.isDigit(p[digits - 1])) : (digits -= 1) {}
    if (digits == start and digits != end) return start;
    if (end > start and (p[end - 1] == '.' or p[end - 1] == ')')) {
        var marker = end - 1;
        while (marker > start and std.ascii.isDigit(p[marker - 1])) : (marker -= 1) {}
        if (marker == start and marker != end - 1) return start;
    }
    return end;
}

fn chunkContainsTerminator(chunk: []const u8, blocked: Stream.Blocked) bool {
    return switch (blocked) {
        .none => true,
        .text => {
            for (chunk) |c| {
                if (!std.ascii.isDigit(c) and c != '.' and c != ')') return true;
            }
            return false;
        },
        .tag => std.mem.findScalar(u8, chunk, '>') != null,
        .comment => std.mem.indexOf(u8, chunk, "-->") != null,
        .raw => std.mem.indexOf(u8, chunk, "</") != null,
    };
}

fn classifyBlocked(p: []const u8) Stream.Blocked {
    if (p.len == 0) return .none;
    var digit_end: usize = 0;
    while (digit_end < p.len and std.ascii.isDigit(p[digit_end])) : (digit_end += 1) {}
    if (p[0] != '<') {
        if (digit_end == p.len or (digit_end > 0 and digit_end + 1 == p.len and (p[digit_end] == '.' or p[digit_end] == ')'))) return .text;
        return .none;
    }
    if (std.mem.startsWith(u8, p, "<!--") and std.mem.indexOf(u8, p[4..], "-->") == null) return .comment;
    const end = std.mem.findScalar(u8, p, '>') orelse return .tag;
    const body = p[1..end];
    const name_end = std.mem.findAny(u8, body, " \t\r\n/") orelse body.len;
    const name = body[0..name_end];
    for ([_][]const u8{ "script", "style", "xmp", "iframe", "noembed", "noframes", "textarea", "title" }) |raw| {
        if (!std.ascii.eqlIgnoreCase(name, raw)) continue;
        var k = end + 1;
        while (k < p.len) : (k += 1) {
            if (p[k] != '<' or k + 2 >= p.len or p[k + 1] != '/') continue;
            if (p.len - (k + 2) < raw.len) break;
            if (!std.ascii.eqlIgnoreCase(p[k + 2 .. k + 2 + raw.len], raw)) continue;
            const after = k + 2 + raw.len;
            if (after < p.len and (p[after] == '>' or std.ascii.isWhitespace(p[after]))) return .none;
        }
        return .raw;
    }
    return .none;
}
test "all two chunk boundaries" {
    const a = std.testing.allocator;
    const input = "<p>A &amp; <b>B</b></p><!-- x > y --><script>x < y</script><p>C</p>";
    const expected = try md.convert(a, input, .{});
    defer a.free(expected);
    for (0..input.len + 1) |i| {
        var out: std.Io.Writer.Allocating = .init(a);
        defer out.deinit();
        var stream = try Stream.init(a, &out.writer, .{});
        defer stream.deinit();
        try stream.feed(input[0..i]);
        try stream.feed(input[i..]);
        try stream.finish();
        try std.testing.expectEqualStrings(expected, out.written());
    }
}

test "raw text remains buffered until complete close" {
    try std.testing.expectEqual(@as(usize, 0), safePrefix("<textarea>a > b"));
    try std.testing.expectEqual(@as(usize, 24), safePrefix("<textarea>a>b</textarea>"));
}
test "stream emits completed tags before finish" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
    defer stream.deinit();
    try stream.feed("<p>Hello</p>");
    try std.testing.expectEqualStrings("Hello", out.written());
    try stream.finish();
}

test "stream flushes large plain text and preserves split entities" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
    defer stream.deinit();
    stream.max_token = 8;
    try stream.feed("abcdefghij");
    try std.testing.expectEqualStrings("abcdefghij", out.written());
    try stream.feed("A &am");
    try std.testing.expectEqualStrings("abcdefghijA", out.written());
    try stream.feed("p; B");
    try stream.finish();
    try std.testing.expectEqualStrings("abcdefghijA & B", out.written());
}

test "stream chunking preserves numeric punctuation lookahead" {
    const input = "123.abc";
    const expected = try md.convert(std.testing.allocator, input, .{});
    defer std.testing.allocator.free(expected);
    for (0..input.len + 1) |split| {
        var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer out.deinit();
        var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
        defer stream.deinit();
        try stream.feed(input[0..split]);
        try stream.feed(input[split..]);
        try stream.finish();
        try std.testing.expectEqualStrings(expected, out.written());
    }
}
