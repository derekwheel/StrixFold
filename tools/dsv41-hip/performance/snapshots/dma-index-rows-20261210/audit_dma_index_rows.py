#!/usr/bin/env python3
"""Read-only identity and immutable-file verification of both hosts; never runs HIP or inference."""
import concurrent.futures,datetime,hashlib,json,subprocess,sys,urllib.request
from pathlib import Path
source=Path(sys.argv[1]).resolve()
w=Path.home()/'tfp/prefill-optimization'
sys.path.insert(0,str(source/'tools/dsv41-hip'))
import live_state
before=json.loads((w/'receipts/dma-index-rows-20261210T224216Z-before.json').read_text())
original=json.loads((source/'tools/dsv41-hip/performance/original-production.json').read_text())
current=json.loads((source/'tools/dsv41-hip/evidence/dma-gains-20261206/artifact/NATIVE-SHA256.json').read_text())
program=live_state.READ_HOST+'''\noriginal=ORIGINAL\ncurrent=CURRENT\ndef digest(p):\n with p.open('rb')as f:return hashlib.file_digest(f,'sha256').hexdigest()\ndef verify(root,manifest):\n for name,want in manifest.items():\n  if digest(root/name)!=want:raise RuntimeError('Immutable file mismatch: '+name)\n return len(manifest)\na=verify(h/'tfp/deploy-1m-vision/19e0e7d66b38',original['native_files'])\nb=verify(deploy,current)\ncandidate=h/'tfp/prefill-optimization/deploy/dma-index-rows-01cbd3e6a0bd'\nmeta=json.loads((candidate/'DEPLOY.json').read_text())\nassert meta['commit']=='01cbd3e6a0bdd803c25a28f2f16b8497e9236ce9'and meta['qualified']is False\nc=verify(candidate,json.loads((candidate/'NATIVE-SHA256.json').read_text()))\nd=verify(candidate,json.loads((candidate/'TOOLS-SHA256.json').read_text()))\nassert digest(candidate/'SOURCE.tar.gz')==meta['source_archive_sha256']\nprint(json.dumps(dict(original_files_verified=a,current_files_verified=b,candidate_native_files_verified=c,candidate_launcher_files_verified=d,candidate_qualified=False,candidate_activated=False)))\n'''
program=program.replace('ORIGINAL',repr(original)).replace('CURRENT',repr(current))
def inspect(host):
 args=['python3','-']if host=='andromeda'else['ssh','-o','BatchMode=yes','node0','python3','-']
 result=subprocess.run(args,input=program,text=True,capture_output=True,check=True,timeout=60)
 state,proof=[json.loads(s)for s in result.stdout.splitlines()]
 del state['config_b64']
 keys=('run','config_sha256','deploy','commit','kit_sha256','engine','lock','gpu_lock_owned','binary_sha256','bulk_env','listeners','original_config_sha256','original_current','source_head','source_branch','source_status')
 for key in keys:
  if state[key]!=before['hosts'][host][key]:raise RuntimeError(host+': changed '+key)
 assert state['available_bytes']>=8*2**30
 return host,dict(state=state,proof=proof)
with concurrent.futures.ThreadPoolExecutor(2)as pool:hosts=dict(pool.map(inspect,('andromeda','vivian')))
with urllib.request.urlopen(live_state.HEALTH,timeout=15)as response:health=json.load(response)
for key in ('model','context_length','max_batch_size'):
 assert health[key]==before['health'][key]
assert health['status']=='ok'and not health['warming']
out=w/'receipts/dma-index-rows-20261210T224216Z-after.json'
result=dict(utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),read_only=True,passed=True,hosts=hosts,health={k:health[k]for k in('status','warming','model','context_length','max_batch_size')},production_restarted=False,GPU_execution=False,preexisting_missing_gpu_lock_helpers=True)
with out.open('x')as f:json.dump(result,f,indent=2);f.write('\n')
print(json.dumps(dict(passed=True,receipt=str(out),hosts={h:r['proof']for h,r in hosts.items()})))
