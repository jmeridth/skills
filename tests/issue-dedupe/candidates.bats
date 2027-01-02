#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helpers

setup() {
  setup_stub
}

run_script() {
  run --separate-stderr "$SCRIPT" "$@"
}

@test "--help prints usage" {
  run_script --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"issue-candidates [--state PATH]"* ]]
}

@test "rejects a malformed repo" {
  run_script not-a-repo
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"expected OWNER/REPO"* ]]
}

@test "exits 4 when gh is not authenticated" {
  GH_STUB_UNAUTH=1 run_script o/r
  [ "$status" -eq 4 ]
  [[ "$stderr" == *"gh auth login"* ]]
}

@test "exits 3 on a rate limit" {
  GH_STUB_FAIL_MSG="HTTP 403: API rate limit exceeded" run_script o/r
  [ "$status" -eq 3 ]
  [[ "$stderr" == *"rate limited"* ]]
}

@test "exits 1 on another gh failure and shows its stderr" {
  GH_STUB_FAIL_MSG="HTTP 502: bad gateway" run_script o/r
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"bad gateway"* ]]
}

@test "lists open issues oldest first and merges paginated pages" {
  issues_fixture o/r "$(page "$(issue 9 2026-12-10T00:00:00Z)")" "$(page "$(issue 3 2026-12-01T00:00:00Z)")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[].number]' <<<"$output")" = '[3,9]' ]
  [ "$(jq -r '.now' <<<"$output")" = "2026-12-14T12:00:00Z" ]
}

@test "first sweep reports every issue as new" {
  issues_fixture o/r "$(page "$(issue 3 2026-12-01T00:00:00Z)" "$(issue 9 2026-12-10T00:00:00Z)")"
  run_script o/r
  [ "$(jq -c '.last_swept' <<<"$output")" = 'null' ]
  [ "$(jq -c '.new' <<<"$output")" = '[3,9]' ]
}

@test "a later sweep reports only issues created after the last one" {
  issues_fixture o/r "$(page "$(issue 3 2026-12-01T00:00:00Z)" "$(issue 9 2026-12-10T00:00:00Z)")"
  run_script --mark-swept o/r 2026-12-05T00:00:00Z
  [ "$status" -eq 0 ]
  run_script o/r
  [ "$(jq -r '.last_swept' <<<"$output")" = "2026-12-05T00:00:00Z" ]
  [ "$(jq -c '.new' <<<"$output")" = '[9]' ]
}

@test "--mark-swept keeps other repos and needs no gh" {
  run_script --mark-swept o/a 2026-12-05T00:00:00Z
  run_script --mark-swept o/b 2026-12-06T00:00:00Z
  [ "$status" -eq 0 ]
  state="$XDG_STATE_HOME/jmeridth-skills/issue-dedupe.json"
  [ "$(jq -c '[.["o/a"].last_swept, .["o/b"].last_swept]' "$state")" = '["2026-12-05T00:00:00Z","2026-12-06T00:00:00Z"]' ]
  [ ! -s "$GH_STUB_DIR/calls.log" ]
}

@test "--mark-swept rejects a timestamp that is not UTC" {
  run_script --mark-swept o/r 2026-12-05
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"UTC timestamp"* ]]
}

@test "--state overrides the memo path" {
  run_script --state "$BATS_TEST_TMPDIR/memo.json" --mark-swept o/r 2026-12-05T00:00:00Z
  [ "$(jq -r '.["o/r"].last_swept' "$BATS_TEST_TMPDIR/memo.json")" = "2026-12-05T00:00:00Z" ]
}

@test "a corrupt memo counts as no prior sweep" {
  mkdir -p "$XDG_STATE_HOME/jmeridth-skills"
  echo 'not json' >"$XDG_STATE_HOME/jmeridth-skills/issue-dedupe.json"
  issues_fixture o/r "$(page "$(issue 3 2026-12-01T00:00:00Z)")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '.new' <<<"$output")" = '[3]' ]
}

@test "flags maintainer-authored issues" {
  issues_fixture o/r "$(page "$(issue 1 2026-12-01T00:00:00Z eddie MEMBER)" "$(issue 2 2026-12-02T00:00:00Z carol CONTRIBUTOR)")"
  run_script o/r
  [ "$(jq -c '[.issues[].maintainer]' <<<"$output")" = '[true,false]' ]
}

@test "reports linked PRs and only other open PRs as mentioned" {
  extra=$(jq -cn --argjson l "$(pr_ref o/r 20)" --argjson m "$(pr_ref o/r 21)" \
    --argjson closed "$(pr_ref o/r 22 CLOSED)" '{
      closedByPullRequestsReferences: {nodes: [$l]},
      timelineItems: {nodes: [{source: $l}, {source: $m}, {source: $m}, {source: $closed}, {source: {}}]}
    }')
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[0].linked_prs[] | [.repo, .number]]' <<<"$output")" = '[["o/r",20]]' ]
  [ "$(jq -c '[.issues[0].mentioned_prs[] | [.repo, .number]]' <<<"$output")" = '[["o/r",21]]' ]
}

@test "reports assignees and claiming comments as claims" {
  extra=$(jq -cn '{
    assignees: {nodes: [{login: "dana"}]},
    comments: {nodes: [
      {author: {login: "erin"}, createdAt: "2026-12-03T00:00:00Z", body: "Hi, I would like to work on this!"},
      {author: {login: "fay"}, createdAt: "2026-12-04T00:00:00Z", body: "Same bug here."},
      {author: {login: "gus"}, createdAt: "2026-12-05T00:00:00Z", body: "Can I take this one?"}
    ]}
  }')
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
  run_script o/r
  [ "$(jq -c '[.issues[0].claims[] | [.login, .via, .at]]' <<<"$output")" = '[["dana","assignee",null],["erin","comment","2026-12-03T00:00:00Z"],["gus","comment","2026-12-05T00:00:00Z"]]' ]
}

@test "keeps the head and tail of long bodies and survives a deleted author" {
  long="$(printf 'x%.0s' {1..2500})$(printf 'y%.0s' {1..1500})"
  extra=$(jq -cn --arg b "$long" '{body: $b, author: null}')
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq '.issues[0].body | length' <<<"$output")" -eq 3007 ]
  [ "$(jq -r '.issues[0].body | startswith("xx") and endswith("yy") and contains("\n[...]\n")' <<<"$output")" = "true" ]
  [ "$(jq -r '.issues[0].author' <<<"$output")" = "ghost" ]
}

@test "keeps a body of up to 3000 characters whole" {
  body=$(printf 'x%.0s' {1..2500})
  extra=$(jq -cn --arg b "$body" '{body: $b}')
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
  run_script o/r
  [ "$(jq '.issues[0].body | length' <<<"$output")" -eq 2500 ]
}

@test "reports an offer in the issue body as the author's claim, even past the kept text" {
  body="$(printf 'x%.0s' {1..2500})$(printf 'y%.0s' {1..1500}) Happy to open a PR with the fix."
  extra=$(jq -cn --arg b "$body" '{body: $b}')
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.issues[0].claims[] | [.login, .via, .at]]' <<<"$output")" = '[["alice","body","2026-12-01T00:00:00Z"]]' ]
  [ "$(jq -r '.issues[0].claims[0].text | contains("Happy to open a PR")' <<<"$output")" = "true" ]
}

@test "matches the common ways people offer a fix" {
  for phrase in "I'll open a PR" "I would be happy to submit a fix" "If this looks good, I can send it" \
    "I can open a PR for this" "I'd like to fix this" "Willing to work on it"; do
    extra=$(jq -cn --arg b "Bug details. $phrase" '{body: $b}')
    issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
    run_script o/r
    [ "$(jq -r '.issues[0].claims[0].via // "none"' <<<"$output")" = "body" ] || {
      echo "missed: $phrase"
      false
    }
  done
}

@test "a body with no offer adds no claim" {
  extra=$(jq -cn '{body: "Steps to reproduce: run pvtr. Expected exit 0."}')
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE "$extra")")"
  run_script o/r
  [ "$(jq '.issues[0].claims | length' <<<"$output")" -eq 0 ]
}

@test "--also adds another repo's open issues for cross-repo checks" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z)")"
  issues_fixture o/sdk "$(page "$(issue 357 2026-11-11T00:00:00Z)")"
  run_script --also o/sdk o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.related[] | {repo, numbers: [.issues[].number]}]' <<<"$output")" = '[{"repo":"o/sdk","numbers":[357]}]' ]
  [ "$(jq -c '.related[0].issues[0] | keys' <<<"$output")" = '["author","createdAt","number","title","url"]' ]
}

@test "--also rejects a malformed repo" {
  run_script --also nope o/r
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"--also expects OWNER/REPO"* ]]
}

# ic <login> <createdAt> <body> [association]: one issue comment node.
ic() { jq -cn --arg l "$1" --arg t "$2" --arg b "$3" --arg a "${4:-NONE}" '{author: {login: $l}, authorAssociation: $a, createdAt: $t, body: $b}'; }

@test "an author offer with no maintainer reply is a waiting offer" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE '{"body": "Happy to open a PR for this."}')")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '.issues[0].offer | [.by, .at, .status, .maintainer_reply_at]' <<<"$output")" = '["alice","2026-12-01T00:00:00Z","waiting",null]' ]
  [ "$(jq -c '[.offers[].number]' <<<"$output")" = '[5]' ]
  [ "$(jq -c '.offers_new' <<<"$output")" = '[5]' ]
}

@test "an offer in the author's own comment counts, another person's does not" {
  issues_fixture o/r "$(page \
    "$(issue 5 2026-12-01T00:00:00Z alice NONE "{\"comments\": {\"nodes\": [$(ic alice 2026-12-02T00:00:00Z "I'd like to work on this")]}}")" \
    "$(issue 6 2026-12-01T00:00:00Z alice NONE "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z "I'd like to work on this")]}}")")"
  run_script o/r
  [ "$(jq -c '[.issues[] | .offer | [.kind, .by, .at]]' <<<"$output")" = '[["author","alice","2026-12-02T00:00:00Z"],["request","carol","2026-12-02T00:00:00Z"]]' ]
}

@test "another author's open PR makes the offer taken" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"body\": \"I can open a PR\", \"closedByPullRequestsReferences\": {\"nodes\": [$(pr_ref o/r 9)]}}")")"
  run_script o/r
  [ "$(jq -c '.offers[0] | [.status, .other_prs]' <<<"$output")" = '["taken",[{"repo":"o/r","number":9,"author":"bob"}]]' ]
}

@test "no offer when the issue author has a PR open" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z bob NONE \
    "{\"body\": \"I can open a PR\", \"closedByPullRequestsReferences\": {\"nodes\": [$(pr_ref o/r 9)]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
  [ "$(jq -c '.offers' <<<"$output")" = '[]' ]
}

@test "no offer from a maintainer author" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice MEMBER '{"body": "Happy to open a PR"}')")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
}

@test "a maintainer reply moves the offer to replied, then lapsed after 7 days" {
  issues_fixture o/r "$(page \
    "$(issue 5 2026-12-01T00:00:00Z alice NONE "{\"body\": \"Happy to open a PR\", \"comments\": {\"nodes\": [$(ic me 2026-12-10T00:00:00Z 'Go ahead' MEMBER)]}}")" \
    "$(issue 6 2026-12-01T00:00:00Z alice NONE "{\"body\": \"Happy to open a PR\", \"comments\": {\"nodes\": [$(ic me 2026-12-02T00:00:00Z 'Go ahead' MEMBER)]}}")")"
  run_script o/r
  [ "$(jq -c '[.issues[].offer | [.status, .maintainer_reply_at]]' <<<"$output")" = '[["replied","2026-12-10T00:00:00Z"],["lapsed","2026-12-02T00:00:00Z"]]' ]
  [ "$(jq -c '.offers' <<<"$output")" = '[]' ]
}

@test "a maintainer comment before the offer is not a reply" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"comments\": {\"nodes\": [$(ic me 2026-12-02T00:00:00Z 'Thanks' MEMBER), $(ic alice 2026-12-03T00:00:00Z 'Happy to open a PR')]}}")")"
  run_script o/r
  [ "$(jq -r '.issues[0].offer.status' <<<"$output")" = "waiting" ]
}

@test "a non-author request with no maintainer reply is a waiting request" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '.issues[0].offer | [.kind, .by, .at, .status, .queued]' <<<"$output")" = '["request","carol","2026-12-02T00:00:00Z","waiting",[]]' ]
  [ "$(jq -c '[.offers[] | [.number, .kind]]' <<<"$output")" = '[[5,"request"]]' ]
  [ "$(jq -c '.offers_new' <<<"$output")" = '[5]' ]
}

@test "a request lapses 7 days after a maintainer reply with no PR from the requester" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?'), $(ic me 2026-12-03T00:00:00Z 'Sure' MEMBER)]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer | [.kind, .by, .status, .maintainer_reply_at]' <<<"$output")" = '["request","carol","lapsed","2026-12-03T00:00:00Z"]' ]
  [ "$(jq -c '.offers' <<<"$output")" = '[]' ]
}

@test "the earliest request wins and later ones queue behind it" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?'), $(ic dave 2026-12-03T00:00:00Z 'Assign me please'), $(ic carol 2026-12-04T00:00:00Z "I'd like to work on this")]}}")")"
  run_script o/r
  [ "$(jq -c '.offers[0] | [.by, .at, .status, [.queued[] | [.by, .status]]]' <<<"$output")" = '["carol","2026-12-02T00:00:00Z","waiting",[["dave","waiting"]]]' ]
}

@test "the next request becomes primary once the first one lapses" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?'), $(ic me 2026-12-03T00:00:00Z 'Sure' MEMBER), $(ic dave 2026-12-05T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.offers[0] | [.by, .status, .queued]' <<<"$output")" = '["dave","waiting",[]]' ]
}

@test "an issue author's offer comes before a later request" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"body\": \"Happy to open a PR\", \"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.offers[0] | [.kind, .by, [.queued[] | [.kind, .by]]]' <<<"$output")" = '["author","alice",[["request","carol"]]]' ]
}

@test "a maintainer's request is not tracked" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"comments\": {\"nodes\": [$(ic me 2026-12-02T00:00:00Z "I'll take this" MEMBER)]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
  [ "$(jq -c '[.issues[0].claims[] | [.login, .via]]' <<<"$output")" = '[["me","comment"]]' ]
  [ "$(jq -c '.offers' <<<"$output")" = '[]' ]
}

@test "requests on an assigned issue are not tracked" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"assignees\": {\"nodes\": [{\"login\": \"erin\"}]}, \"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
  [ "$(jq -c '.offers' <<<"$output")" = '[]' ]
}

@test "an assigned issue tracks no claim, not even the issue author's offer" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
    "{\"body\": \"Happy to open a PR\", \"assignees\": {\"nodes\": [{\"login\": \"erin\"}]}, \"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
  [ "$(jq -c '[.offers, .offers_new]' <<<"$output")" = '[[],[]]' ]
  [ "$(jq -c '[.issues[0].claims[] | [.login, .via]]' <<<"$output")" = '[["erin","assignee"],["alice","body"],["carol","comment"]]' ]
}

@test "a request made after another author's PR opened is not tracked" {
  issues_fixture o/r "$(page "$(issue 5 2026-11-20T00:00:00Z alice NONE \
    "{\"closedByPullRequestsReferences\": {\"nodes\": [$(pr_ref o/r 9)]}, \"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
}

@test "another author's PR makes an earlier request taken" {
  issues_fixture o/r "$(page "$(issue 5 2026-11-20T00:00:00Z alice NONE \
    "{\"closedByPullRequestsReferences\": {\"nodes\": [$(pr_ref o/r 9)]}, \"comments\": {\"nodes\": [$(ic carol 2026-11-25T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.offers[0] | [.kind, .by, .status, [.other_prs[].number]]' <<<"$output")" = '["request","carol","taken",[9]]' ]
}

@test "no request is tracked when the requester's own PR is open" {
  issues_fixture o/r "$(page "$(issue 5 2026-11-20T00:00:00Z alice NONE \
    "{\"closedByPullRequestsReferences\": {\"nodes\": [$(pr_ref o/r 9)]}, \"comments\": {\"nodes\": [$(ic bob 2026-11-25T00:00:00Z 'Can I take this?')]}}")")"
  run_script o/r
  [ "$(jq -c '.issues[0].offer' <<<"$output")" = 'null' ]
}

@test "--mark-offers hides reported offers from offers_new and accumulates" {
  issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE '{"body": "Happy to open a PR"}')" \
    "$(issue 6 2026-12-01T00:00:00Z alice NONE '{"body": "Happy to open a PR"}')")"
  run_script --mark-offers o/r 5
  [ "$status" -eq 0 ]
  run_script --mark-offers o/r 5,7
  run_script o/r
  [ "$(jq -c '[[.offers[].number], .offers_new]' <<<"$output")" = '[[5,6],[6]]' ]
  [ "$(jq -c '.["o/r"].offers_seen' "$XDG_STATE_HOME/jmeridth-skills/issue-dedupe.json")" = '[{"number":5,"by":"alice"},{"number":7,"by":null}]' ]
}

# lapse_fixture: issue 5 where carol asked first. With "lapsed", a maintainer
# replied to carol more than 7 days ago and dave asked after that.
lapse_fixture() {
  if [ "${1:-}" = lapsed ]; then
    issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
      "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?'), $(ic me 2026-12-03T00:00:00Z 'Sure' MEMBER), $(ic dave 2026-12-05T00:00:00Z 'Can I take this?')]}}")")"
  else
    issues_fixture o/r "$(page "$(issue 5 2026-12-01T00:00:00Z alice NONE \
      "{\"comments\": {\"nodes\": [$(ic carol 2026-12-02T00:00:00Z 'Can I take this?')]}}")")"
  fi
}

@test "the next requester pings once the first claim lapses" {
  lapse_fixture
  run_script --mark-offers o/r 5
  [ "$status" -eq 0 ]
  run_script o/r
  [ "$(jq -c '.offers_new' <<<"$output")" = '[]' ]
  lapse_fixture lapsed
  run_script o/r
  [ "$(jq -c '[.offers[0].by, .offers_new]' <<<"$output")" = '["dave",[5]]' ]
}

@test "an old memo of bare numbers migrates quietly to the current claimant" {
  state="$XDG_STATE_HOME/jmeridth-skills/issue-dedupe.json"
  mkdir -p "$(dirname "$state")"
  echo '{"o/r": {"last_swept": "2026-12-01T00:00:00Z", "offers_seen": [5, 9]}}' >"$state"
  lapse_fixture
  run_script o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '.offers_new' <<<"$output")" = '[]' ]
  [ "$(jq -c '.["o/r"] | [.last_swept, .offers_seen]' "$state")" = '["2026-12-01T00:00:00Z",[{"number":5,"by":"carol"},{"number":9,"by":null}]]' ]
  lapse_fixture lapsed
  run_script o/r
  [ "$(jq -c '.offers_new' <<<"$output")" = '[5]' ]
}

@test "--mark-offers rejects a malformed list" {
  run_script --mark-offers o/r 5,x
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"issue numbers"* ]]
}
