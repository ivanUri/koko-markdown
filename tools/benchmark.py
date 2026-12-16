"""End-to-end CLI benchmark (includes process startup and I/O)."""
import argparse
import json
import os
import statistics
import subprocess
import time
from pathlib import Path

exe = Path("zig-out/bin/koko-markdown" + (".exe" if os.name == "nt" else ""))
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--runs", type=int, default=10)
parser.add_argument("--mib", type=int, default=4)
parser.add_argument("--json", action="store_true")
parser.add_argument("--mode", choices=["stream", "whole", "both"], default="both")
args = parser.parse_args()
if args.runs < 1 or not 1 <= args.mib <= 64:
    parser.error("runs must be positive and mib must be between 1 and 64")
results = []
for name, fragment in {
    "plain": b"<p>Plain text with ordinary words.</p>",
    "entities": b"<p>&amp; &eacute; &#128512; &NotEqualTilde;</p>",
    "mixed": b"<article><h2>Title</h2><p><a href='/docs'>Docs</a></p><ul><li>Item</li></ul></article>",
}.items():
    data = fragment * (args.mib * 1024 * 1024 // len(fragment))
    modes = ["stream", "whole"] if args.mode == "both" else [args.mode]
    for mode in modes:
        command = [exe] if mode == "stream" else [exe, "--preserve-complex-html"]
        times = []
        subprocess.run(command, input=data, stdout=subprocess.DEVNULL, check=True)
        for _ in range(args.runs):
            start = time.perf_counter()
            subprocess.run(command, input=data, stdout=subprocess.DEVNULL, check=True)
            times.append(time.perf_counter() - start)
        median = statistics.median(times)
        p95 = sorted(times)[(95 * len(times) + 99) // 100 - 1]
        results.append(dict(workload=name, mode=mode, bytes=len(data), runs=len(times),
                            median_ms=median * 1000, p95_ms=p95 * 1000,
                            mib_per_second=len(data) / 1048576 / median))
if args.json:
    print(json.dumps({"scope": "CLI including startup and I/O", "results": results}, indent=2))
else:
    for row in results:
        print("{workload} [{mode}]: {mib_per_second:.2f} MiB/s, median {median_ms:.2f} ms, p95 {p95_ms:.2f} ms".format(**row))
