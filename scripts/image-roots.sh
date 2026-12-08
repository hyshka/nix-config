#!/usr/bin/env bash
set -euo pipefail

: "${IMAGE_ROOTS_FILE:?IMAGE_ROOTS_FILE is not set}"

rootsDir="${NIX_GC_ROOTS_DIR:-/var/lib/nix-gc-roots/images}"
onLocked=0
if [ "${1:-}" = "--locked-exit" ]; then
	onLocked=1
fi

if mkdir -p "$rootsDir" 2>/dev/null && [ -w "$rootsDir" ]; then
	if [ ! -e "$rootsDir/.lock" ]; then
		(
			umask 0002
			: >"$rootsDir/.lock"
		)
	fi
	chmod g+w "$rootsDir/.lock" 2>/dev/null || true
	exec 9>>"$rootsDir/.lock"
	if ! flock -n 9; then
		echo "another image-roots run holds $rootsDir/.lock" >&2
		if [ "$onLocked" = 1 ]; then
			exit 1
		fi
		exit 0
	fi
	declare -A expected=()
	while IFS=$'\t' read -r name artifact path; do
		[ -n "$name" ] || continue
		expected["$name-$artifact"]=1
		nix-store --add-root "$rootsDir/$name-$artifact" --indirect -r "$path"
	done <"$IMAGE_ROOTS_FILE"
	for link in "$rootsDir"/*; do
		[ -L "$link" ] || continue
		base="${link##*/}"
		if [ -z "${expected[$base]:-}" ]; then
			rm -f "$link"
		fi
	done
else
	echo "skipping image GC roots: $rootsDir is not writable" >&2
fi
