//! What the owner asked a pane's agent, and how it answered, for the pin
//! above the terminal: one JSON line each in
//! `~/Library/Application Support/Wex/turn-view/asks/<pane>.jsonl`. The
//! app reads it when a hook's message says `ask`, as a prompt can outgrow
//! what a message holds, and when it first shows the pane after a launch.
//! Only the owner can read it. Once the agent leaves, it waits as `.gone`,
//! in case the same conversation is opened again, or the agent was only
//! suspended. A prompt the sharpener rewrote is kept as the agent got it,
//! the words its terminal shows.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = std.json.Value;
const Kind = @import("protocol.zig").Kind;
const speak = @import("speak.zig");
const wex = @import("../wex.zig");

pub const By = enum { you, agent };

/// Under the app's data folder (wex.support).
pub const folder = "turn-view/asks";

/// A longer text keeps its start and its end.
const text_max = 8000;
/// Past this the file is cut down (`trimmed`).
const file_max = 256 << 10;
const kept_lines = 10;
/// `PaneTurns` (macOS) gives it the same one when a shell takes the pane back.
const gone_suffix = ".gone";

/// The words of the prompt a hook's input names, unless another agent or a
/// finished task sent them: `raw` is as the agent sent it, as only Claude's
/// and Codex's say `prompt`.
pub fn prompt(kind: Kind, raw: Value) ?[]const u8 {
    if (speak.isSubagent(raw)) return null;
    const text = field(raw, if (kind == .agy) "lastUserInput" else "prompt") orelse return null;
    for ([_][]const u8{ "<task-notification>", "<cross-session-message", "<teammate-message", "Another Claude session sent a message", "[SYSTEM NOTIFICATION" }) |mark| {
        if (std.mem.startsWith(u8, text, mark)) return null;
    }
    return text;
}

/// How the agent ended its turn: "" when its turn did end, but the hook
/// doesn't say with what (Gemini's, and one stopped or failed). Null when
/// the hook isn't a turn's end.
pub fn ending(raw: Value) ?[]const u8 {
    if (speak.isSubagent(raw)) return null;
    if (field(raw, "last_assistant_message")) |text| return text;
    const event = field(raw, "hook_event_name") orelse field(raw, "hookEventName") orelse return null;
    for ([_][]const u8{ "Stop", "StopFailure", "Interrupt" }) |end| if (std.mem.eql(u8, event, end)) return "";
    return null;
}

/// The session a hook's input names.
pub fn session(raw: Value) []const u8 {
    return field(raw, "session_id") orelse field(raw, "conversationId") orelse "";
}

fn field(raw: Value, name: []const u8) ?[]const u8 {
    if (raw != .object) return null;
    const v = raw.object.get(name) orelse return null;
    if (v != .string) return null;
    const text = std.mem.trim(u8, v.string, " \t\r\n");
    return if (text.len == 0) null else text;
}

pub fn path(alloc: Allocator, home: []const u8, pane: []const u8) ?[]const u8 {
    if (!speak.isPaneId(pane)) return null;
    return std.fmt.allocPrint(alloc, "{s}/{s}/{s}/{s}.jsonl", .{ home, wex.support(home), folder, pane }) catch null;
}

/// Adds `text` to `file`; false when it couldn't.
pub fn keep(alloc: Allocator, file: []const u8, by: By, text: []const u8, id: []const u8, at_ms: i64) bool {
    // Set aside by mistake: a suspended agent is back, with no new session.
    if (std.fs.accessAbsolute(file, .{})) {} else |_| {
        const gone = beside(alloc, file, gone_suffix) catch return false;
        if (isFrom(alloc, gone, id)) std.fs.renameAbsolute(gone, file) catch {};
    }
    const line = entry(alloc, by, text, id, at_ms) catch return false;
    append(alloc, file, line) catch return false;
    return true;
}

fn beside(alloc: Allocator, file: []const u8, suffix: []const u8) Allocator.Error![]u8 {
    return std.mem.concat(alloc, u8, &.{ file, suffix });
}

/// The agent left the pane.
pub fn ended(alloc: Allocator, file: []const u8) void {
    const gone = beside(alloc, file, gone_suffix) catch return;
    std.fs.renameAbsolute(file, gone) catch {};
}

/// A session started in the pane: what was asked stays only when it is the
/// same conversation, opened again.
pub fn started(alloc: Allocator, file: []const u8, source: []const u8, id: []const u8) void {
    if (std.mem.eql(u8, source, "compact")) return;
    const gone = beside(alloc, file, gone_suffix) catch return;
    std.fs.renameAbsolute(gone, file) catch {};
    // The id alone says it's the same one: agy calls every start a new one.
    if (!std.mem.eql(u8, source, "clear") and isFrom(alloc, file, id)) return;
    std.fs.deleteFileAbsolute(file) catch {};
}

/// Whether the file's last line is from conversation `id`; not when it can't
/// be read, or names none.
fn isFrom(alloc: Allocator, file: []const u8, id: []const u8) bool {
    const text = std.fs.cwd().readFileAlloc(alloc, file, 4 << 20) catch return false;
    const value = std.json.parseFromSliceLeaky(Value, alloc, std.mem.trim(u8, lastLines(text, 1), "\n"), .{}) catch return false;
    return std.mem.eql(u8, field(value, "session") orelse return false, id);
}

fn entry(alloc: Allocator, by: By, text: []const u8, id: []const u8, at_ms: i64) ![]u8 {
    const json = try std.json.Stringify.valueAlloc(alloc, .{
        .at = at_ms,
        .by = by,
        .session = id,
        .text = try clip(alloc, text),
    }, .{});
    return std.mem.concat(alloc, u8, &.{ json, "\n" });
}

fn clip(alloc: Allocator, text: []const u8) ![]const u8 {
    if (text.len <= text_max) return text;
    var head: usize = text_max / 2;
    while (head > 0 and text[head] & 0xC0 == 0x80) head -= 1;
    return std.mem.concat(alloc, u8, &.{ text[0..head], "\n…\n", tail(text, text_max / 2) });
}

/// Holds the file's lock throughout: hooks run side by side, and the app
/// reads it under the same lock (`PaneTurns.data`).
fn append(alloc: Allocator, file: []const u8, line: []const u8) !void {
    if (std.fs.path.dirname(file)) |dir| try std.fs.cwd().makePath(dir);
    const f = try std.fs.createFileAbsolute(file, .{ .truncate = false, .read = true, .mode = 0o600 });
    defer f.close();
    std.posix.flock(f.handle, std.posix.LOCK.EX) catch {};
    if (try f.getEndPos() > file_max) {
        const text = try f.readToEndAlloc(alloc, 4 << 20);
        const last = try trimmed(alloc, text);
        try f.setEndPos(0);
        try f.seekTo(0);
        try f.writeAll(last);
    }
    try f.seekFromEnd(0);
    try f.writeAll(line);
}

/// A full file cut to at most half of what it may hold: its last lines whole,
/// and before them what you said with only the end of each reply, where it
/// asks, as your request can be hundreds of turns back. The oldest go first.
fn trimmed(alloc: Allocator, text: []const u8) Allocator.Error![]const u8 {
    const last = lastLines(text, kept_lines);
    var out: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text[0 .. text.len - last.len], '\n');
    while (lines.next()) |line| {
        const said = std.json.parseFromSliceLeaky(Line, alloc, line, .{ .ignore_unknown_fields = true }) catch continue;
        const short = if (said.by == .agent) tail(said.text, 400) else said.text;
        try out.appendSlice(alloc, entry(alloc, said.by, short, said.session, said.at) catch continue);
    }
    const cut = (out.items.len + last.len) -| file_max / 2;
    const from = if (cut == 0) 0 else if (std.mem.indexOfScalarPos(u8, out.items, @min(cut, out.items.len), '\n')) |at| at + 1 else out.items.len;
    return std.mem.concat(alloc, u8, &.{ out.items[from..], last });
}

const Line = struct { at: i64, by: By, session: []const u8 = "", text: []const u8 };

/// The last `max` bytes, from the start of a character.
fn tail(text: []const u8, max: usize) []const u8 {
    var from = text.len -| max;
    while (from < text.len and text[from] & 0xC0 == 0x80) from += 1;
    return text[from..];
}

fn lastLines(text: []const u8, count: usize) []const u8 {
    var start = text.len;
    var left = count + 1;
    while (start > 0) {
        if (text[start - 1] == '\n') {
            left -= 1;
            if (left == 0) return text[start..];
        }
        start -= 1;
    }
    return text;
}

const testing = std.testing;
const protocol = @import("protocol.zig");

test "asks: each agent's prompt, and only the owner's" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("fix the bar", prompt(.claude, protocol.parseInput(a, "{\"prompt\":\" fix the bar\\n\"}")).?);
    try testing.expectEqualStrings("fix it", prompt(.codex, protocol.parseInput(a, "{\"prompt\":\"fix it\"}")).?);
    try testing.expectEqualStrings("fix it", prompt(.agy, protocol.parseInput(a, "{\"lastUserInput\":\"fix it\",\"invocationNum\":0}")).?);
    for ([_][]const u8{
        "{}",
        "{\"prompt\":\"  \"}",
        "{\"prompt\":\"<task-notification>\\n<task-id>b</task-id>\"}",
        "{\"prompt\":\"<cross-session-message from=\\\"x\\\">hi\"}",
        "{\"prompt\":\"hi\",\"agent_id\":\"a1\"}",
    }) |text| try testing.expect(prompt(.claude, protocol.parseInput(a, text)) == null);
    try testing.expectEqualStrings("Done. Install it?", ending(protocol.parseInput(a, "{\"last_assistant_message\":\"Done. Install it?\"}")).?);
    for ([_][]const u8{ "{\"hookEventName\":\"Stop\"}", "{\"hook_event_name\":\"StopFailure\"}", "{\"hook_event_name\":\"Interrupt\"}" }) |text|
        try testing.expectEqualStrings("", ending(protocol.parseInput(a, text)).?);
    for ([_][]const u8{ "{\"hook_event_name\":\"Notification\"}", "{\"hook_event_name\":\"Stop\",\"agent_id\":\"a1\"}" }) |text|
        try testing.expect(ending(protocol.parseInput(a, text)) == null);
}

test "asks: kept a line each, only for the owner to read, and cut when long" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try tmp.dir.realpathAlloc(a, ".");
    const file = try std.fs.path.join(a, &.{ root, "asks", "p.jsonl" });
    try testing.expect(keep(a, file, .you, "line one\nline \"two\"", "s1", 1700));
    try testing.expect(keep(a, file, .agent, "é" ** 5000, "s1", 1800));
    const text = try tmp.dir.readFileAlloc(a, "asks/p.jsonl", 1 << 20);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, text, "\n"));
    try testing.expect(std.mem.startsWith(u8, text, "{\"at\":1700,\"by\":\"you\",\"session\":\"s1\",\"text\":\"line one\\nline \\\"two\\\"\"}\n"));
    try testing.expect(std.unicode.utf8ValidateSlice(text) and text.len < text_max + 200);
    const stat = try tmp.dir.statFile("asks/p.jsonl");
    try testing.expectEqual(@as(std.fs.File.Mode, 0o600), stat.mode & 0o777);
}

test "asks: the same conversation opened again keeps them, a new one doesn't" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try tmp.dir.realpathAlloc(a, ".");
    const file = try std.fs.path.join(a, &.{ root, "p.jsonl" });
    try testing.expect(keep(a, file, .you, "fix it", "s1", 1));
    started(a, file, "compact", "s1");
    started(a, file, "resume", "s1");
    try tmp.dir.access("p.jsonl", .{});
    ended(a, file);
    try testing.expectError(error.FileNotFound, tmp.dir.access("p.jsonl", .{}));
    started(a, file, "resume", "s1");
    try tmp.dir.access("p.jsonl", .{});
    // Suspended, and back with no start of its own.
    ended(a, file);
    try testing.expect(keep(a, file, .you, "yes", "s1", 2));
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, try tmp.dir.readFileAlloc(a, "p.jsonl", 1 << 16), "\n"));
    // agy says "startup" for a conversation opened again too.
    ended(a, file);
    started(a, file, "startup", "s1");
    try tmp.dir.access("p.jsonl", .{});
    started(a, file, "resume", "s2");
    try testing.expectError(error.FileNotFound, tmp.dir.access("p.jsonl", .{}));
    try testing.expect(keep(a, file, .you, "fix it", "s1", 1));
    started(a, file, "clear", "s1");
    try testing.expectError(error.FileNotFound, tmp.dir.access("p.jsonl", .{}));
    // A last line that can't be read is nobody's.
    try tmp.dir.writeFile(.{ .sub_path = "p.jsonl", .data = "{\"at\":1,\"by" });
    started(a, file, "resume", "s1");
    try testing.expectError(error.FileNotFound, tmp.dir.access("p.jsonl", .{}));
}

test "asks: a full file keeps its last lines" {
    try testing.expectEqualStrings("b\nc\n", lastLines("a\nb\nc\n", 2));
    try testing.expectEqualStrings("a\n", lastLines("a\n", 2));
    try testing.expectEqualStrings("", lastLines("", 2));
}

test "asks: a full file keeps your request, however many replies ago" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const file = try std.fs.path.join(a, &.{ try tmp.dir.realpathAlloc(a, "."), "p.jsonl" });
    try testing.expect(keep(a, file, .you, "make the cards wider", "s1", 1));
    for (0..80) |i| {
        try testing.expect(keep(a, file, .agent, "x" ** 7000, "s1", @intCast(i)));
        try testing.expect(keep(a, file, .you, "yes", "s1", @intCast(i)));
    }
    const text = try tmp.dir.readFileAlloc(a, "p.jsonl", 4 << 20);
    try testing.expect(text.len < file_max + 10_000);
    try testing.expect(std.mem.indexOf(u8, text, "make the cards wider") != null);
    var lines = std.mem.splitScalar(u8, std.mem.trimRight(u8, text, "\n"), '\n');
    while (lines.next()) |line| _ = try std.json.parseFromSliceLeaky(Value, a, line, .{});
}
