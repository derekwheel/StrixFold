# December 10 upstream source integration

Pinned source: orenaksakal/StrixFold 1a221753e3d335500e265542a8c7b51222f464b8, merged into jmejiaperez from a5f68799def8235ab1b3bb9eff74274dc61fefd9. See [the integration report](../../../UPSTREAM-INTEGRATION.md).

SUMMARY.json records the final checks and the earlier failures. Raw logs are compressed with gzip; their uncompressed SHA256 digests are in SUMMARY.json. MANIFEST.json hashes every archived file. No binaries, models, Engram tables or cache contents are included.

The native compiler and device compiler working-set estimates were added after attempts3/6/8 exceeded their private 2GiB build cgroups. The original artifacts and running service were verified unchanged; the failed receipts and logs remain here. Attempt9 native compilation and attempt10 GPU-program compilation passed under the same hard cap. GPU programs were never executed.

Attempt4 ran the HIP family host tests alongside kernel/ISA compilation and failed two strict host-wake timing checks. Attempt11 ran that identical host-only executable without compiler contention:309 passed,14 real-hardware tests skipped,0 failed, with unmodified latency thresholds. This does not establish inference latency or performance. The CPU target passed in attempt7; its summary includes cached family checks from attempt5.

validate_local.py is the final local validator for this existing installation, not a portable deployment installer. It requires the existing env.sh, Zig, ROCm and Triton kit paths. Supply the metadata JSON, a fresh attempt number and --step test|test-dsv41-hip-host|native-hip|dsv41-hip-gpu-test. The host-executable option runs only the already compiled host-family test, with --host-binary. Earlier attempts1–3 used a combined target invocation before step serialization and --maxrss were introduced; their commands/results are retained in the logs and receipts.

These builds analyzed the uncommitted merge in an isolated worktree whose HEAD was a5f6879. They are compile checks, not immutable release artifacts. Build the committed merge and qualify it before updating the controller's native pin or deploying. Current7c performance snapshots and original19e reference remain historical and unchanged.
