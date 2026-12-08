#!/usr/bin/env bash
# install.sh - entry point for the unofficial Clip Studio Paint Linux installer.
# Launches the local HTML/CSS/JS GUI (Chromium --app) backed by a Bash CGI server.
# Use --cli for headless mode (planned) and --help for options.

set -Eeuo pipefail

# ${BASH_SOURCE[0]:-.} — under `curl | bash` the variable is unbound and
# dirname of nothing would be the cwd anyway.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" && pwd)"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/csp-install"
STATE_FILE="$CACHE_DIR/state.json"
LOG_FILE="$CACHE_DIR/csp-install.log"
PID_FILE="$CACHE_DIR/job.pid"
MANIFEST_FILE="$CACHE_DIR/install-manifest.txt"
CACHE_BIN="$CACHE_DIR/bin"

# bootstrap — fetch the repository when install.sh was piped from a URL.
# Args:    $@ = original script arguments (re-executed after the fetch)
# Reads:   CSP_BOOTSTRAPPED, CSP_REPO_URL (override for tests/forks)
# Sets:    none (re-execs the fetched copy, which has a real SCRIPT_DIR)
# Exit:    exec's the fetched install.sh, or exits non-zero with instructions
bootstrap() {
  # Normal case: running from a clone or an extracted archive.
  [[ -f "$SCRIPT_DIR/core/progress.sh" ]] && return 0

  if [[ "${CSP_BOOTSTRAPPED:-0}" == "1" ]]; then
    printf 'error: the fetched copy at %s is incomplete.\n' "$SCRIPT_DIR" >&2
    printf 'Fix: git clone https://github.com/XionBlueraven/csp-linux.git && cd csp-linux && ./install.sh\n' >&2
    exit 1
  fi
  if ! command -v curl >/dev/null 2>&1 || ! command -v tar >/dev/null 2>&1; then
    printf 'error: curl and tar are needed to fetch the installer files.\n' >&2
    printf 'Fix: git clone https://github.com/XionBlueraven/csp-linux.git && cd csp-linux && ./install.sh\n' >&2
    exit 1
  fi

  local url="${CSP_REPO_URL:-https://github.com/XionBlueraven/csp-linux/archive/refs/heads/main.tar.gz}"
  local dest="$CACHE_DIR/src"
  printf 'Fetching installer files from %s ...\n' "$url"
  rm -rf "$dest"
  mkdir -p "$dest"
  if ! curl -fsSL --retry 3 -o "$dest/repo.tar.gz" "$url"; then
    printf 'error: download failed: %s\n' "$url" >&2
    printf 'The repository may not be published yet; clone it instead:\n' >&2
    printf '  git clone https://github.com/XionBlueraven/csp-linux.git && cd csp-linux && ./install.sh\n' >&2
    exit 1
  fi
  if ! tar -xzf "$dest/repo.tar.gz" -C "$dest"; then
    printf 'error: could not unpack %s\n' "$dest/repo.tar.gz" >&2
    exit 1
  fi

  local root
  root=$(find "$dest" -maxdepth 3 -name install.sh -type f 2>/dev/null | head -n 1 || true)
  if [[ -z "$root" || ! -f "$(dirname "$root")/core/progress.sh" ]]; then
    printf 'error: the fetched archive does not look like this project.\n' >&2
    exit 1
  fi

  echo "Running from $root"
  # stdin is the HTTP body in `curl | bash`; hand the terminal back to the
  # child if there is one (`-r /dev/tty` lies when no controlling tty exists).
  if { exec 3< /dev/tty; } 2>/dev/null; then
    exec 3<&-
    CSP_BOOTSTRAPPED=1 exec bash "$root" "$@" </dev/tty
  else
    CSP_BOOTSTRAPPED=1 exec bash "$root" "$@"
  fi
}

VERBOSE=0
DRY_RUN=0
NO_GUI=0
CLI_MODE=0
SYSTEM_WINE=0
PORT=""

# When install.sh is piped (`curl -fsSL ... | bash`) there is no repository
# next to it: fetch the full tree first, then re-exec it so every path below
# resolves. When run from a clone this is a no-op.
bootstrap "$@"

# shellcheck source=/dev/null
source "$SCRIPT_DIR/core/progress.sh"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/core/pkg.sh"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/core/runtime.sh"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/core/server.sh"

# usage — print command-line usage.
# Args:    none
# Returns: 0
usage() {
  cat <<'USAGE'
Usage: ./install.sh [options]

Options:
  --cli            Run without GUI (interactive terminal installer)
  --no-gui         Same as --cli
  --verbose, -v    Verbose command output
  --dry-run, -n    Show actions without making changes
  --system-wine    Use the distro's Wine instead of the bundled runtime
  --help, -h       Show this help

This is an unofficial Clip Studio Paint installer for Linux.
USAGE
}

# parse_args — parse CLI arguments.
# Args:    $@ = script args
# Sets:    VERBOSE, DRY_RUN, NO_GUI, CLI_MODE, SYSTEM_WINE
# Returns: 0
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --verbose|-v) VERBOSE=1 ;;
      --dry-run|-n) DRY_RUN=1 ;;
      --no-gui|--cli) NO_GUI=1; CLI_MODE=1 ;;
      --system-wine) SYSTEM_WINE=1 ;;
      --help|-h) usage; exit 0 ;;
      *) warn "Unknown argument: $1" ;;
    esac
    shift
  done
}

# cleanup — stop local server on exit.
# Args:    none
# Reads:   SERVER_PID
# Returns: 0
cleanup() {
  server_stop || true
}
trap cleanup EXIT

# open_browser_app — open the UI in a chromeless browser window when possible.
# Args:    $1 = URL
# Returns: 0
open_browser_app() {
  local url="$1" browser
  browser=$(ensure_browser || true)
  case "$(basename "${browser:-}")" in
    chromium|chromium-browser|google-chrome-stable|google-chrome|brave|brave-browser|microsoft-edge|microsoft-edge-stable)
      "$browser" --app="$url" --user-data-dir="$CACHE_DIR/browser-profile" --no-first-run --no-default-browser-check >/dev/null 2>&1 &
      ;;
    firefox)
      firefox --new-window "$url" >/dev/null 2>&1 &
      ;;
    xdg-open|"")
      if have_cmd xdg-open; then xdg-open "$url" >/dev/null 2>&1 & else echo "Open: $url"; fi
      ;;
    *)
      "$browser" "$url" >/dev/null 2>&1 &
      ;;
  esac
}

# run_gui — start server and open GUI.
# Args:    none
# Returns: 0 on success, 1 on failure
run_gui() {
  mkdir -p "$CACHE_DIR" "$CACHE_BIN"
  progress_init "$LOG_FILE" "$STATE_FILE" 10
  local token port
  token=$(server_make_token)
  port=$(server_pick_port)
  SERVER_TOKEN="$token"
  ROOT_DIR="$SCRIPT_DIR"
  WINE_MODE="bundled"
  [[ $SYSTEM_WINE -eq 1 ]] && WINE_MODE="system"
  export SERVER_TOKEN ROOT_DIR STATE_FILE LOG_FILE PID_FILE MANIFEST_FILE WINE_MODE
  runtime_write_env
  # Keep the UI config in sync with app/app.conf (single source of truth).
  runtime_write_ui_config "$SCRIPT_DIR/app/app.conf" \
    "$SCRIPT_DIR/core/ui/cgi-bin/config.json" \
    "$SCRIPT_DIR/core/ui/defaults.js" || true
  if ! server_start "$SCRIPT_DIR" "$port" "$token" "$CACHE_BIN"; then
    warn "Local UI server could not start (need busybox httpd or socat)."
    warn "Falling back to CLI mode."
    run_cli
    return 0
  fi
  local url
  url=$(server_url)
  echo ""
  echo "CSP installer UI: $url"
  echo "If the browser does not open, copy the URL above."
  echo ""
  open_browser_app "$url"

  # Keep the process alive while the server runs; Ctrl+C will trigger cleanup.
  while kill -0 "${SERVER_PID:-0}" 2>/dev/null; do
    sleep 1
  done
}

# run_cli — run installer without GUI.
# Args:    none
# Reads:   app/app.conf (version list), DRY_RUN, VERBOSE, SYSTEM_WINE
# Returns: the pipeline's exit status
run_cli() {
  local version="" cjk="" custom="" entry id label url note n=0
  local -a ids=()
  # shellcheck source=/dev/null
  source "$SCRIPT_DIR/app/app.conf"

  echo "CSP Linux Installer (CLI mode)"
  echo ""
  echo "Select version:"
  for entry in "${CSP_VERSIONS[@]}"; do
    IFS='|' read -r id label url note <<<"$entry"
    n=$((n + 1))
    ids+=("$id")
    printf '  %2d) %-6s %s\n' "$n" "$id" "$label"
  done
  n=$((n + 1))
  printf '  %2d) custom path/URL\n' "$n"
  local custom_index=$n
  read -r -p "Choice [1]: " choice || true
  choice="${choice:-1}"
  if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= custom_index )); then
    if (( choice == custom_index )); then
      version="custom"
      read -r -p "Custom installer path or URL: " custom || true
    else
      version="${ids[choice - 1]}"
    fi
  else
    version="${ids[0]}"
  fi

  echo ""
  echo "CJK font option:"
  n=0
  local -a cjk_ids=()
  for entry in "${CJK_OPTIONS[@]}"; do
    IFS='|' read -r id label note size <<<"$entry"
    n=$((n + 1))
    cjk_ids+=("$id")
    printf '  %d) %s\n' "$n" "$label"
  done
  read -r -p "Choice [1]: " cjk_choice || true
  cjk_choice="${cjk_choice:-1}"
  if [[ "$cjk_choice" =~ ^[0-9]+$ ]] && (( cjk_choice >= 1 && cjk_choice <= ${#cjk_ids[@]} )); then
    cjk="${cjk_ids[cjk_choice - 1]}"
  else
    cjk="${cjk_ids[0]}"
  fi

  local -a extra=()
  [[ $DRY_RUN -eq 1 ]] && extra+=(--dry-run)
  [[ $VERBOSE -eq 1 ]] && extra+=(--verbose)
  [[ $SYSTEM_WINE -eq 1 ]] && extra+=(--system-wine)

  export STATE_FILE LOG_FILE PID_FILE MANIFEST_FILE CACHE_DIR
  bash "$SCRIPT_DIR/app/csp.sh" --version "$version" --cjk "$cjk" --custom "${custom:-}" ${extra[@]+"${extra[@]}"}
}

# main — program entry point.
# Args:    $@ = script args
# Returns: 0
main() {
  parse_args "$@"
  mkdir -p "$CACHE_DIR"
  if [[ $CLI_MODE -eq 1 ]]; then
    run_cli
  else
    run_gui
  fi
}

main "$@"
