# handoff skill design

## Intent

One command, `/handoff`, carries work across Claude Code contexts. At the end of a context it writes a handoff file. At the start of a fresh one it reads the right handoff and continues. The user usually writes a handoff right before closing a context, so the write must be fast and must not assume the user wants to keep going.

## Goals

- Pick read or write automatically, with an explicit override.
- Find the right handoff when several agents (herdr workspaces) share one repo.
- Capture enough state that a fresh context can continue without asking questions.

## Non-goals

- Running `/clear`. Claude can't invoke built-in commands. The skill tells the user to type it.
- Auto-loading handoffs on session start (that would be a hook, not a skill).
- Sharing handoffs across machines.

## Anti-goals

- Writing an empty handoff over a real one because the mode was guessed wrong.
- Loading another agent's handoff because it was the newest file.

## Usage

```
/handoff [read|write] [topic]
```

- `/handoff`: auto mode, topic from context.
- `/handoff dispatch`: auto mode, topic `dispatch`.
- `/handoff read dispatch`, `/handoff write dispatch`: forced mode.

A first word of exactly `read` or `write` sets the mode. The next word, if present, is the topic.

## Mode detection

If `/handoff` is the first user message in this context, it reads. Otherwise it writes. The model judges this from the conversation, not the clock. That avoids writing an empty handoff when a fresh session sat idle, and it doesn't depend on the session ID rotating after `/clear`.

## Topic key

The first one available wins:

1. The topic word passed in.
2. The herdr workspace label (`$HERDR_WORKSPACE_ID`, then `herdr workspace get`).
3. The current git branch, used only outside herdr.

Several herdr workspaces can share a repo and branch. The workspace label keeps their handoffs apart, which the branch can't.

## Storage

- Directory: `~/.claude/handoffs/<repo>/`, where `<repo>` is the git toplevel directory name.
- Filename: `YYYY-MM-DD-<slug>.md`. The slug is the topic, lowercased, with runs of non-alphanumerics turned into `-`.
- A second write with the same slug on the same day updates that file instead of creating a new one.
- The header records the topic, herdr label, branch, session ID, and timestamp.

## Write

Sections, in order:

1. Goal
2. Where things stand
3. Files involved
4. What changed
5. What failed and why
6. Next step (one concrete action)

GitHub, Linear, and Jira references are clickable links. After writing, it prints the path and asks: "Type `/clear` then `/handoff <topic>` to continue in a fresh context, or close this one." The default assumption is that the user is closing.

## Read

1. Find the handoff (matching below).
2. Read it.
3. Check drift: `git status`, `git log` since the handoff timestamp, and the files it lists.
4. If nothing drifted, start the next step. If something did (new commits, the next step already done, files missing), stop and report the difference.

## Matching

- A topic matches a file when the slug equals the filename's topic segment (the part after `YYYY-MM-DD-`). The match is exact, so `dispatch` does not match `dispatcher` or `dispatch-v2`.
- If several dated files match, the newest wins, and the older ones are listed.
- If nothing matches, show the 3 newest handoffs in the repo directory and ask which one to read.

## Approaches

- **A. SKILL.md plus a helper script, with bats tests (picked).** `scripts/handoff-find` handles slugging, the directory path, exact matching, newest-wins, and the same-day write path. The model does the judgment work: mode, content, drift, and continuing. The branch and slug logic stays deterministic and tested. This mirrors `reassess`.
- **B. SKILL.md only.** Faster to write, but the model rebuilds the matching on every run and can't be tested.
- **SessionStart hook.** Rejected: it's harness config, and it would fire in contexts that don't want a read.

## Script contract (`handoff-find`)

```
handoff-find read  <repo-dir> <topic>   # prints matching path, or "NONE" plus up to 3 newest paths
handoff-find write <repo-dir> <topic>   # prints the path to write (existing same-day file or new one)
handoff-find topic                      # prints the resolved topic key (herdr label, else branch)
```

Exit codes: 0 found, 1 no match, 2 usage error.

## Testing

`tests/handoff/*.bats`, with a fake `herdr` on `PATH` (the same pattern as `tests/reassess/bin`). Cases:

- slugging, including `/`, spaces, and mixed case
- exact match versus prefix and suffix near-misses
- newest wins among several dates
- no match falls back to the newest 3
- a same-day write reuses the existing file
- topic resolution: herdr label, then branch, then a detached HEAD
- `just test` runs both suites

## Release

Add `jmeridth-skills/skills/handoff/` and bump the plugin version. `main` is at 0.1.27, and `feat/review-speed` also bumps the version, so the bump depends on which branch merges first.

## Left to the builder

- Exact wording of the SKILL.md prompts.
- How the filler-free argument parsing handles extra words (proposal: ignore anything past the topic word and say so).
