#!/usr/bin/env bash
# core/progress.sh - logging and machine-readable progress events.
# Sourced by the root installer and app scripts. No app-specific names here.

# progress_init — initialize log/state files and console styling.
# Args:    $1 = log file path, $2 = state file path, $3 = total steps (int)
# Sets:    LOG_FILE, STATE_FILE, TOTAL_STEPS, STEP, _COLORS, event counters
# Creates: parent dirs and truncates log/state files (unless DRY_RUN=1)
# Returns: 0
progress_init() {
  LOG_FILE="$1"
  STATE_FILE="$2"
  TOTAL_STEPS="${3:-7}"
  STEP=0
  _EVENT_SEQ=0

  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    # Nothing is written in a dry run, so point both sinks at /dev/null and
    # avoid touching paths whose parent directories do not exist yet.
    LOG_FILE="/dev/null"
    STATE_FILE="/dev/null"
  else
    mkdir -p "$(dirname "$LOG_FILE")" "$(dirname "$STATE_FILE")"
    : > "$LOG_FILE"
    printf '{"state":"idle","step":0,"total":%s,"percent":0,"phase":"starting","message":"Starting"}\n' "$TOTAL_STEPS" > "$STATE_FILE"
  fi

  # Color setup for terminal output.
  if [[ -t 1 ]] && [[ "${TERM:-dumb}" != "dumb" ]] && command -v tput >/dev/null 2>&1 && [[ "$(tput colors 2>/dev/null || echo 0)" -ge 8 ]]; then
    TEAL='\033[38;5;30m'; AMBER='\033[38;5;179m'; YELLOW='\033[38;5;178m'; RED='\033[38;5;160m'; BOLD='\033[1m'; DIM='\033[2m'; RESET='\033[0m'
  else
    TEAL='' AMBER='' YELLOW='' RED='' BOLD='' DIM='' RESET=''
  fi
}

# _log — append a plain-text line to the log file.
# Args:    $* = message
# Reads:   LOG_FILE
# Returns: 0 (never fails the caller)
_log() { [[ -n "${LOG_FILE:-}" ]] && printf '%s %s\n' "$(date '+%H:%M:%S')" "$*" >> "$LOG_FILE" 2>/dev/null || true; }

# _json_escape — escape a string for safe JSON embedding.
# Args:    $1 = raw string
# Prints:  escaped string (without surrounding quotes)
# Returns: 0
_json_escape() {
  local s="${1:-}"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  printf '%s' "$s"
}

# _emit_event — write a machine-readable event for the GUI and append to log.
# Args:    $1 = state, $2 = message, $3 = percent (optional), $4 = phase (optional)
# Reads:   STATE_FILE, STEP, TOTAL_STEPS
# Writes:  STATE_FILE (atomic replace)
# Returns: 0
_emit_event() {
  local state="$1" message="$2" percent="${3:-}" phase="${4:-$state}"
  local step="${STEP:-0}" total="${TOTAL_STEPS:-0}"
  [[ -z "$percent" ]] && percent=$(( total > 0 ? (step * 100 / total) : 0 ))
  _EVENT_SEQ=$(( ${_EVENT_SEQ:-0} + 1 ))
  local tmp="${STATE_FILE}.tmp"
  printf '{"state":"%s","step":%s,"total":%s,"percent":%s,"phase":"%s","message":"%s","seq":%s,"ts":%s}\n' \
    "$(_json_escape "$state")" "$step" "$total" "$percent" "$(_json_escape "$phase")" "$(_json_escape "$message")" "$_EVENT_SEQ" "$(date +%s)" > "$tmp" 2>/dev/null \
    && mv -f "$tmp" "$STATE_FILE" 2>/dev/null || true
}

# step — advance to the next named install step.
# Args:    $1 = step label
# Sets:    STEP
# Returns: 0
step() {
  STEP=$(( ${STEP:-0} + 1 ))
  echo ""
  echo -e "  ${TEAL}|${RESET} ${TEAL}${BOLD}[${STEP}/${TOTAL_STEPS}] $1${RESET}"
  _log "[STEP ${STEP}/${TOTAL_STEPS}] $1"
  _emit_event "running" "$1" "" "step"
}

# ok — record a successful sub-action.
# Args:    $1 = message
# Returns: 0
ok() { echo -e "  ${TEAL}|${RESET} ${AMBER}+${RESET} $1"; _log "OK: $1"; _emit_event "running" "$1" "" "ok"; }

# warn — record a non-fatal warning.
# Args:    $1 = message
# Returns: 0
warn() { echo -e "  ${TEAL}|${RESET} ${YELLOW}!${RESET} ${YELLOW}$1${RESET}"; _log "WARN: $1"; _emit_event "running" "$1" "" "warn"; }

# info — record an informational message.
# Args:    $1 = message
# Returns: 0
info() { echo -e "  ${TEAL}|${RESET} ${DIM}- $1${RESET}"; _log "INFO: $1"; }

# msg — print a plain message line (also logged).
# Args:    $1 = message
# Returns: 0
msg() { echo -e "  ${TEAL}|${RESET} $1"; _log "$1"; }

# gap — print a visual spacer line.
# Args:    none
# Returns: 0
gap() { echo -e "  ${TEAL}|${RESET}"; }

# die — report a fatal error, record state, and exit.
# Args:    $1 = error message
# Reads:   LOG_FILE
# Writes:  state file via _emit_event
# Exits:   1
die() {
  echo ""
  echo -e "  ${RED}x ERROR:${RESET} $1"
  [[ -n "${LOG_FILE:-}" ]] && echo -e "  ${DIM}log: $LOG_FILE${RESET}"
  _log "ERROR: $1"
  _emit_event "error" "$1" "" "error"
  exit 1
}

# mark_done — record successful completion.
# Args:    $1 = completion message
# Returns: 0
mark_done() { _log "DONE: $1"; _emit_event "done" "$1" "100" "done"; }

# mark_awaiting — record that the job is waiting for user action.
# Args:    $1 = message to show in UI
# Returns: 0
mark_awaiting() { _log "AWAITING: $1"; _emit_event "awaiting_user" "$1" "" "awaiting_user"; }

# mark_cancelled — record that the job was cancelled.
# Args:    $1 = message
# Returns: 0
mark_cancelled() { _log "CANCELLED: $1"; _emit_event "cancelled" "$1" "" "cancelled"; }

# run — execute a command, capturing output to the log.
# Args:    $@ = command and arguments
# Reads:   VERBOSE, DRY_RUN, LOG_FILE
# Returns: the command's exit status (0 in dry-run)
run() {
  [[ "${DRY_RUN:-0}" -eq 1 ]] && return 0
  local rc
  if [[ "${VERBOSE:-0}" -eq 1 ]]; then
    "$@" 2>&1 | tee -a "$LOG_FILE"
    rc=${PIPESTATUS[0]}
  else
    "$@" >> "$LOG_FILE" 2>&1
    rc=$?
  fi
  return "$rc"
}

# wait_for — run a command with a spinner and fail hard on error.
# Args:    $1 = label, $@ (remaining) = command
# Reads:   DRY_RUN, VERBOSE
# Returns: 0 on success; exits via die on failure
wait_for() {
  local label="$1"; shift
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then ok "$label (dry run)"; return 0; fi
  if [[ "${VERBOSE:-0}" -eq 1 ]]; then
    info "$label"
    run "$@" || die "$label failed"
    ok "$label"
    return 0
  fi
  local -a frames=('|' '/' '-' '\')
  local i=0 pid
  run "$@" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    printf "\r  ${TEAL}|${RESET} ${TEAL}%s${RESET} %s  " "${frames[$((i % 4))]}" "$label"
    sleep 0.2
    i=$((i + 1))
  done
  if wait "$pid"; then
    printf "\r"
    ok "$label"
  else
    printf "\r"
    die "$label failed"
  fi
}
