#!/usr/bin/env bash
# Tick "run again" on a repository's Dependency Dashboard, so Renovate runs on it in about a minute. It merges nothing:
# Renovate does, by its own settings. Needs gh, GITHUB_REPOSITORY, and GH_TOKEN with write access to its issues.
set -euo pipefail

repository=${GITHUB_REPOSITORY:?}
number=$(gh api --paginate "repos/${repository}/issues?state=open&creator=app%2Frenovate&per_page=100" \
  --jq '.[] | select(.title == "Dependency Dashboard" and (has("pull_request") | not)) | .number' | sed -n 1p)
[ -n "$number" ] || {
  echo "::error::${repository} has no open Dependency Dashboard"
  exit 1
}
waiting='- [ ] <!-- manual job -->'
asked='- [x] <!-- manual job -->'

# Each write starts from a fresh read, so only an edit made between the two is lost.
# A failed call ends the script with its own error, even where the caller tolerates a missing box.
swap() { # <from> <to>
  local body
  body=$(gh api "repos/${repository}/issues/${number}" --jq .body) || exit 1
  [[ $body == *"$1"* ]] || return 1
  printf '%s' "${body/"$1"/"$2"}" | gh api -X PATCH "repos/${repository}/issues/${number}" -F body=@- --silent || exit 1
}

# A box still ticked belongs to a run that may already have read what changed, so tick it afresh.
swap "$asked" "$waiting" || true
if ! swap "$waiting" "$asked"; then
  # Another run may have ticked it just now, which asks the same thing.
  body=$(gh api "repos/${repository}/issues/${number}" --jq .body)
  [[ $body == *"$asked"* ]] || {
    echo "::error::The dashboard has no run-again box to tick"
    exit 1
  }
fi
