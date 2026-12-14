const std = @import("std");
const md = @import("root.zig");
const html = @import("html.zig");
/// Incremental fragment conversion. Buffers only unfinished lexical units.
/// Raw text elements are buffered until their closing tag. Limits are explicit.
pub const Stream = struct {
    const Blocked = enum { none, text, tag, comment, raw };
    const RawOmit = enum { script, style, iframe, noembed, noframes };
    renderer: md.Renderer,
    parser: html.Parser,
    pending: std.ArrayList(u8) = .empty,
    raw_omit: ?RawOmit = null,
    raw_candidate: [64]u8 = undefined,
    raw_candidate_len: usize = 0,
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
        var offset: usize = 0;
        while (offset < chunk.len) {
            if (s.raw_omit != null) {
                offset += try s.consumeOmitted(chunk[offset..]);
                continue;
            }
            const c = chunk[offset];
            if (s.pending.items.len >= s.max_token) return error.TokenTooLarge;
            try s.pending.append(s.renderer.allocator, c);
            if (s.shouldScan(c)) try s.drain();
            offset += 1;
        }
        // Flush ordinary text at feed boundaries while retaining incomplete
        // tags, entities and raw-text elements for the next chunk.
        if (s.blocked == .none or chunkContainsTerminator(chunk, s.blocked)) try s.drain();
    }
    fn drain(s: *Stream) !void {
        const p = s.pending.items;
        const boundary = safePrefix(p);
        if (boundary == 0) {
            s.blocked = classifyBlocked(p);
            return;
        }
        const omit = rawOmitOpening(p[0..boundary]);
        try s.parser.consume(&s.renderer, p[0..boundary]);
        const left = p.len - boundary;
        if (omit) |tag| {
            // The parser has consumed the opening tag. Discard the raw body
            // incrementally; only a bounded candidate for the closing tag is
            // retained, so script/style contents cannot exhaust memory.
            const rest = p[boundary..][0..left];
            s.pending.items.len = 0;
            s.raw_omit = tag;
            const consumed = try s.consumeOmitted(rest);
            if (consumed < rest.len) try s.pending.appendSlice(s.renderer.allocator, rest[consumed..]);
        } else {
            std.mem.copyForwards(u8, p[0..left], p[boundary..]);
            s.pending.items.len = left;
        }
        s.blocked = if (s.raw_omit != null) .raw else classifyBlocked(s.pending.items);
    }

    fn consumeOmitted(s: *Stream, bytes: []const u8) !usize {
        for (bytes, 0..) |byte, i| if (try s.consumeOmittedByte(byte)) return i + 1;
        return bytes.len;
    }

    fn consumeOmittedByte(s: *Stream, byte: u8) !bool {
        const tag = s.raw_omit orelse return false;
        if (s.raw_candidate_len == s.raw_candidate.len) {
            s.raw_candidate_len = 0;
        }
        s.raw_candidate[s.raw_candidate_len] = byte;
        s.raw_candidate_len += 1;
        const candidate = s.raw_candidate[0..s.raw_candidate_len];
        if (candidate.len == 1) {
            if (byte != '<') s.raw_candidate_len = 0;
            return false;
        }
        if (candidate.len == 2 and candidate[1] != '/') {
            s.raw_candidate_len = if (byte == '<') 1 else 0;
            if (byte == '<') s.raw_candidate[0] = '<';
            return false;
        }
        const name = rawOmitName(tag);
        if (candidate.len < name.len + 2) {
            if (!std.ascii.eqlIgnoreCase(candidate[2..], name[0 .. candidate.len - 2])) {
                s.raw_candidate_len = if (byte == '<') 1 else 0;
                if (byte == '<') s.raw_candidate[0] = '<';
            }
            return false;
        }
        if (!std.ascii.eqlIgnoreCase(candidate[2 .. 2 + name.len], name)) {
            s.raw_candidate_len = if (byte == '<') 1 else 0;
            if (byte == '<') s.raw_candidate[0] = '<';
            return false;
        }
        if (candidate.len == name.len + 2) return false;
        const suffix = candidate[name.len + 2 ..];
        if (byte == '>') {
            try s.parser.consume(&s.renderer, candidate);
            s.raw_candidate_len = 0;
            s.raw_omit = null;
            return true;
        }
        for (suffix) |c| if (!std.ascii.isWhitespace(c)) {
            s.raw_candidate_len = if (byte == '<') 1 else 0;
            if (byte == '<') s.raw_candidate[0] = '<';
            return false;
        };
        return false;
    }

    fn shouldScan(s: *const Stream, c: u8) bool {
        return switch (s.blocked) {
            .none, .tag => c == '>' or s.pending.items.len == s.max_token,
            .text => (!std.ascii.isDigit(c) and c != '.' and c != ')') or s.pending.items.len == s.max_token,
            .comment => c == '>' or s.pending.items.len == s.max_token,
            .raw => c == '>' or s.pending.items.len == s.max_token,
        };
    }
    pub fn finish(s: *Stream) !void {
        if (s.done or s.failed) return error.StreamClosed;
        errdefer s.failed = true;
        if (s.raw_omit != null) {
            s.pending.items.len = 0;
            s.raw_candidate_len = 0;
            s.raw_omit = null;
        } else try s.parser.consume(&s.renderer, s.pending.items);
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
            safe = if (end < p.len) end else safeTextEnd(p, i, end);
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
            if (!found) {
                // script/style-like elements are suppressed by the renderer;
                // once their opening tag is complete, no body bytes need to
                // remain buffered merely to find the closing tag.
                if (rawOmitTag(tag) != null) return j + 1;
                break;
            }
        }
        i = j + 1;
        safe = i;
    }
    return safe;
}

fn rawOmitName(tag: Stream.RawOmit) []const u8 {
    return switch (tag) {
        .script => "script",
        .style => "style",
        .iframe => "iframe",
        .noembed => "noembed",
        .noframes => "noframes",
    };
}

fn rawOmitTag(name: []const u8) ?Stream.RawOmit {
    if (std.ascii.eqlIgnoreCase(name, "script")) return .script;
    if (std.ascii.eqlIgnoreCase(name, "style")) return .style;
    if (std.ascii.eqlIgnoreCase(name, "iframe")) return .iframe;
    if (std.ascii.eqlIgnoreCase(name, "noembed")) return .noembed;
    if (std.ascii.eqlIgnoreCase(name, "noframes")) return .noframes;
    return null;
}

fn rawOmitOpening(p: []const u8) ?Stream.RawOmit {
    if (p.len < 3 or p[0] != '<' or p[1] == '/') return null;
    const end = p.len - 1;
    if (p[end] != '>') return null;
    const body = p[1..end];
    const name_end = std.mem.findAny(u8, body, " \t\r\n/") orelse body.len;
    return rawOmitTag(body[0..name_end]);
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
        if (tail.len <= 34) {
            var possible = true;
            for (tail, 0..) |c, index| {
                if (!std.ascii.isAlphanumeric(c) and !(index == 0 and c == '#')) {
                    possible = false;
                    break;
                }
            }
            if (possible) return at;
        }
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

test "streaming matches one-shot across practical chunk sizes" {
    const input = "<h1>A &amp; B</h1><p>text <a href='x'>link</a></p><script>ignored <tag> and &amp;</script><style>ignored</style><textarea>A &amp; B</textarea><title>T</title><xmp>x < y</xmp><ul><li>one<li>two</ul>";
    const expected = try md.convert(std.testing.allocator, input, .{});
    defer std.testing.allocator.free(expected);
    for ([_]usize{ 1, 2, 3, 7, 16, 64 }) |chunk_size| {
        var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer out.deinit();
        var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
        defer stream.deinit();
        var offset: usize = 0;
        while (offset < input.len) {
            const end = @min(input.len, offset + chunk_size);
            try stream.feed(input[offset..end]);
            offset = end;
        }
        try stream.finish();
        try std.testing.expectEqualStrings(expected, out.written());
    }
}

test "stream discards large omitted raw text without token buffering" {
    var body: [128 * 1024]u8 = undefined;
    @memset(&body, 'x');
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
    defer stream.deinit();
    stream.max_token = 32;
    try stream.feed("<script>");
    try stream.feed(&body);
    try stream.feed("</scr");
    try stream.feed("ipt><p>kept</p>");
    try stream.finish();
    try std.testing.expectEqualStrings("kept", out.written());
}

test "raw close is emitted at the closing delimiter" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
    defer stream.deinit();
    try stream.feed("<textarea>hello</textarea");
    try stream.feed(">");
    try std.testing.expectEqualStrings("hello", out.written());
    try stream.finish();
}

test "omitted raw opening with quoted delimiter" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var stream = try Stream.init(std.testing.allocator, &out.writer, .{});
    defer stream.deinit();
    try stream.feed("<script data-x=\">\">");
    try stream.feed("discard</script><p>keep</p>");
    try stream.finish();
    try std.testing.expectEqualStrings("keep", out.written());
}

test "stream flushes text before markup after incomplete entity" {
    const a = std.testing.allocator;
    const input = "<p>A &unknown<b>B</b></p>";
    const expected = try md.convert(a, input, .{});
    defer a.free(expected);
    for (0..input.len + 1) |split| {
        var out: std.Io.Writer.Allocating = .init(a);
        defer out.deinit();
        var stream = try Stream.init(a, &out.writer, .{});
        defer stream.deinit();
        try stream.feed(input[0..split]);
        try stream.feed(input[split..]);
        try stream.finish();
        try std.testing.expectEqualStrings(expected, out.written());
    }
}
