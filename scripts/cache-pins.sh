#!/usr/bin/env bash
set -euo pipefail

retention="${CACHE_RETENTION_N:-3}"
usage() {
	echo "usage: cache-pins workload <name> <toplevel> | base container|vm <toplevel> | switched <name> <toplevel>" >&2
	exit 2
}

[ "$#" -ge 2 ] || usage
command="$1"
shift

pins_json="$(niks3 pins list --json)"

pin_path() {
	jq -r --arg name "$1" '
		.[] | select(.name == $name) | .store_path
	' <<<"$pins_json"
}

pin_names() {
	jq -r '.[].name' <<<"$pins_json"
}

set_pin() {
	niks3 pins create "$1" "$2"
}

case "$command" in
workload)
	[ "$#" -eq 2 ] || usage
	name="$1"
	path="$2"
	[[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || usage
	[[ "$path" =~ ^/nix/store/[0-9a-z]{32}-.+ ]] || usage
	[[ "$retention" =~ ^[1-9][0-9]*$ ]] || {
		echo "CACHE_RETENTION_N must be a positive integer" >&2
		exit 2
	}
	current="$(pin_path "wl-$name-0")"
	if [ "$current" != "$path" ]; then
		for ((i = retention - 2; i >= 0; i--)); do
			old="$(pin_path "wl-$name-$i")"
			if [ -n "$old" ]; then
				set_pin "wl-$name-$((i + 1))" "$old"
			fi
		done
		set_pin "wl-$name-0" "$path"
	fi
	while IFS= read -r pin; do
		[ -n "$pin" ] || continue
		suffix="${pin#"wl-$name-"}"
		if [[ "$suffix" =~ ^[0-9]+$ ]] && [ "$suffix" -ge "$retention" ]; then
			niks3 pins delete "$pin"
		fi
	done < <(pin_names)
	;;
base)
	[ "$#" -eq 2 ] || usage
	kind="$1"
	path="$2"
	case "$kind" in
	container | vm) ;;
	*) usage ;;
	esac
	[[ "$path" =~ ^/nix/store/[0-9a-z]{32}-.+ ]] || usage
	set_pin "base-$kind" "$path"
	;;
switched)
	[ "$#" -eq 2 ] || usage
	name="$1"
	path="$2"
	[[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || usage
	[[ "$path" =~ ^/nix/store/[0-9a-z]{32}-.+ ]] || usage
	old_live="$(pin_path "wl-$name-live")"
	if [ -n "$old_live" ] && [ "$old_live" != "$path" ]; then
		set_pin "wl-$name-previous" "$old_live"
	fi
	set_pin "wl-$name-live" "$path"
	;;
*)
	usage
	;;
esac
