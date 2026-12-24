#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

cat >"$tmp/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$FAKE_NIX_LOG"
if [ "${FAKE_NIX_FAIL:-0}" = 1 ]; then
	echo "fake nix eval failure" >&2
	exit 1
fi
mode=""
for arg in "$@"; do
	case "$arg" in
	*'#upgradeTiers.default') mode=default ;;
	*'#upgradeTiers.critical') mode=critical ;;
	esac
done
case "$mode" in
default) printf 'alpha\nbeta\n' ;;
critical) printf '' ;;
*)
	echo "unexpected nix invocation: $*" >&2
	exit 1
	;;
esac
EOF
chmod +x "$tmp/bin/nix"

cat >"$tmp/bin/upgrade" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
	echo "unexpected upgrade invocation: $*" >&2
	exit 2
fi
name="$1"
cat >/dev/null
printf '%s\n' "$name" >>"$FAKE_UPGRADE_LOG"
if [ "$name" = "${FAKE_UPGRADE_FAIL:-}" ]; then
	exit "${FAKE_UPGRADE_FAIL_EXIT:-1}"
fi
EOF
chmod +x "$tmp/bin/upgrade"

export PATH="$tmp/bin:$PATH"
export FAKE_NIX_LOG="$tmp/nix.log"
export FAKE_UPGRADE_LOG="$tmp/upgrade.log"

cd "$root"

pass=0
fail=0

reset_case() {
	: >"$FAKE_NIX_LOG"
	: >"$FAKE_UPGRADE_LOG"
	unset FAKE_NIX_FAIL FAKE_UPGRADE_FAIL FAKE_UPGRADE_FAIL_EXIT
}

run_tier() {
	set +e
	output="$("$root/scripts/upgrade-tier.sh" "$@" 2>&1)"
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

reset_case
run_tier staging
assert_eq "invalid tier exits 2" "2" "$status"
assert_contains "invalid tier prints usage on stderr" "usage:" "$output"
assert_empty "invalid tier calls no nix" "$(cat "$FAKE_NIX_LOG")"
assert_empty "invalid tier calls no upgrade" "$(cat "$FAKE_UPGRADE_LOG")"

reset_case
export FAKE_NIX_FAIL=1
run_tier default
assert_nonzero "nix eval failure exits nonzero" "$status"
assert_contains "nix eval failure reports the tier" "failed to evaluate tier default" "$output"
assert_empty "nix eval failure calls no upgrade" "$(cat "$FAKE_UPGRADE_LOG")"

reset_case
run_tier default
assert_eq "default tier exits zero" "0" "$status"
assert_eq "default tier calls upgrade alpha then beta" "$(printf '%s\n%s' alpha beta)" "$(cat "$FAKE_UPGRADE_LOG")"
assert_contains "default tier evaluates upgradeTiers.default" "path:$root#upgradeTiers.default" "$(cat "$FAKE_NIX_LOG")"

reset_case
export FAKE_UPGRADE_FAIL=alpha FAKE_UPGRADE_FAIL_EXIT=7
run_tier default
assert_eq "failed workload propagates its exit status" "7" "$status"
assert_eq "failed workload stops before beta" "alpha" "$(cat "$FAKE_UPGRADE_LOG")"

reset_case
run_tier critical
assert_eq "empty critical tier exits zero" "0" "$status"
assert_empty "empty critical tier calls no upgrade" "$(cat "$FAKE_UPGRADE_LOG")"
assert_contains "critical tier evaluates upgradeTiers.critical" "path:$root#upgradeTiers.critical" "$(cat "$FAKE_NIX_LOG")"

if [ "$fail" -ne 0 ]; then
	echo "upgrade-tier tests failed: $fail failed, $pass passed" >&2
	exit 1
fi
echo "upgrade-tier tests passed: $pass assertions"
