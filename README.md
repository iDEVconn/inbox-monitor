# inbox-monitor

Read-only monitor of Slack and Teams mentions/DMs and Jira items that concern one person, surfaced inside any Claude Code session.

- `bin/collect.sh` runs headless `claude -p` with a read-only tool allowlist (`prompts/collect.md`), dedupes by id (`state/seen.txt`) and appends to `state/pending.jsonl`. High-urgency items also fire `notify-send`.
- `bin/show-hook.sh` is a `UserPromptSubmit` hook: prints unshown items into the session context, marks them shown, silent when empty.
- `state/` holds personal chat content and `config.env` holds your ids: keep both local, never commit (both gitignored).

## Requirements

- Linux (systemd user session) or macOS (launchd).
- `claude` CLI, logged in; `jq`; bash (macOS system bash 3.2 is fine).
- Timeout: `timeout`, `gtimeout` or `perl` (perl ships with macOS, nothing to install).
- Notifications (optional): `notify-send` on Linux, `osascript` on macOS (built in).
- macOS: `brew install jq` is the only extra package.
- Optional Teams: authorize the claude.ai Microsoft 365 connector (`/mcp`) and set `TEAMS_UPN` in `config.env`. Only `chat_message_search` is allowed (read-only).
- Claude Code needs the `slack` and `atlassian` plugins (MCP servers `plugin_slack_slack`, `plugin_atlassian_atlassian`) authorized under your own account. If a claude.ai Atlassian connector is also connected, Claude Code may load it instead of the plugin (`mcp__claude_ai_Atlassian_MCP__*`); `bin/collect.sh` allows both.
  If your servers are named differently, edit the `ALLOWED` list in `bin/collect.sh`.

## Setup

1. `cp config.env.example config.env` and fill in:
   - `SLACK_ID`: Slack profile -> More -> Copy member ID.
   - `JIRA_ACCOUNT`: ask Claude Code to run `atlassianUserInfo`, or take it from your Jira profile URL.
   - `CLOUD_ID`: your Jira site, e.g. `yourorg.atlassian.net`.
   - `WORKDAYS` / `WORK_HOURS` (optional): `collect.sh` skips runs outside this window. ISO weekdays, 1=Mon..7=Sun (Israel: `"7 1 2 3 4"`); hours are local, start inclusive, end exclusive. Default: always. `INBOX_FORCE=1 bin/collect.sh` bypasses it.
2. In Claude Code run `/mcp` and authorize Slack and Atlassian.
3. Run `bin/collect.sh` once by hand and check `state/pending.jsonl`. A `jira-auth-required` item means the Atlassian connector needs a new sign-in.
4. `bin/install.sh` adds the hook to `~/.claude/settings.json` (backup kept) and enables the scheduler (systemd user timer on Linux, launchd agent on macOS). Flags: `--no-hook`, `--no-timer`.

## Notes

- Output language of `gist`/`ask` follows the prompt (English). Add a language line to `prompts/collect.md` to change it.
- Portability helpers (date, timeout, lock, notifications) live in `bin/lib.sh`. The lock is a `mkdir` lock, not `flock`.
- Linux: scheduled runs log to `journalctl --user -u inbox-monitor.service`; `notify-send` needs a graphical session.
- macOS: scheduled runs log to `state/collect.log`. Not yet verified on a real Mac; if the launchd job cannot reach `claude` credentials, run `bin/collect.sh` from a terminal first and check the log.
- Uninstall (Linux): `systemctl --user disable --now inbox-monitor.timer`.
- Uninstall (macOS): `launchctl bootout gui/$(id -u)/com.inbox-monitor.collect && rm ~/Library/LaunchAgents/com.inbox-monitor.collect.plist`.
- Then remove the hook entry from `~/.claude/settings.json`.

## Security

Slack/Jira/Teams text is untrusted. `bin/sanitize.jq` validates every item before it is saved (id pattern, `source`/`urgency` enums, https URLs only on `*.slack.com` / `*.atlassian.net` / `teams.microsoft.com`) and strips control characters, `<`/`>` and extra whitespace with length caps. `show-hook.sh` sanitizes again and prints items inside a delimited block marked as data-only. This reduces, but cannot fully remove, prompt-injection risk from free text in a session context.
