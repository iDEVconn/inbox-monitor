#!/usr/bin/env bash
# Collect new Slack/Jira items for Vladimir via headless Claude (read-only tools only).
# Appends new items to state/pending.jsonl; dedupes against state/seen.txt.
set -euo pipefail
export INBOX_COLLECTOR=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/bin/lib.sh"
STATE="$ROOT/state"
mkdir -p "$STATE"
# shellcheck disable=SC1091
source "$ROOT/config.env" 2>/dev/null || { echo "collect: missing config.env (copy config.env.example)" >&2; exit 1; }
: "${NAME:?}" "${SLACK_ID:?}" "${JIRA_ACCOUNT:?}" "${CLOUD_ID:?}"

# Work window: skip runs outside WORKDAYS (ISO 1=Mon..7=Sun) / WORK_HOURS (start inclusive, end exclusive).
# Set INBOX_FORCE=1 to run anyway.
WORKDAYS="${WORKDAYS:-1 2 3 4 5 6 7}"
WORK_HOURS="${WORK_HOURS:-0-24}"
if [[ "${INBOX_FORCE:-0}" != "1" ]]; then
  _dow="$(date +%u)"; _hour="$((10#$(date +%H)))"
  [[ " $WORKDAYS " == *" $_dow "* ]] || exit 0
  (( _hour >= ${WORK_HOURS%-*} && _hour < ${WORK_HOURS#*-} )) || exit 0
fi
touch "$STATE/seen.txt" "$STATE/pending.jsonl"

im_lock "$STATE/collect.lock.d" || exit 0

SINCE_FILE="$STATE/last_run"
if [[ -f "$SINCE_FILE" ]]; then
  SINCE="$(cat "$SINCE_FILE")"
else
  SINCE="$(im_iso_yesterday)"
fi
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

SEEN="$(tail -n 200 "$STATE/seen.txt" | paste -sd, -)"
PROMPT="$(cat "$ROOT/prompts/collect.md")"
PROMPT="${PROMPT//\{\{SINCE\}\}/$SINCE}"
PROMPT="${PROMPT//\{\{NAME\}\}/$NAME}"
PROMPT="${PROMPT//\{\{SLACK_ID\}\}/$SLACK_ID}"
PROMPT="${PROMPT//\{\{JIRA_ACCOUNT\}\}/$JIRA_ACCOUNT}"
PROMPT="${PROMPT//\{\{CLOUD_ID\}\}/$CLOUD_ID}"
PROMPT="${PROMPT//\{\{TEAMS_UPN\}\}/${TEAMS_UPN:-}}"
PROMPT="${PROMPT//\{\{SEEN\}\}/$SEEN}"

# Read-only allowlist: ToolSearch + Slack/Jira/Teams read/search tools. No send/edit/transition tools.
ALLOWED="ToolSearch,\
mcp__plugin_slack_slack__slack_search_public_and_private,\
mcp__plugin_slack_slack__slack_search_public,\
mcp__plugin_slack_slack__slack_read_channel,\
mcp__plugin_slack_slack__slack_read_thread,\
mcp__plugin_slack_slack__slack_search_users,\
mcp__plugin_atlassian_atlassian__searchJiraIssuesUsingJql,\
mcp__plugin_atlassian_atlassian__getJiraIssue,\
mcp__plugin_atlassian_atlassian__listJiraIssueComments,\
mcp__claude_ai_Atlassian_MCP__searchJiraIssuesUsingJql,\
mcp__claude_ai_Atlassian_MCP__getJiraIssue,\
mcp__claude_ai_Atlassian_MCP__listJiraIssueComments,\
mcp__claude_ai_Microsoft_365__chat_message_search"

OUT="$(cd "$ROOT" && im_timeout 300 claude -p "$PROMPT" \
  --allowedTools "$ALLOWED" --permission-mode dontAsk \
  --settings '{"disableAllHooks":true}' \
  --output-format text < /dev/null)" || { echo "collect: claude failed" >&2; exit 1; }

# Strip accidental code fences, keep the JSON array.
JSON="$(printf '%s\n' "$OUT" | sed -e '/^```/d')"
printf '%s' "$JSON" | jq -e 'type=="array"' >/dev/null || { echo "collect: bad JSON" >&2; exit 1; }

TOTAL="$(jq 'length' <<<"$JSON")"
COUNT=0
while IFS= read -r item; do
  id="$(jq -r '.id' <<<"$item")"
  grep -qxF "$id" "$STATE/seen.txt" && continue
  echo "$id" >> "$STATE/seen.txt"
  jq -c '. + {shown:false}' <<<"$item" >> "$STATE/pending.jsonl"
  COUNT=$((COUNT + 1))
  if [[ "$(jq -r '.urgency' <<<"$item")" == "high" ]]; then
    im_notify "Inbox: $(jq -r '.ref' <<<"$item")" "$(jq -r '.from + ": " + .gist' <<<"$item")"
  fi
done < <(jq -c -L "$ROOT/bin" 'include "sanitize"; .[] | normalize' <<<"$JSON")

echo "$NOW" > "$SINCE_FILE"
echo "collect: $COUNT new item(s) (of $TOTAL returned; invalid items dropped by sanitize.jq)"
