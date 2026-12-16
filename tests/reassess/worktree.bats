#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

WT_SCRIPT="$BATS_TEST_DIRNAME/../../jmeridth-skills/skills/reassess/scripts/babysit-worktree"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
  # Keep the user's signing config and hooks out of the fixture repos.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

  ORIGIN="$BATS_TEST_TMPDIR/remotes/o/r.git"
  SEED="$BATS_TEST_TMPDIR/seed"
  CLONE="$BATS_TEST_TMPDIR/code/r"
  git init -q --bare -b main "$ORIGIN"
  git init -q -b main "$SEED"
  git -C "$SEED" remote add origin "$ORIGIN"
  echo one >"$SEED/f"
  git -C "$SEED" add f
  git -C "$SEED" commit -q -m one
  git -C "$SEED" push -q origin main
  git -C "$SEED" checkout -q -b feat
  echo feat >>"$SEED/f"
  git -C "$SEED" commit -q -am feat
  git -C "$SEED" push -q origin feat
  mkdir -p "$BATS_TEST_TMPDIR/code"
  git clone -q "$ORIGIN" "$CLONE"
  CLONE_REAL=$(cd "$CLONE" && pwd -P)
  WT="$XDG_STATE_HOME/jmeridth-skills/babysit/o/r/1"
}

# push_feat <line>: add a commit to feat on the origin.
push_feat() {
  echo "$1" >>"$SEED/f"
  git -C "$SEED" commit -q -am "$1"
  git -C "$SEED" push -q origin feat
}

prepare() {
  run --separate-stderr "$WT_SCRIPT" prepare "$CLONE" origin "${1-origin}" o/r 1 "${2:-feat}"
}

remove() {
  run --separate-stderr "$WT_SCRIPT" remove "$CLONE" o/r 1
}

field() {
  jq -r ".$1" <<<"$output"
}

# git_shim <sh-line>: put a git wrapper first on PATH that runs the line, then
# the real git.
git_shim() {
  local real
  real=$(command -v git)
  mkdir -p "$BATS_TEST_TMPDIR/gitbin"
  printf '#!/bin/sh\n%s\nexec "%s" "$@"\n' "$1" "$real" >"$BATS_TEST_TMPDIR/gitbin/git"
  chmod +x "$BATS_TEST_TMPDIR/gitbin/git"
  PATH="$BATS_TEST_TMPDIR/gitbin:$PATH"
}

@test "prepare creates a detached worktree at the remote head" {
  prepare
  [ "$status" -eq 0 ]
  [ "$(wc -l <<<"$output")" -eq 1 ]
  [ "$(field status)" = "ready" ]
  [ "$(field path)" = "$WT" ]
  [ "$(field push_remote)" = "origin" ]
  [ "$(field push_ref)" = "refs/heads/feat" ]
  [ "$(field checkout)" = "null" ]
  [ "$(field reason)" = "" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$SEED" rev-parse feat)" ]
  run ! git -C "$WT" symbolic-ref -q HEAD
}

@test "prepare is ready when my checkout of the branch is clean and pushed" {
  git -C "$CLONE" checkout -q feat
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "ready" ]
  [ "$(field checkout)" = "$CLONE_REAL" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$SEED" rev-parse feat)" ]
}

@test "prepare finds my checkout in another worktree" {
  git -C "$CLONE" worktree add -q "$BATS_TEST_TMPDIR/mine" feat
  echo wip >>"$BATS_TEST_TMPDIR/mine/f"
  prepare
  [ "$(field status)" = "busy" ]
  [ "$(field checkout)" = "$(cd "$BATS_TEST_TMPDIR/mine" && pwd -P)" ]
}

@test "prepare is busy when my checkout is dirty" {
  git -C "$CLONE" checkout -q feat
  echo wip >>"$CLONE/f"
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "busy" ]
  [ "$(field checkout)" = "$CLONE_REAL" ]
  [ "$(field path)" = "null" ]
  [ "$(field reason)" != "" ]
  [ ! -e "$WT" ]
  [ "$(tail -n1 "$CLONE/f")" = "wip" ]
}

@test "prepare is busy when my branch has unpushed commits" {
  git -C "$CLONE" checkout -q feat
  echo local >>"$CLONE/f"
  git -C "$CLONE" commit -q -am local
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "busy" ]
  [ "$(field checkout)" = "$CLONE_REAL" ]
  [ ! -e "$WT" ]
}

@test "prepare is busy when my local branch has unpushed commits but is not checked out" {
  git -C "$CLONE" checkout -q feat
  echo local >>"$CLONE/f"
  git -C "$CLONE" commit -q -am local
  git -C "$CLONE" checkout -q main
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "busy" ]
  [ "$(field reason)" = "local branch has unpushed commits (not checked out)" ]
  [ "$(field checkout)" = "$CLONE" ]
  [ "$(field path)" = "null" ]
  [ ! -e "$WT" ]
}

@test "prepare is ready when my local branch is pushed but not checked out" {
  git -C "$CLONE" checkout -q feat
  git -C "$CLONE" checkout -q main
  push_feat two
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "ready" ]
}

@test "status checks on my checkout take no optional locks" {
  git -C "$CLONE" checkout -q feat
  # shellcheck disable=SC2016 # the wrapper expands $* when it runs
  git_shim 'case " $* " in *" status "*) case " $* " in *" --no-optional-locks "*) ;; *) echo "status without --no-optional-locks" >&2; exit 97 ;; esac ;; esac'
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "ready" ]
}

@test "prepare reuses a clean leftover worktree and moves it to the new head" {
  prepare
  [ "$(field status)" = "ready" ]
  push_feat two
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "ready" ]
  [ "$(field path)" = "$WT" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$SEED" rev-parse feat)" ]
  run ! git -C "$WT" symbolic-ref -q HEAD
}

@test "prepare reports dirty_leftover and leaves the files alone" {
  prepare
  before=$(git -C "$WT" rev-parse HEAD)
  echo scratch >>"$WT/f"
  push_feat two
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "dirty_leftover" ]
  [ "$(field path)" = "$WT" ]
  [ "$(tail -n1 "$WT/f")" = "scratch" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$before" ]
}

@test "prepare reports dirty_leftover for unpushed commits in the worktree" {
  prepare
  echo babysat >>"$WT/f"
  git -C "$WT" commit -q -am babysat
  sha=$(git -C "$WT" rev-parse HEAD)
  prepare
  [ "$(field status)" = "dirty_leftover" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$sha" ]
}

@test "prepare reports dirty_leftover when the path is not a worktree" {
  mkdir -p "$WT"
  echo keep >"$WT/notes"
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "dirty_leftover" ]
  [ "$(cat "$WT/notes")" = "keep" ]
}

@test "prepare skips with no remote for head repo" {
  prepare ""
  [ "$status" -eq 0 ]
  [ "$(field status)" = "skipped" ]
  [ "$(field reason)" = "no remote for head repo" ]
  [ "$(field path)" = "null" ]
  [ ! -e "$WT" ]
  prepare null
  [ "$(field reason)" = "no remote for head repo" ]
}

@test "prepare skips when the head branch no longer exists, leaving no worktree" {
  git -C "$SEED" push -q origin --delete feat
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "skipped" ]
  [ "$(field reason)" = "head fetch failed" ]
  [ ! -e "$WT" ]
}

@test "remove deletes a clean worktree and leaves a dirty one" {
  prepare
  remove
  [ "$status" -eq 0 ]
  [ "$(field status)" = "removed" ]
  [ ! -e "$WT" ]
  run ! grep -q "babysit" <(git -C "$CLONE" worktree list --porcelain)
  remove
  [ "$(field status)" = "absent" ]

  prepare
  echo scratch >>"$WT/f"
  remove
  [ "$status" -eq 0 ]
  [ "$(field status)" = "dirty_leftover" ]
  [ "$(tail -n1 "$WT/f")" = "scratch" ]
}

@test "remove keeps a worktree with unpushed commits" {
  prepare
  echo babysat >>"$WT/f"
  git -C "$WT" commit -q -am babysat
  remove
  [ "$(field status)" = "dirty_leftover" ]
  [ -e "$WT/f" ]
}

@test "the clone's own branch and working tree are never changed" {
  echo wip >>"$CLONE/f"
  before=$(git -C "$CLONE" rev-parse HEAD)
  prepare
  [ "$(field status)" = "ready" ]
  [ "$(git -C "$CLONE" branch --show-current)" = "main" ]
  [ "$(git -C "$CLONE" rev-parse HEAD)" = "$before" ]
  [ "$(tail -n1 "$CLONE/f")" = "wip" ]
  remove
  [ "$(git -C "$CLONE" branch --show-current)" = "main" ]
  [ "$(tail -n1 "$CLONE/f")" = "wip" ]

  # A clean checkout of feat falls behind instead of being moved.
  git -C "$CLONE" checkout -q -- f
  git -C "$CLONE" checkout -q feat
  feat_before=$(git -C "$CLONE" rev-parse HEAD)
  push_feat two
  prepare
  [ "$(field status)" = "ready" ]
  [ "$(git -C "$CLONE" branch --show-current)" = "feat" ]
  [ "$(git -C "$CLONE" rev-parse HEAD)" = "$feat_before" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$SEED" rev-parse feat)" ]
}

@test "prepare is busy when my checkout of the branch is mid-rebase" {
  git -C "$CLONE" checkout -q feat
  # An exec step that fails stops the rebase with a clean, detached tree.
  run git -C "$CLONE" rebase -q --force-rebase --exec false main
  [ "$status" -ne 0 ]
  git -C "$CLONE" worktree list --porcelain | grep -qx detached
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "busy" ]
  [ "$(field checkout)" = "$CLONE_REAL" ]
  [ "$(field reason)" = "checkout has a rebase in progress" ]
  [ ! -e "$WT" ]
}

@test "prepare is busy when my checkout of the branch is mid-bisect" {
  git -C "$CLONE" checkout -q feat
  git -C "$CLONE" bisect start feat main >/dev/null
  prepare
  [ "$(field status)" = "busy" ]
  [ "$(field checkout)" = "$CLONE_REAL" ]
  [ "$(field reason)" = "checkout has a bisect in progress" ]
}

@test "prepare keeps a deleted worktree that held unpushed commits" {
  prepare
  echo babysat >>"$WT/f"
  git -C "$WT" commit -q -am babysat
  sha=$(git -C "$WT" rev-parse HEAD)
  rm -rf "$WT"
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "dirty_leftover" ]
  [ "$(field reason)" = "deleted worktree has unpushed commits" ]
  [ ! -e "$WT" ]
  git -C "$CLONE" worktree list --porcelain | grep -qx "HEAD $sha"
}

@test "prepare re-adds a deleted worktree that held nothing unpushed" {
  prepare
  rm -rf "$WT"
  prepare
  [ "$(field status)" = "ready" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$SEED" rev-parse feat)" ]
}

@test "a rev-list failure counts as unpushed commits" {
  prepare
  # shellcheck disable=SC2016 # the wrapper expands $* when it runs
  git_shim 'case " $* " in *" rev-list "*) exit 128 ;; esac'
  prepare
  [ "$(field status)" = "dirty_leftover" ]
  [ "$(field reason)" = "worktree has unpushed commits" ]
  remove
  [ "$(field status)" = "dirty_leftover" ]
  [ -e "$WT/f" ]
}

# force_push_feat: rewrite the tip of feat on the origin.
force_push_feat() {
  echo rewritten >>"$SEED/f"
  git -C "$SEED" commit -q --amend -am rewritten
  git -C "$SEED" push -q -f origin feat
}

@test "after a force-push a clean leftover worktree is reused" {
  prepare
  old=$(git -C "$WT" rev-parse HEAD)
  force_push_feat
  run ! git -C "$SEED" merge-base --is-ancestor "$old" feat
  prepare
  [ "$status" -eq 0 ]
  [ "$(field status)" = "ready" ]
  [ "$(git -C "$WT" rev-parse HEAD)" = "$(git -C "$SEED" rev-parse feat)" ]
}

@test "after a force-push a clean leftover worktree is removed" {
  prepare
  force_push_feat
  git -C "$CLONE" fetch -q origin
  remove
  [ "$status" -eq 0 ]
  [ "$(field status)" = "removed" ]
  [ ! -e "$WT" ]
}

@test "checkout hooks do not run" {
  printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$BATS_TEST_TMPDIR" >"$CLONE/.git/hooks/post-checkout"
  chmod +x "$CLONE/.git/hooks/post-checkout"
  prepare
  push_feat two
  prepare
  [ "$(field status)" = "ready" ]
  [ ! -e "$BATS_TEST_TMPDIR/hook-ran" ]
}

@test "the fetch runs ssh in batch mode" {
  git_shim "echo \"ssh=\${GIT_SSH_COMMAND-unset} \$*\" >>\"$BATS_TEST_TMPDIR/git.log\""
  unset GIT_SSH_COMMAND
  prepare
  grep -q 'ssh=ssh -o BatchMode=yes .*fetch' "$BATS_TEST_TMPDIR/git.log"
}

@test "bad arguments exit 1" {
  run --separate-stderr "$WT_SCRIPT" prepare "$CLONE" origin origin o/r 1
  [ "$status" -eq 1 ]
  run --separate-stderr "$WT_SCRIPT" prepare "$CLONE" origin origin ../r 1 feat
  [ "$status" -eq 1 ]
  run --separate-stderr "$WT_SCRIPT" prepare "$CLONE" origin origin o/r x1 feat
  [ "$status" -eq 1 ]
  run --separate-stderr "$WT_SCRIPT" prepare "$CLONE" origin origin o/r 1 "bad..ref"
  [ "$status" -eq 1 ]
  run --separate-stderr "$WT_SCRIPT" remove "$CLONE" o/r
  [ "$status" -eq 1 ]
  run --separate-stderr "$WT_SCRIPT" bogus
  [ "$status" -eq 1 ]
  run --separate-stderr "$WT_SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *Usage* ]]
}
