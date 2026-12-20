#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

WT_SCRIPT="$BATS_TEST_DIRNAME/../../jmeridth-skills/skills/reassess/scripts/babysit-worktree"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
  export BABYSIT_SIGN_RETRY_DELAY=0

  REPO="$BATS_TEST_TMPDIR/repo"
  git init -q -b main "$REPO"
  echo one >"$REPO/f"
  git -C "$REPO" add f
  git -C "$REPO" commit -q -m one
  LOCK="$XDG_STATE_HOME/jmeridth-skills/babysit/.commit.lock"
  CALLS="$BATS_TEST_TMPDIR/sign-calls"
}

# stage <line>: stage a change to commit.
stage() {
  echo "$1" >>"$REPO/f"
  git -C "$REPO" add f
}

# fake_signer <failures>: sign commits with a stub that fails the first
# <failures> calls the way 1Password does, then writes a dummy signature.
fake_signer() {
  local stub="$BATS_TEST_TMPDIR/signer"
  cat >"$stub" <<EOF
#!/bin/sh
n=\$(cat "$CALLS" 2>/dev/null || echo 0)
n=\$((n + 1))
echo "\$n" >"$CALLS"
if [ "\$n" -le $1 ]; then
  echo "error: 1Password: agent returned an error" >&2
  exit 1
fi
for last; do :; done
printf -- '-----BEGIN SSH SIGNATURE-----\nZmFrZQ==\n-----END SSH SIGNATURE-----\n' >"\$last.sig"
EOF
  chmod +x "$stub"
  git -C "$REPO" config gpg.format ssh
  git -C "$REPO" config gpg.ssh.program "$stub"
  git -C "$REPO" config user.signingkey "key::ssh-ed25519 AAAAfake"
  git -C "$REPO" config commit.gpgsign true
}

commit() {
  run --separate-stderr "$WT_SCRIPT" commit "$REPO" "$@"
}

field() {
  jq -r ".$1" <<<"$output"
}

@test "commit commits with a sign-off and prints the new sha" {
  stage two
  commit -m two
  [ "$status" -eq 0 ]
  [ "$(field status)" = "committed" ]
  [ "$(field sha)" = "$(git -C "$REPO" rev-parse HEAD)" ]
  [ "$(field reason)" = "" ]
  git -C "$REPO" log -1 --format=%B | grep -qx "Signed-off-by: t <t@example.com>"
  [ ! -e "$LOCK" ]
}

@test "commit passes extra git commit arguments through" {
  git -C "$REPO" checkout -q -b side
  stage side
  git -C "$REPO" commit -q -m side
  git -C "$REPO" checkout -q main
  stage main
  git -C "$REPO" commit -q -m main
  git -C "$REPO" merge -q --no-commit side || true
  echo resolved >"$REPO/f"
  git -C "$REPO" add f
  commit --no-edit
  [ "$(field status)" = "committed" ]
  [ "$(git -C "$REPO" rev-list --count --merges -1 HEAD)" -eq 1 ]
}

@test "commit retries once when signing fails, then commits" {
  fake_signer 1
  stage two
  commit -m two
  [ "$(field status)" = "committed" ]
  [ "$(cat "$CALLS")" -eq 2 ]
  [ "$(git -C "$REPO" log -1 --format=%s)" = "two" ]
}

@test "commit gives up after the second signing failure" {
  fake_signer 5
  stage two
  commit -m two
  [ "$status" -eq 0 ]
  [ "$(field status)" = "failed" ]
  [ "$(field sha)" = "null" ]
  [[ "$(field reason)" == *"1Password"* ]]
  [ "$(cat "$CALLS")" -eq 2 ]
  [ "$(git -C "$REPO" log -1 --format=%s)" = "one" ]
  [ ! -e "$LOCK" ]
}

@test "commit does not retry a failing hook" {
  mkdir -p "$REPO/.git/hooks"
  printf '#!/bin/sh\necho x >>"%s"\necho "lint failed" >&2\nexit 1\n' "$CALLS" >"$REPO/.git/hooks/pre-commit"
  chmod +x "$REPO/.git/hooks/pre-commit"
  stage two
  commit -m two
  [ "$(field status)" = "failed" ]
  [[ "$(field reason)" == *"lint failed"* ]]
  [ "$(wc -l <"$CALLS" | tr -d ' ')" -eq 1 ]
}

@test "commit fails with nothing staged" {
  commit -m empty
  [ "$(field status)" = "failed" ]
  [ "$(git -C "$REPO" log -1 --format=%s)" = "one" ]
}

@test "commit waits out a live lock holder and reports busy" {
  sleep 30 &
  local holder=$!
  mkdir -p "$LOCK"
  echo "$holder" >"$LOCK/pid"
  stage two
  BABYSIT_COMMIT_LOCK_WAIT=1 commit -m two
  kill "$holder"
  [ "$(field status)" = "failed" ]
  [ "$(field reason)" = "commit lock busy" ]
  [ "$(cat "$LOCK/pid")" = "$holder" ]
  [ "$(git -C "$REPO" log -1 --format=%s)" = "one" ]
}

@test "commit takes over a lock whose holder died" {
  true &
  local dead=$!
  wait "$dead"
  mkdir -p "$LOCK"
  echo "$dead" >"$LOCK/pid"
  stage two
  BABYSIT_COMMIT_LOCK_WAIT=1 commit -m two
  [ "$(field status)" = "committed" ]
  [ ! -e "$LOCK" ]
}

@test "commit rejects a path that is not a git worktree" {
  run --separate-stderr "$WT_SCRIPT" commit "$BATS_TEST_TMPDIR/nope" -m x
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"not a git worktree"* ]]
}
