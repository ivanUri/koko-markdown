# Koko Markdown V1 engineering report

Date: 2026-12-15 (Asia/Bangkok)

## Executive summary

This batch hardened the bounded HTML-fragment converter. The CLI now uses the
incremental engine by default, suppressed script/style-like raw text does not
accumulate in the pending buffer, WHATWG legacy named references are generated
and decoded from checked-in data, URL safety checks reject percent-encoded
schemes, and the C ABI has a compile/link/run smoke program.

The result is `PARTIAL`, not a production-readiness certification. The project
does not implement the complete HTML5 tree builder, CommonMark parser, URL
sanitizer, or a high-confidence article extraction corpus.

## Architecture before and after

Before, the CLI buffered stdin/file input and called `convert`, while `Stream`
was a separate library path with bounded lexical buffering. Entity decoding had
a complete semicolon-terminated table but a manually maintained subset of
semicolonless references.

After:

```text
CLI stdin/file -> Stream -> html.Parser -> Renderer -> writer
                         \-> bounded raw-text discard for omitted elements
One-shot API  -> html.Parser -> Renderer -> caller writer/allocator
C ABI         -> one-shot API -> caller-owned output buffer
```

One-shot and streaming conversion share the same parser and renderer.
Whole-document behavior is explicit for `extract_main` and
`preserve_complex_html`.

## Implemented changes

Follow-up on `main` (2026-12-15): content extraction now accepts valid HTML
closing-tag whitespace such as `</article   >`, with a deterministic
regression test. The differential smoke harness now compares rendered Markdown
semantics against the reference HTML semantics instead of comparing unlike
representations; the previously false failure is resolved.

- Added bounded raw-text discard state for script/style-like omitted elements,
  including split closing tags and a 128 KiB regression body.
- Added streaming equivalence coverage for chunk sizes 1, 2, 3, 7, 16 and 64
  bytes, including entities, attributes, RCDATA and raw-text elements.
- Changed the CLI default path to feed reader chunks into `Stream` and write
  directly to the output writer.
- Added CLI `--version`, `-h`, `--max-input-bytes`, `--max-literal-bytes` and
  `--max-depth` options.
- Generated all 106 WHATWG semicolonless legacy named references and added
  attribute ambiguity tests; the existing 2,125 semicolon-terminated entries
  remain checked for sort order and lookup.
- Hardened `safe_links` against percent-encoded schemes and control-character
  obfuscation while retaining relative URLs and `http`/`https`/`mailto`.
- Installed the public C header and added `tests/c_api_smoke.c` for ABI version,
  size query, conversion and invalid-argument checks.
- Added the C ABI smoke gate to CI for Windows and Unix runners.

## Verification

| Gate | Result | Evidence |
| --- | --- | --- |
| Zig version | VERIFIED | Zig 0.17.1 |
| Formatting | VERIFIED | `zig fmt --check build.zig src` on Windows |
| Unit/integration tests | VERIFIED | `zig test src/root.zig`: 66/66 |
| Optimization modes | VERIFIED | Debug, ReleaseSafe, ReleaseFast, ReleaseSmall local runs |
| Cross compilation | VERIFIED build-only | x86_64 Linux, aarch64 Linux, aarch64 macOS |
| CLI smoke | VERIFIED | `tests/cli.py` |
| Malformed stress | VERIFIED | 200 deterministic cases |
| Differential smoke | VERIFIED | markdownify + markdown-it-py fixtures |
| C ABI | VERIFIED locally | `tests/c_api_smoke.c` compiled/linked/run with `zig cc` |
| Allocation failure | VERIFIED | existing `checkAllAllocationFailures` renderer regression |
| Coverage-guided fuzz | NOT RUN locally | Zig 0.17.1 Windows limitation; Linux CI required |
| Full HTML/CommonMark conformance | NOT IMPLEMENTED | no complete oracle suite in this repository |

## Benchmark

Command: `py -3 tools/benchmark.py`, ReleaseFast CLI, Windows x86_64 host,
median of five process runs per workload. The benchmark includes process
startup and I/O; it is not a conversion-engine-only measurement.

| Workload | Throughput |
| --- | ---: |
| Plain | 3.42 MiB/s |
| Entities | 3.88 MiB/s |
| Mixed | 1.67 MiB/s |

CPU cycles/byte, allocation count, allocated bytes, peak RSS, p95 latency and
before/after optimization deltas are `NOT MEASURED` in this batch.

## Memory and security assessment

Input, literal, nesting, stream token and table dimensions have explicit
limits. The new omitted-raw path retains only a fixed closing-tag candidate.
The C ABI does not transfer allocations across the boundary. `safe_links` is a
scheme allow-list with percent-decoding of the scheme prefix; it is not a full
URL sanitizer, and output remains untrusted Markdown.

Known limitations include full HTML5 tree construction, CSS visibility,
JavaScript execution, complete CommonMark escaping, deep article extraction
evaluation, and full URL canonicalization.

## Release blockers and Definition of Done

The project remains `NO-GO` for a production v1.0 claim until the following are
measured and verified: cross-platform CI for this commit, Linux fuzz execution
with retained corpus, broader streaming/property tests, full reference
differential coverage, complex-table subtree policy, AI extraction corpus,
resource-exhaustion audit, and release artifact validation.

No claim is made that all TODOs or all HTML5/CommonMark compatibility work is
complete.

## Commits

- Implementation: `afe2c8f` (`feat(markdown): harden streaming and FFI boundaries`).
- This report is delivered in the documentation follow-up commit immediately
  after the implementation commit; the final GitHub commit list is recorded in
  the release handoff.
