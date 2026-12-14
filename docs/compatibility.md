# Compatibility and design references

- [Turndown](https://github.com/mixmark-io/turndown): configurable rules, whitespace and escaping.
- [CommonMark](https://spec.commonmark.org/): delimiter and block semantics.
- [GFM](https://github.github.com/gfm/): tables and task lists.
- [WHATWG HTML](https://html.spec.whatwg.org/multipage/parsing.html): tokenizer states and numeric character reference replacements.

Koko uses its own event renderer and fragment tokenizer. It does not claim full HTML5 tree construction or byte-identical output to another converter. Complex table spans, adoption agency recovery, and incremental byte-stream tokenization remain unsupported. External DOM parsers can drive the renderer directly.

Validation should compare rendered semantics, not just Markdown spelling. Run the unit tests, CLI tests and stress corpus before publishing a release.
