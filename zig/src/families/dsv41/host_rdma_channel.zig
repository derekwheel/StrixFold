//! Bounded CPU-origin auxiliary payloads over a separate RC QP. No HIP memory or GPU synchronization.
//! Reuses the served proxy's CQ owner, generation/epoch trailers and peer-failure handling.
const std = @import("std");
const nic_mod = @import("rdma_nic.zig");
const core_mod = @import("rdma_core.zig");
const Fan = @import("fan.zig").Fan;
const wire = @import("tcp_wire.zig");

pub const slot_bytes = 16 * 1024 * 1024;
const slots = 2;
pub const max_payload = slot_bytes - 64;
const Hello = extern struct {
    magic: u64,
    rank: u32,
    slots: u32,
    slot_bytes: u64,
    contract: [32]u8,
    nonce: [16]u8,
};

pub const Channel = if (@import("gpu").backend == .hip and @import("gpu").features.verbs_rdma) struct {
    gpa: std.mem.Allocator,
    fan: Fan,
    verbs: nic_mod.Verbs,
    nic: nic_mod.Nic,
    tx: []align(4096) u8,
    rx: []align(4096) u8,
    shared: *core_mod.Shared,
    core: core_mod.Core,
    stop: std.atomic.Value(u32) = .init(0),
    exchanged: std.atomic.Value(u64) = .init(0),
    status: std.atomic.Value(u32) = .init(0),
    thread: ?std.Thread = null,
    sequence: u64 = 0,
    rank: u32,

    pub fn open(gpa: std.mem.Allocator, io: std.Io, ip: [4]u8, port: u16, rank: u32, contract: []const u8) !*Channel {
        if (rank > 1) return error.UnsupportedWorld;
        const p = try gpa.create(Channel);
        errdefer gpa.destroy(p);
        var fan = try Fan.open(io, ip, port, rank, 2);
        errdefer fan.close();
        const link = fan.links[0] orelse return error.NoControlLink;
        var hello = std.mem.zeroes(Hello);
        hello.magic = 0x3158_5541_4654;
        hello.rank = rank;
        hello.slots = slots;
        hello.slot_bytes = slot_bytes;
        std.crypto.hash.sha2.Sha256.hash(contract, &hello.contract, .{});
        if (std.os.linux.getrandom(&hello.nonce, hello.nonce.len, 0) != hello.nonce.len) return error.NoRandom;
        try link.send(std.mem.asBytes(&hello));
        var buf: [256]u8 = undefined;
        const got = try link.recv(&buf);
        if (got.len != @sizeOf(Hello)) return error.AuxMismatch;
        var peer: Hello = undefined;
        @memcpy(std.mem.asBytes(&peer), got);
        if (peer.magic != hello.magic or peer.rank != 1 - rank or peer.slots != slots or peer.slot_bytes != slot_bytes or
            !std.mem.eql(u8, &peer.contract, &hello.contract)) return error.AuxMismatch;
        var epoch: [16]u8 = undefined;
        for (&epoch, hello.nonce, peer.nonce) |*e, a, b| e.* = a ^ b;
        if (std.mem.allEqual(u8, &epoch, 0)) return error.AuxMismatch;
        var verbs = try nic_mod.Verbs.open(null);
        errdefer verbs.close();
        const tx = try gpa.alignedAlloc(u8, .@"4096", slots * slot_bytes);
        errdefer gpa.free(tx);
        const rx = try gpa.alignedAlloc(u8, .@"4096", slots * slot_bytes);
        errdefer gpa.free(rx);
        @memset(tx, 0);
        @memset(rx, 0);
        const shared = try gpa.create(core_mod.Shared);
        errdefer gpa.destroy(shared);
        shared.* = std.mem.zeroes(core_mod.Shared);
        var name: [64]u8 = undefined;
        const gid = try nic_mod.parseGidIndex(if (std.c.getenv("TF_RDMA_GID_INDEX")) |v| std.mem.span(v) else null);
        var n = try nic_mod.Nic.open(&verbs, try nic_mod.deviceName(&verbs, &name, rank), gid, tx, rx);
        errdefer n.close();
        const remote = try nic_mod.exchangeInfo(&fan, n.info(slots, slot_bytes));
        try n.connect(remote);
        try nic_mod.startBarrier(&fan);
        p.* = .{ .gpa = gpa, .fan = fan, .verbs = verbs, .nic = n, .tx = tx, .rx = rx, .shared = shared, .core = undefined, .rank = rank };
        p.core = .{ .shared = shared, .tx = tx, .rx = rx, .nslot = slots, .slot_bytes = slot_bytes, .nic = &p.nic, .peer_rx = remote.rx_base, .peer_rkey = remote.rkey, .epoch = epoch, .stop = &p.stop, .exchanged = &p.exchanged, .rank = rank, .peer_fd = link.fd, .progress_ns = 10 * std.time.ns_per_s };
        p.thread = try std.Thread.spawn(.{}, worker, .{p});
        return p;
    }

    fn worker(p: *Channel) void {
        const result = p.core.run();
        p.status.store(result, .release);
        if (result != 0) p.stop.store(1, .release);
    }

    pub fn fail(p: *Channel) void {
        p.stop.store(1, .release);
        @atomicStore(u32, &p.shared.abort, 1, .release);
        p.nic.toErr();
    }

    /// Stable until the next exchange. Two slots prevent a fast peer from overwriting a still-consumed payload.
    /// Every payload must have the same size/site on both ranks; bytes are registered once and never reallocated.
    pub fn transmit(p: *Channel, payload: []const u8, site: u32) ![]const u8 {
        if (payload.len == 0 or payload.len > max_payload) return error.BadAuxSize;
        if (p.stop.load(.acquire) != 0 or @atomicLoad(u32, &p.shared.abort, .acquire) != 0) return error.AuxFailed;
        const q = p.sequence + 1;
        const index = q % slots;
        const offset: usize = @intCast(index * slot_bytes);
        @memcpy(p.tx[offset..][0..payload.len], payload);
        p.shared.slot[index].bytes = payload.len;
        p.shared.slot[index].site = site;
        @atomicStore(u64, &p.shared.slot[index].ready, q, .release);
        const started = wire.monotonicNs();
        while (@atomicLoad(u64, &p.shared.slot[index].done, .acquire) != q) {
            if (p.stop.load(.acquire) != 0 or @atomicLoad(u32, &p.shared.abort, .acquire) != 0) return error.AuxFailed;
            if (wire.monotonicNs() -| started > 11 * std.time.ns_per_s) {
                p.fail();
                return error.AuxTimeout;
            }
            std.atomic.spinLoopHint();
        }
        p.sequence = q;
        return p.rx[offset..][0..payload.len];
    }

    pub fn close(p: *Channel) void {
        p.stop.store(1, .release);
        if (p.thread) |th| th.join();
        p.nic.close();
        p.verbs.close();
        p.fan.close();
        p.gpa.destroy(p.shared);
        p.gpa.free(p.tx);
        p.gpa.free(p.rx);
        const gpa = p.gpa;
        gpa.destroy(p);
    }
} else struct {
    pub fn open(_: std.mem.Allocator, _: std.Io, _: [4]u8, _: u16, _: u32, _: []const u8) !*Channel {
        return error.NoRdmaSupport;
    }
    pub fn transmit(_: *Channel, _: []const u8, _: u32) ![]const u8 {
        return error.NoRdmaSupport;
    }
    pub fn fail(_: *Channel) void {}
    pub fn close(_: *Channel) void {}
};
