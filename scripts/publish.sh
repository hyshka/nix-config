#!/usr/bin/env bash
set -euo pipefail

: "${NIKS3_SERVER_URL:?NIKS3_SERVER_URL is required}"
: "${NIKS3_AUTH_TOKEN_FILE:?NIKS3_AUTH_TOKEN_FILE is required}"
if [ ! -r "$NIKS3_AUTH_TOKEN_FILE" ]; then
	echo "publish: NIKS3_AUTH_TOKEN_FILE is not readable" >&2
	exit 1
fi

revision="${PUBLISH_REVISION:-$(git rev-parse HEAD)}"
result="$(mktemp)"
trap 'rm -f "$result"' EXIT

nix-fast-build \
	--flake "path:$PWD#incusConfigurations" \
	--select 'cs: builtins.mapAttrs (_: c: c.config.system.build.toplevel) cs' \
	--option allow-import-from-derivation true \
	--skip-cached \
	--niks3-server "$NIKS3_SERVER_URL" \
	--result-file "$result"

if [ ! -s "$result" ]; then
	echo "publish: result file is missing or empty" >&2
	exit 1
fi

if ! jq -e '
	(.results | type == "array")
	and ([.results[] | select(.type == "EVAL")] | length > 0)
	and all(.results[]; .success == true)
	and all(.results[] | select(.type == "EVAL");
		((.attr | type) == "string")
		and (.attr | test("^[A-Za-z0-9._-]+$"))
		and ((.outputs.out | type) == "string")
		and (.outputs.out | test("^/nix/store/[0-9a-z]{32}-.+")))
' "$result" >/dev/null; then
	echo "publish: result file is malformed or contains failed entries" >&2
	exit 1
fi

if ! expected_names="$(
	nix eval --raw --option allow-import-from-derivation true \
		"path:$PWD#incusConfigurations" \
		--apply 'cs: builtins.concatStringsSep "\n" (builtins.attrNames cs)'
)"; then
	echo "publish: failed to evaluate expected workloads" >&2
	exit 1
fi

if [ -z "$expected_names" ]; then
	echo "publish: expected workload list is empty" >&2
	exit 1
fi

actual_names="$(jq -r '
	[.results[] | select(.type == "EVAL") | .attr]
	| sort[]
' "$result")"
expected_sorted="$(printf '%s\n' "$expected_names" | LC_ALL=C sort)"
actual_sorted="$(printf '%s\n' "$actual_names" | LC_ALL=C sort)"

missing="$(LC_ALL=C comm -23 <(printf '%s\n' "$expected_sorted") <(printf '%s\n' "$actual_sorted"))"
unexpected="$(LC_ALL=C comm -13 <(printf '%s\n' "$expected_sorted") <(printf '%s\n' "$actual_sorted"))"

if [ -n "$missing" ]; then
	while IFS= read -r name; do
		printf 'publish: missing workload %s\n' "$name" >&2
	done <<<"$missing"
fi
if [ -n "$unexpected" ]; then
	while IFS= read -r name; do
		printf 'publish: unexpected workload %s\n' "$name" >&2
	done <<<"$unexpected"
fi
if [ -n "$missing" ] || [ -n "$unexpected" ]; then
	exit 1
fi

entries="$(jq -r '
	[.results[] | select(.type == "EVAL")]
	| sort_by(.attr)[]
	| [.attr, .outputs.out, (if .cacheStatus == "cached" then "cached" else "built" end)]
	| @tsv
' "$result")"

while IFS=$'\t' read -r attr toplevel status; do
	[ -n "$attr" ] || continue
	cache-pins workload "$attr" "$toplevel"
	printf 'publish: %s %s %s %s\n' "$attr" "$toplevel" "$revision" "$status"
done <<<"$entries"
