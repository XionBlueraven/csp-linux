#!/usr/bin/env bash
# app/launch.sh - launcher and desktop-entry generation for Clip Studio Paint.
# Sourced by app/csp.sh. Contains CSP-specific launcher content.

# write_common_env — print the shared Wine/DXVK environment for a launcher.
# Args:    $1 = wineprefix, $2 = winearch
# Prints:  shell export lines (heredoc-safe, escaped for the caller)
# Returns: 0
write_common_env() {
  local prefix="$1" arch="$2"
  cat <<ENV
export WINEPREFIX="\${WINEPREFIX:-$prefix}"
export WINEARCH="\${WINEARCH:-$arch}"
export WINEDEBUG="\${WINEDEBUG:--all}"
export WINEESYNC="\${WINEESYNC:-1}"
export WINEFSYNC="\${WINEFSYNC:-1}"
export DXVK_STATE_CACHE="\${DXVK_STATE_CACHE:-1}"
export DXVK_STATE_CACHE_PATH="\${DXVK_STATE_CACHE_PATH:-\$WINEPREFIX}"
export mesa_glthread="\${mesa_glthread:-true}"

# Use the bundled Wine runtime recorded by the installer (no-op for system Wine).
if [[ "\${WINE_RUNTIME_KIND:-}" == "bundled" && -n "\${WINE_BIN_DIR:-}" ]]; then
  export PATH="\$WINE_BIN_DIR:\$PATH"
  export WINESERVER="\$WINE_BIN_DIR/wineserver"
fi
ENV
}

# write_paint_launcher — create the Clip Studio Paint launcher script.
# Args:    $1 = launcher path, $2 = wineprefix, $3 = winearch, $4 = target exe
# Writes:  launcher file
# Returns: 0
write_paint_launcher() {
  local launcher="$1" prefix="$2" arch="$3" exe="$4"
  {
    cat <<'HEAD'
#!/usr/bin/env bash
# Launcher for Clip Studio Paint (painting app).
# Generated/managed by csp-linux installer.

set -Eeuo pipefail

CONFIG_PATH="${XDG_CONFIG_HOME:-$HOME/.config}/csp-rc"
if [[ -f "$CONFIG_PATH" ]]; then
  # shellcheck source=/dev/null
  source "$CONFIG_PATH"
fi

HEAD
    write_common_env "$prefix" "$arch"
    cat <<'BODY'

WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="${WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS:---no-sandbox --disable-gpu-compositing --disable-gpu-vsync --in-process-gpu --disable-background-networking --no-first-run --disable-sync --disable-renderer-accessibility --disable-extensions --disable-component-extensions-with-background-pages --disable-features=msEdgeSidebar}"
export WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS

BODY
    cat <<LAUNCH
TARGET_EXE="\${CSP_PAINT_EXE:-$exe}"
if [[ ! -f "\$TARGET_EXE" ]]; then
  TARGET_EXE=\$(find "\$WINEPREFIX/drive_c" -type f -iname 'CLIPStudioPaint.exe' 2>/dev/null | head -n 1 || true)
fi
if [[ -z "\$TARGET_EXE" || ! -f "\$TARGET_EXE" ]]; then
  echo "Clip Studio Paint executable not found in \$WINEPREFIX" >&2
  exit 1
fi

cd "\$(dirname "\$TARGET_EXE")" 2>/dev/null || true
exec wine "\$TARGET_EXE" "\$@"
LAUNCH
  } > "$launcher"
  chmod +x "$launcher"
}

# write_dashboard_launcher — create the CLIP STUDIO dashboard launcher script.
# Args:    $1 = launcher path, $2 = wineprefix, $3 = winearch, $4 = target exe
# Writes:  launcher file
# Returns: 0
write_dashboard_launcher() {
  local launcher="$1" prefix="$2" arch="$3" exe="$4"
  {
    cat <<'HEAD'
#!/usr/bin/env bash
# Launcher for CLIP STUDIO dashboard (login/materials).
# Generated/managed by csp-linux installer.

set -Eeuo pipefail

CONFIG_PATH="${XDG_CONFIG_HOME:-$HOME/.config}/csp-rc"
if [[ -f "$CONFIG_PATH" ]]; then
  # shellcheck source=/dev/null
  source "$CONFIG_PATH"
fi

HEAD
    write_common_env "$prefix" "$arch"
    cat <<'BODY'

# WebView2 flags to improve dashboard/login behavior in Wine.
WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS="${WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS:---no-sandbox --disable-gpu-compositing --disable-gpu-vsync --in-process-gpu --disable-background-networking --no-first-run --disable-sync --disable-renderer-accessibility --disable-extensions --disable-component-extensions-with-background-pages --disk-cache-size=33554432 --disable-features=msEdgeSidebar}"
export WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS

BODY
    cat <<LAUNCH
TARGET_EXE="\${CSP_DASHBOARD_EXE:-$exe}"
if [[ ! -f "\$TARGET_EXE" ]]; then
  TARGET_EXE=\$(find "\$WINEPREFIX/drive_c" -type f -iname 'CLIPStudio.exe' 2>/dev/null | head -n 1 || true)
fi
if [[ -z "\$TARGET_EXE" || ! -f "\$TARGET_EXE" ]]; then
  echo "CLIP STUDIO executable not found in \$WINEPREFIX" >&2
  exit 1
fi

cd "\$(dirname "\$TARGET_EXE")" 2>/dev/null || true
exec wine "\$TARGET_EXE" "\$@"
LAUNCH
  } > "$launcher"
  chmod +x "$launcher"
}

# install_desktop_entries — install .desktop files and icons for both apps.
# Args:    $1 = paint launcher, $2 = dashboard launcher, $3 = asset dir, $4 = app name
# Reads:   LOCAL_BIN_DIR (for the PATH note is not needed here)
# Writes:  ~/.local/share/applications/*.desktop, icon files
# Returns: 0
install_desktop_entries() {
  local paint="$1" dashboard="$2" assets="$3" app_name="${4:-Clip Studio Paint}"
  local apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  local icon_root="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"
  mkdir -p "$apps_dir" "$icon_root"

  local icon_src="$assets/logo-csp-mark.png"
  local paint_icon="$icon_root/clipstudiopaint.png"
  local dash_icon="$icon_root/clipstudio.png"
  if [[ -f "$icon_src" ]]; then
    cp -f "$icon_src" "$paint_icon" 2>/dev/null || true
    cp -f "$icon_src" "$dash_icon" 2>/dev/null || true
  fi

  cat > "$apps_dir/clipstudiopaint.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=$app_name
Comment=Unofficial Clip Studio Paint on Linux (Wine)
Exec=$paint
Terminal=false
Categories=Graphics;2DGraphics;
StartupWMClass=clipstudiopaint.exe
Icon=$paint_icon
DESKTOP

  cat > "$apps_dir/clipstudio.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=CLIP STUDIO
Comment=Sign in, activate your licence and browse materials
Exec=$dashboard
Terminal=false
Categories=Graphics;
StartupWMClass=clipstudio.exe
Icon=$dash_icon
DESKTOP

  chmod +x "$apps_dir/clipstudiopaint.desktop" "$apps_dir/clipstudio.desktop" 2>/dev/null || true
  have_cmd update-desktop-database && update-desktop-database "$apps_dir" >/dev/null 2>&1 || true
  have_cmd gtk-update-icon-cache && gtk-update-icon-cache -f -t "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" >/dev/null 2>&1 || true
  ok "Installed desktop entries and icons"
}
