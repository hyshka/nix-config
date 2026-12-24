#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

mkdir -p "$tmp/bin"
cat >"$tmp/bin/nix-fast-build" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" >"${FAKE_ARGS:?}"
result_file=""
prev=""
for arg in "$@"; do
	if [ "$prev" = "--result-file" ]; then
		result_file="$arg"
	fi
	prev="$arg"
done
[ -n "$result_file" ] || {
	echo "missing --result-file" >&2
	exit 2
}
if [ -n "${FAKE_RESULT:-}" ]; then
	printf '%s' "$FAKE_RESULT" >"$result_file"
else
	rm -f "$result_file"
fi
exit "${FAKE_EXIT:-0}"
EOF
chmod +x "$tmp/bin/nix-fast-build"

cat >"$tmp/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${FAKE_NIX_ARGS:?}"
if [ "${1:-}" != eval ]; then
	echo "unexpected nix invocation: $*" >&2
	exit 1
fi
raw=0
flake=""
apply=""
prev=""
for arg in "$@"; do
	if [ "$prev" = "--apply" ]; then
		apply="$arg"
	fi
	case "$arg" in
	--raw) raw=1 ;;
	*'#incusConfigurations') flake="$arg" ;;
	esac
	prev="$arg"
done
[ "$raw" -eq 1 ] || {
	echo "nix eval must pass --raw" >&2
	exit 1
}
[ "$flake" = "path:$PWD#incusConfigurations" ] || {
	echo "unexpected incusConfigurations flake reference: $flake" >&2
	exit 1
}
[ "$apply" = 'cs: builtins.concatStringsSep "\n" (builtins.attrNames cs)' ] || {
	echo "unexpected incusConfigurations apply expression: $apply" >&2
	exit 1
}
printf '%s' "${FAKE_EXPECTED-}"
EOF
chmod +x "$tmp/bin/nix"

cat >"$tmp/bin/cache-pins" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${FAKE_PINS:?}"
EOF
chmod +x "$tmp/bin/cache-pins"

export PATH="$tmp/bin:$PATH"
export FAKE_ARGS="$tmp/args"
export FAKE_NIX_ARGS="$tmp/nix-args"
export FAKE_PINS="$tmp/pins"
export FAKE_EXPECTED=$'alpha\nbeta'
export FAKE_EXIT=0
export FAKE_RESULT=""
export NIKS3_SERVER_URL="http://cache.test"
export NIKS3_AUTH_TOKEN_FILE="$tmp/token"
printf 'token\n' >"$NIKS3_AUTH_TOKEN_FILE"
export PUBLISH_REVISION=deadbeef

cd "$root"

a=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-alpha
b=/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-beta
c=/nix/store/cccccccccccccccccccccccccccccccc-nixos-system-gamma

run_publish() {
	rm -f "$FAKE_ARGS" "$FAKE_NIX_ARGS" "$FAKE_PINS"
	set +e
	publish_out="$("$root/scripts/publish.sh" 2>"$tmp/stderr")"
	publish_rc=$?
	set -e
}

assert_pins_empty() {
	[ ! -e "$FAKE_PINS" ] || fail "expected no cache-pins calls, got: $(cat "$FAKE_PINS")"
}

arg_value() {
	awk -v key="$1" '
		prev == key { print; found = 1; exit }
		{ prev = $0 }
		END { if (!found) exit 1 }
	' "$FAKE_ARGS"
}

assert_arg_value() {
	local got
	got="$(arg_value "$1")" || fail "missing arg $1"
	[ "$got" = "$2" ] || fail "arg $1: expected '$2', got '$got'"
}

assert_arg_present() {
	grep -Fxq -- "$1" "$FAKE_ARGS" || fail "missing arg $1"
}

success_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"beta","success":true,"cacheStatus":"cached","outputs":{"out":"$b"}},
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"UPLOAD","attr":"alpha","success":true},
	{"type":"NIKS3","attr":"alpha","success":true}
]}
EOF
)"

export FAKE_RESULT="$success_result"
run_publish
[ "$publish_rc" -eq 0 ] || fail "success: exited $publish_rc: $(cat "$tmp/stderr")"
expected_out="$(
	printf 'publish: alpha %s deadbeef built\npublish: beta %s deadbeef cached' "$a" "$b"
)"
[ "$publish_out" = "$expected_out" ] || fail "success: stdout mismatch: $publish_out"
expected_pins="$(
	printf 'workload alpha %s\nworkload beta %s' "$a" "$b"
)"
[ "$(cat "$FAKE_PINS")" = "$expected_pins" ] || fail "success: pins mismatch: $(cat "$FAKE_PINS")"
assert_arg_value --flake "path:$PWD#incusConfigurations"
assert_arg_value --select 'cs: builtins.mapAttrs (_: c: c.config.system.build.toplevel) cs'
assert_arg_value --niks3-server "http://cache.test"
assert_arg_present --skip-cached
assert_arg_present --result-file
[ -n "$(arg_value --result-file)" ] || fail "success: empty result file path"
[ "$(grep -A2 -Fx -- '--option' "$FAKE_ARGS")" = $'--option\nallow-import-from-derivation\ntrue' ] ||
	fail "success: unexpected --option args"

rm -f "$FAKE_ARGS" "$FAKE_PINS"
set +e
publish_out="$(env -u PUBLISH_REVISION "$root/scripts/publish.sh" 2>"$tmp/stderr")"
publish_rc=$?
set -e
[ "$publish_rc" -eq 0 ] || fail "default revision: exited $publish_rc: $(cat "$tmp/stderr")"
head_revision="$(git rev-parse HEAD)"
expected_default="$(
	printf 'publish: alpha %s %s built\npublish: beta %s %s cached' "$a" "$head_revision" "$b" "$head_revision"
)"
[ "$publish_out" = "$expected_default" ] || fail "default revision: stdout mismatch: $publish_out"

export FAKE_RESULT="$success_result"
export FAKE_EXIT=1
run_publish
[ "$publish_rc" -ne 0 ] || fail "fast-build failure: expected nonzero exit"
assert_pins_empty
export FAKE_EXIT=0

failed_eval_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"EVAL","attr":"beta","success":false,"outputs":{}}
]}
EOF
)"
export FAKE_RESULT="$failed_eval_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "failed EVAL result: expected nonzero exit"
assert_pins_empty

failed_upload_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"UPLOAD","attr":"alpha","success":false}
]}
EOF
)"
export FAKE_RESULT="$failed_upload_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "failed non-EVAL result: expected nonzero exit"
assert_pins_empty

invalid_output_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"EVAL","attr":"beta","success":true,"cacheStatus":"notBuilt","outputs":{"out":"relative"}}
]}
EOF
)"
export FAKE_RESULT="$invalid_output_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "invalid EVAL output: expected nonzero exit"
assert_pins_empty

malformed_later_path_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"EVAL","attr":"beta","success":true,"cacheStatus":"notBuilt","outputs":{"out":"/nix/store/short-path"}}
]}
EOF
)"
export FAKE_RESULT="$malformed_later_path_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "malformed later EVAL path: expected nonzero exit"
assert_pins_empty

malformed_later_attr_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"EVAL","attr":"bad/name","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$b"}}
]}
EOF
)"
export FAKE_RESULT="$malformed_later_attr_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "malformed later EVAL attr: expected nonzero exit"
assert_pins_empty

export FAKE_RESULT='{"results":[]}'
run_publish
[ "$publish_rc" -ne 0 ] || fail "empty results: expected nonzero exit"
assert_pins_empty

export FAKE_RESULT=""
run_publish
[ "$publish_rc" -ne 0 ] || fail "missing result file: expected nonzero exit"
assert_pins_empty

export FAKE_RESULT='{"results":['
run_publish
[ "$publish_rc" -ne 0 ] || fail "malformed result file: expected nonzero exit"
assert_pins_empty

missing_workload_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}}
]}
EOF
)"
export FAKE_RESULT="$missing_workload_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "missing workload: expected nonzero exit"
grep -Fqx 'publish: missing workload beta' "$tmp/stderr" ||
	fail "missing workload: unexpected stderr: $(cat "$tmp/stderr")"
assert_pins_empty

unexpected_workload_result="$(
	cat <<EOF
{"results":[
	{"type":"EVAL","attr":"alpha","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$a"}},
	{"type":"EVAL","attr":"beta","success":true,"cacheStatus":"cached","outputs":{"out":"$b"}},
	{"type":"EVAL","attr":"gamma","success":true,"cacheStatus":"notBuilt","outputs":{"out":"$c"}}
]}
EOF
)"
export FAKE_RESULT="$unexpected_workload_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "unexpected workload: expected nonzero exit"
grep -Fqx 'publish: unexpected workload gamma' "$tmp/stderr" ||
	fail "unexpected workload: unexpected stderr: $(cat "$tmp/stderr")"
assert_pins_empty

export FAKE_EXPECTED=""
export FAKE_RESULT="$success_result"
run_publish
[ "$publish_rc" -ne 0 ] || fail "empty expected list: expected nonzero exit"
grep -Fqx 'publish: expected workload list is empty' "$tmp/stderr" ||
	fail "empty expected list: unexpected stderr: $(cat "$tmp/stderr")"
assert_pins_empty
export FAKE_EXPECTED=$'alpha\nbeta'

export FAKE_RESULT="$success_result"
rm -f "$FAKE_ARGS" "$FAKE_NIX_ARGS" "$FAKE_PINS"
set +e
env -u NIKS3_AUTH_TOKEN_FILE "$root/scripts/publish.sh" >/dev/null 2>"$tmp/stderr"
publish_rc=$?
set -e
[ "$publish_rc" -ne 0 ] || fail "missing token: expected nonzero exit"
[ ! -e "$FAKE_ARGS" ] || fail "missing token: nix-fast-build must not run"

rm -f "$FAKE_ARGS" "$FAKE_PINS"
set +e
NIKS3_AUTH_TOKEN_FILE="$tmp/no-such-token" "$root/scripts/publish.sh" >/dev/null 2>"$tmp/stderr"
publish_rc=$?
set -e
[ "$publish_rc" -ne 0 ] || fail "unreadable token: expected nonzero exit"
[ ! -e "$FAKE_ARGS" ] || fail "unreadable token: nix-fast-build must not run"

rm -f "$FAKE_ARGS" "$FAKE_PINS"
set +e
env -u NIKS3_SERVER_URL "$root/scripts/publish.sh" >/dev/null 2>"$tmp/stderr"
publish_rc=$?
set -e
[ "$publish_rc" -ne 0 ] || fail "missing server: expected nonzero exit"
[ ! -e "$FAKE_ARGS" ] || fail "missing server: nix-fast-build must not run"

echo "publish tests passed"
