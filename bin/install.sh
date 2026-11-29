#!/usr/bin/env bash
# Install inbox-monitor for the current user: checks deps/config, adds the UserPromptSubmit hook
# to ~/.claude/settings.json (backup first, idempotent) and a scheduler for collect.sh
# (systemd user timer on Linux, launchd agent on macOS).
# Usage: bin/install.sh [--no-hook] [--no-timer]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/bin/lib.sh"
OS="$(im_os)"

DO_HOOK=1; DO_TIMER=1
for a in "$@"; do
  case "$a" in
    --no-hook) DO_HOOK=0 ;;
    --no-timer) DO_TIMER=0 ;;
    *) echo "unknown arg: $a" >&2; exit 2 ;;
  esac
done

missing=0
for c in claude jq; do
  command -v "$c" >/dev/null || { echo "missing dependency: $c" >&2; missing=1; }
done
[[ "$OS" != "other" ]] || { echo "unsupported OS (Linux and macOS only)" >&2; missing=1; }
if ! command -v timeout >/dev/null && ! command -v gtimeout >/dev/null && ! command -v perl >/dev/null; then
  echo "missing dependency: timeout (or gtimeout / perl)" >&2; missing=1
fi
if ! command -v notify-send >/dev/null && ! command -v osascript >/dev/null; then
  echo "warning: no notify-send/osascript, desktop notifications disabled" >&2
fi
[[ $missing -eq 0 ]] || exit 1

if [[ ! -f "$ROOT/config.env" ]]; then
  echo "config.env not found. Run: cp config.env.example config.env && \$EDITOR config.env" >&2
  exit 1
fi
# shellcheck disable=SC1091
source "$ROOT/config.env"
: "${NAME:?}" "${SLACK_ID:?}" "${JIRA_ACCOUNT:?}" "${CLOUD_ID:?}"
INTERVAL_MIN="${INTERVAL_MIN:-15}"
mkdir -p "$ROOT/state"
chmod 700 "$ROOT/state"
chmod 600 "$ROOT/config.env"

if [[ $DO_HOOK -eq 1 ]]; then
  SETTINGS="$HOME/.claude/settings.json"
  CMD="$ROOT/bin/show-hook.sh"
  mkdir -p "$HOME/.claude"
  [[ -f "$SETTINGS" ]] || echo '{}' > "$SETTINGS"
  if jq -e --arg c "$CMD" '[.hooks.UserPromptSubmit[]?.hooks[]?.command] | index($c)' "$SETTINGS" >/dev/null; then
    echo "hook already present in $SETTINGS"
  else
    cp "$SETTINGS" "$SETTINGS.bak.inbox-monitor"
    TMP="$(mktemp)"
    jq --arg c "$CMD" '.hooks.UserPromptSubmit = ((.hooks.UserPromptSubmit // []) + [{"hooks":[{"type":"command","command":$c}]}])' \
      "$SETTINGS" > "$TMP" && mv "$TMP" "$SETTINGS"
    echo "hook added to $SETTINGS (backup: $SETTINGS.bak.inbox-monitor)"
  fi
fi

# PATH baked into the scheduled job (schedulers start with a minimal PATH).
JOB_PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin"

if [[ $DO_TIMER -eq 1 && "$OS" == "linux" ]]; then
  command -v systemctl >/dev/null || { echo "systemctl not found; schedule bin/collect.sh via cron instead" >&2; exit 1; }
  UNITS="$HOME/.config/systemd/user"
  mkdir -p "$UNITS"
  cat > "$UNITS/inbox-monitor.service" <<EOF
[Unit]
Description=inbox-monitor collector

[Service]
Type=oneshot
ExecStart=$ROOT/bin/collect.sh
Environment=PATH=$JOB_PATH
EOF
  cat > "$UNITS/inbox-monitor.timer" <<EOF
[Unit]
Description=Run inbox-monitor collector every ${INTERVAL_MIN} min

[Timer]
OnBootSec=2min
OnUnitActiveSec=${INTERVAL_MIN}min
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now inbox-monitor.timer
  echo "timer enabled: every ${INTERVAL_MIN} min (systemctl --user list-timers inbox-monitor.timer)"
  echo "note: notify-send from a timer needs a graphical session; logs: journalctl --user -u inbox-monitor.service"
fi

if [[ $DO_TIMER -eq 1 && "$OS" == "mac" ]]; then
  LABEL="com.inbox-monitor.collect"
  PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$ROOT/bin/collect.sh</string></array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$JOB_PATH</string></dict>
  <key>StartInterval</key><integer>$((INTERVAL_MIN * 60))</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>$ROOT/state/collect.log</string>
  <key>StandardErrorPath</key><string>$ROOT/state/collect.log</string>
</dict>
</plist>
EOF
  DOMAIN="gui/$(id -u)"
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  launchctl bootstrap "$DOMAIN" "$PLIST"
  echo "launchd agent loaded: every ${INTERVAL_MIN} min (launchctl print $DOMAIN/$LABEL); log: $ROOT/state/collect.log"
  echo "note: claude must be logged in so a launchd job can read its credentials; check state/collect.log after the first run"
fi

echo
echo "Next: authorize the Slack and Atlassian connectors in Claude Code (/mcp), then run bin/collect.sh once."
