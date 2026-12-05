//! Optional original-row lookup delegation. Registered host payloads, original FP8 bytes/scales, owner decoding.
const std = @import("std");
const transport = @import("host_rdma_channel.zig");
const io_mod = @import("engram_io.zig");

pub fn headsFromEnv() !u32 {
    const n = if (std.c.getenv("TF_DS_ENGRAM_HELPER_HEADS")) |v| try std.fmt.parseInt(u32, std.mem.span(v), 10) else 0;
    if (n > 8 or n % 2 != 0) return error.BadEngramHelperHeads;
    return n;
}

pub fn headMask(n: u32) !u32 {
    if (n > 8 or n % 2 != 0) return error.BadEngramHelperHeads;
    var mask: u32 = 0;
    for (0..n) |i| mask |= @as(u32, 1) << @as(u5, @intCast(16 + i * 8 / n));
    return mask;
}

pub fn selected(mask: u32, col: usize) bool {
    return col < 24 and (mask & (@as(u32, 1) << @as(u5, @intCast(col)))) != 0;
}

pub const Job = extern struct {
    magic: u64 = 0x3157_4f52_474e_45,
    sequence: u64,
    start: u64,
    rows: u32,
    layer: u32,
    mask: u32,
    row_w: u32,
    row_s: u32,
    rank: u32,
    ids_sha128: [16]u8,
};
comptime {
    std.debug.assert(@sizeOf(Job) == 64);
}

pub fn sameJob(a: Job, b: Job) bool {
    return a.rank < 2 and b.rank < 2 and a.magic == b.magic and a.sequence == b.sequence and a.start == b.start and a.rows == b.rows and
        a.layer == b.layer and a.mask == b.mask and a.row_w == b.row_w and a.row_s == b.row_s and
        a.rank == 1 - b.rank and std.mem.eql(u8, &a.ids_sha128, &b.ids_sha128);
}

/// In-place expansion of the non-delegated compact rows. Descending traversal preserves every unread source row.
pub fn expand(mask: u32, lo: usize, k: usize, n: usize, row_bytes: usize, raw: []u8) void {
    var kept: usize = 0;
    for (0..k) |q| kept += @intFromBool(!selected(mask, lo + q));
    var cursor = n * kept;
    var at = n * k;
    while (at > 0) {
        at -= 1;
        if (selected(mask, lo + at % k)) continue;
        cursor -= 1;
        std.mem.copyBackwards(u8, raw[at * row_bytes ..][0..row_bytes], raw[cursor * row_bytes ..][0..row_bytes]);
    }
}

pub const Helper = struct {
    gpa: std.mem.Allocator,
    channel: *transport.Channel,
    rank: u32,
    heads: u32,
    mask: u32,
    flat: []i64,
    raw: []u8,
    job: Job = undefined,
    rows_selected: usize = 0,
    job_sequence: u64 = 0,
    busy: std.atomic.Value(bool) = .init(false),
    verify: bool = false,

    pub fn open(gpa: std.mem.Allocator, io: std.Io, ip: [4]u8, port: u16, rank: u32, heads: u32, contract: []const u8) !*Helper {
        if (heads == 0) return error.BadEngramHelperHeads;
        const mask = try headMask(heads);
        const h = try gpa.create(Helper);
        errdefer gpa.destroy(h);
        const flat = try gpa.alloc(i64, 4096 * heads);
        errdefer gpa.free(flat);
        const raw = try gpa.alloc(u8, transport.max_payload);
        errdefer gpa.free(raw);
        @memset(raw, 0);
        const channel = try transport.Channel.open(gpa, io, ip, port, rank, contract);
        h.* = .{ .gpa = gpa, .channel = channel, .rank = rank, .heads = heads, .mask = mask, .flat = flat, .raw = raw };
        h.verify = if (std.c.getenv("TF_DS_ENGRAM_HELPER_VERIFY")) |v| std.mem.eql(u8, std.mem.span(v), "1") else false;
        return h;
    }

    /// Both ranks compute the same globally numbered rows; the header exchange rejects a different job before I/O.
    pub fn begin(h: *Helper, hashes: []const i64, layers: usize, j: usize, start: usize, n: usize, layer: u32, t: io_mod.Table) !void {
        if (n > 4096 or layers == 0 or j >= layers or hashes.len < n * layers * 24) return error.BadEngramHelperShape;
        if (h.busy.swap(true, .acq_rel)) return error.ConcurrentEngramHelperJob;
        errdefer h.channel.fail();
        var active_mask = h.mask;
        if (std.c.getenv("TF_DS_ENGRAM_HELPER_FILE")) |path| {
            const fd = std.c.open(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true });
            if (fd < 0) return error.BadEngramHelperControl;
            defer _ = std.c.close(fd);
            var value: [2]u8 = undefined;
            if (std.c.pread(fd, &value, value.len, 0) != 1 or (value[0] != '0' and value[0] != '1')) return error.BadEngramHelperControl;
            if (value[0] == '0') active_mask = 0;
        }
        var m: usize = 0;
        for (0..n) |r| for (16..24) |col| {
            if (selected(h.mask, col)) {
                h.flat[m] = hashes[(r * layers + j) * 24 + col];
                m += 1;
            }
        };
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(h.flat[0..m]), &digest, .{});
        h.job_sequence += 1;
        h.job = .{ .sequence = h.job_sequence, .start = start, .rows = @intCast(n), .layer = layer, .mask = active_mask, .row_w = @intCast(t.row_w), .row_s = @intCast(t.row_s), .rank = h.rank, .ids_sha128 = digest[0..16].* };
        const bytes = @sizeOf(Job) + m * (t.row_w + t.row_s);
        if (bytes > h.raw.len) return error.BadEngramHelperShape;
        const phase: u32 = @backingInt(@import("coll.zig").Phase.prompt_engram);
        const got = try h.channel.transmit(std.mem.asBytes(&h.job), phase << 16 | 0x8000 | layer);
        var peer: Job = undefined;
        @memcpy(std.mem.asBytes(&peer), got);
        if (!sameJob(h.job, peer)) {
            h.channel.fail();
            return error.EngramHelperMismatch;
        }
        @memcpy(h.raw[0..@sizeOf(Job)], std.mem.asBytes(&h.job));
        h.rows_selected = m;
    }

    /// Vivian retrieves the exact rows missing from Andromeda's owned half. Uses the existing ordered reader pool.
    pub fn read(h: *Helper, pool: *io_mod.Pool, t: io_mod.Table) !void {
        if (h.rank != 0 or h.job.mask == 0) return;
        const m = h.rows_selected;
        try pool.gatherOrdered(t, h.flat[0..m], h.raw[64..][0 .. m * t.row_w], h.raw[64 + m * t.row_w ..][0 .. m * t.row_s]);
    }

    pub fn finish(h: *Helper, pool: *io_mod.Pool, t: io_mod.Table, lo: usize, k: usize, n: usize, own_w: []u8, own_s: []u8) !void {
        defer h.busy.store(false, .release);
        if (h.job.mask == 0) return;
        const m = h.rows_selected;
        const bytes = 64 + m * (t.row_w + t.row_s);
        const phase: u32 = @backingInt(@import("coll.zig").Phase.prompt_engram);
        const got = try h.channel.transmit(h.raw[0..bytes], phase << 16 | 0x4000 | h.job.layer);
        var peer: Job = undefined;
        @memcpy(std.mem.asBytes(&peer), got[0..64]);
        if (!sameJob(h.job, peer)) {
            h.channel.fail();
            return error.EngramHelperMismatch;
        }
        if (h.rank == 0) return;
        if (h.verify) {
            // Numerical qualification only: independently reread every delegated original byte on the owner.
            // The TX completion precedes reuse of raw; RX is a different registered slot and remains stable here.
            const reference_w = h.raw[64..][0 .. m * t.row_w];
            const reference_s = h.raw[64 + m * t.row_w ..][0 .. m * t.row_s];
            try pool.gatherOrdered(t, h.flat[0..m], reference_w, reference_s);
            if (!std.mem.eql(u8, reference_w, got[64..][0 .. m * t.row_w]) or
                !std.mem.eql(u8, reference_s, got[64 + m * t.row_w ..][0 .. m * t.row_s]))
            {
                h.channel.fail();
                return error.RemoteEngramRowMismatch;
            }
        }
        expand(h.mask, lo, k, n, t.row_w, own_w);
        expand(h.mask, lo, k, n, t.row_s, own_s);
        var at: usize = 0;
        for (0..n) |r| for (0..k) |q| {
            if (!selected(h.mask, lo + q)) continue;
            @memcpy(own_w[(r * k + q) * t.row_w ..][0..t.row_w], got[64 + at * t.row_w ..][0..t.row_w]);
            @memcpy(own_s[(r * k + q) * t.row_s ..][0..t.row_s], got[64 + m * t.row_w + at * t.row_s ..][0..t.row_s]);
            at += 1;
        };
        if (at != m) return error.BadEngramHelperShape;
    }

    pub fn close(h: *Helper) void {
        h.channel.close();
        h.gpa.free(h.flat);
        h.gpa.free(h.raw);
        const gpa = h.gpa;
        gpa.destroy(h);
    }
};

test "delegated heads remain in rank one's original four-gram columns" {
    for ([_]u32{ 0, 2, 4, 6, 8 }) |n| {
        const mask = try headMask(n);
        try std.testing.expectEqual(n, @popCount(mask));
        try std.testing.expectEqual(@as(u32, 0), mask & 0xffff);
    }
    try std.testing.expectError(error.BadEngramHelperHeads, headMask(3));
    try std.testing.expectError(error.BadEngramHelperHeads, headMask(10));
}

test "helper job identity rejects stale, misrouted and incompatible rows" {
    const a: Job = .{ .sequence = 1, .start = 4096, .rows = 2048, .layer = 14, .mask = try headMask(4), .row_w = 256, .row_s = 32, .rank = 0, .ids_sha128 = @splat(7) };
    var b = a;
    b.rank = 1;
    try std.testing.expect(sameJob(a, b));
    b.sequence = 2;
    try std.testing.expect(!sameJob(a, b));
    b.sequence = 1;
    b.ids_sha128[0] ^= 1;
    try std.testing.expect(!sameJob(a, b));
    b.ids_sha128 = a.ids_sha128;
    b.rank = 3;
    try std.testing.expect(!sameJob(a, b));
    b.rank = 1;
    b.mask = try headMask(2);
    try std.testing.expect(!sameJob(a, b));
}

test "in-place compact expansion preserves order for every delegated mask" {
    for ([_]u32{ 2, 4, 6, 8 }) |heads| {
        const mask = try headMask(heads);
        var raw: [5 * 12 * 3]u8 = @splat(255);
        var cursor: usize = 0;
        for (0..5 * 12) |at| {
            if (selected(mask, 12 + at % 12)) continue;
            @memset(raw[cursor * 3 ..][0..3], @intCast(at));
            cursor += 1;
        }
        expand(mask, 12, 12, 5, 3, &raw);
        for (0..5 * 12) |at| if (!selected(mask, 12 + at % 12)) {
            for (raw[at * 3 ..][0..3]) |byte| try std.testing.expectEqual(@as(u8, @intCast(at)), byte);
        };
    }
}
