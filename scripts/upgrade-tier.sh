#!/usr/bin/env bash
set -euo pipefail

usage() {
	echo "usage: upgrade-tier <default|critical>" >&2
	exit 2
}

[ "$#" -eq 1 ] || usage
tier="$1"
case "$tier" in
default | critical) ;;
*) usage ;;
esac

if ! names="$(nix eval --raw "path:$PWD#upgradeTiers.$tier" \
	--apply 'names: builtins.concatStringsSep "\n" names')"; then
	echo "upgrade-tier: failed to evaluate tier $tier" >&2
	exit 1
fi

while IFS= read -r name; do
	[ -n "$name" ] || continue
	upgrade "$name" </dev/null
done <<<"$names"
