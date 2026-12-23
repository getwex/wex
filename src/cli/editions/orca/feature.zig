//! The `feature` command (Orca edition): a terminal's feature ends, and
//! what it opened for it ends with it. The agent names its feature with
//! `wex +ticket working "<feature>"`; each helper it opens is that
//! feature's (helpers.zig). When the feature is installed or parked, the
//! agent runs `wex +feature done` (or `parked`): its helpers close, its
//! debug windows quit (`done` has Wex ask the owner to delete their folders,
//! or deletes them if they said to from now on; `parked` queues them),
//! and its pages in the side menu dim. `wex +feature keep '<id>' "<why>"` first carries a helper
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
    \\       wex +feature parked ["<feature>"]    the owner tabled it: the same, but debug windows keep their folders
    \\       wex +feature keep '<id>' "<why>"     carry helper <id> into what's next
    \\
;

/// The `feature` command ends a terminal's feature and what it opened for
/// it: `wex +feature done` once it's installed, `wex +feature parked` when
/// the owner tables it (either takes the feature's name; the one named last
/// with `wex +ticket working` otherwise). Its helpers close, but for a busy
/// one or one kept first with `wex +feature keep '<id>' "<why>"`; its debug
/// windows quit, and `done` deletes their folders once the owner allows it
/// in Wex; its pages dim. Exits 1 outside a Wex terminal or for a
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
    // The app's own call, once the owner pressed Delete.
    if (args.len > 1 and std.mem.eql(u8, args[0], wipe_verb)) return wipeAllowed(alloc, args[1..], out);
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
    // Debug windows are the terminal's, not one feature's: ending an earlier feature by name keeps their folders.
    const latest = current(alloc, pane) orelse "";
    const earlier = latest.len > 0 and !std.ascii.eqlIgnoreCase(named, latest);
    const folders: Folders = if (verb.? != .done or earlier) .queue else if (deletesUnasked(alloc)) .delete else .ask;
    try end(alloc, pane, named, list, folders, out);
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

fn end(alloc: Allocator, pane: []const u8, feature: []const u8, list: []const helpers.Helper, folders: Folders, out: *std.Io.Writer) !void {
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
    try quitDebugWindows(alloc, pane, feature, folders, out);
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

/// What becomes of a finished feature's debug window folders.
const Folders = enum {
    /// Listed in pending-deletions.md, as the script's `clean` does.
    queue,
    /// Listed, and Wex asks the owner in a notice.
    ask,
    delete,
};

/// In Orca's data folder once the owner ticked "Do this automatically from
/// now on" (TestCopyCleanup.swift).
const unasked_file = "test-copies-delete-unasked";
const wipe_verb = "delete-copies";

fn deletesUnasked(alloc: Allocator) bool {
    const dir = helpers.orcaDir(alloc) orelse return false;
    const path = std.fs.path.join(alloc, &.{ dir, unasked_file }) catch return false;
    std.fs.cwd().access(path, .{}) catch return false;
    return true;
}

/// The debug windows this pane started (macos/debug-window), each quit, and
/// the folders of those that did quit dealt with as `folders` says: they hold
/// only a copy of the app and sample data. One that won't quit is queued.
fn quitDebugWindows(alloc: Allocator, pane: []const u8, feature: []const u8, folders: Folders, out: *std.Io.Writer) !void {
    const tmp = std.posix.getenv("TMPDIR") orelse "/tmp";
    const root = try std.fs.path.join(alloc, &.{ tmp, "wex-debug-window" });
    var dir = std.fs.cwd().openDir(root, .{ .iterate = true }) catch return;
    defer dir.close();
    // Named first: deleting while iterating can skip one.
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next()) |entry| {
        if (entry.kind != .directory) continue;
        const opener = dir.readFileAlloc(alloc, try std.fs.path.join(alloc, &.{ entry.name, "opener" }), 256) catch continue;
        if (std.mem.eql(u8, std.mem.trim(u8, opener, " \r\n"), pane)) try names.append(alloc, try alloc.dupe(u8, entry.name));
    }
    var asked: std.ArrayList([]const u8) = .empty;
    for (names.items) |name| {
        const script = dir.readFileAlloc(alloc, try std.fs.path.join(alloc, &.{ name, "script" }), 4096) catch continue;
        const path = std.mem.trim(u8, script, " \r\n");
        // Read before `quit`, which empties it either way.
        const pid = windowPid(alloc, dir, name);
        const quit = runScript(alloc, path, name, "quit");
        const closed = quit and !isRunning(pid);
        if (closed and folders == .delete and deleteWindow(dir, try socketRoot(alloc), name)) {
            unqueue(alloc, path, name);
            try out.print("quit debug window {s} and deleted its folder\n", .{name});
            continue;
        }
        _ = runScript(alloc, path, name, "clean");
        // Ended: the next feature's end passes it by.
        dir.deleteFile(try std.fs.path.join(alloc, &.{ name, "opener" })) catch {};
        try out.print("quit debug window {s}; its folder is queued in pending-deletions.md\n", .{name});
        if (closed and folders == .ask) try asked.append(alloc, name);
    }
    if (asked.items.len > 0 and ask(alloc, asked.items, feature)) {
        try out.writeAll("Wex asks the owner whether to delete them. Leave the folders to that notice.\n");
    }
}

/// Has the app ask the owner to delete `names` (TicketReport.cleanup).
fn ask(alloc: Allocator, names: []const []const u8, feature: []const u8) bool {
    const joined = std.mem.join(alloc, "\n", names) catch return false;
    const value = ticket.json(alloc, &.{ "cleanup", joined, feature }) catch return false;
    const seq = protocol.encodeUserVar(alloc, ticket.user_var_name, value, claude_state.inTmux()) catch return false;
    return claude_state.send(alloc, seq);
}

/// Deletes the folders the owner allowed, but for one opened again since.
/// Exits 1 if any is left.
fn wipeAllowed(alloc: Allocator, names: []const []const u8, out: *std.Io.Writer) !u8 {
    const root = try std.fs.path.join(alloc, &.{ std.posix.getenv("TMPDIR") orelse "/tmp", "wex-debug-window" });
    var dir = std.fs.cwd().openDir(root, .{}) catch return 1;
    defer dir.close();
    var left: u8 = 0;
    for (names) |name| {
        const script = dir.readFileAlloc(alloc, try std.fs.path.join(alloc, &.{ name, "script" }), 4096) catch "";
        if (inUse(alloc, dir, name) or !deleteWindow(dir, try socketRoot(alloc), name)) {
            left = 1;
            try out.print("left {s}\n", .{name});
            continue;
        }
        unqueue(alloc, std.mem.trim(u8, script, " \r\n"), name);
        try out.print("deleted {s}\n", .{name});
    }
    return left;
}

/// Opened again since its feature ended: `start` writes its opener anew.
fn inUse(alloc: Allocator, dir: std.fs.Dir, name: []const u8) bool {
    if (isRunning(windowPid(alloc, dir, name))) return true;
    const opener = std.fs.path.join(alloc, &.{ name, "opener" }) catch return true;
    dir.access(opener, .{}) catch return false;
    return true;
}

fn socketRoot(alloc: Allocator) ![]const u8 {
    return std.fmt.allocPrint(alloc, "/private/tmp/wex-dw-{d}", .{std.c.getuid()});
}

fn runScript(alloc: Allocator, path: []const u8, name: []const u8, step: []const u8) bool {
    const result = std.process.Child.run(.{ .allocator = alloc, .argv = &.{ "/bin/zsh", path, name, step } }) catch return false;
    return result.term == .Exited and result.term.Exited == 0;
}

fn windowPid(alloc: Allocator, dir: std.fs.Dir, name: []const u8) ?std.posix.pid_t {
    const path = std.fs.path.join(alloc, &.{ name, "pid" }) catch return null;
    const text = dir.readFileAlloc(alloc, path, 64) catch return null;
    return std.fmt.parseInt(std.posix.pid_t, std.mem.trim(u8, text, " \r\n"), 10) catch null;
}

fn isRunning(pid: ?std.posix.pid_t) bool {
    const id = pid orelse return false;
    if (id <= 0) return false;
    std.posix.kill(id, 0) catch |e| return e != error.ProcessNotFound;
    return true;
}

/// Deletes window `name`'s two folders, in `dir` and `sockets`, and nothing
/// a link in them points to. False if any of it is still there.
fn deleteWindow(dir: std.fs.Dir, sockets: []const u8, name: []const u8) bool {
    if (name.len == 0 or name[0] == '.' or std.mem.indexOfScalar(u8, name, '/') != null) return false;
    if (std.fs.cwd().openDir(sockets, .{})) |opened| {
        var socket_dir = opened;
        defer socket_dir.close();
        socket_dir.deleteTree(name) catch return false;
    } else |_| {}
    dir.deleteTree(name) catch return false;
    return true;
}

/// Takes `name`'s row, from an earlier `clean`, off its worktree's list.
fn unqueue(alloc: Allocator, script: []const u8, name: []const u8) void {
    const end_of_tree = std.mem.lastIndexOf(u8, script, "/macos/debug-window/") orelse return;
    const path = std.fs.path.join(alloc, &.{ script[0..end_of_tree], "pending-deletions.md" }) catch return;
    const text = std.fs.cwd().readFileAlloc(alloc, path, 1 << 20) catch return;
    const kept = withoutRow(alloc, text, name) catch return;
    if (kept.len == text.len) return;
    std.fs.cwd().writeFile(.{ .sub_path = path, .data = kept }) catch {};
}

fn withoutRow(alloc: Allocator, text: []const u8, name: []const u8) ![]const u8 {
    const row = try std.fmt.allocPrint(alloc, "| debug window {s} | `rm -rf ", .{name});
    var kept: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, row)) continue;
        if (!first) try kept.append(alloc, '\n');
        first = false;
        try kept.appendSlice(alloc, line);
    }
    return kept.items;
}

/// When the installer says this terminal's work is installed: the moment
/// to end the feature, with what that closes. Null for any other prompt.
pub fn installedNote(alloc: Allocator, pane: []const u8, prompt: []const u8) ?[]const u8 {
    if (!isInstalled(prompt)) return null;
    const feature = current(alloc, pane);
    var text: std.Io.Writer.Allocating = .init(alloc);
    const w = &text.writer;
    if (feature) |name| {
        w.print("Pick \"{s}\" back up and conclude it", .{name}) catch return null;
    } else {
        w.writeAll("Pick this work back up and conclude it") catch return null;
    }
    w.writeAll(": tell the owner in a line what's in and what to check after Restart to Update. If it's finished, run `wex +feature done` now, which closes what you opened for it (helpers, debug windows) and dims its pages. If something's left, such as a fix not yet confirmed, run it once that's settled.") catch return null;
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

test "feature: a finished debug window's folders go, what they link to stays" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.makePath("windows/a/run/home");
    try tmp.dir.makePath("windows/b/run");
    try tmp.dir.makePath("sockets/a/tmux");
    try tmp.dir.makePath("owner");
    try tmp.dir.writeFile(.{ .sub_path = "owner/file", .data = "keep" });
    try tmp.dir.symLink("../../../owner", "windows/a/run/link", .{ .is_directory = true });
    const sockets = try tmp.dir.realpathAlloc(alloc, "sockets");
    var windows = try tmp.dir.openDir("windows", .{});
    defer windows.close();
    try testing.expect(!inUse(alloc, windows, "a"));
    try tmp.dir.writeFile(.{ .sub_path = "windows/b/opener", .data = "again" });
    try testing.expect(inUse(alloc, windows, "b"));
    for ([_][]const u8{ "", ".", "..", "../owner", ".hidden" }) |bad| try testing.expect(!deleteWindow(windows, sockets, bad));
    try testing.expect(deleteWindow(windows, sockets, "a"));
    try testing.expectError(error.FileNotFound, windows.access("a", .{}));
    try testing.expectError(error.FileNotFound, tmp.dir.access("sockets/a", .{}));
    try windows.access("b/run", .{});
    try tmp.dir.access("owner/file", .{});

    try testing.expect(isRunning(std.c.getpid()));
    try testing.expect(!isRunning(null));

    const list = "| What | Command |\n| debug window a | `rm -rf /t/a` | x |\n| debug window ab | `rm -rf /t/ab` | x |\n";
    try testing.expectEqualStrings("| What | Command |\n| debug window ab | `rm -rf /t/ab` | x |\n", try withoutRow(alloc, list, "a"));
    try testing.expectEqualStrings(list, try withoutRow(alloc, list, "c"));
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
