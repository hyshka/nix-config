#!/usr/bin/env bash
set -euo pipefail

usage() {
	echo "usage: upgrade <name>" >&2
	exit 2
}

[ "$#" -eq 1 ] || usage
name="$1"
[[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || {
	echo "upgrade: invalid workload name: $name" >&2
	exit 2
}

cache_url="${UPGRADE_CACHE_URL:-http://tiny1.tail7dfc7.ts.net:5751}"

metadata="$(nix eval --json "path:$PWD#workloadMetadata")" || {
	echo "upgrade: failed to evaluate workloadMetadata" >&2
	exit 1
}
if ! jq -e --arg name "$name" 'has($name)' >/dev/null <<<"$metadata"; then
	echo "upgrade: unknown workload: $name" >&2
	exit 1
fi
remote="$(jq -er --arg name "$name" '.[$name].remote' <<<"$metadata")" || {
	echo "upgrade: missing remote for workload: $name" >&2
	exit 1
}
project="$(jq -er --arg name "$name" '.[$name].project' <<<"$metadata")" || {
	echo "upgrade: missing project for workload: $name" >&2
	exit 1
}

toplevels="$(nix eval --json --option allow-import-from-derivation true \
	"path:$PWD#incusConfigurations" \
	--apply 'cs: builtins.mapAttrs (_: c: c.config.system.build.toplevel.outPath) cs')" || {
		echo "upgrade: failed to evaluate incusConfigurations" >&2
		exit 1
	}
toplevel="$(jq -r --arg name "$name" '.[$name] // empty' <<<"$toplevels")"
if [ -z "$toplevel" ]; then
	echo "upgrade: not a NixOS workload: $name" >&2
	exit 1
fi
if [[ ! "$toplevel" =~ ^/nix/store/[0-9a-z]{32}-[A-Za-z0-9+._?=-]+$ ]]; then
	echo "upgrade: invalid toplevel path for $name: $toplevel" >&2
	exit 1
fi

incus_exec() {
	incus exec --project "$project" "$remote:$name" -- "$@"
}

if incus_exec /run/current-system/sw/bin/nix copy --from "$cache_url" "$toplevel"; then
	:
else
	status=$?
	echo "upgrade: cache copy failed for $name (exit $status)" >&2
	exit 1
fi

if incus_exec /run/current-system/sw/bin/nix-env --profile /nix/var/nix/profiles/system --set "$toplevel"; then
	:
else
	status=$?
	echo "upgrade: profile set failed for $name (exit $status)" >&2
	exit 1
fi

if incus_exec "$toplevel/bin/switch-to-configuration" switch; then
	:
else
	status=$?
	if [ "$status" -eq 255 ]; then
		echo "upgrade: switch transport failed for $name (exit 255); inspect the guest before retrying" >&2
	else
		echo "upgrade: switch failed for $name (exit $status); inspect the guest" >&2
	fi
	exit 1
fi
