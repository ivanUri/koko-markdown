"""Optional semantic differential smoke tests. pip install markdownify markdown-it-py."""
import os, subprocess
from pathlib import Path
from markdownify import markdownify
from markdown_it import MarkdownIt
exe = Path("zig-out/bin/koko-markdown" + (".exe" if os.name == "nt" else ""))
md = MarkdownIt()
def semantic(s):
    return [(t.type, t.tag, t.content if t.type == "inline" else "") for t in md.parse(s)]
for html in ["<p>Hello</p><p>World</p>", "<h1>Title</h1><p>Text</p>", "<p><strong>Bold</strong></p>", "<ul><li>One</li><li>Two</li></ul>"]:
    actual = subprocess.run([exe], input=html.encode(), capture_output=True, check=True).stdout.decode()
    assert semantic(actual) == semantic(markdownify(html, heading_style="ATX")), (html, actual)
# Compare rendered semantics rather than source spelling for escaped literals.
for html, expected in [
    ("<h1>Title #</h1>", "<h1>Title #</h1>"),
    ("<p>1. Item</p>", "<p>1. Item</p>"),
    ("<p>&lt;tag&gt;</p>", "<p>&lt;tag&gt;</p>"),
    ("<p><em>hello</em> world</p>", "<p><em>hello</em> world</p>"),
    ("<p><code>a`b</code></p>", "<p><code>a`b</code></p>"),
]:
    actual = subprocess.run([exe], input=html.encode(), capture_output=True, check=True).stdout.decode()
    rendered = md.render(actual).strip()
    assert semantic(rendered) == semantic(expected), (html, actual, rendered, expected)
print("Differential smoke tests passed")
