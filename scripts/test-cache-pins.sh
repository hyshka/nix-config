#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/bin"
cat >"$tmp/bin/niks3" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
state="${FAKE_PINS_STATE:?}"
case "$1 $2" in
"pins list")
	jq . "$state"
	;;
"pins create")
	jq --arg name "$3" --arg path "$4" '
		map(select(.name != $name)) + [{name: $name, store_path: $path}]
	' "$state" >"$state.new"
	mv "$state.new" "$state"
	;;
"pins delete")
	jq --arg name "$3" 'map(select(.name != $name))' "$state" >"$state.new"
	mv "$state.new" "$state"
	;;
*)
	echo "unexpected niks3 invocation: $*" >&2
	exit 1
	;;
esac
EOF
chmod +x "$tmp/bin/niks3"

export FAKE_PINS_STATE="$tmp/pins.json"
export PATH="$tmp/bin:$PATH"
echo '[]' >"$FAKE_PINS_STATE"

a=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-a
b=/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-b
c=/nix/store/cccccccccccccccccccccccccccccccc-c
d=/nix/store/dddddddddddddddddddddddddddddddd-d
e=/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-e

"$root/scripts/cache-pins.sh" workload app "$a"
"$root/scripts/cache-pins.sh" workload app "$a"
[ "$(jq '[.[] | select(.name | startswith("wl-app-"))] | length' "$FAKE_PINS_STATE")" -eq 1 ]
[ "$(jq -r '.[] | select(.name == "wl-app-0") | .store_path' "$FAKE_PINS_STATE")" = "$a" ]
"$root/scripts/cache-pins.sh" workload app "$b"
"$root/scripts/cache-pins.sh" workload app "$c"
[ "$(jq -r '.[] | select(.name == "wl-app-2") | .store_path' "$FAKE_PINS_STATE")" = "$a" ]

"$root/scripts/cache-pins.sh" workload app "$d"
[ "$(jq -r '.[] | select(.name == "wl-app-0") | .store_path' "$FAKE_PINS_STATE")" = "$d" ]
[ "$(jq -r '.[] | select(.name == "wl-app-1") | .store_path' "$FAKE_PINS_STATE")" = "$c" ]
[ "$(jq -r '.[] | select(.name == "wl-app-2") | .store_path' "$FAKE_PINS_STATE")" = "$b" ]
[ "$(jq '[.[] | select(.store_path == "'"$a"'")] | length' "$FAKE_PINS_STATE")" -eq 0 ]

"$root/scripts/cache-pins.sh" base container "$c"
[ "$(jq -r '.[] | select(.name == "base-container") | .store_path' "$FAKE_PINS_STATE")" = "$c" ]

"$root/scripts/cache-pins.sh" switched app "$c"
"$root/scripts/cache-pins.sh" switched app "$d"
[ "$(jq -r '.[] | select(.name == "wl-app-live") | .store_path' "$FAKE_PINS_STATE")" = "$d" ]
[ "$(jq -r '.[] | select(.name == "wl-app-previous") | .store_path' "$FAKE_PINS_STATE")" = "$c" ]

CACHE_RETENTION_N=2 "$root/scripts/cache-pins.sh" workload app "$e"
[ "$(jq -r '.[] | select(.name == "wl-app-0") | .store_path' "$FAKE_PINS_STATE")" = "$e" ]
[ "$(jq -r '.[] | select(.name == "wl-app-1") | .store_path' "$FAKE_PINS_STATE")" = "$d" ]
[ "$(jq '[.[] | select(.name == "wl-app-2")] | length' "$FAKE_PINS_STATE")" -eq 0 ]

CACHE_RETENTION_N=1 "$root/scripts/cache-pins.sh" workload app "$e"
[ "$(jq -r '.[] | select(.name == "wl-app-0") | .store_path' "$FAKE_PINS_STATE")" = "$e" ]
[ "$(jq '[.[] | select(.name | test("^wl-app-[0-9]+$"))] | length' "$FAKE_PINS_STATE")" -eq 1 ]
[ "$(jq '[.[] | select(.name == "wl-app-1")] | length' "$FAKE_PINS_STATE")" -eq 0 ]

"$root/scripts/cache-pins.sh" base vm "$e"
[ "$(jq -r '.[] | select(.name == "base-vm") | .store_path' "$FAKE_PINS_STATE")" = "$e" ]

echo "cache-pins tests passed"
