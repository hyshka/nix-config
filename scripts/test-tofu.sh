#!/usr/bin/env bash
set -euo pipefail

unset CI

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/bin"
cat >"$tmp/bin/tofu" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
log="${FAKE_TOFU_LOG:?}"
lock=""
if [ -e .terraform.lock.hcl ]; then
	lock="$(cat .terraform.lock.hcl)"
fi
printf 'cwd=%s lock=%s args=' "$PWD" "$lock" >>"$log"
for arg in "$@"; do
	printf ' [%s]' "$arg" >>"$log"
done
printf '\n' >>"$log"
EOF
chmod +x "$tmp/bin/tofu"

repo="$tmp/repo"
mkdir -p "$repo/workloads"
config="$tmp/config.tf.json"
echo '{}' >"$config"
echo 'lock-fixture' >"$repo/workloads/.terraform.lock.hcl"
varfile="$tmp/vars.json"
echo '{}' >"$varfile"
log="$tmp/tofu.log"
out="$tmp/out"

export PATH="$tmp/bin:$PATH"
export TOFU_ROOT=workloads
export TOFU_CONFIG="$config"
export TOFU_VAR_FILE="$varfile"
export FAKE_TOFU_LOG="$log"

LAST_STATUS=0
run_tofu() {
	: >"$log"
	: >"$out"
	LAST_STATUS=0
	(cd "$repo" && "$@") >"$out" 2>&1 || LAST_STATUS=$?
}

fail() {
	echo "FAIL: $*" >&2
	if [ -s "$out" ]; then
		echo "script output:" >&2
		cat "$out" >&2
	fi
	echo "tofu invocations:" >&2
	cat "$log" >&2
	exit 1
}

assert_line() {
	local expected="$1"
	grep -Fxq -- "$expected" "$log" || fail "missing invocation: $expected"
}

assert_no_match() {
	local pattern="$1"
	if grep -Fq -- "$pattern" "$log"; then
		fail "unexpected text in invocations: $pattern"
	fi
}

invoke_tofu() {
	run_tofu bash "$root/scripts/tofu.sh" "$@"
}

run_tofu env -u TOFU_ROOT -u TOFU_CONFIG -u TOFU_VAR_FILE bash "$root/scripts/tofu.sh"
[ "$LAST_STATUS" -eq 2 ] || fail "bare invocation exited $LAST_STATUS, expected 2"
grep -Fq usage "$out" || fail "bare invocation did not print usage"

run_tofu env -u TOFU_ROOT -u TOFU_CONFIG -u TOFU_VAR_FILE bash "$root/scripts/tofu.sh" help
[ "$LAST_STATUS" -eq 0 ] || fail "help exited $LAST_STATUS, expected 0"
grep -Fq usage "$out" || fail "help did not print usage"

invoke_tofu validate
[ "$LAST_STATUS" -eq 0 ] || fail "validate exited $LAST_STATUS"
[ "$(wc -l <"$log")" -eq 2 ] || fail "validate expected two tofu invocations"
sed -n '1p' "$log" | grep -Fxq "cwd=$repo/workloads lock=lock-fixture args= [init] [-backend=false]" ||
	fail "validate init invocation mismatch"
sed -n '2p' "$log" | grep -Fxq "cwd=$repo/workloads lock=lock-fixture args= [validate]" ||
	fail "validate invocation mismatch"
assert_no_match '-var-file'

for cmd in plan apply destroy import refresh; do
	invoke_tofu "$cmd"
	[ "$LAST_STATUS" -eq 0 ] || fail "$cmd exited $LAST_STATUS"
	assert_no_match 'validate'
	grep -Fq -- "[-var-file=$varfile]" "$log" || fail "$cmd did not receive -var-file"
done

invoke_tofu plan
assert_line "cwd=$repo/workloads lock=lock-fixture args= [plan] [-lock-timeout=5m] [-var-file=$varfile]"
assert_line "cwd=$repo/workloads lock=lock-fixture args= [init]"

invoke_tofu apply
assert_line "cwd=$repo/workloads lock=lock-fixture args= [apply] [-auto-approve] [-lock-timeout=5m] [-var-file=$varfile]"

invoke_tofu destroy
assert_line "cwd=$repo/workloads lock=lock-fixture args= [destroy] [-lock-timeout=5m] [-var-file=$varfile]"

invoke_tofu import
assert_line "cwd=$repo/workloads lock=lock-fixture args= [import] [-var-file=$varfile]"

invoke_tofu refresh
assert_line "cwd=$repo/workloads lock=lock-fixture args= [refresh] [-var-file=$varfile]"

for cmd in force-unlock output; do
	invoke_tofu "$cmd"
	[ "$LAST_STATUS" -eq 0 ] || fail "$cmd exited $LAST_STATUS"
	assert_line "cwd=$repo/workloads lock=lock-fixture args= [$cmd]"
	assert_no_match '-var-file'
done

rm -f "$repo/workloads/config.tf.json"
run_tofu env CI=1 bash "$root/scripts/tofu.sh" plan
[ "$LAST_STATUS" -eq 0 ] || fail "CI plan exited $LAST_STATUS"
[ "$(wc -l <"$log")" -eq 2 ] || fail "CI plan expected two tofu invocations"
assert_no_match "cwd=$repo"
grep -Fq " lock=lock-fixture args= [init] [-input=false] [-lockfile=readonly]" "$log" ||
	fail "CI init did not receive CI flags and copied lockfile"
grep -Fq " lock=lock-fixture args= [plan] [-lock-timeout=5m] [-var-file=$varfile]" "$log" ||
	fail "CI plan invocation mismatch"
ci_cwd="$(sed -n 's/^cwd=\([^ ]*\) .*/\1/p' "$log" | head -n 1)"
[ -n "$ci_cwd" ] || fail "CI workdir was not recorded"
[ ! -e "$ci_cwd" ] || fail "CI workdir was not removed"
[ ! -e "$repo/workloads/config.tf.json" ] || fail "CI mode wrote config.tf.json into root"

echo "tofu tests passed"
