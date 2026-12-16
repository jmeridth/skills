#!/usr/bin/env bats

load helpers

setup() {
  setup_stub
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
}

# repo_node <owner/name> [archived] [issues]: one repository node.
repo_node() {
  jq -cn --arg r "$1" --argjson a "${2:-false}" --argjson i "${3:-true}" \
    '{nameWithOwner: $r, name: ($r | split("/")[1]), isArchived: $a, hasIssuesEnabled: $i}'
}

list() {
  run "$SCRIPT" --list-repos --config "$CONFIG"
}

@test "org expands to its repos and repo entries are kept, in config order" {
  write_config '
monitor:
  - org: acme
  - repo: other/one
'
  fixture org_repos__acme "[$(repo_node acme/api),$(repo_node acme/web)]"
  list
  [ "$status" -eq 0 ]
  [ "$output" = '["acme/api","acme/web","other/one"]' ]
}

@test "excluded names are dropped, ignoring case" {
  write_config '
monitor:
  - org: acme
    exclude: [Legacy]
'
  fixture org_repos__acme "[$(repo_node acme/api),$(repo_node acme/legacy)]"
  list
  [ "$status" -eq 0 ]
  [ "$output" = '["acme/api"]' ]
}

@test "archived repos and repos with issues off are dropped" {
  write_config '
monitor:
  - org: acme
'
  fixture org_repos__acme "[$(repo_node acme/api),$(repo_node acme/old true),$(repo_node acme/wiki false false)]"
  list
  [ "$status" -eq 0 ]
  [ "$output" = '["acme/api"]' ]
}

@test "a repo listed alone and through its org appears once" {
  write_config '
monitor:
  - org: acme
  - repo: Acme/API
'
  fixture org_repos__acme "[$(repo_node acme/api)]"
  list
  [ "$status" -eq 0 ]
  [ "$output" = '["acme/api"]' ]
}

@test "a repo entry needs no GitHub call" {
  write_config '
monitor:
  - repo: other/one
'
  list
  [ "$status" -eq 0 ]
  [ "$output" = '["other/one"]' ]
  run grep -c reassessOrgRepos "$GH_STUB_DIR/calls.log"
  [ "$output" = 0 ]
}

@test "an unknown owner exits 1 and names it" {
  write_config '
monitor:
  - org: nobody
'
  list
  [ "$status" -eq 1 ]
  [[ "$output" == *"no GitHub user or org named: nobody"* ]]
}

@test "a rate limit exits 3" {
  write_config '
monitor:
  - org: acme
'
  export GH_STUB_FAIL_MATCH=reassessOrgRepos
  list
  [ "$status" -eq 3 ]
}

@test "a bad config exits 2" {
  write_config '
monitor: []
'
  list
  [ "$status" -eq 2 ]
}

@test "--list-repos without --config is a usage error" {
  run "$SCRIPT" --list-repos acme/api
  [ "$status" -eq 1 ]
  [[ "$output" == *"--list-repos needs --config PATH"* ]]
}

@test "unauthenticated gh exits 4" {
  write_config '
monitor:
  - org: acme
'
  export GH_STUB_UNAUTH=1
  list
  [ "$status" -eq 4 ]
}
