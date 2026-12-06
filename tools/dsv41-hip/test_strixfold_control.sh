#!/usr/bin/env bash
# Check mode selection and failure ordering with mocked lifecycle calls; never starts an engine.
set -euo pipefail
cd "$(dirname "$0")"
source ./strixfold-control.sh
WORKSPACE=/unused-workspace
PRODUCTION_CONF=/unused-production.conf
(
  test_dir=$(mktemp -d)
  trap 'rm -f "$test_dir/first_light.sh" "$test_dir/controller.lock"; rmdir "$test_dir"' EXIT
  LAUNCHER=$test_dir
  cat > "$test_dir/first_light.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $TF_SERVE_CONF == /unused-production.conf && $1 == status ]]
[[ ! -e /proc/self/fd/9 ]]
EOF
  chmod +x "$test_dir/first_light.sh"
  exec 9>"$test_dir/controller.lock"
  lifecycle /unused-production.conf status
  [[ -e /proc/self/fd/9 ]]
)
calls=()
fail_prepare=0
fail_down=0
fail_up=0
prepare_mode() {
  calls+=("prepare:$1")
  [[ $fail_prepare == 0 ]]
}
active_config() { printf '%s\n' /previous-mode.conf; }
lifecycle() {
  calls+=("$2:$1")
  [[ $2 != down || $fail_down == 0 ]] && [[ $2 != up || $fail_up == 0 ]]
}
expect_calls() {
  [[ ${calls[*]} == "$1" ]] || {
    printf 'Expected: %s\nActual: %s\n' "$1" "${calls[*]}" >&2
    exit 1
  }
}
dispatch start dma-on
expect_calls 'prepare:dma-on up:/unused-workspace/config/strixfold-dma-on-7c845b73210d.conf status:/unused-workspace/config/strixfold-dma-on-7c845b73210d.conf'
calls=()
dispatch restart dma-off
expect_calls 'prepare:dma-off down:/previous-mode.conf up:/unused-workspace/config/strixfold-dma-off-7c845b73210d.conf status:/unused-workspace/config/strixfold-dma-off-7c845b73210d.conf'
calls=()
fail_prepare=1
if dispatch restart dma-on; then exit 1; fi
expect_calls 'prepare:dma-on'
calls=()
fail_prepare=0
fail_down=1
if dispatch restart base; then exit 1; fi
expect_calls 'prepare:base down:/previous-mode.conf'
calls=()
fail_down=0
fail_up=1
if dispatch start dma-on; then exit 1; fi
expect_calls 'prepare:dma-on up:/unused-workspace/config/strixfold-dma-on-7c845b73210d.conf'
calls=()
fail_up=0
dispatch stop
expect_calls 'down:/previous-mode.conf status:/previous-mode.conf'
calls=()
dispatch status
expect_calls 'status:/previous-mode.conf'
calls=()
active_config() { return 1; }
if dispatch stop; then exit 1; fi
expect_calls ''
[[ $(mode_config base) == /unused-production.conf ]]
if mode_config invalid >/dev/null 2>&1; then exit 1; fi
if main start invalid >/dev/null 2>&1; then exit 1; fi
if main restart >/dev/null 2>&1; then exit 1; fi
main --help >/dev/null
printf 'PASS: mode selection, failure ordering, missing config, controller FD excluded from child.\n'
