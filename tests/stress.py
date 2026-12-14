"""Deterministic subprocess stress tests; run after zig build."""
import random
import subprocess
import os
from pathlib import Path

exe = Path("zig-out/bin/koko-markdown" + (".exe" if os.name == "nt" else ""))
rng = random.Random(42)
tokens = [b"<p>", b"</p>", b"<code>", b"</code>", b"<a href='x'>", b"</a>", b"<table>", b"<tr>", b"<td>", b"</table>", b"&amp;", b"&#99999999;", b"hello", b"<!--", b"-->", b"<", b"\n", b"\x00"]
for i in range(200):
    data = b"".join(rng.choice(tokens) for _ in range(rng.randrange(1, 100)))
    result = subprocess.run([exe], input=data, capture_output=True, timeout=5)
    assert result.returncode == 0, (i, data, result.stderr)
print("200 deterministic malformed-fragment cases passed")
