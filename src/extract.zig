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
        for ([_]S{ "article", "main" }) |tag| {
            if (tail.len <= tag.len or !std.ascii.eqlIgnoreCase(tail[0..tag.len], tag)) continue;
            if (tail[tag.len] != '>' and !std.ascii.isWhitespace(tail[tag.len])) continue;
            const start = tagEnd(input, i + 1) orelse continue;
            var j = start + 1;
            while (j < input.len) : (j += 1) {
                if (input[j] != '<' or input.len - j < tag.len + 3) continue;
                if (input[j + 1] != '/' or !std.ascii.eqlIgnoreCase(input[j + 2 ..][0..tag.len], tag)) continue;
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
fn density(s: S) usize {
    var in_tag = false;
    var link = false;
    var text: usize = 0;
    var linked: usize = 0;
    for (s, 0..) |c, i| {
        if (c == '<') {
            in_tag = true;
            if (i + 2 < s.len and std.ascii.toLower(s[i + 1]) == 'a' and (s[i + 2] == '>' or std.ascii.isWhitespace(s[i + 2]))) link = true;
            if (i + 3 < s.len and s[i + 1] == '/' and std.ascii.toLower(s[i + 2]) == 'a' and s[i + 3] == '>') link = false;
        } else if (c == '>' and in_tag) {
            in_tag = false;
        } else if (!in_tag and !std.ascii.isWhitespace(c)) {
            text += 1;
            if (link) linked += 1;
        }
    }
    return text -| (linked *| 3);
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
