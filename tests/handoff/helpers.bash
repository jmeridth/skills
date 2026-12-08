# Shared bats helpers for the handoff-find tests.
# shellcheck disable=SC2034 # SCRIPT and REPO are used by the bats files that load this helper

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
SCRIPT="$REPO_ROOT/jmeridth-skills/skills/handoff/scripts/handoff-find"

# setup_env: isolate the handoff root, pin today's date, and build a git
# repo at $REPO with one commit on branch feat/x.
setup_env() {
  export HANDOFF_ROOT="$BATS_TEST_TMPDIR/handoffs"
  export HANDOFF_TODAY="2026-12-07"
  unset HERDR_WORKSPACE_ID HERDR_STUB_LABEL HERDR_STUB_FAIL
  export PATH="$BATS_TEST_DIRNAME/bin:$PATH"
  REPO="$BATS_TEST_TMPDIR/myrepo"
  mkdir -p "$REPO"
  git -C "$REPO" init -q -b feat/x
  git -C "$REPO" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -m init
}

# touch_handoff <filename>: create an empty handoff file in the flat root.
touch_handoff() {
  mkdir -p "$HANDOFF_ROOT"
  : >"$HANDOFF_ROOT/$1"
}

# touch_legacy <repo> <filename>: create an empty handoff file in the old
# one-folder-per-repo layout.
touch_legacy() {
  mkdir -p "$HANDOFF_ROOT/$1"
  : >"$HANDOFF_ROOT/$1/$2"
}
