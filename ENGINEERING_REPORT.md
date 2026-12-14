# Engineering Report

## 1. Executive summary

The HTML-to-Markdown library was audited and validated with Zig 0.17.1. The
initial checkout failed to compile because a local variable shadowed the parser
receiver and the fuzz callback used the pre-0.17 testing API. After those fixes,
allocation-failure behavior was exercised and the allocating convenience API
was corrected to preserve OutOfMemory semantics. Formatting, CI coverage and
documentation were updated.

Native builds and tests, CLI smoke tests, malformed-input stress tests,
differential tests and cross-compilation builds pass on the available Windows
host. The incremental adapter now retains a small lexical-state classification
for incomplete text, tags, comments and raw-text elements, avoiding a full
pending-buffer scan on every one-byte feed. The library remains intentionally
limited HTML fragment conversion, not a full browser HTML5 implementation.

## 2. Repository state before implementation

- Initial audited checkout: main at commit af13298.
- Final validated checkout for this report: main at commit c929f66.
- Declared toolchain: Zig 0.17.1.
- Local baseline: Zig was absent from PATH; the exact 0.17.1 archive was
  installed under the workspace .tools directory for validation.
- Initial baseline: build/test failed in src/html.zig and src/fuzz.zig.

## 3. Architecture overview

The project has a bounded tokenizer in html.zig, a stateful Renderer in
root.zig, an incremental Stream adapter, a C ABI wrapper, a CLI executable,
generated WHATWG entity data, and optional Python smoke/reference tools.

## 4. Findings

- P1: Zig 0.17.1 rejected a local constant shadowing Parser.consume's receiver.
- P1: std.testing.fuzz now requires a testing.Smith callback.
- P1: allocation-failure testing observed WriteFailed from the internal
  allocating writer instead of the allocator's OutOfMemory error.
- P2: source formatting was not enforced by CI.
- P2: the README did not state the current CI/reference-test boundaries.
- P1: streaming could rescan an incomplete lexical unit on every feed and a
  split numeric ordered-list marker could differ from one-shot conversion.

## 5. Root causes

The source had been written against an older Zig testing API and did not account
for the current Io.Writer.Allocating error boundary. The parser variable name
also conflicted with Zig 0.17.1's stricter shadowing diagnostics.

## 6. Fixes implemented

- Renamed the raw-text closing-position local to avoid receiver shadowing.
- Migrated the fuzz callback to std.testing.Smith and bounded generated input
  to 64 KiB per case.
- Mapped WriteFailed from the library's own allocating writer to OutOfMemory in
  convert(); caller-provided convertToWriter errors remain unchanged.
- Formatted all build.zig and src files with Zig 0.17.1.
- Added formatting and ReleaseFast/ReleaseSmall test checks to CI.
- Added blocked lexical-state tracking for incomplete stream units and retained
  numeric punctuation lookahead across chunk boundaries.
- Added regression coverage for every split position of `123.abc`.
- Updated README validation notes and this report.

## 7. Feature completeness

Implemented features include fragment tokenization, numeric and named entity
decoding, bounded nesting/input/literal limits, headings, paragraphs, lists,
quotes, links, images, code, GFM tables/task lists, AI filtering, safe-link
policy, base URL resolution, incremental streaming, C ABI conversion and CLI
options.

HTML5 tree construction/recovery, CSS visibility, JavaScript execution, table
spans in the normal renderer, and complete CommonMark escaping remain outside
the core scope. Incremental streaming now flushes safe text at feed boundaries
while retaining incomplete tags, entities and raw-text elements. Chunking
invariance is tested for the explicit numeric punctuation boundary, but this is
not a claim of full browser tokenizer equivalence.

## 8. Public API changes

No intentional breaking API change was made. convert() now preserves allocator
failure semantics by returning error.OutOfMemory when its internal output writer
cannot grow.

## 9. Memory-safety and resource audit

Renderer stack entries, href copies, table span storage, literal buffers,
parser names, stream pending bytes and C ABI result buffers were reviewed.
defer/errdefer paths and the allocation-failure regression test passed. The C
ABI keeps all allocations internal and copies only into caller-provided
capacity.

## 10. Security audit

Input, literal, nesting and stream-token limits are explicit. safe_links
rejects unrecognized explicit schemes, but is documented as incomplete URL
sanitization. Output and link destinations remain untrusted. The C ABI assumes
valid caller pointers and lengths, as required by a C pointer API.

## 11. Test commands executed

    zig fmt --check build.zig src
    zig build
    zig build test
    zig build test -Doptimize=Debug
    zig build test -Doptimize=ReleaseSafe
    zig build test -Doptimize=ReleaseFast
    zig build test -Doptimize=ReleaseSmall
    py tests/cli.py
    py tests/stress.py
    py tests/differential.py
    py tools/benchmark.py
    zig build -Dtarget=x86_64-linux-gnu
    zig build -Dtarget=aarch64-linux-gnu
    zig build -Dtarget=x86_64-macos

## 12. Test results

- VERIFIED: all configured Zig test executables pass in Debug, ReleaseSafe,
  ReleaseFast and ReleaseSmall; no failure or skip was observed.
- VERIFIED: CLI smoke tests pass.
- VERIFIED: 200 deterministic malformed-fragment stress cases pass.
- VERIFIED: differential smoke tests pass with markdownify and markdown-it-py.
- VERIFIED: all split positions of the explicit `123.abc` streaming boundary
  match one-shot conversion.
- VERIFIED: C ABI size-query test and allocation-failure cleanup pass.
- FAIL: 0 observed.
- SKIP: 0 intentional test skips observed.

The build has multiple test executables and imports shared test declarations;
the report therefore records passing targets rather than double-counting
imported tests.

## 13. Fuzzing

The repository contains a Smith-based fuzz target and a deterministic property
test. Coverage-guided fuzzing was not run on this Windows host; Zig 0.17.1
reports that --fuzz is not implemented for Windows. No fuzz duration or
coverage number is claimed.

## 14. Benchmark

The current ReleaseFast CLI benchmark, median of five process runs per input,
reported on the validation Windows host:

- plain: 129.46 MiB/s
- entities: 126.94 MiB/s
- mixed: 77.86 MiB/s

The benchmark includes process startup and I/O. No pre-change sample was
captured, so no before/after performance claim is made. The blocked-state change
is covered by deterministic chunking tests; no latency threshold is asserted
because host scheduling and allocator behavior make such a threshold unstable.

## 15. Validation environment

- OS: Windows 10 Pro 10.0.19045, x86_64.
- CPU: AMD Ryzen 9 5900X, 24 logical processors.
- RAM: 31.91 GiB visible.
- Zig: 0.17.1.
- Python: 3.11.9 via py.exe.

## 16. Cross-platform validation matrix

| Target | Evidence | Result |
|---|---|---|
| Windows x86_64 | Native build and tests executed | VERIFIED |
| Linux x86_64 | Zig cross-build | VERIFIED build only |
| Linux aarch64 | Zig cross-build | VERIFIED build only |
| macOS x86_64 | Zig cross-build | VERIFIED build only |

Cross-compilation is not a claim that tests ran on those operating systems.

## 17. CI changes

CI now checks formatting, default tests, ReleaseSafe, ReleaseFast and
ReleaseSmall builds/tests, CLI and stress tests, and the installed differential
reference dependencies on Windows, Linux and macOS.

## 18. Remaining limitations

The tokenizer is not a browser HTML5 tree builder. CSS/layout semantics,
JavaScript, full CommonMark escaping, complex table spans in normal conversion,
and complete URL sanitization remain limitations.

## 19. Blockers

No known P0 blocker remains in the exercised code. Coverage-guided fuzzing is
environment-blocked on Windows and should run in Linux CI. Full browser-level
HTML compatibility is intentionally out of scope.

## 20. Release-readiness assessment

PARTIAL. The bounded conversion core, C ABI, stream lifecycle and available
tests are VERIFIED. Production use still requires consumers to treat output as
untrusted and to select an external DOM/browser parser when HTML5 recovery or
security-sensitive URL policy is required.
