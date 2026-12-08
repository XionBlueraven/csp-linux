#!/usr/bin/env bash
# core/net.sh - download and checksum helpers.
# Sourced by app scripts. No app-specific names here.

# download_file — download a URL to a destination path (cached if present).
# Args:    $1 = URL, $2 = destination path, $3 = label
# Reads:   DRY_RUN, LOG_FILE, VERBOSE
# Writes:  $2 (and a temporary $2.part while downloading)
# Returns: 0 on success or cache hit; exits via die on failure
download_file() {
  local url="$1" dest="$2" label="$3"
  if [[ -f "$dest" && -s "$dest" ]]; then
    ok "$label (cached)"
    return 0
  fi
  if [[ "${DRY_RUN:-0}" -eq 1 ]]; then
    ok "$label (dry run)"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  local tmp="${dest}.part"
  info "Downloading $label"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --retry-delay 2 --progress-bar -o "$tmp" "$url" >> "${LOG_FILE:-/dev/null}" 2>&1 \
      || { rm -f "$tmp"; die "Download failed: $label"; }
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$tmp" "$url" >> "${LOG_FILE:-/dev/null}" 2>&1 \
      || { rm -f "$tmp"; die "Download failed: $label"; }
  else
    die "Neither curl nor wget is available to download $label."
  fi
  mv -f "$tmp" "$dest"
  ok "$label"
}

# verify_sha256 — verify a file against an expected SHA-256 digest.
# Args:    $1 = file path, $2 = expected digest (empty to skip), $3 = label
# Returns: 0 if the digest matches or none was provided; exits via die on mismatch
verify_sha256() {
  local file="$1" expected="$2" label="$3"
  [[ -n "$expected" ]] || return 0
  [[ "${DRY_RUN:-0}" -eq 1 ]] && return 0
  [[ -f "$file" ]] || die "Cannot verify $label: file missing ($file)"
  local actual
  actual=$(sha256sum "$file" | cut -d' ' -f1)
  if [[ "$actual" != "$expected" ]]; then
    rm -f "$file"
    die "Checksum mismatch for $label (expected $expected, got $actual). The download was removed; re-run to retry."
  fi
  ok "$label checksum verified"
}
