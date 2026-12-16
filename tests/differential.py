"""Optional semantic differential smoke tests. pip install markdownify markdown-it-py."""
import os, subprocess
from pathlib import Path
from html.parser import HTMLParser
import re
from markdownify import markdownify
from markdown_it import MarkdownIt
exe = Path("zig-out/bin/koko-markdown" + (".exe" if os.name == "nt" else ""))
md = MarkdownIt()
def semantic(s):
    return [(t.type, t.tag, t.content if t.type == "inline" else "") for t in md.parse(s)]
for html in ["<p>Hello</p><p>World</p>", "<h1>Title</h1><p>Text</p>", "<p><strong>Bold</strong></p>", "<ul><li>One</li><li>Two</li></ul>"]:
    actual = subprocess.run([exe], input=html.encode(), capture_output=True, check=True).stdout.decode()
    assert semantic(actual) == semantic(markdownify(html, heading_style="ATX")), (html, actual)
# Compare HTML structure and decoded text, not Markdown parsing of HTML.
class SemanticHTML(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.events = []

    def handle_starttag(self, tag, attrs):
        self.events.append(("open", tag, tuple(sorted(attrs))))

    def handle_endtag(self, tag):
        self.events.append(("close", tag))

    def handle_data(self, data):
        value = re.sub(r"\s+", " ", data).strip()
        if value:
            if self.events and self.events[-1][0] == "text":
                self.events[-1] = ("text", self.events[-1][1] + value)
            else:
                self.events.append(("text", value))

def html_semantic(value):
    parser = SemanticHTML()
    parser.feed(value)
    parser.close()
    return parser.events

# Compare rendered semantics rather than source spelling for escaped literals.
for html, expected in [
    ("<h1>Title #</h1>", "<h1>Title #</h1>"),
    ("<p>1. Item</p>", "<p>1. Item</p>"),
    ("<p>&lt;tag&gt;</p>", "<p>&lt;tag&gt;</p>"),
    ("<p><em>hello</em> world</p>", "<p><em>hello</em> world</p>"),
    ("<p><code>a`b</code></p>", "<p><code>a`b</code></p>"),
    ("<p>*literal* _text_ [label]</p>", "<p>*literal* _text_ [label]</p>"),
    ("<p>~literal~</p>", "<p>~literal~</p>"),
    ("<p># heading marker</p>", "<p># heading marker</p>"),
    ("<p>- list marker</p>", "<p>- list marker</p>"),
    ("<p>2) ordered marker</p>", "<p>2) ordered marker</p>"),
]:
    actual = subprocess.run([exe], input=html.encode(), capture_output=True, check=True).stdout.decode()
    rendered = md.render(actual).strip()
    assert html_semantic(rendered) == html_semantic(expected), (html, actual, rendered, expected)
print("Differential smoke tests passed")
