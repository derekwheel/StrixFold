# Cold-prefill measurement

Use `prefill_bench.py --prepare --inputs DIR --sizes 4096,8192,16384` to create
deterministic, exact-length token arrays through the server's tokenizer. Set `--url`
to the isolated test server. Then use the same arrays for every candidate:

```sh
python3 tools/dsv41-hip/prefill_bench.py --url http://127.0.0.1:8181 \
  --inputs inputs --sizes 4096,8192,16384 --reps 3 --label baseline --output baseline.jsonl
```

Preparation takes the first N IDs of a rendered record-ingestion prompt. This is a
raw completion workload, and does not preserve the final chat-template suffix.
It measures sequential ingestion; qualify representative chat and vision separately.

Run with both prompt-cache tiers disabled in an isolated configuration when reusing
identical arrays for cold samples. This does not qualify cache-enabled performance.
Never delete production caches. A cold suite stops if any sample reuses prompt tokens.

The client records both uncached tokens / engine prefill seconds and uncached tokens /
client TTFT. Engine duration comes from the existing metrics counter delta, attributed
only when exactly one request completes, and checked against the response's own timer.
Other traffic invalidates the sample. Gauge retirement after SSE is allowed to finish.
The result also records usage, token hash, decode time, and response runtime metadata.
Record the configuration, binary/kit identity, hardware samples and storage-cache state
alongside the JSONL. OS page-cache warmth is distinct from prompt-cache reuse.

## RDMA transport visibility

`COLL_STATS=1` in a serving configuration enables `TF_COLL_STATS=1` on RDMA ranks.
At clean close, each rank logs host-submitted calls, payload bytes and largest payload
by phase and path (`rdma` or `tcp_fallback`). Default is off. These are attempted host
submissions after successful enqueue, not completed transfers or graph replay counts.
The diagnostic does not add device synchronization, change slot sizes or wire ordering.

Slot capacity excludes a 64-byte trailer and payload alignment. With 5120 hidden
columns and fp32 partials, 1024 rows carry 20 MiB per attention/MoE gather. A 4352 KiB
slot therefore sends those calls through the existing TCP fallback. Larger slots use
more registered pinned memory; measure throughput before adopting them. Removing a
fallback is not evidence of a throughput gain when ZIP already hides communication.

`--profile 2` currently disables ZIP and runs sequential halves. Use timestamp-only
kernel/copy traces to investigate the active ZIP pipeline, and compare trace overhead
against untraced runs. Treat waits inside kernels separately from useful computation.

Host checks for this client: `python3 -m unittest discover -s tools/dsv41-hip -p test_prefill_bench.py`.
