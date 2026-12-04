#!/usr/bin/env python3
"""Summarize one counter group per rank, excluding initialization and decoding."""
import argparse
import collections
import csv
import json
import math
from pathlib import Path
import statistics
from research_window import W

METRICS = {'OccupancyPercent', 'L2CacheHit', 'MemUnitBusy'}


def summarize(rows, kernel, start, end, clock=lambda x: x):
    values = collections.defaultdict(list)
    grids = collections.defaultdict(lambda: collections.defaultdict(list))
    resources = set()
    dispatches = set()
    seen = collections.defaultdict(set)
    for row in rows:
        a, b = clock(int(row['Start_Timestamp'])), clock(int(row['End_Timestamp']))
        if row['Kernel_Name'] != kernel or not start <= a < b <= end:
            continue
        name = row['Counter_Name']
        if name not in METRICS:
            continue
        value = float(row['Counter_Value'])
        if not math.isfinite(value):
            raise ValueError('Non-finite hardware counter value')
        values[name].append(value)
        grids[row['Grid_Size']][name].append(value)
        dispatch = (row.get('Process_Id'), row['Dispatch_Id'])
        if name in seen[dispatch]:
            raise ValueError('Duplicated counter for one dispatch')
        seen[dispatch].add(name)
        dispatches.add(dispatch)
        resources.add(tuple(row[k] for k in ('VGPR_Count', 'LDS_Block_Size', 'Scratch_Size')))
    if set(values) != METRICS:
        raise ValueError('No complete matched counter group; inspect filter and timestamps')
    if any(names != METRICS for names in seen.values()):
        raise ValueError('Missing or duplicated counter values per dispatch')

    def stats(v):
        return {'n': len(v), 'mean': statistics.mean(v), 'median': statistics.median(v),
                'min': min(v), 'max': max(v)}
    return {'dispatches': len(dispatches), 'metrics': {k: stats(v) for k, v in values.items()},
            'by_grid_threads': {g: {k: stats(v) for k, v in group.items()}
                                for g, group in grids.items()},
            'vgpr_lds_scratch': sorted(resources)}


def analyze(run, kernel):
    clocks = [json.loads((W / 'profiles' / (run + suffix)).read_text())
              for suffix in ('-clock.json', '-clock-end.json')]
    c0, c1 = clocks
    d0 = c0['monotonic_ns'] - c0['local_midpoint_monotonic_ns']
    d1 = c1['monotonic_ns'] - c1['local_midpoint_monotonic_ns']
    elapsed = c1['local_midpoint_monotonic_ns'] - c0['local_midpoint_monotonic_ns']
    if elapsed <= 0:
        raise ValueError('Clock calibration order is invalid')

    def remote(ns):
        return ns + d0 + (d1 - d0) * (ns - c0['local_midpoint_monotonic_ns']) // elapsed

    requests = []
    for path in (W / 'results').glob(run + '-*.jsonl'):
        requests.extend(json.loads(line) for line in path.read_text().splitlines())
    requests = [r for r in requests if 'engine_prefill_seconds' in r]
    if len(requests) != 1:
        raise ValueError('Counter window must contain exactly one measured request')
    req = requests[0]
    local = req['wall_start_ns'] - (c0['local_wall_ns'] - c0['local_monotonic_ns'])
    end = remote(local + int(req['ttft_seconds'] * 1e9))
    start = end - int(req['engine_prefill_seconds'] * 1e9)
    ranks = {}
    for rank in (0, 1):
        rows = []
        for path in (W / 'profiles' / run / f'rank{rank}').rglob('*counter_collection.csv'):
            with path.open() as f:
                rows.extend(csv.DictReader(f))
        ranks[rank] = summarize(rows, kernel, start, end, remote if rank else lambda x: x)
    result = {'run': run, 'kernel': kernel, 'tokens': req['prompt_tokens'], 'ranks': ranks,
              'clock_midpoint_uncertainty_ns': max(c['roundtrip_ns'] for c in clocks) // 2,
              'limits': 'Unweighted dispatch metrics from a single compatible counter group. '
                        'Only fully contained prefill dispatches are included; client/SSE boundary '
                        'uncertainty remains. Counter collection perturbs execution; these are '
                        'diagnostic measurements, not throughput acceptance.'}
    (W / 'results' / (run + '-counters-summary.json')).write_text(json.dumps(result, indent=2) + '\n')
    return result


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('run')
    p.add_argument('--kernel', required=True)
    args = p.parse_args()
    print(json.dumps(analyze(args.run, args.kernel), indent=2))
