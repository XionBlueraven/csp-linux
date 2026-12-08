#!/usr/bin/env bash
# app/patches.sh - Clip Studio compatibility patches (dcomp + media).
# Sourced by app/csp.sh after core/wine.sh and core/net.sh. The binaries are
# fetched at install time (never bundled): the dcomp patch is what makes the
# WebView2 login/store panels draw instead of staying blank, and the
# mfplat/mfreadwrite/winegstreamer trio restores video export.
#
# Upstream (community CSP-on-Linux work):
#   https://github.com/parka6060/CSPenguin-Installer

# wine_runtime_home — print the bundled Wine home directory.
# Args:    none
# Reads:   APP_PATH, WINE_VERSION
# Prints:  directory path (falls back to the core/wine.sh definition)
# Returns: 0
wine_runtime_home() {
  if declare -F wine_dir >/dev/null 2>&1; then
    wine_dir
  else
    printf '%s' "${APP_PATH:-$HOME/.local/share/clip-studio}/runtime/wine-${WINE_VERSION:-11.4}"
  fi
}

# wine_lib_subdir — locate a library subdirectory inside the bundled runtime.
# Args:    $1 = subdirectory name (e.g. x86_64-windows, x86_64-unix)
# Reads:   APP_PATH, WINE_VERSION
# Prints:  absolute directory path
# Returns: 0 when found, 1 otherwise
wine_lib_subdir() {
  local sub="$1" home d
  home="$(wine_runtime_home)"
  for d in "$home/lib/wine/$sub" "$home/lib64/wine/$sub" "$home/lib/$sub" "$home/lib64/$sub"; do
    if [[ -d "$d" ]]; then
      printf '%s' "$d"
      return 0
    fi
  done
  return 1
}

# patch_fetch — download a patch asset and verify its checksum.
# Args:    $1 = URL, $2 = expected SHA-256 (empty to skip), $3 = dest, $4 = label
# Reads:   DRY_RUN, LOG_FILE
# Writes:  $3
# Returns: 0 on success (or dry-run); exits via die on failure
patch_fetch() {
  local url="$1" sha="$2" dest="$3" label="$4"
  download_file "$url" "$dest" "$label"
  verify_sha256 "$dest" "$sha" "$label"
}

# patch_reg_override — set a per-application DLL override in the prefix.
# Args:    $1 = dll name (without .dll), $2 = load order (e.g. native,builtin)
# Reads:   WINEPREFIX
# Returns: 0 (failures only warn)
patch_reg_override() {
  local dll="$1" order="$2"
  run env WINEPREFIX="$WINEPREFIX" wine reg add \
    "HKCU\\Software\\Wine\\DllOverrides" /v "$dll" /t REG_SZ /d "$order" /f \
    || warn "Could not set the $dll DLL override"
}

# install_dcomp_patch — install the native dcomp component (login/store panels).
# Args:    none
# Reads:   WINEPREFIX, DOWNLOADS_PATH, DCOMP_URL, DCOMP_SHA256,
#          WINPTHREAD_URL, WINPTHREAD_SHA256, DRY_RUN
# Writes:  dlls under system32 and the bundled runtime; HKCU DllOverrides
# Returns: 0 (a failed patch warns but does not abort the install)
install_dcomp_patch() {
  local dcomp="$DOWNLOADS_PATH/patches/dcomp.dll"
  local pthread="$DOWNLOADS_PATH/patches/libwinpthread-1.dll"
  local sys32="$WINEPREFIX/drive_c/windows/system32" dir sub

  patch_fetch "${DCOMP_URL:?}" "${DCOMP_SHA256:-}" "$dcomp" "dcomp patch"
  patch_fetch "${WINPTHREAD_URL:?}" "${WINPTHREAD_SHA256:-}" "$pthread" "dcomp pthread helper"
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "dcomp patch applied (dry run)"
    return 0
  fi

  mkdir -p "$sys32"
  cp -f "$dcomp" "$sys32/dcomp.dll" || { warn "Could not copy dcomp.dll into system32"; return 0; }
  cp -f "$pthread" "$sys32/libwinpthread-1.dll" || warn "Could not copy libwinpthread-1.dll into system32"

  # Mirror into the bundled runtime so the native load resolves even for
  # processes started without this prefix's system32 first.
  for sub in x86_64-windows i386-windows; do
    if dir=$(wine_lib_subdir "$sub"); then
      cp -f "$dcomp" "$dir/dcomp.dll" 2>/dev/null || true
      cp -f "$pthread" "$dir/libwinpthread-1.dll" 2>/dev/null || true
    fi
  done

  patch_reg_override dcomp "native,builtin"
  ok "dcomp patch installed (login/store panels)"
}

# install_media_patches — install mfplat/mfreadwrite/winegstreamer (video export).
# Args:    none
# Reads:   WINEPREFIX, DOWNLOADS_PATH, WINE_VERSION, WINE_RUNTIME_KIND,
#          PATCH_BASE_URL, PATCH_WINE_VERSION, *_SHA256, DRY_RUN
# Writes:  dlls under system32 and the bundled runtime; HKCU DllOverrides
# Returns: 0 (skips with a warning when the bundled runtime is not in use)
install_media_patches() {
  if [[ "${WINE_RUNTIME_KIND:-}" != "bundled" ]]; then
    warn "Video-export patches need the bundled Wine runtime; skipping (using system Wine)"
    return 0
  fi

  local ver="$WINE_VERSION"
  local win_base="$PATCH_BASE_URL/patches/x86_64-windows-wine${ver}"
  local unix_base="$PATCH_BASE_URL/patches/x86_64-unix-wine${ver}"
  local sha_mfplat="" sha_mfread="" sha_wgd="" sha_wgs=""
  # Checksums are only published/pinned for the supported Wine version.
  if [[ "$ver" == "${PATCH_WINE_VERSION:-11.4}" ]]; then
    sha_mfplat="${MFPLAT_SHA256:-}"
    sha_mfread="${MFREADWRITE_SHA256:-}"
    sha_wgd="${WINEGSTREAMER_DLL_SHA256:-}"
    sha_wgs="${WINEGSTREAMER_SO_SHA256:-}"
  fi

  local mfplat="$DOWNLOADS_PATH/patches/mfplat.dll"
  local mfread="$DOWNLOADS_PATH/patches/mfreadwrite.dll"
  local wgd="$DOWNLOADS_PATH/patches/winegstreamer.dll"
  local wgs="$DOWNLOADS_PATH/patches/winegstreamer.so"
  patch_fetch "$win_base/mfplat.dll" "$sha_mfplat" "$mfplat" "mfplat patch"
  patch_fetch "$win_base/mfreadwrite.dll" "$sha_mfread" "$mfread" "mfreadwrite patch"
  patch_fetch "$win_base/winegstreamer.dll" "$sha_wgd" "$wgd" "winegstreamer (PE) patch"
  patch_fetch "$unix_base/winegstreamer.so" "$sha_wgs" "$wgs" "winegstreamer (Unix) patch"
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "video-export patches applied (dry run)"
    return 0
  fi

  local sys32="$WINEPREFIX/drive_c/windows/system32" dir sub applied=0
  mkdir -p "$sys32"
  for sub in x86_64-windows i386-windows; do
    if dir=$(wine_lib_subdir "$sub"); then
      cp -f "$mfplat" "$dir/mfplat.dll" 2>/dev/null || true
      cp -f "$mfread" "$dir/mfreadwrite.dll" 2>/dev/null || true
      cp -f "$wgd" "$dir/winegstreamer.dll" 2>/dev/null || true
      applied=1
    fi
  done
  if dir=$(wine_lib_subdir x86_64-unix); then
    cp -f "$wgs" "$dir/winegstreamer.so" 2>/dev/null || true
    applied=1
  fi
  # Native copies in system32 are found first via the overrides below.
  cp -f "$mfplat" "$sys32/mfplat.dll" 2>/dev/null || true
  cp -f "$mfread" "$sys32/mfreadwrite.dll" 2>/dev/null || true
  cp -f "$wgd" "$sys32/winegstreamer.dll" 2>/dev/null || true

  patch_reg_override mfplat "native,builtin"
  patch_reg_override mfreadwrite "native,builtin"

  if [[ $applied -eq 1 ]]; then
    ok "Video-export patches installed (mfplat/winegstreamer)"
  else
    warn "Video-export patches fetched but the Wine runtime layout was not recognised"
  fi
}

# install_gecko — install Wine Gecko (the MSHTML engine) into the prefix.
# Args:    none
# Reads:   WINEPREFIX, DOWNLOADS_PATH, GECKO_VERSION, GECKO_URL, GECKO_SHA256,
#          DRY_RUN
# Returns: 0 (a failed Gecko install only warns)
install_gecko() {
  local msi="$DOWNLOADS_PATH/wine-gecko-${GECKO_VERSION}-x86_64.msi"
  local marker="$WINEPREFIX/drive_c/windows/system32/gecko/$GECKO_VERSION/wine_gecko"

  if [[ -d "$marker" ]]; then
    ok "Wine Gecko ${GECKO_VERSION} (already installed)"
    return 0
  fi
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "Wine Gecko ${GECKO_VERSION} (dry run)"
    return 0
  fi

  download_file "$GECKO_URL" "$msi" "Wine Gecko ${GECKO_VERSION}"
  verify_sha256 "$msi" "${GECKO_SHA256:-}" "Wine Gecko ${GECKO_VERSION}"
  info "Installing Wine Gecko ${GECKO_VERSION}"
  if run env WINEPREFIX="$WINEPREFIX" WINEDEBUG=-all wine msiexec /i "$msi" /qn; then
    [[ -d "$marker" ]] && ok "Wine Gecko ${GECKO_VERSION} installed" || warn "Wine Gecko ${GECKO_VERSION} did not fully install"
  else
    warn "Wine Gecko ${GECKO_VERSION} installer failed; continuing"
  fi
}
