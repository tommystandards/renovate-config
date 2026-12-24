#!/usr/bin/env bash
# Test watch-pins.sh and ask-renovate.sh against local repositories standing in for GitHub and a fake gh, so no network or token is needed.
# Needs git, jq and python3 3.11 or later. Run it from anywhere.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cache_dir=${XDG_CACHE_HOME:-$HOME/.cache}
mkdir -p "$cache_dir"
scratch=$(mktemp -d "$cache_dir/watch-pins-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

# The fake gh answers `gh pr list` from $FIXTURES/pulls, and `gh api <endpoint> --jq <filter>` from the file named for
# the endpoint without its query string, with / turned into __. A missing file is an API error.
mkdir "$scratch/bin"
cat > "$scratch/bin/gh" << 'FAKE'
#!/usr/bin/env bash
# Only the fields asked for, and never commits, which GitHub refuses to list for 100 pull requests.
if [ "$1 $2" = 'pr list' ]; then
  while [ "$1" != --json ]; do shift; done
  fields=$2
  [[ ",$fields," != *,commits,* ]] || { echo 'GraphQL: exceeds the maximum limit of 500,000' >&2; exit 1; }
  jq --arg fields "$fields" '[.[] | with_entries(select(.key as $key | $fields | split(",") | index($key)))]' "$FIXTURES/pulls"
  exit 0
fi
[ "$1" = api ] || exit 2
shift
endpoint='' filter='.' method=GET
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) filter=$2; shift ;;
    -X) method=$2; shift ;;
    -F) shift ;;
    --*) ;;
    *) endpoint=$1 ;;
  esac
  shift
done
file="$FIXTURES/$(sed 's|?.*||; s|/|__|g' <<< "$endpoint")"
[ -f "$file" ] || { echo "gh: Not Found (HTTP 404): $endpoint" >&2; exit 1; }
# The one write is an issue's body, read from stdin.
if [ "$method" = PATCH ]; then
  echo "$endpoint" >> "$FIXTURES/writes"
  # A frozen dashboard stays ticked, as when another run ticks it again at once.
  if [ -f "$FIXTURES/frozen" ]; then cat > /dev/null; exit 0; fi
  jq -Rs '{body: .}' > "$file"
  exit 0
fi
jq -r "$filter" "$file"
FAKE
chmod +x "$scratch/bin/gh"

failures=0
assert() { # <description> <condition result: 0 holds>
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; sed 's/^/     /' "$case_dir/output"; failures=$((failures + 1)); fi
}

ago() { # <minutes>
  echo "$(($(date +%s) - $1 * 60))"
}

iso() { # <minutes ago>
  jq -rn --argjson at "$(ago "$1")" '$at | todate'
}

commit() { # <directory> <minutes ago> <message>
  GIT_COMMITTER_DATE="@$(ago "$2") +0000" GIT_AUTHOR_DATE="@$(ago "$2") +0000" \
    git -C "$1" -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false \
    commit --quiet --allow-empty --message "$3"
}

# A repository under the fake GitHub, with one commit per call. Prints the new commit.
publish() { # <owner/repository> <minutes ago>
  local repository="$case_dir/github/$1.git"
  [ -d "$repository" ] || git init --quiet --initial-branch=main "$repository"
  commit "$repository" "$2" Publish
  git -C "$repository" rev-parse HEAD
}

new_case() { # <name>: a repository with no pins and no pull requests
  case_dir="$scratch/$1"
  work="$case_dir/work"
  FIXTURES="$case_dir/fixtures"
  mkdir -p "$FIXTURES" "$case_dir/github"
  git init --quiet "$work"
  echo '[]' > "$FIXTURES/pulls"
}

file() { # <path> <content>
  mkdir -p "$(dirname "$work/$1")"
  printf '%s\n' "$2" > "$work/$1"
  git -C "$work" add "$1"
}

pull() { # <author> <branch> <minutes ago> <merge state> [from a fork] [minutes since its last commit]
  local head
  head="head$(jq length "$FIXTURES/pulls")"
  jq --arg author "$1" --arg branch "$2" --arg created "$(iso "$3")" --arg state "$4" --argjson fork "${5:-false}" \
    --arg head "$head" \
    '. + [{url: ("https://github.com/o/r/pull/" + (length + 1 | tostring)), author: {login: $author},
      headRefName: $branch, headRefOid: $head, createdAt: $created, mergeStateStatus: $state, isCrossRepository: $fork}]' \
    "$FIXTURES/pulls" > "$FIXTURES/pulls.tmp"
  mv "$FIXTURES/pulls.tmp" "$FIXTURES/pulls"
  jq -n --arg date "$(iso "${6:-$3}")" '{commit: {committer: {date: $date}}}' \
    > "$FIXTURES/repos__tommystandards__project__commits__$head"
}

run() { # [repository]
  status=0
  : > "$case_dir/github-output"
  (cd "$work" && PATH="$scratch/bin:$PATH" FIXTURES="$FIXTURES" GITHUB_REPOSITORY="${1:-tommystandards/project}" \
    GITHUB_OUTPUT="$case_dir/github-output" UNKNOWN_RETRY_SECONDS=0 GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="url.file://$case_dir/github/.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/ \
    "$script_dir/watch-pins.sh") > "$case_dir/output" 2>&1 || status=$?
}

says() { # <text>
  grep -qF -- "$1" "$case_dir/output"
}

result() { # <ask> <stalled>: the run exited 0 and wrote these
  [ "$status" -eq 0 ] && [ "$(cat "$case_dir/github-output")" = "ask=$1"$'\n'"stalled=$2" ]
}

uses() { # <owner/repository/path> <commit>
  printf 'jobs:\n  a:\n    uses: %s@%s\n' "$1" "$2"
}

new_case current
pin=$(publish tommystandards/tool 500)
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
run
assert "a current pin asks nothing" "$(result false false; echo $?)"

new_case behind
pin=$(publish tommystandards/tool 500)
publish tommystandards/tool 5 > /dev/null
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
run
assert "a pin behind a new merge asks Renovate to run" "$(result true false; echo $?)"

new_case stalled
pin=$(publish tommystandards/tool 500)
publish tommystandards/tool 180 > /dev/null
publish tommystandards/tool 1 > /dev/null
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
run
assert "a pin behind the oldest merge for over two hours stalls, however new the head" "$(result true true; echo $?)"
assert "the stall names the publisher and the pin" "$(says "::error::tommystandards/tool merged 180 minutes ago and tommystandards/project still pins ${pin:0:7}"; echo $?)"

new_case merge-commit
pin=$(publish tommystandards/tool 600)
publisher="$case_dir/github/tommystandards/tool.git"
git -C "$publisher" switch --quiet --create feature
commit "$publisher" 500 'Old work on a branch'
git -C "$publisher" switch --quiet main
GIT_COMMITTER_DATE="@$(ago 5) +0000" git -C "$publisher" -c user.name=Test -c user.email=test@example.com \
  -c commit.gpgsign=false merge --quiet --no-ff --message Merge feature
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
run
assert "a pin waits from the merge, not from the branch's older commits" "$(result true false; echo $?)"

new_case unknown-commit
publish tommystandards/tool 500 > /dev/null
file .github/workflows/ci.yml "$(uses tommystandards/tool 0000000000000000000000000000000000000000)"
run
assert "a pin the publisher does not have stalls" "$(result true true; echo $?)"

new_case formats
market=$(publish tommystandards/market 500)
github_source=$(publish tommystandards/source 500)
tool=$(publish tjentic/tool 500)
script=$(publish tommystandards/script 500)
first=$(publish tommystandards/first 500)
table=$(publish tommystandards/table 500)
library=$(publish tommystandards/library 500)
commented=$(publish tommystandards/commented 500)
for repository in tommystandards/market tommystandards/source tjentic/tool tommystandards/script tommystandards/library tommystandards/commented tommystandards/first tommystandards/table; do
  publish "$repository" 5 > /dev/null
done
file tests/fixtures/action.yml "    - uses: tommystandards/fixture@1111111111111111111111111111111111111111"
file .claude-plugin/marketplace.json "$(jq -n --arg url "$market" --arg repo "$github_source" '{plugins: [
  {source: {source: "git-subdir", url: "https://github.com/tommystandards/market.git", sha: $url}},
  {source: {source: "github", repo: "tommystandards/source", sha: $repo}},
  {source: "./local"},
  {source: {source: "url", url: "https://github.com/other/plugin.git", sha: $url}}]}')"
file action.yml "    - uses: tjentic/tool/.github/actions/x@$tool
    - run: uv tool run --with git+https://github.com/tommystandards/first.git@$first --from git+https://github.com/tommystandards/script.git@$script x
    - run: uv tool run --from \"git+https://github.com/tommystandards/script.git@$script#subdirectory=x\" x
    - uses: tommystandards/commented@$commented # v1
    - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
file pyproject.toml "[tool.uv.sources]
library = { rev = \"$library\", git = \"https://github.com/tommystandards/library.git\" }

[tool.uv.sources.table]
git = \"https://github.com/tommystandards/table\"
rev = \"$table\""
run tjentic/project
assert "each pin Renovate moves is read" "$(for target in tommystandards/market tommystandards/source tjentic/tool tommystandards/first tommystandards/script tommystandards/library tommystandards/table; do says "$target: pinned" || exit 1; done; echo $?)"
assert "a commented pin, another owner's and one in a tests folder are left" "$(! says commented && ! says other/plugin && ! says fixture; echo $?)"
run
assert "a tommystandards repository's tjentic pin is left to its preset" \
  "$(says 'tommystandards/market: pinned' && ! says tjentic/tool; echo $?)"

new_case template
pin=$(publish tommystandards/tool 500)
publish tommystandards/tool 5 > /dev/null
file a/pyproject.toml 'name = {{ name }}'
file b/pyproject.toml "[tool.uv.sources]
tool = { git = \"https://github.com/tommystandards/tool\", rev = \"$pin\" }"
file c/pyproject.toml 'name = {{ name }}'
run
assert "a pyproject that is not TOML is warned about and the rest is still read" \
  "$(result true false && says '::warning::a/pyproject.toml is not TOML' && says 'tommystandards/tool: pinned'; echo $?)"

new_case broken-manifest
pin=$(publish tommystandards/tool 500)
publish tommystandards/tool 5 > /dev/null
file a/.claude-plugin/marketplace.json '{{ template }}'
file b/.claude-plugin/marketplace.json '{"plugins": ["not an entry"]}'
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
run
assert "a marketplace that can't be read is warned about and the rest is still read" \
  "$(result true false && says "::warning::a/.claude-plugin/marketplace.json can't be read" && says 'tommystandards/tool: pinned'; echo $?)"

new_case own-pins
pin=$(publish tommystandards/plugin-template 500)
publish tommystandards/plugin-template 180 > /dev/null
file .github/workflows/repository-standards.yml "$(uses tommystandards/plugin-template "$pin")"
run tommystandards/plugin-template
assert "plugin-template's pins of itself are left" "$(result false false; echo $?)"
run
assert "another repository's pin of plugin-template is read" "$(result true true; echo $?)"

new_case unreadable
file .github/workflows/ci.yml "$(uses tommystandards/private 1111111111111111111111111111111111111111)"
run
assert "an unreadable publisher asks Renovate without stalling" "$(result true false; echo $?)"
assert "an unreadable publisher is warned about" "$(says "::warning::tommystandards/private can't be read"; echo $?)"

new_case pin-pull-open
pin=$(publish tommystandards/tool 500)
publish tommystandards/tool 30 > /dev/null
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
pull app/renovate renovate/tommystandards-publisher-pins 200 BLOCKED false 2
run
assert "a pin pull request just pushed is left to run its checks" "$(result false false; echo $?)"

new_case pin-pull-failing
pin=$(publish tommystandards/tool 500)
publish tommystandards/tool 30 > /dev/null
file .github/workflows/ci.yml "$(uses tommystandards/tool "$pin")"
pull app/renovate renovate/tommystandards-publisher-pins 200 BLOCKED false 60
run
assert "a pin pull request held by its checks does not keep a new merge waiting" "$(result true false; echo $?)"

new_case unmerged
pull app/renovate renovate/digest-updates 180 CLEAN
run
assert "a passing update open for over two hours is asked for and stalls" "$(result true true; echo $?)"
assert "the stall names the pull request" "$(says "::error::https://github.com/o/r/pull/1 passes and has been open for 180 minutes"; echo $?)"

new_case passing
pull app/renovate renovate/digest-updates 30 CLEAN
run
assert "a passing update open a while is asked for" "$(result true false; echo $?)"

new_case rebase
pull app/renovate renovate/digest-updates 30 BEHIND
run
assert "an update behind its base is asked for" "$(result true false; echo $?)"

new_case others
pull app/renovate renovate/digest-updates 2 CLEAN
pull app/renovate renovate/failing 180 UNSTABLE
pull somebody renovate/copy 180 CLEAN
pull app/renovate renovate/fork 180 CLEAN true
run
assert "a new, failing, forked or person's pull request asks nothing" "$(result false false; echo $?)"

# The dashboard's box, served and rewritten by the fake gh.
ask_case() { # <name> <dashboard body>
  new_case "$1"
  jq -n '[{number: 3, title: "Dependency Dashboard"}]' > "$FIXTURES/repos__tommystandards__project__issues"
  jq -n --arg body "$2" '{body: $body}' > "$FIXTURES/repos__tommystandards__project__issues__3"
}

tick() {
  status=0
  PATH="$scratch/bin:$PATH" FIXTURES="$FIXTURES" GITHUB_REPOSITORY=tommystandards/project \
    "$script_dir/ask-renovate.sh" > "$case_dir/output" 2>&1 || status=$?
}

box() { jq -r .body "$FIXTURES/repos__tommystandards__project__issues__3"; }

ask_case waiting 'Updates

- [ ] <!-- manual job -->Run again'
tick
ticked=$(box | grep -cF -- '- [x] <!-- manual job -->')
assert "asking ticks the dashboard's box" "$((status != 0 || ticked != 1))"

ask_case ticked '- [x] <!-- manual job -->Run again'
tick
writes=$(grep -c . "$FIXTURES/writes")
ticked=$(box | grep -cF -- '- [x] <!-- manual job -->')
assert "a box still ticked is ticked afresh" "$((status != 0 || writes != 2 || ticked != 1))"

ask_case raced '- [x] <!-- manual job -->Run again'
: > "$FIXTURES/frozen"
tick
assert "a box another run has just ticked counts as asked" "$status"

ask_case no-box 'Nothing to tick'
tick
assert "a dashboard without the box fails" "$([ "$status" -ne 0 ] && says 'no run-again box'; echo $?)"

new_case no-dashboard
echo '[]' > "$FIXTURES/repos__tommystandards__project__issues"
tick
assert "a repository without a dashboard fails" "$([ "$status" -ne 0 ] && says 'no open Dependency Dashboard'; echo $?)"

echo "$failures failures"
[ "$failures" -eq 0 ]
