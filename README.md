# koko-markdown

Convert bounded HTML fragments or caller-supplied DOM events to Markdown in Zig
0.17.1. No runtime dependencies, an English CLI, UTF-8 text support, incremental
streaming, a C ABI and optional AI-oriented content filtering.

This is an experimental fragment converter, not a browser HTML5 tree builder.
Use an external DOM/parser for CSS visibility, JavaScript, complex recovery or
security-sensitive URL policy.

## Try it

```sh
zig build test
zig build
python3 tests/cli.py
echo '<h1>Hello</h1><p>Welcome to <strong>Koko</strong></p>' | zig-out/bin/koko-markdown
zig-out/bin/koko-markdown input.html --mode ai --no-images --base-url https://example.org/ -o output.md
```

The first command using the CLI prints

```markdown
# Hello

Welcome to **Koko**
```

The CLI reads stdin by default or accepts a file path. It uses the incremental
streaming API by default and appends a newline to nonempty output.
`--extract-main` and `--preserve-complex-html` explicitly select whole-document
behavior and are bounded by the 64 MiB input limit.

## Output options

| CLI | Zig option | Behavior |
| --- | --- | --- |
| `--setext` | `.heading_style = .setext` | Underline H1 and H2. H3–H6 always use hashes. |
| `--bullet plus` | `.bullet = .plus` | Choose dash (default), star or plus. |
| `--text-links` | `.links = .text` | Preserve the link label and omit the destination. |
| `--mode ai` | `.mode = .ai` | Omit nav, aside, footer and aria-hidden=true subtrees. |
| `--no-images` | `.include_images = false` | Drop images. |
| `--base-url URL` | `.base_url = "https://example.org/"` | Resolve relative links and image sources. |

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
images, nested lists, quotes, fenced code and GFM task lists and pipe tables with column alignment. The first
row becomes the table header. Both modes omit head, script, style, template
and noscript, plus elements carrying the hidden attribute. AI mode also omits nav, aside and footer. The optional
`skip` predicate receives the original tag name and can omit more subtrees.
Set `include_images = false` to omit images. Relative links use Zig's
URI resolver when `base_url` is provided.

## Limits

The built-in tokenizer targets well-formed fragments. It handles numeric
references, all 2,125 semicolon-terminated HTML named references and all 106
WHATWG legacy semicolonless references with attribute ambiguity checks.
Nonbreaking spaces from named references are normalized to spaces. The
nesting limit is 512. It recovers common omitted end tags for paragraphs,
list items, rows and cells. It does
does not implement HTML5 tree recovery, CSS visibility, JavaScript execution,
or complete CommonMark escaping. Script/style-like omitted raw text is
discarded incrementally with a bounded closing-tag candidate. Use an external
DOM for complex pages. AI mode only filters tags and may discard useful content.
Output can contain arbitrary link destinations. Treat it as untrusted data.


## Development

The library and executable require only Zig. Python is optional for the CLI
smoke tests and regenerating the checked-in entity data. Run
`python3 tools/entities.py` followed by `zig fmt src/entities.zig` and
`zig build test`. The generator uses Python's html.entities.html5 mapping
of the [WHATWG character references](https://html.spec.whatwg.org/entities.json).
Tests check the sorted order and look up every entry.

Design references include [Turndown](https://github.com/mixmark-io/turndown)
for output preferences, [markdownify](https://github.com/matthewwithanm/python-markdownify)
for table handling and [html-to-markdown](https://github.com/JohannesKaufmann/html-to-markdown)
for Markdown escaping. These are independent implementations with different defaults.

## Hardening and measurement

Library callers can set `max_input_bytes` (default 64 MiB), `max_literal_bytes` (default 16 MiB), and opt into `safe_links` to replace destinations with unrecognized explicit schemes. This is not a complete URL sanitizer. Output remains untrusted. The input limit applies to conversion functions, not external DOM events.

Run `py -3 tests/stress.py` for deterministic malformed-fragment smoke testing and `py -3 tools/benchmark.py` after a ReleaseFast build for end-to-end throughput. These are not coverage-guided fuzzing or in-process allocation measurements.

CI also checks formatting and Debug, ReleaseSafe, ReleaseFast and ReleaseSmall
build/test modes on Windows, Linux and macOS. The differential test is an
optional reference comparison and installs `markdownify` and `markdown-it-py`
in the test environment.
