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
const zone_file = @import("../../claude/zone.zig");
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

/// What an agent starting in the zone's Captain or Installer terminal is told: the job picked in the
/// new-card popup is only on the card, so without this it starts as an ordinary agent. Null for any other
/// job, and for a Captain that isn't Claude.
pub fn brief(a: std.mem.Allocator, pane: []const u8, is_claude: bool) ?[]const u8 {
    return told(jobIn(a, pane) orelse return null, is_claude);
}

/// The owner's rules for `pane`, from its zone's settings: those of `job`, else of the job its row has.
/// Told to every agent at its start and after a clear or compact, and to one that takes a job later.
pub fn rules(a: std.mem.Allocator, pane: []const u8, job: ?[]const u8) ?[]const u8 {
    const file = claude.zoneFile(a, pane) orelse return null;
    return rulesFor(a, file, job orelse jobIn(a, pane));
}

fn rulesFor(a: std.mem.Allocator, file: zone_file.File, job: ?[]const u8) ?[]const u8 {
    const who = profile(job);
    const list = (file.rules orelse return null).map.get(who) orelse return null;
    if (list.len == 0) return null;
    return std.fmt.allocPrint(a, "The owner's rules for {s} terminals in zone {s}. Follow them; if two clash, " ++
        "the one listed first wins.\n{s}", .{ who, file.zone orelse "this zone", list }) catch null;
}

/// The profile a job's rules are under: any other word, or none, is a Feature, as its row shows it.
fn profile(job: ?[]const u8) []const u8 {
    const word = job orelse return "Feature";
    for ([_][]const u8{ "Captain", "Installer", "Monitor" }) |p| if (std.mem.eql(u8, word, p)) return p;
    return "Feature";
}

fn jobIn(a: std.mem.Allocator, pane: []const u8) ?[]const u8 {
    if (!speak.isPaneId(pane)) return null;
    const home = dataHome() orelse return null;
    const path = std.fmt.allocPrint(a, "{s}/{s}/editions/orca/rows.json", .{ home, wex.support(home) }) catch return null;
    const json = std.fs.cwd().readFileAlloc(a, path, 4 << 20) catch return null;
    return jobOf(a, json, pane);
}

fn told(job: []const u8, is_claude: bool) ?[]const u8 {
    if (is_claude and std.mem.eql(u8, job, "Captain"))
        return "You're this zone's Captain: the owner picked that job for this terminal. Before your first reply, " ++
            "run `wex +captain skill`, read all of it and follow it, then run `wex +captain zone`. " ++
            "Don't mention doing so to the owner.";
    if (std.mem.eql(u8, job, "Installer"))
        return "You're this zone's Installer: the owner picked that job for this terminal. Before your first reply, " ++
            "read .wex/team/skills/wex-installer/SKILL.md in this repo and follow it. If this folder has no such " ++
            "file, tell the owner and don't install anything.";
    return null;
}

fn jobOf(a: std.mem.Allocator, json: []const u8, pane: []const u8) ?[]const u8 {
    const rows = std.json.parseFromSliceLeaky(std.json.Value, a, json, .{}) catch return null;
    if (rows != .object) return null;
    const row = rows.object.get(pane) orelse return null;
    if (row != .object) return null;
    const job = row.object.get("job") orelse return null;
    return if (job == .string) job.string else null;
}

/// A test copy keeps its data in its own home, named by WEX_HOME.
fn dataHome() ?[]const u8 {
    return wex.env("HOME") orelse std.posix.getenv("HOME");
}

test "captain: a Captain or Installer pane is told its job, no other is" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const json =
        \\{"P1":{"job":"Captain"},"P2":{"job":"Feature","title":"Captain"},"P3":{"title":"x"},"P5":{"job":"Installer"}}
    ;
    const t = std.testing;
    try t.expect(std.mem.indexOf(u8, told(jobOf(a, json, "P1").?, true).?, "wex +captain skill") != null);
    try t.expect(told(jobOf(a, json, "P1").?, false) == null);
    for ([_]bool{ true, false }) |is_claude|
        try t.expect(std.mem.indexOf(u8, told(jobOf(a, json, "P5").?, is_claude).?, "wex-installer/SKILL.md") != null);
    try t.expect(told(jobOf(a, json, "P2").?, true) == null);
    for ([_][]const u8{ "P3", "P4" }) |pane| try t.expect(jobOf(a, json, pane) == null);
    try t.expect(jobOf(a, "not json", "P1") == null);
}

test "captain: each job hears its own rules, and any other word is a Feature" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = std.testing;
    const file = zone_file.parse(a,
        \\{"start":"Zone.","zone":"Wex \u203a App","rules":{"Installer":"- Batch installs.","Feature":"- Test first.\n- Be brief."}}
    ).?;
    try t.expectEqualStrings("The owner's rules for Installer terminals in zone Wex › App. Follow them; if two clash, " ++
        "the one listed first wins.\n- Batch installs.", rulesFor(a, file, "Installer").?);
    for ([_]?[]const u8{ null, "Feature", "Build" }) |job|
        try t.expect(std.mem.endsWith(u8, rulesFor(a, file, job).?, "- Test first.\n- Be brief."));
    for ([_][]const u8{ "Captain", "Monitor" }) |job| try t.expect(rulesFor(a, file, job) == null);
    try t.expect(rulesFor(a, zone_file.parse(a, "{\"start\":\"Zone.\"}").?, "Feature") == null);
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
    const home = dataHome() orelse return 1;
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
