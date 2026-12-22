//! Lets Wex look at a repo without running the programs its own config
//! names: a folder someone sent must not run one just by being looked at. The
//! known ones are off. Not covered: a submodule's own filters, when a check
//! looks inside submodules.
//! The app's version is `Git.swift`.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// Goes before the git command.
pub const flags = [_][]const u8{
    "-c", "core.fsmonitor=false",
    "-c", "core.hooksPath=/dev/null",
    "-c", "log.showSignature=false",
    "-c", "diff.submodule=short",
    "-c", "merge.renormalize=false",
};

/// The environment for `command` in `dir`. For one that reads files, it also
/// turns off each filter and merge program the repo's own config names (the
/// user's own, like git-lfs, stay on). The caller deinits it.
pub fn env(alloc: Allocator, dir: []const u8, command: []const u8) !std.process.EnvMap {
    var map = try std.process.getEnvMap(alloc);
    errdefer map.deinit();
    try map.put("GIT_OPTIONAL_LOCKS", "0");
    // A missing file can be fetched through a program the repo names.
    try map.put("GIT_NO_LAZY_FETCH", "1");
    // In other locales git leaves out names that aren't valid text.
    try map.put("LC_ALL", "C");
    for ([_][]const u8{ "status", "diff", "merge-tree" }) |c| {
        if (std.mem.eql(u8, c, command)) break;
    } else return map;

    const result = try std.process.Child.run(.{
        .allocator = alloc,
        .argv = &.{ "/usr/bin/git", "-C", dir, "config", "--show-scope", "--name-only", "-z", "--get-regexp", "^(filter\\..*\\.(clean|process)|merge\\..*\\.driver)$" },
        .env_map = &map,
        .max_output_bytes = 1 << 20,
    });
    defer alloc.free(result.stdout);
    defer alloc.free(result.stderr);
    // git exits 1 when nothing matches.
    if (result.term != .Exited or result.term.Exited > 1) return error.GitConfig;
    try turnOff(&map, result.stdout);
    return map;
}

/// `listed` is scope and key in turn, each ended by a NUL. A name that isn't
/// plain ASCII is refused, as in `Git.swift`.
fn turnOff(map: *std.process.EnvMap, listed: []const u8) !void {
    var count = std.fmt.parseInt(usize, map.get("GIT_CONFIG_COUNT") orelse "0", 10) catch 0;
    var it = std.mem.splitScalar(u8, listed, 0);
    while (it.next()) |scope| {
        const key = it.next() orelse break;
        if (!std.mem.eql(u8, scope, "local") and !std.mem.eql(u8, scope, "worktree")) continue;
        for (key) |c| if (!std.ascii.isAscii(c)) return error.GitConfig;
        const dot = std.mem.lastIndexOfScalar(u8, key, '.') orelse continue;
        if (std.mem.startsWith(u8, key, "merge.")) {
            // Fails, so git calls the file a conflict.
            try set(map, &count, key[0..dot], "driver", "false");
        } else {
            try set(map, &count, key[0..dot], "clean", "");
            try set(map, &count, key[0..dot], "process", "");
            try set(map, &count, key[0..dot], "required", "false");
        }
    }
}

/// As variables, not `-c`: a name may hold "=".
fn set(map: *std.process.EnvMap, count: *usize, section: []const u8, name: []const u8, value: []const u8) !void {
    var number: [40]u8 = undefined;
    var key: [1024]u8 = undefined;
    try map.put(
        try std.fmt.bufPrint(&number, "GIT_CONFIG_KEY_{d}", .{count.*}),
        try std.fmt.bufPrint(&key, "{s}.{s}", .{ section, name }),
    );
    try map.put(try std.fmt.bufPrint(&number, "GIT_CONFIG_VALUE_{d}", .{count.*}), value);
    count.* += 1;
    try map.put("GIT_CONFIG_COUNT", try std.fmt.bufPrint(&number, "{d}", .{count.*}));
}

test "git safe: a repo's own programs are off, the user's stay on" {
    const t = std.testing;
    var map = std.process.EnvMap.init(t.allocator);
    defer map.deinit();
    try map.put("GIT_CONFIG_COUNT", "1");
    try turnOff(&map, "global\x00filter.lfs.clean\x00local\x00filter.a=b.c.clean\x00worktree\x00merge.m.driver\x00");
    try t.expectEqualStrings("5", map.get("GIT_CONFIG_COUNT").?);
    try t.expectEqualStrings("filter.a=b.c.clean", map.get("GIT_CONFIG_KEY_1").?);
    try t.expectEqualStrings("", map.get("GIT_CONFIG_VALUE_1").?);
    try t.expectEqualStrings("filter.a=b.c.required", map.get("GIT_CONFIG_KEY_3").?);
    try t.expectEqualStrings("merge.m.driver", map.get("GIT_CONFIG_KEY_4").?);
    try t.expectEqualStrings("false", map.get("GIT_CONFIG_VALUE_4").?);
    try t.expectError(error.GitConfig, turnOff(&map, "local\x00filter.f\xff.clean\x00"));
}

test "git safe: status and merge-tree run none of the repo's programs" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realpathAlloc(a, ".");
    const setup =
        \\set -e
        \\printf '#!/bin/sh\ntouch "%s/ran"\nexit 1\n' "$PWD" > evil; chmod +x evil
        \\git init -q -b main r; cd r
        \\git config user.name t; git config user.email t@t
        \\echo '*.txt filter=f merge=m' > .gitattributes; echo base > a.txt; git add -A; git commit -qm base
        \\git checkout -q -b b; echo b > a.txt; git commit -qam b
        \\git checkout -q main; echo m > a.txt; git commit -qam m; echo edit > a.txt
        \\git config filter.f.clean ../evil; git config filter.f.smudge ../evil; git config merge.renormalize true; git config merge.m.driver ../evil; git config core.fsmonitor ../evil
    ;
    const made = try std.process.Child.run(.{ .allocator = a, .argv = &.{ "/bin/sh", "-c", setup }, .cwd = root });
    try t.expectEqual(@as(u8, 0), made.term.Exited);
    const repo = try std.fs.path.join(a, &.{ root, "r" });
    for ([_][]const []const u8{
        &.{ "status", "--porcelain" },
        &.{ "merge-tree", "--write-tree", "main", "b" },
    }) |command| {
        var map = try env(a, repo, command[0]);
        const argv = try std.mem.concat(a, []const u8, &.{ &.{ "/usr/bin/git", "-C", repo }, &flags, command });
        const result = try std.process.Child.run(.{ .allocator = a, .argv = argv, .env_map = &map });
        try t.expect(result.term.Exited <= 1);
        try t.expect(std.mem.indexOf(u8, result.stdout, "a.txt") != null);
    }
    try t.expectError(error.FileNotFound, tmp.dir.access("ran", .{}));
}
