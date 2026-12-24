#!/usr/bin/env bash
set -euo pipefail

usage="usage: tofu.sh <opentofu-command> [args...]"

if [ "$#" -eq 0 ]; then
	echo "$usage" >&2
	exit 2
fi

case "$1" in
help)
	echo "$usage"
	exit 0
	;;
esac

cmd="$1"
shift

: "${TOFU_ROOT:?TOFU_ROOT is not set}"
: "${TOFU_CONFIG:?TOFU_CONFIG is not set}"

rootDir="$PWD/$TOFU_ROOT"

if [ -n "${CI:-}" ]; then
	# CI: keep checkout clean and never rewrite the lock file.
	workdir="$(mktemp -d)"
	trap 'rm -rf "$workdir"' EXIT
	ln -sf "$TOFU_CONFIG" "$workdir/config.tf.json"
	cp -f "$rootDir/.terraform.lock.hcl" "$workdir/"
	cd "$workdir"
	initArgs=(-input=false -lockfile=readonly)
else
	cd "$rootDir"
	ln -sf "$TOFU_CONFIG" config.tf.json
	initArgs=()
fi

if [ -n "${TOFU_INIT_ARGS:-}" ]; then
	# shellcheck disable=SC2206
	initArgs+=(${TOFU_INIT_ARGS})
fi

if [ "$cmd" = validate ]; then
	tofu init -backend=false "${initArgs[@]}"
	tofu validate "$@"
	exit
fi

extraArgs=()
case "$cmd" in
plan | destroy)
	extraArgs=(-lock-timeout=5m)
	;;
apply)
	extraArgs=(-auto-approve -lock-timeout=5m)
	;;
esac

varArgs=()
case "$cmd" in
plan | apply | destroy | import | refresh)
	if [ -n "${TOFU_VAR_FILE:-}" ]; then
		varArgs+=(-var-file="$TOFU_VAR_FILE")
	fi
	;;
esac

tofu init "${initArgs[@]}"
tofu "$cmd" "${extraArgs[@]}" "${varArgs[@]}" "$@"
