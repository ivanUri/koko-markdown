const std = @import("std");
const md = @import("root.zig");
const html = @import("html.zig");
/// Incremental fragment conversion. Buffers only unfinished lexical units.
/// Raw text elements are buffered until their closing tag. Limits are explicit.
pub const Stream = struct {
    renderer: md.Renderer,
    parser: html.Parser,
    pending: std.ArrayList(u8) = .empty,
    total: usize = 0,
    done: bool = false,
    failed: bool = false,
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
            // A complete tag is a safe boundary only outside raw-text elements.
            if (c == '>') try s.drain();
        }
    }
    fn drain(s: *Stream) !void {
        const p = s.pending.items;
        const boundary = safePrefix(p);
        if (boundary == 0) return;
        try s.parser.consume(&s.renderer, p[0..boundary]);
        const left = p.len - boundary;
        std.mem.copyForwards(u8, p[0..left], p[boundary..]);
        s.pending.items.len = left;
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
            i += 1;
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
