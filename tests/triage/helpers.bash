# Shared bats helpers for the advisory-candidates tests.
# shellcheck disable=SC2034 # SCRIPT is used by the bats files that load this helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO_ROOT/jmeridth-skills/skills/triage/scripts/advisory-candidates"

setup_stub() {
  export GH_STUB_DIR="$BATS_TEST_TMPDIR/gh"
  mkdir -p "$GH_STUB_DIR"
  : >"$GH_STUB_DIR/calls.log"
  export PATH="$BATS_TEST_DIRNAME/bin:$PATH"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
  export TRIAGE_NOW="2026-12-30T12:00:00Z"
}

# advisory <ghsa-id> <state> <created_at> [updated_at] [extra-json]: one REST
# advisory object. extra-json is merged over the defaults.
advisory() {
  jq -cn --arg g "$1" --arg s "$2" --arg c "$3" --arg u "${4:-$3}" --argjson x "${5:-{\}}" '{
    ghsa_id: $g, state: $s, severity: "medium", summary: ("Summary " + $g),
    author: {login: "reporter"}, created_at: $c, updated_at: $u,
    html_url: ("https://x/advisories/" + $g), cve_id: null,
    vulnerabilities: [{package: {ecosystem: "go", name: "example.com/m"},
                       vulnerable_version_range: "", patched_versions: ""}],
    credits_detailed: [{user: {login: "reporter"}, type: "reporter", state: "accepted"}],
    collaborating_users: [], private_fork: null
  } + $x'
}

# advisories_fixture <owner/name> <page-json...>: pages gh --paginate prints.
advisories_fixture() {
  local slug="${1/\//_}"
  shift
  printf '%s\n' "$@" >"$GH_STUB_DIR/advisories__$slug.json"
}

# page <advisory-json...>: one REST page (a JSON array).
page() {
  printf '%s\n' "$@" | jq -cs '.'
}
