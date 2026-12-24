#!/usr/bin/env bash
# Look, in a checkout of a repository, for what holds its pins:
#   - a tommystandards or tjentic pin whose repository has merged something since;
#   - a Renovate pull request that passes and is still open.
# It writes ask=true to GITHUB_OUTPUT when a Renovate run would move something, and stalled=true when something has been
# held longer than STALL_AFTER_MINUTES, naming each in an ::error annotation. It exits 0 either way, so that the caller
# asks before it fails.
# The pins it reads are the ones default.json has Renovate move, so keep the two together.
# Needs git, gh and jq, GITHUB_REPOSITORY, and GH_TOKEN with read access to that repository's pull requests.
set -euo pipefail

repository=${GITHUB_REPOSITORY:?}
stall_after=$((${STALL_AFTER_MINUTES:-120} * 60))
# A pull request that only just opened may still be about to get its checks.
settle_after=600
export GIT_TERMINAL_PROMPT=0
now=$(date +%s)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

ask=false
stalled=false

stall() { # <message>
  echo "::error::$1"
  stalled=true
}

owners='(tommystandards|tjentic)'
name='[A-Za-z0-9_.-]+'
sha='[0-9a-f]{40}'

# "owner/repository sha" for each pin in one file.
pins_in() { # <path>
  case "/$1" in
    */.claude-plugin/marketplace.json | */.agents/plugins/marketplace.json)
      jq -r '.plugins[]?.source | objects | select(.sha) | "\(.url // .repo) \(.sha)"' "$1" \
        | sed -nE "s#^(https://github\.com/)?$owners/($name) ($sha)\$#\2/\3 \4#p"
      ;;
    */.github/workflows/*.yml | */.github/workflows/*.yaml | */action.yml | */action.yaml)
      # A `uses:` pin with a comment is left to Renovate's github-actions manager, which skips these repositories'
      # pins because they have no version.
      sed -nE "s#.*uses:[[:space:]]*[\"']?$owners/($name)(/[^@[:space:]\"']+)?@($sha)[\"']?[[:space:]]*\$#\1/\2 \4#p" "$1"
      sed -nE "s#.*git\+https://github\.com/$owners/($name)@($sha).*#\1/\2 \3#p" "$1"
      ;;
    */pyproject.toml)
      sed -nE "s#.*git[[:space:]]*=[[:space:]]*\"https://github\.com/$owners/($name)\".*rev[[:space:]]*=[[:space:]]*\"($sha)\".*#\1/\2 \3#p" "$1"
      ;;
  esac
}

pins() {
  local path
  git ls-files | while IFS= read -r path; do
    [ ! -f "$path" ] || pins_in "$path"
  done | sed -E 's#\.git # #' | sort -u
}

minutes_since() { # <epoch seconds>
  echo $(((now - $1) / 60))
}

behind=false
check_pin() { # <owner/repository> <pinned commit>
  local target=$1 pin=$2 url head history since
  url="https://github.com/${target}.git"
  if ! head=$(git ls-remote -- "$url" HEAD 2> /dev/null | cut -f1) || [ -z "$head" ]; then
    # A private repository, which this repository's token cannot read. Renovate can, so ask it on every run.
    echo "::warning::${target} can't be read, so whether its pin is behind is unknown. Renovate is asked to run instead"
    ask=true
    return
  fi
  [ "$head" != "$pin" ] || return 0
  history="$scratch/${target/\//_}"
  [ -d "$history" ] || git clone --quiet --bare --filter=tree:0 --single-branch "$url" "$history"
  behind=true
  # The first commit on the default branch after the pin is the merge the pin has waited for longest.
  if ! since=$(git -C "$history" log --first-parent --format=%ct "${pin}..HEAD" 2> /dev/null); then
    stall "${target} has no commit ${pin}, which ${repository} pins"
    return
  fi
  since=$(tail -n 1 <<< "$since")
  [ -n "$since" ] || since=$(git -C "$history" log -1 --format=%ct HEAD)
  echo "${target}: pinned ${pin:0:7}, head ${head:0:7}, behind for $(minutes_since "$since") minutes"
  if ((now - since > stall_after)); then
    stall "${target} merged $(minutes_since "$since") minutes ago and ${repository} still pins ${pin:0:7}"
  fi
}

renovate_pulls() {
  gh pr list --repo "$repository" --state open --limit 100 \
    --json url,author,headRefName,isCrossRepository,createdAt,mergeStateStatus \
    | jq -c '[.[] | select(.author.login == "app/renovate" and (.isCrossRepository | not))]'
}

pin_pull_open=false
check_pulls() {
  local pulls url state created
  pulls=$(renovate_pulls)
  # GitHub works out a merge state only once something asks for it.
  if jq -e 'any(.mergeStateStatus == "UNKNOWN")' <<< "$pulls" > /dev/null; then
    sleep "${UNKNOWN_RETRY_SECONDS:-10}"
    pulls=$(renovate_pulls)
  fi
  if jq -e 'any(.headRefName | test("^renovate/.*-publisher-pins$"))' <<< "$pulls" > /dev/null; then
    pin_pull_open=true
  fi
  while IFS=$'\t' read -r url state created; do
    [ -n "$url" ] || continue
    ((now - created > settle_after)) || continue
    ask=true
    if [ "$state" = CLEAN ] && ((now - created > stall_after)); then
      stall "${url} passes and has been open for $(minutes_since "$created") minutes without merging"
    fi
  done < <(jq -r '.[] | select(.mergeStateStatus | IN("CLEAN", "BEHIND", "DIRTY"))
    | [.url, .mergeStateStatus, (.createdAt | fromdateiso8601)] | @tsv' <<< "$pulls")
}

found=$(pins)
# Read on fd 3, so that nothing in the loop consumes the list.
while read -r target pin <&3; do
  [ -n "$target" ] || continue
  # default.json leaves plugin-template's pins of itself where they are.
  [ "$repository" != tommystandards/plugin-template ] || [ "$target" != "$repository" ] || continue
  check_pin "$target" "$pin"
done 3<<< "$found"
check_pulls

# An open pin pull request merges by itself once it passes, and check_pulls asks for the run it needs.
if [ "$behind" = true ] && [ "$pin_pull_open" = false ]; then
  ask=true
fi
printf 'ask=%s\nstalled=%s\n' "$ask" "$stalled" | tee -a "${GITHUB_OUTPUT:-/dev/null}"
