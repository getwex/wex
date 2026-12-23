const std = @import("std");
const Allocator = std.mem.Allocator;
const Action = @import("../../ghostty.zig").Action;
const protocol = @import("../../claude/protocol.zig");
const wex = @import("../../wex.zig");
const claude_state = @import("../../claude_state.zig");

pub const user_var_name = "LOSTTY_VISUAL";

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

const usage = "usage: wex +visual [--category \"UI design\"|Explainer|\"VFX design\"|Page] <page.html>\n       wex +visual --remove <page.html>\n       wex +visual --list\n";

/// The kinds of page the side menu colors them by: one per template, and Page for the rest.
const categories = [_][]const u8{ "UI design", "Explainer", "VFX design", "Page" };

/// The biggest page Wex opens: `OrcaVisual.sizeLimit` in the app. Change both together.
const size_limit = 5 * 1024 * 1024;

/// Kinds that are gone. Agents told of them still pass them, so they list the page with no kind.
const retired = [_][]const u8{ "Brainstorm", "Verify", "Planning", "Research", "Investigate", "Marketing" };

/// The `visual` command lists an HTML page an agent wrote under its
/// terminal in Wex's side menu, which opens it over the window (the Orca
/// edition's take on Orca's `::orca-visual`): `wex +visual chart.html`.
/// The page runs offline, reads only its own folder, and can't talk to
/// Wex. Running it again on the same page marks it new and reloads it. `--category` says what kind of
/// page it is, for the side menu's groups. The path reaches the app as the
/// LOSTTY_VISUAL user var, made absolute, then a tab and the category when there is one. A path that
/// isn't an existing
/// .html or .htm file prints usage and exits 2, as does one too big for Wex to open, with how to
/// make it smaller; outside a Wex terminal
/// it says so and exits 1.
pub fn run(gpa: Allocator) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    const stderr = std.fs.File.stderr();
    const argv = try std.process.argsAlloc(alloc);
    if (argv.len == 3 and std.mem.eql(u8, argv[2], "--list")) return list(alloc);
    const args = parse(argv) orelse {
        try stderr.writeAll(usage);
        return 2;
    };
    // A page to remove may be gone from disk already: its absolute path is enough.
    const absolute = std.fs.cwd().realpathAlloc(alloc, args.path) catch if (args.remove and std.fs.path.isAbsolute(args.path)) args.path else {
        try stderr.writeAll("visual: no such file\n");
        return 2;
    };
    if (!args.remove) {
        const stat = try std.fs.cwd().statFile(absolute);
        if (stat.size > size_limit) {
            try stderr.writeAll(try tooBig(alloc, absolute, stat.size));
            return 2;
        }
    }
    const value = if (args.remove) try std.fmt.allocPrint(alloc, "{s}\tremove", .{absolute}) else if (args.category) |category| try std.fmt.allocPrint(alloc, "{s}\t{s}", .{ absolute, category }) else absolute;
    const seq = try protocol.encodeUserVar(alloc, user_var_name, value, claude_state.inTmux());
    if (wex.env("SURFACE") == null or !claude_state.send(alloc, seq)) {
        try stderr.writeAll("Not in a Wex terminal\n");
        return 1;
    }
    var out_buf: [1024]u8 = undefined;
    var out = std.fs.File.stdout().writer(&out_buf);
    if (args.remove) {
        try out.interface.print("removed {s} from this terminal's pages, Wex's copy deleted\n", .{absolute});
    } else {
        try out.interface.print("listed {s} under this terminal in Wex's side menu\n", .{absolute});
    }
    try out.interface.flush();
    return 0;
}

/// What the agent reads when its page won't open: why, and the way to fix it.
fn tooBig(alloc: Allocator, path: []const u8, size: u64) ![]u8 {
    const mb = @as(f64, @floatFromInt(size)) / (1024 * 1024);
    return std.fmt.allocPrint(alloc,
        \\visual: not listed: {s} is {d:.1} MB, and Wex opens pages up to {d} MB.
        \\Move its embedded pictures, videos and fonts into files beside it, link them with relative paths, and list it again.
        \\
    , .{ std.fs.path.basename(path), mb, size_limit / (1024 * 1024) });
}

/// `--list`: this terminal's pages as the side menu keeps them, one a line: kind, title, file.
/// Agents read it to decide between a new page and a new version of one.
fn list(alloc: Allocator) !u8 {
    const stderr = std.fs.File.stderr();
    const surface = wex.env("SURFACE") orelse {
        try stderr.writeAll("Not in a Wex terminal\n");
        return 1;
    };
    const home = std.posix.getenv("HOME") orelse return 1;
    const file = try std.fs.path.join(alloc, &.{ home, wex.support(home), "editions/orca/wex-pages.json" });
    const text = std.fs.cwd().readFileAlloc(alloc, file, 16 << 20) catch "{}";
    var out_buf: [4096]u8 = undefined;
    var out = std.fs.File.stdout().writer(&out_buf);
    try printPages(alloc, text, surface, &out.interface);
    try out.interface.flush();
    return 0;
}

fn printPages(alloc: Allocator, text: []const u8, surface: []const u8, out: *std.Io.Writer) !void {
    const parsed = std.json.parseFromSlice(std.json.Value, alloc, text, .{}) catch return;
    if (parsed.value != .object) return;
    const pages = parsed.value.object.get(surface) orelse {
        try out.writeAll("No pages under this terminal yet.\n");
        return;
    };
    if (pages != .array) return;
    for (pages.array.items) |page| {
        if (page != .object) continue;
        const field = struct {
            fn get(o: std.json.ObjectMap, key: []const u8) []const u8 {
                const v = o.get(key) orelse return "";
                return if (v == .string) v.string else "";
            }
        }.get;
        const kind = field(page.object, "category");
        try out.print("{s}\t{s}\t{s}\n", .{ if (kind.len == 0) "-" else kind, field(page.object, "title"), field(page.object, "path") });
    }
}

test "visual: list prints one terminal's pages" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var buf: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try printPages(arena.allocator(),
        \\{"A":[{"path":"/p/a.html","title":"Usage","category":"Research"},{"path":"/p/b.html","title":"Old"}],"B":[]}
    , "A", &w);
    try t.expectEqualStrings("Research\tUsage\t/p/a.html\n-\tOld\t/p/b.html\n", w.buffered());
}

const Args = struct { path: []const u8, category: ?[]const u8 = null, remove: bool = false };

/// The one page path after `+visual`, when it names an .html or .htm file, and its category, spelled
/// as one of `categories` (any case), when `--category` gives one.
fn parse(argv: []const []const u8) ?Args {
    var path: ?[]const u8 = null;
    var category: ?[]const u8 = null;
    var remove = false;
    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (std.mem.eql(u8, arg, "+visual")) continue;
        if (std.mem.eql(u8, arg, "--remove")) {
            remove = true;
            continue;
        }
        const named = if (std.mem.startsWith(u8, arg, "--category=")) arg["--category=".len..] else if (std.mem.eql(u8, arg, "--category")) blk: {
            i += 1;
            if (i == argv.len) return null;
            break :blk argv[i];
        } else null;
        if (named) |name| {
            // "UI design" and "VFX design" are also spelled without the space, as one word or with a dash.
            if (std.ascii.eqlIgnoreCase(name, "uidesign") or std.ascii.eqlIgnoreCase(name, "ui-design")) {
                category = "UI design";
                continue;
            }
            if (std.ascii.eqlIgnoreCase(name, "vfxdesign") or std.ascii.eqlIgnoreCase(name, "vfx-design")) {
                category = "VFX design";
                continue;
            }
            if (for (retired) |old| {
                if (std.ascii.eqlIgnoreCase(old, name)) break true;
            } else false) {
                category = null;
                continue;
            }
            category = for (categories) |known| {
                if (std.ascii.eqlIgnoreCase(known, name)) break known;
            } else return null;
            continue;
        }
        if (path != null) return null;
        path = arg;
    }
    const page = path orelse return null;
    const ext = std.fs.path.extension(page);
    if (!std.ascii.eqlIgnoreCase(ext, ".html") and !std.ascii.eqlIgnoreCase(ext, ".htm")) return null;
    if (remove and category != null) return null;
    return .{ .path = page, .category = category, .remove = remove };
}

test "visual: a page too big to open says so, and how to fix it" {
    const t = std.testing;
    const text = try tooBig(t.allocator, "/p/video/index.html", 9_483_338);
    defer t.allocator.free(text);
    try t.expect(std.mem.startsWith(u8, text, "visual: not listed: index.html is 9.0 MB, and Wex opens pages up to 5 MB.\n"));
    try t.expect(std.mem.indexOf(u8, text, "files beside it") != null);
}

test "visual: parse" {
    const t = std.testing;
    try t.expectEqualStrings("chart.html", parse(&.{ "lostty", "+visual", "chart.html" }).?.path);
    try t.expectEqualStrings("/tmp/a/B.HTM", parse(&.{ "lostty", "+visual", "/tmp/a/B.HTM" }).?.path);
    try t.expect(parse(&.{ "lostty", "+visual", "chart.html" }).?.category == null);
    try t.expectEqualStrings("Explainer", parse(&.{ "lostty", "+visual", "--category", "explainer", "a.html" }).?.category.?);
    try t.expectEqualStrings("Page", parse(&.{ "lostty", "+visual", "a.html", "--category=Page" }).?.category.?);
    try t.expect(parse(&.{ "lostty", "+visual", "--category", "Verify", "a.html" }).?.category == null);
    try t.expect(parse(&.{ "lostty", "+visual", "--category", "Misc", "a.html" }) == null);
    try t.expectEqualStrings("UI design", parse(&.{ "lostty", "+visual", "--category", "ui design", "a.html" }).?.category.?);
    try t.expectEqualStrings("UI design", parse(&.{ "lostty", "+visual", "--category=ui-design", "a.html" }).?.category.?);
    try t.expectEqualStrings("VFX design", parse(&.{ "lostty", "+visual", "--category", "vfx design", "a.html" }).?.category.?);
    try t.expectEqualStrings("VFX design", parse(&.{ "lostty", "+visual", "--category=vfx-design", "a.html" }).?.category.?);
    try t.expect(parse(&.{ "lostty", "+visual", "a.html", "--category" }) == null);
    try t.expect(parse(&.{ "lostty", "+visual", "--remove", "/p/a.html" }).?.remove);
    try t.expect(parse(&.{ "lostty", "+visual", "--remove", "--category", "page", "a.html" }) == null);
    try t.expect(parse(&.{ "lostty", "+visual" }) == null);
    try t.expect(parse(&.{ "lostty", "+visual", "notes.md" }) == null);
    try t.expect(parse(&.{ "lostty", "+visual", "a.html", "b.html" }) == null);
}

test "visual: the page reaches the app as LOSTTY_VISUAL" {
    const t = std.testing;
    const seq = try protocol.encodeUserVar(t.allocator, user_var_name, "/tmp/chart.html", false);
    defer t.allocator.free(seq);
    try t.expectEqualStrings("\x1b]1337;SetUserVar=LOSTTY_VISUAL=L3RtcC9jaGFydC5odG1s\x07", seq);
}
