#!/usr/bin/env bash
# app/csp.sh - Clip Studio Paint install pipeline.
# This script contains CSP-specific install logic and is called by the GUI job.
# It uses core helpers for logging/progress/manifest and follows csp-installer.sh style.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=/dev/null
source "$ROOT_DIR/core/progress.sh"
# shellcheck source=/dev/null
source "$ROOT_DIR/core/pkg.sh"
# shellcheck source=/dev/null
source "$ROOT_DIR/core/net.sh"
# shellcheck source=/dev/null
source "$ROOT_DIR/core/wine.sh"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/fonts.sh"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/app.conf"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/patches.sh"

# Default paths (can be overridden by env or config).
APP_ID="${APP_ID:-clip-studio}"
APP_PATH="${APP_PATH:-$HOME/.local/share/clip-studio}"
WINEPREFIX="${WINEPREFIX:-$APP_PATH/prefix}"
WINEARCH="${WINEARCH:-win64}"
DOWNLOADS_PATH="${DOWNLOADS_PATH:-$APP_PATH/downloads}"
CACHE_DIR="${CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install}"
LOCAL_BIN_DIR="${LOCAL_BIN_DIR:-$HOME/.local/bin}"
CONFIG_PATH="${CONFIG_PATH:-$HOME/.config/csp-rc}"
STATE_FILE="${STATE_FILE:-$CACHE_DIR/state.json}"
LOG_FILE="${LOG_FILE:-$CACHE_DIR/csp-install.log}"
MANIFEST_FILE="${MANIFEST_FILE:-$CACHE_DIR/install-manifest.txt}"
PID_FILE="${PID_FILE:-$CACHE_DIR/job.pid}"

# Runtime/download settings (defaults come from app/app.conf).
# Bundled pinned Wine is the default; --system-wine opts into the distro Wine.
WINE_MODE="${WINE_MODE:-bundled}" # bundled|system
WINE_VERSION="${WINE_VERSION:-$WINE_VERSION_DEFAULT}"
WINE_URL="${WINE_URL:-$WINE_URL_DEFAULT}"
# SHA-256 published in the Kron4ek/Wine-Builds release notes (empty = skip check).
WINE_SHA256="${WINE_SHA256:-$WINE_SHA256_DEFAULT}"
WEBVIEW2_URL="${WEBVIEW2_URL:-$WEBVIEW2_URL_DEFAULT:-https://msedge.sf.dl.delivery.mp.microsoft.com/filestreamingservice/files/76eb3dc4-7851-45b7-a392-460523b0e2bb/MicrosoftEdgeWebView2RuntimeInstallerX64.exe}"
WINETRICKS_URL="${WINETRICKS_URL:-$WINETRICKS_URL_DEFAULT:-https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks}"
# Winetricks components installed into the prefix (see app/app.conf).
WINETRICKS_COMPONENTS="${CSP_WINETRICKS_COMPONENTS:-${WINETRICKS_COMPONENTS:-corefonts vcrun2022 dotnet48 dxvk vkd3d}}"

# Runtime flags (install.sh/job.sh export these; keep them always defined
# because the pipeline runs under `set -u`).
DRY_RUN="${DRY_RUN:-0}"
VERBOSE="${VERBOSE:-0}"

# Selected install options (set by args/job).
CSP_VERSION="${CSP_VERSION:-521}"
CJK_MODE="${CJK_MODE:-none}"
CUSTOM_INSTALLER="${CUSTOM_INSTALLER:-}"
# Install mode: full install, or one of the maintenance passes offered when an
# existing installation is detected by the GUI.
CSP_MODE="${CSP_MODE:-install}" # install|update|update-wine

# Resolved installer values.
INSTALLER_NAME=""
INSTALLER_URL=""
INSTALLER_PATH=""

# usage_csp — print usage for the CSP pipeline.
# Args:    none
# Returns: 0
usage_csp() {
  cat <<'USAGE'
Usage: app/csp.sh [--version ID] [--cjk none|wqy|sourcehan|both] [--custom PATH|URL]
                  [--mode install|update|update-wine]
                  [--system-wine|--bundled-wine] [--dry-run] [--verbose]
USAGE
}

# parse_csp_args — parse pipeline arguments.
# Args:    $@ = arguments
# Sets:    CSP_VERSION, CJK_MODE, CUSTOM_INSTALLER, CSP_MODE, WINE_MODE,
#          DRY_RUN, VERBOSE
# Returns: 0
parse_csp_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --version) CSP_VERSION="${2:-$CSP_VERSION}"; shift ;;
      --cjk) CJK_MODE="${2:-$CJK_MODE}"; shift ;;
      --custom) CUSTOM_INSTALLER="${2:-$CUSTOM_INSTALLER}"; shift ;;
      --mode) CSP_MODE="${2:-$CSP_MODE}"; shift ;;
      --system-wine) WINE_MODE="system" ;;
      --bundled-wine) WINE_MODE="bundled" ;;
      --dry-run|-n) DRY_RUN=1 ;;
      --verbose|-v) VERBOSE=1 ;;
      --help|-h) usage_csp; exit 0 ;;
      *) warn "Unknown argument: $1" ;;
    esac
    shift
  done
}

# resolve_csp_installer — map a version id to the installer URL/name.
# Args:    $1 = version id (or "custom")
# Reads:   CSP_VERSIONS (from app.conf), CUSTOM_INSTALLER, DOWNLOADS_PATH
# Sets:    INSTALLER_NAME, INSTALLER_URL, INSTALLER_PATH
# Returns: 0 on success, exits via die on unknown/missing version
resolve_csp_installer() {
  local id="$1" entry vid vlabel url vnote

  if [[ "$id" == "custom" ]]; then
    if [[ -z "$CUSTOM_INSTALLER" ]]; then
      die "Custom version selected but no installer path/URL was provided."
    fi
    if [[ "$CUSTOM_INSTALLER" =~ ^https?:// ]]; then
      INSTALLER_URL="$CUSTOM_INSTALLER"
      INSTALLER_NAME="$(basename "$CUSTOM_INSTALLER")"
    elif [[ -f "$CUSTOM_INSTALLER" ]]; then
      INSTALLER_URL=""
      INSTALLER_NAME="$(basename "$CUSTOM_INSTALLER")"
    else
      die "Custom installer not found: $CUSTOM_INSTALLER"
    fi
    INSTALLER_PATH="$DOWNLOADS_PATH/$INSTALLER_NAME"
    return 0
  fi

  for entry in "${CSP_VERSIONS[@]}"; do
    IFS='|' read -r vid vlabel url vnote <<<"$entry"
    if [[ "$vid" == "$id" ]]; then
      INSTALLER_URL="$url"
      INSTALLER_NAME="$(basename "$url")"
      INSTALLER_PATH="$DOWNLOADS_PATH/$INSTALLER_NAME"
      return 0
    fi
  done
  die "Unknown CSP version: $id"
}

# ensure_dirs — create required directories.
# Args:    none
# Reads:   DRY_RUN
# Returns: 0
ensure_dirs() {
  [[ "${DRY_RUN:-0}" -eq 1 ]] && { info "Directories would be created (dry run)"; return 0; }
  mkdir -p "$APP_PATH" "$DOWNLOADS_PATH" "$CACHE_DIR" "$LOCAL_BIN_DIR" "$(dirname "$CONFIG_PATH")"
}

# write_config — write the installer/app config file.
# Args:    none
# Reads:   APP_ID, APP_PATH, WINEPREFIX, WINEARCH, WINE_MODE, WINE_VERSION,
#          WINE_BIN_DIR, WINE_RUNTIME_KIND, CSP_VERSION, CJK_MODE, INSTALLER_*
# Writes:  CONFIG_PATH
# Returns: 0
write_config() {
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "Config would be written: $CONFIG_PATH (dry run)"
    return 0
  fi
  cat > "$CONFIG_PATH" <<CFG
# Clip Studio Paint Linux installer config
APP_ID="$APP_ID"
APP_PATH="$APP_PATH"
WINEPREFIX="$WINEPREFIX"
WINEARCH="$WINEARCH"
WINE_MODE="$WINE_MODE"
WINE_VERSION="$WINE_VERSION"
WINE_BIN_DIR="${WINE_BIN_DIR:-}"
WINE_RUNTIME_KIND="${WINE_RUNTIME_KIND:-}"
CSP_VERSION="$CSP_VERSION"
CJK_MODE="$CJK_MODE"
INSTALLER_NAME="$INSTALLER_NAME"
INSTALLER_URL="$INSTALLER_URL"
INSTALLER_PATH="$INSTALLER_PATH"
CFG
  ok "Wrote config: $CONFIG_PATH"
}

# pkg_hint — print a copy-pasteable install hint for a package.
# Args:    $@ = package names
# Prints:  install command line
# Returns: 0
pkg_hint() {
  local pm
  pm=$(pkg_detect)
  case "$pm" in
    pacman) printf 'sudo pacman -S --needed %s' "$*" ;;
    apt)    printf 'sudo apt install %s' "$*" ;;
    dnf)    printf 'sudo dnf install %s' "$*" ;;
    *)      printf 'install "%s" with your package manager' "$*" ;;
  esac
}

# check_prereqs — verify base tools and provide a usable Wine + winetricks.
# Args:    none
# Reads:   WINE_MODE, CJK_MODE
# Sets:    PATH/WINESERVER (via wine_export_env), WINE_BIN, WINETRICKS_BIN
# Returns: 0 on success, exits via die when base tools are missing
check_prereqs() {
  local missing=() cmd
  for cmd in tar sha256sum; do
    have_cmd "$cmd" || missing+=("$cmd")
  done
  have_cmd curl || have_cmd wget || missing+=(curl-or-wget)
  if [[ ${#missing[@]} -gt 0 ]]; then
    die "Missing required base tools: ${missing[*]}
       Fix: $(pkg_hint tar coreutils curl)"
  fi

  # Source Han Sans ships as a zip; WenQuanYi uses a plain tarball.
  case "$CJK_MODE" in
    sourcehan|both)
      have_cmd unzip || die "unzip is required for the selected CJK font option.
       Fix: $(pkg_hint unzip)"
      ;;
  esac
  # Bundled (default) or system Wine, plus a private winetricks copy.
  wine_ensure
  wine_export_env
  ok "Prerequisites ready (wine: ${WINE_RUNTIME_KIND:-unknown}, winetricks: ${WINETRICKS_BIN:-none})"
}

# ensure_cabextract — make cabextract available for Winetricks verbs.
# Args:    none
# Reads:   sudo availability, pkg manager
# Returns: 0 when cabextract is available; 1 when it could not be provided
ensure_cabextract() {
  have_cmd cabextract && return 0
  info "cabextract is required for corefonts, vcrun and dotnet; installing it"
  if pkg_install cabextract && have_cmd cabextract; then
    ok "Installed cabextract"
    return 0
  fi
  warn "Could not install cabextract automatically. Microsoft corefonts and other
       Winetricks components may be skipped.
       Fix: $(pkg_hint cabextract)"
  return 1
}

# install_winetricks_components — install the required Winetricks verbs.
# Args:    none
# Reads:   WINETRICKS_COMPONENTS, WINETRICKS_BIN, WINEPREFIX, DRY_RUN
# Writes:  prefix registry/files via Winetricks; $WINEPREFIX/winetricks.log
# Returns: 0 (a failed component only warns and lets the install continue)
install_winetricks_components() {
  local -a wanted=() needed=()
  read -r -a wanted <<< "$WINETRICKS_COMPONENTS"
  [[ ${#wanted[@]} -gt 0 ]] || { info "No Winetricks components requested"; return 0; }

  # Winetricks records completed verbs in this log; skip what is already there.
  local log="$WINEPREFIX/winetricks.log" pkg
  for pkg in "${wanted[@]}"; do
    grep -qx "$pkg" "$log" 2>/dev/null || needed+=("$pkg")
  done
  if [[ ${#needed[@]} -eq 0 ]]; then
    ok "Windows components (already installed)"
    return 0
  fi
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "Windows components would be installed: ${needed[*]} (dry run)"
    return 0
  fi

  ensure_cabextract || true
  if [[ ! -x "${WINETRICKS_BIN:-}" ]]; then
    warn "winetricks is not available; skipping: ${needed[*]}"
    return 0
  fi

  # dotnet48 is the long pole; say so instead of looking hung.
  case " ${needed[*]} " in
    *" dotnet48 "*) info "Installing dotnet48 can take 10-30 minutes; the log shows live progress" ;;
  esac
  info "Installing Windows components: ${needed[*]}"
  if run env WINEPREFIX="$WINEPREFIX" WINEARCH="$WINEARCH" WINEDEBUG=-all \
      "$WINETRICKS_BIN" -q "${needed[@]}"; then
    ok "Windows components installed: ${needed[*]}"
  else
    warn "Some Windows components failed: ${needed[*]} (continuing; see the log)"
  fi
}

# configure_wine — apply the registry settings and DXVK config CSP needs.
# Args:    none
# Reads:   WINEPREFIX, DRY_RUN
# Writes:  prefix registry; $WINEPREFIX/dxvk.conf
# Returns: 0 (individual tweaks only warn)
configure_wine() {
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then ok "Wine settings applied (dry run)"; return 0; fi
  info "Applying Wine registry settings"

  local -a reg=(env WINEPREFIX="$WINEPREFIX" WINEDEBUG=-all wine reg add)

  # Windows 10 overall, with the versions individual apps are known to like.
  # This must run after Winetricks/dotnet48, which resets the global version.
  run "${reg[@]}" "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win10 /f || warn "Could not set the Windows version"
  run "${reg[@]}" "HKCU\\Software\\Wine\\AppDefaults\\msedgewebview2.exe" /v Version /t REG_SZ /d win7 /f || true
  run "${reg[@]}" "HKCU\\Software\\Wine\\AppDefaults\\CLIPStudioPaint.exe" /v Version /t REG_SZ /d win81 /f || true
  run "${reg[@]}" "HKCU\\Software\\Wine\\AppDefaults\\CLIPStudio.exe" /v Version /t REG_SZ /d win81 /f || true

  # C++ runtime override dotnet48 and CSP expect.
  run "${reg[@]}" "HKCU\\Software\\Wine\\DllOverrides" /v concrt140 /t REG_SZ /d "native,builtin" /f || true

  # Suppress crash dialogs and disable services that only slow startup.
  run "${reg[@]}" "HKCU\\Software\\Wine\\WineDbg" /v ShowCrashDialog /t REG_DWORD /d 0 /f || true
  run "${reg[@]}" "HKLM\\System\\CurrentControlSet\\Services\\PlugPlay" /v Start /t REG_DWORD /d 4 /f || true
  run "${reg[@]}" "HKLM\\System\\CurrentControlSet\\Services\\WineBus" /v Start /t REG_DWORD /d 4 /f || true

  # WebView2 flags for the dashboard/login surface (the launcher sets these
  # too, but the installer-spawned WebView2 reads the prefix environment).
  run "${reg[@]}" "HKCU\\Environment" /v WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS /t REG_SZ \
    /d "--no-sandbox --disable-gpu-compositing --disable-gpu-vsync --in-process-gpu --disable-background-networking --no-first-run --disable-sync --disable-renderer-accessibility --disable-extensions --disable-component-extensions-with-background-pages --disable-features=msEdgeSidebar" /f || true

  # DXVK configuration (matches the community setup).
  cat > "$WINEPREFIX/dxvk.conf" <<'DXVKEOF'
dxgi.deferSurfaceCreation = True
dxvk.enableGraphicsPipelineLibrary = True
dxvk.numCompilerThreads = 0
dxvk.maxChunkSize = 16
DXVKEOF

  ok "Wine settings applied"
}

# ensure_prefix — create and initialize the Wine prefix.
# Args:    none
# Returns: 0
ensure_prefix() {
  export WINEPREFIX WINEARCH
  if [[ -d "$WINEPREFIX/drive_c" ]]; then
    ok "Wine prefix exists: $WINEPREFIX"
    return 0
  fi
  info "Creating Wine prefix: $WINEPREFIX"
  if [[ "$DRY_RUN" -eq 1 ]]; then ok "Prefix created (dry run)"; return 0; fi
  mkdir -p "$WINEPREFIX"
  run wineboot -u || run wineboot --init || true
  wine_wait_settled "Prefix creation"
  ok "Wine prefix ready"
}

# webview2_installed — check whether the WebView2 runtime is present in the prefix.
# Args:    none
# Reads:   WINEPREFIX
# Returns: 0 when msedgewebview2.exe exists, 1 otherwise
webview2_installed() {
  local p
  for p in \
    "$WINEPREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application" \
    "$WINEPREFIX/drive_c/Program Files/Microsoft/EdgeWebView/Application"; do
    if compgen -G "$p/*/msedgewebview2.exe" >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

# install_webview2 — install WebView2 runtime for CLIP STUDIO dashboard/login.
# Args:    none
# Reads:   WEBVIEW2_URL, DOWNLOADS_PATH, WINEPREFIX, WINESERVER_BIN, DRY_RUN
# Writes:  WebView2 runtime under the prefix
# Returns: 0 (a failed install only warns so the pipeline can continue)
install_webview2() {
  local webview="$DOWNLOADS_PATH/MicrosoftEdgeWebView2RuntimeInstallerX64.exe"
  download_file "$WEBVIEW2_URL" "$webview" "WebView2 Runtime"
  if [[ "$DRY_RUN" -eq 1 ]]; then ok "WebView2 installed (dry run)"; return 0; fi
  if webview2_installed; then
    ok "WebView2 Runtime (already installed)"
    return 0
  fi

  # The standalone installer must run as a normal (non-silent) process under
  # Wine: /silent /install returns early and leaves the runtime half-installed,
  # which is what produces blank login/store panels. It flashes a window while
  # it works; that is normal. Bound it so a stuck installer cannot hang the job.
  info "Installing WebView2 Runtime (a small window flashes briefly; this is normal)"
  local rc=0
  if have_cmd timeout; then
    run timeout 600 env WINEPREFIX="$WINEPREFIX" WINEARCH="$WINEARCH" WINEDEBUG=-all \
      WINEDLLOVERRIDES="winemenubuilder.exe=d" wine "$webview" || rc=$?
  else
    run env WINEPREFIX="$WINEPREFIX" WINEARCH="$WINEARCH" WINEDEBUG=-all \
      WINEDLLOVERRIDES="winemenubuilder.exe=d" wine "$webview" || rc=$?
  fi

  # The installer spawns MicrosoftEdgeUpdate.exe, which outlives it and stops
  # `wineserver -w` from returning. Shut this prefix's server down so the
  # runtime files are flushed to disk.
  env WINEPREFIX="$WINEPREFIX" WINEDEBUG=-all "${WINESERVER_BIN:-wineserver}" -k 2>/dev/null || true
  wine_wait_settled "WebView2 cleanup" 20

  if webview2_installed; then
    ok "WebView2 Runtime installed"
  else
    warn "WebView2 Runtime was not found after the installer ran (exit $rc).
       Login/store panels may be blank; re-run with Update after checking the log."
  fi
}

# install_csp_app — run the CSP installer in Wine.
# Args:    none
# Returns: 0
install_csp_app() {
  resolve_csp_installer "$CSP_VERSION"

  if [[ -n "$INSTALLER_URL" ]]; then
    download_file "$INSTALLER_URL" "$INSTALLER_PATH" "CSP installer ($INSTALLER_NAME)"
  else
    # Local custom file: copy into downloads for record.
    if [[ "$DRY_RUN" -eq 0 ]]; then
      cp -f "$CUSTOM_INSTALLER" "$INSTALLER_PATH"
    fi
    ok "Using local CSP installer: $CUSTOM_INSTALLER"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    ok "CSP installer launched (dry run)"
    return 0
  fi

  info "Launching CSP installer window. Complete it to continue..."
  _emit_event "running" "Complete the Clip Studio Paint installer window, then wait..." "" "install"
  run env WINEPREFIX="$WINEPREFIX" WINEARCH="$WINEARCH" WINEDLLOVERRIDES="winemenubuilder.exe=d" \
    wine "$INSTALLER_PATH" || warn "CSP installer exited with a non-zero status"
  wine_wait_settled "CSP installer"

  # Fail clearly if the user cancelled/closed the installer before it finished.
  if [[ -z "$(find_csp_exe)" ]]; then
    die "Clip Studio Paint was not found after the installer ran.
       Complete the official installer window, then re-run the install."
  fi
  ok "CSP installer step finished"
}

# find_csp_exe — locate CLIPStudioPaint.exe inside the prefix.
# Args:    none
# Prints:  path to exe or empty
# Returns: 0
find_csp_exe() {
  local candidates=(
    "$WINEPREFIX/drive_c/Program Files/CELSYS/CLIP STUDIO 1.5/CLIP STUDIO PAINT/CLIPStudioPaint.exe"
    "$WINEPREFIX/drive_c/Program Files (x86)/CELSYS/CLIP STUDIO 1.5/CLIP STUDIO PAINT/CLIPStudioPaint.exe"
  )
  local p
  for p in "${candidates[@]}"; do
    if [[ -f "$p" ]]; then echo "$p"; return 0; fi
  done
  find "$WINEPREFIX/drive_c" -type f -iname 'CLIPStudioPaint.exe' 2>/dev/null | head -n 1 || true
}

# find_clipstudio_exe — locate CLIPStudio.exe (dashboard) inside the prefix.
# Args:    none
# Prints:  path to exe or empty
# Returns: 0
find_clipstudio_exe() {
  local candidates=(
    "$WINEPREFIX/drive_c/Program Files/CELSYS/CLIP STUDIO 1.5/CLIP STUDIO/CLIPStudio.exe"
    "$WINEPREFIX/drive_c/Program Files (x86)/CELSYS/CLIP STUDIO 1.5/CLIP STUDIO/CLIPStudio.exe"
  )
  local p
  for p in "${candidates[@]}"; do
    if [[ -f "$p" ]]; then echo "$p"; return 0; fi
  done
  find "$WINEPREFIX/drive_c" -type f -iname 'CLIPStudio.exe' 2>/dev/null | head -n 1 || true
}

# create_launchers — create csp and clip-studio launcher scripts and symlinks.
# Args:    none
# Writes:  launcher scripts in APP_PATH and symlinks in LOCAL_BIN_DIR
# Returns: 0
create_launchers() {
  local paint_exe dashboard_exe paint_launcher dashboard_launcher
  paint_exe="$(find_csp_exe)"
  dashboard_exe="$(find_clipstudio_exe)"
  paint_launcher="$APP_PATH/csp"
  dashboard_launcher="$APP_PATH/clip-studio"

  if [[ -z "$paint_exe" && "$DRY_RUN" -eq 0 ]]; then
    warn "Could not locate CLIPStudioPaint.exe automatically; launcher will use a generic search path."
    paint_exe="$WINEPREFIX/drive_c/Program Files/CELSYS/CLIP STUDIO 1.5/CLIP STUDIO PAINT/CLIPStudioPaint.exe"
  fi
  if [[ -z "$dashboard_exe" && "$DRY_RUN" -eq 0 ]]; then
    warn "Could not locate CLIPStudio.exe automatically; dashboard launcher will use a generic search path."
    dashboard_exe="$WINEPREFIX/drive_c/Program Files/CELSYS/CLIP STUDIO 1.5/CLIP STUDIO/CLIPStudio.exe"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    ok "Launchers created (dry run)"
    return 0
  fi

  # shellcheck source=/dev/null
  source "$SCRIPT_DIR/launch.sh"
  write_paint_launcher "$paint_launcher" "$WINEPREFIX" "$WINEARCH" "$paint_exe"
  write_dashboard_launcher "$dashboard_launcher" "$WINEPREFIX" "$WINEARCH" "$dashboard_exe"

  ln -sfn "$paint_launcher" "$LOCAL_BIN_DIR/csp"
  ln -sfn "$dashboard_launcher" "$LOCAL_BIN_DIR/clip-studio"
  ok "Created launchers: $LOCAL_BIN_DIR/csp and $LOCAL_BIN_DIR/clip-studio"

  install_desktop_entries "$paint_launcher" "$dashboard_launcher" \
    "$ROOT_DIR/core/ui/assets" "$APP_NAME"
}

# write_manifest — write a simple install manifest for debugging/support.
# Args:    none
# Writes:  MANIFEST_FILE
# Returns: 0
write_manifest() {
  if [[ "$DRY_RUN" -eq 1 ]]; then ok "Manifest written (dry run)"; return 0; fi
  {
    echo "CSP Linux Installer Manifest"
    echo "Date: $(date -Is)"
    echo "App ID: $APP_ID"
    echo "App Path: $APP_PATH"
    echo "CSP Version: $CSP_VERSION"
    echo "CJK Mode: $CJK_MODE"
    echo "Winetricks Components: $WINETRICKS_COMPONENTS"
    echo "Patches: dcomp, mfplat, mfreadwrite, winegstreamer, gecko"
    echo "Wine Mode: $WINE_MODE"
    echo "Wine Version: $WINE_VERSION"
    echo "Wine Runtime: ${WINE_RUNTIME_KIND:-unknown}"
    echo "Wine Bin Dir: ${WINE_BIN_DIR:-system PATH}"
    echo "WINEPREFIX: $WINEPREFIX"
    echo "Config: $CONFIG_PATH"
    echo "Installer: $INSTALLER_NAME"
    echo "Installer URL: $INSTALLER_URL"
    echo "Installer Path: $INSTALLER_PATH"
    echo "Log: $LOG_FILE"
  } > "$MANIFEST_FILE"
  ok "Wrote manifest: $MANIFEST_FILE"
}

# run_install_pipeline — full install: components, patches, WebView2, fonts,
# CSP, launchers.
# Args:    none (options come from parse_csp_args)
# Reads:   CSP_VERSION, CJK_MODE, WINE_MODE, DRY_RUN
# Returns: 0 on success; exits via die on failure
run_install_pipeline() {
  progress_init "$LOG_FILE" "$STATE_FILE" "${CSP_INSTALL_STEPS:-10}"
  _log "CSP pipeline start (version=$CSP_VERSION cjk=$CJK_MODE wine=$WINE_MODE)"

  step "Prepare"
  ensure_dirs
  resolve_csp_installer "$CSP_VERSION"
  ok "Preparation complete"

  step "Check prerequisites"
  check_prereqs
  # Written here so the config records the resolved Wine runtime.
  write_config

  step "Prepare Wine prefix"
  ensure_prefix

  step "Install Windows components"
  install_winetricks_components
  install_gecko

  step "Apply compatibility patches"
  configure_wine
  install_dcomp_patch
  install_media_patches

  step "Install WebView2"
  install_webview2

  step "Install CJK fonts"
  install_cjk_fonts

  step "Install Clip Studio Paint"
  install_csp_app

  step "Create launchers and desktop entries"
  create_launchers

  step "Finalize"
  write_manifest
  mark_done "Clip Studio Paint installation completed. Launch Clip Studio to sign in and activate your license."

  trap - EXIT
}

# run_update_pipeline — maintenance pass for an existing install: refresh the
# launchers, config and manifest without downloading or reinstalling anything.
# Args:    none (options come from parse_csp_args)
# Returns: 0 on success; exits via die on failure
run_update_pipeline() {
  progress_init "$LOG_FILE" "$STATE_FILE" 4
  _log "CSP update pass (version=$CSP_VERSION cjk=$CJK_MODE wine=$WINE_MODE)"

  step "Prepare"
  ensure_dirs
  resolve_csp_installer "$CSP_VERSION"
  ok "Preparation complete"

  step "Check prerequisites"
  check_prereqs
  write_config

  step "Refresh launchers"
  create_launchers

  step "Finalize"
  write_manifest
  mark_done "Launchers and settings refreshed. Launch Clip Studio to sign in and activate your license."

  trap - EXIT
}

# run_update_wine_pipeline — refresh the bundled Wine runtime and update the
# existing prefix in place; CSP itself and the fonts are left untouched.
# Args:    none (options come from parse_csp_args)
# Returns: 0 on success; exits via die on failure
run_update_wine_pipeline() {
  progress_init "$LOG_FILE" "$STATE_FILE" 5
  _log "CSP Wine update pass (wine=$WINE_MODE ${WINE_VERSION})"

  step "Prepare"
  ensure_dirs
  resolve_csp_installer "$CSP_VERSION"

  step "Refresh Wine runtime"
  if [[ "$WINE_MODE" == "bundled" && "${DRY_RUN:-0}" -eq 0 ]]; then
    info "Removing the bundled Wine runtime for a fresh download"
    rm -rf "$(wine_dir)"
  fi
  check_prereqs

  step "Update Wine prefix"
  ensure_prefix
  if [[ "${DRY_RUN:-0}" -eq 0 && -d "$WINEPREFIX/drive_c" ]]; then
    run wineboot -u || true
    wine_wait_settled "Wine update"
  fi
  write_config

  # The runtime was replaced, so the native patch DLLs must be re-applied.
  step "Reapply compatibility patches"
  configure_wine
  install_dcomp_patch
  install_media_patches

  step "Finalize"
  write_manifest
  mark_done "Wine runtime updated. Launch Clip Studio to sign in and activate your license."

  trap - EXIT
}

# main_csp — run the selected CSP pipeline mode.
# Args:    $@ = pipeline args
# Returns: 0 on success
main_csp() {
  parse_csp_args "$@"
  case "$CSP_MODE" in
    install)      run_install_pipeline ;;
    update)       run_update_pipeline ;;
    update-wine)  run_update_wine_pipeline ;;
    *) die "Unknown mode: $CSP_MODE (expected install, update or update-wine)" ;;
  esac
}

# Run only when executed directly; sourcing (tests/tools) just defines functions.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main_csp "$@"
fi
