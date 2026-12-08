#!/usr/bin/env bash
# core/ui/cgi-bin/job.sh - background job wrapper started by the CGI router.
# Launches the real CSP pipeline and records status for the GUI.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/csp-install"
STATE_FILE="$CACHE_DIR/state.json"
LOG_FILE="$CACHE_DIR/csp-install.log"
PID_FILE="$CACHE_DIR/job.pid"
MANIFEST_FILE="$CACHE_DIR/install-manifest.txt"
mkdir -p "$CACHE_DIR"

VERSION="${1:-521}"
CJK="${2:-none}"
CUSTOM="${3:-}"
MODE="${4:-install}"
SYSTEM_WINE="${5:-0}"

# Load the runtime env written by install.sh (token, paths, wine mode).
RUNTIME_ENV="${CSP_RUNTIME_ENV:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/runtime.env}"
if [[ -f "$RUNTIME_ENV" ]]; then
  # shellcheck source=/dev/null
  source "$RUNTIME_ENV"
fi

export STATE_FILE LOG_FILE PID_FILE MANIFEST_FILE CACHE_DIR
export CSP_VERSION="$VERSION"
export CJK_MODE="$CJK"
export CUSTOM_INSTALLER="$CUSTOM"
export CSP_MODE="$MODE"
# The UI checkbox wins over the wine mode recorded by the previous run.
if [[ "$SYSTEM_WINE" == "1" ]]; then
  export WINE_MODE="system"
else
  export WINE_MODE="${WINE_MODE:-bundled}"
fi

# shellcheck source=/dev/null
source "$ROOT_DIR/core/progress.sh"
progress_init "$LOG_FILE" "$STATE_FILE" 10

# cleanup_on_exit — mark unexpected failures/cancellation for the GUI.
# Args:    none
# Reads:   exit code
# Returns: 0
cleanup_on_exit() {
  local rc=$?
  if [[ $rc -ne 0 ]]; then
    if [[ -f "$STATE_FILE" ]] && grep -q '"state":"cancelled"' "$STATE_FILE" 2>/dev/null; then
      exit "$rc"
    fi
    _emit_event "error" "Installer exited unexpectedly (code $rc). See log." "" "error"
  fi
}
trap cleanup_on_exit EXIT

# handle_cancel — handle termination signals.
# Args:    none
# Returns: exits 143
handle_cancel() {
  _log "CANCEL: received termination signal"
  mark_cancelled "Installation cancelled by user."
  exit 143
}
trap handle_cancel INT TERM

_log "GUI job started (version=$VERSION cjk=$CJK mode=$MODE custom=${CUSTOM:-none})"

if [[ "${CSP_DRY_RUN:-0}" == "1" ]]; then
  export DRY_RUN=1
fi

bash "$ROOT_DIR/app/csp.sh" --version "$VERSION" --cjk "$CJK" --custom "$CUSTOM" --mode "$MODE"
trap - EXIT
