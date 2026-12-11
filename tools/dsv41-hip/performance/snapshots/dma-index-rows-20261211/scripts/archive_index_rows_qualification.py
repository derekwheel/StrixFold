#!/usr/bin/env python3
"""Archive approved pilot evidence, excluding raw configs, environments and lifecycle logs."""
import gzip,hashlib,json,re,shutil
from pathlib import Path
w=Path.home()/'tfp/prefill-optimization';root=w/'worktree';destination=root/'tools/dsv41-hip/performance/snapshots/dma-index-rows-20261211'
destination.mkdir(exist_ok=False)
runs=['dma-gain-20261211T014005Z-index-control-AB','dma-gain-20261211T015138Z-index-check-AB','dma-gain-20261211T020147Z-index-timing-AB','dma-gain-20261211T021431Z-index-timing-BA']
manifest={};raw_manifest={}
def archive(source,relative=None,compress=False):
 source=Path(source);relative=Path(relative or source.name)
 assert source.is_file()and source.suffix!='.conf'
 target=destination/relative
 if compress:target=target.with_name(target.name+'.gz')
 target.parent.mkdir(parents=True,exist_ok=True)
 assert not target.exists()
 if compress:
  with source.open('rb')as inp,target.open('xb')as out,gzip.GzipFile(filename='',mode='wb',fileobj=out,mtime=0,compresslevel=6)as zipped:shutil.copyfileobj(inp,zipped,1024*1024)
 else:shutil.copy2(source,target)
 with source.open('rb')as f:raw_manifest[str(target.relative_to(destination))]=dict(source=str(source),uncompressed_sha256=hashlib.file_digest(f,'sha256').hexdigest(),compressed=compress)
for run in runs:
 state=json.loads((w/'receipts'/(run+'-window.json')).read_text());assert state['finished']and state['restored']and not state['work_error']and not state['recovery_errors']
 for p in sorted((w/'results').glob(run+'-*.json')):archive(p,Path('results')/p.name)
 for suffix in ('-window.json','-window.baseline.json'):
  p=w/'receipts'/(run+suffix)
  body=json.loads(p.read_text());assert 'config_b64'not in json.dumps(body)
  archive(p,Path('receipts')/p.name)
 for p in sorted((w/'profiles').glob(run+'-*.jsonl')):archive(p,Path('profiles')/p.name,compress=True)
 for p in sorted((w/'profiles').glob(run+'-*-rank*.log')):
  text=p.read_text()
  assert not re.search(r'(?:API_KEY|Authorization|Bearer\s|PASSWORD|SECRET)\s*[:=]',text,re.I),'Unexpected credential-like log; preserve it privately'
  archive(p,Path('profiles')/p.name,compress=True)
 for p in sorted((w/'results').glob(run+'-index-view-rank*.jsonl')):archive(p,Path('results')/p.name)
for name in ('index-rows-final-analysis-20261211.json','index-rows-cross-window-audit-20261211.json','index-rows-final-audit-20261211.json','index-rows-20261211-host-tests.json'):
 archive(w/'results'/name)
archive(w/'reports/index-rows-final-analysis-20261211.md','analysis.md')
archive(w/'profiles/index-rows-20261211-host-tests.log',compress=True)
for p in sorted((w/'results').glob('index-rows-window[1-4]-*.json')):archive(p,Path('commands')/p.name)
archive(w/'receipts/index-rows-approval-20261211T013559Z.json',Path('receipts')/'approval.json')
for name in('gpu-lock-repair-20261211T013559Z.baseline.json','gpu-lock-repair-20261211T013559Z-recovery.json'):
 archive(w/'receipts'/name,Path('receipts')/name)
for name in ('index-rows-final-andromeda-kernel.log','index-rows-final-vivian-kernel.log'):archive(w/'receipts'/name,Path('receipts')/name,compress=True)
for name in('resource_sample.py','final_index_rows_audit.py','archive_index_rows_qualification.py'):
 archive(w/'scripts'/name,Path('scripts')/name)
corpus=json.loads((w/'benchmarks/realtext-v1/manifest.json').read_text());inputs=[]
for row in corpus['records']:
 if row['family']=='code'and row['seed']==20261205 and row['tokens']in(4096,32768,131072):
  p=Path(row['path']);assert hashlib.sha256(p.read_bytes()).hexdigest()==row['sha256'];archive(p,Path('inputs')/p.name,compress=True);inputs.append(row)
assert len(inputs)==3
(destination/'inputs/manifest.json').write_text(json.dumps(dict(family='code',seed=20261205,records=inputs,notes='Decompress input JSON before replay. Prompt KV/disk caches disabled in private runs; declared filesystem warmups, no cache purge.'),indent=2)+'\n')
for name in('micro-20261204T134339Z-index.jsonl','micro-20261204T135023Z-index.jsonl','micro-20261204T135516Z-index.jsonl','dma-20261205T214634Z-realtext-timeline-v2-bulk-micro-rank0.samples.jsonl','dma-20261205T214634Z-realtext-timeline-v2-bulk-micro-rank1.samples.jsonl'):
 p=w/'results'/name
 if p.exists():archive(p,Path('historical-model-inputs')/name,compress=True)
(destination/'PROVENANCE.json').write_text(json.dumps(raw_manifest,indent=2)+'\n')
manifest={str(p.relative_to(destination)):hashlib.sha256(p.read_bytes()).hexdigest()for p in sorted(destination.rglob('*'))if p.is_file()}
(destination/'SHA256SUMS.json').write_text(json.dumps(manifest,indent=2)+'\n')
print(json.dumps(dict(destination=str(destination),files=len(manifest)+1,bytes=sum(p.stat().st_size for p in destination.rglob('*')if p.is_file()),runs=runs)))
