"""Run after zig build. Uses only Python's standard library."""
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory
import os

exe = Path("zig-out/bin/koko-markdown" + (".exe" if os.name == "nt" else ""))
html = """<nav>Menu</nav><article><h1>Việt Nam</h1>
<ul><li><input type="checkbox" checked>Đọc <a href="/docs">tài liệu</a>
<li>Đóng góp &amp; chia sẻ</ul></article>""".encode()
expected = "Việt Nam\n===\n\n+ [x] Đọc tài liệu\n+ Đóng góp & chia sẻ\n".encode()
args = [exe, "--mode", "ai", "--setext", "--bullet", "plus", "--text-links"]
assert run(args, input=html, capture_output=True, check=True).stdout == expected
with TemporaryDirectory() as tmp:
    source, target = Path(tmp)/"in.html", Path(tmp)/"out.md"
    source.write_bytes(html)
    run([*args, source, "-o", target], check=True)
    assert target.read_bytes() == expected
    for flag in ("--bullet", "--mode", "--base-url", "-o"):
        assert run([exe, flag], capture_output=True).returncode != 0
print("CLI stdin, file output and argument checks passed")
