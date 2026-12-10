#!/usr/bin/env python3
"""Compile/test the isolated integration without GPU execution, under a 2 GiB cgroup."""
import argparse,datetime,json,os,subprocess,time,hashlib
from pathlib import Path
W=Path.home()/'tfp/prefill-optimization'
p=argparse.ArgumentParser();p.add_argument('--metadata',type=Path,required=True);p.add_argument('--attempt',type=int,required=True);p.add_argument('--cpus',type=int,choices=(1,2),default=1);p.add_argument('--step',choices=('test','test-dsv41-hip-host','native-hip','dsv41-hip-gpu-test','host-executable'),required=True);p.add_argument('--host-binary',type=Path);a=p.parse_args()
m=json.loads(a.metadata.read_text());root=Path(m['worktree']);run=m['run']+'-a'+str(a.attempt)
quota=100 if a.cpus==1 else 300 # Two-core affinity is the hard CPU bound; CFS headroom avoids wake-test quota stalls.
unit='sf-index-validate-'+str(a.attempt)+'-'+m['run'].removeprefix('dma-index-rows-')+'.scope'
logpath=W/'profiles'/(run+'-build.log');result=W/'results'/(run+'-build.json');progress=W/'results'/(run+'-progress.json')
shell=r'''
source "$HOME/tfp/env.sh"
exec systemd-run --user --scope --quiet --unit="$2" -p MemoryHigh=1792M -p MemoryMax=2G -p MemorySwapMax=0 -p CPUQuota="$3%" \
 env -u HIPCC_COMPILE_FLAGS_APPEND -u HIPCC_LINK_FLAGS_APPEND \
 ZIG_LOCAL_CACHE_DIR="$1/.zig-cache" ZIG_GLOBAL_CACHE_DIR="$HOME/tfp/prefill-optimization/cache/orenaksakal-integration-20261210T210912Z-zig-global" \
 taskset -c "$4" nice -n 19 ionice -c3 "$HOME/opt/zig/zig" build -j1 --maxrss 1879048192 \
 "$5" \
 -Dhip-arch=gfx1151 -Drocm="$ROCM_PATH" -Dhipcc="$ROCM_PATH/bin/hipcc" \
 -Dhip-include="$ROCM_PATH/include" -Dhip-device-lib="$ROCM_PATH/lib/llvm/amdgcn/bitcode" \
 -Dhip-triton-kit="$HOME/tfp/tri/kit/gfx1151" --summary all
'''
target=a.step
if a.step=='host-executable':
 assert a.host_binary and a.host_binary.is_file() and a.host_binary.resolve().is_relative_to(root/'.zig-cache')
 target=str(a.host_binary.resolve())
 shell=shell[:shell.index(' taskset -c')]+r''' taskset -c "$4" nice -n 19 ionice -c3 "$5"
'''
def available():return int(next(x.split()[1]for x in Path('/proc/meminfo').read_text().splitlines()if x.startswith('MemAvailable:')))*1024
assert available()>=10*2**30
assert not result.exists() and not logpath.exists()
def source_digest():
 files=subprocess.check_output(['git','-C',str(root),'ls-files','--cached','--others','--exclude-standard','-z','--','zig','build.zig','build.zig.zon']).decode().split('\0')
 hashes={f:hashlib.sha256((root/f).read_bytes()).hexdigest()for f in files if f}
 return hashlib.sha256(json.dumps(hashes,sort_keys=True).encode()).hexdigest()
source_commit=subprocess.check_output(['git','-C',str(root),'rev-parse','HEAD'],text=True).strip()
source_hash=source_digest()
started=time.monotonic();peak=0;minimum=available();failure=None;cg=None;child=None
print(json.dumps(dict(started=True,unit=unit,worktree=str(root),memory_max_gib=2,cpu_quota_percent=quota,gpu_execution=False,log=str(logpath))),flush=True)
with logpath.open('x')as log:
 logpath.chmod(0o600)
 child=subprocess.Popen(['bash','-lc',shell,'sf-oren-validator',str(root),unit,str(quota),'8'if a.cpus==1 else'8,9',target],cwd=root,stdout=log,stderr=subprocess.STDOUT)
 try:
  while child.poll()is None:
   minimum=min(minimum,available())
   if minimum<8*2**30:failure='MemAvailable below 8 GiB';break
   if time.monotonic()-started>1800:failure='30-minute build-only wall limit';break
   if cg is None:
    r=subprocess.run(['systemctl','--user','show',unit,'--value','-p','ControlGroup'],capture_output=True,text=True)
    if r.returncode==0 and r.stdout.strip():cg=Path('/sys/fs/cgroup')/r.stdout.strip().lstrip('/')
   if cg:
    try:peak=max(peak,int((cg/'memory.peak').read_text()))
    except(OSError,ValueError):pass
   progress.write_text(json.dumps(dict(unit=unit,elapsed_seconds=time.monotonic()-started,mem_available_min_gib=minimum/2**30,memory_peak_gib=peak/2**30,log=str(logpath))))
   time.sleep(2)
 finally:
  if child.poll()is None:
   subprocess.run(['systemctl','--user','stop',unit],capture_output=True,timeout=20)
   child.wait(timeout=20)
 if source_digest()!=source_hash:failure='Native source changed during validation'
 r=dict(source_commit=source_commit,source_sha256=source_hash,utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),metadata=str(a.metadata),worktree=str(root),unit=unit,step=a.step,returncode=child.returncode,aborted=failure,elapsed_seconds=time.monotonic()-started,cpu_quota_percent=quota,memory_max_bytes=2*2**30,mem_available_min_bytes=minimum,memory_peak_bytes=peak,log=str(logpath),gpu_execution=False,limits='CPU-only compilation and host tests; GPU test executables built but not run. No model unload or experimental deployment.')
 with result.open('x')as f:json.dump(r,f,indent=2);f.write('\n')
 result.chmod(0o600);print(json.dumps(r),flush=True)
raise SystemExit(0 if child.returncode==0 and failure is None else 1)
