const std = @import("std");
const md = @import("koko_markdown");
const S = []const u8;
const eq = std.mem.eql;
pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const io = init.io;
    var options: md.Options = .{};
    var input: ?S = null;
    var output: ?S = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (eq(u8, arg, "--help")) {
            std.debug.print("koko-markdown [input.html|-] [-o output.md] [--mode ai|standard] [--base-url URL] [--no-images] [--setext] [--text-links] [--extract-main] [--safe-links] [--preserve-complex-html] [--bullet dash|star|plus]\n", .{});
            return;
        } else if (eq(u8, arg, "--setext")) options.heading_style = .setext else if (eq(u8, arg, "--extract-main")) options.extract_main = true else if (eq(u8, arg, "--safe-links")) options.safe_links = true else if (eq(u8, arg, "--preserve-complex-html")) options.preserve_complex_html = true else if (eq(u8, arg, "--text-links")) options.links = .text else if (eq(u8, arg, "--bullet")) {
            i += 1;
            if (i >= args.len) return error.MissingArgument;
            options.bullet = std.meta.stringToEnum(@TypeOf(options.bullet), args[i]) orelse return error.InvalidBullet;
        } else if (eq(u8, arg, "--no-images")) options.include_images = false else if (eq(u8, arg, "--mode") or eq(u8, arg, "--base-url") or eq(u8, arg, "-o")) {
            i += 1;
            if (i >= args.len) return error.MissingArgument;
            if (eq(u8, arg, "-o")) output = args[i] else if (eq(u8, arg, "--base-url")) options.base_url = args[i] else if (eq(u8, args[i], "ai")) options.mode = .ai else if (eq(u8, args[i], "standard")) options.mode = .standard else return error.InvalidMode;
        } else if (input != null or (arg.len > 1 and arg[0] == '-')) return error.InvalidArgument else input = arg;
    }
    const cwd = std.Io.Dir.cwd();
    const from_file = input != null and !eq(u8, input.?, "-");
    const source = if (from_file) try cwd.openFile(io, input.?, .{}) else std.Io.File.stdin();
    defer if (from_file) source.close(io);
    var buf: [8192]u8 = undefined;
    var reader = source.readerStreaming(io, &buf);
    const html = try reader.interface.allocRemaining(a, .limited(64 * 1024 * 1024));
    const result = try md.convert(init.gpa, html, options);
    defer init.gpa.free(result);
    const file = if (output) |path| try cwd.createFile(io, path, .{}) else std.Io.File.stdout();
    defer if (output != null) file.close(io);
    try file.writeStreamingAll(io, result);
    if (result.len != 0) try file.writeStreamingAll(io, "\n");
}
