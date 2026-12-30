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

if [ -n "${CI:-}" ]; then
	if [ -z "${INCUS_CONF:-}" ] || [ ! -r "$INCUS_CONF/config.yml" ]; then
		echo "upgrade: ${INCUS_CONF:-INCUS_CONF}/config.yml is not readable; the runner service is missing its Incus remote configuration" >&2
		exit 1
	fi
fi

health_timeout="${UPGRADE_HEALTH_TIMEOUT:-120}"
poll_interval="${UPGRADE_POLL_INTERVAL:-2}"
health_call_timeout="${UPGRADE_HEALTH_CALL_TIMEOUT:-10}"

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
cache_url="${UPGRADE_CACHE_URL:-}"
if [ -z "$cache_url" ]; then
	cache_url="$(jq -er --arg name "$name" '.[$name].cacheUrl' <<<"$metadata")" || {
		echo "upgrade: missing cache URL for workload: $name" >&2
		exit 1
	}
fi

if ! toplevel="$(
	nix eval --raw --option allow-import-from-derivation true \
		"path:$PWD#incusConfigurations" \
		--apply "cs: if builtins.hasAttr \"$name\" cs then (builtins.getAttr \"$name\" cs).config.system.build.toplevel.outPath else \"\""
)"; then
	echo "upgrade: failed to evaluate incusConfigurations" >&2
	exit 1
fi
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

seconds_to_ns() {
	local value="$1" whole frac
	whole="${value%%.*}"
	if [[ "$value" == *.* ]]; then
		frac="${value#*.}"
	else
		frac=""
	fi
	frac="${frac}000000000"
	frac="${frac:0:9}"
	printf '%d\n' $((10#$whole * 1000000000 + 10#$frac))
}

ns_to_seconds() {
	printf '%d.%09d\n' $(($1 / 1000000000)) $(($1 % 1000000000))
}

already_live=0
if initial_current="$(incus_exec readlink -f /run/current-system)"; then
	if [ "$initial_current" = "$toplevel" ]; then
		already_live=1
	fi
fi

if [ "$already_live" -eq 0 ]; then
	if incus_exec /run/current-system/sw/bin/nix \
		--extra-experimental-features nix-command \
		--option narinfo-cache-negative-ttl 0 \
		copy --from "$cache_url" "$toplevel"; then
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

	if current_system="$(incus_exec readlink -f /run/current-system)"; then
		:
	else
		status=$?
		echo "upgrade: current-system check failed for $name (exit $status)" >&2
		exit 1
	fi
	if [ "$current_system" != "$toplevel" ]; then
		echo "upgrade: current system mismatch for $name: expected $toplevel, got ${current_system:-<empty>}" >&2
		exit 1
	fi
fi

health_timeout_ns="$(seconds_to_ns "$health_timeout")"
poll_interval_ns="$(seconds_to_ns "$poll_interval")"
health_call_timeout_ns="$(seconds_to_ns "$health_call_timeout")"
deadline_ns=$(($(date +%s%N) + health_timeout_ns))
last_status=""
last_output=""
attempt=0
while :; do
	attempt=$((attempt + 1))
	remaining_ns=$((deadline_ns - $(date +%s%N)))
	if [ "$remaining_ns" -le 0 ]; then
		break
	fi
	call_timeout_ns="$health_call_timeout_ns"
	if [ "$remaining_ns" -lt "$call_timeout_ns" ]; then
		call_timeout_ns="$remaining_ns"
	fi
	call_timeout="$(ns_to_seconds "$call_timeout_ns")"
	if output="$(timeout "$call_timeout" incus exec --project "$project" "$remote:$name" -- /run/current-system/sw/bin/healthcheck 2>&1)"; then
		if [ "$(date +%s%N)" -lt "$deadline_ns" ]; then
			if [ "$already_live" -eq 1 ]; then
				printf 'upgrade: %s unchanged %s\n' "$name" "$toplevel"
			else
				printf 'upgrade: %s live %s\n' "$name" "$toplevel"
			fi
			exit 0
		fi
		status=124
	else
		status=$?
	fi
	last_status="$status"
	last_output="$output"
	remaining_ns=$((deadline_ns - $(date +%s%N)))
	if [ "$remaining_ns" -le 0 ]; then
		break
	fi
	printf 'upgrade: %s healthcheck attempt %d failed (exit %s); retrying\n' "$name" "$attempt" "$status"
	sleep_ns="$poll_interval_ns"
	if [ "$remaining_ns" -lt "$sleep_ns" ]; then
		sleep_ns="$remaining_ns"
	fi
	sleep "$(ns_to_seconds "$sleep_ns")"
done

if [ -n "$last_output" ]; then
	echo "upgrade: healthcheck failed for $name (exit $last_status): $last_output" >&2
else
	echo "upgrade: healthcheck failed for $name (exit $last_status)" >&2
fi
exit 1
