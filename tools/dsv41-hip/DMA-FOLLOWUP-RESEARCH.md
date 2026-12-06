# Remaining DMA-BUF research questions

These are follow-up candidates, not implemented or measured speedups. Current
producer overlap and CPU qualification are described in
[DMA-GAIN-IMPLEMENTATION.md](DMA-GAIN-IMPLEMENTATION.md).

## CQ progress when partial producers leave no work on the NIC

The worker keeps polling an active partial ticket even when no new network chunk
is GPU-ready. A future policy could distinguish outstanding NIC work from a ticket
waiting for its next GPU region, then compare bounded producer sleeps or CQ event
notifications. It must retain one CQ owner, progress/error deadlines and the
small-chunk busy-poll policy. Qualification must use producer2 directly; the
producer1 CPU saving cannot be assumed to compose.

The upstream [CQ notification API](https://man7.org/linux/man-pages/man3/ibv_req_notify_cq.3.html)
is one-shot. The [CQ event API](https://man7.org/linux/man-pages/man3/ibv_get_cq_event.3.html)
requires acknowledgement, and its example arms before draining to avoid missed
wakeups. Those APIs specify a correct protocol, not a latency advantage. CQ
channel creation, blocking, error handling and shutdown would need separate
pattern/fault and shared-latency tests. Retrieved2026-12-06; manual date2006-10-31,
upstream snapshot2026-08-04.

## PCIe relaxed ordering requires mechanism-specific capability proof

StrixFold currently registers bulk DMA-BUF regions in `rdma_bulk.zig:314` with
local-write and remote-write access, without the relaxed-ordering access flag.
Andromeda's installed `verbs.h:624` exposes the optional flag; lines2626–2633
explain that the ordinary MR wrapper may mask optional flags on an older kernel.
Consequently a successful call using a flag, by itself, is insufficient evidence
that a particular mechanism is active.

The upstream [MR API](https://man7.org/linux/man-pages/man3/ibv_reg_mr.3.html)
permits that flag for DMA-BUF registration. It changes write-after-write ordering
while preserving completion-based visibility. This is a contract to audit against
ticket reuse and READY/data/DONE operations, not a reason to remove GPU system
release or consumer fences. Retrieved2026-12-06; upstream snapshot2026-08-04.

NVIDIA's [24.07 feature history](https://networking-docs.nvidia.com/mlnxofedswum/24070610/changes-and-new-features-history)
describes generic PCIe relaxed ordering for ConnectX-4 and later, with firmware/
CPU conditions. Its older RSYNC entry also includes ConnectX-4. The separate
[DOCA3.6 PeerDirect page](https://networking-docs.nvidia.com/doca/archive/3-6-0/nvidia-peerdirect)
(last updated2026-11-16, retrieved2026-12-06) lists RSYNC for ConnectX-5 and later.
These are different generations and mechanisms of documentation; neither proves
support for this APU's DMA-BUF import path. Generic PCIe support, a PeerDirect
RSYNC callback and the actual verbs MR policy must be distinguished.

An unprivileged `lspci -vv` recheck confirms MT27700/mlx5_core, but capability
register details are access-denied. No setpci write, firmware/module change,
registration-policy change or relaxed-ordering benchmark was performed. Existing
known-pattern model/transport qualification remains for the tested strict policy.

## Priority

Current32K/65K samples show about95% GPU activity and12.7–13Gb/s verbs traffic per
direction, below the measured symmetric link bandwidth. Those are overlapping
observations, not pure compute/communication critical-path partitions. Changing
MR policy solely to raise isolated bandwidth has lower priority than proving a
remaining exposed wait. Selective signaling4/8 and constant-flight geometry
changes already failed to improve their measured controls; do not repeat them
without a new bottleneck hypothesis. Larger end-to-end gains will also require
expert/dense/index GPU work and workload-dependent original-table I/O research.
