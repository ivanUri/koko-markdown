const std = @import("std");
const html = @import("html.zig");
const S = []const u8;
const Allocator = std.mem.Allocator;
pub const Options = struct {
    mode: enum { standard, ai } = .standard,
    heading_style: enum { atx, setext } = .atx,
    bullet: enum { dash, star, plus } = .dash,
    links: enum { inline_link, text } = .inline_link,
    include_images: bool = true,
    max_input_bytes: usize = 64 * 1024 * 1024,
    max_literal_bytes: usize = 16 * 1024 * 1024,
    safe_links: bool = false,
    extract_main: bool = false,
    preserve_complex_html: bool = false,
    max_depth: usize = 512,
    base_url: ?S = null,
    skip: ?*const fn (S) bool = null,
    rule: ?*const fn (S, Attributes) Rule = null,
};
pub const Rule = enum { default, omit, paragraph, strong, emphasis, code };
pub const Alignment = enum { none, left, right, center };
pub const Attributes = struct { rowspan: usize = 1, colspan: usize = 1, role: S = "", alignment: Alignment = .none, checked: bool = false, checkbox: bool = false, hidden: bool = false, aria_hidden: bool = false, href: ?S = null, src: ?S = null, alt: S = "", class: S = "", start: usize = 1 };
const Tag = enum {
    input,
    h1,
    h2,
    h3,
    h4,
    h5,
    h6,
    p,
    div,
    article,
    section,
    header,
    main,
    nav,
    footer,
    aside,
    head,
    script,
    style,
    template,
    noscript,
    strong,
    b,
    em,
    i,
    del,
    s,
    strike,
    a,
    img,
    br,
    hr,
    ol,
    ul,
    li,
    blockquote,
    pre,
    code,
    table,
    tr,
    th,
    td,
    other,
    fn from(name: S) Tag {
        for (std.meta.tags(Tag)) |t| if (std.ascii.eqlIgnoreCase(name, @tagName(t))) return t;
        return .other;
    }
};
const Level = struct { rowspan: usize = 1, cursor: usize = 0, spans: ?*[256]u16 = null, colspan: usize = 1, tag: Tag, next: usize = 1, href: ?[]u8 = null, columns: std.ArrayList(Alignment) = .empty, first: bool = true };
/// One renderer per document. DOM callers supply already decoded text and balanced events.
pub const Renderer = struct {
    allocator: Allocator,
    writer: *std.Io.Writer,
    options: Options = .{},
    stack: std.ArrayList(Level) = .empty,
    pending: usize = 0,
    space: bool = false,
    started: bool = false,
    after_marker: bool = false,
    suppressed: usize = 0,
    quotes: usize = 0,
    lists: usize = 0,
    literal: ?Tag = null,
    literal_depth: usize = 0,
    line_digits: bool = false,
    content: std.Io.Writer.Allocating = undefined,
    language: [64]u8 = undefined,
    lang_len: usize = 0,

    pub fn deinit(r: *Renderer) void {
        for (r.stack.items) |*l| {
            if (l.href) |h| r.allocator.free(h);
            l.columns.deinit(r.allocator);
            if (l.spans) |spans| r.allocator.destroy(spans);
        }
        r.stack.deinit(r.allocator);
        if (r.literal != null) r.content.deinit();
    }
    fn line(r: *Renderer, n: usize) void {
        r.pending = @max(n, r.pending);
        r.line_digits = false;
        r.space = false;
    }
    fn flush(r: *Renderer) !void {
        if (r.started) {
            if (r.pending > 0) {
                for (0..r.pending) |i| {
                    try r.writer.writeByte('\n');
                    if (i + 1 < r.pending and r.quotes > 0) {
                        for (0..r.quotes - 1) |_| try r.writer.writeAll("> ");
                        try r.writer.writeByte('>');
                    }
                }
            } else if (r.space) try r.writer.writeByte(' ');
        }
        if (!r.started or r.pending > 0) for (0..r.quotes) |_| try r.writer.writeAll("> ");
        r.started = true;
        r.after_marker = false;
        r.pending = 0;
        r.space = false;
    }
    fn put(r: *Renderer, s: S) !void {
        try r.flush();
        try r.writer.writeAll(s);
    }

    fn hexDigit(c: u8) ?u8 {
        if (std.ascii.isDigit(c)) return c - '0';
        if (c >= 'a' and c <= 'f') return c - 'a' + 10;
        if (c >= 'A' and c <= 'F') return c - 'A' + 10;
        return null;
    }

    fn allowedLinkScheme(value: S) bool {
        const colon = std.mem.findScalar(u8, value, ':') orelse return true;
        if (colon == 0) return false;
        if (std.mem.findAny(u8, value[0..colon], "/?#") != null) return true;
        var scheme: [64]u8 = undefined;
        if (colon > scheme.len) return false;
        var len: usize = 0;
        var i: usize = 0;
        while (i < colon) : (i += 1) {
            const c = value[i];
            if (c <= 0x20 or c == 0x7f) return false;
            if (c == '%') {
                if (i + 2 >= colon) return false;
                const hi = hexDigit(value[i + 1]) orelse return false;
                const lo = hexDigit(value[i + 2]) orelse return false;
                scheme[len] = (hi << 4) | lo;
                i += 2;
            } else scheme[len] = c;
            len += 1;
        }
        return std.ascii.eqlIgnoreCase(scheme[0..len], "http") or
            std.ascii.eqlIgnoreCase(scheme[0..len], "https") or
            std.ascii.eqlIgnoreCase(scheme[0..len], "mailto");
    }
    fn find(r: *Renderer, t: Tag) ?*Level {
        var i = r.stack.items.len;
        while (i > 0) {
            i -= 1;
            if (r.stack.items[i].tag == t) return &r.stack.items[i];
        }
        return null;
    }
    pub fn text(r: *Renderer, s: S) !void {
        if (r.suppressed > 0) return;
        if (r.literal != null) {
            if (s.len > r.options.max_literal_bytes -| r.content.written().len) return error.LiteralTooLarge;
            return r.content.writer.writeAll(s);
        }
        for (s, 0..) |c, i| {
            if (std.ascii.isWhitespace(c)) {
                r.line_digits = false;
                if (r.pending == 0 and r.started and !r.after_marker) r.space = true;
                continue;
            }
            const bol = !r.started or r.pending > 0;
            const ordered = r.line_digits and (c == '.' or c == ')') and (i + 1 == s.len or std.ascii.isWhitespace(s[i + 1]));
            r.line_digits = (bol or r.line_digits) and std.ascii.isDigit(c);
            try r.flush();
            if (ordered or c == '!' or c == '~' or (bol and c == '=') or std.mem.findScalar(u8, "\\`*_[]<>|", c) != null or c == '#' or (bol and std.mem.findScalar(u8, "+-", c) != null)) try r.writer.writeByte('\\');
            try r.writer.writeByte(c);
        }
    }
    fn destination(r: *Renderer, raw: S) !void {
        var tmp: std.Io.Writer.Allocating = .init(r.allocator);
        defer tmp.deinit();
        var value = std.mem.trim(u8, raw, " \r\n\t");
        if (r.options.base_url) |base| {
            const uri = std.Uri.parse(base) catch return error.InvalidBaseUrl;
            const doubled = try std.math.mul(usize, 2, value.len);
            const capacity = try std.math.add(usize, try std.math.add(usize, base.len, doubled), 8);
            const buf = try r.allocator.alloc(u8, capacity);
            defer r.allocator.free(buf);
            @memcpy(buf[0..value.len], value);
            var rest = buf;
            if (std.Uri.resolveInPlace(uri, value.len, &rest)) |resolved| {
                try tmp.writer.print("{f}", .{resolved});
                value = tmp.written();
            } else |_| {}
        }
        if (r.options.safe_links) {
            if (!allowedLinkScheme(value)) value = "#";
        }
        try r.writer.writeAll("](");
        for (value) |c| switch (c) {
            ' ', '(', ')', '<', '>', '\\', 0...31 => try r.writer.print("%{X:0>2}", .{c}),
            else => try r.writer.writeByte(c),
        };
        try r.writer.writeByte(')');
    }
    pub fn open(r: *Renderer, name: S, a: Attributes) !void {
        const rule = if (r.options.rule) |callback| callback(name, a) else .default;
        const tag: Tag = switch (rule) {
            .default, .omit => Tag.from(name),
            .paragraph => .p,
            .strong => .strong,
            .emphasis => .em,
            .code => .code,
        };
        if (r.stack.items.len >= r.options.max_depth) return error.NestingTooDeep;
        try r.stack.append(r.allocator, .{ .tag = tag, .next = a.start, .rowspan = @max(1, @min(a.rowspan, 256)), .colspan = @max(1, @min(a.colspan, 256)) });
        if (r.suppressed > 0 or rule == .omit or a.hidden or tag == .script or tag == .style or tag == .head or tag == .template or tag == .noscript or
            (r.options.mode == .ai and (a.aria_hidden or tag == .nav or tag == .footer or tag == .aside or std.ascii.eqlIgnoreCase(a.role, "navigation") or std.ascii.eqlIgnoreCase(a.role, "banner") or std.ascii.eqlIgnoreCase(a.role, "contentinfo") or std.ascii.eqlIgnoreCase(a.role, "complementary") or std.ascii.eqlIgnoreCase(a.role, "search"))) or (if (r.options.skip) |skip| skip(name) else false))
        {
            r.suppressed += 1;
            return;
        }
        if (r.literal != null) {
            if (tag == .code and r.literal == .pre) {
                var classes = std.mem.tokenizeAny(u8, a.class, " \t\r\n");
                while (classes.next()) |class| {
                    if (!std.mem.startsWith(u8, class, "language-")) continue;
                    for (class[9..]) |c| {
                        if (r.lang_len == 64 or !(std.ascii.isAlphanumeric(c) or c == '+' or c == '-' or c == '_')) break;
                        r.language[r.lang_len] = c;
                        r.lang_len += 1;
                    }
                    break;
                }
            }
            if (tag == .br) {
                if (r.content.written().len >= r.options.max_literal_bytes) return error.LiteralTooLarge;
                try r.content.writer.writeByte('\n');
            }
            return;
        }
        switch (tag) {
            .h1, .h2, .h3, .h4, .h5, .h6 => {
                r.line(2);
                if (r.options.heading_style == .setext and (tag == .h1 or tag == .h2)) return;
                try r.put("######"[0 .. name[1] - '0']);
                r.space = true;
            },
            .p, .div, .article, .section, .main, .header, .nav, .aside, .footer => if (r.lists == 0 and r.find(.tr) == null) r.line(2),
            .strong, .b => try r.put("**"),
            .i, .em => try r.put("*"),
            .del, .s, .strike => try r.put("~~"),
            .br => if (r.find(.tr) != null) {
                try r.put("<br>");
            } else {
                try r.put("  ");
                r.line(1);
            },
            .hr => {
                r.line(2);
                try r.put("---");
                r.line(2);
            },
            .a => if (if (r.options.links == .text) null else a.href) |h| {
                r.stack.items[r.stack.items.len - 1].href = try r.allocator.dupe(u8, h);
                try r.put("[");
            },
            .input => if (a.checkbox and r.find(.li) != null) {
                try r.put(if (a.checked) "[x]" else "[ ]");
                r.space = true;
            },
            .img => if (r.options.include_images) {
                if (a.src) |src| {
                    try r.put("![");
                    try r.text(a.alt);
                    r.space = false;
                    try r.destination(src);
                }
            },
            .ol, .ul => {
                r.line(if (r.lists == 0) 2 else 1);
                r.lists += 1;
            },
            .li => {
                r.line(1);
                try r.flush();
                if (r.lists > 1) try r.writer.splatByteAll(' ', 4 * (r.lists - 1));
                var i = r.stack.items.len;
                while (i > 0) {
                    i -= 1;
                    const parent = &r.stack.items[i];
                    if (parent.tag == .ul) break;
                    if (parent.tag == .ol) {
                        try r.writer.print("{d}.", .{parent.next});
                        parent.next +|= 1;
                        r.space = true;
                        return;
                    }
                }
                try r.put(switch (r.options.bullet) {
                    .dash => "-",
                    .star => "*",
                    .plus => "+",
                });
                r.space = true;
            },
            .blockquote => {
                r.line(2);
                r.quotes += 1;
            },
            .pre, .code => {
                r.literal = tag;
                r.literal_depth = r.stack.items.len;
                r.content = .init(r.allocator);
                r.lang_len = 0;
            },
            .table => {
                const spans = try r.allocator.create([256]u16);
                spans.* = @splat(0);
                r.stack.items[r.stack.items.len - 1].spans = spans;
                r.line(2);
            },
            .tr => {
                if (r.find(.table)) |table| table.cursor = 0;
                r.line(1);
                try r.put("|");
            },
            .td, .th => {
                try r.skipSpans();
                if (r.find(.table)) |table| {
                    const width = @max(1, @min(a.colspan, 256));
                    const spans = table.spans.?;
                    if (width > spans.len -| table.cursor) return error.TableTooWide;
                    const end = table.cursor + width;
                    // Reject overlapping cells rather than silently overwrite active row spans.
                    for (spans[table.cursor..end]) |span| {
                        if (span != 0) return error.OverlappingTableCells;
                    }
                    for (spans[table.cursor..end]) |*span| span.* = @intCast(@max(1, @min(a.rowspan, 256)));
                    table.cursor +|= width;
                }
                if (r.find(.tr)) |row| {
                    const width = @max(1, @min(a.colspan, 256));
                    if (width > 256 -| row.columns.items.len) return error.TableTooWide;
                    for (0..width) |_| try row.columns.append(r.allocator, a.alignment);
                }
                r.space = true;
            },
            else => {},
        }
        switch (tag) {
            .strong, .b, .i, .em, .del, .s, .strike => r.after_marker = true,
            .a => if (a.href != null and r.options.links != .text) {
                r.after_marker = true;
            },
            else => {},
        }
    }
    fn skipSpans(r: *Renderer) !void {
        if (r.find(.table)) |table| {
            const spans = table.spans orelse return;
            while (table.cursor < spans.len and spans[table.cursor] > 0) {
                table.cursor += 1;
                if (r.find(.tr)) |row| {
                    if (row.columns.items.len >= 256) return error.TableTooWide;
                    try row.columns.append(r.allocator, .none);
                }
                try r.put("  |");
            }
        }
    }
    fn emitCode(r: *Renderer, t: Tag) !void {
        const s = r.content.written();
        if (t == .code and s.len == 0) return;
        var n: usize = if (t == .pre) 3 else 1;
        var run: usize = 0;
        for (s) |c| {
            run = if (c == '`') run + 1 else 0;
            n = @max(n, run + 1);
        }
        if (t == .pre) r.line(2);
        try r.flush();
        try r.writer.splatByteAll('`', n);
        const pad = t == .code and s.len > 0 and (s[0] == '`' or s[s.len - 1] == '`' or (s[0] == ' ' and s[s.len - 1] == ' ' and std.mem.trim(u8, s, " ").len != 0));
        if (t == .pre) {
            try r.writer.writeAll(r.language[0..r.lang_len]);
            try r.writer.writeByte('\n');
        } else if (pad) try r.writer.writeByte(' ');
        if (t == .code) {
            for (s) |c| {
                if (c == '|' and r.find(.tr) != null) try r.writer.writeByte('\\');
                try r.writer.writeByte(if (c == '\n' or c == '\r') ' ' else c);
            }
        } else if (r.quotes > 0) {
            var lines = std.mem.splitScalar(u8, s, '\n');
            while (lines.next()) |part| {
                if (part.len == 0 and lines.index == null) break;
                for (0..r.quotes) |_| try r.writer.writeAll("> ");
                try r.writer.writeAll(part);
                if (lines.index != null) try r.writer.writeByte('\n');
            }
        } else try r.writer.writeAll(s);
        if (t == .pre and !std.mem.endsWith(u8, s, "\n")) try r.writer.writeByte('\n');
        if (t == .pre) for (0..r.quotes) |_| try r.writer.writeAll("> ");
        if (pad) try r.writer.writeByte(' ');
        try r.writer.splatByteAll('`', n);
        if (t == .pre) r.line(2);
    }
    pub fn close(r: *Renderer) !void {
        var l = r.stack.pop() orelse return error.UnbalancedEvents;
        defer l.columns.deinit(r.allocator);
        defer if (l.spans) |spans| r.allocator.destroy(spans);
        defer if (l.href) |h| r.allocator.free(h);
        if (r.suppressed > 0) {
            r.suppressed -= 1;
            return;
        }
        if (r.literal) |t| {
            if (r.stack.items.len + 1 == r.literal_depth) {
                try r.emitCode(t);
                r.content.deinit();
                r.literal = null;
            }
            return;
        }
        const trailing = r.space;
        const inline_close = switch (l.tag) {
            .b, .strong, .em, .i, .del, .s, .strike, .a => true,
            else => false,
        };
        if (inline_close) r.space = false;
        switch (l.tag) {
            .b, .strong => try r.put("**"),
            .em, .i => try r.put("*"),
            .del, .s, .strike => try r.put("~~"),
            .a => if (l.href) |h| {
                try r.destination(h);
            },
            .ul, .ol => {
                r.lists -= 1;
                r.line(if (r.lists == 0) 2 else 1);
            },
            .li => r.line(1),
            .blockquote => {
                r.quotes -= 1;
                r.line(2);
            },
            .td, .th => {
                try r.put(" |");
                for (1..l.colspan) |_| try r.put("  |");
            },
            .tr => {
                try r.skipSpans();
                if (r.find(.table)) |table| for (table.spans.?) |*span| {
                    span.* -|= 1;
                };
                if (r.find(.table)) |table| if (table.first) {
                    table.first = false;
                    r.line(1);
                    try r.put("|");
                    for (l.columns.items) |alignment| try r.put(switch (alignment) {
                        .left => " :--- |",
                        .right => " ---: |",
                        .center => " :---: |",
                        .none => " --- |",
                    });
                };
                r.line(1);
            },
            .h1, .h2 => {
                if (r.options.heading_style == .setext and r.pending == 0) {
                    r.line(1);
                    try r.put(if (l.tag == .h1) "===" else "---");
                }
                r.line(2);
            },
            .table, .h3, .h4, .h5, .h6, .p, .div, .article, .section, .main, .header, .footer, .nav, .aside => if (r.lists == 0 and r.find(.tr) == null) r.line(2),
            else => {},
        }
        if (r.pending == 0 and inline_close) r.space = trailing;
    }
    pub fn finish(r: *Renderer) !void {
        while (r.stack.items.len > 0) try r.close();
    }
};
pub fn convertToWriter(allocator: Allocator, input: S, w: *std.Io.Writer, options: Options) !void {
    if (input.len > options.max_input_bytes) return error.InputTooLarge;
    if (options.preserve_complex_html and html.hasComplexTable(input)) return w.writeAll(input);
    var r: Renderer = .{ .allocator = allocator, .writer = w, .options = options };
    defer r.deinit();
    try html.parse(&r, if (options.mode == .ai and options.extract_main) @import("extract.zig").select(input) else input);
    try r.finish();
}
pub fn convert(allocator: Allocator, input: S, options: Options) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    convertToWriter(allocator, input, &out.writer, options) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    return out.toOwnedSlice();
}
fn check(input: S, expected: S, opts: Options) !void {
    const a = std.testing.allocator;
    const got = try convert(a, input, opts);
    defer a.free(got);
    try std.testing.expectEqualStrings(expected, got);
}
test "paragraphs" {
    try check("<h1>Hello</h1><p>Hi <b>Zig</b> &amp; &#x1f600;</p>", "# Hello\n\nHi **Zig** & 😀", .{});
}
test "resolve relative link and decode attributes" {
    try check("<a href='../x?a=1&amp;b=2'>Go</a>", "[Go](https://example.org/x?a=1&b=2)", .{ .base_url = "https://example.org/a/b" });
}
test "ai filter and raw text" {
    try check("<NAV>Home</NAV><script>if(x<y){}</script><article>Đọc <em>ngay</em></article><footer>End</footer>", "Đọc *ngay*", .{ .mode = .ai });
}
test "lists" {
    try check("<ol start=2><li>A<ul><li>B</li></ul></li><li>C</li></ol>", "2. A\n    - B\n3. C", .{});
}
test "table" {
    try check("<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>x|y</td></tr></table>", "| A | B |\n| --- | --- |\n| 1 | x\\|y |", .{});
}
test "code" {
    try check("<pre><code class='language-zig'>a &lt; b\n```</code></pre>", "````zig\na < b\n```\n````", .{});
}
test "images" {
    try check("<img alt='a &amp; b' src='pic(2).jpg'>", "![a & b](pic%282%29.jpg)", .{});
    try check("<img src='x'>", "", .{ .include_images = false });
}
test "unclosed and comments" {
    try check("<!-- x --><blockquote><p>Hi <b>there", "> Hi **there**", .{});
}
test "DOM input" {
    var w: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer w.deinit();
    var r: Renderer = .{ .allocator = std.testing.allocator, .writer = &w.writer };
    defer r.deinit();
    try r.open("p", .{});
    try r.text("A & B");
    try r.close();
    try r.finish();
    try std.testing.expectEqualStrings("A & B", w.written());
}
test "depth bound" {
    var buf: [513 * 5]u8 = undefined;
    for (0..513) |i| @memcpy(buf[i * 5 ..][0..5], "<div>");
    try std.testing.expectError(error.NestingTooDeep, convert(std.testing.allocator, &buf, .{}));
}
test "inline whitespace and wrapping" {
    try check("<p>Hi <b> there </b>World</p>\n<p>Done</p>", "Hi **there** World\n\nDone", .{});
}
test "custom filter" {
    const Filter = struct {
        fn skip(tag: S) bool {
            return std.ascii.eqlIgnoreCase(tag, "aside");
        }
    };
    try check("a<aside><b>ads</b></aside>b", "ab", .{ .skip = Filter.skip });
}
test "inline code and breaks" {
    try check("<code>a`b</code><br>c", "``a`b``  \nc", .{});
}
test "named references including multi-codepoint and unknown names" {
    try check("&eacute; &NotEqualTilde; &CounterClockwiseContourIntegral; &bogus;", "é ≂̸ ∳ &bogus;", .{});
}
test "GFM checkbox lists and omitted end tags" {
    try check("<ul><li><input type=checkbox checked>one<li><input type=checkbox>two</ul>", "- [x] one\n- [ ] two", .{});
}
test "optional paragraph and head boundaries" {
    try check("<head><title>hidden</title><body><p>First<p>Second", "First\n\nSecond", .{});
}
test "table alignment and implicit cells" {
    try check("<table><tr><th align=left>L<th align=center>C<th align=right>R<tr><td>A<td>B<td>C</table>", "| L | C | R |\n| :--- | :---: | ---: |\n| A | B | C |", .{});
}
test "table inline code pipes" {
    try check("<table><tr><td><code>a|b</code></td></tr></table>", "| `a\\|b` |\n| --- |", .{});
}
test "headings links and list preferences" {
    try check("<h1>Title</h1><h2>Sub</h2><ul><li><a href='/'>Docs</a></li></ul>", "Title\n===\n\nSub\n---\n\n* Docs", .{ .heading_style = .setext, .links = .text, .bullet = .star });
}
test "AI omits hidden subtrees" {
    try check("<span hidden>one</span><div aria-hidden=true>two</div>three", "three", .{ .mode = .ai });
    try check("<span aria-hidden=true>one</span>", "one", .{});
}
test "do not turn numbered text into lists" {
    try check("<p>1. Item</p><p>2026.12</p>", "1\\. Item\n\n2026.12", .{});
}
test "code fence in quote and multiple CSS classes" {
    try check("<blockquote><pre><code class='hljs language-zig'>a\nb</code></pre></blockquote>", "> ```zig\n> a\n> b\n> ```", .{});
}
test "unquoted href ending in slash" {
    try check("<a href=https://example.org/>site</a>", "[site](https://example.org/)", .{});
}
test "all ATX levels independent of enum ordinals" {
    try check("<H1>A</H1><h2>B</h2><h3>C</h3><h4>D</h4><h5>E</h5><h6>F</h6>", "# A\n\n## B\n\n### C\n\n#### D\n\n##### E\n\n###### F", .{});
}
test "nested implicit list boundaries" {
    try check("<ul><li>a<ol><li>b<li>c</ol><li>d</ul>", "- a\n    1. b\n    2. c\n- d", .{});
}
test "DOM and HTML share option semantics" {
    var w: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer w.deinit();
    var r: Renderer = .{ .allocator = std.testing.allocator, .writer = &w.writer, .options = .{ .bullet = .plus } };
    defer r.deinit();
    try r.open("ul", .{});
    try r.open("li", .{});
    try r.open("input", .{ .checkbox = true, .checked = true });
    try r.close();
    try r.text("Done");
    try r.close();
    try r.close();
    try r.finish();
    try std.testing.expectEqualStrings("+ [x] Done", w.written());
}
test "generated entity table sorted and searchable" {
    const entries = &@import("entities.zig").entries;
    try std.testing.expectEqual(2125, entries.len);
    for (entries, 0..) |entry, i| {
        if (i > 0) try std.testing.expect(std.mem.order(u8, entries[i - 1][0], entry[0]) == .lt);
        try std.testing.expectEqualStrings(entry[1], html.named(entry[0]).?);
    }
}

test "inline code preserves surrounding spaces" {
    try check("<code> a </code>", "`  a  `", .{});
}
test "nested literal closes at original depth" {
    try check("<code>a<code>b</code>c</code>d", "`abc`d", .{});
}
test "ordered text across DOM events" {
    var w: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer w.deinit();
    var r: Renderer = .{ .allocator = std.testing.allocator, .writer = &w.writer };
    defer r.deinit();
    try r.text("12");
    try r.text(". item");
    try r.finish();
    try std.testing.expectEqualStrings("12\\. item", w.written());
}

test "resource limits" {
    try std.testing.expectError(error.InputTooLarge, convert(std.testing.allocator, "abcd", .{ .max_input_bytes = 3 }));
    try std.testing.expectError(error.LiteralTooLarge, convert(std.testing.allocator, "<code>abcd</code>", .{ .max_literal_bytes = 3 }));
}
test "optional link scheme policy" {
    try check("<a href='javascript:alert(1)'>x</a>", "[x](#)", .{ .safe_links = true });
    try check("<a href='java%73cript:alert(1)'>x</a>", "[x](#)", .{ .safe_links = true });
    try check("<a href='HTTPS://example.org/x'>x</a>", "[x](HTTPS://example.org/x)", .{ .safe_links = true });
}

test "quoted paragraphs stay in one quote" {
    try check("<blockquote><p>A</p><p>B</p></blockquote>", "> A\n>\n> B", .{});
}
test "checkbox trailing space survives void close" {
    try check("<ul><li><input type=checkbox>Done</li></ul>", "- [ ] Done", .{});
}
test "empty inline code" {
    try check("a<code></code>b", "ab", .{});
}
test "configurable depth" {
    try std.testing.expectError(error.NestingTooDeep, convert(std.testing.allocator, "<div><div>x", .{ .max_depth = 1 }));
}

test "colspan expands to empty GFM cells" {
    try check("<table><tr><th colspan=2>A</th></tr><tr><td>B</td><td>C</td></tr></table>", "| A |  |\n| --- | --- |\n| B | C |", .{});
}
test "AI skips semantic navigation roles" {
    try check("<div role='navigation'>Menu</div><main>Article</main>", "Article", .{ .mode = .ai });
    try check("<div role='navigation'>Menu</div><main>Article</main>", "Menu\n\nArticle", .{});
}

// Allocation failures must leave no owned memory behind.
fn allocationCase(a: Allocator) !void {
    const result = try convert(a, "<table><tr><td rowspan=2><a href='/x'>A</a></td><td>B</td></tr><tr><td><code>C</code></td></tr></table>", .{});
    defer a.free(result);
}
test "allocation failure cleanup" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationCase, .{});
}
test "rowspan placeholder" {
    try check("<table><tr><td rowspan=2>A</td><td>B</td></tr><tr><td>C</td></tr></table>", "| A | B |\n| --- | --- |\n|  | C |", .{});
}

test "split punctuation cannot introduce image or strike" {
    try check("a!<span>[b]</span> ~<span>~c</span>", "a\\!\\[b\\] \\~\\~c", .{});
}

test "legacy references and attribute ambiguity" {
    try check("<p>&amp &copy &lt</p><a href='/?x=&amp=2'>A</a>", "& © \\<\n\n[A](/?x=&amp=2)", .{});
}
test "custom conversion rule" {
    const Custom = struct {
        fn rule(name: S, _: Attributes) Rule {
            return if (std.mem.eql(u8, name, "mark")) .strong else .default;
        }
    };
    try check("<mark>highlight</mark>", "**highlight**", .{ .rule = Custom.rule });
}

test {
    _ = @import("fuzz.zig");
}

pub const Stream = @import("stream.zig").Stream;
test {
    _ = @import("stream.zig");
}

test "table width is bounded" {
    try std.testing.expectError(error.TableTooWide, convert(std.testing.allocator, "<table><tr><td colspan=256>a</td><td>b</td></tr></table>", .{}));
}

test "safe link scheme distinguishes relative path colons" {
    try std.testing.expect(Renderer.allowedLinkScheme("./path:part"));
    try std.testing.expect(!Renderer.allowedLinkScheme(":invalid"));
    try std.testing.expect(!Renderer.allowedLinkScheme("javascript:alert(1)"));
}

test "ATX heading preserves literal trailing hashes" {
    try check("<h1>Title #</h1>", "# Title \\#", .{});
    try check("<h2>Title ###</h2>", "## Title \\#\\#\\#", .{});
}

test "overlapping table spans are rejected rather than overwritten" {
    try std.testing.expectError(error.OverlappingTableCells, convert(std.testing.allocator, "<table><tr><td>A</td><td rowspan=2>B</td></tr><tr><td colspan=2>C</td></tr></table>", .{}));
}
