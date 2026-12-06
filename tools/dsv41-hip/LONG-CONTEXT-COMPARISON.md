# Exact long-context original-production comparison

Requested prompt sizes are exactly120000,250000,500000 and1000000tokens, plus
64output positions. The original reference remains19e0e7d; branch DMA-off/on
both use validated7c845b7 with the same settings as the earlier comparison.
Original production binaries/configuration and all previous snapshots stay intact.

Two logical blocks use ABC then CBA order, with the same frozen input IDs.
Each mode runs one full uncached first-after-start prompt in its own process
and recovered window. The42token readiness probe is excluded. There is no
full-size warmup; both primary observations are retained, not discarded as
warmups. Prompt-cache tiers are0 and filesystem pages remain unpurged.
This protocol is separate from the4K–65K declared-warmup experiment. Two process
samples provide a screen and observed range, not a precise small-gain claim.

`prepare_long_realtext.py` extends the pinned092453d code corpus with additional
distinct source files. It verifies the original first262016token IDs and retains
its original128ending IDs when slicing. No entire-prefix repetition is used to
fill500K/1M. New corpus files/manifests live under `benchmarks/realtext-long-v1/`;
old `realtext-v1` files remain unchanged. Each mode receives identical arrays.
Every generated token and full final-position FP32 vocabulary hash must match.

The120K/250K/500K suite runs in the existing20minute windows, with15minutes
work,5minutes recovery, independent watchdog, at least8GiB available memory,
and at least62seconds healthy production between windows. Existing active6f
configuration is captured/restored each time; no candidate is promoted.

The user approved the1M exception at2026-12-06 20:06UTC. The default20minute cap
remains for other workloads. Up to40minutes (35work+5recovery) is accepted only with a recorded,
unexpired user authorization scoped to exactly1000000tokens. The independent
resource samplers cover the full authorized duration. The scoped approval is recorded in `receipts/user-approved-million-windows-20261206.json`
and expires after24hours. No extended run starts without that authorization.
`queue_long_million.py` waits for successful completion/recovery of the smaller
suite, then starts the two million-token ABC/CBA blocks serially.

Code: `long_production_suite.py` prints a plan by default; explicit `--run`
starts the approved experiment. `long_production_results.py` reports completed
logical blocks and retains pending blocks. `--freeze NEW_DIRECTORY` copies
raw results, exact inputs, logs' hashes, vocabulary records, resource samples,
receipts and plans; copied evidence must reproduce the analysis. Snapshot
comparison rejects a changed measurement protocol as well as a moving original
reference or unmatched inputs. All controls and evidence remain onjmejiaperez.

The active benchmark checkout is the pinned
`~/tfp/prefill-optimization/worktrees/original-long-regression` atb17ba63.
Its native source is unchanged from7c. The main development branch may receive
documentation/evidence changes while that controller remains fixed.
Progress: `~/tfp/prefill-optimization/reports/long-original-suite.log`.

## Completed120K checkpoint

[Committed raw observations](performance/snapshots/original19e-to7c-long-20261206-120k/comparison.json)
include both ABC/CBA blocks and full resource traces. These are two first-after-start
samples per mode; no confidence-qualified percentage or independent DMA gain is claimed.

|Mode|Median uncached t/s|Observed t/s range|Median TTFTs|Observed TTFTs range|
|---|---:|---:|---:|---:|
|original|1117.56|935.81–1299.31|110.3074|92.3700–128.2448|
|dma_off|1650.95|1634.06–1667.84|72.7060|71.9622–73.4497|
|dma_on|1643.49|1558.17–1728.82|73.2258|69.4247–77.0268|

All generated IDs and full final FP32 vocabulary hashes match. DMA-on won one
pass and lost one versus DMA-off. First original GPU activity was about58% and
physical reads4.69GiB/5.07GiB on Andromeda/Vivian; first DMA-off was about92%
with4.11GiB/1.30GiB. I/O and filesystem state are material; the large initial
original-to-branch difference is not an isolated compute/transport speedup.
The250K/500K suite continues, followed by the approved1M queue.

## Completed250K checkpoint

[Both completed blocks and raw evidence](performance/snapshots/original19e-to7c-long-20261206-250k/comparison.json)
retain all samples from120K/250K. Only two first-after-start observations per
mode/context; intervals are exploratory and too wide for a small-gain claim.

|Mode|Median uncached t/s|Observed t/s range|Median TTFTs|Observed TTFTs range|
|---|---:|---:|---:|---:|
|original|1113.86|1013.93–1213.80|226.2886|205.9924–246.5848|
|dma_off|1591.37|1588.63–1594.10|157.1243|156.8534–157.3953|
|dma_on|1511.37|1381.03–1641.71|166.6799|152.3070–181.0527|

Exact generated IDs and full final FP32 vocabulary hashes match. DMA-on's
pooled median is lower than DMA-off's; do not report an independent DMA gain
at250K. First-pass GPU activity was about79%original,95%off,79%on.
Andromeda physically read9.75/9.74/9.60GiB and Vivian5.10/5.22/4.37GiB
respectively. Similar byte totals do not establish similar exposed I/O latency.

Both250K DMA-on logs report220618684928payload bytes/rank,0bulk staging-copy
bytes and8registrations. They report603961319 versus419916023producer-event
queries. Producer waits and finish/background-worker times overlap, include
GPU/dependency waits, and must not be added or treated as network-only time.
These counters motivate follow-up profiling; no causal explanation is established
from two observations. The500K and approved1M trials retain the same native
build and profile settings for this comparison.

## Completed500K checkpoint

[Complete120K/250K/500K observations and raw evidence](performance/snapshots/original19e-to7c-long-20261206-500k/comparison.json)
retain both orders and all18recovered trial windows. No warmups are discarded.

|Mode|Median uncached t/s|Observed t/s range|Median TTFTs|Observed TTFTs range|
|---|---:|---:|---:|---:|
|original|970.91|840.60–1101.22|524.4746|454.0868–594.8624|
|dma_off|1419.71|1377.50–1461.93|352.5462|342.0629–363.0295|
|dma_on|1459.51|1403.79–1515.22|343.1328|330.0333–356.2324|

All generated IDs and full final FP32 vocabulary hashes match original production.
DMA-on was faster than DMA-off in each500K pass. Two observations and variable
I/O/system state do not qualify a precise small improvement. The original's
large range remains visible. The approved1M trials now follow with40minute
windows (35work+5recovery); actual duration/authorization are in their receipts.
The plan's normal15/5budget field describes smaller cases; the million exception
is separate. No1M result is inferred from the smaller contexts.

## One-million-token first pass

[First complete million-token block](performance/snapshots/original19e-to7c-long-20261206-million-firstpass/comparison.json)
is a single first-after-start observation per mode. The reverse block is still
running; this is not the final two-sample result or a small-gain qualification.
All tokens are uncached, output reserve64, configured context1046510/streams8.

|Mode|Uncached t/s|TTFTs|
|---|---:|---:|
|original|1002.45|997.6611|
|dma_off|1255.65|796.5023|
|dma_on|1258.61|794.6415|

All IDs and full final-position FP32 vocabulary hashes match original production.
DMA-on and DMA-off are nearly tied in this block; do not claim a large independent
DMA gain. No sample reaches2000t/s. The snapshot includes the actual user approval
record and40minute receipts (35work+5recovery), with both original and branch
native identities and verified recovery. Each mode completed before its deadline.
The reverse CBA block remains necessary to record variability before final reporting.
