#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
suite="${1:-activation}"

usage() {
	echo "usage: test-upgrade.sh [activation]" >&2
	exit 2
}

if [ "$suite" != activation ]; then
	usage
fi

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
for arg in "$@"; do
	case "$arg" in
	*'#workloadMetadata.'* | *'#incusConfigurations.'*)
		echo "nix eval must not index a workload attr by name: $arg" >&2
		exit 1
		;;
	*'#workloadMetadata') mode=metadata ;;
	*'#incusConfigurations') mode=configurations ;;
	esac
done
case "$mode" in
metadata)
	cat <<'JSON'
{
  "media-arr": {"remote": "tiny1", "project": "arr", "routes": {}},
  "oci-svc": {"remote": "tiny1", "project": "ops", "routes": {}},
  "bad-path": {"remote": "tiny1", "project": "default", "routes": {}}
}
JSON
	;;
configurations)
	cat <<'JSON'
{
  "media-arr": "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-media-arr-24.11",
  "bad-path": "not-a-store-path"
}
JSON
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
line=""
for arg in "$@"; do
	if [ -n "$line" ]; then
		line+="|"
	fi
	line+="$arg"
done
printf '%s\n' "$line" >>"$FAKE_INCUS_LOG"
if [ "${1:-}" != exec ]; then
	echo "unexpected incus invocation: $*" >&2
	exit 1
fi
operation=""
for arg in "$@"; do
	case "$arg" in
	*/bin/nix) operation=copy ;;
	*/bin/nix-env) operation=profile ;;
	*/bin/switch-to-configuration) operation=switch ;;
	esac
done
if [ -z "$operation" ]; then
	echo "unexpected guest command: $*" >&2
	exit 99
fi
case "${FAKE_INCUS_FAIL:-}:$operation" in
copy:copy | profile:profile | switch:switch) exit 1 ;;
transport:switch) exit 255 ;;
esac
EOF
chmod +x "$tmp/bin/incus"

export PATH="$tmp/bin:$PATH"
export FAKE_NIX_LOG="$tmp/nix.log"
export FAKE_INCUS_LOG="$tmp/incus.log"

toplevel="/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-media-arr-24.11"
copy_cmd="exec|--project|arr|tiny1:media-arr|--|/run/current-system/sw/bin/nix|copy|--from|http://tiny1.tail7dfc7.ts.net:5751|$toplevel"
profile_cmd="exec|--project|arr|tiny1:media-arr|--|/run/current-system/sw/bin/nix-env|--profile|/nix/var/nix/profiles/system|--set|$toplevel"
switch_cmd="exec|--project|arr|tiny1:media-arr|--|$toplevel/bin/switch-to-configuration|switch"

pass=0
fail=0

reset_case() {
	: >"$FAKE_NIX_LOG"
	: >"$FAKE_INCUS_LOG"
	unset FAKE_INCUS_FAIL UPGRADE_CACHE_URL
}

run_upgrade() {
	set +e
	output="$("$root/scripts/upgrade.sh" "$@" 2>&1)"
	status=$?
	set -e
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
assert_contains "configurations are evaluated as one attrset" "#incusConfigurations" "$(cat "$FAKE_NIX_LOG")"
assert_contains "toplevel evaluation enables IFD" "allow-import-from-derivation true" "$(cat "$FAKE_NIX_LOG")"
assert_contains "remote and project resolve from workloadMetadata" "exec|--project|arr|tiny1:media-arr|--|" "$(cat "$FAKE_INCUS_LOG")"
assert_contains "toplevel resolves from incusConfigurations" "$toplevel" "$(cat "$FAKE_INCUS_LOG")"

reset_case
run_upgrade media-arr
assert_eq "activation commands and order" "$(printf '%s\n%s\n%s' "$copy_cmd" "$profile_cmd" "$switch_cmd")" "$(cat "$FAKE_INCUS_LOG")"

reset_case
export FAKE_INCUS_FAIL=copy
run_upgrade media-arr
assert_nonzero "cache failure exits nonzero" "$status"
assert_eq "cache failure stops before profile set and switch" "$copy_cmd" "$(cat "$FAKE_INCUS_LOG")"
assert_contains "cache failure message" "cache copy failed" "$output"

reset_case
export FAKE_INCUS_FAIL=profile
run_upgrade media-arr
assert_nonzero "profile-set failure exits nonzero" "$status"
assert_eq "profile-set failure stops before switch" "$(printf '%s\n%s' "$copy_cmd" "$profile_cmd")" "$(cat "$FAKE_INCUS_LOG")"
assert_contains "profile-set failure message" "profile set failed" "$output"

reset_case
export FAKE_INCUS_FAIL=switch
run_upgrade media-arr
assert_nonzero "switch failure exits nonzero" "$status"
assert_eq "switch failure runs activation exactly once" "$(printf '%s\n%s\n%s' "$copy_cmd" "$profile_cmd" "$switch_cmd")" "$(cat "$FAKE_INCUS_LOG")"
assert_not_contains "switch failure does not run healthcheck" "healthcheck" "$(cat "$FAKE_INCUS_LOG")"
assert_contains "switch failure message" "switch failed" "$output"

reset_case
export FAKE_INCUS_FAIL=transport
run_upgrade media-arr
assert_nonzero "transport failure exits nonzero" "$status"
assert_eq "transport failure runs activation exactly once" "$(printf '%s\n%s\n%s' "$copy_cmd" "$profile_cmd" "$switch_cmd")" "$(cat "$FAKE_INCUS_LOG")"
assert_not_contains "transport failure does not run healthcheck" "healthcheck" "$(cat "$FAKE_INCUS_LOG")"
assert_contains "transport failure asks operator to inspect the guest" "inspect the guest" "$output"

reset_case
export UPGRADE_CACHE_URL="http://cache.example:5000"
run_upgrade media-arr
assert_eq "cache URL override exits zero" "0" "$status"
assert_contains "cache URL override reaches copy" "copy|--from|http://cache.example:5000|$toplevel" "$(cat "$FAKE_INCUS_LOG")"

if [ "$fail" -ne 0 ]; then
	echo "upgrade tests failed: $fail failed, $pass passed" >&2
	exit 1
fi
echo "upgrade tests passed: $pass assertions"
