# Shared bats helpers for the reassess-candidates tests.
# shellcheck disable=SC2034 # SCRIPT and CONFIG are used by the bats files that load this helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO_ROOT/jmeridth-skills/skills/reassess/scripts/reassess-candidates"

# Put the stub gh first on PATH and give the test its own fixture directory.
setup_stub() {
  export GH_STUB_DIR="$BATS_TEST_TMPDIR/gh"
  mkdir -p "$GH_STUB_DIR"
  : >"$GH_STUB_DIR/calls.log"
  echo "me" >"$GH_STUB_DIR/user"
  export PATH="$BATS_TEST_DIRNAME/bin:$PATH"
  # Keep the memo and the snapshot cache out of the real state directory.
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
}

# write_config <yaml-text>: write the text to $BATS_TEST_TMPDIR/config.yaml.
write_config() {
  printf '%s\n' "$1" >"$BATS_TEST_TMPDIR/config.yaml"
  CONFIG="$BATS_TEST_TMPDIR/config.yaml"
}

# fixture <name> <json>: set the stub's answer for gh calls keyed <name>.
fixture() {
  printf '%s\n' "$2" >"$GH_STUB_DIR/$1.json"
}

# search_row <repo> <number> <author> [isDraft] [archived]: one gh search row.
search_row() {
  jq -cn --arg repo "$1" --argjson n "$2" --arg author "$3" \
    --argjson draft "${4:-false}" --argjson archived "${5:-false}" \
    --arg updated "${6:-2026-10-30T00:00:00Z}" '{
      repository: {nameWithOwner: $repo, name: ($repo | split("/")[1]), isArchived: $archived},
      number: $n, title: ("PR " + ($n | tostring)), author: {login: $author},
      isDraft: $draft, updatedAt: $updated
    }'
}

# Event builders for classification tests. Timestamps are plain strings.
# The optional association is GitHub's authorAssociation (MEMBER, OWNER,
# COLLABORATOR, CONTRIBUTOR, NONE); it defaults to NONE.
# c <login> <ts> [assoc] [body]: issue comment.
# rv <login> <ts> <state> [body] [assoc]: review.
# cm <login> <ts>: commit. th <resolved> <login> <ts> [assoc]: review thread, one comment.
c() { jq -cn --arg l "$1" --arg t "$2" --arg a "${3:-NONE}" --arg b "${4:-x}" '{author: {login: $l}, authorAssociation: $a, createdAt: $t, body: $b}'; }
rv() { jq -cn --arg l "$1" --arg t "$2" --arg s "$3" --arg b "${4-looks good}" --arg a "${5:-NONE}" '{author: {login: $l}, authorAssociation: $a, submittedAt: $t, state: $s, body: $b}'; }
cm() { jq -cn --arg l "$1" --arg t "$2" '{committedDate: $t, authors: [{login: $l}]}'; }
th() { jq -cn --argjson r "$1" --arg l "$2" --arg t "$3" --arg a "${4:-NONE}" '{isResolved: $r, comments: {nodes: [{author: {login: $l}, authorAssociation: $a, createdAt: $t}]}}'; }

# view <n> <comments> <reviews> <commits> [head-sha] [files-json]: write
# pr_view__<n>.json. The head SHA defaults to sha<n>; files is an array of paths.
view() {
  jq -cn --argjson c "$2" --argjson r "$3" --argjson m "$4" --arg h "${5:-sha$1}" \
    --argjson f "${6:-[]}" \
    '{comments: $c, reviews: $r, commits: $m, headRefOid: $h, files: [$f[] | {path: .}]}' \
    >"$GH_STUB_DIR/pr_view__$1.json"
}
# awaiting <repo-slug> <head-sha> <run-ids-json>: CI runs waiting for approval.
awaiting() {
  jq -cn --argjson ids "$3" '{workflow_runs: [$ids[] | {id: .}]}' \
    >"$GH_STUB_DIR/api_repos_$1_actions_runs_head_sha_$2_status_action_required.json"
}
threads() {
  jq -cn --argjson n "$2" '{data: {repository: {pullRequest: {reviewThreads: {nodes: $n}}}}}' \
    >"$GH_STUB_DIR/api_graphql__number_$1.json"
}
checks() { fixture "pr_checks__$1" "$2"; }
# bsview <n> <extras-json>: merge keys into pr_view__<n>.json, e.g. mergeable
# or mergeStateStatus, which the stub passes through for babysit queries.
bsview() {
  local f="$GH_STUB_DIR/pr_view__$1.json"
  jq -c --argjson x "$2" '. + $x' "$f" >"$f.tmp"
  mv "$f.tmp" "$f"
}
# base_checks <repo-slug> <base> <check-runs-json> <statuses-json>: the stub's
# answers for the base branch check-runs and status lookups.
base_checks() {
  printf '%s\n' "$3" >"$GH_STUB_DIR/api_repos_$1_commits_$2_check_runs_per_page_100.json"
  printf '%s\n' "$4" >"$GH_STUB_DIR/api_repos_$1_commits_$2_status.json"
}
