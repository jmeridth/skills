# Shared bats helpers for the issue-candidates tests.
# shellcheck disable=SC2034 # SCRIPT is used by the bats files that load this helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO_ROOT/jmeridth-skills/skills/issue-dedupe/scripts/issue-candidates"

setup_stub() {
  export GH_STUB_DIR="$BATS_TEST_TMPDIR/gh"
  mkdir -p "$GH_STUB_DIR"
  : >"$GH_STUB_DIR/calls.log"
  export PATH="$BATS_TEST_DIRNAME/bin:$PATH"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
  export ISSUE_DEDUPE_NOW="2026-12-14T12:00:00Z"
}

# issue <number> <createdAt> [author] [association] [extra-json]: one GraphQL
# issue node. extra-json is merged over the defaults (comments, assignees,
# closedByPullRequestsReferences, timelineItems).
issue() {
  jq -cn --argjson n "$1" --arg t "$2" --arg a "${3:-alice}" --arg as "${4:-NONE}" \
    --argjson x "${5:-{\}}" '{
      number: $n, title: ("Issue " + ($n | tostring)), body: "body", url: ("https://x/" + ($n | tostring)),
      createdAt: $t, authorAssociation: $as, author: {login: $a},
      assignees: {nodes: []}, labels: {nodes: []}, comments: {nodes: []},
      closedByPullRequestsReferences: {nodes: []}, timelineItems: {nodes: []}
    } + $x'
}

# pr_ref <repo> <number> [state]: a PR node as linked or cross-referenced.
pr_ref() {
  jq -cn --arg r "$1" --argjson n "$2" --arg s "${3:-OPEN}" '{
    number: $n, url: ("https://x/pull/" + ($n | tostring)), state: $s, isDraft: false,
    createdAt: "2026-12-01T00:00:00Z", author: {login: "bob"}, repository: {nameWithOwner: $r}
  }'
}

# page <issue-json...>: one GraphQL page holding the given issues.
page() {
  printf '%s\n' "$@" | jq -cs '{data: {repository: {issues: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: .}}}}'
}

# issues_fixture <owner/name> <page-json...>: pages gh --paginate prints for a repo.
issues_fixture() {
  local slug="${1/\//_}"
  shift
  printf '%s\n' "$@" >"$GH_STUB_DIR/issues__$slug.json"
}
