#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
suite="${1:-all}"

usage() {
	echo "usage: test-upgrade.sh [all|activation|env|health]" >&2
	exit 2
}

case "$suite" in
all | activation | env | health) ;;
*) usage ;;
esac

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

cat >"$tmp/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$FAKE_NIX_LOG"
if [ "${1:-}" != eval ]; then
	echo "unexpected nix invocation: $*" >&2
	exit 1
fi
mode=""
apply=""
previous=""
for arg in "$@"; do
	if [ "$previous" = "--apply" ]; then
		apply="$arg"
	fi
	previous="$arg"
	case "$arg" in
	*'#workloadMetadata') mode=metadata ;;
	*'#incusConfigurations') mode=configurations ;;
	esac
done
case "$mode" in
metadata)
	cat <<'JSON'
{
  "media-arr": {"remote": "tiny1", "project": "arr", "cacheUrl": "http://cache.bridge:5751", "routes": {}},
  "oci-svc": {"remote": "tiny1", "project": "ops", "cacheUrl": "http://cache.bridge:5751", "routes": {}},
  "bad-path": {"remote": "tiny1", "project": "default", "cacheUrl": "http://cache.bridge:5751", "routes": {}}
}
JSON
	;;
configurations)
	case "$apply" in
	*mapAttrs*)
		echo "nix eval must not evaluate every workload to get one toplevel" >&2
		exit 1
		;;
	*'builtins.hasAttr "media-arr"'*)
		printf '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-media-arr-24.11'
		;;
	*'builtins.hasAttr "bad-path"'*)
		printf 'not-a-store-path'
		;;
	*'builtins.hasAttr "oci-svc"'*)
		printf ''
		;;
	*)
		echo "unexpected incusConfigurations apply expression: $apply" >&2
		exit 1
		;;
	esac
	;;
*)
	echo "unexpected nix eval invocation: $*" >&2
	exit 1
	;;
esac
EOF
chmod +x "$tmp/bin/nix"

cat >"$tmp/bin/incus" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "${1:-}" != exec ]; then
	echo "unexpected incus invocation: $*" >&2
	exit 1
fi
line=""
for arg in "$@"; do
	if [ -n "$line" ]; then
		line+="|"
	fi
	line+="$arg"
done
operation=""
for arg in "$@"; do
	case "$arg" in
	*/bin/nix) operation=copy ;;
	*/bin/nix-env) operation=profile ;;
	*/bin/switch-to-configuration) operation=switch ;;
	readlink) operation=current ;;
	*/bin/healthcheck) operation=health ;;
	esac
done
if [ -z "$operation" ]; then
	echo "unexpected guest command: $*" >&2
	exit 99
fi
if [ "$operation" = current ]; then
	if grep -qF '/bin/switch-to-configuration|switch' "$FAKE_INCUS_LOG"; then
		operation=current-after-switch
	else
		operation=current-initial
	fi
	printf '%s|%s\n' "$line" "$operation" >>"$FAKE_INCUS_LOG"
else
	printf '%s\n' "$line" >>"$FAKE_INCUS_LOG"
fi
case "${FAKE_INCUS_FAIL:-}:$operation" in
copy:copy | profile:profile | switch:switch | current-initial:current-initial | current-after-switch:current-after-switch) exit 1 ;;
transport:switch) exit 255 ;;
esac
case "$operation" in
current-initial)
	printf '%s\n' "${FAKE_INITIAL_CURRENT_SYSTEM:-/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-media-arr-24.10}"
	;;
current-after-switch)
	printf '%s\n' "${FAKE_CURRENT_SYSTEM:-/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-media-arr-24.11}"
	;;
health)
	calls="$(grep -c '/run/current-system/sw/bin/healthcheck' "$FAKE_INCUS_LOG" || true)"
	mode="${FAKE_HEALTH_MODE:-success}"
	case "$mode" in
	success)
		printf 'healthy\n'
		;;
	fail)
		printf '%s attempt %s\n' "${FAKE_HEALTH_OUTPUT:-unhealthy}" "$calls" >&2
		exit "${FAKE_HEALTH_EXIT:-1}"
		;;
	fail-once)
		if [ "$calls" -eq 1 ]; then
			printf 'unhealthy attempt %s\n' "$calls" >&2
			exit "${FAKE_HEALTH_EXIT:-1}"
		fi
		printf 'healthy\n'
		;;
	hang-once)
		if [ "$calls" -eq 1 ]; then
			exec sleep 5
		fi
		printf 'healthy\n'
		;;
	fail-then-late-success)
		if [ "$calls" -eq 1 ]; then
			printf 'unhealthy attempt %s\n' "$calls" >&2
			exit "${FAKE_HEALTH_EXIT:-7}"
		fi
		sleep 1.2
		printf 'healthy\n'
		;;
	*)
		echo "unknown FAKE_HEALTH_MODE: $mode" >&2
		exit 98
		;;
	esac
	;;
esac
EOF
chmod +x "$tmp/bin/incus"

real_timeout="$(command -v timeout)"
export REAL_TIMEOUT="$real_timeout"
cat >"$tmp/bin/timeout" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
limit="$1"
shift
if [ "${FAKE_TIMEOUT_BYPASS:-0}" = 1 ]; then
	printf '%s\n' "$limit" >>"$FAKE_TIMEOUT_LOG"
	exec "$@"
fi
exec "$REAL_TIMEOUT" "$limit" "$@"
EOF
chmod +x "$tmp/bin/timeout"

export PATH="$tmp/bin:$PATH"
export FAKE_NIX_LOG="$tmp/nix.log"
export FAKE_INCUS_LOG="$tmp/incus.log"
export FAKE_TIMEOUT_LOG="$tmp/timeout.log"

toplevel="/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-media-arr-24.11"
old_toplevel="/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-media-arr-24.10"
test_cache_url="http://cache.test:5751"
copy_cmd="exec|--project|arr|tiny1:media-arr|--|/run/current-system/sw/bin/nix|--extra-experimental-features|nix-command|--option|narinfo-cache-negative-ttl|0|copy|--from|$test_cache_url|$toplevel"
profile_cmd="exec|--project|arr|tiny1:media-arr|--|/run/current-system/sw/bin/nix-env|--profile|/nix/var/nix/profiles/system|--set|$toplevel"
switch_cmd="exec|--project|arr|tiny1:media-arr|--|$toplevel/bin/switch-to-configuration|switch"
current_cmd="exec|--project|arr|tiny1:media-arr|--|readlink|-f|/run/current-system"
initial_current_cmd="$current_cmd|current-initial"
after_switch_current_cmd="$current_cmd|current-after-switch"
health_cmd="exec|--project|arr|tiny1:media-arr|--|/run/current-system/sw/bin/healthcheck"
live_line="upgrade: media-arr live $toplevel"
unchanged_line="upgrade: media-arr unchanged $toplevel"

pass=0
fail=0

reset_case() {
	: >"$FAKE_NIX_LOG"
	: >"$FAKE_INCUS_LOG"
	: >"$FAKE_TIMEOUT_LOG"
	unset FAKE_INCUS_FAIL \
		FAKE_INITIAL_CURRENT_SYSTEM FAKE_CURRENT_SYSTEM \
		FAKE_HEALTH_MODE FAKE_HEALTH_EXIT FAKE_HEALTH_OUTPUT \
		FAKE_TIMEOUT_BYPASS \
		UPGRADE_HEALTH_TIMEOUT UPGRADE_POLL_INTERVAL UPGRADE_HEALTH_CALL_TIMEOUT \
		CI INCUS_CONF
	export UPGRADE_CACHE_URL="$test_cache_url"
}

run_upgrade() {
	set +e
	output="$("$root/scripts/upgrade.sh" "$@" 2>&1)"
	status=$?
	set -e
}

run_upgrade_timed() {
	local started_ns
	started_ns="$(date +%s%N)"
	run_upgrade "$@"
	elapsed_ns=$(($(date +%s%N) - started_ns))
}

count_incus() {
	grep -cF -- "$1" "$FAKE_INCUS_LOG" || true
}

assert_count() {
	local desc="$1" needle="$2" expected="$3"
	assert_eq "$desc" "$expected" "$(count_incus "$needle")"
}

assert_no_activation() {
	local desc="$1"
	assert_count "$desc: no cache copy" 'copy|--from' 0
	assert_count "$desc: no profile set" '--profile|/nix/var/nix/profiles/system' 0
	assert_count "$desc: no switch" '/bin/switch-to-configuration|switch' 0
}

assert_eq() {
	local desc="$1" expected="$2" actual="$3"
	if [ "$expected" = "$actual" ]; then
		pass=$((pass + 1))
		printf 'ok - %s\n' "$desc"
	else
		fail=$((fail + 1))
		printf 'FAIL - %s\n  expected: %s\n  actual:   %s\n' "$desc" "$expected" "$actual" >&2
	fi
}

assert_nonzero() {
	local desc="$1" code="$2"
	if [ "$code" -ne 0 ]; then
		pass=$((pass + 1))
		printf 'ok - %s\n' "$desc"
	else
		fail=$((fail + 1))
		printf 'FAIL - %s\n  expected nonzero status, got 0\n' "$desc" >&2
	fi
}

assert_empty() {
	assert_eq "$1" "" "$2"
}

assert_contains() {
	local desc="$1" needle="$2" haystack="$3"
	if [[ "$haystack" == *"$needle"* ]]; then
		pass=$((pass + 1))
		printf 'ok - %s\n' "$desc"
	else
		fail=$((fail + 1))
		printf 'FAIL - %s\n  expected to contain: %s\n  actual: %s\n' "$desc" "$needle" "$haystack" >&2
	fi
}

assert_not_contains() {
	local desc="$1" needle="$2" haystack="$3"
	if [[ "$haystack" != *"$needle"* ]]; then
		pass=$((pass + 1))
		printf 'ok - %s\n' "$desc"
	else
		fail=$((fail + 1))
		printf 'FAIL - %s\n  expected not to contain: %s\n  actual: %s\n' "$desc" "$needle" "$haystack" >&2
	fi
}

assert_at_least() {
	local desc="$1" minimum="$2" actual="$3"
	if [ "$actual" -ge "$minimum" ]; then
		pass=$((pass + 1))
		printf 'ok - %s\n' "$desc"
	else
		fail=$((fail + 1))
		printf 'FAIL - %s\n  expected at least: %s\n  actual: %s\n' "$desc" "$minimum" "$actual" >&2
	fi
}

assert_less_than() {
	local desc="$1" maximum="$2" actual="$3"
	if [ "$actual" -lt "$maximum" ]; then
		pass=$((pass + 1))
		printf 'ok - %s\n' "$desc"
	else
		fail=$((fail + 1))
		printf 'FAIL - %s\n  expected less than: %s\n  actual: %s\n' "$desc" "$maximum" "$actual" >&2
	fi
}

run_activation_suite() {
	reset_case
	run_upgrade 'bad/name'
	assert_nonzero "invalid name fails" "$status"
	assert_empty "invalid name fails before nix evaluation" "$(cat "$FAKE_NIX_LOG")"
	assert_empty "invalid name fails before any incus call" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	run_upgrade missing
	assert_nonzero "unknown name fails" "$status"
	assert_empty "unknown name fails before any incus call" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	run_upgrade oci-svc
	assert_nonzero "OCI name fails" "$status"
	assert_empty "OCI name fails before any incus call" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	run_upgrade bad-path
	assert_nonzero "invalid toplevel fails" "$status"
	assert_empty "invalid toplevel fails before any incus call" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	run_upgrade media-arr
	assert_eq "valid workload exits zero" "0" "$status"
	assert_contains "metadata is evaluated as one attrset" "#workloadMetadata" "$(cat "$FAKE_NIX_LOG")"
	assert_contains "toplevel evaluation reads incusConfigurations" "#incusConfigurations" "$(cat "$FAKE_NIX_LOG")"
	assert_contains "toplevel evaluation selects only the requested workload" 'builtins.hasAttr "media-arr"' "$(cat "$FAKE_NIX_LOG")"
	assert_not_contains "toplevel evaluation does not force every workload" "mapAttrs" "$(cat "$FAKE_NIX_LOG")"
	assert_contains "toplevel evaluation enables IFD" "allow-import-from-derivation true" "$(cat "$FAKE_NIX_LOG")"
	assert_contains "remote and project resolve from workloadMetadata" "exec|--project|arr|tiny1:media-arr|--|" "$(cat "$FAKE_INCUS_LOG")"
	assert_contains "toplevel resolves from incusConfigurations" "$toplevel" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	run_upgrade media-arr
	assert_eq "activation, verification, and health commands and order" "$(printf '%s\n%s\n%s\n%s\n%s\n%s' "$initial_current_cmd" "$copy_cmd" "$profile_cmd" "$switch_cmd" "$after_switch_current_cmd" "$health_cmd")" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	export FAKE_INITIAL_CURRENT_SYSTEM="$toplevel"
	run_upgrade media-arr
	assert_eq "already-live workload exits zero" "0" "$status"
	assert_no_activation "already-live workload"
	assert_count "already-live workload performs only the initial read" 'readlink' 1
	assert_count "already-live workload logs initial current phase" 'current-initial' 1
	assert_count "already-live workload skips post-switch read" 'current-after-switch' 0
	assert_count "already-live workload checks health once" '/run/current-system/sw/bin/healthcheck' 1
	assert_count "already-live workload makes only initial-current and health calls" 'exec|' 2
	assert_eq "already-live workload prints unchanged line once" "$unchanged_line" "$output"
	assert_not_contains "already-live workload does not print live line" "$live_line" "$output"

	reset_case
	export FAKE_INCUS_FAIL=current-initial
	run_upgrade media-arr
	assert_eq "failed initial current read falls back to activation" "0" "$status"
	assert_count "failed initial current read is attempted" 'current-initial' 1
	assert_count "failed initial current read still copies" 'copy|--from' 1
	assert_count "failed initial current read still sets profile" '--profile|/nix/var/nix/profiles/system' 1
	assert_count "failed initial current read still switches" '/bin/switch-to-configuration|switch' 1
	assert_count "failed initial current read verifies current system after switch" 'current-after-switch' 1
	assert_eq "failed initial current read prints live line once" "$live_line" "$output"

	reset_case
	export FAKE_INCUS_FAIL=copy
	run_upgrade media-arr
	assert_nonzero "cache failure exits nonzero" "$status"
	assert_eq "cache failure stops before profile set and switch" "$(printf '%s\n%s' "$initial_current_cmd" "$copy_cmd")" "$(cat "$FAKE_INCUS_LOG")"
	assert_contains "cache failure message" "cache copy failed" "$output"

	reset_case
	export FAKE_INCUS_FAIL=profile
	run_upgrade media-arr
	assert_nonzero "profile-set failure exits nonzero" "$status"
	assert_eq "profile-set failure stops before switch" "$(printf '%s\n%s\n%s' "$initial_current_cmd" "$copy_cmd" "$profile_cmd")" "$(cat "$FAKE_INCUS_LOG")"
	assert_contains "profile-set failure message" "profile set failed" "$output"

	reset_case
	export FAKE_INCUS_FAIL=switch
	run_upgrade media-arr
	assert_nonzero "switch failure exits nonzero" "$status"
	assert_eq "switch failure runs activation exactly once" "$(printf '%s\n%s\n%s\n%s' "$initial_current_cmd" "$copy_cmd" "$profile_cmd" "$switch_cmd")" "$(cat "$FAKE_INCUS_LOG")"
	assert_count "switch failure performs only the initial current read" 'readlink' 1
	assert_count "switch failure does not verify current system" 'current-after-switch' 0
	assert_not_contains "switch failure does not run healthcheck" "healthcheck" "$(cat "$FAKE_INCUS_LOG")"
	assert_contains "switch failure message" "switch failed" "$output"

	reset_case
	export FAKE_INCUS_FAIL=transport
	run_upgrade media-arr
	assert_nonzero "transport failure exits nonzero" "$status"
	assert_eq "transport failure runs activation exactly once" "$(printf '%s\n%s\n%s\n%s' "$initial_current_cmd" "$copy_cmd" "$profile_cmd" "$switch_cmd")" "$(cat "$FAKE_INCUS_LOG")"
	assert_count "transport failure performs only the initial current read" 'readlink' 1
	assert_count "transport failure does not verify current system" 'current-after-switch' 0
	assert_not_contains "transport failure does not run healthcheck" "healthcheck" "$(cat "$FAKE_INCUS_LOG")"
	assert_contains "transport failure asks operator to inspect the guest" "inspect the guest" "$output"

	reset_case
	export UPGRADE_CACHE_URL="http://cache.example:5000"
	run_upgrade media-arr
	assert_eq "cache URL override exits zero" "0" "$status"
	assert_contains "cache URL override reaches copy" "copy|--from|http://cache.example:5000|$toplevel" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	unset UPGRADE_CACHE_URL
	run_upgrade media-arr
	assert_eq "metadata cache URL is used when env is unset" "0" "$status"
	assert_contains "metadata cache URL reaches copy" "copy|--from|http://cache.bridge:5751|$toplevel" "$(cat "$FAKE_INCUS_LOG")"
}

run_health_suite() {
	reset_case
	export FAKE_CURRENT_SYSTEM="$old_toplevel"
	run_upgrade media-arr
	assert_nonzero "current-system mismatch exits nonzero" "$status"
	assert_contains "current-system mismatch reports expected and actual" "current system mismatch" "$output"
	assert_contains "current-system mismatch reports actual path" "$old_toplevel" "$output"
	assert_count "current-system mismatch checks after switch" 'current-after-switch' 1
	assert_not_contains "current-system mismatch stops before health" "healthcheck" "$(cat "$FAKE_INCUS_LOG")"
	assert_not_contains "current-system mismatch does not print live line" "$live_line" "$output"

	reset_case
	run_upgrade media-arr
	assert_eq "healthcheck success exits zero" "0" "$status"
	assert_eq "healthcheck success prints live line once" "$live_line" "$output"
	assert_eq "healthcheck runs directly through incus exec" "$health_cmd" "$(grep healthcheck "$FAKE_INCUS_LOG")"

	reset_case
	export FAKE_INITIAL_CURRENT_SYSTEM="$toplevel"
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=0.1
	export FAKE_HEALTH_MODE=fail FAKE_HEALTH_EXIT=7 FAKE_HEALTH_OUTPUT="probe not ready"
	run_upgrade_timed media-arr
	assert_nonzero "already-live unhealthy workload exits nonzero" "$status"
	assert_no_activation "already-live unhealthy workload"
	assert_count "already-live unhealthy workload performs only the initial read" 'readlink' 1
	assert_count "already-live unhealthy workload skips post-switch read" 'current-after-switch' 0
	assert_at_least "already-live unhealthy workload polls health" 2 "$(count_incus '/run/current-system/sw/bin/healthcheck')"
	assert_contains "already-live unhealthy workload reports health failure" "healthcheck failed" "$output"
	assert_not_contains "already-live unhealthy workload does not print live line" "$live_line" "$output"

	reset_case
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=0.1
	export FAKE_HEALTH_MODE=fail-once FAKE_HEALTH_EXIT=7
	run_upgrade media-arr
	assert_eq "transient health failure recovers" "0" "$status"
	assert_contains "transient health failure prints live line" "$live_line" "$output"
	assert_contains "transient health failure reports retry progress" "upgrade: media-arr healthcheck attempt 1 failed (exit 7); retrying" "$output"
	assert_eq "transient health failure polls twice" "2" "$(count_incus '/run/current-system/sw/bin/healthcheck')"
	assert_eq "transient health failure runs profile set once" "1" "$(count_incus '--profile|/nix/var/nix/profiles/system')"
	assert_eq "transient health failure runs switch once" "1" "$(count_incus '/bin/switch-to-configuration|switch')"

	reset_case
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=0.1
	export FAKE_HEALTH_MODE=fail FAKE_HEALTH_EXIT=7 FAKE_HEALTH_OUTPUT="probe not ready"
	run_upgrade_timed media-arr
	assert_nonzero "persistent health failure exits nonzero" "$status"
	assert_at_least "persistent health failure waits for deadline" 900000000 "$elapsed_ns"
	assert_contains "persistent health failure reports last status" "exit 7" "$output"
	health_calls="$(count_incus '/run/current-system/sw/bin/healthcheck')"
	assert_contains "persistent health failure reports last captured output" "probe not ready attempt $health_calls" "$output"
	assert_not_contains "persistent health failure does not print live line" "$live_line" "$output"
	assert_at_least "persistent health failure polls repeatedly" 2 "$health_calls"
	assert_eq "persistent health failure runs profile set once" "1" "$(count_incus '--profile|/nix/var/nix/profiles/system')"
	assert_eq "persistent health failure runs switch once" "1" "$(count_incus '/bin/switch-to-configuration|switch')"

	reset_case
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=0.1
	export FAKE_HEALTH_MODE=fail FAKE_HEALTH_EXIT=127 FAKE_HEALTH_OUTPUT="healthcheck missing"
	run_upgrade_timed media-arr
	assert_nonzero "missing healthcheck exits nonzero" "$status"
	assert_at_least "missing healthcheck fails after deadline" 900000000 "$elapsed_ns"
	assert_contains "missing healthcheck reports exit 127" "exit 127" "$output"
	health_calls="$(count_incus '/run/current-system/sw/bin/healthcheck')"
	assert_contains "missing healthcheck reports last captured output" "healthcheck missing attempt $health_calls" "$output"
	assert_not_contains "missing healthcheck does not print live line" "$live_line" "$output"
	assert_at_least "missing healthcheck polls until deadline" 2 "$health_calls"
	assert_eq "missing healthcheck runs profile set once" "1" "$(count_incus '--profile|/nix/var/nix/profiles/system')"
	assert_eq "missing healthcheck runs switch once" "1" "$(count_incus '/bin/switch-to-configuration|switch')"

	reset_case
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=0.1 UPGRADE_HEALTH_CALL_TIMEOUT=0.2
	export FAKE_HEALTH_MODE=hang-once
	run_upgrade_timed media-arr
	assert_eq "health call timeout is retried and succeeds" "0" "$status"
	assert_contains "health call timeout success prints live line" "$live_line" "$output"
	assert_eq "health call timeout is retried once" "2" "$(count_incus '/run/current-system/sw/bin/healthcheck')"
	assert_less_than "health call timeout does not wait for hung call" 2000000000 "$elapsed_ns"
	assert_eq "health call timeout runs profile set once" "1" "$(count_incus '--profile|/nix/var/nix/profiles/system')"
	assert_eq "health call timeout runs switch once" "1" "$(count_incus '/bin/switch-to-configuration|switch')"

	reset_case
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=0.1
	export FAKE_TIMEOUT_BYPASS=1
	export FAKE_HEALTH_MODE=fail-then-late-success
	run_upgrade_timed media-arr
	assert_nonzero "health success after deadline is not accepted" "$status"
	assert_not_contains "late health success does not print live line" "$live_line" "$output"
	assert_contains "late health success reports health failure" "healthcheck failed" "$output"
	assert_eq "late health success is polled twice" "2" "$(count_incus '/run/current-system/sw/bin/healthcheck')"
	assert_eq "health call timeout is capped to remaining deadline" "0" "$(grep -cv '^0\.' "$FAKE_TIMEOUT_LOG" || true)"
	assert_eq "health call timeout applies to each poll" "2" "$(wc -l <"$FAKE_TIMEOUT_LOG")"
	assert_eq "late health success runs profile set once" "1" "$(count_incus '--profile|/nix/var/nix/profiles/system')"
	assert_eq "late health success runs switch once" "1" "$(count_incus '/bin/switch-to-configuration|switch')"

	reset_case
	export UPGRADE_HEALTH_TIMEOUT=1 UPGRADE_POLL_INTERVAL=5
	export FAKE_HEALTH_MODE=fail FAKE_HEALTH_EXIT=7 FAKE_HEALTH_OUTPUT="still failing"
	run_upgrade_timed media-arr
	assert_nonzero "long poll interval fails at deadline" "$status"
	assert_at_least "long poll interval failure waits until deadline" 900000000 "$elapsed_ns"
	assert_less_than "long poll interval sleep is capped to deadline" 2000000000 "$elapsed_ns"
	assert_eq "long poll interval polls once within deadline" "1" "$(count_incus '/run/current-system/sw/bin/healthcheck')"

	reset_case
	export FAKE_INCUS_FAIL=switch
	run_upgrade media-arr
	assert_nonzero "switch failure stops before verification and health" "$status"
	assert_eq "switch failure leaves no state-changing or probe commands" "$(printf '%s\n%s\n%s\n%s' "$initial_current_cmd" "$copy_cmd" "$profile_cmd" "$switch_cmd")" "$(cat "$FAKE_INCUS_LOG")"
	assert_count "switch failure performs only the initial current read" 'readlink' 1
	assert_count "switch failure skips post-switch current read" 'current-after-switch' 0
	assert_not_contains "switch failure never polls healthcheck" "healthcheck" "$(cat "$FAKE_INCUS_LOG")"
}

run_env_suite() {
	reset_case
	export CI=true
	run_upgrade media-arr
	assert_nonzero "CI without INCUS_CONF fails" "$status"
	assert_contains "CI without INCUS_CONF reports the unreadable config" "INCUS_CONF/config.yml is not readable" "$output"
	assert_empty "CI without INCUS_CONF fails before any nix evaluation" "$(cat "$FAKE_NIX_LOG")"
	assert_empty "CI without INCUS_CONF fails before any incus call" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	export CI=true
	export INCUS_CONF="$tmp/incus-missing"
	mkdir -p "$INCUS_CONF"
	run_upgrade media-arr
	assert_nonzero "CI with an unreadable config.yml fails" "$status"
	assert_contains "CI with an unreadable config.yml names the path" "$INCUS_CONF/config.yml is not readable" "$output"
	assert_empty "CI with an unreadable config.yml fails before any nix evaluation" "$(cat "$FAKE_NIX_LOG")"
	assert_empty "CI with an unreadable config.yml fails before any incus call" "$(cat "$FAKE_INCUS_LOG")"

	reset_case
	export CI=true
	export INCUS_CONF="$tmp/incus-ready"
	mkdir -p "$INCUS_CONF"
	printf 'default-remote: tiny1\n' >"$INCUS_CONF/config.yml"
	run_upgrade media-arr
	assert_eq "CI with a readable config.yml activates" "0" "$status"
	assert_count "CI with a readable config.yml runs the healthcheck" '/run/current-system/sw/bin/healthcheck' 1

	reset_case
	run_upgrade media-arr
	assert_eq "local run without CI uses the normal Incus config" "0" "$status"
	assert_count "local run without CI reaches incus" 'exec|' 6

	reset_case
	export INCUS_CONF="$tmp/incus-missing"
	run_upgrade media-arr
	assert_eq "local run without CI ignores an unreadable INCUS_CONF" "0" "$status"
	assert_count "local run without CI still reaches incus" 'exec|' 6

	reset_case
	export CI=""
	run_upgrade media-arr
	assert_eq "an empty CI keeps the local behavior" "0" "$status"
	assert_count "an empty CI still reaches incus" 'exec|' 6
}

if [ "$suite" = all ] || [ "$suite" = activation ]; then
	run_activation_suite
fi
if [ "$suite" = all ] || [ "$suite" = env ]; then
	run_env_suite
fi
if [ "$suite" = all ] || [ "$suite" = health ]; then
	run_health_suite
fi

if [ "$fail" -ne 0 ]; then
	echo "upgrade tests failed: $fail failed, $pass passed" >&2
	exit 1
fi
echo "upgrade tests passed: $pass assertions"
