const std = @import("std");
const html = @import("html.zig");
const S = []const u8;
const Allocator = std.mem.Allocator;
pub const Options = struct {
    mode: enum { standard, ai } = .standard,
    include_images: bool = true,
    base_url: ?S = null,
    skip: ?*const fn (S) bool = null,
};
pub const Attributes = struct { href: ?S = null, src: ?S = null, alt: S = "", class: S = "", start: usize = 1 };
const Tag = enum {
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
const Level = struct { tag: Tag, next: usize = 1, href: ?[]u8 = null, cells: usize = 0, first: bool = true };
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
    content: std.Io.Writer.Allocating = undefined,
    language: [64]u8 = undefined,
    lang_len: usize = 0,

    pub fn deinit(r: *Renderer) void {
        for (r.stack.items) |l| if (l.href) |h| r.allocator.free(h);
        r.stack.deinit(r.allocator);
        if (r.literal != null) r.content.deinit();
    }
    fn line(r: *Renderer, n: usize) void {
        r.pending = @max(n, r.pending);
        r.space = false;
    }
    fn flush(r: *Renderer) !void {
        if (r.started) {
            if (r.pending > 0) try r.writer.splatByteAll('\n', r.pending) else if (r.space) try r.writer.writeByte(' ');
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
        if (r.literal != null) return r.content.writer.writeAll(s);
        for (s) |c| {
            if (std.ascii.isWhitespace(c)) {
                if (r.pending == 0 and r.started and !r.after_marker) r.space = true;
                continue;
            }
            const bol = !r.started or r.pending > 0;
            try r.flush();
            if (std.mem.findScalar(u8, "\\`*_[]<>|", c) != null or (bol and std.mem.findScalar(u8, "#+-", c) != null)) try r.writer.writeByte('\\');
            try r.writer.writeByte(c);
        }
    }
    fn destination(r: *Renderer, raw: S) !void {
        var tmp: std.Io.Writer.Allocating = .init(r.allocator);
        defer tmp.deinit();
        var value = std.mem.trim(u8, raw, " \r\n\t");
        if (r.options.base_url) |base| {
            const uri = std.Uri.parse(base) catch return error.InvalidBaseUrl;
            const buf = try r.allocator.alloc(u8, base.len + 2 * value.len + 8);
            defer r.allocator.free(buf);
            @memcpy(buf[0..value.len], value);
            var rest = buf;
            if (std.Uri.resolveInPlace(uri, value.len, &rest)) |resolved| {
                try tmp.writer.print("{f}", .{resolved});
                value = tmp.written();
            } else |_| {}
        }
        try r.writer.writeAll("](");
        for (value) |c| switch (c) {
            ' ', '(', ')', '<', '>', '\\', 0...31 => try r.writer.print("%{X:0>2}", .{c}),
            else => try r.writer.writeByte(c),
        };
        try r.writer.writeByte(')');
    }
    pub fn open(r: *Renderer, name: S, a: Attributes) !void {
        const tag = Tag.from(name);
        if (r.stack.items.len >= 512) return error.NestingTooDeep;
        try r.stack.append(r.allocator, .{ .tag = tag, .next = a.start });
        if (r.suppressed > 0 or tag == .script or tag == .style or tag == .head or tag == .template or tag == .noscript or
            (r.options.mode == .ai and (tag == .nav or tag == .footer or tag == .aside)) or (if (r.options.skip) |skip| skip(name) else false))
        {
            r.suppressed += 1;
            return;
        }
        if (r.literal != null) {
            if (tag == .code and std.mem.startsWith(u8, a.class, "language-")) {
                for (a.class[9..]) |c| {
                    if (r.lang_len == 64 or !(std.ascii.isAlphanumeric(c) or c == '+' or c == '-' or c == '_')) break;
                    r.language[r.lang_len] = c;
                    r.lang_len += 1;
                }
            }
            if (tag == .br) try r.content.writer.writeByte('\n');
            return;
        }
        switch (tag) {
            .h1, .h2, .h3, .h4, .h5, .h6 => {
                r.line(2);
                try r.put("######"[0 .. @as(usize, @backingInt(tag)) + 1]);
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
            .a => if (a.href) |h| {
                r.stack.items[r.stack.items.len - 1].href = try r.allocator.dupe(u8, h);
                try r.put("[");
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
                try r.put("-");
                r.space = true;
            },
            .blockquote => {
                r.line(2);
                r.quotes += 1;
            },
            .pre, .code => {
                r.literal = tag;
                r.content = .init(r.allocator);
                r.lang_len = 0;
            },
            .table => r.line(2),
            .tr => {
                r.line(1);
                try r.put("|");
            },
            .td, .th => {
                if (r.find(.tr)) |row| row.cells += 1;
                r.space = true;
            },
            else => {},
        }
        switch (tag) {
            .strong, .b, .i, .em, .del, .s, .strike => r.after_marker = true,
            .a => if (a.href != null) {
                r.after_marker = true;
            },
            else => {},
        }
    }
    fn emitCode(r: *Renderer, t: Tag) !void {
        const s = r.content.written();
        var n: usize = if (t == .pre) 3 else 1;
        var run: usize = 0;
        for (s) |c| {
            run = if (c == '`') run + 1 else 0;
            n = @max(n, run + 1);
        }
        if (t == .pre) r.line(2);
        try r.flush();
        try r.writer.splatByteAll('`', n);
        const pad = t == .code and s.len > 0 and (s[0] == '`' or s[s.len - 1] == '`');
        if (t == .pre) {
            try r.writer.writeAll(r.language[0..r.lang_len]);
            try r.writer.writeByte('\n');
        } else if (pad) try r.writer.writeByte(' ');
        try r.writer.writeAll(s);
        if (t == .pre and !std.mem.endsWith(u8, s, "\n")) try r.writer.writeByte('\n');
        if (pad) try r.writer.writeByte(' ');
        try r.writer.splatByteAll('`', n);
        if (t == .pre) r.line(2);
    }
    pub fn close(r: *Renderer) !void {
        const l = r.stack.pop() orelse return error.UnbalancedEvents;
        defer if (l.href) |h| r.allocator.free(h);
        if (r.suppressed > 0) {
            r.suppressed -= 1;
            return;
        }
        if (r.literal) |t| {
            if (l.tag == t and r.find(t) == null) {
                try r.emitCode(t);
                r.content.deinit();
                r.literal = null;
            }
            return;
        }
        const trailing = r.space;
        r.space = false;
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
            .td, .th => try r.put(" |"),
            .tr => {
                if (r.find(.table)) |table| if (table.first) {
                    table.first = false;
                    r.line(1);
                    try r.put("|");
                    for (0..l.cells) |_| try r.put(" --- |");
                };
                r.line(1);
            },
            .table, .h1, .h2, .h3, .h4, .h5, .h6, .p, .div, .article, .section, .main, .header, .footer, .nav, .aside => if (r.lists == 0 and r.find(.tr) == null) r.line(2),
            else => {},
        }
        if (r.pending == 0) r.space = trailing;
    }
    pub fn finish(r: *Renderer) !void {
        while (r.stack.items.len > 0) try r.close();
    }
};
pub fn convertToWriter(allocator: Allocator, input: S, w: *std.Io.Writer, options: Options) !void {
    var r: Renderer = .{ .allocator = allocator, .writer = w, .options = options };
    defer r.deinit();
    try html.parse(&r, input);
    try r.finish();
}
pub fn convert(allocator: Allocator, input: S, options: Options) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try convertToWriter(allocator, input, &out.writer, options);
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
