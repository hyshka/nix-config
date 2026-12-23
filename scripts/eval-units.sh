#!/usr/bin/env bash
set -euo pipefail

LC_ALL=C
export LC_ALL

FLAKE="${FLAKE:-.}"
WORKLOAD_BATCH=5

usage() {
	cat <<'EOF'
usage: eval

Evaluate every host, home, and workload unit. Only the openchamber workload
builds a helper derivation at evaluation time (its bun dependencies); no unit
is built.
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

eval_workload_group() {
	local ifd="$1"
	shift
	local -a workloads=("$@")
	local -a batch
	local selector apply i name

	for ((i = 0; i < ${#workloads[@]}; i += WORKLOAD_BATCH)); do
		batch=("${workloads[@]:i:WORKLOAD_BATCH}")
		selector=""
		for name in "${batch[@]}"; do
			selector+="\"$name\" = null; "
		done
		apply="x: builtins.mapAttrs (name: c: if c.config.warnings == [] then { toplevel = c.toplevel.drvPath; } else throw (\"workload \" + name + \" has warnings:\\n\" + builtins.concatStringsSep \"\\n\" c.config.warnings)) (builtins.intersectAttrs { $selector } x)"
		run_eval workload "$ifd" incusConfigurations "$apply" false || return 1
	done
}

run_workloads() {
	local names name
	local -a workloads=() ifd_workloads=() plain_workloads=()

	names=$(nix_names incusConfigurations) || return 1
	[ -n "$names" ] || return 0
	read -ra workloads <<<"$names"

	for name in "${workloads[@]}"; do
		if [ "$name" = openchamber ]; then
			ifd_workloads+=("$name")
		else
			plain_workloads+=("$name")
		fi
	done

	eval_workload_group false "${plain_workloads[@]}" || return 1
	eval_workload_group true "${ifd_workloads[@]}" || return 1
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

run_workloads || failed=1

if [ "$failed" -ne 0 ]; then
	echo "eval: one or more unit kinds failed" >&2
	exit 1
fi

echo "eval: all units passed"
