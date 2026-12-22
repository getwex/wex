const std = @import("std");

test "captain: no close command or ambiguous target" {
    const t = std.testing;
    try t.expect(parse(&.{ "close", "Review" }) == null);
    try t.expect(parse(&.{ "tell", " " }) == null);
    try t.expect(parse(&.{ "zone", "other" }) == null);
    try t.expect(parse(&.{"show"}).? == .show);
    try t.expect(parse(&.{"zone"}).? == .zone);
    try t.expect(parse(&.{"skill"}).? == .skill);
    try t.expectEqualStrings("Tab titles", parse(&.{ "tell", "Tab titles" }).?.tell);
}

test "captain: show and tell reject invalid input without truncating" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.Invalid, payload(a, .show, "[]"));
    try std.testing.expectError(error.Invalid, payload(a, .{ .tell = "Review" }, " \n"));
    try std.testing.expectError(error.Invalid, payload(a, .{ .tell = "Review" }, "a" ** 4096));
    const value = try payload(a, .{ .tell = "Tab titles" }, "Please check\nthis.");
    try std.testing.expectEqualStrings("[\"tell\",\"Tab titles\",\"Please check\\nthis.\"]", value);
}

const wex = @import("../../wex.zig");
const protocol = @import("../../claude/protocol.zig");
const claude = @import("../../claude_state.zig");
const speak = @import("../../claude/speak.zig");
pub const Options = @import("job.zig").Options;
const Command = union(enum) { zone, skill, show, tell: []const u8 };
const usage = "usage: wex +captain zone | skill | show < reply.json | tell \"terminal name\" < message\n";

fn parse(args: []const []const u8) ?Command {
    if (args.len == 1) {
        if (std.mem.eql(u8, args[0], "zone")) return .zone;
        if (std.mem.eql(u8, args[0], "skill")) return .skill;
        if (std.mem.eql(u8, args[0], "show")) return .show;
    }
    if (args.len == 2 and std.mem.eql(u8, args[0], "tell") and std.mem.trim(u8, args[1], " \t\r\n").len != 0)
        return .{ .tell = args[1] };
    return null;
}

fn payload(a: std.mem.Allocator, cmd: Command, input: []const u8) ![]const u8 {
    const text = std.mem.trim(u8, input, " \r\n\t");
    if (text.len == 0 or !std.unicode.utf8ValidateSlice(text)) return error.Invalid;
    const value = switch (cmd) {
        .zone, .skill => return error.Invalid,
        .show => blk: {
            const obj = std.json.parseFromSliceLeaky(std.json.Value, a, text, .{}) catch return error.Invalid;
            if (obj != .object) return error.Invalid;
            const id = obj.object.get("id") orelse return error.Invalid;
            if (id != .string or id.string.len == 0) return error.Invalid;
            break :blk text;
        },
        .tell => |target| try std.json.Stringify.valueAlloc(a, &[_][]const u8{ "tell", target, text }, .{}),
    };
    if (value.len > protocol.json_max) return error.Invalid;
    return value;
}

/// The `captain` command prints the Captain's zone, shows a structured
/// attachment on a reply, or queues a message for a lead in the zone.
pub fn run(gpa: std.mem.Allocator) !u8 {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const args = try std.process.argsAlloc(a);
    const err = std.fs.File.stderr();
    const cmd = parse(if (args.len > 1 and std.mem.eql(u8, args[1], "+captain")) args[2..] else args[1..]) orelse {
        try err.writeAll(usage);
        return 2;
    };
    // The routine ships in the app, so a Captain in any folder has it.
    if (cmd == .skill) {
        const dir = std.posix.getenv("GHOSTTY_RESOURCES_DIR") orelse "";
        const file = try std.fmt.allocPrint(a, "{s}/lostty-skills/wex-captain/SKILL.md", .{dir});
        const text = std.fs.cwd().readFileAlloc(a, file, 1 << 20) catch {
            try err.writeAll("The Captain's routine isn't in this Wex build. Don't search for it: tell the owner.\n");
            return 1;
        };
        try std.fs.File.stdout().writeAll(text);
        return 0;
    }
    const pane = wex.env("SURFACE") orelse "";
    if (!speak.isPaneId(pane)) {
        try err.writeAll("Run this in a Wex Captain terminal.\n");
        return 1;
    }
    // A test copy keeps its data in its own home, named by WEX_HOME.
    const home = wex.env("HOME") orelse std.posix.getenv("HOME") orelse return 1;
    const path = try std.fmt.allocPrint(a, "{s}/{s}/editions/orca/captain/{s}.txt", .{ home, wex.support(home), pane });
    const zone = std.fs.cwd().readFileAlloc(a, path, 4 << 20) catch "";
    if (zone.len == 0) {
        try err.writeAll("No Captain digest for this pane. Check the zone and job, then retry.\n");
        return 1;
    }
    if (cmd == .zone) {
        try std.fs.File.stdout().writeAll(zone);
        return 0;
    }
    var buf: [4096]u8 = undefined;
    var reader = std.fs.File.stdin().reader(&buf);
    const input = reader.interface.allocRemaining(a, .limited(4096)) catch "";
    const value = payload(a, cmd, input) catch {
        try err.writeAll("Invalid or oversized Captain input (1476 bytes including envelope).\n" ++ usage);
        return 2;
    };
    const seq = try protocol.encodeUserVar(a, "LOSTTY_CAPTAIN", value, claude.inTmux());
    if (!claude.send(a, seq)) {
        try err.writeAll("Could not reach Wex.\n");
        return 1;
    }
    try std.fs.File.stdout().writeAll("Request sent to Wex. Check the Captain card for the result.\n");
    return 0;
}
