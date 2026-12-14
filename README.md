# koko-markdown

Convert HTML fragments or DOM events to Markdown in Zig 0.17.1. No external
dependencies. Experimental, with an English CLI and UTF-8 text support.

## Try it

```sh
zig build test
zig build
echo '<h1>Hello</h1><p>Welcome to <strong>Koko</strong></p>' | zig-out/bin/koko-markdown
zig-out/bin/koko-markdown input.html --mode ai --no-images --base-url https://example.org/ -o output.md
```

The first command using the CLI prints

```markdown
# Hello

Welcome to **Koko**
```

The CLI reads stdin by default or accepts a file path. It buffers the input
(up to 64 MiB) and output. The CLI appends a newline to nonempty output.

## Library

Pin a commit using `zig fetch --save=koko_markdown git+https://github.com/ivanUri/koko-markdown.git#<commit>`.
In your build function, add the module to your executable.

```zig
const dep = b.dependency("koko_markdown", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("koko_markdown", dep.module("koko_markdown"));
```

```zig
const md = @import("koko_markdown");
const result = try md.convert(allocator, html, .{ .mode = .ai });
defer allocator.free(result);
```

Use `try md.convertToWriter(allocator, html, writer, .{});` for incremental
output to a caller-owned `*std.Io.Writer`. Flush the writer yourself. Code
spans and blocks buffer their contents to select a safe backtick fence.

### Bring your own DOM

Walk the tree in document order. Pass decoded text and attributes. Pair
each open with a close, including void elements. No HTML serialization is required.

```zig
var r: md.Renderer = .{ .allocator = allocator, .writer = writer };
defer r.deinit();
try r.open("a", .{ .href = "/docs" });
try r.text("Docs");
try r.close();
try r.finish();
```

The renderer handles headings, paragraphs, emphasis, strikethrough, links,
images, nested lists, quotes, fenced code and simple pipe tables. The first
row becomes the table header. Both modes omit head, script, style, template
and noscript. AI mode also omits nav, aside and footer. The optional
`skip` predicate receives the original tag name and can omit more subtrees.
Set `include_images = false` to omit images. Relative links use Zig's
URI resolver when `base_url` is provided.

## Limits

The built-in tokenizer targets well-formed fragments. It handles numeric
references and common named entities, with a nesting limit of 512. It does
not implement HTML5 tree recovery, CSS visibility, JavaScript execution,
table spans or complete CommonMark escaping. Use an external DOM for complex
pages. AI mode only filters tags and may discard useful content.
Output can contain arbitrary link destinations. Treat it as untrusted data.
