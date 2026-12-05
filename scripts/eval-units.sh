#!/usr/bin/env bash
set -euo pipefail

LC_ALL=C
export LC_ALL

FLAKE="${FLAKE:-.}"
IMAGE_BATCH=5

usage() {
	cat <<'EOF'
usage: eval

Evaluate every host, home, and image unit. No unit is built.
EOF
}

nix_eval() {
	nix --extra-experimental-features "nix-command flakes" eval \
		--option allow-import-from-derivation "$1" --json "$2" --apply "$3" >/dev/null
}

nix_names() {
	nix --extra-experimental-features "nix-command flakes" eval \
		--option allow-import-from-derivation false --raw "$FLAKE#$1" \
		--apply 'x: builtins.concatStringsSep " " (builtins.attrNames x)'
}

run_eval() {
	local kind="$1"
	local ifd="$2"
	local attr="$3"
	local apply="$4"
	local start end

	start=${EPOCHREALTIME/./}
	if nix_eval "$ifd" "$FLAKE#$attr" "$apply"; then
		end=${EPOCHREALTIME/./}
		printf 'ok   %-7s %6d ms\n' "$kind" "$(((end - start) / 1000))"
	else
		end=${EPOCHREALTIME/./}
		printf 'FAIL %-7s %6d ms\n' "$kind" "$(((end - start) / 1000))" >&2
		return 1
	fi
}

run_images() {
	local -a images batch
	local names selector apply i name

	names=$(nix_names incusConfigurations) || return 1
	[ -n "$names" ] || return 0
	read -ra images <<<"$names"

	for ((i = 0; i < ${#images[@]}; i += IMAGE_BATCH)); do
		batch=("${images[@]:i:IMAGE_BATCH}")
		selector=""
		for name in "${batch[@]}"; do
			selector+="\"$name\" = null; "
		done
		apply="x: builtins.mapAttrs (_: c: { image = c.image.drvPath; metadata = c.metadata.drvPath; toplevel = c.toplevel.drvPath; inherit (c) data_path metadata_path; }) (builtins.intersectAttrs { $selector } x)"
		run_eval image false incusConfigurations "$apply" || return 1
	done
}

case "${1:-}" in
"") ;;
-h | --help)
	usage
	exit 0
	;;
*)
	echo "eval: unknown argument: $1" >&2
	usage >&2
	exit 2
	;;
esac

failed=0

run_eval host true nixosConfigurations \
	'x: builtins.mapAttrs (_: v: v.config.system.build.toplevel.drvPath) x' || failed=1

run_eval home true homeConfigurations \
	'x: builtins.mapAttrs (_: v: v.activationPackage.drvPath) x' || failed=1

run_images || failed=1

if [ "$failed" -ne 0 ]; then
	echo "eval: one or more unit kinds failed" >&2
	exit 1
fi

echo "eval: all units passed"
