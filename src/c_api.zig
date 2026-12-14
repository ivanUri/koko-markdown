const std = @import("std");
const md = @import("root.zig");
// Caller owns output buffer. Return 0 on success, 1 if capacity is insufficient,
// 2 on conversion failure, 3 on invalid arguments. No allocation crosses ABI.
export fn koko_markdown_convert(input: ?[*]const u8, input_len: usize, output: ?[*]u8, capacity: usize, required: ?*usize) c_int {
    const size = required orelse return 3;
    size.* = 0;
    if (input == null and input_len != 0) return 3;
    if (output == null and capacity != 0) return 3;
    const source: []const u8 = if (input) |p| p[0..input_len] else "";
    const a = std.heap.page_allocator;
    const result = md.convert(a, source, .{}) catch return 2;
    defer a.free(result);
    size.* = result.len;
    if (capacity < result.len) return 1;
    if (result.len != 0) @memcpy(output.?[0..result.len], result);
    return 0;
}
export fn koko_markdown_abi_version() c_uint {
    return 1;
}
test "C ABI size query and conversion" {
    var n: usize = 0;
    try std.testing.expectEqual(@as(c_int, 1), koko_markdown_convert("<p>Hi</p>", 9, null, 0, &n));
    var out: [2]u8 = undefined;
    try std.testing.expectEqual(@as(c_int, 0), koko_markdown_convert("<p>Hi</p>", 9, &out, out.len, &n));
    try std.testing.expectEqualStrings("Hi", &out);
}
