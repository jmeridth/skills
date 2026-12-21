#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helpers

setup() {
  setup_stub
  export REASSESS_NOW="2026-10-31T00:00:00Z"
  fixture search_prs__o_r "[$(search_row o/r 3 carol)]"
  view 3 "[]" "[]" "[$(cm carol 2026-10-28T00:00:00Z)]"
  threads 3 "[]"
}

run_repo() {
  run --separate-stderr "$SCRIPT" "$1"
}

# ic <login> <ts> <body> [assoc]: one issue comment node.
ic() { jq -cn --arg l "$1" --arg t "$2" --arg b "$3" --arg a "${4:-NONE}" '{author: {login: $l}, authorAssociation: $a, createdAt: $t, body: $b}'; }

# linked_issue <author> <assoc> <body> <comments-json> [pr-created]: make PR 3
# close issue 7 with the given author, body and comments.
linked_issue() {
  bsview 3 "$(jq -cn --arg a "$1" --arg as "$2" --arg b "$3" --argjson c "$4" --arg o "${5:-2026-10-20T00:00:00Z}" '{
    createdAt: $o,
    closingIssuesReferences: {nodes: [{number: 7, createdAt: "2026-10-01T00:00:00Z",
      authorAssociation: $as, body: $b, author: {login: $a}, comments: {nodes: $c}}]}}')"
}

row() { jq -c ".prs[0] | $1" <<<"$output"; }

@test "an issue author who offered and got no reply holds another author's PR" {
  linked_issue alice NONE "Happy to open a PR for this." "[]"
  run_repo o/r
  [ "$status" -eq 0 ]
  [ "$(row '[.bucket, .action, .auto, .offer_holds[0].state]')" = '["C","hold",false,"ask"]' ]
  [[ "$(row '.reasons | join(" | ")')" == *"issue #7 author alice offered to fix it: ask them first"* ]]
}

@test "an ask after the PR opened holds for 3 days, then releases" {
  linked_issue alice NONE "Happy to open a PR" "[$(ic me 2026-10-29T00:00:00Z 'Still want it?' MEMBER)]"
  run_repo o/r
  [ "$(row '[.action, .offer_holds[0].state]')" = '["hold","asked"]' ]
  REASSESS_NOW="2026-11-02T00:00:00Z" run_repo o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
}

@test "a go-ahead before the PR opened holds for 7 days" {
  linked_issue alice NONE "Happy to open a PR" "[$(ic me 2026-10-26T00:00:00Z 'Go ahead' MEMBER)]" 2026-10-27T00:00:00Z
  REASSESS_NOW="2026-11-01T00:00:00Z" run_repo o/r
  [ "$(row '[.action, .offer_holds[0].state]')" = '["hold","go_ahead"]' ]
  REASSESS_NOW="2026-11-03T00:00:00Z" run_repo o/r
  [ "$(row '.action')" = '"review"' ]
}

@test "an answer from the issue author holds until the operator decides" {
  linked_issue alice NONE "Happy to open a PR" \
    "[$(ic me 2026-10-21T00:00:00Z 'Still want it?' MEMBER), $(ic alice 2026-10-22T00:00:00Z 'yes please')]"
  run_repo o/r
  [ "$(row '[.action, .offer_holds[0].state]')" = '["hold","answered"]' ]
}

@test "an offer in the issue author's comment counts" {
  linked_issue alice NONE "body" "[$(ic alice 2026-10-02T00:00:00Z "I'd like to work on this")]"
  run_repo o/r
  [ "$(row '.offer_holds[0] | [.state, .offer_at]')" = '["ask","2026-10-02T00:00:00Z"]' ]
}

@test "no hold when the PR author wrote the issue, a maintainer wrote it, or nobody offered" {
  linked_issue carol NONE "Happy to open a PR" "[]"
  run_repo o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
  linked_issue alice MEMBER "Happy to open a PR" "[]"
  run_repo o/r
  [ "$(row '.action')" = '"review"' ]
  linked_issue alice NONE "Steps to reproduce" "[$(ic dave 2026-10-02T00:00:00Z "I'd like to work on this")]"
  run_repo o/r
  [ "$(row '.action')" = '"review"' ]
}

@test "the hold applies only to bucket C" {
  linked_issue alice NONE "Happy to open a PR" "[]"
  view 3 "[$(c me 2026-10-25T00:00:00Z)]" "[]" "[$(cm carol 2026-10-28T00:00:00Z)]"
  linked_issue alice NONE "Happy to open a PR" "[]"
  run_repo o/r
  [ "$(row '[.bucket, .action, .offer_holds]')" = '["B","review",[]]' ]
}

@test "CLAIM_RE matches the issue-dedupe script" {
  a=$(grep -E '^CLAIM_RE=' "$SCRIPT")
  b=$(grep -E '^CLAIM_RE=' "$REPO_ROOT/jmeridth-skills/skills/issue-dedupe/scripts/issue-candidates")
  [ -n "$a" ]
  [ "$a" = "$b" ]
}

@test "a hold recorded at its state is acted; a new state is not" {
  linked_issue alice NONE "Happy to open a PR" "[]"
  run --separate-stderr "$SCRIPT" --record o/r#3 hold:ask sha3
  [ "$status" -eq 0 ]
  run_repo o/r
  [ "$(row '[.action, .acted]')" = '["hold",true]' ]
  linked_issue alice NONE "Happy to open a PR" \
    "[$(ic me 2026-10-21T00:00:00Z 'Still want it?' MEMBER), $(ic alice 2026-10-22T00:00:00Z 'yes')]"
  run --separate-stderr "$SCRIPT" --no-cache o/r
  [ "$(row '[.offer_holds[0].state, .acted]')" = '["answered",false]' ]
}

@test "--record rejects an unknown hold state" {
  run --separate-stderr "$SCRIPT" --record o/r#3 hold:maybe sha3
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"hold:<ask|asked|go_ahead|answered>"* ]]
}
