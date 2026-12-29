#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

assert_eq() {
	local desc="$1" expected="$2" actual="$3"
	if [ "$expected" != "$actual" ]; then
		fail "$desc: expected '$expected', got '$actual'"
	fi
}

mkdir -p "$tmp/bin"

real_git="$(command -v git)"
cat >"$tmp/bin/git" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [ "\${1:-}" = ls-remote ]; then
	printf '%s\n' "\$*" >>"\$FAKE_GIT_LOG"
	case "\${2:-}" in
	origin)
		exec "$real_git" "\$@"
		;;
	esac
	case "\${2:-} \${3:-}" in
	"--refs --tags")
		url="\${4:-}"
		;;
	*)
		echo "unexpected git ls-remote: \$*" >&2
		exit 1
		;;
	esac
	case "\$url" in
	https://github.com/*.git)
		tags_file="\$FAKE_TAGS_DIR/\${url#https://github.com/}"
		tags_file="\${tags_file%.git}"
		[ -f "\$tags_file" ] || {
			echo "no fake tags for \$url" >&2
			exit 1
		}
		n=0
		while IFS= read -r tag; do
			[ -n "\$tag" ] || continue
			n=\$((n + 1))
			printf '%040d\trefs/tags/%s\n' "\$n" "\$tag"
		done <"\$tags_file"
		;;
	*)
		echo "unexpected git ls-remote: \$*" >&2
		exit 1
		;;
	esac
	exit 0
fi
exec "$real_git" "\$@"
EOF
chmod +x "$tmp/bin/git"

cat >"$tmp/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$FAKE_NIX_LOG"
if [ "${1:-}" != flake ] || [ "${2:-}" != update ]; then
	echo "unexpected nix invocation: $*" >&2
	exit 1
fi
shift 2
if [ "${FAKE_NIX_NOOP:-0}" = 1 ]; then
	exit 0
fi
for name in "$@"; do
	jq -e --arg n "$name" '.nodes[$n] != null' flake.lock >/dev/null || {
		echo "unknown fake flake input: $name" >&2
		exit 1
	}
	jq --arg n "$name" '
		.nodes[$n].locked.rev = "ffffffffffffffffffffffffffffffffffffffff"
	' flake.lock >flake.lock.tmp
	mv flake.lock.tmp flake.lock
	ref="$(jq -r --arg n "$name" '.nodes[$n].original.ref // empty' flake.lock)"
	if [ -n "$ref" ]; then
		owner="$(jq -r --arg n "$name" '.nodes[$n].original.owner // empty' flake.lock)"
		repo="$(jq -r --arg n "$name" '.nodes[$n].original.repo // empty' flake.lock)"
		prefix="github:$owner/$repo/"
		newref="$(awk -v p="$prefix" 'index($0, p) { s = substr($0, index($0, p) + length(p)); sub(/[^A-Za-z0-9._-].*$/, "", s); print s; exit }' flake.nix)"
		if [ -n "$newref" ]; then
			jq --arg n "$name" --arg r "$newref" '.nodes[$n].original.ref = $r' flake.lock >flake.lock.tmp
			mv flake.lock.tmp flake.lock
		fi
	fi
done
EOF
chmod +x "$tmp/bin/nix"

cat >"$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
method=GET
url=""
data=""
out=""
write_out=""
while [ "$#" -gt 0 ]; do
	case "$1" in
	-X)
		method="$2"
		shift 2
		;;
	-H)
		shift 2
		;;
	--data)
		data="$2"
		shift 2
		;;
	-o)
		out="$2"
		shift 2
		;;
	-w)
		write_out="$2"
		shift 2
		;;
	-sS)
		shift
		;;
	*)
		url="$1"
		shift
		;;
	esac
done
base="${FAKE_API_URL%/}"
path="${url#"$base"}"
printf '%s %s\n' "$method" "$path" >>"$FAKE_CURL_LOG"
state="$FAKE_API_STATE"
[ -f "$state" ] || printf '[]\n' >"$state"
status=200
body=""
case "$method" in
GET)
	case "$path" in
	/user)
		body='{"login":"bot"}'
		;;
	*"/pulls?state=open&limit=50")
		body="$(cat "$state")"
		;;
	*"/labels")
		body='[{"id":1,"name":"dependencies"},{"id":2,"name":"automated"}]'
		;;
	*)
		status=404
		body='{"message":"not found"}'
		;;
	esac
	;;
POST)
	case "$path" in
	*"/pulls")
		number="$(jq '([.[].number] | max // 0) + 1' "$state")"
		new_state="$(jq --argjson p "$data" --argjson n "$number" \
			'. + [{number: $n, title: $p.title, head: {ref: $p.head}, body: $p.body, labels: []}]' "$state")"
		printf '%s\n' "$new_state" >"$state"
		body="$(jq -n --argjson n "$number" '{number: $n}')"
		;;
	*"/issues/"*"/labels")
		rest="${path#*/issues/}"
		number="${rest%/labels}"
		new_state="$(jq --argjson p "$data" --argjson n "$number" \
			'map(if .number == $n then .labels = ((.labels + $p.labels) | unique) else . end)' "$state")"
		printf '%s\n' "$new_state" >"$state"
		body='[]'
		;;
	*)
		status=404
		body='{"message":"not found"}'
		;;
	esac
	;;
PATCH)
	case "$path" in
	*"/pulls/"*)
		number="${path##*/}"
		new_state="$(jq --argjson p "$data" --argjson n "$number" \
			'map(if .number == $n then .title = $p.title | .body = $p.body else . end)' "$state")"
		printf '%s\n' "$new_state" >"$state"
		body='{}'
		;;
	*)
		status=404
		body='{"message":"not found"}'
		;;
	esac
	;;
*)
	status=404
	body='{"message":"not found"}'
	;;
esac
if [ -n "$out" ]; then
	printf '%s' "$body" >"$out"
else
	printf '%s' "$body"
fi
if [ -n "$write_out" ]; then
	printf '%s' "$status"
fi
EOF
chmod +x "$tmp/bin/curl"

origin="$tmp/origin.git"
work="$tmp/work"
api_state="$tmp/api-state.json"
nix_log="$tmp/nix.log"
curl_log="$tmp/curl.log"
git_log="$tmp/git.log"
tags_dir="$tmp/tags"

export PATH="$tmp/bin:$PATH"
export FAKE_API_STATE="$api_state"
export FAKE_API_URL="http://api.test/api/v1"
export FAKE_CURL_LOG="$curl_log"
export FAKE_NIX_LOG="$nix_log"
export FAKE_GIT_LOG="$git_log"
export FAKE_TAGS_DIR="$tags_dir"
export FORGEJO_API_TOKEN="test"
export FORGEJO_API_URL="$FAKE_API_URL"
export FORGEJO_REPOSITORY="hyshka/nix-config"
unset BASE_REF DRY_RUN FORGEJO_SERVER_URL FAKE_NIX_NOOP GIT_AUTHOR_DATE GIT_COMMITTER_DATE

setup_fixture() {
	git init --bare -q -b main "$origin"
	git init -q -b main "$work"
	cat >"$work/flake.nix" <<'EOF'
{
  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";
    home-manager.url = "github:nix-community/home-manager";
    llm-agents.url = "github:numtide/llm-agents.nix";
    disko.url = "github:nix-community/disko/v1.0.0";
  };

  outputs = { ... }: { };
}
EOF
	cat >"$work/flake.lock" <<'EOF'
{
  "nodes": {
    "root": {
      "inputs": {
        "disko": "disko",
        "home-manager": "home-manager",
        "llm-agents": "llm-agents",
        "nixpkgs": "nixpkgs"
      }
    },
    "disko": {
      "locked": {
        "owner": "nix-community",
        "repo": "disko",
        "rev": "dddddddddddddddddddddddddddddddddddddddd",
        "type": "github"
      },
      "original": {
        "owner": "nix-community",
        "ref": "v1.0.0",
        "repo": "disko",
        "type": "github"
      }
    },
    "home-manager": {
      "locked": {
        "owner": "nix-community",
        "repo": "home-manager",
        "rev": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        "type": "github"
      },
      "original": {
        "owner": "nix-community",
        "repo": "home-manager",
        "type": "github"
      }
    },
    "llm-agents": {
      "locked": {
        "owner": "numtide",
        "repo": "llm-agents.nix",
        "rev": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "type": "github"
      },
      "original": {
        "owner": "numtide",
        "repo": "llm-agents.nix",
        "type": "github"
      }
    },
    "nixpkgs": {
      "locked": {
        "rev": "cccccccccccccccccccccccccccccccccccccccc",
        "type": "tarball",
        "url": "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz"
      },
      "original": {
        "type": "tarball",
        "url": "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz"
      }
    }
  },
  "root": "root",
  "version": 7
}
EOF
	printf '[]\n' >"$api_state"
	git -C "$work" add flake.nix flake.lock
	git -C "$work" -c user.name=test -c user.email=test@example.com commit -q -m initial
	git -C "$work" remote add origin "$origin"
	git -C "$work" push -q -u origin main
}

reset_logs() {
	: >"$nix_log"
	: >"$curl_log"
	: >"$git_log"
}

write_tags() {
	local repo="$1"
	shift
	mkdir -p "$(dirname "$tags_dir/$repo")"
	printf '%s\n' "$@" >"$tags_dir/$repo"
}

run_flake_inputs() {
	set +e
	(
		cd "$work" || exit 1
		"$root/.forgejo/scripts/flake-inputs.sh" "$@"
	) >"$tmp/run.out" 2>"$tmp/run.err"
	rc=$?
	set -e
}

snapshot() {
	printf 'head=%s\n' "$(git -C "$work" rev-parse HEAD)"
	printf 'branch=%s\n' "$(git -C "$work" branch --show-current)"
	printf 'status=%s\n' "$(git -C "$work" status --porcelain)"
	printf 'remote=%s\n' "$(git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' | sort)"
	printf 'state=%s\n' "$(cat "$api_state")"
	printf 'nix=%s\n' "$(cat "$nix_log")"
	printf 'curl=%s\n' "$(cat "$curl_log")"
	printf 'git=%s\n' "$(cat "$git_log")"
}

hash_a="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
hash_b="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
hash_c="cccccccccccccccccccccccccccccccccccccccc"
hash_f="ffffffffffffffffffffffffffffffffffffffff"

setup_fixture

reset_logs
run_flake_inputs input llm-agents
assert_eq "input llm-agents exits 0" "0" "$rc"
assert_eq "input llm-agents updates only llm-agents" "flake update llm-agents" "$(cat "$nix_log")"
git --git-dir="$origin" rev-parse --verify --quiet refs/heads/flake-input/llm-agents >/dev/null ||
	fail "input llm-agents did not push branch flake-input/llm-agents: $(cat "$tmp/run.err")"
assert_eq "input llm-agents commits flake.lock" "flake.lock" \
	"$(git --git-dir="$origin" diff --name-only refs/heads/main refs/heads/flake-input/llm-agents)"
assert_eq "input llm-agents commit author" "flake-inputs[bot] <noreply@hyshka.com>" \
	"$(git --git-dir="$origin" log -1 --format='%an <%ae>' refs/heads/flake-input/llm-agents)"
pr_json="$(jq -c --arg b "flake-input/llm-agents" '[.[] | select(.head.ref == $b)]' "$api_state")"
assert_eq "input llm-agents opens one PR" "1" "$(jq 'length' <<<"$pr_json")"
pr="$(jq -c '.[0]' <<<"$pr_json")"
assert_eq "input llm-agents PR title" "chore(flake): update llm-agents" "$(jq -r '.title' <<<"$pr")"
body="$(jq -r '.body' <<<"$pr")"
expected_line="- \`llm-agents\`: [\`${hash_a:0:7}\` → \`${hash_f:0:7}\`](https://github.com/numtide/llm-agents.nix/compare/${hash_a}...${hash_f})"
grep -Fqx -- "$expected_line" <<<"$body" ||
	fail "input llm-agents PR body missing compare line: $body"
assert_eq "input llm-agents PR labels" "1,2" "$(jq -r '.labels | sort | join(",")' <<<"$pr")"
grep -Eq '^POST /repos/hyshka/nix-config/issues/1/labels$' "$curl_log" ||
	fail "input llm-agents did not post labels: $(cat "$curl_log")"

remote_before="$(git --git-dir="$origin" rev-parse refs/heads/flake-input/llm-agents)"
reset_logs
export GIT_AUTHOR_DATE="@1700000000 +0000"
export GIT_COMMITTER_DATE="@1700000000 +0000"
run_flake_inputs input llm-agents
unset GIT_AUTHOR_DATE GIT_COMMITTER_DATE
assert_eq "repeat input llm-agents exits 0" "0" "$rc"
assert_eq "repeat input llm-agents updates only llm-agents" "flake update llm-agents" "$(cat "$nix_log")"
local_head="$(git -C "$work" rev-parse HEAD)"
[ "$local_head" != "$remote_before" ] ||
	fail "repeat input llm-agents produced an identical commit; push skip is untested"
assert_eq "repeat input llm-agents builds the same tree" \
	"$(git --git-dir="$origin" rev-parse "${remote_before}^{tree}")" \
	"$(git -C "$work" rev-parse 'HEAD^{tree}')"
assert_eq "repeat input llm-agents leaves remote branch commit unchanged" \
	"$remote_before" "$(git --git-dir="$origin" rev-parse refs/heads/flake-input/llm-agents)"
assert_eq "repeat input llm-agents keeps one open PR" "1" \
	"$(jq '[.[] | select(.head.ref == "flake-input/llm-agents")] | length' "$api_state")"

reset_logs
run_flake_inputs weekly
assert_eq "weekly exits 0" "0" "$rc"
assert_eq "weekly updates home-manager and nixpkgs" "flake update home-manager nixpkgs" "$(cat "$nix_log")"
git --git-dir="$origin" rev-parse --verify --quiet refs/heads/flake-inputs >/dev/null ||
	fail "weekly did not push branch flake-inputs: $(cat "$tmp/run.err")"
assert_eq "weekly commits flake.lock" "flake.lock" \
	"$(git --git-dir="$origin" diff --name-only refs/heads/main refs/heads/flake-inputs)"
pr_json="$(jq -c --arg b "flake-inputs" '[.[] | select(.head.ref == $b)]' "$api_state")"
assert_eq "weekly opens one PR" "1" "$(jq 'length' <<<"$pr_json")"
pr="$(jq -c '.[0]' <<<"$pr_json")"
assert_eq "weekly PR title" "chore(flake): update inputs" "$(jq -r '.title' <<<"$pr")"
body="$(jq -r '.body' <<<"$pr")"
expected_hm="- \`home-manager\`: [\`${hash_b:0:7}\` → \`${hash_f:0:7}\`](https://github.com/nix-community/home-manager/compare/${hash_b}...${hash_f})"
expected_nixpkgs="- \`nixpkgs\`: [\`${hash_c:0:7}\` → \`${hash_f:0:7}\`](https://github.com/NixOS/nixpkgs/compare/${hash_c}...${hash_f})"
grep -Fqx -- "$expected_hm" <<<"$body" ||
	fail "weekly PR body missing home-manager compare line: $body"
grep -Fqx -- "$expected_nixpkgs" <<<"$body" ||
	fail "weekly PR body missing nixpkgs compare line: $body"
if grep -Fq 'disko' <<<"$body" || grep -Fq 'llm-agents' <<<"$body"; then
	fail "weekly PR body includes excluded inputs: $body"
fi
if grep -Fq 'disko' <<<"$(cat "$nix_log")" || grep -Fq 'llm-agents' <<<"$(cat "$nix_log")"; then
	fail "weekly updated excluded inputs: $(cat "$nix_log")"
fi
assert_eq "weekly PR labels" "1,2" "$(jq -r '.labels | sort | join(",")' <<<"$pr")"

before="$(snapshot)"
run_flake_inputs input
[ "$rc" -ne 0 ] || fail "input without a name exited 0"
assert_eq "input without a name changes nothing" "$before" "$(snapshot)"
run_flake_inputs input unknown-input
[ "$rc" -ne 0 ] || fail "input unknown-input exited 0"
assert_eq "input unknown-input changes nothing" "$before" "$(snapshot)"
run_flake_inputs bogus
assert_eq "invalid mode exits 2" "2" "$rc"
grep -Fq 'usage:' "$tmp/run.err" || fail "invalid mode did not print usage on stderr"
assert_eq "invalid mode changes nothing" "$before" "$(snapshot)"

remote_before="$(git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' | sort)"
api_before="$(cat "$api_state")"
reset_logs
export FAKE_NIX_NOOP=1
run_flake_inputs input home-manager
unset FAKE_NIX_NOOP
assert_eq "no-op input exits 0" "0" "$rc"
assert_eq "no-op input logs flake update home-manager" "flake update home-manager" "$(cat "$nix_log")"
assert_eq "no-op input leaves HEAD at base ref" \
	"$(git -C "$work" rev-parse origin/main)" "$(git -C "$work" rev-parse HEAD)"
assert_eq "no-op input creates no remote branch" "$remote_before" \
	"$(git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' | sort)"
assert_eq "no-op input changes no API state" "$api_before" "$(cat "$api_state")"

git -C "$work" checkout -q main
write_tags nix-community/disko v0.9.0 v1.0.0 v1.10.0 v1.9.0 v2.0.0-rc1 assets documentation
reset_logs
run_flake_inputs tags
assert_eq "tags exits 0" "0" "$rc"
assert_eq "tags updates disko" "flake update disko" "$(cat "$nix_log")"
grep -Fqx -- "ls-remote --refs --tags https://github.com/nix-community/disko.git" "$git_log" ||
	fail "tags did not query disko tags with git ls-remote: $(cat "$git_log")"
git --git-dir="$origin" rev-parse --verify --quiet refs/heads/flake-input/disko >/dev/null ||
	fail "tags did not push branch flake-input/disko: $(cat "$tmp/run.err")"
branch_nix="$(git --git-dir="$origin" show refs/heads/flake-input/disko:flake.nix)"
grep -Fq -- 'github:nix-community/disko/v1.10.0' <<<"$branch_nix" ||
	fail "tags did not select the latest version tag v1.10.0: $branch_nix"
if grep -Fq -- 'github:nix-community/disko/v1.0.0' <<<"$branch_nix"; then
	fail "tags left the old disko pin in flake.nix: $branch_nix"
fi
assert_eq "tags commits flake.nix and flake.lock" $'flake.lock\nflake.nix' \
	"$(git --git-dir="$origin" diff --name-only refs/heads/main refs/heads/flake-input/disko | sort)"
assert_eq "tags commit author" "flake-inputs[bot] <noreply@hyshka.com>" \
	"$(git --git-dir="$origin" log -1 --format='%an <%ae>' refs/heads/flake-input/disko)"
pr_json="$(jq -c --arg b "flake-input/disko" '[.[] | select(.head.ref == $b)]' "$api_state")"
assert_eq "tags opens one PR" "1" "$(jq 'length' <<<"$pr_json")"
pr="$(jq -c '.[0]' <<<"$pr_json")"
assert_eq "tags PR title" "chore(flake): bump disko to v1.10.0" "$(jq -r '.title' <<<"$pr")"
expected_line="- \`disko\`: [\`v1.0.0\` → \`v1.10.0\`](https://github.com/nix-community/disko/compare/v1.0.0...v1.10.0)"
body="$(jq -r '.body' <<<"$pr")"
expected_body="$(printf '%s\n\n%s\n\n%s' 'Automated by nix flake update.' '### Updated input' "$expected_line")"
assert_eq "tags PR body" "$expected_body" "$body"
assert_eq "tags PR labels" "1,2" "$(jq -r '.labels | sort | join(",")' <<<"$pr")"

git -C "$work" checkout -q main
write_tags nix-community/disko v0.9.0 v1.0.0
reset_logs
head_before="$(git -C "$work" rev-parse HEAD)"
branch_before="$(git -C "$work" branch --show-current)"
status_before="$(git -C "$work" status --porcelain)"
remote_before="$(git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' | sort)"
api_before="$(cat "$api_state")"
flake_before="$(cat "$work/flake.nix")"
run_flake_inputs tags
assert_eq "no-op tags exits 0" "0" "$rc"
assert_eq "no-op tags leaves HEAD" "$head_before" "$(git -C "$work" rev-parse HEAD)"
assert_eq "no-op tags leaves branch" "$branch_before" "$(git -C "$work" branch --show-current)"
assert_eq "no-op tags leaves work tree unchanged" "$status_before" "$(git -C "$work" status --porcelain)"
assert_eq "no-op tags leaves remote refs" "$remote_before" \
	"$(git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' | sort)"
assert_eq "no-op tags leaves API state" "$api_before" "$(cat "$api_state")"
assert_eq "no-op tags leaves flake.nix unchanged" "$flake_before" "$(cat "$work/flake.nix")"
assert_eq "no-op tags runs no nix update" "" "$(cat "$nix_log")"
assert_eq "no-op tags makes no API calls" "" "$(cat "$curl_log")"
assert_eq "no-op tags only queries tags" \
	"ls-remote --refs --tags https://github.com/nix-community/disko.git" "$(cat "$git_log")"

write_tags nix-community/disko v2.0.0-rc1 assets documentation
reset_logs
run_flake_inputs tags
[ "$rc" -ne 0 ] || fail "tags with no version tags exited 0"
grep -Fq 'no version tags found for nix-community/disko' "$tmp/run.err" ||
	fail "tags without version tags did not report an error: $(cat "$tmp/run.err")"
assert_eq "failed tags leaves HEAD" "$head_before" "$(git -C "$work" rev-parse HEAD)"
assert_eq "failed tags leaves remote refs" "$remote_before" \
	"$(git --git-dir="$origin" for-each-ref --format='%(refname) %(objectname)' | sort)"
assert_eq "failed tags leaves API state" "$api_before" "$(cat "$api_state")"
assert_eq "failed tags leaves flake.nix unchanged" "$flake_before" "$(cat "$work/flake.nix")"

echo "flake-inputs tests passed"
