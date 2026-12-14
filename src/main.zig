const std = @import("std");
const md = @import("koko_markdown");
const S = []const u8;
const eq = std.mem.eql;
const version = "0.1.0-dev";

const CountingWriter = struct {
    target: *std.Io.Writer,
    interface: std.Io.Writer,
    count: usize = 0,

    fn init(target: *std.Io.Writer) CountingWriter {
        return .{
            .target = target,
            .interface = .{
                .vtable = &.{ .drain = drain },
                .buffer = &.{},
            },
        };
    }

    fn drain(io_writer: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *CountingWriter = @alignCast(@fieldParentPtr("interface", io_writer));
        var written: usize = 0;
        for (data[0 .. data.len - 1]) |part| {
            try self.target.writeAll(part);
            written += part.len;
        }
        if (splat != 0) {
            const last = data[data.len - 1];
            for (0..splat) |_| try self.target.writeAll(last);
            written += last.len * splat;
        }
        self.count += written;
        return written;
    }
};

fn streamConvert(init: std.process.Init, source: std.Io.File, output: std.Io.File, options: md.Options) !void {
    var read_buffer: [8192]u8 = undefined;
    var reader = source.readerStreaming(init.io, &read_buffer);
    var write_buffer: [8192]u8 = undefined;
    var writer = output.writerStreaming(init.io, &write_buffer);
    var counting = CountingWriter.init(&writer.interface);
    var stream = try md.Stream.init(init.gpa, &counting.interface, options);
    defer stream.deinit();
    var chunk: [8192]u8 = undefined;
    while (true) {
        const n = try reader.interface.readSliceShort(&chunk);
        if (n == 0) break;
        try stream.feed(chunk[0..n]);
    }
    try stream.finish();
    try counting.interface.flush();
    if (counting.count != 0) {
        try writer.interface.writeAll("\n");
        try writer.interface.flush();
    }
}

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
        if (eq(u8, arg, "--help") or eq(u8, arg, "-h")) {
            std.debug.print("koko-markdown {s}\nUsage: koko-markdown [input.html|-] [-o output.md] [options]\nOptions: --mode ai|standard --base-url URL --no-images --setext --text-links --extract-main --safe-links --preserve-complex-html --bullet dash|star|plus --max-input-bytes N --max-literal-bytes N --max-depth N --version\n", .{version});
            return;
        } else if (eq(u8, arg, "--version") or eq(u8, arg, "-V")) {
            std.debug.print("koko-markdown {s}\n", .{version});
            return;
        } else if (eq(u8, arg, "--setext")) options.heading_style = .setext else if (eq(u8, arg, "--extract-main")) options.extract_main = true else if (eq(u8, arg, "--safe-links")) options.safe_links = true else if (eq(u8, arg, "--preserve-complex-html")) options.preserve_complex_html = true else if (eq(u8, arg, "--text-links")) options.links = .text else if (eq(u8, arg, "--bullet")) {
            i += 1;
            if (i >= args.len) return error.MissingArgument;
            options.bullet = std.meta.stringToEnum(@TypeOf(options.bullet), args[i]) orelse return error.InvalidBullet;
        } else if (eq(u8, arg, "--no-images")) options.include_images = false else if (eq(u8, arg, "--mode") or eq(u8, arg, "--base-url") or eq(u8, arg, "-o")) {
            i += 1;
            if (i >= args.len) return error.MissingArgument;
            if (eq(u8, arg, "-o")) output = args[i] else if (eq(u8, arg, "--base-url")) options.base_url = args[i] else if (eq(u8, args[i], "ai")) options.mode = .ai else if (eq(u8, args[i], "standard")) options.mode = .standard else return error.InvalidMode;
        } else if (eq(u8, arg, "--max-input-bytes") or eq(u8, arg, "--max-literal-bytes") or eq(u8, arg, "--max-depth")) {
            i += 1;
            if (i >= args.len) return error.MissingArgument;
            const limit = std.fmt.parseInt(usize, args[i], 10) catch return error.InvalidLimit;
            if (eq(u8, arg, "--max-input-bytes")) options.max_input_bytes = limit else if (eq(u8, arg, "--max-literal-bytes")) options.max_literal_bytes = limit else options.max_depth = limit;
        } else if (input != null or (arg.len > 1 and arg[0] == '-')) return error.InvalidArgument else input = arg;
    }
    const cwd = std.Io.Dir.cwd();
    const from_file = input != null and !eq(u8, input.?, "-");
    const source = if (from_file) try cwd.openFile(io, input.?, .{}) else std.Io.File.stdin();
    defer if (from_file) source.close(io);
    const file = if (output) |path| try cwd.createFile(io, path, .{}) else std.Io.File.stdout();
    defer if (output != null) file.close(io);
    if (!options.extract_main and !options.preserve_complex_html) {
        return streamConvert(init, source, file, options);
    }

    var buf: [8192]u8 = undefined;
    var reader = source.readerStreaming(io, &buf);
    const html = try reader.interface.allocRemaining(a, .limited(64 * 1024 * 1024));
    const result = try md.convert(init.gpa, html, options);
    defer init.gpa.free(result);
    try file.writeStreamingAll(io, result);
    if (result.len != 0) try file.writeStreamingAll(io, "\n");
}
