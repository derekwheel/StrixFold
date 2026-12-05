#!/usr/bin/env python3
"""Measure short uncached TTFT while a second stream continuously decodes."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import math
from pathlib import Path
import threading
import time
import urllib.request

W = Path.home()/'tfp/prefill-optimization'


def stream(url, payload, ready=None, stop=None):
    request = urllib.request.Request(url+'/v1/completions', json.dumps(payload).encode(),
                                     {'Content-Type': 'application/json'})
    started = time.monotonic()
    first = None
    usage = {}
    runtime = {}
    times = []
    with urllib.request.urlopen(request, timeout=180) as response:
        for line in response:
            if stop is not None and stop.is_set():
                break
            if not line.startswith(b'data: '):
                continue
            data = line[6:].strip()
            if data == b'[DONE]':
                break
            event = json.loads(data)
            if event.get('error'):
                raise RuntimeError(event['error'])
            usage = event.get('usage', usage)
            runtime = event.get('tensorfold', runtime)
            for choice in event.get('choices', []):
                delta = choice.get('delta', {})
                if choice.get('text') or delta.get('content') or delta.get('reasoning_content'):
                    now = time.monotonic()
                    first = now-started if first is None else first
                    times.append(now)
                    if ready is not None:
                        ready.set()
    ids = runtime.get('token_ids')
    return dict(ttft_seconds=first, wall_seconds=time.monotonic()-started, runtime=runtime, usage=usage,
                token_ids_sha256=hashlib.sha256(json.dumps(ids).encode()).hexdigest() if ids is not None else None,
                token_ids=ids, event_times_monotonic=times,
                max_event_gap_seconds=max((b-a for a,b in zip(times,times[1:])), default=0))


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--url', default='http://192.168.100.79:8181')
    p.add_argument('--label', required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--sizes', default='512,4096')
    p.add_argument('--cases', type=int, default=32)
    a = p.parse_args()
    if not 1 <= a.cases <= 32:
        raise ValueError('Use the frozen 32 distinct cases')
    common = dict(model='DeepSeek V4.1 Flash', temperature=0, thinking=False, draft=True,
                  return_token_ids=True, stream=True, stream_options=dict(include_usage=True))
    ids = json.loads((W/'benchmarks/realtext-v1/short/512/00.json').read_text())
    background = common | dict(prompt=ids, max_tokens=16384, ignore_eos=True)
    ready, stop = threading.Event(), threading.Event()
    with a.output.open('x') as output, ThreadPoolExecutor(max_workers=1) as pool:
        future = pool.submit(stream, a.url, background, ready, stop)
        try:
            if not ready.wait(30):
                raise RuntimeError('Background decode did not start')
            for size in [int(x) for x in a.sizes.split(',')]:
                for case in range(a.cases):
                    if future.done():
                        raise RuntimeError('Background ended; cannot classify subsequent requests as shared')
                    fixture = W/'benchmarks/realtext-v1/short'/str(size)/f'{case:02}.json'
                    ids = json.loads(fixture.read_text())
                    result = stream(a.url, common | dict(prompt=ids, max_tokens=32))
                    if future.done():
                        raise RuntimeError('Background ended during shared request')
                    if (result['usage'].get('prompt_tokens') != size or
                        result['usage'].get('prompt_tokens_details', {}).get('cached_tokens') != 0 or
                        not result['token_ids_sha256'] or result['ttft_seconds'] is None):
                        raise RuntimeError('Missing exact tokens or uncached accounting')
                    result.update(schema='strixfold-shared-ttft/1', label=a.label, prompt_tokens=size, case=case,
                                  fixture_sha256=hashlib.sha256(fixture.read_bytes()).hexdigest(),
                                  uncached_tokens=size, mode='one background decoder plus one short request')
                    output.write(json.dumps(result)+'\n')
                    output.flush()
                    print(json.dumps({k: result[k] for k in ('label', 'prompt_tokens', 'case', 'ttft_seconds')}), flush=True)
        finally:
            stop.set()
            bg = future.result(timeout=30)
            a.output.with_suffix('.background.json').write_text(json.dumps(bg, indent=2))


if __name__ == '__main__':
    main()
