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
apply=""
raw=0
previous=""
for arg in "$@"; do
	if [ "$previous" = "--apply" ]; then
		apply="$arg"
	fi
	previous="$arg"
	case "$arg" in
	--raw) raw=1 ;;
	*'#upgradeTiers.default') mode=default ;;
	*'#upgradeTiers.critical') mode=critical ;;
	*'#upgradeTierOrder') mode=order ;;
	esac
done
case "$mode" in
default) printf 'alpha\nbeta\n' ;;
critical) printf '%s' "${FAKE_CRITICAL_NAMES:-}" ;;
order)
	[ "$raw" -eq 1 ] || {
		echo "tier order eval must pass --raw" >&2
		exit 1
	}
	[ "$apply" = 'names: builtins.concatStringsSep " " names' ] || {
		echo "unexpected tier order apply expression: $apply" >&2
		exit 1
	}
	printf '%s' "${FAKE_TIER_ORDER:-default critical}"
	;;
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
	unset FAKE_NIX_FAIL FAKE_UPGRADE_FAIL FAKE_UPGRADE_FAIL_EXIT \
		FAKE_CRITICAL_NAMES FAKE_TIER_ORDER
}

run_tier() {
	set +e
	output="$("$root/scripts/upgrade-tier.sh" "$@" 2>&1)"
	status=$?
	set -e
}

run_tier_loop() {
	set +e
	output="$(
		exec 2>&1
		set -euo pipefail
		order="$(nix eval --raw .#upgradeTierOrder --apply 'names: builtins.concatStringsSep " " names')"
		read -ra tiers <<<"$order"
		for tier in "${tiers[@]}"; do
			"$root/scripts/upgrade-tier.sh" "$tier"
		done
	)"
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

reset_case
export FAKE_CRITICAL_NAMES=$'gamma\n'
run_tier_loop
assert_eq "tier loop exits zero" "0" "$status"
assert_eq "tier loop activates every workload of every tier in order" "$(printf '%s\n%s\n%s' alpha beta gamma)" "$(cat "$FAKE_UPGRADE_LOG")"
assert_contains "tier loop evaluates the tier order" "#upgradeTierOrder" "$(cat "$FAKE_NIX_LOG")"
assert_eq "tier loop evaluates tiers in order" "$(printf 'default\ncritical')" "$(grep -o '#upgradeTiers\.[a-z]*' "$FAKE_NIX_LOG" | sed 's/#upgradeTiers\.//')"

reset_case
export FAKE_CRITICAL_NAMES=$'gamma\n'
export FAKE_UPGRADE_FAIL=beta FAKE_UPGRADE_FAIL_EXIT=7
run_tier_loop
assert_eq "tier loop propagates the failed workload status" "7" "$status"
assert_eq "tier loop stops at the failed workload" "$(printf '%s\n%s' alpha beta)" "$(cat "$FAKE_UPGRADE_LOG")"
assert_empty "tier loop stops before evaluating the next tier" "$(grep -o '#upgradeTiers\.critical' "$FAKE_NIX_LOG" || true)"

reset_case
export FAKE_NIX_FAIL=1
run_tier_loop
assert_nonzero "tier loop fails when the tier order evaluation fails" "$status"
assert_empty "tier loop order failure calls no upgrade" "$(cat "$FAKE_UPGRADE_LOG")"

workflow="$root/.forgejo/workflows/deploy.yml"
assert_eq "deploy workflow runs exactly one upgrade job" "1" "$(grep -c 'runs-on: upgrade' "$workflow" || true)"
assert_eq "deploy workflow has no per-tier upgrade jobs" "0" "$(grep -c 'upgrade-default\|upgrade-critical' "$workflow" || true)"
assert_contains "deploy workflow loops the platform tier order" "nix eval --raw .#upgradeTierOrder --apply 'names: builtins.concatStringsSep \" \" names'" "$(cat "$workflow")"

if [ "$fail" -ne 0 ]; then
	echo "upgrade-tier tests failed: $fail failed, $pass passed" >&2
	exit 1
fi
echo "upgrade-tier tests passed: $pass assertions"
