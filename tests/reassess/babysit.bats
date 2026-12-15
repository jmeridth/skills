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

@test "babysit prints the empty babysit envelope for now" {
  pr 1 me
  publish
  view 1 "[]" "[]" "[$(cm me 2026-10-20T00:00:00Z)]"
  run_bs --no-cache
  [ "$status" -eq 0 ]
  [ "$(jq -r .mode <<<"$output")" = "babysit" ]
  [ "$(jq -c .prs <<<"$output")" = "[]" ]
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
