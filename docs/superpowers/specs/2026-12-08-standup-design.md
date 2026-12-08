# standup skill design

## Intent

One command, `/standup`, writes a daily standup from the work Claude Code already recorded. It reads handoff files and open Claude Code sessions, then writes two answers: what I worked on yesterday, and what I'm working on today. The text reads like a person wrote it for teammates, not like instructions to Claude.

## Goals

- Cover the last business day without the user listing anything.
- Group work by project, with links to every PR and issue.
- Stage the answer where the user posts standups, or show it in chat.

## Non-goals

- Sending anything. The skill drafts. The user sends.
- Holiday calendars. `since` covers the odd day.
- Pulling activity from GitHub, Linear, or calendars. Handoffs and sessions are the sources.
- Writing a blockers answer.

## Anti-goals

- Posting a standup the user hasn't read.
- Reporting today's work as yesterday's.
- Mentioning a topic the user excluded.

## Usage

```
/standup [today] [since YYYY-MM-DD]
```

- `/standup`: the "yesterday" answer.
- `/standup today`: the "today" answer.
- `/standup since 2026-12-03`: the "yesterday" answer with the window starting that day.

## Window

All times are local.

- Monday: from Friday 00:00 to today 00:00. Weekend work counts.
- Tuesday to Friday: from yesterday 00:00 to today 00:00.
- Saturday and Sunday: from Friday 00:00 to today 00:00.
- `since <date>` overrides the start. The end stays today 00:00.

File modification time decides whether a handoff is in the window, not the date in its filename. A handoff created days ago and updated yesterday counts.

## Sources

1. **Handoffs in the window.** Every file in `~/.claude/handoffs/` whose modification time falls in the window. The model reads each one whole. Handoff formats vary, so the script does not parse sections.
2. **Handoffs written today.** These update the status of yesterday's work, for example a PR that merged this morning. The "yesterday" answer uses them for status only. The "today" answer uses their open items and next steps.
3. **Open sessions.** Each `~/.claude/sessions/<pid>.json` whose pid is alive names a session ID and working directory. The script finds the matching transcript under `~/.claude/projects/` and prints the user prompts typed from the window start to now. Transcript timestamps are UTC, so the script converts them before comparing. This reads Claude Code internals. An unreadable session or transcript file prints a note on stderr and is skipped. A missing sessions folder is skipped silently.

The current session is skipped.

## Config

The skill reads a `standup` section from `~/.config/jmeridth-skills/config.yaml`, the file `reassess` and `pr` already use.

```yaml
standup:
  slack:
    channel: C0123456789   # channel or DM ID; optional
  exclude: [some-topic]    # optional
```

- No file, or no `standup.slack.channel`: the answer goes in chat for the user to paste anywhere.
- `standup.slack.channel` set: the skill creates a Slack draft there, as a top-level message, never a thread reply. It also shows the text in chat.
- `exclude`: the script drops handoffs whose repo or topic matches a word in the list. The model gets the list too and leaves out any mention of those topics inside other handoffs.

## One draft slot

Slack allows one attached draft per channel. A standup bot asks its questions one at a time. So each invocation stages one answer: `/standup` for yesterday, then `/standup today` after the user sends the first. If a draft already exists (`attached_draft_exists`), the skill shows the text in chat and tells the user to send or delete the existing draft.

## Answer format

- One bold heading per project, with its issue or project link.
- Two to four bullets per project, past tense for yesterday and present tense for today.
- Every PR and issue is a markdown link.
- A final "Reviews and other" group for small items.
- No "Yesterday" heading. The bot's question supplies it.
- First person, implied. "Opened owner/repo#123", not "Jason opened" or "I asked Claude to".

## Script

`scripts/standup-gather` does the deterministic work and prints plain sections the model reads:

```
window: <start ISO> <end ISO>
config: channel=<id or none> exclude=<words>
== handoffs (window)
<path>
== handoffs (today)
<path>
== sessions
<session id> <cwd>
  <local timestamp> <prompt, first 200 chars>
```

Flag: `--since YYYY-MM-DD`. The script always prints both handoff sections and the session prompts from the window start to now. The mode (`today` or not) only changes how the model uses them. `STANDUP_NOW` (ISO timestamp) fixes the clock for tests.

Exit codes: 0 success, 2 usage error, 3 config error. Zero handoffs and zero sessions is still exit 0, and the model says there's nothing to report.

## Testing

bats tests under `tests/standup/`, run by `just test`:

- Window: Monday reaches Friday, Tuesday reaches Monday, Saturday reaches Friday, `--since` overrides.
- Handoffs: modification time decides, not filename; today's files land in the today section; `exclude` drops matches.
- Sessions: dead pids are skipped; prompts outside the window are dropped; UTC timestamps convert to local; a broken session file is skipped with a stderr note.
- Config: missing file, missing section, and a malformed file (exit 3).

## Plugin version

Bump `jmeridth-skills/.claude-plugin/plugin.json` from 0.1.32 to 0.1.33.
