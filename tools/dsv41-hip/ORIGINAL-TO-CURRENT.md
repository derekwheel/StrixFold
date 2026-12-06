# Original production to current jmejiaperez

The reference is the actual original production binary **19e0e7d**, whose 225
native file hashes and original configuration hash are frozen in Git. The
current tested native build is **7c845b7**. Later branch commits add tools,
documentation and evidence without changing its native source. Original
production files remain unchanged. The captured running service restored after
each trial is older DMA-on 6f; it is a recovery identity, not the measurement base.

## Initial matched comparison

This is the retained first checkpoint: six measured requests per mode/context,
two independent restarted three-mode windows. Confirmation is in progress;
wide intervals below are not a qualified small gain. Source/input identities,
every warmup, all raw observations and resource counters are in the
[immutable initial snapshot](performance/snapshots/original19e-to7c-20261206-initial/comparison.json).

| Uncached tokens | Original19e tokens/s | Branch DMA-off tokens/s | Branch DMA-on tokens/s |
|---:|---:|---:|---:|
|4,096|1,490.55|1,625.87|1,701.65|
|8,192|1,534.21|1,694.26|1,746.71|
|16,384|1,553.50|1,726.16|1,772.35|
|32,768|1,572.71|1,713.15|1,795.62|
|65,536|1,558.80|1,721.21|1,770.49|

| Uncached tokens | Original TTFT s | DMA-off TTFT s | DMA-on TTFT s | Saved with DMA-on s |
|---:|---:|---:|---:|---:|
|4,096|2.7491|2.5203|2.4081|0.3410|
|8,192|5.3413|4.8370|4.6917|0.6496|
|16,384|10.5491|9.4940|9.2469|1.3023|
|32,768|20.8396|19.1331|18.2530|2.5866|
|65,536|42.0499|38.0830|37.0233|5.0267|

| Tokens | Original→OFF paired gain | Original→ON paired gain | OFF→ON paired gain |
|---:|---|---|---|
|4,096|+9.587% [+3.506,+16.025]% (improvement)|+14.480% [-10.215,+45.968]% (inconclusive)|+4.465% [-13.256,+25.808]% (inconclusive)|
|8,192|+10.178% [-12.707,+39.063]% (inconclusive)|+14.131% [-12.258,+48.455]% (inconclusive)|+3.587% [-36.905,+70.065]% (inconclusive)|
|16,384|+11.190% [-4.692,+29.720]% (inconclusive)|+14.305% [+10.472,+18.270]% (improvement)|+2.801% [-14.838,+24.093]% (inconclusive)|
|32,768|+8.872% [-29.496,+68.120]% (inconclusive)|+14.125% [+4.952,+24.099]% (improvement)|+4.825% [-26.184,+48.859]% (inconclusive)|
|65,536|+10.396% [+7.558,+13.308]% (improvement)|+13.627% [+5.042,+22.914]% (improvement)|+2.927% [-2.340,+8.477]% (inconclusive)|

Rates and TTFT are pooled medians. Gains average paired log-rate differences
within each independent window; they need not equal ratios of pooled medians.
Intervals are 98.3333% at the 2/4/8-window checkpoints, controlling three looks
at 95% per comparison, not globally across all contexts/comparisons. Repeats
inside one process are not independent samples. The confirmation protocol and
all first-look observations are retained.

Both prompt-cache tiers are disabled; every timed token is uncached. Filesystem
caches are unpurged. These are frozen realtext-v1 code token arrays sent to the
completions endpoint, one active request, 64 output-token reservation. TTFT is
client time to first nonempty streamed text; engine prefill uses its separate
timer. Chat tokenization, concurrent load and naturally cold SSD pages require
separate workloads. Older numeric-prompt rates are not interchangeable with
this corpus; differences in measured base rates do not imply modified code.

## Retained changes and operating modes

The [eight-change ledger](performance/improvements.json) records actual source
commits, supporting fixes and hashed evidence: larger solo batches; shared-lane
latency guards; shared/right-sized scratch; consumed-gather reuse; ordered and
deduplicated original Engram reads; direct DMA-BUF worker/two-ticket overlap;
two producer regions; and a separate adaptive lower-CPU profile.

`dma-off` includes the common batching, Engram and memory changes but selects
legacy bulk transport/one producer region. `dma-on` selects direct DMA-BUF,
two tickets, oldest-first progress and two producer regions. The separate
one-region CPU profile saves about 25–32% process CPU/token versus its same-binary
busy-poll control; no throughput or wall-power gain is added to the table.
Scratch reuse saves allocations versus an unshared larger-batch design. It is
not a claim of net resident-memory reduction against original production with
its smaller batches; both hosts' sampled memory is retained in each snapshot.
The [previous-DMA-on incremental result](DMA-GAIN-RESULTS.md) (+0.737% at 32K,
+0.861% at 65K versus 6f) is separate, not the complete original-production gain.

Model precision, original tables, DSpark, vision, API metadata, 8-stream capacity
and configured 1,046,510-token context remain unchanged. This cumulative benchmark
covers 4K–65K; the latest near-million throughput and dual DGX Spark parity are
not established. The 2,000 uncached tokens/s goal remains unmet.

Use [the repository controller and regression workflow](PERFORMANCE-REGRESSIONS.md)
for exact build selection, snapshot replay and future branch comparisons.
The external workspace helper remains the older 6f recovery tool. Preparing
configs or updating branch files does not activate a candidate in production.
