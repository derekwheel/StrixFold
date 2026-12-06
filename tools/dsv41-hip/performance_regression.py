#!/usr/bin/env python3
"""Read-only fixed-original cumulative report and branch regression accounting."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import statistics
import subprocess
from production_compare import CANDIDATE, ORIGINAL, ORIGINAL_CONFIG, PROFILES
from research_window import W

ROOT=Path(__file__).resolve().parent
T95={1:12.706205,2:4.302653,3:3.182446,4:2.776445,5:2.570582,6:2.446912,7:2.364624,9:2.262157,11:2.200985,23:2.068658}


def interval(effects):
    mean=statistics.mean(effects)
    if len(effects)<2:return dict(percent=100*math.expm1(mean),ci95_percent=None,clusters=len(effects))
    t=T95.get(len(effects)-1)
    if t is None:raise ValueError('Unsupported confidence cluster count')
    d=t*statistics.stdev(effects)/math.sqrt(len(effects))
    return dict(percent=100*math.expm1(mean),ci95_percent=[100*math.expm1(mean-d),100*math.expm1(mean+d)],clusters=len(effects))


def direction(effect):
    ci=effect['ci95_percent']
    if ci is None:return 'insufficient independent runs'
    if ci[0]>0:return 'improvement'
    if ci[1]<0:return 'regression'
    return 'inconclusive'


def verify_ledger():
    frozen=json.loads((ROOT/'performance/original-production.json').read_text())
    assert frozen['commit']==ORIGINAL and frozen['original_config_sha256']==ORIGINAL_CONFIG
    assert len(frozen['native_files'])==225
    rows=json.loads((ROOT/'performance/improvements.json').read_text())['improvements']
    for row in rows:
        for commit in [row['commit'],*row.get('supporting_commits',[])]:
            subprocess.run(['git','merge-base','--is-ancestor',commit,'HEAD'],cwd=ROOT,check=True)
        for name,digest in row.get('evidence_sha256',{}).items():
            if hashlib.sha256((ROOT.parents[1]/name).read_bytes()).hexdigest()!=digest:
                raise RuntimeError('Historical evidence changed: '+name)
        if row['status'].startswith('retained') and not row.get('evidence'):
            raise RuntimeError('A retained improvement must carry measurement/qualification evidence')
    subprocess.run(['git','diff','--quiet',CANDIDATE,'HEAD','--','zig'],cwd=ROOT,check=True)
    return dict(original_reference=ORIGINAL,validated_native=CANDIDATE,improvements=len(rows),all_changes_on_branch=True,native_source_matches_tested_artifact=True)


def cumulative(runs):
    windows={};all_rows=[];claims={};identities={}
    for run in runs:
        summary=json.loads((W/'results'/(run+'-summary.json')).read_text())
        receipt=json.loads((W/'receipts'/(run+'-window.json')).read_text())
        assert receipt.get('finished')and receipt.get('restored')and not receipt.get('work_error')and not receipt.get('recovery_errors')
        assert summary['original_reference']==ORIGINAL and summary['latest_native']==CANDIDATE
        assert summary['exact_generated_ids']and summary['full_final_vocabulary_equal']
        for host,proof in summary['artifacts'].items():
            assert proof['original_commit']==ORIGINAL and proof['original_config_sha256']==ORIGINAL_CONFIG
        rows=[]
        for mode in PROFILES:
            for n in summary['sizes']:
                paths=sorted((W/'results').glob(f'{run}-{mode}-{n}-[0-9].json'))
                assert len(paths)==summary['reps']+1
                for path in paths:
                    r=json.loads(path.read_text());assert r['mode']==mode
                    assert r['cached_tokens']==0 and r['uncached_tokens']==r['prompt_tokens']
                    expected=ORIGINAL if mode=='original'else CANDIDATE
                    assert r['source_commit']==expected
                    ids=r['extras']['tensorfold']['token_ids']
                    assert ids and hashlib.sha256(json.dumps(ids).encode()).hexdigest()==r['token_ids_sha256']
                    if not r['warmup']:rows.append(r)
        windows[run]=rows;all_rows.extend(rows)
    cases=[]
    for n in sorted({r['prompt_tokens']for r in all_rows}):
        modes={}
        for mode in PROFILES:
            rs=[r for r in all_rows if r['prompt_tokens']==n and r['mode']==mode]
            modes[mode]=dict(samples=len(rs),median_tps=statistics.median(r['engine_prefill_tps']for r in rs),median_ttft=statistics.median(r['ttft_seconds']for r in rs),min_tps=min(r['engine_prefill_tps']for r in rs),max_tps=max(r['engine_prefill_tps']for r in rs))
        effects={}
        for control,candidate in (('original','dma_off'),('original','dma_on'),('dma_off','dma_on')):
            speed=[];ttft=[];count=0
            for run,rows in windows.items():
                by={m:sorted((r for r in rows if r['prompt_tokens']==n and r['mode']==m),key=lambda r:r['repetition'])for m in (control,candidate)}
                if not by[control]:continue
                assert len(by[control])==len(by[candidate])
                rates=[];times=[]
                for a,b in zip(by[control],by[candidate]):
                    assert a['input_sha256']==b['input_sha256']and a['token_ids_sha256']==b['token_ids_sha256']
                    rates.append(math.log(b['engine_prefill_tps']/a['engine_prefill_tps']))
                    times.append(math.log(b['ttft_seconds']/a['ttft_seconds']));count+=1
                speed.append(statistics.mean(rates));ttft.append(statistics.mean(times))
            throughput=interval(speed);latency=interval(ttft)
            effects[control+'_to_'+candidate]=dict(pairs=count,throughput=throughput,throughput_result=direction(throughput),ttft_change=latency,
               interpretation='Positive throughput is faster; positive TTFT change is slower. CI clusters by independent restarted three-profile window.')
        cases.append(dict(tokens=n,modes=modes,comparisons=effects))
    return dict(schema='strixfold-cumulative-production-comparison/1',original_reference=ORIGINAL,candidate_native=CANDIDATE,runs=runs,cases=cases,
                limits='Fixed original-production reference; never an intermediate DMA baseline. All values are direct same-input comparisons, with no added historical percentages. Cache tiers disabled, filesystem unpurged, pretokenized completions,64output reservation,one request active,all model features/capacity preserved. Few independent windows can produce wide intervals; within-process repeats are not independent clusters.')


def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('command',choices=('verify','report'));p.add_argument('--runs',nargs='+');p.add_argument('--output',type=Path)
    a=p.parse_args()
    if a.command=='verify':print(json.dumps(verify_ledger()));return
    if not a.runs or not a.output:p.error('report requires --runs and --output')
    result=cumulative(a.runs)
    with a.output.open('x')as f:json.dump(result,f,indent=2);f.write('\n')
    print(json.dumps(result))

if __name__=='__main__':main()
