#!/usr/bin/env bash
set -euo pipefail

usage() {
	echo "usage: flake-inputs.sh <input NAME|tags|weekly>" >&2
	exit 2
}

mode="${1:-}"
case "$mode" in
input)
	[ "$#" -eq 2 ] || usage
	;;
tags | weekly)
	[ "$#" -eq 1 ] || usage
	;;
*) usage ;;
esac
shift

cd "$(git rev-parse --show-toplevel)"

base_ref="${BASE_REF:-origin/main}"
token="${FORGEJO_API_TOKEN:-}"

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

old_lock="$work_dir/flake.lock.old"
body_file="$work_dir/body.md"
jq_file="$work_dir/compare.jq"
resp_file="$work_dir/resp.json"

cat >"$jq_file" <<'JQ'
def revof:
  if (.rev // "") != "" then .rev
  else
    (.url // "") as $u
    | if ($u | test("nixos-[^/]+\\.[0-9a-f]{7,40}/")) then
        ($u | capture("nixos-[^/]+\\.(?<rev>[0-9a-f]{7,40})/") | .rev)
      else "" end
  end;

def comparelink($old; $new):
  (.original // {}) as $o
  | if $o.type == "github" then
      "https://\($o.host // "github.com")/\($o.owner)/\($o.repo)/compare/\($old)...\($new)"
    elif $o.type == "gitlab" then
      "https://\($o.host // "gitlab.com")/\($o.owner)/\($o.repo)/-/compare/\($old)...\($new)"
    elif $o.type == "tarball"
      and (($o.url // "") | test("channels\\.nixos\\.org|nixos\\.org/channels")) then
      "https://github.com/NixOS/nixpkgs/compare/\($old)...\($new)"
    else "" end;

.nodes as $new
| ($old[0].nodes) as $prev
| [
    $new
    | to_entries[]
    | select(.key != "root")
    | .key as $name
    | .value as $node
    | (($prev[$name].locked // {}) | revof) as $oldrev
    | (($node.locked // {}) | revof) as $newrev
    | select($oldrev != "" and $newrev != "" and $oldrev != $newrev)
    | ($node | comparelink($oldrev; $newrev)) as $link
    | if $link != "" then
        "- `\($name)`: [`\($oldrev[0:7])` → `\($newrev[0:7])`](\($link))"
      else
        "- `\($name)`: `\($oldrev[0:7])` → `\($newrev[0:7])`"
      end
  ]
| sort
| .[]
JQ

root_input_names() {
	jq -r '.nodes.root.inputs | keys[]' flake.lock | sort
}

tagged_lock_entries() {
	local lock="$1"
	jq -r '
		. as $lock
		| ($lock.nodes.root.inputs | to_entries[])
		| .key as $name
		| select(.value | type == "string")
		| .value as $key
		| ($lock.nodes[$key] // {}) as $node
		| ($node.original // {}) as $o
		| select(
			$o.type == "github"
				and (($o.ref // "") | test("^v?[0-9]+(\\.[0-9]+)*$"))
		)
		| [$name, $o.owner, $o.repo, $o.ref]
		| @tsv
	' "$lock" | sort
}

tagged_input_names() {
	tagged_lock_entries flake.lock | cut -f1
}

weekly_inputs() {
	local tagged
	tagged="$(tagged_input_names)"
	local name
	while IFS= read -r name; do
		case "$name" in
		llm-agents) continue ;;
		esac
		if ! printf '%s\n' "$tagged" | grep -Fxq -- "$name"; then
			printf '%s\n' "$name"
		fi
	done < <(root_input_names)
}

lock_diff_lines() {
	local old_lock="$1"
	jq -r --slurpfile old "$old_lock" -f "$jq_file" flake.lock
}

build_body() {
	local old_lock="$1"
	local lines
	lines="$(lock_diff_lines "$old_lock")"
	if [ -z "$lines" ]; then
		echo "flake.lock changed without a tracked input rev change" >&2
		exit 1
	fi
	{
		echo 'Automated by nix flake update.'
		echo
		echo "### Updated inputs"
		echo
		printf '%s\n' "$lines"
	} >"$body_file"
}

request() {
	local method="$1"
	local url="$2"
	local data="${3:-}"
	local status=""
	if [ -n "$data" ]; then
		status="$(curl -sS -X "$method" \
			-H "Authorization: token $token" \
			-H "Content-Type: application/json" \
			--data "$data" -o "$resp_file" -w '%{http_code}' "$url")" || true
	else
		status="$(curl -sS -X "$method" \
			-H "Authorization: token $token" \
			-o "$resp_file" -w '%{http_code}' "$url")" || true
	fi
	case "$status" in
	2[0-9][0-9]) return 0 ;;
	esac
	{
		echo "request failed: $method $url -> HTTP ${status:-none}"
		head -c 400 "$resp_file" 2>/dev/null
		echo
	} >&2
	return 1
}

publish_pr() {
	local branch="$1"
	local title="$2"
	local body="$3"

	git add -u
	git -c user.name="flake-inputs[bot]" -c user.email="noreply@hyshka.com" \
		commit -m "$title"

	if [ "${DRY_RUN:-0}" = "1" ]; then
		echo "pr title: $title"
		echo "branch: $branch"
		cat "$body"
		return 0
	fi

	if [ -z "$token" ]; then
		echo "FORGEJO_API_TOKEN is empty" >&2
		exit 1
	fi

	local repo=""
	local remote
	remote="$(git remote get-url --push origin 2>/dev/null || true)"
	case "$remote" in
	http://* | https://*)
		local rest="${remote#*://}"
		rest="${rest#*@}"
		repo="${rest#*/}"
		repo="${repo%.git}"
		;;
	esac
	[ -n "$repo" ] || repo="${FORGEJO_REPOSITORY:-hyshka/nix-config}"

	case "$repo" in
	*/*) ;;
	*)
		echo "cannot resolve owner/repo from '$repo'" >&2
		exit 1
		;;
	esac

	local api
	if [ -n "${FORGEJO_API_URL:-}" ]; then
		api="${FORGEJO_API_URL%/}"
	else
		local server="${FORGEJO_SERVER_URL:-https://code.home.hyshka.com}"
		api="${server%/}/api/v1"
	fi

	echo "api: $api"
	echo "repo: $repo"

	if request GET "$api/user"; then
		echo "token user: $(jq -r '.login // "?"' "$resp_file")"
	fi

	local remote_sha=""
	remote_sha="$(git ls-remote origin "refs/heads/$branch" | awk '{print $1}')"
	local skip_push=0
	if [ -n "$remote_sha" ]; then
		git fetch --no-tags --quiet origin "refs/heads/$branch"
		if [ "$(git rev-parse "FETCH_HEAD^{tree}")" = "$(git rev-parse "HEAD^{tree}")" ]; then
			skip_push=1
		fi
	fi
	if [ "$skip_push" -eq 1 ]; then
		echo "remote branch $branch already has this tree"
	else
		git push --force origin "HEAD:refs/heads/$branch"
	fi

	request GET "$api/repos/$repo/pulls?state=open&limit=50" || exit 1
	local number
	number="$(jq -r --arg b "$branch" '[.[] | select(.head.ref == $b) | .number][0] // empty' "$resp_file")"

	local payload
	if [ -z "$number" ]; then
		payload="$(jq -n --arg title "$title" --arg head "$branch" --rawfile body "$body" \
			'{title: $title, head: $head, base: "main", body: $body}')"
		request POST "$api/repos/$repo/pulls" "$payload" || {
			echo "hint: opening a pull request needs a token owned by a user with pull request access to $repo" >&2
			exit 1
		}
		number="$(jq -r '.number // empty' "$resp_file")"
		echo "opened PR #$number"
	else
		payload="$(jq -n --arg title "$title" --rawfile body "$body" \
			'{title: $title, body: $body}')"
		request PATCH "$api/repos/$repo/pulls/$number" "$payload" || exit 1
		echo "updated PR #$number"
	fi

	request GET "$api/repos/$repo/labels" || exit 1
	local label_ids
	label_ids="$(jq -c '[.[] | select(.name == "dependencies" or .name == "automated") | .id]' "$resp_file")"
	if [ "$label_ids" != "[]" ]; then
		request POST "$api/repos/$repo/issues/$number/labels" "{\"labels\": $label_ids}" || exit 1
	else
		echo "labels dependencies/automated not found; PR left unlabeled" >&2
	fi
}

input_mode() {
	local name="$1"
	local names
	names="$(root_input_names)"
	if ! grep -Fxq -- "$name" <<<"$names"; then
		echo "unknown flake input: $name" >&2
		exit 1
	fi
	local branch="flake-input/$name"
	git show "${base_ref}:flake.lock" >"$old_lock"
	git checkout -B "$branch" "$base_ref"
	nix flake update "$name"
	if git diff --quiet -- flake.lock; then
		echo "flake.lock already current"
		return 0
	fi
	build_body "$old_lock"
	publish_pr "$branch" "chore(flake): update $name" "$body_file"
}

weekly_mode() {
	local names
	names="$(weekly_inputs)"
	if [ -z "$names" ]; then
		return 0
	fi
	local branch="flake-inputs"
	git show "${base_ref}:flake.lock" >"$old_lock"
	git checkout -B "$branch" "$base_ref"
	local -a args=()
	local name
	while IFS= read -r name; do
		args+=("$name")
	done <<<"$names"
	nix flake update "${args[@]}"
	if git diff --quiet -- flake.lock; then
		echo "flake.lock already current"
		return 0
	fi
	build_body "$old_lock"
	publish_pr "$branch" "chore(flake): update inputs" "$body_file"
}

latest_version_tag() {
	local owner="$1"
	local repo="$2"
	local url="https://github.com/$owner/$repo.git"
	local refs
	if ! refs="$(git ls-remote --refs --tags "$url")"; then
		echo "failed to list tags for $owner/$repo" >&2
		return 1
	fi
	local latest
	latest="$(printf '%s\n' "$refs" |
		sed 's#^.*refs/tags/##' |
		grep -E '^v?[0-9]+(\.[0-9]+)*$' |
		sort -V |
		tail -n 1 || true)"
	if [ -z "$latest" ]; then
		echo "no version tags found for $owner/$repo" >&2
		return 1
	fi
	printf '%s\n' "$latest"
}

replace_flake_input_url() {
	local old_url="$1"
	local new_url="$2"
	if ! grep -Fq -- "$old_url" flake.nix; then
		echo "flake.nix is missing $old_url" >&2
		exit 1
	fi
	local tmp="$work_dir/flake.nix.new"
	: >"$tmp"
	local line
	while IFS= read -r line || [ -n "$line" ]; do
		printf '%s\n' "${line//"$old_url"/"$new_url"}" >>"$tmp"
	done <flake.nix
	mv "$tmp" flake.nix
}

tags_mode() {
	local base_lock="$work_dir/flake.lock.base"
	git show "${base_ref}:flake.lock" >"$base_lock"
	local entries
	entries="$(tagged_lock_entries "$base_lock")"
	local name owner repo current
	while IFS=$'\t' read -r name owner repo current; do
		[ -n "$name" ] || continue
		local latest
		if ! latest="$(latest_version_tag "$owner" "$repo")"; then
			exit 1
		fi
		if [ "$latest" = "$current" ]; then
			continue
		fi
		local branch="flake-input/$name"
		git checkout -B "$branch" "$base_ref"
		replace_flake_input_url \
			"\"github:$owner/$repo/$current\"" \
			"\"github:$owner/$repo/$latest\""
		nix flake update "$name"
		{
			echo 'Automated by nix flake update.'
			echo
			echo '### Updated input'
			echo
			echo "- \`$name\`: [\`$current\` → \`$latest\`](https://github.com/$owner/$repo/compare/$current...$latest)"
		} >"$body_file"
		publish_pr "$branch" "chore(flake): bump $name to $latest" "$body_file"
	done <<<"$entries"
}

case "$mode" in
input) input_mode "$1" ;;
tags) tags_mode ;;
weekly) weekly_mode ;;
esac
