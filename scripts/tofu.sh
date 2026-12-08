#!/usr/bin/env bash
set -euo pipefail

: "${TOFU_CONFIG:?TOFU_CONFIG is not set}"
: "${TOFU_CMD:?TOFU_CMD is not set}"

if [ "${TOFU_ROOT_IMAGES:-0}" = 1 ]; then
	: "${IMAGE_ROOTS:?IMAGE_ROOTS is not set}"
	# Source so the GC-root lock FD stays open through `tofu apply`.
	# shellcheck disable=SC1090
	. "$IMAGE_ROOTS" --locked-exit
fi

if [ -n "${CI:-}" ]; then
	# CI: keep checkout clean and never rewrite the lock file.
	workdir="$(mktemp -d)"
	trap 'rm -rf "$workdir"' EXIT
	ln -sf "$TOFU_CONFIG" "$workdir/config.tf.json"
	cp -f ./.terraform.lock.hcl "$workdir/" 2>/dev/null || true
	cd "$workdir"
	initArgs=(-input=false -lockfile=readonly)
else
	ln -sf "$TOFU_CONFIG" config.tf.json
	initArgs=()
fi

if [ -n "${TOFU_INIT_ARGS:-}" ]; then
	# shellcheck disable=SC2206
	initArgs+=(${TOFU_INIT_ARGS})
fi

if [ "$TOFU_CMD" = validate ]; then
	tofu init -backend=false "${initArgs[@]}"
	tofu validate "$@"
	exit
fi

extraArgs=()
case "$TOFU_CMD" in
plan | destroy)
	extraArgs=(-lock-timeout=5m)
	;;
apply)
	extraArgs=(-auto-approve -lock-timeout=5m -parallelism=3)
	;;
esac

varArgs=()
if [ -n "${TOFU_VAR_FILE:-}" ]; then
	varArgs+=(-var-file="$TOFU_VAR_FILE")
fi

tofu init "${initArgs[@]}"
tofu "$TOFU_CMD" "${extraArgs[@]}" "${varArgs[@]}" "$@"
