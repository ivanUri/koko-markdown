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
print("Differential smoke tests passed")
