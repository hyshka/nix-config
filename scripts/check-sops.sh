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

# toFile materialises the evaluated content, so the shell can read it even when
# the source path is not in the store; the single quotes are Nix interpolation.
# shellcheck disable=SC2016
check_secret_keys() {
	local target=$1 label=$2
	local rows_text row owner name key file
	local json_file=$work_dir/secret.json
	local -a rows
	rows_text=$(nix eval --raw ".#$target" --apply '
		units: builtins.concatStringsSep "\n" (builtins.concatMap (u:
			let c = units.${u}.config;
			in map (n:
				let s = c.sops.secrets.${n};
				in if s.key == "" || (s.format != "yaml" && s.format != "json") then "" else "${u}\t${n}\t${s.key}\t${toString (builtins.toFile (builtins.baseNameOf (toString s.sopsFile)) (builtins.readFile s.sopsFile))}"
			) (builtins.attrNames c.sops.secrets)
		) (builtins.attrNames units))') ||
		fail "could not evaluate $label secrets"
	mapfile -t rows <<<"$rows_text"
	for row in "${rows[@]}"; do
		[ -n "$row" ] || continue
		IFS=$'\t' read -r owner name key file <<<"$row"
		[ -f "$file" ] || fail "$label '$owner' secret '$name': $file is not readable"
		yq -o=json "$file" >"$json_file" 2>/dev/null ||
			fail "$label '$owner' secret '$name': $file is not readable as YAML or JSON"
		jq -e --arg key "$key" 'getpath($key | split("/")) | type == "string"' "$json_file" >/dev/null 2>&1 ||
			fail "$label '$owner' declares sops secret '$name' (key '$key') but $file lacks it"
	done
}

check_secret_keys nixosConfigurations host
check_secret_keys incusConfigurations workload

mapfile -t secret_files < <(
	find hosts/nixos -maxdepth 2 -name 'secrets.yaml' -type f
	find infra -path '*/secrets/*' -type f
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
hosts=$(nix eval --raw .#nixosConfigurations --apply 'x: builtins.concatStringsSep " " (builtins.attrNames x)')
for host in $hosts; do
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

echo "sops check: recipients match .sops.yaml and declared keys exist"
