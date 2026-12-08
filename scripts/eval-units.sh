#!/usr/bin/env bash
set -euo pipefail

LC_ALL=C
export LC_ALL

FLAKE="${FLAKE:-.}"
IMAGE_BATCH=5

usage() {
	cat <<'EOF'
usage: eval

Evaluate every host, home, and image unit. Only the openchamber image builds a
helper derivation at evaluation time (its bun dependencies); no unit is built.
EOF
}

nix_eval() {
	local err
	err=$(mktemp)
	if ! nix --extra-experimental-features "nix-command flakes" eval \
		--option abort-on-warn "${4:-true}" \
		--option allow-import-from-derivation "$1" --json "$2" --apply "$3" \
		>/dev/null 2>"$err"; then
		cat "$err" >&2
		rm -f "$err"
		return 1
	fi
	if grep -q '^trace: warning:' "$err"; then
		cat "$err" >&2
		rm -f "$err"
		return 1
	fi
	rm -f "$err"
}

nix_names() {
	nix --extra-experimental-features "nix-command flakes" eval \
		--option abort-on-warn true \
		--option allow-import-from-derivation false --raw "$FLAKE#$1" \
		--apply 'x: builtins.concatStringsSep " " (builtins.attrNames x)'
}

run_eval() {
	local kind="$1"
	local ifd="$2"
	local attr="$3"
	local apply="$4"
	local abort_warn="${5:-true}"
	local start end

	start=${EPOCHREALTIME/./}
	if nix_eval "$ifd" "$FLAKE#$attr" "$apply" "$abort_warn"; then
		end=${EPOCHREALTIME/./}
		printf 'ok   %-7s %6d ms\n' "$kind" "$(((end - start) / 1000))"
	else
		end=${EPOCHREALTIME/./}
		printf 'FAIL %-7s %6d ms\n' "$kind" "$(((end - start) / 1000))" >&2
		return 1
	fi
}

# openchamber's package generates its bun dependency file with bun2nix at
# evaluation time, so its image needs import-from-derivation. Every other image
# keeps the no-IFD gate.
eval_image_group() {
	local ifd="$1"
	shift
	local -a images=("$@")
	local -a batch
	local selector apply i name

	for ((i = 0; i < ${#images[@]}; i += IMAGE_BATCH)); do
		batch=("${images[@]:i:IMAGE_BATCH}")
		selector=""
		for name in "${batch[@]}"; do
			selector+="\"$name\" = null; "
		done
		apply="x: builtins.mapAttrs (name: c: if c.config.warnings == [] then { image = c.image.drvPath; metadata = c.metadata.drvPath; toplevel = c.toplevel.drvPath; inherit (c) data_path metadata_path; } else throw (\"image \" + name + \" has warnings:\\n\" + builtins.concatStringsSep \"\\n\" c.config.warnings)) (builtins.intersectAttrs { $selector } x)"
		run_eval image "$ifd" incusConfigurations "$apply" false || return 1
	done
}

run_images() {
	local names name
	local -a images=() ifd_images=() plain_images=()

	names=$(nix_names incusConfigurations) || return 1
	[ -n "$names" ] || return 0
	read -ra images <<<"$names"

	for name in "${images[@]}"; do
		if [ "$name" = openchamber ]; then
			ifd_images+=("$name")
		else
			plain_images+=("$name")
		fi
	done

	eval_image_group false "${plain_images[@]}" || return 1
	eval_image_group true "${ifd_images[@]}" || return 1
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
	'x: builtins.mapAttrs (name: v: if v.config.warnings == [] then v.config.system.build.toplevel.drvPath else throw ("host " + name + " has warnings:\n" + builtins.concatStringsSep "\n" v.config.warnings)) x' || failed=1

run_eval home true homeConfigurations \
	'x: builtins.mapAttrs (name: v: if v.config.warnings == [] then v.activationPackage.drvPath else throw ("home " + name + " has warnings:\n" + builtins.concatStringsSep "\n" v.config.warnings)) x' || failed=1

run_images || failed=1

if [ "$failed" -ne 0 ]; then
	echo "eval: one or more unit kinds failed" >&2
	exit 1
fi

echo "eval: all units passed"
