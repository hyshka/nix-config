#!/usr/bin/env bash
set -uo pipefail

usage() {
	cat <<'EOF'
usage: deploy.sh [build|boot|switch|test] <host[,host...]> [nh args...]

Builds .#<host> locally, copies the closure to root@<host>, then runs the
chosen action. The action defaults to switch. Extra arguments go to nh os.

examples:
  ./deploy.sh switch starship,tiny1
  ./deploy.sh build tiny1
  ./deploy.sh boot ashyn --refresh
EOF
}

action=switch
case "${1:-}" in
build | boot | switch | test)
	action=$1
	shift
	;;
-h | --help | help)
	usage
	exit 0
	;;
esac

hosts=${1:-}
if [[ -z $hosts ]]; then
	usage >&2
	exit 2
fi
shift

export NIX_SSHOPTS="${NIX_SSHOPTS:--A}"

status=0
IFS=',' read -r -a host_list <<<"$hosts"
for host in "${host_list[@]}"; do
	host=${host//[[:space:]]/}
	[[ -n $host ]] || continue
	printf '==> %s %s\n' "$action" "$host"
	nh os "$action" ".#$host" --target-host "root@$host" "$@" || status=$?
done

exit "$status"
