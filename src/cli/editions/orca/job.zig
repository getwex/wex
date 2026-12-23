const std = @import("std");
const Allocator = std.mem.Allocator;
const Action = @import("../../ghostty.zig").Action;
const protocol = @import("../../claude/protocol.zig");
const wex = @import("../../wex.zig");
const claude_state = @import("../../claude_state.zig");
const ticket = @import("../../ticket.zig");
const captain = @import("captain.zig");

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

const usage = "usage: wex +job \"<word>\"\n";

/// The `job` command names what a terminal's agent does, `wex +job
/// Build`, for its row in a card it shares with its royal (the Orca
/// edition's stacked cards). It makes no ticket and changes nothing the
/// agent may do; an Installer is told to follow its routine's skill, and
/// its card shows the install queue. The word reaches the app through
/// the LOSTTY_TICKET user var as `["job", "<word>"]`. No word, or more
/// than one argument, prints usage and exits 2; outside a Wex terminal
/// it says so and exits 1.
pub fn run(gpa: Allocator) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    const stderr = std.fs.File.stderr();
    const argv = try std.process.argsAlloc(alloc);
    const word = parse(argv) orelse {
        try stderr.writeAll(usage);
        return 2;
    };
    const value = try ticket.json(alloc, &.{ "job", word });
    const seq = try protocol.encodeUserVar(alloc, ticket.user_var_name, value, claude_state.inTmux());
    if (wex.env("SURFACE") == null or !claude_state.send(alloc, seq)) {
        try stderr.writeAll("Not in a Wex terminal\n");
        return 1;
    }
    var out_buf: [256]u8 = undefined;
    var out = std.fs.File.stdout().writer(&out_buf);
    try out.interface.writeAll(reply(word));
    if (captain.rules(alloc, wex.env("SURFACE").?, word)) |rules| try out.interface.print("{s}\n", .{rules});
    try out.interface.flush();
    return 0;
}

/// What the agent reads back: an Installer is pointed at its routine.
fn reply(word: []const u8) []const u8 {
    if (std.mem.eql(u8, word, "Captain")) return "Captain requested. Run wex +captain skill now, read all of it and follow it. Then run wex +captain zone to confirm.\n";
    if (std.mem.eql(u8, word, "Installer")) return "sent. Your terminal's row shows it, and your card shows the install queue.\n" ++
        "You're this zone's Installer: read .wex/team/skills/wex-installer/SKILL.md in this repo now and follow it.\n";
    return "sent. Your terminal's row shows it.\n";
}

/// The one word after `+job`, when it isn't blank.
fn parse(argv: []const []const u8) ?[]const u8 {
    var word: ?[]const u8 = null;
    for (argv[1..]) |arg| {
        if (std.mem.eql(u8, arg, "+job")) continue;
        if (word != null) return null;
        word = arg;
    }
    const job = word orelse return null;
    if (std.mem.trim(u8, job, " \t\r\n").len == 0) return null;
    return job;
}

test "job: parse" {
    const t = std.testing;
    try t.expectEqualStrings("Build", parse(&.{ "lostty", "+job", "Build" }).?);
    try t.expectEqualStrings("Bug fix", parse(&.{ "lostty", "+job", "Bug fix" }).?);
    try t.expect(parse(&.{ "lostty", "+job" }) == null);
    try t.expect(parse(&.{ "lostty", "+job", " " }) == null);
    try t.expect(parse(&.{ "lostty", "+job", "Build", "Verify" }) == null);
}

test "job: an Installer is pointed at its routine, other jobs aren't" {
    const t = std.testing;
    try t.expect(std.mem.indexOf(u8, reply("Captain"), "wex +captain skill") != null);
    try t.expect(std.mem.indexOf(u8, reply("Installer"), "wex-installer/SKILL.md") != null);
    try t.expectEqualStrings("sent. Your terminal's row shows it.\n", reply("Feature"));
}

test "job: the word reaches the app as a job report" {
    const t = std.testing;
    const value = try ticket.json(t.allocator, &.{ "job", "Build" });
    defer t.allocator.free(value);
    try t.expectEqualStrings("[\"job\",\"Build\"]", value);
}
