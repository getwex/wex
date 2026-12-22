//! The `feature` command (Orca edition): a terminal's feature ends, and
//! what it opened for it ends with it. The agent names its feature with
//! `wex +ticket working "<feature>"`; each helper it opens is that
//! feature's (helpers.zig). When the feature is installed or parked, the
//! agent runs `wex +feature done` (or `parked`): its helpers close, its
//! debug windows quit and are queued for cleanup, and its pages in the
//! side menu dim. `wex +feature keep '<id>' "<why>"` first carries a helper
//! into what's next. Nothing closes on a timer: the agent decides, and Wex
//! gives it the moment (`installedNote`, when the installer says its work
//! is installed).

const std = @import("std");
const Allocator = std.mem.Allocator;
const Action = @import("../../ghostty.zig").Action;
const helpers = @import("helpers.zig");
const speak = @import("../../claude/speak.zig");
const protocol = @import("../../claude/protocol.zig");
const claude_state = @import("../../claude_state.zig");
const ticket = @import("../../ticket.zig");
const wex = @import("../../wex.zig");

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

const usage =
    \\usage: wex +feature done ["<feature>"]      the feature is installed: close what it opened
    \\       wex +feature parked ["<feature>"]    the owner tabled it: the same
    \\       wex +feature keep '<id>' "<why>"     carry helper <id> into what's next
    \\
;

/// The `feature` command ends a terminal's feature and what it opened for
/// it: `wex +feature done` once it's installed, `wex +feature parked` when
/// the owner tables it (either takes the feature's name; the one named last
/// with `wex +ticket working` otherwise). Its helpers close, but for a busy
/// one or one kept first with `wex +feature keep '<id>' "<why>"`; its debug
/// windows quit; its pages dim. Exits 1 outside a Wex terminal or for a
/// helper it didn't open, 2 on a bad call.
pub fn run(gpa: Allocator) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    var out_buf: [1024]u8 = undefined;
    var out_writer = std.fs.File.stdout().writer(&out_buf);
    defer out_writer.interface.flush() catch {};
    var err_buf: [512]u8 = undefined;
    var err_writer = std.fs.File.stderr().writer(&err_buf);
    defer err_writer.interface.flush() catch {};
    return main(alloc, try std.process.argsAlloc(alloc), &out_writer.interface, &err_writer.interface);
}

const Verb = enum { done, parked, keep };

fn main(alloc: Allocator, argv: []const []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !u8 {
    const args = for (argv, 0..) |arg, i| {
        if (std.mem.eql(u8, arg, "+feature")) break argv[i + 1 ..];
    } else argv[@min(argv.len, 1)..];
    const verb = if (args.len > 0) std.meta.stringToEnum(Verb, args[0]) else null;
    const ok = if (verb) |v| switch (v) {
        .done, .parked => args.len <= 2,
        .keep => args.len == 3 and std.mem.trim(u8, args[2], " \t\r\n").len > 0,
    } else false;
    if (!ok) {
        try err.writeAll(usage);
        return 2;
    }
    const pane = wex.env("SURFACE") orelse {
        try err.writeAll("feature: run it in the Wex terminal that works on the feature\n");
        return 1;
    };
    const list = helpers.read(alloc, pane);
    if (verb.? == .keep) return keep(alloc, list, args[1], args[2], out, err);
    const named = if (args.len == 2) std.mem.trim(u8, args[1], " \t\r\n") else current(alloc, pane) orelse "";
    try end(alloc, pane, named, list, out);
    // Its pages dim in the side menu (WexPages).
    if (named.len > 0) {
        if (ticket.json(alloc, &.{ "finished", named })) |value| {
            if (protocol.encodeUserVar(alloc, ticket.user_var_name, value, claude_state.inTmux())) |seq| {
                _ = claude_state.send(alloc, seq);
            } else |_| {}
        } else |_| {}
    }
    const what = if (named.len > 0) try std.fmt.allocPrint(alloc, "\"{s}\"", .{named}) else "This feature";
    try out.print("{s} is {s}. Name the next one with `wex +ticket working \"<feature>\"` when you start it.\n", .{ what, if (verb.? == .done) "done" else "parked" });
    return 0;
}

/// What the pane said it works on now: the newest line of its claims.
pub fn current(alloc: Allocator, pane: []const u8) ?[]const u8 {
    if (!speak.isPaneId(pane)) return null;
    const home = std.posix.getenv("HOME") orelse return null;
    const path = speak.queuedPath(alloc, home, pane, .zone_claim) catch return null;
    const text = std.fs.cwd().readFileAlloc(alloc, path, 64 << 10) catch return null;
    var lines = std.mem.tokenizeAny(u8, text, "\r\n");
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t");
        if (trimmed.len > 0) return trimmed;
    }
    return null;
}

/// What a feature's end does to one helper.
pub const Fate = enum {
    close,
    /// Kept for what's next: this end passes it by, the next one doesn't.
    keep,
    /// Still working: closing it would cut its turn off.
    busy,
    /// Opened for another feature, still going.
    other,
};

pub fn fate(helper: helpers.Helper, feature: []const u8) Fate {
    if (helper.kept.len > 0) return .keep;
    if (helper.feature.len > 0 and feature.len > 0 and !std.ascii.eqlIgnoreCase(helper.feature, feature)) return .other;
    if (std.mem.eql(u8, helper.state, "working")) return .busy;
    return .close;
}

fn end(alloc: Allocator, pane: []const u8, feature: []const u8, list: []const helpers.Helper, out: *std.Io.Writer) !void {
    var features = helpers.readMap(alloc, helpers.features_file);
    var keeps = helpers.readMap(alloc, helpers.keeps_file);
    for (list) |helper| switch (fate(helper, feature)) {
        .close => if (helpers.kill(alloc, helper.id)) {
            _ = features.orderedRemove(helper.surface);
            try out.print("closed {s} {s}\n", .{ helper.id, helper.name });
        } else try out.print("couldn't close {s}: close it with `wex +close-terminal '{s}'`\n", .{ helper.id, helper.id }),
        .keep => {
            _ = keeps.orderedRemove(helper.surface);
            try out.print("kept {s} {s}: {s} (the next feature's end closes it unless you keep it again)\n", .{ helper.id, helper.name, helper.kept });
        },
        .busy => try out.print("left {s} {s}: still working; run this again once it's finished\n", .{ helper.id, helper.name }),
        .other => try out.print("left {s} {s}: it's for \"{s}\"\n", .{ helper.id, helper.name, helper.feature }),
    };
    helpers.writeMap(alloc, helpers.features_file, features);
    helpers.writeMap(alloc, helpers.keeps_file, keeps);
    try quitDebugWindows(alloc, pane, out);
}

fn keep(alloc: Allocator, list: []const helpers.Helper, id: []const u8, why: []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !u8 {
    const helper = for (list) |h| {
        if (std.mem.eql(u8, h.id, id) or std.mem.eql(u8, h.name, id)) break h;
    } else {
        try err.print("feature: {s} isn't a helper this terminal opened\n", .{id});
        return 1;
    };
    var keeps = helpers.readMap(alloc, helpers.keeps_file);
    try keeps.put(helper.surface, .{ .string = std.mem.trim(u8, why, " \t\r\n") });
    helpers.writeMap(alloc, helpers.keeps_file, keeps);
    // It's no longer the old feature's: the next feature's end takes it.
    var features = helpers.readMap(alloc, helpers.features_file);
    _ = features.orderedRemove(helper.surface);
    helpers.writeMap(alloc, helpers.features_file, features);
    try out.print("kept {s} {s}: `wex +feature done` passes it by once.\n", .{ helper.id, helper.name });
    return 0;
}

/// The debug windows this pane started (macos/debug-window), each quit and
/// its folder queued for deletion, as the script's `quit` and `clean` do.
fn quitDebugWindows(alloc: Allocator, pane: []const u8, out: *std.Io.Writer) !void {
    const tmp = std.posix.getenv("TMPDIR") orelse "/tmp";
    const root = try std.fs.path.join(alloc, &.{ tmp, "wex-debug-window" });
    var dir = std.fs.cwd().openDir(root, .{ .iterate = true }) catch return;
    defer dir.close();
    var it = dir.iterate();
    while (try it.next()) |entry| {
        if (entry.kind != .directory) continue;
        const opener = dir.readFileAlloc(alloc, try std.fs.path.join(alloc, &.{ entry.name, "opener" }), 256) catch continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, opener, " \r\n"), pane)) continue;
        const script = dir.readFileAlloc(alloc, try std.fs.path.join(alloc, &.{ entry.name, "script" }), 4096) catch continue;
        const path = std.mem.trim(u8, script, " \r\n");
        const name = try alloc.dupe(u8, entry.name);
        for ([_][]const u8{ "quit", "clean" }) |step| {
            _ = std.process.Child.run(.{ .allocator = alloc, .argv = &.{ "/bin/zsh", path, name, step } }) catch {};
        }
        // Ended: the next feature's end passes it by.
        dir.deleteFile(try std.fs.path.join(alloc, &.{ entry.name, "opener" })) catch {};
        try out.print("quit debug window {s}; its folder is queued in pending-deletions.md\n", .{name});
    }
}

/// When the installer says this terminal's work is installed: the moment
/// to end the feature, with what that closes. Null for any other prompt.
pub fn installedNote(alloc: Allocator, pane: []const u8, prompt: []const u8) ?[]const u8 {
    if (!isInstalled(prompt)) return null;
    const feature = current(alloc, pane);
    var text: std.Io.Writer.Allocating = .init(alloc);
    const w = &text.writer;
    if (feature) |name| {
        w.print("If \"{s}\" is finished, run `wex +feature done` now", .{name}) catch return null;
    } else {
        w.writeAll("If this work is finished, run `wex +feature done` now") catch return null;
    }
    w.writeAll(": it closes what you opened for it (helpers, debug windows) and dims its pages. If something's left, such as a fix not yet confirmed, run it once that's settled.") catch return null;
    const list = helpers.read(alloc, pane);
    if (list.len > 0) {
        w.writeAll(" To carry a helper into what's next, first run `wex +feature keep '<id>' \"<why>\"`.\n") catch return null;
        for (list) |helper| {
            w.print("- {s} {s}", .{ helper.id, helper.name }) catch return null;
            if (helper.title.len > 0) w.print(" · {s}", .{helper.title}) catch return null;
            if (helper.feature.len > 0) w.print(" · for \"{s}\"", .{helper.feature}) catch return null;
            w.writeAll("\n") catch return null;
        }
    }
    return text.toOwnedSlice() catch null;
}

/// A message from an Installer terminal saying the work is installed.
pub fn isInstalled(prompt: []const u8) bool {
    if (std.mem.indexOf(u8, prompt, "<cross-session-message") == null) return false;
    const key = "from-name=\"";
    const at = std.mem.indexOf(u8, prompt, key) orelse return false;
    const rest = prompt[at + key.len ..];
    const from = rest[0 .. std.mem.indexOfScalar(u8, rest, '"') orelse return false];
    if (std.ascii.indexOfIgnoreCase(from, "installer") == null) return false;
    return std.ascii.indexOfIgnoreCase(prompt, "is installed") != null or
        std.mem.indexOf(u8, prompt, "\"Installed\"") != null;
}

/// When the pane names a new feature while helpers of the one before are
/// open: they stay that feature's, ended with `+feature done "<old>"`.
pub fn switchNote(alloc: Allocator, pane: []const u8, next: []const u8) ?[]const u8 {
    const old = current(alloc, pane) orelse return null;
    if (std.ascii.eqlIgnoreCase(old, std.mem.trim(u8, next, " \t\r\n"))) return null;
    var text: std.Io.Writer.Allocating = .init(alloc);
    var count: usize = 0;
    for (helpers.read(alloc, pane)) |helper| {
        if (fate(helper, old) != .close and fate(helper, old) != .busy) continue;
        if (count == 0) text.writer.print("Helpers you opened for \"{s}\" stay its. When it's installed or parked, run `wex +feature done \"{s}\"`:\n", .{ old, old }) catch return null;
        count += 1;
        text.writer.print("- {s} {s}\n", .{ helper.id, helper.name }) catch return null;
    }
    if (count == 0) return null;
    return text.toOwnedSlice() catch null;
}

/// Tags the helper pane `helper` as `opener`'s current feature's, or as
/// no feature's yet: either way the app knows it's a helper, which closes
/// when its opener goes. The feature's name; null when none is named.
pub fn tag(alloc: Allocator, opener: []const u8, helper: []const u8) ?[]const u8 {
    if (helper.len == 0) return null;
    const name = current(alloc, opener) orelse "";
    var features = helpers.readMap(alloc, helpers.features_file);
    features.put(helper, .{ .string = name }) catch return null;
    helpers.writeMap(alloc, helpers.features_file, features);
    return if (name.len > 0) name else null;
}

const testing = std.testing;

test "feature: what its end does to each helper" {
    const base: helpers.Helper = .{ .id = "$1", .name = "h", .title = "", .state = "" };
    var h = base;
    h.feature = "Steady tab names";
    try testing.expectEqual(Fate.close, fate(h, "steady tab names"));
    try testing.expectEqual(Fate.other, fate(h, "Wake trust"));
    // Opened before a feature was named: the end takes it.
    try testing.expectEqual(Fate.close, fate(base, "Wake trust"));
    var kept = h;
    kept.kept = "bug not confirmed yet";
    try testing.expectEqual(Fate.keep, fate(kept, "Steady tab names"));
    var busy = h;
    busy.state = "working";
    try testing.expectEqual(Fate.busy, fate(busy, "Steady tab names"));
    // No feature named: all of the terminal's helpers end with its work.
    try testing.expectEqual(Fate.close, fate(h, ""));
}

test "feature: the installer's word is the moment, nothing else" {
    try testing.expect(isInstalled(
        \\<cross-session-message from="uds:/tmp/x.sock" from-name="Central installer terminal" from-mode="bypass">
        \\sleep-ui (10db6a0e27) is installed. It goes live when the owner does Restart to Update.
    ));
    try testing.expect(isInstalled(
        \\<cross-session-message from="uds:/x" from-name="Central installer terminal">
        \\Checked: install.sh printed "Installed" in wt-9.
    ));
    // Merged and installing isn't installed yet.
    try testing.expect(!isInstalled(
        \\<cross-session-message from="uds:/x" from-name="Central installer terminal">
        \\Got it: merged cleanly into wt-9 and is installing now.
    ));
    // Another terminal saying "installed" isn't the installer.
    try testing.expect(!isInstalled(
        \\<cross-session-message from="uds:/x" from-name="Unselectable terminal bottom bar">
        \\The fix is installed on my side.
    ));
    try testing.expect(!isInstalled("the build is installed"));
}

test "feature: parse" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(arena.allocator());
    var err: std.Io.Writer.Allocating = .init(arena.allocator());
    try testing.expectEqual(@as(u8, 2), try main(arena.allocator(), &.{ "wex", "+feature" }, &out.writer, &err.writer));
    try testing.expectEqual(@as(u8, 2), try main(arena.allocator(), &.{ "wex", "+feature", "keep", "$1" }, &out.writer, &err.writer));
    try testing.expectEqual(@as(u8, 2), try main(arena.allocator(), &.{ "wex", "+feature", "finish" }, &out.writer, &err.writer));
}
