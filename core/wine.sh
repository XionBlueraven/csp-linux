#!/usr/bin/env bash
# core/wine.sh - Wine runtime management (bundled by default, system opt-in).
# Sourced by app scripts. App-agnostic: reads APP_PATH/DOWNLOADS_PATH/CACHE_DIR
# from the caller and exports the resolved tool paths listed below.
#
# Globals set on success:
#   WINE_BIN_DIR, WINE_BIN, WINESERVER_BIN, WINETRICKS_BIN, WINE_RUNTIME_KIND

# wine_dir — print the directory of the bundled Wine runtime.
# Args:    none
# Reads:   APP_PATH, WINE_VERSION
# Prints:  directory path
# Returns: 0
wine_dir() {
  printf '%s' "${APP_PATH:-$HOME/.local/share/clip-studio}/runtime/wine-${WINE_VERSION:-11.4}"
}

# wine_bin_dir — print the directory containing the wine executables.
# Args:    none
# Reads:   WINE_MODE, WINE_VERSION, APP_PATH
# Prints:  directory path (bundled bin dir, or empty for system mode)
# Returns: 0
wine_bin_dir() {
  if [[ "${WINE_MODE:-bundled}" == "system" ]]; then
    printf '%s' ""
  else
    wine_dir
    printf '/bin'
  fi
}

# wine_ensure — make a usable Wine available according to WINE_MODE.
# Args:    none
# Reads:   WINE_MODE (bundled|system), DRY_RUN
# Sets:    WINE_BIN_DIR, WINE_BIN, WINESERVER_BIN, WINE_RUNTIME_KIND
# Returns: 0 on success; exits via die when no usable Wine can be provided
wine_ensure() {
  case "${WINE_MODE:-bundled}" in
    system) wine_ensure_system ;;
    bundled) wine_ensure_bundled ;;
    *) die "Unknown Wine mode: ${WINE_MODE:-} (expected 'bundled' or 'system')" ;;
  esac
  # Both modes use the same private winetricks copy (no system package needed).
  wine_ensure_winetricks
}

# wine_ensure_system — validate that a system Wine installation is usable.
# Args:    none
# Sets:    WINE_BIN_DIR="", WINE_BIN=wine, WINESERVER_BIN=wineserver, WINE_RUNTIME_KIND=system
# Returns: 0 on success; exits via die when Wine is missing
wine_ensure_system() {
  local missing=() cmd
  for cmd in wine wineserver wineboot; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    local pm hint
    pm=$(pkg_detect)
    case "$pm" in
      pacman) hint="sudo pacman -S --needed wine" ;;
      apt)    hint="sudo apt install wine" ;;
      dnf)    hint="sudo dnf install wine" ;;
      *)      hint="install Wine using your package manager" ;;
    esac
    die "System Wine mode selected but missing: ${missing[*]}
       Fix: $hint
       Or re-run without --system-wine to use the bundled Wine ${WINE_VERSION:-11.4} runtime (default)."
  fi
  WINE_BIN_DIR=""
  WINE_BIN="wine"
  WINESERVER_BIN="wineserver"
  WINE_RUNTIME_KIND="system"
  ok "Using system Wine ($(wine --version 2>/dev/null | head -n 1 || echo unknown))"
}

# wine_ensure_bundled — download and extract the pinned Wine runtime.
# Args:    none
# Reads:   WINE_VERSION, WINE_URL, WINE_SHA256, DOWNLOADS_PATH, APP_PATH, DRY_RUN
# Sets:    WINE_BIN_DIR, WINE_BIN, WINESERVER_BIN, WINE_RUNTIME_KIND=bundled
# Returns: 0 on success; exits via die on download/extract failure
wine_ensure_bundled() {
  local runtime_root tarball wine_home
  runtime_root="${APP_PATH:-$HOME/.local/share/clip-studio}/runtime"
  # Archive name follows the URL so variants (plain/wow64/staging) do not clash.
  tarball="${DOWNLOADS_PATH:-$runtime_root}/$(basename "$WINE_URL")"
  wine_home="$(wine_dir)"

  # Already extracted: reuse it.
  if [[ -x "$wine_home/bin/wine" ]]; then
    wine_adopt_bundled "$wine_home"
    ok "Bundled Wine ${WINE_VERSION} (cached): $wine_home"
    return 0
  fi

  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    wine_adopt_bundled "$wine_home"
    ok "Bundled Wine ${WINE_VERSION} would be downloaded and extracted (dry run)"
    return 0
  fi

  info "Fetching bundled Wine ${WINE_VERSION} (pinned runtime, no system install)..."
  download_file "$WINE_URL" "$tarball" "Wine ${WINE_VERSION} runtime"
  verify_sha256 "$tarball" "${WINE_SHA256:-}" "Wine ${WINE_VERSION} runtime"

  info "Extracting Wine ${WINE_VERSION}..."
  mkdir -p "$runtime_root"
  rm -rf "$wine_home"
  if ! run tar -xf "$tarball" -C "$runtime_root"; then
    rm -rf "$wine_home"
    die "Wine ${WINE_VERSION} extraction failed (corrupt archive?). The archive was kept at $tarball"
  fi

  # Archives extract as wine-<ver>-<flavor>; normalize to wine-<ver> when needed.
  local d
  if [[ ! -x "$wine_home/bin/wine" ]]; then
    for d in "$runtime_root"/wine-"${WINE_VERSION}"*; do
      [[ -d "$d" && -x "$d/bin/wine" ]] || continue
      if [[ "$d" != "$wine_home" ]]; then
        mv -f "$d" "$wine_home"
      fi
      break
    done
  fi
  [[ -x "$wine_home/bin/wine" ]] || die "Wine ${WINE_VERSION} extraction failed: $wine_home/bin/wine not found"

  wine_adopt_bundled "$wine_home"
  ok "Bundled Wine ${WINE_VERSION} ready"
}

# wine_adopt_bundled — record the tool paths of an extracted runtime.
# Args:    $1 = runtime directory
# Sets:    WINE_BIN_DIR, WINE_BIN, WINESERVER_BIN, WINE_RUNTIME_KIND=bundled
# Returns: 0
wine_adopt_bundled() {
  local wine_home="$1"
  WINE_BIN_DIR="$wine_home/bin"
  WINE_BIN="$wine_home/bin/wine"
  WINESERVER_BIN="$wine_home/bin/wineserver"
  WINE_RUNTIME_KIND="bundled"
}

# wine_ensure_winetricks — fetch a private copy of winetricks into the cache.
# Args:    none
# Reads:   WINETRICKS_URL, CACHE_DIR, DRY_RUN
# Sets:    WINETRICKS_BIN
# Returns: 0 on success; exits via die on download failure
wine_ensure_winetricks() {
  local bin_dir target
  bin_dir="${CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install}/bin"
  target="$bin_dir/winetricks"

  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    WINETRICKS_BIN="$target"
    ok "winetricks would be fetched to $target (dry run)"
    return 0
  fi

  if [[ ! -x "$target" ]]; then
    info "Fetching winetricks (private copy, no system package)..."
    mkdir -p "$bin_dir"
    local tmp="${target}.part"
    if command -v curl >/dev/null 2>&1; then
      curl -fL --retry 3 -o "$tmp" "$WINETRICKS_URL" >> "${LOG_FILE:-/dev/null}" 2>&1 \
        || { rm -f "$tmp"; die "Failed to download winetricks"; }
    else
      wget -O "$tmp" "$WINETRICKS_URL" >> "${LOG_FILE:-/dev/null}" 2>&1 \
        || { rm -f "$tmp"; die "Failed to download winetricks"; }
    fi
    chmod +x "$tmp"
    mv -f "$tmp" "$target"
    ok "winetricks ready"
  else
    ok "winetricks (cached)"
  fi
  WINETRICKS_BIN="$target"
}

# wine_wait_settled — wait for the prefix's Wine processes to exit, bounded.
# Args:    $1 = label used in messages, $2 = timeout in seconds (default 60)
# Reads:   DRY_RUN, WINEPREFIX, WINESERVER_BIN
# Side effects: kills leftover *installer helper* processes that belong to this
#               prefix (e.g. MicrosoftEdgeUpdate.exe, which the WebView2
#               installer spawns and which outlives it under Wine). Without
#               that, `wineserver -w` never returns and the pipeline hangs.
# Returns: 0 in every case; a timeout only warns
wine_wait_settled() {
  local label="${1:-Wine}" timeout_s="${2:-60}" pid env_prefix
  [[ "${DRY_RUN:-0}" -eq 1 ]] && return 0

  for pid in $(pgrep -f 'MicrosoftEdgeUpdate|WebView2RuntimeInstaller|setup\.exe' 2>/dev/null); do
    [[ -r "/proc/$pid/environ" ]] || continue
    env_prefix=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^WINEPREFIX=//p' | head -n 1)
    if [[ "$env_prefix" == "${WINEPREFIX:-}" ]]; then
      info "Stopping leftover installer helper (pid $pid)"
      kill "$pid" 2>/dev/null || true
    fi
  done

  if have_cmd timeout; then
    if ! timeout "$timeout_s" "$WINESERVER_BIN" -w 2>/dev/null; then
      warn "$label: Wine processes still running after ${timeout_s}s; continuing"
    fi
  else
    "$WINESERVER_BIN" -w || true
  fi
  return 0
}

# wine_export_env — export environment so bare wine commands resolve correctly.
# Args:    none
# Reads:   WINE_RUNTIME_KIND, WINE_BIN_DIR, WINESERVER_BIN, WINEPREFIX, WINEARCH
# Sets:    PATH, WINESERVER, WINEDEBUG (only when not already set)
# Returns: 0
wine_export_env() {
  if [[ "${WINE_RUNTIME_KIND:-}" == "bundled" && -n "${WINE_BIN_DIR:-}" ]]; then
    case ":$PATH:" in
      *":$WINE_BIN_DIR:"*) ;;
      *) PATH="$WINE_BIN_DIR:$PATH" ;;
    esac
    export PATH
    export WINESERVER="${WINESERVER_BIN:-$WINE_BIN_DIR/wineserver}"
  fi
  export WINEDEBUG="${WINEDEBUG:--all}"
  [[ -n "${WINEPREFIX:-}" ]] && export WINEPREFIX
  [[ -n "${WINEARCH:-}" ]] && export WINEARCH
  return 0
}

# wine_env_lines — print shell exports for generated launchers.
# Args:    none
# Reads:   WINE_RUNTIME_KIND, WINE_BIN_DIR, WINESERVER_BIN
# Prints:  newline-separated export statements (empty in system mode)
# Returns: 0
wine_env_lines() {
  [[ "${WINE_RUNTIME_KIND:-}" == "bundled" && -n "${WINE_BIN_DIR:-}" ]] || return 0
  printf 'export PATH="%s:$PATH"\n' "$WINE_BIN_DIR"
  printf 'export WINESERVER="%s"\n' "${WINESERVER_BIN:-$WINE_BIN_DIR/wineserver}"
}

