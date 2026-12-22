const std = @import("std");
const Allocator = std.mem.Allocator;
const Action = @import("../../ghostty.zig").Action;
const protocol = @import("../../claude/protocol.zig");
const wex = @import("../../wex.zig");
const claude_state = @import("../../claude_state.zig");

/// The card for the bottom bar's Queue panel reaches the app as this user var.
pub const user_var_name = "LOSTTY_CARD";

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

/// The `card` command prints a card an agent fills, as plain text, from JSON
/// on stdin; Wex's turn view colors it by its marks, other terminals show it
/// as it is. The wex-what-i-know and wex-queue skills print with it.
///
///     {"title": "Queue", "where": "wt-7 · 1 working",
///      "head": ["TASK", "FROM"],
///      "rows": [{"cells": ["Drag zones", "you"], "state": "working", "note": "now"}],
///      "fits": "…", "next": "…"}
///
/// `head` names the columns before STATE (AREA and WHAT I DID when left out),
/// and a row may give `area` and `did` for its cells instead. Each state has
/// a mark: done ✓, waiting ◐, idea ○, working ▸, next ◦, you (waiting on
/// you) !. Input that isn't such JSON prints usage and exits 2.
///
/// With `--panel` the card goes to Wex for the bottom bar's Queue panel,
/// without its `where`, and the terminal gets one line saying so; outside a
/// Wex terminal it says so and exits 1.
pub fn run(gpa: Allocator) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    const stderr = std.fs.File.stderr();
    const stdin = std.fs.File.stdin();
    var in_buf: [4096]u8 = undefined;
    var reader = stdin.reader(&in_buf);
    const input = reader.interface.allocRemaining(alloc, .limited(1 << 20)) catch "";
    const argv = try std.process.argsAlloc(alloc);
    const panel = for (argv[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--panel")) break true;
    } else false;
    const text = (if (panel) renderPanel(alloc, input) else render(alloc, input)) catch {
        try stderr.writeAll("usage: wex +card [--panel] < card.json   (JSON: title, where, head, rows, fits, next)\n");
        return 2;
    };
    var out_buf: [4096]u8 = undefined;
    var out = std.fs.File.stdout().writer(&out_buf);
    if (panel) {
        const seq = try protocol.encodeUserVar(alloc, user_var_name, text, claude_state.inTmux());
        if (wex.env("SURFACE") == null or !claude_state.send(alloc, seq)) {
            try stderr.writeAll("Not in a Wex terminal\n");
            return 1;
        }
        try out.interface.writeAll("Sent to the Queue panel\n");
        try out.interface.flush();
        return 0;
    }
    try out.interface.writeAll(text);
    try out.interface.writeAll("\n");
    try out.interface.flush();
    return 0;
}

const first_max = 22;
const other_max = 40;
const width = 72;

const Mark = struct { state: []const u8, mark: []const u8, note: []const u8 };
const marks = [_]Mark{
    .{ .state = "done", .mark = "✓", .note = "done" },
    .{ .state = "waiting", .mark = "◐", .note = "waiting" },
    .{ .state = "idea", .mark = "○", .note = "your call" },
    .{ .state = "working", .mark = "▸", .note = "working" },
    .{ .state = "next", .mark = "◦", .note = "next" },
    .{ .state = "you", .mark = "!", .note = "waiting on you" },
};

fn markOf(state: []const u8) Mark {
    for (marks) |m| if (std.mem.eql(u8, m.state, state)) return m;
    return marks[2];
}

/// The card's lines, joined by newlines.
pub fn render(alloc: Allocator, input: []const u8) ![]const u8 {
    return draw(alloc, try object(alloc, input), true);
}

/// The card for the Queue panel: the panel says whose it is, so no `where`.
pub fn renderPanel(alloc: Allocator, input: []const u8) ![]const u8 {
    return draw(alloc, try object(alloc, input), false);
}

fn object(alloc: Allocator, input: []const u8) !std.json.ObjectMap {
    const parsed = try std.json.parseFromSlice(std.json.Value, alloc, input, .{});
    return switch (parsed.value) {
        .object => |o| o,
        else => error.NotACard,
    };
}

fn draw(alloc: Allocator, root: std.json.ObjectMap, with_where: bool) ![]const u8 {
    // AREA is short, as card.py keeps it; a card's own first column, such as a task, gets more room.
    var head: std.ArrayList([]const u8) = .empty;
    if (root.get("head")) |h| if (h == .array) for (h.array.items) |c| try head.append(alloc, try cut(alloc, str(c), other_max));
    const first_cap: usize = if (head.items.len == 0) first_max else other_max;
    if (head.items.len == 0) try head.appendSlice(alloc, &.{ "AREA", "WHAT I DID" });
    const columns = head.items.len;

    const Row = struct { cells: [][]const u8, mark: []const u8, note: []const u8 };
    var rows: std.ArrayList(Row) = .empty;
    if (root.get("rows")) |rs| if (rs == .array) for (rs.array.items) |r| {
        if (r != .object) continue;
        const cells = try alloc.alloc([]const u8, columns);
        const given: ?[]std.json.Value = if (r.object.get("cells")) |c| (if (c == .array) c.array.items else null) else null;
        for (cells, 0..) |*cell, i| {
            const raw = if (given) |g| (if (i < g.len) str(g[i]) else "") else str(r.object.get(if (i == 0) "area" else "did") orelse .null);
            cell.* = try cut(alloc, if (given == null and i > 1) "" else raw, if (i == 0) first_cap else other_max);
        }
        const m = markOf(str(r.object.get("state") orelse .null));
        const note = str(r.object.get("note") orelse .null);
        try rows.append(alloc, .{ .cells = cells, .mark = m.mark, .note = if (note.len > 0) try cut(alloc, note, other_max) else m.note });
    };

    const widths = try alloc.alloc(usize, columns);
    for (widths, 0..) |*w, i| {
        w.* = count(head.items[i]);
        for (rows.items) |r| w.* = @max(w.*, count(r.cells[i]));
    }

    var out: std.Io.Writer.Allocating = .init(alloc);
    const w = &out.writer;
    const title = try cut(alloc, str(root.get("title") orelse .null), 48);
    try w.print("● {s}", .{if (title.len > 0) title else "Card"});
    const where = str(root.get("where") orelse .null);
    if (with_where and where.len > 0) try w.print("  {s}", .{where});
    try w.writeAll("\n\n");
    for (head.items, 0..) |h, i| try pad(w, h, widths[i]);
    try w.writeAll("  STATE");
    for (rows.items) |r| {
        try w.writeAll("\n");
        for (r.cells, 0..) |c, i| try pad(w, c, widths[i]);
        try w.print("  {s} {s}", .{ r.mark, r.note });
    }
    var closing = false;
    for ([_][2][]const u8{ .{ "fits", "Good fits:" }, .{ "next", "Next:" } }) |f| {
        const said = str(root.get(f[0]) orelse .null);
        if (said.len == 0) continue;
        // A blank line before the closing lines.
        if (!closing) try w.writeAll("\n");
        closing = true;
        try wrap(w, try std.fmt.allocPrint(alloc, "{s} {s}", .{ f[1], said }), width - 2);
    }
    return out.written();
}

/// Two spaces, then `text` padded to `cols` characters.
fn pad(w: *std.Io.Writer, text: []const u8, cols: usize) !void {
    try w.print("  {s}", .{text});
    try w.splatByteAll(' ', cols - count(text));
}

fn str(v: std.json.Value) []const u8 {
    return switch (v) {
        .string => |s| s,
        else => "",
    };
}

fn count(text: []const u8) usize {
    return std.unicode.utf8CountCodepoints(text) catch text.len;
}

/// `text` on one line, its runs of space made one, cut to `max` characters with "…".
fn cut(alloc: Allocator, text: []const u8, max: usize) ![]const u8 {
    var words: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeAny(u8, text, " \t\r\n");
    while (it.next()) |word| {
        if (words.items.len > 0) try words.append(alloc, ' ');
        try words.appendSlice(alloc, word);
    }
    const one = words.items;
    if (count(one) <= max) return one;
    var view = std.unicode.Utf8View.init(one) catch return one[0..max];
    var chars = view.iterator();
    var end: usize = 0;
    var n: usize = 0;
    while (n < max - 1) : (n += 1) end += (chars.nextCodepointSlice() orelse break).len;
    return std.fmt.allocPrint(alloc, "{s}…", .{std.mem.trimRight(u8, one[0..end], " ")});
}

/// `text` in lines of at most `cols` characters, broken at spaces, each "\n  "-led.
fn wrap(w: *std.Io.Writer, text: []const u8, cols: usize) !void {
    var line: usize = 0;
    var it = std.mem.tokenizeAny(u8, text, " \t\r\n");
    while (it.next()) |word| {
        const n = count(word);
        if (line > 0 and line + 1 + n <= cols) {
            try w.print(" {s}", .{word});
            line += 1 + n;
        } else {
            try w.print("\n  {s}", .{word});
            line = n;
        }
    }
}

test "a card in card.py's shape: title, header, rows with their marks, closing lines" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try render(arena.allocator(),
        \\{"title": "What this terminal knows", "where": "wt-7",
        \\ "rows": [{"area": "Wex rename", "did": "Lostty to Wex", "state": "done", "note": "installed"},
        \\          {"area": "Skill", "did": "the card", "state": "idea"}],
        \\ "fits": "canvas cards", "next": "keep test windows hidden?"}
    );
    try std.testing.expectEqualStrings(
        \\● What this terminal knows  wt-7
        \\
        \\  AREA        WHAT I DID     STATE
        \\  Wex rename  Lostty to Wex  ✓ installed
        \\  Skill       the card       ○ your call
        \\
        \\  Good fits: canvas cards
        \\  Next: keep test windows hidden?
    , text);
}

test "a queue: its own columns, the queue's marks, and long words cut" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try render(arena.allocator(),
        \\{"title": "Queue", "head": ["TASK", "FROM"],
        \\ "rows": [{"cells": ["Drag zones in the side menu, and the working and idle counts", "you"], "state": "working"},
        \\          {"cells": ["Queue skill", "you"], "state": "you", "note": "build it?"}],
        \\ "next": "the page flash"}
    );
    try std.testing.expectEqualStrings(
        \\● Queue
        \\
        \\  TASK                                      FROM  STATE
        \\  Drag zones in the side menu, and the wo…  you   ▸ working
        \\  Queue skill                               you   ! build it?
        \\
        \\  Next: the page flash
    , text);
}

test "input that isn't a card is refused" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.NotACard, render(arena.allocator(), "[1]"));
}

test "the Queue panel's card leaves out where it's from" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const text = try renderPanel(arena.allocator(),
        \\{"title": "Queue", "where": "wt-7 · 1 working", "head": ["TASK", "FROM"],
        \\ "rows": [{"cells": ["Queue button", "you"], "state": "working", "note": "now"}]}
    );
    try std.testing.expectEqualStrings(
        \\● Queue
        \\
        \\  TASK          FROM  STATE
        \\  Queue button  you   ▸ now
    , text);
}
