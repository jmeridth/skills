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

# run_fresh: run_repo without the snapshot cache, after a fixture changes.
run_fresh() {
  run --separate-stderr "$SCRIPT" --no-cache "$1"
}

# ic <login> <ts> <body> [assoc]: one issue comment node.
ic() { jq -cn --arg l "$1" --arg t "$2" --arg b "$3" --arg a "${4:-NONE}" '{author: {login: $l}, authorAssociation: $a, createdAt: $t, body: $b}'; }

# linked_issue <author> <assoc> <body> <comments-json> [pr-created] [assignees-json] [assigned-json]:
# make PR 3 close issue 7 with the given author, body, comments and assignees.
# assigned-json lists the issue's assignment events as [{login, at}].
linked_issue() {
  bsview 3 "$(jq -cn --arg a "$1" --arg as "$2" --arg b "$3" --argjson c "$4" --arg o "${5:-2026-10-20T00:00:00Z}" \
    --argjson asg "${6:-[]}" --argjson ev "${7:-[]}" '{
    createdAt: $o,
    closingIssuesReferences: {nodes: [{number: 7, createdAt: "2026-10-01T00:00:00Z",
      authorAssociation: $as, body: $b, author: {login: $a}, comments: {nodes: $c},
      assignees: {nodes: [$asg[] | {login: .}]},
      timelineItems: {nodes: [$ev[] | {createdAt: .at, assignee: {login: .login}}]}}]}}')"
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
  linked_issue alice NONE "Steps to reproduce" "[]"
  run_repo o/r
  [ "$(row '.action')" = '"review"' ]
}

@test "another person's request made before the PR opened holds it" {
  linked_issue alice NONE "Steps to reproduce" "[$(ic dave 2026-10-02T00:00:00Z "I'd like to work on this")]"
  run_repo o/r
  [ "$(row '[.action, .auto, (.offer_holds[0] | [.kind, .by, .state])]')" = '["hold",false,["request","dave","ask"]]' ]
  [[ "$(row '.reasons | join(" | ")')" == *"issue #7: dave asked to take it: ask them first"* ]]
}

@test "a request holds with the same windows as an offer" {
  linked_issue alice NONE "Steps to reproduce" \
    "[$(ic dave 2026-10-02T00:00:00Z 'Can I take this?'), $(ic me 2026-10-03T00:00:00Z 'Go ahead' MEMBER)]"
  REASSESS_NOW="2026-10-09T00:00:00Z" run_repo o/r
  [ "$(row '[.action, .offer_holds[0].state]')" = '["hold","go_ahead"]' ]
  run_fresh o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
}

@test "only the earliest request holds, and none when it is the PR author's" {
  linked_issue alice NONE "Steps to reproduce" \
    "[$(ic dave 2026-10-02T00:00:00Z 'Can I take this?'), $(ic erin 2026-10-03T00:00:00Z 'Assign me')]"
  run_repo o/r
  [ "$(row '[.offer_holds[] | .by]')" = '["dave"]' ]
  linked_issue alice NONE "Steps to reproduce" \
    "[$(ic carol 2026-10-02T00:00:00Z 'Can I take this?'), $(ic erin 2026-10-03T00:00:00Z 'Assign me')]"
  run_fresh o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
}

@test "no hold for a maintainer's request, an issue assigned to the PR author, or a request after the PR opened" {
  linked_issue alice NONE "Steps to reproduce" "[$(ic dave 2026-10-02T00:00:00Z "I'll take this" MEMBER)]"
  run_repo o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
  linked_issue alice NONE "Happy to open a PR" "[$(ic dave 2026-10-02T00:00:00Z 'Can I take this?')]" \
    2026-10-20T00:00:00Z '["carol"]' '[{"login": "carol", "at": "2026-10-10T00:00:00Z"}]'
  run_fresh o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
  linked_issue alice NONE "Steps to reproduce" "[$(ic dave 2026-10-25T00:00:00Z 'Can I take this?')]"
  run_fresh o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
}

@test "an assignee holds another author's PR for 7 days from the assignment" {
  linked_issue alice NONE "Happy to open a PR" "[$(ic dave 2026-10-02T00:00:00Z 'Can I take this?')]" \
    2026-10-20T00:00:00Z '["erin"]' \
    '[{"login": "erin", "at": "2026-10-05T00:00:00Z"}, {"login": "erin", "at": "2026-10-26T00:00:00Z"}]'
  run_repo o/r
  [ "$(row '[.action, .auto, [.offer_holds[] | [.kind, .by, .offer_at, .state]]]')" = '["hold",false,[["assignee","erin","2026-10-26T00:00:00Z","go_ahead"]]]' ]
  [[ "$(row '.reasons | join(" | ")')" == *"issue #7 is assigned to erin since 2026-10-26: theirs for 7 days"* ]]
  REASSESS_NOW="2026-11-03T00:00:00Z" run_fresh o/r
  [ "$(row '[.action, .offer_holds]')" = '["review",[]]' ]
}

@test "an assignee holds a PR on an issue the PR author wrote" {
  linked_issue carol NONE "Steps to reproduce" "[]" 2026-10-20T00:00:00Z '["erin"]' \
    '[{"login": "erin", "at": "2026-10-28T00:00:00Z"}]'
  run_repo o/r
  [ "$(row '[.action, (.offer_holds[0] | [.kind, .by])]')" = '["hold",["assignee","erin"]]' ]
}

@test "an assignment with no event in the timeline asks the operator" {
  linked_issue alice NONE "Steps to reproduce" "[]" 2026-10-20T00:00:00Z '["erin"]'
  run_repo o/r
  [ "$(row '[.action, (.offer_holds[0] | [.kind, .by, .offer_at, .state])]')" = '["hold",["assignee","erin",null,"ask"]]' ]
  [[ "$(row '.reasons | join(" | ")')" == *"issue #7 is assigned to erin: ask them first"* ]]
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
