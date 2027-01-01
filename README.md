# jmeridth/skills

Jason Meridth's personal [Claude Code](https://docs.claude.com/en/docs/claude-code) marketplace.

This repo is a Claude Code plugin marketplace named `jmeridth`. It ships a single
plugin, `jmeridth-skills`, bundling the skills I use across my projects for git,
GitHub, Go, code review, and day-to-day productivity.

## Install

Add the marketplace, then install the plugin.

From inside Claude Code:

```
/plugin marketplace add jmeridth/skills
/plugin install jmeridth-skills@jmeridth
```

Or from your shell:

```bash
claude plugins marketplace add jmeridth/skills
claude plugins install jmeridth-skills@jmeridth
```

Once installed, the skills are available in every repo you work in. Claude invokes
them automatically when a task matches a skill's description, or you can call one
directly by name (for example `/commit`).

## Update

```bash
claude plugins marketplace update jmeridth
```

New and changed skills arrive with the update. No per-repo setup is required.

## Skills

| Skill | What it does |
| --- | --- |
| `commit` | Create a meaningful git commit message based on the current changes. |
| `pr` | Open a pull request: gather context, draft and copyedit a short description, set the assignee, and add the `pr-labels` from `~/.config/jmeridth-skills/config.yaml` that exist on the repo. |
| `pr-comments` | Fetch, assess, and address PR review comments, then reply and resolve threads. |
| `review` | Review a PR or the current feature branch with a multi-model, verification-first workflow. |
| `reassess` | Scan open PRs for new comments on yours, stale reviews, and PRs awaiting review, and list PRs you reviewed that merged or closed in the last 3 days. `reassess refresh` covers every org and repo in `~/.config/jmeridth-skills/config.yaml`. `reassess babysit` drives your own open PRs to ready to merge unattended: it merges the base on conflicts, fixes failing CI, and handles trusted review comments, and it never merges. `reassess dedupe` also sweeps issues for duplicates through `issue-dedupe`, in repos with PR activity that run; `reassess dedupe all refresh` sweeps every configured repo. |
| `issue-dedupe` | Sweep a repo's open issues for duplicates: close the newer one in favor of the older, ask a good PR on the duplicate to retarget, and ping only on judgment calls (maintainer issues, partial or cross-repo overlap, conflicting PRs or claims). `reassess dedupe` delegates to it. |
| `triage` | Triage a repo's private security advisories: check each one against the default branch (fixed, released, already public, duplicate, right severity) and propose publishing, closing, or a private-fork fix. Every advisory change waits for the operator's yes. `reassess` runs its read-only scan on every run, pings on new, changed, or aging advisories, and warns reviews about the embargo; `--no-advisories` turns it off. |
| `repo-reset` | Pull latest main, switch to it, then clean up merged branches and worktrees. |
| `handoff` | Write a handoff when closing a context, or read the matching one in a fresh context and continue. `/handoff <topic>` matches by topic; with no topic it uses the herdr workspace label or the git branch. Handoffs share one folder as `YYYY-MM-DD--<repo>--<topic>.md`, and a read searches every repo by exact topic, then by keyword. |
| `standup` | Draft a standup from recent handoffs and open Claude Code sessions, grouped by project with links. `/standup` covers the last business day, `/standup today` covers today, and `since YYYY-MM-DD` moves the window start. Set `standup.slack.channel` in `~/.config/jmeridth-skills/config.yaml` to stage a Slack draft. It never sends. |
| `gha-standards` | GitHub Actions workflow standards: security hardening, permissions, conventions. |
| `go-standards` | Go coding standards: syntax preferences, libraries, code quality, package design, testing. |
| `go-security-review` | Security-focused differential review of Go changes with regression test generation. |
| `skill-authoring` | Enforce the agentskills.io specification when creating or auditing skills. |
| `obsidian-daily` | Summarize recent work into today's Obsidian daily note without duplicating. |
| `humanize-comments` | Rewrite review, doc, and issue comments so they read short and plain, with direct asks when I hold the decision. |
| `writing-clearly-and-concisely` | Apply Strunk's rules for clear prose and flag common AI writing patterns. |

## Releasing

Claude Code caches plugins by version, so users only receive changes that come with a version bump.

- Any PR that changes `jmeridth-skills/` or `.claude-plugin/marketplace.json` must bump `version` in `jmeridth-skills/.claude-plugin/plugin.json`. The `version-check` workflow enforces this.
- The auto-labeler adds the `release` label to those PRs, and merging one publishes a release automatically.
- CI, docs, and other repo changes never trigger a release.

## Uninstall

```bash
claude plugins uninstall jmeridth-skills@jmeridth
claude plugins marketplace remove jmeridth
```

## License

[MIT](LICENSE)
