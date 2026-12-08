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

# make_session <pid> <session-id> <cwd>: write a Claude Code session file.
make_session() {
  mkdir -p "$STANDUP_CLAUDE_DIR/sessions"
  jq -n --argjson pid "$1" --arg sid "$2" --arg cwd "$3" \
    '{pid: $pid, sessionId: $sid, cwd: $cwd, kind: "interactive", status: "idle"}' \
    >"$STANDUP_CLAUDE_DIR/sessions/$1.json"
}

# add_prompt <session-id> <utc-iso> <text>: append a user prompt to the
# session transcript.
add_prompt() {
  mkdir -p "$STANDUP_CLAUDE_DIR/projects/-fixture"
  jq -nc --arg ts "$2" --arg text "$3" \
    '{type: "user", timestamp: $ts, message: {role: "user", content: $text}}' \
    >>"$STANDUP_CLAUDE_DIR/projects/-fixture/$1.jsonl"
}

# add_raw <session-id> <line>: append a raw line to the session transcript.
add_raw() {
  mkdir -p "$STANDUP_CLAUDE_DIR/projects/-fixture"
  printf '%s\n' "$2" >>"$STANDUP_CLAUDE_DIR/projects/-fixture/$1.jsonl"
}
