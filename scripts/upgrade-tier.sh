#!/usr/bin/env bash
set -euo pipefail

usage() {
	echo "usage: upgrade-tier <tier>" >&2
	exit 2
}

[ "$#" -eq 1 ] || usage
tier="$1"
[[ "$tier" =~ ^[a-z0-9][a-z0-9-]*$ ]] || usage

if ! order="$(nix eval --raw "path:$PWD#upgradeTierOrder" \
	--apply 'names: builtins.concatStringsSep " " names')"; then
	echo "upgrade-tier: failed to evaluate tier order" >&2
	exit 1
fi
read -ra known_tiers <<<"$order"
known=0
for known_tier in "${known_tiers[@]}"; do
	if [ "$known_tier" = "$tier" ]; then
		known=1
		break
	fi
done
if [ "$known" -ne 1 ]; then
	usage
fi

if ! names="$(nix eval --raw "path:$PWD#upgradeTiers.$tier" \
	--apply 'names: builtins.concatStringsSep "\n" names')"; then
	echo "upgrade-tier: failed to evaluate tier $tier" >&2
	exit 1
fi

while IFS= read -r name; do
	[ -n "$name" ] || continue
	upgrade "$name" </dev/null
done <<<"$names"
