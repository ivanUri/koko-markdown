const std = @import("std");
const md = @import("root.zig");
fn fuzzOne(_: void, input: []const u8) !void {
    const a = std.testing.allocator;
    const output = md.convert(a, input, .{ .max_input_bytes = 1024 * 1024 }) catch return;
    defer a.free(output);
    const second = try md.convert(a, input, .{ .max_input_bytes = 1024 * 1024 });
    defer a.free(second);
    try std.testing.expectEqualStrings(output, second);
}
test "HTML conversion fuzz" {
    try std.testing.fuzz({}, fuzzOne, .{});
}
