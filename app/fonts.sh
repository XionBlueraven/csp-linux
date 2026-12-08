#!/usr/bin/env bash
# app/fonts.sh - CJK font installation for the CSP Wine prefix.
# Sourced by app/csp.sh. Implements the 4-state selector:
#   none | wqy (fast) | sourcehan (full) | both
# Fonts are installed privately inside the prefix; no system font packages
# are installed or removed.

# --- Data -------------------------------------------------------------------

# Windows font names that CSP/Windows apps may request, mapped to the family
# that should answer them. Order: SC, TC, JA, KR.
CJK_ALIAS_SOURCES=(
  "Dengxian" "FangSong" "KaiTi" "Microsoft YaHei" "Microsoft YaHei UI"
  "NSimSun" "SimHei" "SimKai" "SimSun" "SimSun-ExtB"
  "DFKai-SB" "Microsoft JhengHei" "Microsoft JhengHei UI"
  "MingLiU" "PMingLiU" "MingLiU-ExtB" "PMingLiU-ExtB"
  "Meiryo" "Meiryo UI" "MS Gothic" "MS PGothic" "MS Mincho" "MS PMincho"
  "MS UI Gothic" "UD Digi KyoKasho N-R" "UD Digi KyoKasho NK-R"
  "UD Digi KyoKasho NP-R" "Yu Gothic" "Yu Gothic UI" "Yu Mincho"
  "メイリオ" "ＭＳ ゴシック" "ＭＳ Ｐゴシック" "ＭＳ 明朝" "ＭＳ Ｐ明朝"
  "Batang" "BatangChe" "Dotum" "DotumChe" "Gulim" "GulimChe"
  "Gungsuh" "GungsuhChe" "Malgun Gothic"
  "바탕" "바탕체" "돋움" "돋움체" "굴림" "굴림체" "맑은 고딕"
)

# Region each alias maps to when Source Han Sans is installed (sc|tc|ja|kr).
CJK_ALIAS_REGION=(
  sc sc sc sc sc sc sc sc sc sc
  tc tc tc tc tc tc tc
  ja ja ja ja ja ja ja ja ja ja ja ja ja ja ja ja ja
  kr kr kr kr kr kr kr kr kr kr kr kr kr kr kr
)

# Source Han Sans face names registered in the prefix (one .ttc, many faces).
CSH_FACES=(
  "Source Han Sans" "Source Han Sans ExtraLight" "Source Han Sans Light"
  "Source Han Sans Normal" "Source Han Sans Medium" "Source Han Sans Bold"
  "Source Han Sans Heavy"
  "Source Han Sans SC ExtraLight" "Source Han Sans SC Light"
  "Source Han Sans SC Normal" "Source Han Sans SC" "Source Han Sans SC Medium"
  "Source Han Sans SC Bold" "Source Han Sans SC Heavy"
  "Source Han Sans TC ExtraLight" "Source Han Sans TC Light"
  "Source Han Sans TC Normal" "Source Han Sans TC" "Source Han Sans TC Medium"
  "Source Han Sans TC Bold" "Source Han Sans TC Heavy"
  "Source Han Sans K ExtraLight" "Source Han Sans K Light"
  "Source Han Sans K Normal" "Source Han Sans K" "Source Han Sans K Medium"
  "Source Han Sans K Bold" "Source Han Sans K Heavy"
)

# --- Paths ------------------------------------------------------------------

# cjk_fonts_dir — print the prefix's Windows Fonts directory.
# Args:    none
# Reads:   WINEPREFIX
# Prints:  directory path
# Returns: 0
cjk_fonts_dir() {
  printf '%s' "$WINEPREFIX/drive_c/windows/Fonts"
}

# cjk_temp_dir — print the prefix's Windows Temp directory (for .reg staging).
# Args:    none
# Reads:   WINEPREFIX
# Prints:  directory path
# Returns: 0
cjk_temp_dir() {
  printf '%s' "$WINEPREFIX/drive_c/windows/Temp"
}

# --- Downloads --------------------------------------------------------------

# cjk_fetch_wqy — download and extract WenQuanYi Micro Hei into the cache.
# Args:    none
# Reads:   WQY_URL, WQY_SHA256, DOWNLOADS_PATH, DRY_RUN
# Sets:    WQY_TTC (path to wqy-microhei.ttc)
# Returns: 0 on success; exits via die on failure
cjk_fetch_wqy() {
  local tarball extract_dir
  tarball="$DOWNLOADS_PATH/$(basename "$WQY_URL")"
  WQY_TTC="$DOWNLOADS_PATH/wqy-microhei.ttc"

  if [[ -f "$WQY_TTC" && -s "$WQY_TTC" ]]; then
    ok "WenQuanYi Micro Hei (cached)"
    return 0
  fi
  download_file "$WQY_URL" "$tarball" "WenQuanYi Micro Hei font"
  verify_sha256 "$tarball" "$WQY_SHA256" "WenQuanYi Micro Hei font"
  [[ "${DRY_RUN:-0}" -eq 1 ]] && return 0

  extract_dir="$(mktemp -d "${TMPDIR:-/tmp}/csp-wqy.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -rf -- '$extract_dir'" RETURN
  run tar -xzf "$tarball" -C "$extract_dir" || die "Could not extract WenQuanYi font archive"
  local found
  found=$(find "$extract_dir" -type f -name 'wqy-microhei.ttc' | head -n 1)
  [[ -n "$found" ]] || die "wqy-microhei.ttc not found in the font archive"
  cp -f "$found" "$WQY_TTC"
  ok "WenQuanYi Micro Hei ready"
}

# cjk_fetch_sourcehan — download and extract Source Han Sans into the cache.
# Args:    none
# Reads:   SOURCEHANSANS_URL, SOURCEHANSANS_SHA256, DOWNLOADS_PATH, DRY_RUN
# Sets:    CSH_TTC (path to sourcehansans.ttc)
# Returns: 0 on success; exits via die on failure
cjk_fetch_sourcehan() {
  local zip
  zip="$DOWNLOADS_PATH/$(basename "$SOURCEHANSANS_URL")"
  CSH_TTC="$DOWNLOADS_PATH/sourcehansans.ttc"

  if [[ -f "$CSH_TTC" && -s "$CSH_TTC" ]]; then
    ok "Source Han Sans (cached)"
    return 0
  fi
  download_file "$SOURCEHANSANS_URL" "$zip" "Source Han Sans font (~100 MB)"
  verify_sha256 "$zip" "$SOURCEHANSANS_SHA256" "Source Han Sans font"
  [[ "${DRY_RUN:-0}" -eq 1 ]] && return 0

  if ! have_cmd unzip; then
    die "unzip is required to unpack Source Han Sans.
       Fix: $(pkg_hint unzip)"
  fi
  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/csp-csh.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmp'" RETURN
  run unzip -o -j "$zip" 'SourceHanSans.ttc' -d "$tmp" >/dev/null 2>&1 \
    || die "Could not unpack SourceHanSans.ttc from $zip"
  [[ -f "$tmp/SourceHanSans.ttc" ]] || die "SourceHanSans.ttc not found in the font archive"
  cp -f "$tmp/SourceHanSans.ttc" "$CSH_TTC"
  ok "Source Han Sans ready"
}

# --- Prefix file management -------------------------------------------------

# cjk_sync_files — copy or remove font files in the prefix for the mode.
# Args:    $1 = mode (none|wqy|sourcehan|both)
# Reads:   WQY_TTC, CSH_TTC, DRY_RUN
# Returns: 0
cjk_sync_files() {
  local mode="$1" fonts
  fonts=$(cjk_fonts_dir)
  [[ "${DRY_RUN:-0}" -eq 1 ]] && { ok "Font files synced (dry run)"; return 0; }
  mkdir -p "$fonts"

  case "$mode" in
    wqy)
      cp -f "$WQY_TTC" "$fonts/wqy-microhei.ttc"
      rm -f "$fonts/sourcehansans.ttc"
      ok "Installed WenQuanYi Micro Hei into the prefix"
      ;;
    sourcehan)
      cp -f "$CSH_TTC" "$fonts/sourcehansans.ttc"
      rm -f "$fonts/wqy-microhei.ttc"
      ok "Installed Source Han Sans into the prefix"
      ;;
    both)
      cp -f "$CSH_TTC" "$fonts/sourcehansans.ttc"
      cp -f "$WQY_TTC" "$fonts/wqy-microhei.ttc"
      ok "Installed Source Han Sans + WenQuanYi Micro Hei into the prefix"
      ;;
    none)
      rm -f "$fonts/sourcehansans.ttc" "$fonts/wqy-microhei.ttc"
      info "No CJK fonts installed"
      ;;
  esac
}

# --- Registry ---------------------------------------------------------------

# cjk_reg_escape — escape a string for use inside a .reg quoted value.
# Args:    $1 = raw string
# Prints:  escaped string
# Returns: 0
cjk_reg_escape() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '%s' "$s"
}

# cjk_build_reg — generate the .reg file describing the font mode.
# Args:    $1 = mode (none|wqy|sourcehan|both), $2 = output .reg path
# Writes:  $2
# Returns: 0
cjk_build_reg() {
  local mode="$1" out="$2" face alias region target

  {
    printf 'REGEDIT4\n\n'
    printf '[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\Fonts]\n'
    case "$mode" in
      sourcehan|both)
        for face in "${CSH_FACES[@]}"; do
          printf '"%s (TrueType)"="sourcehansans.ttc"\n' "$(cjk_reg_escape "$face")"
        done
        ;;
      *)
        for face in "${CSH_FACES[@]}"; do
          printf '"%s (TrueType)"=-\n' "$(cjk_reg_escape "$face")"
        done
        ;;
    esac
    case "$mode" in
      wqy|both)
        printf '"WenQuanYi Micro Hei (TrueType)"="wqy-microhei.ttc"\n'
        printf '"WenQuanYi Micro Hei Light (TrueType)"="wqy-microhei.ttc"\n'
        ;;
      *)
        printf '"WenQuanYi Micro Hei (TrueType)"=-\n'
        printf '"WenQuanYi Micro Hei Light (TrueType)"=-\n'
        ;;
    esac

    printf '\n[HKEY_CURRENT_USER\\Software\\Wine\\Fonts\\Replacements]\n'
    if [[ "$mode" == "none" ]]; then
      for alias in "${CJK_ALIAS_SOURCES[@]}"; do
        printf '"%s"=-\n' "$(cjk_reg_escape "$alias")"
      done
    else
      local i=0
      for alias in "${CJK_ALIAS_SOURCES[@]}"; do
        region="${CJK_ALIAS_REGION[$i]:-ja}"
        i=$((i + 1))
        if [[ "$mode" == "wqy" ]]; then
          target="WenQuanYi Micro Hei"
        else
          # sourcehan/both: locale-correct Source Han family wins.
          case "$region" in
            sc) target="Source Han Sans SC" ;;
            tc) target="Source Han Sans TC" ;;
            kr) target="Source Han Sans K" ;;
            *)  target="Source Han Sans" ;;
          esac
        fi
        printf '"%s"="%s"\n' "$(cjk_reg_escape "$alias")" "$(cjk_reg_escape "$target")"
      done
    fi
  } > "$out"
}

# cjk_apply_reg — apply the generated .reg file to the prefix.
# Args:    $1 = mode
# Reads:   DRY_RUN, WINEPREFIX
# Returns: 0
cjk_apply_reg() {
  local mode="$1" reg
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then ok "Font registry applied (dry run)"; return 0; fi
  reg="$(cjk_temp_dir)/cjk-fonts.reg"
  mkdir -p "$(cjk_temp_dir)"
  cjk_build_reg "$mode" "$reg"
  info "Applying font registry ($mode)"
  if ! run wine regedit /S "$reg"; then
    warn "Font registry could not be applied; fonts are installed but aliases may be missing"
    return 0
  fi
  ok "Font registry applied"
}

# --- Entry point ------------------------------------------------------------

# install_cjk_fonts — install the selected CJK font option into the prefix.
# Args:    none
# Reads:   CJK_MODE, WINEPREFIX, DOWNLOADS_PATH
# Returns: 0 (never fails the pipeline; individual problems are warnings)
install_cjk_fonts() {
  case "$CJK_MODE" in
    none)
      info "CJK fonts: skipped"
      cjk_sync_files none
      cjk_apply_reg none
      return 0
      ;;
    wqy|sourcehan|both) ;;
    *)
      warn "Unknown CJK mode '$CJK_MODE'; skipping"
      return 0
      ;;
  esac

  if [[ "$CJK_MODE" == "wqy" || "$CJK_MODE" == "both" ]]; then
    cjk_fetch_wqy
  fi
  if [[ "$CJK_MODE" == "sourcehan" || "$CJK_MODE" == "both" ]]; then
    cjk_fetch_sourcehan
  fi
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "CJK fonts installed ($CJK_MODE, dry run)"
    return 0
  fi

  cjk_sync_files "$CJK_MODE"
  cjk_apply_reg "$CJK_MODE"

  case "$CJK_MODE" in
    wqy)      ok "CJK fonts: WenQuanYi Micro Hei (fast)" ;;
    sourcehan) ok "CJK fonts: Source Han Sans (full; adds startup time)" ;;
    both)     ok "CJK fonts: Source Han Sans + WenQuanYi Micro Hei" ;;
  esac
}
