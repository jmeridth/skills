#!/usr/bin/env bats

bats_require_minimum_version 1.5.0
load helpers

setup() {
  setup_stub
  export REASSESS_NOW="2026-10-31T00:00:00Z"
  STATE="$BATS_TEST_TMPDIR/state/acted.json"
}

rows=()
pr() {
  rows+=("$(search_row o/r "$1" "$2" "${3:-false}" false "${4:-2026-10-30T00:00:00Z}")")
}
publish() {
  fixture search_prs__o_r "[$(
    IFS=,
    echo "${rows[*]}"
  )]"
}

run_bs() {
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" "$@" o/r
}

@test "babysit queries only the author role, open and closed" {
  run --separate-stderr "$SCRIPT" --babysit --dump-queries o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.[].role] | unique | join(",")' <<<"$output")" = "author" ]
  [ "$(jq '[.[] | select(.state == "closed")] | length' <<<"$output")" -eq 1 ]
  [ "$(jq '[.[] | select(.role == "open")] | length' <<<"$output")" -eq 0 ]
}

@test "babysit reads checks and merge facts for my PRs in the batch" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_bs
  [ "$status" -eq 0 ]
  grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  # shellcheck disable=SC2016 # literal GraphQL variable
  grep -q 'pullRequestNumber: \$n0' "$GH_STUB_DIR/calls.log"
}

@test "normal mode does not read merge facts" {
  pr 1 me
  publish
  view 1 "[$(c bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run --separate-stderr "$SCRIPT" --state "$STATE" o/r
  [ "$status" -eq 0 ]
  grep -q 'reassessBatch' "$GH_STUB_DIR/calls.log"
  grep -q 'databaseId' "$GH_STUB_DIR/calls.log"
  run ! grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
}

@test "babysit prints the babysit envelope with a row per PR of mine" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r .mode <<<"$output")" = "babysit" ]
  [ "$(jq -c '[.prs[] | {number, status}]' <<<"$output")" = '[{"number":1,"status":"ready"}]' ]
}

@test "babysit facts carry merge fields and comment ids for my PRs" {
  pr 1 me
  publish
  view 1 "[$(jq -cn '{author: {login: "bob"}, createdAt: "2026-10-25T00:00:00Z", databaseId: 7, url: "u"}')]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  bsview 1 '{"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","reviewDecision":"APPROVED","baseRefName":"main","headRefName":"feat","headRepository":{"nameWithOwner":"me/r"}}'
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  f=$(jq -c '.prs["o/r#1"].facts' "$cache")
  [ "$(jq -r '[.bs, .mergeable, .merge_state, .review_decision, .base_ref, .head_ref, .head_repo] | join(",")' <<<"$f")" = "true,MERGEABLE,BLOCKED,APPROVED,main,feat,me/r" ]
  [ "$(jq -r '.comments[0].databaseId' <<<"$f")" = "7" ]
}

@test "normal mode facts leave merge fields null" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$(jq -c '.prs["o/r#1"].facts | [.bs, .mergeable, .head_repo]' "$cache")" = '[false,null,null]' ]
}

@test "babysit rereads a PR that a normal run cached without merge facts" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  run ! grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(grep -c 'reassessBatch' "$GH_STUB_DIR/calls.log")" -eq 2 ]
  grep -q 'mergeStateStatus' "$GH_STUB_DIR/calls.log"
  [ "$(jq -r '.prs["o/r#1"].facts.bs' "$cache")" = "true" ]
}

# perm <login> <value>: the stub's answer for the permission lookup. The stub
# does not apply --jq, so the fixture holds the value gh would print.
perm() {
  printf '%s\n' "$2" >"$GH_STUB_DIR/api_repos_o_r_collaborators_$1_permission.json"
}
# perm_fail <login> [message]: make the permission lookup fail.
perm_fail() {
  printf '%s' "${2:-}" >"$GH_STUB_DIR/api_repos_o_r_collaborators_$1_permission___permission.fail"
}
cmt() { jq -cn --arg l "$1" --arg t "$2" '{author: {login: $l}, createdAt: $t, databaseId: 1, url: "u"}'; }
perm_lines() { grep -c "collaborators/$1/permission" "$GH_STUB_DIR/calls.log" || true; }

@test "permissions are looked up once per author and cached for a day" {
  pr 1 me
  pr 2 me
  publish
  view 1 "[$(cmt bob 2026-10-25T00:00:00Z),$(cmt bob 2026-10-26T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  view 2 "[$(cmt bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  perm bob write
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(perm_lines bob)" -eq 1 ]
  [ "$(jq -r '.perms["o/r/bob"].permission' "$cache")" = "write" ]
  REASSESS_NOW="2026-10-31T23:00:00Z" run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(perm_lines bob)" -eq 1 ]
  REASSESS_NOW="2026-11-01T01:00:00Z" run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(perm_lines bob)" -eq 2 ]
}

@test "reviews and thread replies count as authors to look up" {
  pr 1 me
  publish
  view 1 "[]" "[$(rv carol 2026-10-25T00:00:00Z CHANGES_REQUESTED nit)]" "[$(cm me 2026-10-20T00:00:00Z)]"
  threads 1 "[$(th false dave 2026-10-25T00:00:00Z)]"
  perm carol write
  perm dave read
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '.perms["o/r/carol"].permission' "$cache")" = "write" ]
  [ "$(jq -r '.perms["o/r/dave"].permission' "$cache")" = "read" ]
}

@test "bots and my own login are never looked up" {
  pr 1 me
  publish
  view 1 "[$(cmt 'dependabot[bot]' 2026-10-25T00:00:00Z),$(cmt me 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache o/r
  [ "$status" -eq 0 ]
  run ! grep -q 'collaborators/me/permission' "$GH_STUB_DIR/calls.log"
  run ! grep -q 'collaborators/dependabot' "$GH_STUB_DIR/calls.log"
}

@test "a failed lookup records none" {
  pr 1 me
  publish
  view 1 "[$(cmt bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  perm_fail bob
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '.perms["o/r/bob"].permission' "$cache")" = "none" ]
}

@test "a ghost author is looked up and treated as none without failing the run" {
  pr 1 me
  publish
  view 1 "[$(jq -cn '{author: null, createdAt: "2026-10-25T00:00:00Z", databaseId: 1, url: "u"}')]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  perm_fail ghost
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  grep -q 'collaborators/ghost/permission' "$GH_STUB_DIR/calls.log"
  [ "$(jq -r '.perms["o/r/ghost"].permission' "$cache")" = "none" ]
}

@test "a rate-limited permission lookup exits 3 with empty stdout" {
  pr 1 me
  publish
  view 1 "[$(cmt bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  perm_fail bob "HTTP 403: API rate limit exceeded"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache o/r
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "normal mode never looks up permissions" {
  pr 1 me
  publish
  view 1 "[$(cmt bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run --separate-stderr "$SCRIPT" --state "$STATE" --no-cache o/r
  [ "$status" -eq 0 ]
  run ! grep -q 'collaborators' "$GH_STUB_DIR/calls.log"
}

@test "a normal run keeps the cached permissions" {
  pr 1 me
  publish
  view 1 "[$(cmt bob 2026-10-25T00:00:00Z)]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  perm bob write
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(jq -r '.perms["o/r/bob"].permission' "$cache")" = "write" ]
}

@test "a cache without perms loads as empty perms" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  jq -c 'del(.perms)' "$cache" >"$cache.tmp"
  mv "$cache.tmp" "$cache"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(jq -c '.perms' "$cache")" = "{}" ]
}

# trusted_jq: the script's TRUSTED_JQ def, pulled out of the source.
trusted_jq() { sed -n "/^TRUSTED_JQ='/,/^'\$/p" "$SCRIPT" | sed "1s/^TRUSTED_JQ='//;\$d"; }
# is_trusted <who> <repo>: print true or false for the perms in $PERMS.
is_trusted() {
  jq -nr --argjson p "$PERMS" --arg who "$1" --arg repo "$2" \
    "$(trusted_jq) {who: \$who} | trusted(\$p; \$repo)"
}

@test "trusted helper accepts push permissions and bots only" {
  PERMS='{"o/r/w":{"permission":"write"},"o/r/m":{"permission":"maintain"},"o/r/a":{"permission":"admin"},"o/r/rd":{"permission":"read"},"o/r/n":{"permission":"none"}}'
  [ "$(is_trusted w o/r)" = true ]
  [ "$(is_trusted m o/r)" = true ]
  [ "$(is_trusted a o/r)" = true ]
  [ "$(is_trusted rd o/r)" = false ]
  [ "$(is_trusted n o/r)" = false ]
  [ "$(is_trusted missing o/r)" = false ]
  [ "$(is_trusted 'x[bot]' o/r)" = true ]
  [ "$(is_trusted w O/R)" = true ]
}

# bs_pr <n> <checks-json> [base]: my PR with the given required checks.
bs_pr() {
  pr "$1" me
  publish
  view "$1" "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  bsview "$1" "{\"baseRefName\": \"${3:-main}\"}"
  checks "$1" "$2"
}

@test "base checks are read only when a PR has a failing required check" {
  bs_pr 1 '[{"name":"build","bucket":"pass"},{"name":"lint","bucket":"pending"}]'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c .bases <<<"$output")" = "{}" ]
  run ! grep -q 'commits/main' "$GH_STUB_DIR/calls.log"
}

@test "check runs and status contexts map to buckets" {
  bs_pr 1 '[{"name":"build","bucket":"fail"}]'
  base_checks o_r main '{"check_runs":[
    {"name":"build","status":"completed","conclusion":"failure"},
    {"name":"a","status":"completed","conclusion":"success"},
    {"name":"b","status":"in_progress","conclusion":null},
    {"name":"c","status":"completed","conclusion":"skipped"},
    {"name":"d","status":"completed","conclusion":"cancelled"},
    {"name":"e","status":"completed","conclusion":"timed_out"},
    {"name":"dup","status":"completed","conclusion":"success"}]}' \
    '{"statuses":[
    {"context":"s1","state":"success"},
    {"context":"s2","state":"failure"},
    {"context":"s3","state":"error"},
    {"context":"s4","state":"pending"},
    {"context":"dup","state":"failure"}]}'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.bases["o/r@main"]' <<<"$output")" = '{"s1":"pass","s2":"fail","s3":"fail","s4":"pending","dup":"pass","build":"fail","a":"pass","b":"pending","c":"skipping","d":"cancel","e":"fail"}' ]
}

@test "an empty base branch response gives an empty checks map without error" {
  bs_pr 1 '[{"name":"build","bucket":"cancel"}]'
  base_checks o_r main '[]' '[]'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.bases["o/r@main"]' <<<"$output")" = "{}" ]
}

@test "a failed base lookup gives an empty checks map" {
  bs_pr 1 '[{"name":"build","bucket":"fail"}]'
  printf 'boom' >"$GH_STUB_DIR/api_repos_o_r_commits_main_status.fail"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.bases["o/r@main"]' <<<"$output")" = "{}" ]
}

@test "a rate-limited base lookup exits 3 with empty stdout" {
  bs_pr 1 '[{"name":"build","bucket":"fail"}]'
  GH_STUB_FAIL_MATCH="commits/main" run_bs --no-cache
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "a non-JSON check-runs body gives an empty checks map" {
  bs_pr 1 '[{"name":"build","bucket":"fail"}]'
  echo 'not json at all' >"$GH_STUB_DIR/api_repos_o_r_commits_main_check_runs_per_page_100.json"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.bases["o/r@main"]' <<<"$output")" = "{}" ]
}

@test "a failing check-runs call gives an empty checks map" {
  bs_pr 1 '[{"name":"build","bucket":"fail"}]'
  printf 'boom' >"$GH_STUB_DIR/api_repos_o_r_commits_main_check_runs_per_page_100.fail"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.bases["o/r@main"]' <<<"$output")" = "{}" ]
}

@test "a very large check-runs response still maps" {
  bs_pr 1 '[{"name":"build","bucket":"fail"}]'
  jq -cn '{check_runs: [range(0; 1500) | {name: ("check-" + tostring + ("x" * 100)), status: "completed", conclusion: "success"}]}' \
    >"$GH_STUB_DIR/api_repos_o_r_commits_main_check_runs_per_page_100.json"
  [ "$(wc -c <"$GH_STUB_DIR/api_repos_o_r_commits_main_check_runs_per_page_100.json")" -gt 131072 ]
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq '.bases["o/r@main"] | length' <<<"$output")" -eq 1500 ]
}

# Blocker classification. my_pr <n> <comments> <reviews> <extras-json> [draft]:
# my PR, my last commit on 10-20, with merge facts merged in from extras.
my_pr() {
  pr "$1" me "${5:-false}"
  publish
  view "$1" "$2" "$3" "[$(cm me 2026-10-20T00:00:00Z)]"
  bsview "$1" "$4"
}
# ev <login> <ts> <id>: a comment node with a databaseId and url.
ev() {
  jq -cn --arg l "$1" --arg t "$2" --argjson id "$3" \
    '{author: {login: $l}, createdAt: $t, databaseId: $id, url: ("https://x/" + ($id | tostring))}'
}
bs_status() { jq -r '.prs[0].status' <<<"$output"; }
bs_names() { jq -c '[.prs[0].blockers[].name]' <<<"$output"; }
OK='{"baseRefName":"main","reviewDecision":"APPROVED","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN"}'

@test "a clean approved PR is ready with no blockers" {
  my_pr 1 "[]" "[]" "$OK"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_status)" = ready ]
  [ "$(bs_names)" = '[]' ]
  [ "$(jq -r '.prs[0] | [.base_ref, .in_progress, .auto] | map(tostring) | join(",")' <<<"$output")" = "main,false,false" ]
}

@test "CONFLICTING is conflict and needs_work" {
  my_pr 1 "[]" "[]" "$(jq -c '.mergeable = "CONFLICTING"' <<<"$OK")"
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["conflict"]' ]
  [ "$(jq -c '.prs[0].blockers[0]' <<<"$output")" = '{"name":"conflict","attempts":0,"capped":false}' ]
}

@test "BEHIND is behind and needs_work" {
  my_pr 1 "[]" "[]" "$(jq -c '.mergeStateStatus = "BEHIND"' <<<"$OK")"
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["behind"]' ]
}

@test "a failing check that passes on base is ci_failing" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"fail"},{"name":"lint","bucket":"pass"}]'
  base_checks o_r main '{"check_runs":[{"name":"build","status":"completed","conclusion":"success"}]}' '{}'
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["ci_failing"]' ]
  [ "$(jq -c '.prs[0].failing_checks' <<<"$output")" = '["build"]' ]
}

@test "a failing check that fails on base is ci_failing_on_main and blocked" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"fail"}]'
  base_checks o_r main '{"check_runs":[{"name":"build","status":"completed","conclusion":"failure"}]}' '{}'
  run_bs --no-cache
  [ "$(bs_status)" = blocked ]
  [ "$(bs_names)" = '["ci_failing_on_main"]' ]
  [ "$(jq -c '.prs[0].failing_checks' <<<"$output")" = '[]' ]
}

@test "a failing check missing on base is ci_failing" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"dco","bucket":"cancel"}]'
  base_checks o_r main '{"check_runs":[]}' '{}'
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["ci_failing"]' ]
  [ "$(jq -c '.prs[0].failing_checks' <<<"$output")" = '["dco"]' ]
}

@test "a failing check pending on base is ci_pending and waiting_on_ci" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"fail"}]'
  base_checks o_r main '{"check_runs":[{"name":"build","status":"in_progress","conclusion":null}]}' '{}'
  run_bs --no-cache
  [ "$(bs_status)" = waiting_on_ci ]
  [ "$(bs_names)" = '["ci_pending"]' ]
}

@test "a pending check on the PR is ci_pending" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"pending"}]'
  run_bs --no-cache
  [ "$(bs_status)" = waiting_on_ci ]
  [ "$(bs_names)" = '["ci_pending"]' ]
}

@test "a trusted comment newer than my push is comments" {
  my_pr 1 "[$(ev bob 2026-10-25T00:00:00Z 5)]" "[]" "$OK"
  perm bob write
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["comments"]' ]
  [ "$(jq -c '.prs[0].trusted' <<<"$output")" = '["bob"]' ]
}

@test "a trusted comment older than my push is not comments" {
  my_pr 1 "[$(ev bob 2026-10-15T00:00:00Z 5)]" "[]" "$OK"
  perm bob write
  run_bs --no-cache
  [ "$(bs_status)" = ready ]
  [ "$(bs_names)" = '[]' ]
}

@test "a trusted unresolved thread older than my push is still comments" {
  my_pr 1 "[]" "[]" "$OK"
  threads 1 "[$(th false carol 2026-10-15T00:00:00Z)]"
  perm carol maintain
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["comments"]' ]
}

@test "a read-only commenter is untrusted_comments and blocked, listed with id and url" {
  my_pr 1 "[$(ev dave 2026-10-25T00:00:00Z 42)]" "[]" "$OK"
  perm dave read
  run_bs --no-cache
  [ "$(bs_status)" = blocked ]
  [ "$(bs_names)" = '["untrusted_comments"]' ]
  [ "$(jq -c '.prs[0].untrusted' <<<"$output")" = '[{"id":42,"who":"dave","url":"https://x/42"}]' ]
  [ "$(jq -c '.prs[0].trusted' <<<"$output")" = '[]' ]
}

@test "a pinged untrusted comment no longer blocks" {
  my_pr 1 "[$(ev dave 2026-10-25T00:00:00Z 42)]" "[]" "$OK"
  perm dave read
  mkdir -p "$(dirname "$STATE")"
  echo '{"O/R#1/babysit":{"pinged":["42"],"at":"2026-10-30T00:00:00Z"}}' >"$STATE"
  run_bs --no-cache
  [ "$(bs_status)" = ready ]
  [ "$(bs_names)" = '[]' ]
  [ "$(jq -c '.prs[0].untrusted' <<<"$output")" = '[]' ]
}

@test "a bot inline comment is trusted" {
  my_pr 1 "[]" "[]" "$OK"
  threads 1 "[$(th false 'coderabbitai[bot]' 2026-10-25T00:00:00Z)]"
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["comments"]' ]
  [ "$(jq -c '.prs[0].trusted' <<<"$output")" = '["coderabbitai[bot]"]' ]
}

@test "a bot in GraphQL form (bare login, __typename Bot) is trusted without a lookup" {
  my_pr 1 "[]" "[]" "$OK"
  threads 1 '[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"coderabbitai","__typename":"Bot"},"authorAssociation":"NONE","createdAt":"2026-10-25T00:00:00Z","databaseId":7,"url":"u"}]}}]'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["comments"]' ]
  [ "$(jq -c '.prs[0].trusted' <<<"$output")" = '["coderabbitai[bot]"]' ]
  [ "$(grep -c 'permission' "$GH_STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "babysit asks GraphQL for the author type" {
  my_pr 1 "[]" "[]" "$OK"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  grep -q 'author { login __typename }' "$GH_STUB_DIR/calls.log"
}

@test "an unresolved thread I answered last is not comments" {
  my_pr 1 "[]" "[$(rv carol 2026-10-15T00:00:00Z CHANGES_REQUESTED fix)]" \
    "$(jq -c '.reviewDecision = "CHANGES_REQUESTED"' <<<"$OK")"
  threads 1 '[{"isResolved":false,"comments":{"nodes":[
    {"author":{"login":"carol"},"authorAssociation":"MEMBER","createdAt":"2026-10-21T00:00:00Z","databaseId":8,"url":"u8"},
    {"author":{"login":"me"},"authorAssociation":"OWNER","createdAt":"2026-10-22T00:00:00Z","databaseId":9,"url":"u9"}]}}]'
  perm carol write
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_status)" = waiting_on_review ]
  [ "$(bs_names)" = '["awaiting_review"]' ]
}

@test "an unresolved thread with a reply after mine is comments" {
  my_pr 1 "[]" "[]" "$OK"
  threads 1 '[{"isResolved":false,"comments":{"nodes":[
    {"author":{"login":"carol"},"authorAssociation":"MEMBER","createdAt":"2026-10-21T00:00:00Z","databaseId":8,"url":"u8"},
    {"author":{"login":"me"},"authorAssociation":"OWNER","createdAt":"2026-10-22T00:00:00Z","databaseId":9,"url":"u9"},
    {"author":{"login":"carol"},"authorAssociation":"MEMBER","createdAt":"2026-10-23T00:00:00Z","databaseId":10,"url":"u10"}]}}]'
  perm carol write
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["comments"]' ]
}

@test "mergeable UNKNOWN is ci_pending and waiting_on_ci, not ready" {
  my_pr 1 "[]" "[]" "$(jq -c '.mergeable = "UNKNOWN"' <<<"$OK")"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_status)" = waiting_on_ci ]
  [ "$(bs_names)" = '["ci_pending"]' ]
}

@test "REVIEW_REQUIRED alone is waiting_on_review" {
  my_pr 1 "[]" "[]" "$(jq -c '.reviewDecision = "REVIEW_REQUIRED"' <<<"$OK")"
  run_bs --no-cache
  [ "$(bs_status)" = waiting_on_review ]
  [ "$(bs_names)" = '["awaiting_review"]' ]
}

@test "CHANGES_REQUESTED with open trusted threads is comments, not awaiting_review" {
  my_pr 1 "[]" "[$(rv carol 2026-10-15T00:00:00Z CHANGES_REQUESTED fix)]" \
    "$(jq -c '.reviewDecision = "CHANGES_REQUESTED"' <<<"$OK")"
  threads 1 "[$(th false carol 2026-10-15T00:00:00Z)]"
  perm carol write
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["comments"]' ]
}

@test "CHANGES_REQUESTED with every thread resolved is waiting_on_review" {
  my_pr 1 "[]" "[$(rv carol 2026-10-15T00:00:00Z CHANGES_REQUESTED fix)]" \
    "$(jq -c '.reviewDecision = "CHANGES_REQUESTED"' <<<"$OK")"
  threads 1 "[$(th true carol 2026-10-15T00:00:00Z)]"
  perm carol write
  run_bs --no-cache
  [ "$(bs_status)" = waiting_on_review ]
  [ "$(bs_names)" = '["awaiting_review"]' ]
}

@test "a null reviewDecision counts as approved" {
  my_pr 1 "[]" "[]" "$(jq -c '.reviewDecision = null' <<<"$OK")"
  run_bs --no-cache
  [ "$(bs_status)" = ready ]
  [ "$(bs_names)" = '[]' ]
}

@test "a draft with no feedback and green CI is left out" {
  my_pr 1 "[]" "[]" "$OK" true
  checks 1 '[{"name":"build","bucket":"pass"}]'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c .prs <<<"$output")" = '[]' ]
}

@test "a draft with a failing check is kept" {
  my_pr 1 "[]" "[]" "$OK" true
  checks 1 '[{"name":"build","bucket":"fail"}]'
  run_bs --no-cache
  [ "$(jq '.prs | length' <<<"$output")" -eq 1 ]
  [ "$(jq -r '.prs[0].isDraft' <<<"$output")" = true ]
  [ "$(bs_names)" = '["ci_failing"]' ]
}

@test "needs_work outranks blocked when both kinds are present" {
  my_pr 1 "[$(ev dave 2026-10-25T00:00:00Z 42)]" "[]" "$(jq -c '.mergeable = "CONFLICTING"' <<<"$OK")"
  perm dave read
  run_bs --no-cache
  [ "$(bs_status)" = needs_work ]
  [ "$(bs_names)" = '["conflict","untrusted_comments"]' ]
}

@test "babysit emits no rows for other people's PRs" {
  pr 2 bob
  my_pr 1 "[]" "[]" "$OK"
  view 2 "[]" "[]" "[$(cm bob 2026-10-20T00:00:00Z)]"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.prs[] | .number]' <<<"$output")" = '[1]' ]
}

@test "babysit rows sort newest updatedAt first" {
  pr 2 me false 2026-10-29T00:00:00Z
  my_pr 1 "[]" "[]" "$OK"
  view 2 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  bsview 2 "$OK"
  run_bs --no-cache
  [ "$(jq -c '[.prs[] | .number]' <<<"$output")" = '[1,2]' ]
}

@test "bs_status honors capped blockers" {
  run_status() {
    jq -nr --argjson b "$1" "$(sed -n "/^BS_STATUS_JQ='/,/^'\$/p" "$SCRIPT" | sed "1s/^BS_STATUS_JQ='//;\$d")"' {blockers: $b} | bs_status'
  }
  [ "$(run_status '[{"name":"ci_failing","attempts":3,"capped":true}]')" = blocked ]
  [ "$(run_status '[{"name":"ci_failing","attempts":3,"capped":true},{"name":"conflict","attempts":0,"capped":false}]')" = needs_work ]
  [ "$(run_status '[{"name":"ci_pending","attempts":0,"capped":false},{"name":"awaiting_review","attempts":0,"capped":false}]')" = waiting_on_ci ]
  [ "$(run_status '[]')" = ready ]
}

@test "an approval with a body newer than my push is not comments" {
  my_pr 1 "[]" "[$(rv carol 2026-10-25T00:00:00Z APPROVED LGTM)]" "$OK"
  perm carol write
  run_bs --no-cache
  [ "$(bs_status)" = ready ]
  [ "$(bs_names)" = '[]' ]
}

@test "an approval still waits on review when the decision requires it" {
  my_pr 1 "[]" "[$(rv carol 2026-10-25T00:00:00Z APPROVED LGTM)]" \
    "$(jq -c '.reviewDecision = "REVIEW_REQUIRED"' <<<"$OK")"
  perm carol write
  run_bs --no-cache
  [ "$(bs_status)" = waiting_on_review ]
  [ "$(bs_names)" = '["awaiting_review"]' ]
}

@test "an approval by an untrusted author is not untrusted_comments" {
  my_pr 1 "[]" "[$(rv dave 2026-10-25T00:00:00Z APPROVED LGTM)]" "$OK"
  perm dave read
  run_bs --no-cache
  [ "$(bs_status)" = ready ]
  [ "$(bs_names)" = '[]' ]
  [ "$(jq -c '.prs[0].untrusted' <<<"$output")" = '[]' ]
}

# Memo bookkeeping. rec <key> <action> [sha]: record one action in $STATE.
rec() { "$SCRIPT" --state "$STATE" --record "$1" "$2" "${3:-sha1}"; }
bs_entry() { jq -c --arg k "${1:-o/r#1/babysit}" '.[$k]' "$STATE"; }
CONFLICT="$(jq -c '.mergeable = "CONFLICTING"' <<<"$OK")"
# Rows only go auto with a clone and a head remote: CONFLICT_HEAD names the
# head repo, and run_bs_clone runs against the clone fork_setup makes.
CONFLICT_HEAD="$(jq -c '.headRepository = {nameWithOwner: "o/r"}' <<<"$CONFLICT")"
run_bs_clone() {
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" "$@" --config "$CONFIG"
}

@test "babysit records increment attempts per blocker across heads" {
  rec 'O/R#1' babysit:conflict sha1
  rec 'o/r#1' babysit:conflict sha2
  rec 'o/r#1' babysit:ci_failing sha2
  [ "$(bs_entry | jq -c .attempts)" = '{"conflict":2,"ci_failing":1}' ]
  [ "$(bs_entry | jq -r .in_progress_at)" = "2026-10-31T00:00:00Z" ]
  [ "$(bs_entry | jq -r .at)" = "2026-10-31T00:00:00Z" ]
  [ "$(jq -r 'keys | join(",")' "$STATE")" = "o/r#1/babysit" ]
  my_pr 1 "[]" "[]" "$CONFLICT"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0].blockers[0]' <<<"$output")" = '{"name":"conflict","attempts":2,"capped":false}' ]
  [ "$(bs_status)" = needs_work ]
}

@test "three attempts cap the blocker and the row turns blocked" {
  rec 'o/r#1' babysit:conflict
  rec 'o/r#1' babysit:conflict
  rec 'o/r#1' babysit:conflict
  my_pr 1 "[]" "[]" "$CONFLICT"
  REASSESS_NOW="2026-10-31T01:00:00Z" run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0].blockers[0]' <<<"$output")" = '{"name":"conflict","attempts":3,"capped":true}' ]
  [ "$(bs_status)" = blocked ]
  [ "$(jq -r '.prs[0].auto' <<<"$output")" = false ]
}

@test "a blocker absent on a scan resets its count and the memo is rewritten" {
  mkdir -p "$(dirname "$STATE")"
  echo '{"o/r#1/babysit":{"attempts":{"conflict":2,"behind":1},"in_progress_at":null,"rerun_head":null,"pinged":["9"],"at":"2026-10-30T00:00:00Z"},"o/r#5":{"action":"review","head_sha":"x","at":"2026-10-30T00:00:00Z"}}' >"$STATE"
  my_pr 1 "[]" "[]" "$CONFLICT"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0].blockers[0].attempts' <<<"$output")" = 2 ]
  [ "$(bs_entry | jq -c .attempts)" = '{"conflict":2}' ]
  [ "$(bs_entry | jq -c .pinged)" = '["9"]' ]
  [ "$(jq -r '."o/r#5".action' "$STATE")" = review ]
  bsview 1 "$OK"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_entry | jq -c .attempts)" = '{}' ]
}

@test "an unchanged scan does not rewrite the memo" {
  mkdir -p "$(dirname "$STATE")"
  printf '{ "o/r#1/babysit" : {"attempts":{"conflict":2},"at":"2026-10-30T00:00:00Z"} }\n' >"$STATE"
  before=$(cksum <"$STATE")
  my_pr 1 "[]" "[]" "$CONFLICT"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0].blockers[0].attempts' <<<"$output")" = 2 ]
  [ "$(cksum <"$STATE")" = "$before" ]
}

@test "normal mode never writes the memo" {
  mkdir -p "$(dirname "$STATE")"
  printf '{ "o/r#1/babysit" : {"attempts":{"conflict":2},"at":"2026-10-30T00:00:00Z"} }\n' >"$STATE"
  before=$(cksum <"$STATE")
  my_pr 1 "[$(ev bob 2026-10-25T00:00:00Z 5)]" "[]" "$OK"
  run --separate-stderr "$SCRIPT" --state "$STATE" --no-cache o/r
  [ "$status" -eq 0 ]
  [ "$(cksum <"$STATE")" = "$before" ]
}

@test "an attempt under 30 minutes old is in_progress and not auto" {
  fork_setup
  REASSESS_NOW="2026-10-30T23:45:00Z" rec 'o/r#1' babysit:conflict
  my_pr 1 "[]" "[]" "$CONFLICT_HEAD"
  run_bs_clone --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0] | [.in_progress, .auto] | map(tostring) | join(",")' <<<"$output")" = "true,false" ]
  [ "$(jq -r .deferred <<<"$output")" = 0 ]
}

@test "an attempt 31 minutes old is no longer in_progress" {
  fork_setup
  REASSESS_NOW="2026-10-30T23:29:00Z" rec 'o/r#1' babysit:conflict
  my_pr 1 "[]" "[]" "$CONFLICT_HEAD"
  run_bs_clone --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0] | [.in_progress, .auto] | map(tostring) | join(",")' <<<"$output")" = "false,true" ]
}

@test "babysit-done clears in_progress" {
  rec 'o/r#1' babysit:conflict
  rec 'o/r#1' babysit-done
  [ "$(bs_entry | jq -c '[.in_progress_at, .attempts.conflict]')" = '[null,1]' ]
  fork_setup
  my_pr 1 "[]" "[]" "$CONFLICT_HEAD"
  run_bs_clone --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0] | [.in_progress, .auto] | map(tostring) | join(",")' <<<"$output")" = "false,true" ]
}

@test "rerun at the current head sets rerun_done; a new head clears it" {
  rec 'o/r#1' rerun sha1
  [ "$(bs_entry | jq -r .rerun_head)" = sha1 ]
  my_pr 1 "[]" "[]" "$OK"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0].rerun_done' <<<"$output")" = true ]
  bsview 1 '{"headRefOid":"sha2"}'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0].head_sha' <<<"$output")" = sha2 ]
  [ "$(jq -r '.prs[0].rerun_done' <<<"$output")" = false ]
}

@test "pinged tokens are kept unique and capped at 200" {
  rec 'o/r#1' pinged:42
  rec 'o/r#1' pinged:42
  rec 'o/r#1' pinged:checkout-abc123
  [ "$(bs_entry | jq -c .pinged)" = '["42","checkout-abc123"]' ]
  jq -cn '{"o/r#1/babysit": {pinged: [range(200) | "t\(.)"], at: "2026-10-30T00:00:00Z"}}' >"$STATE"
  rec 'o/r#1' pinged:new
  [ "$(bs_entry | jq -r '.pinged | [length, first, last] | map(tostring) | join(",")')" = "200,t1,new" ]
}

@test "--record rejects an unknown babysit blocker or a bad token" {
  for a in babysit:awaiting_review babysit:bogus babysit: 'pinged:a b' pinged: 'pinged:a/b' rerun:x babysit-done:x; do
    run --separate-stderr "$SCRIPT" --state "$STATE" --record 'o/r#1' "$a" sha1
    [ "$status" -eq 1 ]
  done
  [ ! -f "$STATE" ]
}

@test "babysit max-auto defaults to 3 and honors the flag" {
  fork_setup
  for n in 1 2 3 4; do my_pr "$n" "[]" "[]" "$CONFLICT_HEAD"; done
  run_bs_clone --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq '[.prs[] | select(.auto)] | length' <<<"$output")" -eq 3 ]
  [ "$(jq .deferred <<<"$output")" -eq 1 ]
  run_bs_clone --no-cache --max-auto 1
  [ "$status" -eq 0 ]
  [ "$(jq '[.prs[] | select(.auto)] | length' <<<"$output")" -eq 1 ]
  [ "$(jq .deferred <<<"$output")" -eq 3 ]
}

@test "existing review, comments, and ci records behave as before" {
  rec 'o/r#1' review abc
  rec 'o/r#1' ci abc
  rec 'o/r#1' babysit:comments abc
  rec 'o/r#1' comments def
  [ "$(jq -c '."o/r#1"' "$STATE")" = '{"action":"comments","head_sha":"def","at":"2026-10-31T00:00:00Z"}' ]
  [ "$(jq -c '."o/r#1/ci"' "$STATE")" = '{"action":"ci","head_sha":"abc","at":"2026-10-31T00:00:00Z"}' ]
  [ "$(bs_entry | jq -c .attempts)" = '{"comments":1}' ]
}

@test "a ci_failing count survives a pending scan at a new head and resets when CI passes" {
  REASSESS_NOW="2026-10-30T23:00:00Z" rec 'o/r#1' babysit:ci_failing sha1
  REASSESS_NOW="2026-10-30T23:00:00Z" rec 'o/r#1' babysit:ci_failing sha1
  my_pr 1 "[]" "[]" "$OK"
  bsview 1 '{"headRefOid":"sha2"}'
  checks 1 '[{"name":"build","bucket":"pending"}]'
  before=$(cksum <"$STATE")
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_names)" = '["ci_pending"]' ]
  [ "$(bs_entry | jq -c .attempts)" = '{"ci_failing":2}' ]
  [ "$(cksum <"$STATE")" = "$before" ]
  checks 1 '[{"name":"build","bucket":"pass"}]'
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_entry | jq -c .attempts)" = '{}' ]
}

@test "an in_progress row keeps its counts even with the blocker absent" {
  rec 'o/r#1' babysit:conflict
  before=$(cksum <"$STATE")
  my_pr 1 "[]" "[]" "$OK"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0].in_progress' <<<"$output")" = true ]
  [ "$(bs_entry | jq -c .attempts)" = '{"conflict":1}' ]
  [ "$(cksum <"$STATE")" = "$before" ]
}

@test "a conflict count is kept while mergeable is UNKNOWN and reset when MERGEABLE" {
  REASSESS_NOW="2026-10-30T23:00:00Z" rec 'o/r#1' babysit:conflict
  REASSESS_NOW="2026-10-30T23:00:00Z" rec 'o/r#1' babysit:behind
  my_pr 1 "[]" "[]" "$(jq -c '.mergeable = "UNKNOWN" | .mergeStateStatus = "UNKNOWN"' <<<"$OK")"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r '.prs[0].mergeable' <<<"$output")" = UNKNOWN ]
  [ "$(bs_entry | jq -c .attempts)" = '{"conflict":1,"behind":1}' ]
  bsview 1 "$OK"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(bs_entry | jq -c .attempts)" = '{}' ]
}

# batches: how many batched PR queries the stub has answered so far.
batches() { grep -c 'query reassessBatch' "$GH_STUB_DIR/calls.log" || true; }

@test "babysit never reuses a cached PR with a pending check" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"pending"}]'
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 1 ]
  run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 2 ]
}

@test "babysit never reuses a cached PR with mergeable UNKNOWN" {
  my_pr 1 "[]" "[]" "$(jq -c '.mergeable = "UNKNOWN"' <<<"$OK")"
  checks 1 '[{"name":"build","bucket":"pass"}]'
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 1 ]
  run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 2 ]
}

@test "babysit reuses my PR inside 5 minutes and reads it again after" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"pass"}]'
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run_bs --cache "$cache"
  [ "$(batches)" -eq 1 ]
  REASSESS_NOW="2026-10-31T00:04:59Z" run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 1 ]
  [ "$(jq -r '.prs[0].status' <<<"$output")" = ready ]
  REASSESS_NOW="2026-10-31T00:05:00Z" run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 2 ]
}

@test "normal mode still reuses a babysit entry older than 5 minutes" {
  my_pr 1 "[]" "[]" "$OK"
  checks 1 '[{"name":"build","bucket":"pass"}]'
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run_bs --cache "$cache"
  [ "$(batches)" -eq 1 ]
  REASSESS_NOW="2026-10-31T01:00:00Z" run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 1 ]
}

@test "babysit does not reuse an entry fetched in normal mode" {
  my_pr 1 "[]" "[]" "$OK"
  local cache="$BATS_TEST_TMPDIR/cache.json"
  run --separate-stderr "$SCRIPT" --state "$STATE" --cache "$cache" o/r
  [ "$(batches)" -eq 1 ]
  REASSESS_NOW="2026-10-31T00:01:00Z" run_bs --cache "$cache"
  [ "$status" -eq 0 ]
  [ "$(batches)" -eq 2 ]
}

# fork_setup: a real clone of o/r in a default clone path, plus a config.
fork_setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
  ORIGIN="$BATS_TEST_TMPDIR/remotes/o/r.git"
  CLONE="$BATS_TEST_TMPDIR/code/r"
  local seed="$BATS_TEST_TMPDIR/seed"
  git init -q --bare -b main "$ORIGIN"
  git init -q -b main "$seed"
  git -C "$seed" remote add origin "$ORIGIN"
  echo one >"$seed/f"
  git -C "$seed" add f
  git -C "$seed" commit -q -m one
  git -C "$seed" push -q origin main
  mkdir -p "$BATS_TEST_TMPDIR/code"
  git clone -q "$ORIGIN" "$CLONE"
  write_config "
default_clone_path: $BATS_TEST_TMPDIR/code
monitor:
  - repo: o/r
"
}

@test "babysit rows carry clone_path, remote, and head_remote" {
  fork_setup
  my_pr 1 "[]" "[]" "$(jq -c '.headRepository = {nameWithOwner: "O/R"}' <<<"$OK")"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0] | [.clone_path, .remote, .head_remote]' <<<"$output")" = "[\"$CLONE\",\"origin\",\"origin\"]" ]
}

@test "a fork head with its own remote gets that remote as head_remote" {
  fork_setup
  git init -q --bare -b main "$BATS_TEST_TMPDIR/remotes/alice/r.git"
  git -C "$CLONE" remote add alice "$BATS_TEST_TMPDIR/remotes/alice/r.git"
  my_pr 1 "[]" "[]" "$(jq -c '.headRepository = {nameWithOwner: "alice/r"}' <<<"$OK")"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0] | [.remote, .head_remote]' <<<"$output")" = '["origin","alice"]' ]
}

@test "a fork head with no matching remote has a null head_remote" {
  fork_setup
  my_pr 1 "[]" "[]" "$(jq -c '.headRepository = {nameWithOwner: "alice/r"}' <<<"$OK")"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0] | [.remote, .head_remote]' <<<"$output")" = '["origin",null]' ]
}

@test "a babysit row with no clone has null clone_path, remote, and head_remote" {
  fork_setup
  rm -rf "$CLONE"
  my_pr 1 "[]" "[]" "$OK"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.prs[0] | [.clone_path, .remote, .head_remote]' <<<"$output")" = '[null,null,null]' ]
}

@test "a needs_work row with no clone or no head remote is never auto and not deferred" {
  fork_setup
  my_pr 1 "[]" "[]" "$(jq -c '.mergeable = "CONFLICTING" | .headRepository = {nameWithOwner: "alice/r"}' <<<"$OK")"
  my_pr 2 "[]" "[]" "$(jq -c '.mergeable = "CONFLICTING" | .headRepository = {nameWithOwner: "o/r"}' <<<"$OK")"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --max-auto 1 --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.prs[] | {number, status, auto, head_remote}] | sort_by(.number)' <<<"$output")" = '[{"number":1,"status":"needs_work","auto":false,"head_remote":null},{"number":2,"status":"needs_work","auto":true,"head_remote":"origin"}]' ]
  [ "$(jq .deferred <<<"$output")" -eq 0 ]
  rm -rf "$CLONE"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.prs[] | .auto]' <<<"$output")" = '[false,false]' ]
  [ "$(jq .deferred <<<"$output")" -eq 0 ]
}

@test "babysit closed lists my recently merged PRs" {
  fixture search_prs__closed "[$(search_row o/r 9 me)]"
  jq -cn '{state: "MERGED", closedAt: "2026-10-30T10:00:00Z", mergedAt: "2026-10-30T10:00:00Z",
           mergedBy: {login: "bob"}}' >"$GH_STUB_DIR/pr_view__9.json"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -c '.closed | map({repo, number, author, state, mergedBy})' <<<"$output")" = '[{"repo":"o/r","number":9,"author":"me","state":"MERGED","mergedBy":"bob"}]' ]
}

@test "babysit reports the sync entry for each repo" {
  fork_setup
  echo scratch >>"$CLONE/f"
  my_pr 1 "[]" "[]" "$OK"
  run --separate-stderr "$SCRIPT" --babysit --state "$STATE" --no-cache --config "$CONFIG"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.sync | map({repo, status, reason})' <<<"$output")" = '[{"repo":"o/r","status":"skipped","reason":"dirty tree"}]' ]
}
