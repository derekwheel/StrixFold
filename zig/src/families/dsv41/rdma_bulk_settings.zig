//! Validated bulk transport options; legacy behavior is the default.
const std = @import("std");
const queue_mod = @import("rdma_bulk_queue.zig");

pub const Mode = enum { legacy, rdma_dma, rdma_dmabuf };
pub const Progress = enum { @"inline", worker };
pub const Settings = struct {
    mode: Mode = .legacy,
    chunk: usize = 4 << 20,
    window: usize = 4,
    inflight: usize = 1,
    schedule: queue_mod.Schedule = .round_robin,
    signal_every: usize = 1,
    progress: Progress = .@"inline",
    cpu: i32 = 7,
    producer_poll_us: usize = 0,
    early_rx: bool = false,
    pub fn fromEnv() !Settings {
        var s: Settings = .{};
        if (std.c.getenv("TF_COLL_BULK")) |v| s.mode = std.meta.stringToEnum(Mode, std.mem.span(v)) orelse return error.BadSetting;
        if (std.c.getenv("TF_COLL_BULK_CHUNK_MIB")) |v| {
            const n = try std.fmt.parseInt(usize, std.mem.span(v), 10);
            if (n < 1 or n > 64) return error.BadSetting;
            s.chunk = n << 20;
        }
        if (std.c.getenv("TF_COLL_BULK_WINDOW")) |v| s.window = try std.fmt.parseInt(usize, std.mem.span(v), 10);
        if (s.window < 1 or s.window > 8) return error.BadSetting;
        if (std.c.getenv("TF_COLL_BULK_PROGRESS")) |v| s.progress = std.meta.stringToEnum(Progress, std.mem.span(v)) orelse return error.BadSetting;
        if (std.c.getenv("TF_COLL_BULK_CPU")) |v| s.cpu = try std.fmt.parseInt(i32, std.mem.span(v), 10);
        if (std.c.getenv("TF_COLL_BULK_SIGNAL_EVERY")) |v| s.signal_every = try std.fmt.parseInt(usize, std.mem.span(v), 10);
        if (std.c.getenv("TF_COLL_BULK_INFLIGHT")) |v| s.inflight = try std.fmt.parseInt(usize, std.mem.span(v), 10);
        if (std.c.getenv("TF_COLL_BULK_SCHED")) |v| s.schedule = std.meta.stringToEnum(queue_mod.Schedule, std.mem.span(v)) orelse return error.BadSetting;
        if (std.c.getenv("TF_COLL_BULK_PRODUCER_POLL_US")) |v| s.producer_poll_us = try std.fmt.parseInt(usize, std.mem.span(v), 10);
        if (std.c.getenv("TF_COLL_BULK_EARLY_RX")) |v| {
            const value = try std.fmt.parseInt(u8, std.mem.span(v), 10);
            if (value > 1) return error.BadSetting;
            s.early_rx = value == 1;
        }
        try s.validate();
        return s;
    }
    pub fn validate(s: Settings) !void {
        if (s.early_rx and (s.mode != .rdma_dmabuf or s.progress != .worker or s.inflight != 2 or s.producer_poll_us != 0)) return error.BadSetting;
        if (s.producer_poll_us > 100 or (s.producer_poll_us != 0 and s.progress != .worker)) return error.BadSetting;
        if (s.schedule != .round_robin and s.inflight != 2) return error.BadSetting;
        if (s.inflight != 1 and s.inflight != 2) return error.BadSetting;
        if (s.inflight == 2 and (s.mode != .rdma_dmabuf or s.progress != .worker)) return error.BadSetting;
        if (s.signal_every != 1 and s.signal_every != 4 and s.signal_every != 8) return error.BadSetting;
        if (s.mode == .legacy and s.signal_every != 1) return error.BadSetting;
        if (s.cpu < 0 or s.cpu >= @bitSizeOf(std.os.linux.cpu_set_t)) return error.BadSetting;
        if (s.progress == .worker and s.mode != .rdma_dmabuf) return error.BadSetting;
    }
};

test "bulk worker settings require direct memory and a bounded CPU affinity" {
    try (Settings{}).validate();
    try (Settings{ .mode = .rdma_dmabuf, .progress = .worker }).validate();
    try std.testing.expectError(error.BadSetting, (Settings{ .progress = .worker }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dma, .progress = .worker }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .cpu = -1 }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .cpu = @bitSizeOf(std.os.linux.cpu_set_t) }).validate());
}

test "two pending bulk gathers require direct worker and reject unsupported settings" {
    try (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .inflight = 2, .signal_every = 8 }).validate();
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .inflight = 2 }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dma, .progress = .worker, .inflight = 2 }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .inflight = 3 }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .signal_every = 2 }).validate());
}

test "oldest-first scheduling is isolated to the two-ticket direct worker" {
    try (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .inflight = 2, .schedule = .oldest_first }).validate();
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .schedule = .oldest_first }).validate());
}

test "producer pacing is bounded and only available to direct workers" {
    try (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .producer_poll_us = 25 }).validate();
    try std.testing.expectError(error.BadSetting, (Settings{ .producer_poll_us = 25 }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .producer_poll_us = 101 }).validate());
}

test "early receive readiness requires the direct two-ticket worker with immediate producer polling" {
    try (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .inflight = 2, .early_rx = true }).validate();
    try std.testing.expectError(error.BadSetting, (Settings{ .early_rx = true }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .early_rx = true }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .inflight = 2, .early_rx = true, .producer_poll_us = 25 }).validate());
}
