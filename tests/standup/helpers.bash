# Shared bats helpers for the standup-gather tests.
# shellcheck disable=SC2034 # SCRIPT is used by the bats files that load this helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO_ROOT/jmeridth-skills/skills/standup/scripts/standup-gather"

# setup_env: isolate every path the script reads and pin the time zone.
setup_env() {
  export HANDOFF_ROOT="$BATS_TEST_TMPDIR/handoffs"
  export STANDUP_CLAUDE_DIR="$BATS_TEST_TMPDIR/claude"
  export STANDUP_CONFIG="$BATS_TEST_TMPDIR/config.yaml"
  export TZ="America/Chicago"
  unset CLAUDE_CODE_SESSION_ID
}
