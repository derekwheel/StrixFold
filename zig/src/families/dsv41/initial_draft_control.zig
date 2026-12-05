//! Private research control; no API fields and no I/O unless the experimental mode and file are enabled.
const std = @import("std");

pub fn enabled() bool {
    return if (std.c.getenv("TF_DS_DEFER_INITIAL_DRAFT")) |v| std.mem.eql(u8, std.mem.span(v), "1") else false;
}

fn parse(bytes: []const u8) !bool {
    if (std.mem.eql(u8, bytes, "0")) return false;
    if (std.mem.eql(u8, bytes, "1")) return true;
    return error.BadInitialDraftControl;
}

/// Freeze at prompt admission. A resumed slice keeps its original setting; later file writes affect new prompts.
pub fn preference() !bool {
    if (!enabled()) return true;
    const path = std.c.getenv("TF_DS_DEFER_INITIAL_DRAFT_FILE") orelse return true;
    const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true });
    if (fd < 0) return error.BadInitialDraftControl;
    defer _ = std.c.close(fd);
    var buf: [2]u8 = undefined;
    const n = std.c.pread(fd, &buf, buf.len, 0);
    if (n < 0) return error.BadInitialDraftControl;
    return parse(buf[0..@intCast(n)]);
}

test "initial draft control accepts only a complete explicit mode" {
    try std.testing.expect(!try parse("0"));
    try std.testing.expect(try parse("1"));
    for ([_][]const u8{ "", "2", "1\n", "01" }) |invalid| try std.testing.expectError(error.BadInitialDraftControl, parse(invalid));
}
