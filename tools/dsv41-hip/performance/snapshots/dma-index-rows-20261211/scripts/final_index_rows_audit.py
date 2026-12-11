#!/usr/bin/env python3
"""Read-only final rollback, immutable artifacts and bounded kernel-journal audit."""
import argparse,concurrent.futures,datetime,hashlib,json,re,shlex,subprocess,sys
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--baseline',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
w=Path.home()/'tfp/prefill-optimization';source=w/'worktree';sys.path.insert(0,str(source/'tools/dsv41-hip'))
import live_state
proof=live_state.verify(a.baseline)
assert all(s['gpu_lock_owned']and s['available_bytes']>=8*2**30 and not s['listeners']['8181']for s in proof['hosts'].values())
original=json.loads((source/'tools/dsv41-hip/performance/original-production.json').read_text())
current=json.loads((source/'tools/dsv41-hip/evidence/dma-gains-20261206/artifact/NATIVE-SHA256.json').read_text())
program='''import hashlib,json
from pathlib import Path
h=Path.home();w=h/'tfp/prefill-optimization'
def digest(p):
 with p.open('rb')as f:return hashlib.file_digest(f,'sha256').hexdigest()
def verify(root,manifest):
 for name,want in manifest.items():
  if digest(root/name)!=want:raise RuntimeError('Immutable artifact mismatch: '+name)
 return len(manifest)
original=ORIGINAL_TABLE;current=CURRENT_TABLE
old=verify(h/'tfp/deploy-1m-vision/19e0e7d66b38',original['native_files'])
active=verify(w/'deploy/dma-adaptive-cadence-v1',current)
c=w/'deploy/dma-index-rows-01cbd3e6a0bd';metadata=json.loads((c/'DEPLOY.json').read_text())
assert metadata['commit']=='01cbd3e6a0bdd803c25a28f2f16b8497e9236ce9'and metadata['qualified']is False
native=verify(c,json.loads((c/'NATIVE-SHA256.json').read_text()))
tools=verify(c,json.loads((c/'TOOLS-SHA256.json').read_text()))
assert digest(c/'SOURCE.tar.gz')==metadata['source_archive_sha256']
print(json.dumps(dict(original_native_files=old,current_native_files=active,candidate_native_files=native,candidate_launcher_files=tools,candidate_promoted=False)))
'''.replace('ORIGINAL_TABLE',repr(original)).replace('CURRENT_TABLE',repr(current))
pattern=re.compile(r'amdgpu.*(?:fault|reset|timeout)|(?:gpu|memory).*aperture|(?:gpu|vm).*page.?fault|out of memory|oom-kill|killed process|ring.*timeout|mlx5.*(?:error|fail|timeout)',re.I)
def inspect(host):
 command=['python3','-']if host=='andromeda'else['ssh','-o','BatchMode=yes','node0','python3','-']
 result=subprocess.run(command,input=program,text=True,capture_output=True,timeout=60,check=True)
 artifacts=json.loads(result.stdout)
 command=['journalctl','-k','--since','2026-12-11 01:35:59 UTC','--no-pager','-o','short-iso-precise']
 if host=='vivian':command=['ssh','-o','BatchMode=yes','node0',shlex.join(command)]
 journal=subprocess.run(command,text=True,capture_output=True,timeout=30)
 path=w/'receipts'/('index-rows-final-'+host+'-kernel.log')
 with path.open('x')as f:f.write(journal.stdout)
 return host,dict(artifacts=artifacts,journal_returncode=journal.returncode,journal_available=journal.returncode==0 and not journal.stderr,journal_lines=len(journal.stdout.splitlines()),journal_matches=[line for line in journal.stdout.splitlines()if pattern.search(line)],journal=str(path),journal_sha256=hashlib.sha256(journal.stdout.encode()).hexdigest())
with concurrent.futures.ThreadPoolExecutor(2)as pool:checks=dict(pool.map(inspect,('andromeda','vivian')))
result=dict(utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),passed=proof['passed']and all(c['journal_available']and not c['journal_matches']for c in checks.values()),read_only=True,baseline=str(a.baseline),restored_production=proof,checks=checks,production_promotion=False)
with a.output.open('x')as f:json.dump(result,f,indent=2);f.write('\n')
print(json.dumps(dict(passed=result['passed'],output=str(a.output),checks=checks)))
raise SystemExit(0 if result['passed']else 1)
