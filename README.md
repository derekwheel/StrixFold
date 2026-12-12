# StrixFold

> **`jmejiaperez` (promoted live, `0a80194b`):** integrates orenaksakal's December 2026 source changes with our
> Mellanox 100 GbE RoCEv2 zero-copy DMA-BUF path, Round 1 & 2 bit-exact FP32 HIP prefill optimizations,
> `/mnt/engram` USB NVMe Engram staging, and the overhauled `/dashboard` Telemetry Command Center — fully qualified
> through **1,000,000 tokens** (`100%` bit-exact FP32, `copied_bytes=0`). See
> [DMA prefill optimization results](tools/dsv41-hip/DMA-PREFILL-OPT-RESULTS.md) and
> [upstream integration notes](tools/dsv41-hip/UPSTREAM-INTEGRATION.md).

[![Discord](https://img.shields.io/badge/Discord-StrixFold-5865F2?logo=discord&logoColor=white)](https://discord.gg/D4FgAJnKd9)
[![X](https://img.shields.io/badge/X-@Shoestring__Dev-000000?logo=x&logoColor=white)](https://x.com/Shoestring_Dev)

TensorFold for AMD Strix Halo: DeepSeek-V4.1-Flash on two Strix Halo boxes, split across both over plain USB4
networking.

This is a fork of [TensorFold](https://github.com/ashhart/TensorFold) by way of
[Bertholomus AI's DeepSeek fork](https://github.com/bertholomus/TensorFold). It adds an AMD HIP backend, kernels
written for Strix Halo (gfx1151), and tensor parallel across two boxes over their USB4 ports. On two Ryzen AI Max+ 395
machines it runs DeepSeek-V4.1-Flash at about 94% of the speed of two NVIDIA DGX Sparks on this fork's six-prompt
suite (the original StrixFold main benchmark was 72%), with the same output quality.

![One chat: 68.8 tokens per second for this fork, 52.8 for StrixFold main, against 13.3 for the previous engine and about 73 for two DGX Sparks](docs/img/one-chat.svg)

![Prompt reading: 1,880 tokens per second at 60K (1,797 at 10K; 86% of two DGX Sparks) for jmejiaperez Now vs 1,687 for the upstream USB4 fork, 1,543 for StrixFold main, about 270 for DwarfStar, and 2,180 for two DGX Sparks](docs/img/prompt-reading.svg)

![Several chats at once: StrixFold main from 52.8 to 108 tokens per second, this fork from 68.8 to 116.7](docs/img/several-chats.svg)

## Results

The table below preserves [orenaksakal’s published USB4 results](https://github.com/orenaksakal/StrixFold/commit/1a221753e3d335500e265542a8c7b51222f464b8) alongside **`jmejiaperez` Now** (`0a80194b`, 12 Dec 2026 — Mellanox 100 GbE RoCEv2 DMA-BUF, Round 1 & 2 bit-exact HIP prefill kernels, `/mnt/engram` USB NVMe) for **prompt reading and long-context TTFT**. Historical `19e0e7d → 7c845b7` baselines remain in [ORIGINAL-TO-CURRENT.md](tools/dsv41-hip/ORIGINAL-TO-CURRENT.md) and [LONG-CONTEXT-COMPARISON.md](tools/dsv41-hip/LONG-CONTEXT-COMPARISON.md).

| | One chat | Prompt reading | Eight chats at once | 1M prompt read (TTFT) |
|---|---:|---:|---:|---:|
| DwarfStar, the previous two-box engine (18 Oct 2026) | 13.3 tok/s | ~270 tok/s | | |
| This port, first run (19 Oct) | 20.6 tok/s | 829 tok/s | | |
| StrixFold main, USB4 (Oct–Nov 2026) | **52.8 tok/s** | **1,543 tok/s** *(11.6K)* | **108 tok/s** | **962 s** *(16m 02s · 1,071 tok/s)* |
| Upstream USB4 fork (orenaksakal, 10 Dec 2026) | **68.8 tok/s** | **1,687 tok/s** *(11.7K)* | **116.7 tok/s** | |
| **`jmejiaperez` Now (Mellanox RDMA DMA-BUF, 12 Dec 2026)** | | **1,880 tok/s** *(60K; 10K: 1,797)* | | **609 s** *(10m 09s · 1,643 tok/s)* |
| 2 × DGX Spark, same weights (reference) | ≈73 tok/s | 2,180 tok/s | | |

- **Prompt reading vs two DGX Sparks:** `StrixFold main` reaches `70.8%` (`1,543 tok/s`), the upstream USB4 fork reaches `77.4%` (`1,687 tok/s`), and **`jmejiaperez` Now** reaches **`86.2–86.5%`** (`1,880 tok/s` at `60K` / `1,886 tok/s` cool at `32K`; `1,797` at `10K`; `1,748` on a `12.9K` cold Zig prompt) — **`+21.8%`** over `StrixFold main`'s headline and **`+53.4%`** (`-5m 53s` TTFT) at `1,000,000` tokens (`1,643` vs `1,071 tok/s`).
- **One chat & several chats (upstream USB4 figures):** StrixFold main is `72.3%` of two DGX Sparks on one chat (`52.8 tok/s`, eight-category benchmark); the upstream USB4 fork is `94.2%` (`68.8` aggregate / `82.0` six-prompt category mean on `hb.py`'s six fixed 400-token prompts, `STREAMS=8` for 1–8 chats). Prompt sets differ across suites.

### Long-context prefill & TTFT (`StrixFold main` vs `jmejiaperez` Now)

![Prompt reading across context length from 4K to 1,000,000 tokens: jmejiaperez Now holds 1,764 to 1,880 tok/s through 200K and 1,643 tok/s at 1M, compared to 1,281 to 1,379 and 1,071 for StrixFold main and 1,489 to 1,571 and 995 for original Mellanox 19e0e7d](docs/img/prefill-scaling-main-vs-now.svg)

| Context | `StrixFold main` (USB4) | Original Mellanox `19e0e7d` | **`jmejiaperez` Now (`0a80194b` + USB)** | Gain vs `StrixFold main` |
|---:|---:|---:|---:|---:|
| **`4K`** | `1,281 tok/s` | `1,489 tok/s` (`2.75 s`) | **`1,764 tok/s`** (`2.32 s`) | **`+37.7%`** |
| **`30K–32K`** | `1,377 tok/s` | `1,571 tok/s` (`20.9 s`) | **`1,858 tok/s`** (`16.2 s`; cool `1,886`) | **`+34.9%`** |
| **`48K–60K`** | `1,379 tok/s` *(48K)* | `1,560 tok/s` *(65K)* | **`1,880 tok/s`** (`31.9 s`) | **`+36.3%`** |
| **`200K`** | — | — | **`1,841 tok/s`** (`108.6 s` / `1m 49s`) | `0.000 s` NVMe wait |
| **`500K`** | — | `971 tok/s` (`524.5 s` / `8m 44s`) | **`1,741 tok/s`** (`287.2 s` / `4m 47s`) | **`+79.3%` (`-3m 57s` vs `19e`)** |
| **`1,000,000`** | `1,071 tok/s` (`962 s` / `16m 02s`) | `995 tok/s` (`1,005 s` / `16m 45s`) | **`1,643 tok/s`** (**`609 s` / `10m 09s`**) | **`+53.4%` (`-5m 53s`)** |

Full 10-point `1,024 → 1,000,000` Before vs Now TTFT & prefill data, bit-exact FP32 vocab SHA-256 receipts, and kernel ablation logs: [tools/dsv41-hip/DMA-PREFILL-OPT-RESULTS.md](tools/dsv41-hip/DMA-PREFILL-OPT-RESULTS.md) ([full 1K–1M chart](tools/dsv41-hip/dma-prefill-before-now-1k-1m.svg)).

- Writing speeds are with drafting on, the shipped default (`DRAFTS=1` in `serve.conf`). With it off, one chat writes
  about 32 tok/s. Drafting gives exactly the same text either way.
- Writing speed holds at long context: from an empty prompt to 48K tokens of context it drops about 4%
  ([Speed at long context](docs/RESULTS.md#speed-at-long-context)).
- Quality matches the Spark build: MMLU-Pro 84.8%, HumanEval+ 92%.
- Context windows from 16K up to 1M tokens.
- How each upstream USB4 number was measured, with the raw tables: [docs/RESULTS.md](docs/RESULTS.md).
- Numbers from other people's boxes: [docs/COMMUNITY-RESULTS.md](docs/COMMUNITY-RESULTS.md). Add yours.

Setting up with an AI coding tool? Read [docs/AI-SETUP.md](docs/AI-SETUP.md) yourself first: it says what changes on your boxes and
has the lines to give the tool. **New (November 2026):** tested on made-up boxes and on our own pair of Bosgame M5s, not yet on a
fresh pair. Tell us where it gets stuck.

New boxes? [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) goes step by step from two AMD Ryzen AI Halo boxes
or two Bosgame M5s to a first answer and a benchmark. Owners also run it on Framework Desktops, Minisforum MS-S1 Maxes,
GMKtec EVO-X2s and Beelink GTR9 Pros: [docs/HARDWARE.md](docs/HARDWARE.md) lists each and what to watch for.

## Tested on

| | |
|---|---|
| Boxes | 2 × AMD Ryzen AI Max+ 395 (Radeon 8060S, gfx1151), 128 GB unified memory each |
| Link | two USB4 cables (thunderbolt_net), MTU 1500 on both |
| GPU stack | ROCm 10.0.0-4 (HIP 7.15, clang 23), Linux kernel 7.2.7 |
| Toolchain | Zig 0.17.0, Python 3.13 |
| Model | DeepSeek-V4.1-Flash-1017 as an EXL3 2.9 bpw pack (211 GB), plus its Engram shards (203 GB). Not included: download them yourself. |

No NVIDIA driver, CUDA or NCCL is used. Text is the default; image input runs on the GPU with `MODALITIES=text_image`
(the model's vision tower on the first box; setup and limits in
[tools/dsv41-hip/ADAPTER.md](tools/dsv41-hip/ADAPTER.md) 8.1). Images can also go through a small local vision model:
[docs/LOOK-AT-IMAGE.md](docs/LOOK-AT-IMAGE.md).

## What this fork adds

- An AMD HIP backend for the DeepSeek-V4.1 family. The branch this fork started from had no HIP code; TensorFold's main
  line has its own HIP backend, and the DeepSeek and two-box USB4 changes are being moved onto it as small pull requests
  ([#2065](https://github.com/ashhart/TensorFold/issues/2065), [#2066](https://github.com/ashhart/TensorFold/issues/2066)).
- Strix Halo kernels for the EXL3 weights, sparse attention, top-k and the routed experts.
- Tensor parallel across two boxes over plain USB4 networking, with prompt reading running while data moves between
  them, and the traffic split over both cables.
- Drafting that gives exactly the same text with drafts on or off, and switches itself off when six or more chats are
  running.
- Long context up to 1M tokens, and a fix for a crash between the two boxes on long prompts.
- Output checks (logits hashes and decode receipts) and the benchmark tools, so you can verify your own build.

The full list, file by file, is in [CHANGES.md](CHANGES.md).

## Build and run

The commands this port runs, in order (build, prepare the inputs, serve, check, benchmark), are in
[tools/dsv41-hip/BUILD_AND_RUN.md](tools/dsv41-hip/BUILD_AND_RUN.md). From new boxes, start with
[docs/GETTING-STARTED.md](docs/GETTING-STARTED.md): it puts the setup guides and these commands in order.

On a Bosgame M5 (same chip, ships with Windows), first follow [docs/BOSGAME-M5.md](docs/BOSGAME-M5.md): BIOS, Debian
13, the 7.2.7 kernel with Secure Boot on, ROCm 10.0, and the fans for long loads.

Driving it from an agent harness (tool calls, and keeping agents out of repeat loops):
[docs/AGENTS.md](docs/AGENTS.md).

Images: natively with `MODALITIES=text_image` (tools/dsv41-hip/ADAPTER.md 8.1), or for a text-only server through a
small local vision model that describes them and answers follow-up questions:
[docs/LOOK-AT-IMAGE.md](docs/LOOK-AT-IMAGE.md).

## Tuning the two boxes

What made the link between the boxes fast and steady (MTU, which traffic goes on which cable, TCP retransmit floors,
power settings) is in [docs/TUNING.md](docs/TUNING.md). Most of it applies to any two-box Strix Halo setup.

## Known limits

- Our numbers come from this exact setup. Other Strix Halo boxes, ROCm versions and cables may behave differently;
  what owners have found so far is in [docs/HARDWARE.md](docs/HARDWARE.md).
- Images are off unless `MODALITIES=text_image` is set. A request then takes at most 32 images (`MAX_IMAGES`),
  134,217,728 decoded pixels and 4,096 image tokens in all (`MAX_IMAGE_TOKENS` raises the last, up to 65,536); past
  any of them it is refused with a 400.
- Provided as-is. Issues are welcome; support is best effort.

## Community

Setup help, benchmarks, model recipes and two-box tuning are on the [StrixFold Discord](https://discord.gg/D4FgAJnKd9).
Bug reports are welcome there or as GitHub issues. Measured StrixFold on your own boxes? Send the numbers with the
**Results from your hardware** issue form and they go on [docs/COMMUNITY-RESULTS.md](docs/COMMUNITY-RESULTS.md).
News and releases are also posted on X as [@Shoestring_Dev](https://x.com/Shoestring_Dev).

## Credits and licence

Apache-2.0, as upstream. TensorFold is by Ash Hart and the TensorFold contributors. The DeepSeek-V4.1 family this
builds on is by Bertholomus AI (Albert Lee). The EXL3 weight format follows ExLlamaV3 (MIT), credited in the kernel
files. Upstream's LICENSE and notices are unchanged; this fork's changes are listed in [CHANGES.md](CHANGES.md) and
the NOTICE file. Upstream's own README is kept at [docs/UPSTREAM-README.md](docs/UPSTREAM-README.md).
