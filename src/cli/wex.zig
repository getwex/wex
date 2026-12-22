//! Wex's names while it moves over from Lostty's: panes carry both
//! `WEX_*` and `LOSTTY_*` env vars, and data lives in the `wex` folders
//! once the app has moved it there (leaving a link at the old path).

const std = @import("std");

/// Pane env var `WEX_<name>`, else the older `LOSTTY_<name>` that panes
/// started by an older build still carry.
pub fn env(comptime name: []const u8) ?[:0]const u8 {
    return std.posix.getenv("WEX_" ++ name) orelse std.posix.getenv("LOSTTY_" ++ name);
}

/// The app's data folder, relative to `home`: Wex's if it exists, else
/// Lostty's.
pub fn support(home: []const u8) []const u8 {
    return pick(home, "Library/Application Support/Wex", "Library/Application Support/Lostty");
}

/// The config folder, relative to `home`: `.config/wex` if it exists,
/// else `.config/lostty`.
pub fn config(home: []const u8) []const u8 {
    return pick(home, ".config/wex", ".config/lostty");
}

/// `new` if `<base>/<new>` exists, else `old`.
pub fn pick(base: []const u8, comptime new: []const u8, comptime old: []const u8) []const u8 {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&buf, "{s}/{s}", .{ base, new }) catch return old;
    std.fs.cwd().access(path, .{}) catch return old;
    return new;
}

test "wex: a folder is Wex's once it exists, else Lostty's" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const a = std.testing.allocator;
    const home = try tmp.dir.realpathAlloc(a, ".");
    defer a.free(home);
    try std.testing.expectEqualStrings("Library/Application Support/Lostty", support(home));
    try std.testing.expectEqualStrings(".config/lostty", config(home));
    try tmp.dir.makePath("Library/Application Support/Wex");
    try tmp.dir.makePath(".config/wex");
    try std.testing.expectEqualStrings("Library/Application Support/Wex", support(home));
    try std.testing.expectEqualStrings(".config/wex", config(home));
}
