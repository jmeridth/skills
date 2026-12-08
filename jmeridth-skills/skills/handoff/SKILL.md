---
name: handoff
description: Write a handoff at the end of a Claude Code context, or read the matching one at the start of a fresh context and continue from its next step. Picks read or write on its own, keyed by topic (an argument, the herdr workspace label, or the git branch). Use when the user says "handoff", "/handoff dispatch", "write a handoff", "read the handoff", "pick up where I left off", or is closing a context and wants to save state.
argument-hint: [read|write] [topic]
---

# Handoff

One command carries work across contexts. At the end of a context it writes a handoff file. At the start of a fresh one it reads the matching handoff, checks it against the repo, and continues.

A script does the deterministic work: topic resolution, slugging, file paths, and matching. It sits at `scripts/handoff-find` under this skill's base directory. Never rebuild its rules by hand.

```bash
FIND=<skill base directory>/scripts/handoff-find
"$FIND" topic                 # herdr workspace label, else git branch; exit 1 if neither
"$FIND" write . <topic>       # path to write today (same-day file reused); creates the folder
"$FIND" read . <topic>        # match on line 1, "older: <path>" after; exit 1 NONE + newest; exit 3 AMBIGUOUS + matches
"$FIND" read .                # no topic: NONE + 3 newest, exit 1
"$FIND" migrate [--apply]     # move old <repo>/ folder handoffs into the flat layout; dry run without --apply
```

Every handoff lives in one flat folder as `YYYY-MM-DD--<repo>--<topic>.md`. Outside a git repository, `<repo>` is the current directory's name. `read` searches every repo: exact topic here, then exact topic elsewhere, then keyword here, then keyword elsewhere. A keyword match finds the topic as whole words, so `skip-draft` matches `feat-skip-draft-review`.

## 1. Parse arguments

- If the first word is exactly `read` or `write`, it forces the mode. The next word is the topic.
- Otherwise the first word, if any, is the topic.
- Ignore any words after the topic, and say so in one line: "Ignoring extra words: ...".

## 2. Pick the mode

If the mode was forced, use it. Otherwise:

- **Read** if this `/handoff` invocation is the first user message in the context. System messages, hook output, and session-start reminders don't count as user messages.
- **Write** in every other case.

Never use the clock for this. A fresh session that sat idle for ten minutes is still a read.

Examples:

- `/clear`, then `/handoff dispatch` as the first message: read.
- An hour of work, then `/handoff`: write.
- An hour of work, then `/handoff read dispatch`: read (forced).

## 3. Resolve the topic

Use the argument if one was given. Otherwise run `"$FIND" topic`.

- On a write, if `topic` exits 1 (herdr label lookup failed, or detached HEAD outside herdr), ask the user for a topic.
- On a read, if `topic` exits 1, run `"$FIND" read .` with no topic. It prints `NONE` and the newest handoffs, and step 5 handles that output.

## 4. Write

1. Run `"$FIND" write . "<topic>"` to get the path. If the file exists, read it first and update it in place. Don't append a second copy.
2. Write the file with this header and these six sections, in this order:

```markdown
# Handoff: <topic> (<YYYY-MM-DD>)

- Topic: <topic>
- herdr workspace: <label, or omit the line outside herdr>
- Branch: <branch, or omit the line outside a git repository>
- Session: <$CLAUDE_CODE_SESSION_ID>
- Written: <ISO 8601 timestamp with offset, from `date -Iseconds`>

## Goal
## Where things stand
## Files involved
## What changed
## What failed and why
## Next step
```

Rules for the content:

- Write it for a fresh context that has none of this conversation. State facts, not references like "as discussed".
- **Files involved:** repo-relative paths, with `path:line` when a line matters.
- **What changed:** commits by short SHA and subject, plus uncommitted changes.
- **What failed and why:** each failure with its cause. Write "Nothing failed." if nothing did. Never drop the section.
- **Next step:** exactly one concrete action that a fresh context can start immediately.
- Every GitHub PR or issue, Linear issue, and Jira issue is a clickable markdown link.
- Never write secrets, tokens, or credential values.

Correct Next step:

```markdown
## Next step
Add the `topic` subcommand to `scripts/handoff-find` and make `tests/handoff/topic.bats` pass.
```

Wrong Next step (vague, several actions, needs this conversation):

```markdown
## Next step
Finish the remaining work we talked about, then clean things up and open a PR.
```

Last, print the path and this line. Do not ask a yes/no question:

> Type `/clear` then `/handoff <topic>` to continue in a fresh context, or close this one.

## 5. Read

1. Run `"$FIND" read . "<topic>"`.
   - **Exit 0:** read the path on line 1. If there are `older:` lines, mention how many in one line.
   - **Exit 1:** the first line is `NONE`. If more paths follow, list them numbered and ask which to read. If none follow, say there are no handoffs and stop.
   - **Exit 2:** report the error and stop.
   - **Exit 3:** the first line is `AMBIGUOUS`. List the paths that follow, numbered, and ask which to read.
   - If no handoff matches and the handoffs folder still has per-repo subfolders, tell the user to run `"$FIND" migrate` to see the plan, then `"$FIND" migrate --apply`.
2. Check for drift against the handoff:
   - The `<repo>` part of the file name, compared to the current repo. A handoff from another repo is drift: name the repo it came from.
   - The current branch, compared to the handoff's Branch.
   - `git status --short`, compared to the uncommitted changes listed under What changed. Uncommitted changes the handoff lists are expected, not drift.
   - `git log --oneline --since=<Written timestamp>` for commits made after the handoff.
   - Each path under Files involved still exists.
   - Whether the Next step already appears to be done.
   - Outside a git repository, skip the branch, status and log checks.
3. **No drift:** state the goal and next step in two lines, then start the next step.
4. **Drift:** list what differs and stop. Don't continue until the user says how to proceed.
