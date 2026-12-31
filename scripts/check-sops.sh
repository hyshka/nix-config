#!/usr/bin/env bash
set -euo pipefail

cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

sops_file=.sops.yaml
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

fail() {
	echo "sops check: $*" >&2
	exit 1
}

[ -f "$sops_file" ] || fail "missing $sops_file"

operator=$(awk '$1 == "-" && $2 == "&operator" { print $3; exit }' "$sops_file")
[ -n "$operator" ] || fail "missing &operator age recipient in $sops_file"

duplicates=$(
	yq -r 'explode(.) | .keys[] | to_entries[] | select(.value | tag == "!!seq") | .value[] | select(test("^age1"))' "$sops_file" |
		sort | uniq -d
)
[ -z "$duplicates" ] || fail "duplicate age recipient(s) in $sops_file: $duplicates"

other_age_recipients=$(
	yq -r 'explode(.) | .creation_rules[] | select(.path_regex | test("^workloads/") | not) | .key_groups[]?.age[]?' "$sops_file" |
		sort -u
)

declare -A workload_recipient=()
while IFS=$'\t' read -r rule_path age_list; do
	[ -n "$rule_path" ] || continue
	if [[ ! $rule_path =~ ^workloads/([^/]+)/secrets/ ]]; then
		fail "workload creation rule path '$rule_path' must match workloads/<name>/secrets/..."
	fi
	workload=${BASH_REMATCH[1]}
	ages=$(printf '%s\n' "$age_list" | tr ',' '\n' | sed '/^$/d')
	if [ -n "$(printf '%s\n' "$ages" | sort | uniq -d)" ]; then
		fail "workload '$workload' creation rule repeats a recipient"
	fi
	if ! printf '%s\n' "$ages" | grep -Fxq "$operator"; then
		fail "workload '$workload' creation rule must include the operator recipient"
	fi
	own=$(printf '%s\n' "$ages" | grep -Fxv "$operator" || true)
	own_count=$(printf '%s\n' "$own" | sed '/^$/d' | wc -l | tr -d ' ')
	if [ "$own_count" -ne 1 ]; then
		fail "workload '$workload' creation rule must have exactly one workload recipient besides the operator"
	fi
	recipient=$(printf '%s\n' "$own" | sed '/^$/d')
	if printf '%s\n' "$other_age_recipients" | grep -Fxq "$recipient"; then
		fail "workload '$workload' reuses a host or user age recipient"
	fi
	if [ -n "${workload_recipient[$recipient]:-}" ]; then
		fail "workloads '${workload_recipient[$recipient]}' and '$workload' share sops recipient '$recipient'"
	fi
	workload_recipient[$recipient]=$workload
done < <(
	yq -r 'explode(.) | .creation_rules[] | select(.path_regex | test("^workloads/")) | [.path_regex, ([.key_groups[]?.age // []] | flatten | join(","))] | @tsv' "$sops_file"
)

# Let sops resolve the creation rule. Drop pgp so the probe needs no keyring.
age_config=$work_dir/sops-age.yaml
yq 'del(.creation_rules[].key_groups[].pgp)' "$sops_file" >"$age_config"
probe=$work_dir/probe.yaml
printf 'probe: true\n' >"$probe"

recipients() {
	sops --config "$age_config" --filename-override "$1" --encrypt "$probe" |
		yq -r '.sops.age[].recipient' |
		sort -u
}

mapfile -t secret_files < <(
	find hosts/nixos -maxdepth 2 -name 'secrets.yaml' -type f
	find home -maxdepth 2 -name 'secrets.yaml' -type f
	find workloads -path '*/secrets/*' -type f
)
[ "${#secret_files[@]}" -gt 0 ] || fail "no secret files found"

for file in "${secret_files[@]}"; do
	status=$(sops --config "$sops_file" filestatus "$file" 2>/dev/null || true)
	case "$status" in
	*'"encrypted":true'*) ;;
	*) fail "$file is not sops-encrypted" ;;
	esac
done

for file in "${secret_files[@]}"; do
	if ! want=$(recipients "$file"); then
		fail "$file matches no creation rule"
	fi
	[ -n "$want" ] || fail "$file matches no creation rule"
	if ! got=$(yq -r '.sops.age[].recipient' "$file" | sort -u); then
		fail "$file has unreadable sops metadata"
	fi
	if ! diff -u <(printf '%s\n' "$want") <(printf '%s\n' "$got") >/dev/null; then
		{
			echo "sops check: $file does not match its creation rule"
			comm -13 <(printf '%s\n' "$got") <(printf '%s\n' "$want") | sed 's/^/  missing: /'
			comm -23 <(printf '%s\n' "$got") <(printf '%s\n' "$want") | sed 's/^/  stale: /'
			echo "  run: sops --config $sops_file updatekeys $file"
		} >&2
		exit 1
	fi
done

common=$(recipients hosts/nixos/common/secrets.yaml)
mapfile -t hosts < <(
	find hosts/nixos -mindepth 1 -maxdepth 1 -type d ! -name common -printf '%f\n' | sort
)
for host in "${hosts[@]}"; do
	if ! key=$(recipients "hosts/nixos/$host/secrets.yaml"); then
		fail "host '$host' has no creation rule for hosts/nixos/$host/secrets.yaml"
	fi
	[ -n "$key" ] || fail "host '$host' has no age recipient"
	while IFS= read -r recipient; do
		[ -n "$recipient" ] || continue
		printf '%s\n' "$common" | grep -Fxq "$recipient" ||
			fail "host '$host' is not a recipient of the common secrets rule"
	done <<<"$key"
done

echo "sops check: recipients match .sops.yaml"
