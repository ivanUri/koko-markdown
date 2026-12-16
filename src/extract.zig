const std = @import("std");
const S = []const u8;
// Conservative candidate selection. No allocation; retain original input if uncertain.
pub fn select(input: S) S {
    var best: S = input;
    var best_score: usize = 0;
    var i: usize = 0;
    while (i < input.len) : (i += 1) {
        if (input[i] != '<') continue;
        if (std.mem.startsWith(u8, input[i..], "<!--")) {
            const end = std.mem.find(u8, input[i + 4 ..], "-->") orelse break;
            i += end + 6;
            continue;
        }
        const tail = input[i + 1 ..];
        if (rawEnd(input, i)) |end| {
            i = end;
            continue;
        }
        var matched = false;
        for ([_]S{ "article", "main" }) |tag| {
            if (tail.len <= tag.len or !std.ascii.eqlIgnoreCase(tail[0..tag.len], tag)) continue;
            if (tail[tag.len] != '>' and !std.ascii.isWhitespace(tail[tag.len])) continue;
            const start = tagEnd(input, i + 1) orelse continue;
            matched = true;
            var j = start + 1;
            while (j < input.len) : (j += 1) {
                if (input[j] != '<') continue;
                if (rawEnd(input, j)) |end| {
                    j = end;
                    continue;
                }
                if (std.mem.startsWith(u8, input[j..], "<!--")) {
                    const end = std.mem.find(u8, input[j + 4 ..], "-->") orelse break;
                    j += end + 6;
                    continue;
                }
                if (input.len - j < tag.len + 3 or input[j + 1] != '/' or !std.ascii.eqlIgnoreCase(input[j + 2 ..][0..tag.len], tag)) {
                    if (tagEnd(input, j + 1)) |end| j = end;
                    continue;
                }
                const suffix = j + 2 + tag.len;
                if (suffix >= input.len or (input[suffix] != '>' and !std.ascii.isWhitespace(input[suffix]))) continue;
                const close_end = std.mem.findScalarPos(u8, input, suffix, '>') orelse continue;
                const candidate = input[start + 1 .. j];
                const score = density(candidate);
                if (score > best_score and score >= 80) {
                    best = candidate;
                    best_score = score;
                }
                j = close_end;
                break;
            }
            // Skip scanned candidate to bound repeated scans.
            i = @min(j, input.len - 1);
            break;
        }
        if (!matched) {
            if (tagEnd(input, i + 1)) |end| i = end;
        }
    }
    return best;
}
fn tagEnd(s: S, start: usize) ?usize {
    var quote: u8 = 0;
    for (s[start..], start..) |c, i| {
        if (quote != 0) {
            if (c == quote) quote = 0;
        } else if (c == '"' or c == 39) {
            quote = c;
        } else if (c == '>') return i;
    }
    return null;
}
// Skip raw-text elements so markup-looking script contents cannot become candidates.
fn rawEnd(s: S, start: usize) ?usize {
    const tail = s[start + 1 ..];
    for ([_]S{ "script", "style", "textarea", "title" }) |tag| {
        if (tail.len <= tag.len or !std.ascii.eqlIgnoreCase(tail[0..tag.len], tag)) continue;
        if (tail[tag.len] != '>' and !std.ascii.isWhitespace(tail[tag.len])) continue;
        const open_end = tagEnd(s, start + 1) orelse return s.len - 1;
        var i = open_end + 1;
        while (i < s.len) : (i += 1) {
            if (s.len - i < tag.len + 3 or s[i] != '<' or s[i + 1] != '/') continue;
            if (!std.ascii.eqlIgnoreCase(s[i + 2 ..][0..tag.len], tag)) continue;
            const suffix = i + 2 + tag.len;
            if (s[suffix] != '>' and !std.ascii.isWhitespace(s[suffix])) continue;
            return tagEnd(s, suffix) orelse s.len - 1;
        }
        return s.len - 1;
    }
    return null;
}

fn density(s: S) usize {
    var link = false;
    var count: usize = 0;
    var linked: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] == '<') {
            if (std.mem.startsWith(u8, s[i..], "<!--")) {
                const end = std.mem.find(u8, s[i + 4 ..], "-->") orelse break;
                i += end + 6;
                continue;
            }
            if (rawEnd(s, i)) |end| {
                i = end;
                continue;
            }
            const end = tagEnd(s, i + 1) orelse break;
            const name = s[i + 1 .. end];
            if (name.len >= 1 and std.ascii.toLower(name[0]) == 'a' and (name.len == 1 or std.ascii.isWhitespace(name[1]))) link = true;
            if (name.len >= 2 and name[0] == '/' and std.ascii.toLower(name[1]) == 'a' and (name.len == 2 or std.ascii.isWhitespace(name[2]))) link = false;
            i = end;
        } else if (!std.ascii.isWhitespace(s[i])) {
            count += 1;
            if (link) linked += 1;
        }
    }
    return count -| (linked *| 3);
}
test "select article over surrounding chrome" {
    const body = "This article contains substantial original prose with enough text to exceed the conservative threshold for selection.";
    try std.testing.expectEqualStrings(body, select("<div>Menu</div><article>" ++ body ++ "</article><div>Footer</div>"));
}

test "extract ignores commented candidates and quoted delimiters" {
    const body = "This article contains substantial original prose with enough text to exceed the conservative threshold for selection.";
    try std.testing.expectEqualStrings(body, select("<!-- <article>" ++ body ++ body ++ "</article> --><main title='>'>" ++ body ++ "</main>"));
}

test "extract accepts whitespace before closing tag delimiter" {
    const body = "This article contains substantial original prose with enough text to exceed the conservative threshold for selection.";
    try std.testing.expectEqualStrings(body, select("<article>" ++ body ++ "</article   >"));
}

test "extract ignores fake candidates in script and comments" {
    const body = "This article contains substantial original prose with enough text to exceed the conservative threshold for selection.";
    try std.testing.expectEqualStrings(body, select("<script><article>" ++ body ++ body ++ "</article></script><main>" ++ body ++ "</main>"));
    const inner = body ++ "<!-- </article> -->" ++ body;
    try std.testing.expectEqualStrings(inner, select("<article>" ++ inner ++ "</article>"));
}

test "density ignores raw text and quoted attributes" {
    try std.testing.expectEqual(@as(usize, 4), density("<p title='> fake text'>word</p><script>ignored text</script><!-- ignored -->"));
    try std.testing.expectEqual(@as(usize, 4), density("<a href='/'>link</a   >wordwordword"));
}

test "extract ignores markup inside quoted attributes" {
    const body = "This article contains substantial original prose with enough text to exceed the conservative threshold for selection.";
    try std.testing.expectEqualStrings(body, select("<div title='<article>" ++ body ++ body ++ "</article>'></div><main>" ++ body ++ "</main>"));
    const inner = "<span title='</article>'>" ++ body ++ "</span>";
    try std.testing.expectEqualStrings(inner, select("<article>" ++ inner ++ "</article>"));
}
