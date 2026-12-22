//! Proof that a command in a terminal's output came from this CLI. Anything
//! a terminal prints can look like one (a log, a web page, a file), so the
//! app acts only on commands signed with a key that only this Mac's user
//! can read. The app makes the key (CommandSignature.swift).

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const wex = @import("wex.zig");

const Hmac = std.crypto.auth.hmac.sha2.HmacSha256;
pub const Key = [32]u8;
pub const file_name = "command.key";
/// Bytes of the HMAC sent, as hex.
const mac_len = 16;
/// What signing adds to a command: "." and the hex.
pub const overhead = 1 + 2 * mac_len;

/// `name` signed for `value`, or `name` as it is when there's no key: an
/// app from before signing is running, and it takes plain ones.
pub fn signedName(alloc: Allocator, name: []const u8, value: []const u8) ![]u8 {
    if (comptime builtin.is_test) return alloc.dupe(u8, name);
    const home = std.posix.getenv("HOME") orelse return alloc.dupe(u8, name);
    const path = try std.fs.path.join(alloc, &.{ home, wex.support(home), file_name });
    defer alloc.free(path);
    const key = load(path) orelse return alloc.dupe(u8, name);
    return sign(alloc, key, name, value);
}

/// The key at `path`; null when it's missing or isn't one.
fn load(path: []const u8) ?Key {
    var buf: [@sizeOf(Key) + 1]u8 = undefined;
    const bytes = std.fs.cwd().readFile(path, &buf) catch return null;
    return if (bytes.len == @sizeOf(Key)) bytes[0..@sizeOf(Key)].* else null;
}

fn sign(alloc: Allocator, key: Key, name: []const u8, value: []const u8) ![]u8 {
    var mac: [Hmac.mac_length]u8 = undefined;
    var hmac = Hmac.init(&key);
    hmac.update(name);
    hmac.update("\n");
    hmac.update(value);
    hmac.final(&mac);
    return std.fmt.allocPrint(alloc, "{s}.{x}", .{ name, mac[0..mac_len] });
}

test "command key: signs as the app checks (CommandSignatureTests.swift)" {
    const t = std.testing;
    var key: Key = undefined;
    for (&key, 0..) |*byte, i| byte.* = @intCast(i);
    const name = try sign(t.allocator, key, "LOSTTY_TICKET", "[\"done\"]");
    defer t.allocator.free(name);
    try t.expectEqualStrings("LOSTTY_TICKET.50cc7cf41374a3e3d7fdc406b4478118", name);
    try t.expectEqual("LOSTTY_TICKET".len + overhead, name.len);
}

test "command key: only a whole key counts" {
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realpathAlloc(t.allocator, ".");
    defer t.allocator.free(dir);
    const path = try std.fs.path.join(t.allocator, &.{ dir, file_name });
    defer t.allocator.free(path);
    try t.expect(load(path) == null);
    for ([_]usize{ 0, 31, 33 }) |len| {
        try tmp.dir.writeFile(.{ .sub_path = file_name, .data = ("k" ** 33)[0..len] });
        try t.expect(load(path) == null);
    }
    try tmp.dir.writeFile(.{ .sub_path = file_name, .data = "k" ** 32 });
    try t.expectEqualStrings("k" ** 32, &load(path).?);
}
