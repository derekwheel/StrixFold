# Cumulative DMA-BUF gains

Approved scope: whole-engine optimization with direct DMA-BUF enabled; retain repeatable small speedups and separately qualified CPU/memory savings. Compute variants may satisfy the existing validated numerical contracts; payload bytes, Engram row data, weights and quantization remain exact.

Worktree: `~/tfp/prefill-optimization/worktrees/dmabuf-all-gains`, branch `perf/dmabuf-all-gains`, from local `jmejiaperez` d89af49. Active recovery baseline is the captured6f2c542 DMA-on service. Original source/local patches, model, cache and deployment links are protected.

Sequence:

1. Poll0/10/25 microseconds: AB then BA, six paired measurements per workload; retain efficiency under <=2% TTFT/prefill regressions, >=98% decode throughput and <=105% mixed decode gap.
2. Optional `TF_COLL_BULK_PRODUCER_FENCE=host_signal`: 576B coherent mapped host allocation (eight region words for the tiled build), cache-line-separated full64bit generations, GPU system-release marker after the retained producer event, CPU acquire observation and <=1ms driver-error query cadence. Marker memory is freed only after its last GPU streams drain. Default remains `event`; only direct worker/two-ticket mode is supported.
3. Partial producers with1/2/4tiles: row ranges in final attention projection/MoE combine, unchanged chunk positions, two existing ZIP buffers, separate RX reuse and TX prefix readiness. Only ready bytes may post; consumers wait for every completion. Test geometry2MiB/window8,4/4,8/2 only after tiling benefit.
4. Checked GU64k6 register layout: real engine verification of the measured~1.1% kernel gain. Dense split-K2 only for qualifying FP32-outputk10/m256, rows>=512, Kmultiple256 and <=128MiB scratch; restore and reproduce the frozen independent oracle before arithmetic-reordering qualification.
5. Original-row Engram task stealing: optional unclaimed four-gram leases, <=64rows/grant, one outstanding lease, auxiliary8 then16readers, local priority and immediate publication of local rows. Full generation/ID checks; no duplicate local/remote claim. Auxiliary payload budget128MiB/rank.

Statistics: pair matching inputs, bootstrap/t confidence with process/run clustering; six then12 then24 pairs if needed. Report speed, CPU seconds/token, memory and any sensor energy separately. No isolated gain is a production t/s claim. New-text first-look and warm-prefix classes stay separate; prompt cache tokens must be0. All raw first measurements are retained.

Qualification: both-rank GPU-produced patterns, odd lengths, two-slot wrap, delayed producers/consumers, abort/peer loss; then exact token/logit controls for exact variants. Numerical variants must pass existing frozen bounds and quality/determinism/batch checks. Retained candidates undergo short p95 TTFT, mixed decode, C8, vision/tools/reasoning/DSpark, ZIP boundaries and private cache restart. Increase contexts131K/262K and beyond only after smaller improvements.

All private work uses independent20minute windows (15work+5recovery), >=8GiB available/rank and >=60seconds ready service between windows. Incremental resident allocation<=512MiB/rank, auxiliary lookup<=128MiB. Compile only offline on Andromeda; copy/hash-check artifacts on Vivian. No packages, kernel/firmware/network changes, NVMe replacement or production promotion.

Current (2026-12-06): producer prefixes, coherent markers, private atomic cadence controls and original-row leases are implemented on separate research branches. Immutable native e6ae547 (producer prefixes/cadence) and e38b42b (row leases) were built offline on Andromeda and copied/hash-verified, with full committed source snapshots unpacked on both machines. Original checkouts are preserved. See the investigation workspace reports/DMA-GAIN-RESULTS.md and raw results/receipts.

Two producer regions showed exact FP32/token outputs and positive effects in30/30 pairs across4K/8K/16K/32K/65K: approximately0.8–1.1% higher engine prefill throughput. This compares producer1 versus2 with direct DMA-BUF already enabled; it is not the earlier TCP→DMA gain. Further independent, shared-workload and cache/ZIP guards remain before retention. Four regions and link geometry are pending. No2000t/s or DGX Spark parity claim.

Polling25 reduced process CPU/token, but a controlled512-token shared p95 increased4.6%, so the CPU profile is unqualified. Marker and bank-rename engine screens showed no retained speed benefit. Row leases passed raw-byte and original4K-golden/full-vocabulary correctness; timing screens remain separate. Missing historical independent oracle blocks split-K arithmetic qualification. No production default or deployment changed.
