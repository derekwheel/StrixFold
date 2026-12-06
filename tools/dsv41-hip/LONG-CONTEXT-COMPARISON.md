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
