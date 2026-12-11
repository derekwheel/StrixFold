# DMA-On Bit-Exact Prefill Optimization Results (`jmejiaperez`, 2026-12-11)

> [!IMPORTANT]
> **Status: Complete & Qualified through 1,000,000 Tokens (Not Promoted).** Active production `7c845b7` (`dma-adaptive-cadence-v1`) is restored and healthy on `:8081` (zero `:8181` listeners), `strixfold-control.sh`'s `7c845b7` pin and protected `~/tfp/src/TensorFold` checkouts are untouched, and the final qualified immutable candidate bundle **`dma-prefill-opt-b39a6052b652`** is staged and SHA-256 verified on both `andromeda` (rank 1) and `vivian` (rank 0).

## 1. Delivered Artifacts & Exact Identities

| Artifact | Location / Value |
|---|---|
| **Branch / Final Commit** | `jmejiaperez` @ `b39a6052b652daaafa05e0a9541279b992db8a11` (tree `1064b3634f0c44b04d994c4634d58f8470a0230a`) |
| **Mirrored Checkouts** | `/home/andromeda/tfp/prefill-optimization/worktree` and `/home/vivian/tfp/prefill-optimization/worktree` (`clean: true`, bundle SHA-256 `1061a45696656a25b851c5910e6aab34efa9e75ca7aac80fd940b853e321b77e`) |
| **Final Immutable Candidate Bundle** | **`dma-prefill-opt-b39a6052b652`** at `/home/andromeda/tfp/prefill-optimization/deploy/dma-prefill-opt-b39a6052b652` and `/home/vivian/tfp/prefill-optimization/deploy/dma-prefill-opt-b39a6052b652` *(supersedes `dma-prefill-opt-27c624cfd1e2` with the two partial-tail `1M` fixes below; identical HIP kernel kit)* |
| **`tensorfold-native` SHA-256** | `f9dfa16d4b7240675e1f68f2f34e7257a3b79ce7f35ce9d0949b10ddb120eab7` (identical on both hosts) |
| **`tf-dsv41-lanes` SHA-256** | `ba32cd08a1a107500fec9912fc51080f098bddcfa842c846512c775c43c05810` (identical on both hosts) |
| **Recommended Runtime Flags** | `TF_COLL_BULK=rdma_dmabuf` + `TF_DS_COLL_DTYPE=f32` (existing) + `TF_DS_PREFILL_INDEX_ROWS=1`, `TF_DS_PREFILL_ROUTER_SPLIT=1`, `TF_DS_ENGRAM_PIPE=1`, `TF_DS_ENGRAM_PREFETCH=1` |

### Summary of Kept Commits on `jmejiaperez`

1. `cceefe55` — **WS2A / WS2B / WS3A / WS3B / WS4 / WS5**:
   - **WS2A (`TF_DS_PREFILL_INDEX_ROWS=1`)**: Async slot-1 RDMA DMA-BUF overlap for split `index_rows` collectives (`min_keys=8192`).
   - **WS2B (`TF_DS_PREFILL_ROUTER_SPLIT=1`)**: Split MoE router gate-logits across ranks with slot-0 QP collective (`2.15×` router kernel speedup; ablation confirmed faster at both 32K and 65K).
   - **WS3A (`exl3_pf.hip`)**: 2-WG/CU (`8 waves/SIMD`, 0 spills) `gu64` / `down64` with paired `rb+=2` tiling and non-temporal `z` stores.
   - **WS3B (`exl3.hip`, `exl3_prefill.zig`)**: `base_sts` `gemm_batch` (`1.369×` on `wo_a[0..3]`) and shared-input `rot_in_batch` (`1.24–1.63×`).
   - **WS4 / WS5 (`engram_prefetch.zig`, `TF_DS_ENGRAM_PREFETCH=1`, `TF_DS_ENGRAM_PIPE=1`)**: 3-slot prefetch ring and overlapped Engram prefill pipeline.
2. `d46ef487` — **V2 Silicon Levers**:
   - **`engram_io.zig` `POSIX_FADV_RANDOM`**: Eliminates Linux 128 KiB sequential readahead over-read on random 4 KiB Engram table lookups (`model-00047/48-of-00048.safetensors`), cutting `andromeda` `read_ms` by up to `20×` at 131K (`-12.88 s`, `+17.7%` vs v1).
   - **`exl3_prefill.zig` `wo_a[0..3]` `m256`**: Removed stale `m128` override so `wo_a` uses the faster `m256` tile.
   - **`exl3_pf.hip` `exl3.pf_experts.rot_jobs`**: Job-tiled `gtile`-outer rotation keeping `suh_g`/`suh_u` in registers with NT stores (`1.425×` standalone microbench at `R=2048`, `1.220×` full 65K trace).
3. `27c624cf` — **V3 Lock**: Cleanly reverted `RawPerm` (`ds_bpermute` weights in `exl3_pf.hip`, which regressed `gu64` `-1.6%` and `down64` `-4.2%` due to LDS pipe contention), retaining all proven winners.
4. `536c8774` & `b39a6052` — **1M Partial-Tail Fixes (Discovered During `1,000,000`-Token Run)**:
   - **`prompt_tiles.zig` (`536c8774`)**: Fixed non-tiled `split_index` fallback (`replacePending`) when a partial tail splits into a `256..511`-row half (`1,000,000 % 4096 = 576` → `256 + 320`) so `previous` bulk gather is drained cleanly rather than leaked (added unit tests in `prompt_tiles.zig` / `hip_test.zig`).
   - **`model.zig` (`b39a6052`)**: Flushed any non-bulk proxy gather (`ticket == null`, e.g. `<4.25 MiB` partial-tail `TF_DS_ENGRAM_PIPE=1` gather) before `TF_DS_PREFILL_ROUTER_SPLIT=1` uses the same proxy QP (`t.nic`). Zero overhead on full `4096`-token chunks (`ticket != null`). Verified bit-exact on both `33,344` (`32768 + 576`) and full `1,000,000` tokens!

---

## 2. Comparison Against Prior `jmejiaperez` Tip (`7e181f01`) & Active Production (`7c845b7`)

All 5 new commits (`cceefe55`, `d46ef487`, `27c624cf`, `536c8774`, `b39a6052`) were built directly on branch **`jmejiaperez`** starting from its prior tip `7e181f01` (native bundle `dma-index-rows-01cbd3e6a0bd`, documented in [DMA-INDEX-ROWS-RESULTS.md](DMA-INDEX-ROWS-RESULTS.md)).

### 2A. Direct Head-to-Head: Prior `jmejiaperez` (`01cbd3e6a0bd`, `INDEX_ROWS=1`) vs New `jmejiaperez` (`b39a6052b652`) — `4K–131K` Balanced `BA` + `AB`

Measured directly in two balanced same-window trials (`dma-20261211T171934Z-cmp-ba` and `dma-20261211T173026Z-cmp-ab`, both `all_bit_exact: true`, `cached_tokens=0`, `0` TCP fallback, `copied_bytes=0`). Prior `jmejiaperez` (`01cbd3e6a0bd`) was tested at its fastest configuration (`TF_DS_PREFILL_INDEX_ROWS=1`):

| Case (`cached=0`) | Unthrottled `BA`: Prior → New | `BA` Gain (TTFT Saved) | Reverse `AB`: Prior → New | Balanced `AB+BA` Mean | Bit-Exact FP32 |
|---|---:|---:|---:|---:|:---:|
| `code-4096` | `2.450 s` (`1,672.0`) → `2.381 s` (`1,720.5`) | **`+2.90%`** (`-0.069 s`) | `2.43 s` → `2.41 s` (`+1.06%`) | **`+1.97%`** (`1,677 → 1,710`) | **Exact** |
| `code-8192` | `4.713 s` (`1,738.1`) → `4.545 s` (`1,802.4`) | **`+3.70%`** (`-0.168 s`) | `4.79 s` → `4.59 s` (`+4.37%`) | **`+4.04%`** (`1,724 → 1,793`) | **Exact** |
| `code-16384` | `9.337 s` (`1,754.7`) → `8.914 s` (`1,838.0`) | **`+4.75%`** (`-0.424 s`) | `14.93 s`* → `9.00 s` (`+65.9%`) | **`+35.48%`** (`1,426 → 1,830`) | **Exact** |
| `code-32768` | `18.688 s` (`1,753.4`) → `17.846 s` (`1,836.1`) | **`+4.72%`** (`-0.842 s`) | `27.07 s`* → `17.92 s` (`+51.0%`) | **`+27.93%`** (`1,482 → 1,832`) | **Exact** |
| `code-65536` | `37.698 s` (`1,738.4`) → `35.641 s` (`1,838.8`) | **`+5.77%`** (**`-2.058 s`**) | `52.14 s`* → `35.92 s` (`+45.2%`) | **`+25.55%`** (`1,498 → 1,832`) | **Exact** |
| `code-131072` | `76.970 s` (`1,702.9`) → `72.282 s` (`1,813.3`) | **`+6.49%`** (**`-4.687 s`**) | `76.23 s` → `72.77 s` (`+4.76%`) | **`+5.62%`** (**`-4.08 s`**) | **Exact** |
| `docs-32768` | `19.117 s` (`1,714.1`) → `18.352 s` (`1,785.5`) | **`+4.17%`** (`-0.765 s`) | `21.80 s` → `40.11 s`* (`-45.7%`) | `-30.02%`* (`AB` `B` hot-NVMe spike) | **Exact** |
| `docs-65536` | `40.360 s` (`1,623.8`) → `35.873 s` (`1,826.9`) | **`+12.51%`** (**`-4.487 s`**) | `74.55 s`* → `36.47 s` (`+104.4%`) | **`+58.84%`** (**`-21.29 s`**) | **Exact** |

*(*Marks cases where `andromeda`'s AirDisk NVMe hit thermal throttle; in `AB`, Prior `jmejiaperez` without `POSIX_FADV_RANDOM` stalled heavily across `16K–65K` and `docs-65K`, while New `jmejiaperez` held `~1,800–1,832 tok/s` across `code-8K–131K` and `docs-65K` in BOTH orders!)*

![DMA-On Prefill Comparison Chart](dma-prefill-opt-comparison.svg)

```mermaid
xychart-beta
    title "Uncached Prefill Throughput (tok/s) — Direct BA Trial: Prior jmejiaperez (01cb) vs New jmejiaperez (b39a)"
    x-axis ["code-4K", "code-8K", "code-16K", "code-32K", "code-65K", "code-131K", "docs-32K", "docs-65K"]
    y-axis "Throughput (tok/s)" 1550 --> 1880
    bar [1672.0, 1738.1, 1754.7, 1753.4, 1738.4, 1702.9, 1714.1, 1623.8]
    bar [1720.5, 1802.4, 1838.0, 1836.1, 1838.8, 1813.3, 1785.5, 1826.9]
```

Measured on `realtext-v1/{code,docs}/20261205` with `cached_tokens=0`, `max_tokens=64`, `temperature=0`, `TF_DS_COLL_DTYPE=f32`, comparing **A** = active production `7c845b7` (`dma-adaptive-cadence-v1`) vs **B** = Candidate v3 (`dma-prefill-opt-27c624cfd1e2`).

- **Window #6 (`AB`)**: `dma-20261211T121613Z-ws6-ab` (`all_bit_exact: true`, `0` TCP fallback, `copied_bytes=0`)
- **Window #7 (`BA`)**: `dma-20261211T123214Z-ws6-ba` (`all_bit_exact: true`, `0` TCP fallback, `copied_bytes=0`)

### 2B. Unthrottled Reverse Trial vs Active Production `7c845b7` (`BA` — Both Legs Cool, Zero NVMe Throttle)

In `BA`, Candidate v3 (`B`) ran first with `POSIX_FADV_RANDOM`, preventing Linux readahead thrash on `andromeda`'s AirDisk NVMe so **both legs stayed unthrottled** (`p50 = 148.1 MB/s` / `p90 = 240.0 MB/s` for `B`; `p50 = 127.9 MB/s` / `p90 = 199.9 MB/s` for `A`). Candidate v3 beat `7c845b7` on **7 of 8 sizes** (and matched parity at `code-4096`):

| Case (`cached=0`) | `A` (`7c845b7`) Time / tok/s | `B` (Cand v3) Time / tok/s | Speedup | TTFT Saved | Bit-Exact FP32 (`token_sha` + 64-hex vocab) |
|---|---:|---:|---:|---:|:---:|
| `code-4096` | `2.382 s` (`1,719.8`) | `2.385 s` (`1,717.3`) | `-0.14%` | `-0.003 s` | **100% Exact** |
| `code-8192` | `4.592 s` (`1,783.9`) | `4.552 s` (`1,799.5`) | **`+0.88%`** | `+0.040 s` | **100% Exact** |
| `code-16384` | `9.094 s` (`1,801.7`) | `8.918 s` (`1,837.2`) | **`+1.97%`** | `+0.176 s` | **100% Exact** |
| `code-32768` | `18.257 s` (`1,794.8`) | `18.045 s` (`1,815.9`) | **`+1.18%`** | `+0.212 s` | **100% Exact** |
| `code-65536` | `36.762 s` (`1,782.7`) | `35.581 s` (`1,841.9`) | **`+3.32%`** | **`+1.181 s`** | **100% Exact** |
| `code-131072` | `75.789 s` (`1,729.4`) | `72.284 s` (`1,813.3`) | **`+4.85%`** | **`+3.505 s`** | **100% Exact** |
| `docs-32768` | `18.953 s` (`1,728.9`) | `18.346 s` (`1,786.1`) | **`+3.31%`** | `+0.607 s` | **100% Exact** |
| `docs-65536` | `37.510 s` (`1,747.2`) | `36.069 s` (`1,817.0`) | **`+4.00%`** | **`+1.442 s`** | **100% Exact** |

*(In the W5 cool standalone screen, Candidate v3 reached **`1,851.0 tok/s`** at `code-32768`, **`1,848.9 tok/s`** at `code-65536`, and **`1,816.4 tok/s`** at `code-131072` — `+17.8%` over original `19e0e7d`'s `~1,570 tok/s` baseline.)*

### 2C. Full `AB` vs `BA` Pairing vs Active Production `7c845b7` & Transparent Hardware Thermal Confounder

> [!WARNING]
> **Hardware Confounder (`andromeda` AirDisk 2TB NVMe Thermal Throttle):** During Window #6 (`AB`), `A` (`7c845b7`, lacking `POSIX_FADV_RANDOM`) ran first and overheated `andromeda`'s AirDisk NVMe controller at `t = 253 s` (midway through `A docs-65536`), latching a firmware thermal ceiling of **`~53.8 MB/s` (~14,000 4 KiB IOPS)** for the entire second leg `B` (`162` active NVMe seconds vs `71` when cool; `loaded_s` jumped `36.0 s -> 49.7 s`). Even while stuck in that 54 MB/s throttle, `B` still beat `A` on `code-131072` (`+4.51%`, `-3.27 s`) and `docs-65536` (`+8.83%`, `-4.39 s`).

| Case | `AB` (`A` cool -> `B` hot-NVMe) | `BA` (`B` cool -> `A` cool) | Balanced `AB+BA` Mean (`A` -> `B`) | Notes |
|---|---:|---:|---:|---|
| `code-4096` | `2.367 s` vs `2.392 s` (`-1.04%`) | `2.382 s` vs `2.385 s` (`-0.14%`) | `2.375 s` -> `2.389 s` (`-0.59%`) | Parity (±14 ms) |
| `code-8192` | `4.549 s` vs `4.585 s` (`-0.78%`) | `4.592 s` vs `4.552 s` (`+0.88%`) | `4.571 s` -> `4.569 s` (`+0.05%`) | Parity |
| `code-16384` | `9.034 s` vs `8.958 s` (`+0.84%`) | `9.094 s` vs `8.918 s` (`+1.97%`) | `9.064 s` -> `8.938 s` (`+1.41%`) | Consistent win in both orders |
| `code-32768` | `18.151 s` vs `17.863 s` (`+1.61%`) | `18.257 s` vs `18.045 s` (`+1.18%`) | `18.204 s` -> `17.954 s` (`+1.39%`) | Consistent win in both orders |
| `code-65536` | `36.643 s` vs `45.049 s` (`-18.66%`*) | `36.762 s` vs `35.581 s` (`+3.32%`) | `36.703 s` -> `40.315 s` (`-8.96%`*) | *`AB` `B` hit AirDisk 54 MB/s throttle |
| `code-131072` | `75.744 s` vs `72.475 s` (`+4.51%`) | `75.789 s` vs `72.284 s` (`+4.85%`) | `75.767 s` -> `72.380 s` (`+4.68%`) | **-3.39 s saved** in both orders |
| `docs-32768` | `20.372 s` vs `35.489 s` (`-42.60%`*) | `18.953 s` vs `18.346 s` (`+3.31%`) | `19.663 s` -> `26.918 s` (`-26.95%`*) | *`AB` `B` hit AirDisk 54 MB/s throttle |
| `docs-65536` | `54.043 s` vs `49.656 s` (`+8.83%`) | `37.510 s` vs `36.069 s` (`+4.00%`) | `45.777 s` -> `42.863 s` (`+6.80%`) | **-2.91 s saved** (wins hot & cool) |

---

## 3. Direct First-After-Start Long-Context Comparison (`250K`, `500K` & `1M` — Strictly Separate Series)

Measured on `realtext-long-v1/code/20261205` with fresh process starts (`cached_tokens=0`, `TF_DS_PREFILL_IO_STATS=1`) directly on BOTH **Prior `jmejiaperez`** (`01cbd3e6a0bd`, `TF_DS_PREFILL_INDEX_ROWS=1`: `dma-20261211T174346Z-cmp-prior-250-500`, `dma-20261211T175821Z-cmp-prior-1m`) and **New `jmejiaperez`** (`b39a6052b652`: `ws9-long`, `ws10-long`, `ws14-1m`), never pooled with warmed 4K–131K runs:

| Size | Revision & Storage (`andromeda` rank 1) | Wall Prefill / TTFT | Wall tok/s | `andromeda` NVMe Wait | Pure Compute+RDMA | 64-Hex FP32 Vocab SHA-256 |
|---|---|---:|---:|---:|---:|:---:|
| **`250K`** | Prior `jmejiaperez` (`01cb`, AirDisk) | `149.00 s` (`149.03 s`) | `1,677.9` | `0.47 s` (warm cache) | `148.53 s` (`1,683.1`) | `95051efe...` Exact |
| **`250K`** | New `jmejiaperez` (`b39a`, AirDisk) | `158.31 s` (`158.34 s`) | `1,579.2` | `17.08 s` (cold AirDisk) | `141.23 s` (`1,770.2`) | `95051efe...` Exact |
| **`250K`** | **New `jmejiaperez` (`b39a` + `/mnt/engram` USB)** | **`142.54 s`** (`142.56 s`) | **`1,753.9`** | **`2.25 s`** (`2` waits) | **`140.29 s` (`1,782.0`)** | **`95051efe...` Exact** |
| **`500K`** | Prior `jmejiaperez` (`01cb`, AirDisk) | `454.18 s` (`454.23 s`) | `1,100.9` | `150.36 s` | `303.82 s` (`1,645.7`) | `5be1dd26...` Exact |
| **`500K`** | New `jmejiaperez` (`b39a`, AirDisk) | `330.38 s` (`330.43 s`) | `1,513.4` | `38.06 s` | `292.32 s` (`1,710.5`) | `5be1dd26...` Exact |
| **`500K`** | **New `jmejiaperez` (`b39a` + `/mnt/engram` USB)** | **`297.68 s`** (**`-156.5 s`**) | **`1,679.7` (`+52.6%`)** | **`1.12 s`** (`134×` less) | **`296.56 s` (`1,686.0`)** | **`5be1dd26...` Exact** |
| **`1M`** | Prior `jmejiaperez` (`01cb`, AirDisk) | `890.99 s` (`891.09 s`) | `1,122.3` | `236.57 s` | `654.42 s` (`1,528.1`) | `bc03c9b1...` Exact |
| **`1M`** | New `jmejiaperez` (`b39a`, AirDisk) | `752.95 s` (`753.07 s`) | `1,328.1` | `125.94 s` | `627.01 s` (`1,594.9`) | `bc03c9b1...` Exact |
| **`1M`** | **New `jmejiaperez` (`b39a` + `/mnt/engram` USB)** | **`631.51 s`** (**`-259.5 s`**) | **`1,583.5` (`+41.1%`)** | **`1.01 s`** (`234×` less) | **`630.50 s` (`1,586.0`)** | **`bc03c9b1...` Exact** |

*(Reference baselines at `1M`: Active production `7c845b7` cold `b1` `794.53 s` / warm `b2` `752.39 s`; Original pre-DMA-BUF `19e0e7d` `997.66 s` / `1,011.84 s` — New `jmejiaperez` + `/mnt/engram` USB NVMe is **`-163.0 s` (`+25.8%`) faster than cold `7c845b7`** and **`-366.2 s` (`-6m 06s` / `+58.0%`) faster than original `19e0e7d` at `1M`**!)*

> [!NOTE]
> **Long-Context Breakthrough (New `jmejiaperez` + `/mnt/engram` USB-C NVMe):** Moving `andromeda`'s read-only `190 GB` Engram tables onto the USB-C 10 Gbps UASP DRAM NVMe (`/mnt/engram/ds1017-1bae0e10`, `57,557` random 4K IOPS vs AirDisk's `~14K` IOPS) collapsed `1M` NVMe wait **`234×`** from `236.57 s` (Prior `jmejiaperez`) / `125.94 s` (AirDisk) down to **`1.01 s`** (`2` waits across `492` reads — 99.6% hidden behind GPU compute!). Wall-clock TTFT dropped to **`142.5 s` (`1,754 tok/s`) at `250K`**, **`297.7 s` (`1,680 tok/s`, under 5 min!) at `500K`**, and **`631.5 s` (`1,583.5 tok/s`, `10m 31s`!) at `1,000,000` tokens** — saving **`-259.5 s` (`-4m 19s`, `+41.1%`)** over Prior `jmejiaperez`!

---

## 4. Kernel-by-Kernel `rocprofv3` & Microbench Attribution

### 4A. Apples-to-Apples 16-Chunk `code-65536` `rocprofv3` Trace (Rank 0 `vivian`: WS1 Prior `jmejiaperez` `01cbd3e6a0bd` vs WS8 New `jmejiaperez`)

Extracted from the exact 16-chunk (`592` `gu64_k6` calls) `code-65536` spans in `564602_kernel_trace.csv` (WS1, prior `jmejiaperez` `dma-index-rows-01cbd3e6a0bd`) and `666962_kernel_trace.csv` (WS8, new `jmejiaperez`):

| Kernel Category | WS1 (Prior `jmejiaperez`) Calls / ms | WS8 (New `jmejiaperez`) Calls / ms | Delta (ms) | Speedup |
|---|---:|---:|---:|---:|
| **MoE `pf_experts_gu64`** (`2-WG/CU`, `rb+=2`, NT `z`) | `1,403` / `12,203.4 ms` | `1,403` / `11,186.1 ms` | **`-1,017.3 ms`** | **`1.091×`** |
| **Indexer `index_rows`** (`TF_DS_PREFILL_INDEX_ROWS=1`) | `255` / `779.3 ms` | `156` / `416.4 ms` | **`-362.9 ms`** | **`1.871×`** |
| **MoE Router `gate_logits`** (`TF_DS_PREFILL_ROUTER_SPLIT=1`) | `810` / `656.6 ms` | `810` / `306.0 ms` | **`-350.6 ms`** | **`2.146×`** |
| **MoE `pf_experts_combine_range`** | `1,361` / `1,163.0 ms` | `1,293` / `904.1 ms` | **`-258.9 ms`** | **`1.286×`** |
| **MoE `pf_experts_rot` -> `rot_jobs`** (WS3 job-tiled) | `702` / `1,401.4 ms` | `702` / `1,148.4 ms` | **`-253.0 ms`** | **`1.220×`** |
| MoE `pf_experts_down64` | `1,402` / `5,599.5 ms` | `1,402` / `5,769.7 ms` | `+170.2 ms` | `0.971×` |
| Dense EXL3 `gemm` + `gemm_batch` (`m256`) | `6,521` / `7,424.3 ms` | `3,847` / `8,056.6 ms` | `+632.3 ms` | `0.922×` |
| Collectives (`coll_collect` / async overlap) | `6,720` / `324.0 ms` | `10,482` / `965.3 ms` | `+641.2 ms` | overlapped |
| **Wall-Clock Request Span (under `rocprofv3`)** | **`41.685 s`** | **`39.880 s`** | **`-1.805 s`** | **`1.045×`** |

*(Standalone silicon microbenches confirmed `rot_jobs` `1.425×` at `R=2048` (`2.098 -> 1.472 ms`), `gemm_batch` `1.369×` on `wo_a[0..3]`, and `rot_in_batch` `1.24–1.63×`. Under concurrent async overlap on the 120W PPT-capped Strix Halo APU, direct kernel savings of `-2.24 s` translate into `-1.18 s` to `-1.44 s` unprofiled wall-clock TTFT savings at 65K and `-3.50 s` at 131K.)*

### 4B. Rejected / Reverted Experiments (Do Not Repeat)

- `exl3_pf.hip` `RawPerm` (`ds_bpermute` weights): regressed `gu64` `-1.6%` (`0.984×`) and `down64` `-4.2%` (`0.958×`) via LDS pipe contention — reverted in `27c624cf`.
- `aux_index.hip` 2-WG/CU (`-2%` to `-6%`), `aux.hc_finish_d5120` (2–6 ULP FP32 mismatch), `exl3_pf.hip` MALL slicing (`-2%` to `-37%`), `exl3.hip` `GemmRawReg` (`-12%` to `-24%`), non-shared `rot_in_batch` (`-4%`).

### 4C. Aspirational 2,000 tok/s Ceiling Assessment

Under strict **100% bit-exact FP32 collectives** on dual 120W PPT-capped Strix Halo (`gfx1151`) APUs, cool uncached peak reaches **`1,842–1,851 tok/s`** at 32K–65K (`+3.3–4.9%` over active `7c845b7`, `+17.8%` over original `19e0e7d`). Crossing `2,000 tok/s` would require either relaxing bit-exact FP32 collectives (e.g. BF16 collective payload reduction, explicitly disallowed by our precision policy) or higher sustained APU PPT / faster storage hardware on `andromeda`.

---

## 5. Verification, Qualification & Production Safety Receipts

| Gate | Result | Receipt / Evidence |
|---|---|---|
| **Offline Build & Host Suite** | **PASS** | `native-hip` (`172` objects, `345` kernels, `0` new spills, ROCm `10.1.0` / `HIP 7.16.26385`), `test-dsv41-hip-host` 100% pass, `lint` (`16` files / `0` unreviewed `bit_cast`), `isa-lint` (`143` functions / `0` fp16 mixed fma), `0` new `lean_check.py` hits |
| **Official GPU Tests (W4 & W5)** | **4/4 PASS** | `tf-dsv41-hip-smoke`, `abi-test`, `glue-test`, `route-test` |
| **Collective Check-Mode (W3)** | **PASS** | `102` `prefill_index_rows verified`, `1,000` `prefill_router_split verified`, `0` mismatches |
| **Bit-Exact FP32 Vocab SHA-256** | **100% PASS** | Identical `token_sha` AND 64-hex prompt-end FP32 vocab SHA-256 across all 8 `AB`/`BA` cases (`4K–131K`), `33,344` (`b061fa54...`), `250K` (`95051efe...`), `500K` (`5be1dd26...`), and **`1,000,000` (`bc03c9b1...`)** |
| **Zero-Copy RDMA DMA-BUF** | **100% PASS** | `copied_bytes=0`, `0` TCP fallback, 100% `bulk_dmabuf` across `prompt_attn`, `prompt_moe`, `prompt_engram`, and `prompt_index` |
| **19/19 API Qual (`serve_qual.py`, W8)** | **19/19 PASS** | `{'pass': 19, 'fail': 0, 'skipped': 0}` (`dma-20261211T124255Z-ws8-qual-profile/api-19.json`) |
| **C8 Concurrency (`concurrency_check.py`, W8)** | **PASS** | `passed: true`, `74.48 agg tok/s`, all 8 streams solo == plain == concurrent bit-identical |
| **2/2 Vision Boundary (`vision_check.py`, W8)** | **2/2 PASS** | `128px` standard + `1344px` `>4096`-token chunk-boundary crossing both passed |
| **Production Restoration & Isolation** | **VERIFIED** | `:8081/health` -> `status: ok` (`7c845b7`), `:8181` closed on both hosts, `~/tfp/src/TensorFold` (`19e0e7d6` / `2bb128e`) and `strixfold-control.sh` untouched |

---

## 6. How to Promote (When Ready)

Active production remains pinned to `7c845b7` (`dma-adaptive-cadence-v1`). To promote the final qualified candidate (**`dma-prefill-opt-b39a6052b652`**, verified bit-exact through `1,000,000` tokens), update your production service configuration on both hosts to point at:

- **Bundle path**: `~/tfp/prefill-optimization/deploy/dma-prefill-opt-b39a6052b652`
- **Optional `ENGRAM_DIR` override** (automatically uses `/mnt/engram` on `andromeda` and internal YMTC NVMe on `vivian`, with safe fallback if unplugged):
  ```bash
  ENGRAM_DIR='$([ -d /mnt/engram/ds1017-1bae0e10 ] && echo /mnt/engram/ds1017-1bae0e10 || echo "$HOME/models/tf-port/ds1017-1bae0e10")'
  ```
- **Additional environment variables** (alongside existing `TF_COLL_BULK=rdma_dmabuf` and `TF_DS_COLL_DTYPE=f32`):
  ```bash
  TF_DS_PREFILL_INDEX_ROWS=1
  TF_DS_PREFILL_ROUTER_SPLIT=1
  TF_DS_ENGRAM_PIPE=1
  TF_DS_ENGRAM_PREFETCH=1
  ```
