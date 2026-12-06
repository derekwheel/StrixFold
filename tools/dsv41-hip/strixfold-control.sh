#!/usr/bin/env bash
# Control the existing Andromeda/Vivian deployment without replacing its production config.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash tools/dsv41-hip/strixfold-control.sh prepare
       strixfold.sh start   base|dma-off|dma-on
       strixfold.sh restart base|dma-off|dma-on
       strixfold.sh stop
       strixfold.sh status

prepare  Create/check separate configs and copy them to node0; no model starts.
start    Start the chosen mode; an already-running server is not stopped.
restart  Validate/copy the chosen config, then stop the current mode and start it.
stop     Stop both ranks using the latest run's recorded configuration.
status   Show both ranks and their GPU locks.

base     Original production configuration and deployment.
dma-off  Latest tested branch build, legacy TCP bulk path, inline progress.
dma-on   Latest tested branch build, direct GPU DMA-BUF RDMA, two producer regions.

Run on Andromeda in a persistent terminal/tmux session. No arguments print help.
Changing modes restarts both ranks. Model files and original caches stay intact.
EOF
}

mode_config() {
  case "$1" in
    base) printf '%s\n' "$PRODUCTION_CONF" ;;
    dma-off) printf '%s\n' "$WORKSPACE/config/strixfold-dma-off-7c845b73210d.conf" ;;
    dma-on) printf '%s\n' "$WORKSPACE/config/strixfold-dma-on-7c845b73210d.conf" ;;
    *) printf 'Unknown mode: %s (use base, dma-off or dma-on)\n' "$1" >&2; return 2 ;;
  esac
}

active_config() {
  python3 - "$HOME/tfp/run/serve/latest/resolved-rank1.json" "$PRODUCTION_CONF" <<'PY'
import json, sys
from pathlib import Path
record, fallback = map(Path, sys.argv[1:])
if not record.exists():
    print(fallback)
else:
    candidate = Path(json.loads(record.read_text())["config"])
    if not candidate.is_file() or not candidate.is_relative_to(Path.home()):
        raise SystemExit("Latest run's config is missing/outside this home; inspect before stopping.")
    print(candidate)
PY
}

lifecycle() {
  local config=$1 action=$2
  (
    cd "$LAUNCHER" || return
    unset RUN_ID
    TF_SERVE_CONF="$config" ./first_light.sh "$action" 9>&-
  )
}

check_builds() {
  python3 - "$WORKSPACE/deploy/dma-adaptive-cadence-v1/DEPLOY.json" <<'PY' || return
import json, sys
from pathlib import Path
p = Path(sys.argv[1])
expected = "7c845b73210d63aa71094fb6385dc3afce703ac8"
if json.loads(p.read_text())["commit"] != expected:
    raise SystemExit("Local tested-build identity differs; inspect before starting.")
if not (p.parent / "native-hip/bin/tensorfold-native").is_file():
    raise SystemExit("Local tested binary is missing.")
PY
  ssh -o BatchMode=yes -o ConnectTimeout=10 node0 \
    'test -x "$HOME/tfp/prefill-optimization/deploy/dma-adaptive-cadence-v1/native-hip/bin/tensorfold-native" && cat "$HOME/tfp/prefill-optimization/deploy/dma-adaptive-cadence-v1/DEPLOY.json"' |
    python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d["commit"]=="7c845b73210d63aa71094fb6385dc3afce703ac8" else "Remote tested-build identity differs")'
}

prepare_configs() {
  check_builds || return
  python3 - "$PRODUCTION_CONF" "$WORKSPACE/config" <<'PY' || return
from pathlib import Path
import hashlib, sys
base, directory = map(Path, sys.argv[1:])
source = base.read_bytes()
directory.mkdir(parents=True, exist_ok=True)
for mode in ("off", "on"):
    enabled = mode == "on"
    values = {
        "TF_COLL_BULK": "rdma_dmabuf" if enabled else "legacy",
        "TF_COLL_BULK_PROGRESS": "worker" if enabled else "inline",
        "TF_COLL_BULK_INFLIGHT": "2" if enabled else "1",
        "TF_COLL_BULK_SCHED": "oldest_first" if enabled else "round_robin",
        "TF_COLL_BULK_CHUNK_MIB": "4", "TF_COLL_BULK_WINDOW": "4",
        "TF_COLL_BULK_SIGNAL_EVERY": "1", "TF_COLL_BULK_CPU": "7",
        "TF_COLL_BULK_PRODUCER_POLL_US": "0",
        "TF_COLL_BULK_PRODUCER_POLL_MIN_ROWS": "0",
        "TF_COLL_BULK_PRODUCER_FENCE": "event",
        "TF_COLL_BULK_PRODUCER_TILES": "2" if enabled else "1",
    }
    flags = " ".join(k + "=" + v for k, v in values.items())
    cache = "vision-rdma-dmabuf-7c845b73210d" if enabled else "vision-rdma-legacy-7c845b73210d"
    suffix = (
        "\n\n# strixfold-control.sh: separate config, original model/cache paths preserved.\n"
        "DEPLOY_DIR='$HOME/tfp/prefill-optimization/deploy/dma-adaptive-cadence-v1'\n"
        f"PROMPT_DISK_DIR='$HOME/strixfold-cache/{cache}'\n"
        "COLL_STATS=1\n"
        f"STRIXFOLD_BULK_ENV='{flags}'\n"
        'WRAP0="${WRAP0:-} /usr/bin/env -u TF_COLL_BULK_PRODUCER_POLL_FILE -u TF_DS_PREFILL_PRODUCER_TILES_FILE $STRIXFOLD_BULK_ENV"\n'
        'WRAP1="${WRAP1:-} /usr/bin/env -u TF_COLL_BULK_PRODUCER_POLL_FILE -u TF_DS_PREFILL_PRODUCER_TILES_FILE $STRIXFOLD_BULK_ENV"\n'
        "unset STRIXFOLD_BULK_ENV\n"
    )
    target = directory / f"strixfold-dma-{mode}-7c845b73210d.conf"
    content = source + suffix.encode()
    if target.exists():
        if target.read_bytes() != content:
            raise SystemExit(f"Config differs; review rather than overwrite: {target}")
    else:
        with target.open("xb") as f:
            f.write(content)
        target.chmod(0o600)
    print(f"Prepared {target} SHA256={hashlib.sha256(content).hexdigest()}")
PY
  bash -n "$WORKSPACE/config/strixfold-dma-off-7c845b73210d.conf" || return
  bash -n "$WORKSPACE/config/strixfold-dma-on-7c845b73210d.conf" || return
  ssh -o BatchMode=yes -o ConnectTimeout=10 node0 \
    'mkdir -p "$HOME/tfp/prefill-optimization/config"' || return
  scp -p "$WORKSPACE/config/strixfold-dma-off-7c845b73210d.conf" \
    "$WORKSPACE/config/strixfold-dma-on-7c845b73210d.conf" node0:tfp/prefill-optimization/config/
}

prepare_mode() {
  local mode=$1
  mode_config "$mode" >/dev/null || return
  if [[ $mode != base ]]; then prepare_configs; fi
}

dispatch() {
  local action=$1 mode=${2:-} config
  case "$action" in
    prepare) prepare_configs ;;
    start|restart)
      prepare_mode "$mode" || return
      config=$(mode_config "$mode") || return
      if [[ $action == restart ]]; then
        local previous
        previous=$(active_config) || return
        lifecycle "$previous" down || return
      fi
      lifecycle "$config" up || return
      lifecycle "$config" status
      ;;
    stop)
      config=$(active_config) || return
      lifecycle "$config" down || return
      lifecycle "$config" status
      ;;
    status) config=$(active_config) || return; lifecycle "$config" status ;;
  esac
}

main() {
  local action=${1:-help}
  case "$action" in
    help|-h|--help) usage; return 0 ;;
    start|restart)
      [[ $# == 2 ]] || { usage >&2; return 2; }
      case "$2" in base|dma-off|dma-on) ;; *) usage >&2; return 2 ;; esac
      ;;
    prepare|stop|status) [[ $# == 1 ]] || { usage >&2; return 2; } ;;
    *) usage >&2; return 2 ;;
  esac
  WORKSPACE="$HOME/tfp/prefill-optimization"
  PRODUCTION_CONF="$HOME/tfp/run/conf/production-vision.conf"
  LAUNCHER="$HOME/tfp/deploy-1m-vision/19e0e7d66b38/tools/dsv41-hip"
  [[ -x $LAUNCHER/first_light.sh && -f $PRODUCTION_CONF ]] || {
    printf 'Expected Andromeda installation is missing.\n' >&2; return 1;
  }
  source "$HOME/tfp/env.sh"
  mkdir -p "$WORKSPACE"
  exec 9>"$WORKSPACE/strixfold-control.lock"
  flock -n 9 || { printf 'Another strixfold-control command is running.\n' >&2; return 1; }
  dispatch "$@"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
