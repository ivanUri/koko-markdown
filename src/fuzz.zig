const std = @import("std");
const md = @import("root.zig");
fn fuzzOne(_: void, smith: *std.testing.Smith) !void {
    var input: [64 * 1024]u8 = undefined;
    const input_len = smith.slice(&input);
    const bytes = input[0..input_len];
    const a = std.testing.allocator;
    const output = md.convert(a, bytes, .{ .max_input_bytes = 1024 * 1024 }) catch return;
    defer a.free(output);
    const second = try md.convert(a, bytes, .{ .max_input_bytes = 1024 * 1024 });
    defer a.free(second);
    try std.testing.expectEqualStrings(output, second);
}
test "HTML conversion fuzz" {
    try std.testing.fuzz({}, fuzzOne, .{});
}
