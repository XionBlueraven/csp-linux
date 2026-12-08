#!/usr/bin/env bash
# core/pkg.sh - package-manager helpers and dependency checks.
# Sourced by install.sh. No app-specific names here.

# pkg_detect — detect the available package manager.
# Args:    none
# Prints:  pacman | apt | dnf | unknown
# Returns: 0
pkg_detect() {
  if command -v pacman >/dev/null 2>&1; then echo "pacman"; return 0; fi
  if command -v apt >/dev/null 2>&1; then echo "apt"; return 0; fi
  if command -v dnf >/dev/null 2>&1; then echo "dnf"; return 0; fi
  echo "unknown"
}

# pkg_install — install packages using the detected package manager.
# Args:    $@ = package names
# Reads:   sudo availability
# Returns: 0 on success, non-zero on failure
pkg_install() {
  local pm
  pm=$(pkg_detect)
  case "$pm" in
    pacman) sudo pacman -S --needed --noconfirm "$@" ;;
    apt)    sudo apt-get update && sudo apt-get install -y "$@" ;;
    dnf)    sudo dnf install -y "$@" ;;
    *)      return 1 ;;
  esac
}

# have_cmd — check if a command exists.
# Args:    $1 = command name
# Returns: 0 if found, 1 otherwise
have_cmd() { command -v "$1" >/dev/null 2>&1; }

# ensure_browser — print a browser command suitable for app mode.
# Args:    none
# Prints:  browser command name/path, or empty
# Returns: 0 if a browser exists, 1 otherwise
ensure_browser() {
  local b
  for b in chromium chromium-browser google-chrome-stable google-chrome brave brave-browser microsoft-edge firefox xdg-open; do
    if have_cmd "$b"; then
      echo "$b"
      return 0
    fi
  done
  return 1
}

# ensure_server_helper — ensure a local HTTP helper is available.
# Args:    $1 = cache bin dir
# Sets:    SERVER_HELPER (busybox|socat)
# Prints:  path/command to helper on stdout
# Returns: 0 on success, 1 on failure
ensure_server_helper() {
  local cache_bin="$1"
  mkdir -p "$cache_bin"
  if have_cmd busybox; then
    SERVER_HELPER="busybox"
    echo "busybox"
    return 0
  fi
  if [[ -x "$cache_bin/busybox" ]]; then
    SERVER_HELPER="busybox"
    echo "$cache_bin/busybox"
    return 0
  fi
  if have_cmd socat; then
    SERVER_HELPER="socat"
    echo "socat"
    return 0
  fi
  # Download static busybox as a private helper (no system package changes).
  local url arch tmp
  arch=$(uname -m)
  case "$arch" in
    x86_64|amd64) url="https://busybox.net/downloads/binaries/1.35.0-x86_64-linux-musl/busybox_HTTPD" ;;
    *) url="" ;;
  esac
  if [[ -n "$url" ]] && have_cmd curl; then
    tmp="$cache_bin/busybox.part"
    if curl -fsSL -o "$tmp" "$url"; then
      chmod +x "$tmp"
      mv -f "$tmp" "$cache_bin/busybox"
      SERVER_HELPER="busybox"
      echo "$cache_bin/busybox"
      return 0
    fi
    rm -f "$tmp"
  fi
  return 1
}
