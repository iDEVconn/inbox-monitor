#!/usr/bin/env bash
# Portability helpers (Linux + macOS, bash 3.2 compatible). Source this file; do not execute it.

im_os() {
  case "$(uname -s)" in
    Linux) echo linux ;;
    Darwin) echo mac ;;
    *) echo other ;;
  esac
}

# ISO-8601 UTC timestamp for "1 day ago" (GNU date -d vs BSD date -v).
im_iso_yesterday() {
  if date -u -d '1 day ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null; then
    return 0
  fi
  date -u -v-1d +%Y-%m-%dT%H:%M:%SZ
}

# im_timeout SECONDS CMD...  (timeout, gtimeout, or perl alarm fallback; perl ships with macOS)
im_timeout() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$secs" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$secs" "$@"
  else
    perl -e 'alarm shift; exec @ARGV or die "exec failed: $!\n"' "$secs" "$@"
  fi
}

# im_notify TITLE BODY  (never fails)
im_notify() {
  local title="$1" body="$2"
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -u critical "$title" "$body" || true
  elif command -v osascript >/dev/null 2>&1; then
    osascript \
      -e 'on run argv' \
      -e 'display notification (item 2 of argv) with title (item 1 of argv)' \
      -e 'end run' "$title" "$body" >/dev/null 2>&1 || true
  fi
  return 0
}

# im_lock DIR  — non-blocking mutex via atomic mkdir (flock does not exist on macOS).
# Returns 1 if another live run holds it. Stale locks (dead pid) are taken over.
# Releases automatically on exit of the calling script.
im_lock() {
  local dir="$1" pid
  if mkdir "$dir" 2>/dev/null; then
    :
  else
    pid="$(cat "$dir/pid" 2>/dev/null || true)"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      return 1
    fi
    rm -rf "$dir"
    mkdir "$dir" 2>/dev/null || return 1
  fi
  echo $$ > "$dir/pid"
  # shellcheck disable=SC2064
  trap "rm -rf '$dir'" EXIT
}
