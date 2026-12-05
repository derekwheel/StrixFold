//! Opt-in eager bulk collectives. The small-message proxy remains unchanged.
const std = @import("std");
const gpu = @import("gpu");
const nic = @import("rdma_nic.zig");
const queue_mod = @import("rdma_bulk_queue.zig");
const protocol = @import("rdma_bulk_core.zig");
const coll = @import("coll.zig");
const Fan = @import("fan.zig").Fan;
const clock = @import("tcp_wire.zig").monotonicNs;
const Trace = @import("prefill_trace.zig").Trace;
const abi = nic.vabi;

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
        try s.validate();
        return s;
    }
    pub fn validate(s: Settings) !void {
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

const Pinned = struct {
    backing: []u8,
    host: gpu.HostBuffer,
    fn init(d: *const gpu.Driver, bytes: usize) !Pinned {
        const mem = try std.heap.page_allocator.alloc(u8, std.mem.alignForward(usize, bytes, 4096));
        errdefer std.heap.page_allocator.free(mem);
        const host = try gpu.HostBuffer.register(d, @alignCast(mem));
        return .{ .backing = mem, .host = host };
    }
    fn deinit(p: *Pinned) void {
        p.host.free();
        std.heap.page_allocator.free(p.backing);
    }
};

const Export = *const fn (?*const anyopaque, usize, *c_int, *u64) callconv(.c) u32;
const ExportClose = *const fn (c_int) callconv(.c) u32;
const DmabufMr = *const fn (*abi.Pd, u64, usize, u64, c_int, c_int) callconv(.c) ?*abi.Mr;
const Hsa = struct {
    lib: std.DynLib,
    export_buf: Export,
    close_buf: ExportClose,
    fn open() !Hsa {
        var lib = try std.DynLib.open("libhsa-runtime64.so.1");
        errdefer lib.close();
        return .{ .lib = lib, .export_buf = lib.lookup(Export, "hsa_amd_portable_export_dmabuf") orelse return error.NoDmabuf, .close_buf = lib.lookup(ExportClose, "hsa_amd_portable_close_dmabuf") orelse return error.NoDmabuf };
    }
};
const Region = struct { base: u64, bytes: usize, mr: *abi.Mr, fd: c_int };

pub const Bulk = struct {
    gpa: std.mem.Allocator,
    d: *const gpu.Driver,
    settings: Settings,
    verbs: nic.Verbs,
    n: nic.Nic,
    control_tx: Pinned,
    control_rx: Pinned,
    core: protocol.Core,
    hsa: ?Hsa = null,
    reg_dmabuf: ?DmabufMr = null,
    regions: [128]Region = undefined,
    region_count: usize = 0,
    tx: ?Pinned = null,
    rx: ?Pinned = null,
    tx_mr: ?*abi.Mr = null,
    rx_mr: ?*abi.Mr = null,
    producer: gpu.Event,
    producer2: ?gpu.Event = null,
    uploaded: gpu.Event,
    ready: [protocol.max_chunks]gpu.Event,
    copy: gpu.Stream,
    upload_pending: bool = false,
    begun: ?Begun = null,
    sequence: u64 = 0,
    closed: bool = false,
    gpu_wait_ns: u64,
    trace: ?*Trace = null,
    gathers: u64 = 0,
    bytes: u64 = 0,
    copied_bytes: u64 = 0,
    registrations: u64 = 0,
    registration_ns: u64 = 0,
    end_ns: u64 = 0,
    producer_wait_ns: u64 = 0,
    gpu_wait_queries: u64 = 0,
    producer_pause_calls: u64 = 0,
    previous_upload_wait_ns: u64 = 0,
    progress_loop_ns: u64 = 0,
    worker: ?std.Thread = null,
    // Main publishes command with release, worker publishes completion with release. The main
    // thread owns begun; only the worker touches the protocol/CQs while worker mode is active.
    worker_state: std.atomic.Value(u32) = .init(3), // 3 starting, 0 idle, 1 submitted, 2 completed
    worker_command: Begun = undefined,
    worker_error: std.atomic.Value(u32) = .init(0),
    device: c_int,
    notification: std.atomic.Value(u32) = .init(0),
    queue: queue_mod.Queue = undefined,
    tickets: [2]Ticket = .{ .{}, .{} },
    ticket_next: u64 = 0,
    compat_ticket: ?u64 = null,
    const Ticket = struct { state: std.atomic.Value(u32) = .init(0), command: Begun = undefined, next_query_ns: u64 = 0 };
    const Begun = struct { ticket: u64 = 0, queued_ns: u64 = 0, tx_key: u32 = 0, rx_key: u32 = 0, stream: gpu.Stream, send: u64, recv: u64, bytes: usize, site: u32, chunk: usize, chunks: usize, trace_seq: u64 };

    pub fn open(gpa: std.mem.Allocator, ctx: *const gpu.Context, settings: Settings, fan: *const Fan, rank: u32, epoch: [16]u8, device: []const u8, gid: u8, peer_fd: std.c.fd_t, gpu_wait_ns: u64, progress_ns: u64) !*Bulk {
        const d = ctx.d;
        // This data socket carries only liveness in bulk mode. Its legacy SO_BUSY_POLL=50
        // would run the TCP/NAPI busy loop inside every empty health peek, despite RDMA payloads.
        if (peer_fd >= 0) {
            const disabled: c_int = 0;
            if (std.c.setsockopt(peer_fd, std.c.SOL.SOCKET, std.os.linux.SO.BUSY_POLL, std.mem.asBytes(&disabled), @sizeOf(c_int)) != 0)
                return error.HealthSocketOption;
        }
        const b = try gpa.create(Bulk);
        errdefer gpa.destroy(b);
        var verbs = try nic.Verbs.open(null);
        errdefer verbs.close();
        var tx = try Pinned.init(d, settings.inflight * protocol.control_bytes);
        errdefer tx.deinit();
        var rx = try Pinned.init(d, protocol.receive_depth * protocol.control_bytes);
        errdefer rx.deinit();
        var n = try nic.Nic.openBulk(&verbs, device, gid, tx.host.bytes, rx.host.bytes, protocol.control_bytes);
        errdefer n.close();
        var copy = try gpu.Stream.init(d, true);
        errdefer copy.deinit();
        var event_handle: gpu.abi.Event = null;
        // The installed HIP header defines bit31 as a system-scope release on event record.
        try d.check(d.api.hipEventCreateWithFlags(&event_handle, gpu.abi.event_disable_timing | @as(c_uint, 0x80000000)), "hipEventCreateWithFlags(system release)");
        var producer: gpu.Event = .{ .d = d, .handle = event_handle };
        errdefer producer.deinit();
        var producer2: ?gpu.Event = null;
        if (settings.inflight == 2) {
            var second: gpu.abi.Event = null;
            try d.check(d.api.hipEventCreateWithFlags(&second, gpu.abi.event_disable_timing | @as(c_uint, 0x80000000)), "bulk second system release event");
            producer2 = .{ .d = d, .handle = second };
        }
        errdefer if (producer2) |*e| e.deinit();
        var uploaded = try gpu.Event.init(d, false);
        errdefer uploaded.deinit();
        var ready: [protocol.max_chunks]gpu.Event = undefined;
        var made: usize = 0;
        errdefer for (ready[0..made]) |*e| e.deinit();
        for (&ready) |*e| {
            e.* = try gpu.Event.init(d, false);
            made += 1;
        }
        var hsa: ?Hsa = null;
        errdefer if (hsa) |*h| h.lib.close();
        const reg_dmabuf = if (settings.mode == .rdma_dmabuf) blk: {
            hsa = try Hsa.open();
            break :blk verbs.lib.lookup(DmabufMr, "ibv_reg_dmabuf_mr") orelse return error.NoDmabuf;
        } else null;
        b.* = .{ .gpa = gpa, .d = d, .device = ctx.device, .settings = settings, .verbs = verbs, .n = n, .control_tx = tx, .control_rx = rx, .copy = copy, .producer = producer, .producer2 = producer2, .uploaded = uploaded, .ready = ready, .gpu_wait_ns = gpu_wait_ns, .hsa = hsa, .reg_dmabuf = reg_dmabuf, .core = .{ .nic = &b.n, .control_tx = tx.host.bytes, .control_rx = rx.host.bytes, .epoch = epoch, .rank = rank, .window = settings.window, .signal_every = settings.signal_every, .peer_fd = peer_fd, .progress_ns = progress_ns, .arrival_ns = gpu_wait_ns + progress_ns } };
        b.queue = .{ .health = &b.core, .signal_every = settings.signal_every, .schedule = settings.schedule };
        const peer = try nic.exchangeInfo(fan, b.n.info(protocol.receive_depth, protocol.control_bytes));
        try b.n.connect(peer);
        try nic.startBarrier(fan);
        std.log.info("bulk_rdma mode={s} chunk={d} window={d} rank={d} peer_health_us={d} tcp_busy_poll=0 progress={s} inflight={d} signal_every={d} schedule={s} producer_poll_us={d}", .{ @tagName(settings.mode), settings.chunk, settings.window, rank, protocol.peer_check_ns / std.time.ns_per_us, @tagName(settings.progress), settings.inflight, settings.signal_every, @tagName(settings.schedule), settings.producer_poll_us });
        if (settings.progress == .worker) {
            b.worker = try std.Thread.spawn(.{}, workerLoop, .{b});
            while (b.worker_state.load(.acquire) == 3) b.park(3);
            if (b.failure()) |e| {
                b.worker.?.join();
                b.worker = null;
                return e;
            }
            std.log.info("bulk_rdma persistent progress worker CPU={d}", .{settings.cpu});
        }
        return b;
    }

    fn wake(b: *Bulk) void {
        _ = std.os.linux.futex_3arg(&b.worker_state.raw, .{ .cmd = .WAKE, .private = true }, 1);
    }
    fn park(b: *Bulk, expected: u32) void {
        const timeout: std.os.linux.timespec = .{ .sec = 0, .nsec = 10 * std.time.ns_per_ms };
        _ = std.os.linux.futex_4arg(&b.worker_state.raw, .{ .cmd = .WAIT, .private = true }, expected, &timeout);
    }
    fn workerLoop(b: *Bulk) void {
        @import("tcp_proxy.zig").TcpProxy.pin(b.settings.cpu);
        b.d.check(b.d.api.hipSetDevice(b.device), "bulk worker hipSetDevice") catch |e| {
            b.setFailure(e);
            b.worker_state.store(2, .release);
            b.wake();
            return;
        };
        b.worker_state.store(0, .release);
        b.wake();
        if (b.settings.inflight == 2) {
            b.workerQueueLoop() catch |e| {
                b.setFailure(e);
                b.worker_state.store(2, .release);
                b.notify();
            };
            return;
        }
        while (!b.core.stop.load(.acquire)) {
            const state = b.worker_state.load(.acquire);
            if (state != 1) {
                b.park(state);
                continue;
            }
            b.execute(b.worker_command) catch |e| {
                b.setFailure(e);
            };
            b.worker_state.store(2, .release);
            b.wake();
        }
    }

    fn setFailure(b: *Bulk, cause: anyerror) void {
        _ = b.worker_error.cmpxchgStrong(0, @intFromError(cause), .acq_rel, .acquire);
    }
    /// Monotonic error publication, independent of the reusable command/completion state.
    /// It is safe for main/proxy/abort threads to query while a later worker command completes.
    pub fn failure(b: *Bulk) ?anyerror {
        if (b.settings.progress != .worker) return null;
        const code = b.worker_error.load(.acquire);
        return if (code == 0) null else @errorFromInt(@as(@TypeOf(@intFromError(error.Aborted)), @intCast(code)));
    }

    // Only called while waiting for a producer and with no locally READY gather.
    // CQ progress remains a tight poll whenever a registered receive region is offered.
    fn pauseProducer(b: *Bulk) void {
        if (b.settings.producer_poll_us == 0) {
            std.atomic.spinLoopHint();
            return;
        }
        b.producer_pause_calls += 1;
        var ts: std.c.timespec = .{ .sec = 0, .nsec = @intCast(b.settings.producer_poll_us * std.time.ns_per_us) };
        _ = std.c.nanosleep(&ts, null);
    }

    fn notify(b: *Bulk) void {
        _ = b.notification.fetchAdd(1, .release);
        _ = std.os.linux.futex_3arg(&b.notification.raw, .{ .cmd = .WAKE, .private = true }, std.math.maxInt(u32));
    }
    fn parkNotification(b: *Bulk, expected: u32) void {
        const timeout: std.os.linux.timespec = .{ .sec = 0, .nsec = 10 * std.time.ns_per_ms };
        _ = std.os.linux.futex_4arg(&b.notification.raw, .{ .cmd = .WAIT, .private = true }, expected, &timeout);
    }
    fn producerAt(b: *Bulk, index: usize) gpu.Event {
        return if (index == 0) b.producer else b.producer2.?;
    }
    pub fn submit(b: *Bulk, stream: gpu.Stream, site: u32, send: u64, recv: u64, bytes: usize, trace_seq: u64) !u64 {
        if (b.failure()) |e| return e;
        if (b.settings.inflight != 2 or b.closed or bytes == 0 or bytes > std.math.maxInt(usize) / 2 or b.core.stop.load(.acquire)) return error.BadSetting;
        var index: ?usize = null;
        for (&b.tickets, 0..) |*t, i| {
            if (t.state.load(.acquire) == 0) {
                if (index == null) index = i;
            } else if (t.command.stream.handle != stream.handle or !coll.disjointGathers(t.command.send, t.command.recv, t.command.bytes, send, recv, bytes)) return error.BadSetting;
        }
        const i = index orelse return error.BadSetting;
        const tx_key = (try b.region(send, bytes)).mr.lkey;
        const dst = recv + @as(u64, 1 - b.core.rank) * bytes;
        const rx_key = (try b.region(dst, bytes)).mr.rkey;
        const own = recv + @as(u64, b.core.rank) * bytes;
        if (own != send) try gpu.copyD2DAsync(b.d, stream.handle, own, send, bytes);
        try b.producerAt(i).record(stream);
        const ch = protocol.chunksFor(bytes, b.settings.chunk);
        b.ticket_next += 1;
        const t = &b.tickets[i];
        t.next_query_ns = 0;
        t.command = .{ .ticket = b.ticket_next, .queued_ns = clock(), .tx_key = tx_key, .rx_key = rx_key, .stream = stream, .send = send, .recv = recv, .bytes = bytes, .site = site, .chunk = ch.chunk, .chunks = ch.n, .trace_seq = trace_seq };
        if (b.trace) |tr| {
            tr.record(.bulk_direct, trace_seq, site, bytes, 0);
            tr.record(.gpu_wait_begin, trace_seq, site, bytes, 0);
        }
        t.state.store(1, .release);
        b.notify();
        return t.command.ticket;
    }
    pub fn finish(b: *Bulk, ticket: u64, stream: gpu.Stream) !void {
        var index: ?usize = null;
        for (&b.tickets, 0..) |*t, i| if (t.state.load(.acquire) != 0 and t.command.ticket == ticket) {
            index = i;
        };
        const i = index orelse return error.BadSetting;
        const t = &b.tickets[i];
        const p = t.command;
        if (stream.handle != p.stream.handle) return error.BadSetting;
        const start = clock();
        if (b.trace) |tr| tr.record(.bulk_end_enter, p.trace_seq, p.site, p.bytes, 0);
        while (true) {
            const stamp = b.notification.load(.acquire);
            if (b.failure()) |e| return e;
            if (t.state.load(.acquire) == 3) break;
            if (b.core.stop.load(.acquire)) return error.Aborted;
            b.parkNotification(stamp);
        }
        if (b.failure()) |e| return e;
        t.state.store(0, .release);
        b.notify();
        b.end_ns += clock() -| start;
    }
    fn workerQueueLoop(b: *Bulk) !void {
        const Snapshot = struct { next: usize, sent: u64, received: u64, peer: bool };
        var busy_since: u64 = 0;
        defer if (busy_since != 0) {
            b.progress_loop_ns += clock() -| busy_since;
        };
        while (!b.core.stop.load(.acquire)) {
            const stamp = b.notification.load(.acquire);
            var active = false;
            var producer_waiting = false;
            // Start producers in full-generation order, independent of the rotating local slot.
            for (0..2) |_| {
                var next: ?usize = null;
                for (&b.tickets, 0..) |*t, i| if (t.state.load(.acquire) == 1) {
                    if (next == null or t.command.ticket < b.tickets[next.?].command.ticket) next = i;
                };
                const i = next orelse break;
                active = true;
                const p = b.tickets[i].command;
                if (b.settings.producer_poll_us != 0) {
                    const now = clock();
                    if (now < b.tickets[i].next_query_ns) {
                        producer_waiting = true;
                        break; // only the event query waits; CQs below are still polled now
                    }
                    b.tickets[i].next_query_ns = now + b.settings.producer_poll_us * std.time.ns_per_us;
                }
                b.gpu_wait_queries += 1;
                if (!try b.producerAt(i).done()) {
                    producer_waiting = true;
                    if (clock() -| p.queued_ns > b.gpu_wait_ns) return error.Timeout;
                    break;
                }
                b.producer_wait_ns += clock() -| p.queued_ns;
                if (b.trace) |tr| tr.record(.gpu_ready_seen, p.trace_seq, p.site, p.bytes, 0);
                try b.queue.start(i, p.ticket, p.site, p.bytes, p.chunk, p.recv + @as(u64, 1 - b.core.rank) * p.bytes, p.rx_key, p.send, p.tx_key);
                if (b.trace) |tr| tr.record(.bulk_ready_posted, p.trace_seq, p.site, p.bytes, 0);
                b.tickets[i].state.store(2, .release);
            }
            var before: [2]Snapshot = undefined;
            if (b.trace != null) for (b.queue.slots, 0..) |s, i| {
                before[i] = .{ .next = s.next, .sent = s.sent, .received = s.received, .peer = s.peer != null };
            };
            for (&b.tickets) |*t| if (t.state.load(.acquire) == 2) {
                active = true;
            };
            if (!active) {
                if (busy_since != 0) {
                    b.progress_loop_ns += clock() -| busy_since;
                    busy_since = 0;
                }
                b.parkNotification(stamp);
                continue;
            }
            if (busy_since == 0) busy_since = clock();
            try b.queue.progress();
            for (&b.tickets, 0..) |*t, i| if (t.state.load(.acquire) == 2) {
                const p = t.command;
                const s = &b.queue.slots[i];
                if (b.trace) |tr| {
                    if (!before[i].peer and s.peer != null) tr.record(.bulk_peer_ready, p.trace_seq, p.site, p.bytes, 0);
                    for (before[i].next..s.next) |k| tr.record(.bulk_write_posted, p.trace_seq, p.site, @min(p.chunk, p.bytes - k * p.chunk), @intCast(k));
                    for (0..p.chunks) |k| {
                        const bit = @as(u64, 1) << @as(u6, @intCast(k));
                        const len = @min(p.chunk, p.bytes - k * p.chunk);
                        if ((s.sent & ~before[i].sent) & bit != 0) tr.record(.bulk_send_done, p.trace_seq, p.site, len, @intCast(k));
                        if ((s.received & ~before[i].received) & bit != 0) tr.record(.bulk_recv_done, p.trace_seq, p.site, len, @intCast(k));
                    }
                }
                if (s.done()) {
                    try b.queue.release(i);
                    b.gathers += 1;
                    b.bytes += p.bytes;
                    if (b.trace) |tr| tr.record(.bulk_done, p.trace_seq, p.site, p.bytes, 0);
                    t.state.store(3, .release); // consumer may now launch, allocation remains owned until finish
                    b.notify();
                }
            };
            var locally_ready = false;
            for (b.queue.slots) |slot| locally_ready = locally_ready or slot.active;
            if (producer_waiting and !locally_ready) b.pauseProducer() else std.atomic.spinLoopHint();
        }
    }

    pub fn registerDevice(b: *Bulk, address: u64, bytes: usize) !void {
        const start = clock();
        if (b.settings.mode != .rdma_dmabuf or b.closed or bytes == 0 or b.region_count == b.regions.len) return error.BadSetting;
        for (b.regions[0..b.region_count]) |r| if (r.base == address and r.bytes == bytes) return;
        var fd: c_int = -1;
        var off: u64 = 0;
        const h = &b.hsa.?;
        if (h.export_buf(@ptrFromInt(address), bytes, &fd, &off) != 0) return error.NoDmabuf;
        errdefer _ = h.close_buf(fd);
        const mr = b.reg_dmabuf.?(b.n.pd, off, bytes, address, fd, abi.access_local_write | abi.access_remote_write) orelse return error.VerbsFailed;
        b.regions[b.region_count] = .{ .base = address, .bytes = bytes, .fd = fd, .mr = mr };
        b.region_count += 1;
        b.registrations += 1;
        b.registration_ns += clock() -| start;
    }

    fn region(b: *Bulk, address: u64, bytes: usize) !Region {
        for (b.regions[0..b.region_count]) |r| {
            if (address >= r.base and address - r.base <= r.bytes and bytes <= r.bytes - (address - r.base)) return r;
        }
        std.log.err("bulk_rdma unregistered communication span address={x} bytes={d}", .{ address, bytes });
        return error.UnregisteredCommunicationBuffer;
    }

    fn wait(b: *Bulk, event: gpu.Event) !void {
        const start = clock();
        while (true) {
            b.gpu_wait_queries += 1;
            if (try event.done()) break;
            if (b.core.stop.load(.acquire)) return error.Aborted;
            if (clock() -| start > b.gpu_wait_ns) return error.Timeout;
            try b.core.checkPeer(clock());
            b.pauseProducer();
        }
    }

    fn ensure(b: *Bulk, bytes: usize) !void {
        if (b.tx) |p| if (p.host.bytes.len >= bytes) return;
        const start = clock();
        if (b.upload_pending) {
            try b.wait(b.uploaded);
            b.upload_pending = false;
        }
        try b.copy.synchronizeFor(b.gpu_wait_ns);
        if (b.tx_mr) |mr| {
            _ = b.n.api.ibv_dereg_mr(mr);
            b.tx_mr = null;
        }
        if (b.rx_mr) |mr| {
            _ = b.n.api.ibv_dereg_mr(mr);
            b.rx_mr = null;
        }
        if (b.tx) |*p| {
            p.deinit();
            b.tx = null;
        }
        if (b.rx) |*p| {
            p.deinit();
            b.rx = null;
        }
        b.tx = try Pinned.init(b.d, bytes);
        b.rx = try Pinned.init(b.d, bytes);
        b.tx_mr = b.n.api.ibv_reg_mr(b.n.pd, b.tx.?.host.bytes.ptr, b.tx.?.host.bytes.len, abi.access_local_write) orelse return error.VerbsFailed;
        b.rx_mr = b.n.api.ibv_reg_mr(b.n.pd, b.rx.?.host.bytes.ptr, b.rx.?.host.bytes.len, abi.access_local_write | abi.access_remote_write) orelse return error.VerbsFailed;
        b.registrations += 2;
        b.registration_ns += clock() -| start;
    }

    pub fn begin(b: *Bulk, stream: gpu.Stream, site: u32, send: u64, recv: u64, bytes: usize, trace_seq: u64) !void {
        if (b.settings.inflight == 2) {
            if (b.compat_ticket != null) return error.BadSetting;
            b.compat_ticket = try b.submit(stream, site, send, recv, bytes, trace_seq);
            return;
        }
        if (b.closed or b.begun != null or bytes == 0) return error.BadSetting;
        const ch = protocol.chunksFor(bytes, b.settings.chunk);
        if (b.settings.mode == .rdma_dma) {
            try b.ensure(bytes);
            try b.producer.record(stream);
            try b.copy.wait(b.producer);
            for (0..ch.n) |k| {
                const off = k * ch.chunk;
                const len = @min(ch.chunk, bytes - off);
                try b.d.check(b.d.api.hipMemcpyDtoHAsync(b.tx.?.host.bytes.ptr + off, gpu.abi.ptr(send + off), len, b.copy.handle), "bulk hipMemcpyDtoHAsync");
                try b.ready[k].record(b.copy);
            }
            const own = recv + @as(u64, b.core.rank) * bytes;
            if (own != send) try gpu.copyD2DAsync(b.d, b.copy.handle, own, send, bytes);
        } else {
            _ = try b.region(send, bytes);
            _ = try b.region(recv + @as(u64, 1 - b.core.rank) * bytes, bytes);
            const own = recv + @as(u64, b.core.rank) * bytes;
            if (own != send) try gpu.copyD2DAsync(b.d, stream.handle, own, send, bytes);
            try b.producer.record(stream);
        }
        b.begun = .{ .tx_key = if (b.settings.mode == .rdma_dmabuf) (try b.region(send, bytes)).mr.lkey else 0, .rx_key = if (b.settings.mode == .rdma_dmabuf) (try b.region(recv + @as(u64, 1 - b.core.rank) * bytes, bytes)).mr.rkey else 0, .stream = stream, .send = send, .recv = recv, .bytes = bytes, .site = site, .chunk = ch.chunk, .chunks = ch.n, .trace_seq = trace_seq };
        if (b.trace) |tr| tr.record(if (b.settings.mode == .rdma_dma) .bulk_stage_queued else .bulk_direct, trace_seq, site, bytes, 0);
        if (b.settings.progress == .worker) {
            if (b.failure()) |e| return e;
            if (b.worker_state.load(.acquire) != 0 or b.core.stop.load(.acquire)) return error.Aborted;
            b.worker_command = b.begun.?;
            b.worker_state.store(1, .release);
            b.wake();
        }
    }

    pub fn end(b: *Bulk, stream: gpu.Stream) !void {
        if (b.settings.inflight == 2) {
            const ticket = b.compat_ticket orelse return error.BadSetting;
            b.compat_ticket = null;
            return b.finish(ticket, stream);
        }
        const p = b.begun orelse return error.BadSetting;
        b.begun = null;
        if (b.trace) |tr| tr.record(.bulk_end_enter, p.trace_seq, p.site, p.bytes, 0);
        if (stream.handle != p.stream.handle or b.closed) return error.BadSetting;
        if (b.settings.progress == .worker) {
            while (b.worker_state.load(.acquire) == 1) {
                if (b.core.stop.load(.acquire)) return error.Aborted;
                b.park(1);
            }
            if (b.failure()) |e| return e;
            if (b.worker_state.load(.acquire) != 2) return error.BadSetting;
            b.worker_state.store(0, .release);
            b.wake();
            return;
        }
        try b.execute(p);
    }

    fn execute(b: *Bulk, p: Begun) !void {
        const start = clock();
        const stream = p.stream;
        if (b.upload_pending) {
            const wait_start = clock();
            try b.wait(b.uploaded);
            b.previous_upload_wait_ns += clock() -| wait_start;
            b.upload_pending = false;
        }
        const direct = b.settings.mode == .rdma_dmabuf;
        if (direct) {
            const wait_start = clock();
            if (b.trace) |tr| tr.record(.gpu_wait_begin, p.trace_seq, p.site, p.bytes, 0);
            try b.wait(b.producer);
            b.producer_wait_ns += clock() -| wait_start;
            if (b.trace) |tr| tr.record(.gpu_ready_seen, p.trace_seq, p.site, p.bytes, 0);
        }
        const tx = if (direct) p.send else @intFromPtr(b.tx.?.host.bytes.ptr);
        const tx_key = if (direct) p.tx_key else b.tx_mr.?.lkey;
        const dst = p.recv + @as(u64, 1 - b.core.rank) * p.bytes;
        const rx = if (direct) dst else @intFromPtr(b.rx.?.host.bytes.ptr);
        const rx_key = if (direct) p.rx_key else b.rx_mr.?.rkey;
        b.sequence += 1;
        try b.core.begin(b.sequence, p.site, p.bytes, p.chunk, rx, rx_key);
        if (b.trace) |tr| tr.record(.bulk_ready_posted, p.trace_seq, p.site, p.bytes, 0);
        var ready: usize = if (direct) p.chunks else 0;
        var uploaded: u64 = 0;
        var last_ready = clock();
        const progress_start = last_ready;
        while (!b.core.done()) {
            if (!direct) while (ready < p.chunks and try b.ready[ready].done()) {
                ready += 1;
                last_ready = clock();
            };
            const old_next = b.core.next;
            const old_sent = b.core.sent;
            const old_received = b.core.received;
            const old_peer = b.core.peer != null;
            try b.core.progress(ready, tx, tx_key);
            if (b.trace) |tr| {
                if (!old_peer and b.core.peer != null) tr.record(.bulk_peer_ready, p.trace_seq, p.site, p.bytes, 0);
                for (old_next..b.core.next) |k| tr.record(.bulk_write_posted, p.trace_seq, p.site, @min(p.chunk, p.bytes - k * p.chunk), @intCast(k));
                for (0..p.chunks) |k| {
                    const bit = @as(u64, 1) << @as(u6, @intCast(k));
                    const len = @min(p.chunk, p.bytes - k * p.chunk);
                    if ((b.core.sent & ~old_sent) & bit != 0) tr.record(.bulk_send_done, p.trace_seq, p.site, len, @intCast(k));
                    if ((b.core.received & ~old_received) & bit != 0) tr.record(.bulk_recv_done, p.trace_seq, p.site, len, @intCast(k));
                }
            }
            if (!direct) {
                for (0..p.chunks) |k| {
                    const bit = @as(u64, 1) << @as(u6, @intCast(k));
                    if (b.core.received & bit != 0 and uploaded & bit == 0) {
                        const off = k * p.chunk;
                        const len = @min(p.chunk, p.bytes - off);
                        try gpu.uploadPinned(b.d, b.copy, dst + off, b.rx.?.host.bytes[off..][0..len]);
                        uploaded |= bit;
                    }
                }
                if (ready < p.chunks and clock() -| last_ready > b.gpu_wait_ns) return error.Timeout;
            }
            std.atomic.spinLoopHint();
        }
        b.progress_loop_ns += clock() -| progress_start;
        if (!direct) {
            try b.uploaded.record(b.copy);
            b.upload_pending = true;
            try stream.wait(b.uploaded);
            b.copied_bytes += 2 * p.bytes;
        }
        b.gathers += 1;
        b.bytes += p.bytes;
        b.end_ns += clock() -| start;
        if (b.trace) |tr| tr.record(.bulk_done, p.trace_seq, p.site, p.bytes, 0);
    }

    pub fn abort(b: *Bulk) void {
        b.core.stop.store(true, .release);
        b.wake();
        b.notify();
    }

    /// Called before the first communication allocation is freed, including initialization failure.
    pub fn quiesce(b: *Bulk) void {
        if (b.closed) return;
        b.abort();
        if (b.worker) |th| {
            th.join(); // CQ ownership ends before QP destruction, deregistration or GPU-buffer release.
            b.worker = null;
        }
        b.n.stopQp();
        b.copy.synchronizeFor(2 * std.time.ns_per_s) catch {
            std.log.err("bulk_rdma copy stream did not drain during shutdown", .{});
        };
        for (b.regions[0..b.region_count]) |r| {
            _ = b.n.api.ibv_dereg_mr(r.mr);
            _ = b.hsa.?.close_buf(r.fd);
        }
        b.region_count = 0;
        if (b.tx_mr) |mr| {
            _ = b.n.api.ibv_dereg_mr(mr);
            b.tx_mr = null;
        }
        if (b.rx_mr) |mr| {
            _ = b.n.api.ibv_dereg_mr(mr);
            b.rx_mr = null;
        }
        b.n.close();
        b.closed = true;
    }

    pub fn close(b: *Bulk) void {
        b.quiesce();
        const idle = if (b.copy.synchronizeFor(2 * std.time.ns_per_s)) |_| true else |_| false;
        if (idle) {
            if (b.tx) |*p| p.deinit();
            if (b.rx) |*p| p.deinit();
        } // never free a pinned region still referenced by a GPU DMA
        b.producer.deinit();
        if (b.producer2) |*e| e.deinit();
        b.uploaded.deinit();
        for (&b.ready) |*e| e.deinit();
        b.copy.deinit();
        b.control_tx.deinit();
        b.control_rx.deinit();
        if (b.hsa) |*h| h.lib.close();
        b.verbs.close();
        std.log.info("bulk_rdma_totals rank={d} mode={s} gathers={d} payload_bytes={d} copied_bytes={d} registrations={d}", .{ b.core.rank, @tagName(b.settings.mode), b.gathers, b.bytes, b.copied_bytes, b.registrations });
        // Progress-loop wall overlaps GPU work/copies and peer waiting. These are nested observations,
        // not mutually exclusive critical-path components, and must never be added to GPU trace durations.
        std.log.info("bulk_rdma_timing rank={d} end_ns={d} producer_wait_ns={d} previous_upload_wait_ns={d} progress_loop_ns={d} registration_ns={d} data_doorbells={d} peer_health_checks={d}", .{ b.core.rank, b.end_ns, b.producer_wait_ns, b.previous_upload_wait_ns, b.progress_loop_ns, b.registration_ns, b.core.doorbells, b.core.peer_checks });
        if (b.settings.inflight == 2) std.log.info("bulk_rdma_queue doorbells={d} send_completions={d}", .{ b.queue.doorbells, b.queue.completions });
        std.log.info("bulk_rdma_producer_poll queries={d} pause_us={d} pause_calls={d}", .{ b.gpu_wait_queries, b.settings.producer_poll_us, b.producer_pause_calls });
        const gpa = b.gpa;
        gpa.destroy(b);
    }
};

test {
    _ = @import("rdma_bulk_core.zig");
    _ = @import("rdma_bulk_test.zig");
}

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

test "background worker failure is monotonic across reusable command completion states" {
    var b: Bulk = undefined;
    b.settings = .{ .mode = .rdma_dmabuf, .progress = .worker, .inflight = 2 };
    b.worker_error = .init(0);
    b.worker_state = .init(1);
    try std.testing.expect(b.failure() == null);
    b.setFailure(error.Mismatch);
    try std.testing.expectEqual(error.Mismatch, b.failure().?);
    b.worker_state.store(0, .release);
    b.setFailure(error.Timeout);
    try std.testing.expectEqual(error.Mismatch, b.failure().?);
    b.worker_error = .init(0); // an independent successful one-ticket transport
    b.worker_state.store(2, .release);
    try std.testing.expect(b.failure() == null);
}

test "producer pacing is bounded and only available to direct workers" {
    try (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .producer_poll_us = 25 }).validate();
    try std.testing.expectError(error.BadSetting, (Settings{ .producer_poll_us = 25 }).validate());
    try std.testing.expectError(error.BadSetting, (Settings{ .mode = .rdma_dmabuf, .progress = .worker, .producer_poll_us = 101 }).validate());
}
