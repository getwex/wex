const std = @import("std");
const Allocator = std.mem.Allocator;
const Action = @import("ghostty.zig").Action;
const helpers = @import("editions/orca/helpers.zig");

pub const Options = struct {
    pub fn deinit(self: Options) void {
        _ = self;
    }

    /// Enables "-h" and "--help" to work.
    pub fn help(self: Options) !void {
        _ = self;
        return Action.help_error;
    }
};

/// The `close-terminal` command (Orca edition) closes a helper terminal
/// this one opened with `+open-terminal`, once its feature is done: `wex
/// +close-terminal '<id>'`, the session id `+open-terminal` printed (or its
/// name). Its tab closes with it. Exits 1 when it isn't this terminal's
/// helper or is still working, 2 on a bad call.
pub fn run(gpa: Allocator) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    var stdout_buf: [512]u8 = undefined;
    var stdout_writer = std.fs.File.stdout().writer(&stdout_buf);
    defer stdout_writer.interface.flush() catch {};
    var stderr_buf: [512]u8 = undefined;
    var stderr_writer = std.fs.File.stderr().writer(&stderr_buf);
    defer stderr_writer.interface.flush() catch {};
    return helpers.close(alloc, try std.process.argsAlloc(alloc), &stdout_writer.interface, &stderr_writer.interface);
}
