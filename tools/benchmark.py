"""End-to-end CLI benchmark (includes process startup and I/O)."""
import os
import statistics
import subprocess
import time
from pathlib import Path

exe = Path("zig-out/bin/koko-markdown" + (".exe" if os.name == "nt" else ""))
for name, fragment in {
    "plain": b"<p>Plain text with ordinary words.</p>",
    "entities": b"<p>&amp; &eacute; &#128512; &NotEqualTilde;</p>",
    "mixed": b"<article><h2>Title</h2><p><a href='/docs'>Docs</a></p><ul><li>Item</li></ul></article>",
}.items():
    data = fragment * (4 * 1024 * 1024 // len(fragment))
    times = []
    for _ in range(5):
        start = time.perf_counter()
        subprocess.run([exe], input=data, stdout=subprocess.DEVNULL, check=True)
        times.append(time.perf_counter() - start)
    print(f"{name}: {len(data)/1048576/statistics.median(times):.2f} MiB/s (median of 5)")
