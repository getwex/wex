//! The helper terminals an agent opened with `+open-terminal`. Each belongs
//! to the feature its opener named (`+ticket working`), kept in
//! `helper-features.json`, and ends with it: `+feature done` closes them
//! (feature.zig). No timer closes one: the agent that opened it decides,
//! and keeps one for what's next with `+feature keep` (`helper-keeps.json`).
//! `+peers` lists them; `+close-terminal` closes one.

const std = @import("std");
const Allocator = std.mem.Allocator;
const session = @import("../../tmux/session.zig");
const launch = @import("../../tmux_launch.zig");
const wex = @import("../../wex.zig");

pub const Helper = struct {
    /// Its tmux session ("$97"), which `+close-terminal` takes.
    id: []const u8,
    name: []const u8,
    /// Its Wex pane id, which the feature and keep files go by.
    surface: []const u8 = "",
    /// The feature it was opened for; empty when its opener had none named,
    /// or it was kept for what came next.
    feature: []const u8 = "",
    /// Why its opener kept it past its feature's end; empty when it didn't.
    kept: []const u8 = "",
    /// The title it was opened with, where Wex kept one.
    title: []const u8,
    /// `@lostty_claude`: working, waiting, or empty when its agent is idle.
    state: []const u8,
};

pub const format = "#{session_id}\t#{session_name}\t#{@lostty_surface}\t#{@lostty_claude}";

/// The helpers `opener` (a Wex pane id) opened, from `spawned` (helper pane
/// → opener pane), `titles` (Orca's rows.json) and `listed` (list-sessions
/// -F format).
pub fn of(alloc: Allocator, opener: []const u8, spawned: []const u8, titles: []const u8, listed: []const u8) ![]Helper {
    const parents = std.json.parseFromSliceLeaky(std.json.Value, alloc, spawned, .{}) catch return &.{};
    if (parents != .object) return &.{};
    const rows = std.json.parseFromSliceLeaky(std.json.Value, alloc, titles, .{}) catch std.json.Value{ .null = {} };
    var list: std.ArrayList(Helper) = .empty;
    var lines = std.mem.tokenizeAny(u8, listed, "\r\n");
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        const id = fields.next() orelse continue;
        const name = fields.next() orelse continue;
        const surface = fields.next() orelse continue;
        const state = fields.next() orelse continue;
        const parent = parents.object.get(surface) orelse continue;
        if (parent != .string or !std.mem.eql(u8, parent.string, opener)) continue;
        try list.append(alloc, .{
            .id = id,
            .name = name,
            .surface = surface,
            .title = title(rows, surface),
            .state = state,
        });
    }
    return list.items;
}

fn title(rows: std.json.Value, surface: []const u8) []const u8 {
    if (rows != .object) return "";
    const row = rows.object.get(surface) orelse return "";
    if (row != .object) return "";
    const value = row.object.get("title") orelse return "";
    return if (value == .string) value.string else "";
}

/// How a helper ends, said wherever Wex names one.
pub const ends = "Send follow-ups to the same terminal. It closes with its feature: run `wex +feature done` once that's installed or parked (`wex +feature keep '<id>' \"<why>\"` first carries one into what's next).";

/// The helpers listed for their opener, with the feature each is for; null with none.
pub fn listNote(alloc: Allocator, helpers: []const Helper, skip: ?[]const u8) !?[]const u8 {
    var out: std.Io.Writer.Allocating = .init(alloc);
    var count: usize = 0;
    for (helpers) |helper| {
        if (skip) |id| if (std.mem.eql(u8, id, helper.id)) continue;
        if (count == 0) try out.writer.writeAll("Helpers you opened. " ++ ends ++ "\n");
        count += 1;
        try out.writer.print("- {s} {s}", .{ helper.id, helper.name });
        if (helper.title.len > 0) try out.writer.print(" · {s}", .{helper.title});
        if (helper.kept.len > 0) {
            try out.writer.print(" · kept: {s}", .{helper.kept});
        } else if (helper.feature.len > 0) {
            try out.writer.print(" · for \"{s}\"", .{helper.feature});
        }
        try out.writer.print(" · {s}\n", .{if (helper.state.len == 0) "idle" else helper.state});
    }
    if (count == 0) return null;
    return try out.toOwnedSlice();
}

/// Orca's data folder, where `spawned.json` and the helper files are.
pub fn orcaDir(alloc: Allocator) ?[]const u8 {
    const home = std.posix.getenv("HOME") orelse return null;
    return std.fs.path.join(alloc, &.{ home, wex.support(home), "editions/orca" }) catch null;
}

pub const features_file = "helper-features.json";
pub const keeps_file = "helper-keeps.json";

/// A file of helper pane → text; empty when it's missing or unreadable.
pub fn readMap(alloc: Allocator, name: []const u8) std.json.ObjectMap {
    const empty = std.json.ObjectMap.init(alloc);
    const dir = orcaDir(alloc) orelse return empty;
    const path = std.fs.path.join(alloc, &.{ dir, name }) catch return empty;
    const text = std.fs.cwd().readFileAlloc(alloc, path, 1 << 20) catch return empty;
    const value = std.json.parseFromSliceLeaky(std.json.Value, alloc, text, .{}) catch return empty;
    return if (value == .object) value.object else empty;
}

pub fn writeMap(alloc: Allocator, name: []const u8, map: std.json.ObjectMap) void {
    const dir = orcaDir(alloc) orelse return;
    std.fs.cwd().makePath(dir) catch return;
    const path = std.fs.path.join(alloc, &.{ dir, name }) catch return;
    const text = std.json.Stringify.valueAlloc(alloc, std.json.Value{ .object = map }, .{}) catch return;
    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return;
    std.fs.cwd().writeFile(.{ .sub_path = tmp, .data = text }) catch return;
    std.fs.cwd().rename(tmp, path) catch {};
}

/// Each helper's feature and keep, from those files.
pub fn withFeatures(helpers: []Helper, features: std.json.ObjectMap, keeps: std.json.ObjectMap) void {
    for (helpers) |*helper| {
        if (features.get(helper.surface)) |v| if (v == .string) {
            helper.feature = v.string;
        };
        if (keeps.get(helper.surface)) |v| if (v == .string) {
            helper.kept = v.string;
        };
    }
}

/// Closes helper `id`'s tmux session; its tab closes with it.
pub fn kill(alloc: Allocator, id: []const u8) bool {
    const tmux = session.findTmux(alloc, std.posix.getenv("PATH"), launch.isExecutable) orelse return false;
    return launch.runTmux(alloc, &.{ tmux, "-L", session.socket, "kill-session", "-t", id }) != null;
}

/// The helpers the pane `opener` opened, as they are now; empty when Wex
/// or its files aren't there.
pub fn read(alloc: Allocator, opener: []const u8) []Helper {
    const home = std.posix.getenv("HOME") orelse return &.{};
    const dir = std.fs.path.join(alloc, &.{ home, wex.support(home), "editions/orca" }) catch return &.{};
    var folder = std.fs.cwd().openDir(dir, .{}) catch return &.{};
    defer folder.close();
    const spawned = folder.readFileAlloc(alloc, "spawned.json", 1 << 20) catch return &.{};
    const titles = folder.readFileAlloc(alloc, "rows.json", 4 << 20) catch "";
    const tmux = session.findTmux(alloc, std.posix.getenv("PATH"), launch.isExecutable) orelse return &.{};
    const listed = launch.runTmux(alloc, &.{ tmux, "-L", session.socket, "list-sessions", "-F", format }) orelse return &.{};
    const list = of(alloc, opener, spawned, titles, listed) catch return &.{};
    withFeatures(list, readMap(alloc, features_file), readMap(alloc, keeps_file));
    return list;
}

/// The note listing this terminal's helpers, or null.
pub fn note(alloc: Allocator, skip: ?[]const u8) ?[]const u8 {
    const opener = wex.env("SURFACE") orelse return null;
    return listNote(alloc, read(alloc, opener), skip) catch null;
}

pub const close_usage = "usage: wex +close-terminal '<id>'   (a helper you opened, as `+open-terminal` printed it, such as '$97')\n";

/// Runs `+close-terminal <id>`: 0 closed, 1 refused, 2 a bad call.
pub fn close(alloc: Allocator, argv: []const []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !u8 {
    const id = for (argv, 0..) |arg, i| {
        if (std.mem.eql(u8, arg, "+close-terminal") and i + 1 < argv.len) break argv[i + 1];
    } else {
        try err.writeAll(close_usage);
        return 2;
    };
    const opener = wex.env("SURFACE") orelse {
        try err.writeAll("close-terminal: run it from the Wex terminal that opened the helper\n");
        return 1;
    };
    const helpers = read(alloc, opener);
    const helper = for (helpers) |h| {
        if (std.mem.eql(u8, h.id, id) or std.mem.eql(u8, h.name, id)) break h;
    } else {
        try err.print("close-terminal: {s} isn't a helper this terminal opened\n", .{id});
        return 1;
    };
    if (std.mem.eql(u8, helper.state, "working")) {
        try err.print("close-terminal: {s} is still working; wait until it's done\n", .{helper.id});
        return 1;
    }
    if (!kill(alloc, helper.id)) {
        try err.print("close-terminal: tmux couldn't close {s}\n", .{helper.id});
        return 1;
    }
    try out.print("closed {s} {s}\n", .{ helper.id, helper.name });
    return 0;
}

const testing = std.testing;

test "helpers: the ones a pane opened, each with what it's for" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const spawned =
        \\{"H1":"ME","H2":"ME","H3":"ME","H4":"ME","X1":"OTHER"}
    ;
    const titles =
        \\{"H1":{"title":"Gemini: probe","job":"Research"}}
    ;
    const listed = "$1\thelp-1\tH1\t\n$2\thelp-2\tH2\tworking\n$3\thelp-3\tH3\twaiting\n$4\tx\tX1\t\n$5\tme\tME\tworking\n$6\thelp-4\tH4\twaiting\n";
    const helpers = try of(a, "ME", spawned, titles, listed);
    try testing.expectEqual(@as(usize, 4), helpers.len);
    try testing.expectEqualStrings("Gemini: probe", helpers[0].title);
    try testing.expectEqualStrings("H1", helpers[0].surface);

    // Each is listed with what it's for; no idle time, which says nothing about whether it's needed.
    var features = std.json.ObjectMap.init(a);
    try features.put("H1", .{ .string = "Steady tab names" });
    var keeps = std.json.ObjectMap.init(a);
    try keeps.put("H4", .{ .string = "bug not confirmed yet" });
    withFeatures(helpers, features, keeps);
    const text = (try listNote(a, helpers, null)).?;
    try testing.expect(std.mem.indexOf(u8, text, "- $1 help-1 · Gemini: probe · for \"Steady tab names\" · idle\n") != null);
    try testing.expect(std.mem.indexOf(u8, text, "- $2 help-2 · working\n") != null);
    try testing.expect(std.mem.indexOf(u8, text, "- $6 help-4 · kept: bug not confirmed yet · waiting\n") != null);
    try testing.expect(std.mem.indexOf(u8, text, "m\n") == null);
    try testing.expect(std.mem.indexOf(u8, text, "wex +feature done") != null);
    try testing.expect(std.mem.indexOf(u8, (try listNote(a, helpers, "$1")).?, "$1 ") == null);
}

test "helpers: no map, no helpers" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqual(@as(usize, 0), (try of(arena.allocator(), "ME", "", "", "$1\th\tH1\t\n")).len);
}
