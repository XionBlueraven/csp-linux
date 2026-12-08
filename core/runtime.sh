#!/usr/bin/env bash
# core/runtime.sh - runtime file/path helpers for the local GUI server and jobs.

# runtime_dir — print the runtime cache directory.
# Args:    none
# Prints:  directory path
# Returns: 0
runtime_dir() {
  printf '%s' "${CSP_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install}"
}

# runtime_env_file — print path to runtime env file.
# Args:    none
# Prints:  file path
# Returns: 0
runtime_env_file() {
  printf '%s/runtime.env' "$(runtime_dir)"
}

# runtime_write_ui_config — regenerate the UI config JSON from app.conf.
# Args:    $1 = path to app.conf, $2 = output JSON path, $3 = optional JS output
# Reads:   APP_NAME, CSP_VERSIONS, CJK_OPTIONS from app.conf
# Writes:  $2, $3
# Returns: 0
runtime_write_ui_config() {
  local conf="$1" out="$2"
  [[ -f "$conf" ]] || return 1
  # shellcheck source=/dev/null
  source "$conf"

  local entry id label url note sep i
  {
    printf '{\n'
    printf '  "app": "%s",\n' "${APP_NAME:-Clip Studio Paint}"
    printf '  "versions": [\n'
    i=0
    for entry in "${CSP_VERSIONS[@]}"; do
      IFS='|' read -r id label url note <<<"$entry"
      i=$((i + 1))
      sep=','; [[ $i -eq ${#CSP_VERSIONS[@]} ]] && sep=''
      printf '    {"id":"%s","label":"%s","note":"%s"}%s\n' "$id" "$label" "$note" "$sep"
    done
    printf '  ],\n'
    printf '  "cjk": [\n'
    i=0
    for entry in "${CJK_OPTIONS[@]}"; do
      IFS='|' read -r id label note size <<<"$entry"
      i=$((i + 1))
      sep=','; [[ $i -eq ${#CJK_OPTIONS[@]} ]] && sep=''
      printf '    {"id":"%s","label":"%s","note":"%s"}%s\n' "$id" "$label" "$note" "$sep"
    done
    printf '  ]\n'
    printf '}\n'
  } > "$out"

  # Same data as a JS global, so the UI can render before/without the fetch.
  local js_out="${3:-}"
  if [[ -n "$js_out" ]]; then
    {
      printf '// Generated from app/app.conf by core/runtime.sh - do not edit by hand.\n'
      printf 'window.CSP_DEFAULTS = '
      cat "$out"
      printf ';\n'
    } > "$js_out"
  fi
}

# runtime_write_env — write runtime env vars for CGI/jobs.
# Args:    none
# Reads:   SERVER_TOKEN, STATE_FILE, LOG_FILE, PID_FILE, MANIFEST_FILE, ROOT_DIR
# Writes:  runtime env file
# Returns: 0
runtime_write_env() {
  local dir file
  dir="$(runtime_dir)"
  file="$(runtime_env_file)"
  mkdir -p "$dir"
  umask 077
  cat > "$file" <<EOF
SERVER_TOKEN="${SERVER_TOKEN:-}"
STATE_FILE="${STATE_FILE:-$dir/state.json}"
LOG_FILE="${LOG_FILE:-$dir/csp-install.log}"
PID_FILE="${PID_FILE:-$dir/job.pid}"
MANIFEST_FILE="${MANIFEST_FILE:-$dir/install-manifest.txt}"
WINE_MODE="${WINE_MODE:-bundled}"
ROOT_DIR="${ROOT_DIR:-}"
EOF
}
