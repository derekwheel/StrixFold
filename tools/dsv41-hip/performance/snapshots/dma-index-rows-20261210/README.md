# DMA-on index query-row experiment — 2026-12-10

Native source **01cbd3e6a0bdd803c25a28f2f16b8497e9236ce9**, after merged-source base **0500a666**.
Status: **implemented, off by default, compiled and host-tested; GPU/model/performance qualification pending**.
There is no new measured TTFT or tokens/s improvement. Original production 19e and current production 7c measurements are retained separately, unchanged.

The code divides eligible replicated score/top-k rows between TP2 ranks, retaining full-row query projections and exact integer selected indices. Three index layers before the candidate source qualify near 65K input positions with the current model. DMA-BUF gathers only the selected indices. Short prompts and unsupported score configurations retain the existing path. See [implementation and qualification](../../../DMA-INDEX-ROWS.md).

## Every validation attempt

| Attempt | Step | Outcome |
|---|---|---|
| 1 | native-hip | Build Summary: 33/33 steps succeeded |
| 2 | test-dsv41-hip-host | Stopped this build scope before editing resource declarations; serialize the large host/native compiler tasks and run latency probes after compiler dependencies. |
| 3 | test-dsv41-hip-host | Build Summary: 80/80 steps succeeded; 318/332 tests passed (14 skipped) |
| 4 | native-hip | Build Summary: 33/33 steps succeeded |
| 5 | test | Build Summary: 31/33 steps succeeded (1 failed); 496/498 tests passed (1 skipped, 1 failed) |
| 6 | native-hip | Build Summary: 33/33 steps succeeded |
| 7 | test-dsv41-hip-host | Build Summary: 80/80 steps succeeded; 324/338 tests passed (14 skipped) |
| 8 | test | Build Summary: 33/33 steps succeeded; 302/304 tests passed (2 skipped) |

Attempt 5's only failed test was a host-wake maximum of **5.32825 ms versus 5 ms** (p50 300 ns, p99 1.051766 ms). Its result is retained. Attempt 8 is a later source build, not a replacement for that failed observation. Final family host execution is 315 passed / 14 hardware skipped; the complete HIP host target totals 324 passed / 14 skipped. Counts do not include tests already cached by Zig. Attempt 1 exceeded a compiler scheduling estimate, then completed successfully; no build cgroup or production OOM occurred in this experiment. Attempt 2 was deliberately stopped before adjusting compiler scheduling declarations.

Builds and host tests ran sequentially under a **2 GiB hard / 1792 MiB soft cgroup, zero swap, two-core affinity, nice 19 / idle I/O**, with an 8 GiB MemAvailable floor. Compilation is CPU-only. GPU test executables were not executed. Device kernel source and arithmetic flags remain unchanged. The archived runner records the source commit/hash, command, return code, elapsed time and sampled memory. Large compiler dependencies precede host latency probes; thresholds are unchanged.

Python host checks: **63 passed** (test command and observed result in final-static.json); mocked branch controller passed; row-cache shell checks 10 passed. Static Zig formatting, Python parsing and Bash syntax passed. Recovery tests use temporary files and mocked lifecycle operations only. No service restart was executed.

## Artifacts and current service

The final immutable bundle is **dma-index-rows-01cbd3e6a0bd**, copied with SCP and verified on both hosts: 177 native files and 279 launcher files, plus matching source archive. Package SHA256 `d2afa1ee57753cf749c1ebdf6729af40339f5dd6d5eee44625d582b053f138c6`. Its qualified/activated fields remain false. The earlier 231539 bundle was superseded by the native-kernel eligibility restriction; neither was run. Later recovery/evidence changes are host tools and documentation, with identical native source.

The read-only after audit verifies, on each host, 225 original 19e native files, 178 current 7c native files, 177 candidate native files and 279 candidate launcher files. Both original PIDs, active configuration, original source branches/local patches, kernel manifests and public API capabilities match the before snapshot. No model, Engram, persistent cache or deployment symlink was changed. GPU-lock helpers were already absent and remain absent; a healthy API does not satisfy strict exclusive-window preflight.

An explicit production-interruption approval is required before the guarded captured 7c restart or private GPU/model tests. The recovery helper accepts only that known current build, snapshots the config privately, and reuses the independent watchdog. No raw configuration, credentials or restart/recovery logs are included here. The current controller pin remains 7c.

## Reproduction and acceptance

Use the archived validator against a clean isolated worktree and matching ROCm/Zig/Triton dependencies. The source README gives the bounded candidate-versus-control commands. First check index views and off-versus-check exact selected indices; then independently compare full FP32 vocabulary hashes and generated tokens in normal unsynchronized split mode. Require both ranks to report actual prompt_index bulk_dmabuf traffic, zero cached tokens, and no RDMA/GPU errors. Gate the merged-source control against 7c separately. AB/BA timing, context expansion, concurrency, decode, vision and cache tests remain pending. Check-mode timings must not be reported as speedups.

JSON receipts are machine-readable; raw logs are gzip-compressed. SHA256SUMS.json covers every archived file except itself.
