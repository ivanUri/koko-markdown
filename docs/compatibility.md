# Compatibility and design references

- [Turndown](https://github.com/mixmark-io/turndown): configurable rules, whitespace and escaping.
- [CommonMark](https://spec.commonmark.org/): delimiter and block semantics.
- [GFM](https://github.github.com/gfm/): tables and task lists.
- [WHATWG HTML](https://html.spec.whatwg.org/multipage/parsing.html): tokenizer states and numeric character reference replacements.

Koko uses its own event renderer and fragment tokenizer. It does not claim full
HTML5 tree construction or byte-identical output to another converter. Row spans
and adoption agency recovery remain unsupported. The incremental stream adapter
preserves incomplete tags, entities and RCDATA/raw-text boundaries across
chunks. Script/style-like omitted raw text is discarded without buffering the
complete body, but the adapter is still not a browser-equivalent tokenizer.
External DOM parsers can drive the renderer directly.

Validation should compare rendered semantics, not just Markdown spelling. Run the unit tests, CLI tests and stress corpus before publishing a release.

Column spans are flattened into one content cell followed by empty cells (bounded to 256 columns per span). GFM cannot represent merged cells natively. AI mode also filters common landmark roles; this is not a full article extraction algorithm.
