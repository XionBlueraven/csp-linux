#!/usr/bin/env bash
# core/ui/cgi-bin/router.cgi - CGI/router for the local UI server.
# Handles both busybox httpd CGI mode and a minimal socat raw-HTTP fallback.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# router.cgi lives in core/ui/cgi-bin/, so repo root is three levels up.
ROOT_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# byte_len — print the byte length of a string (UTF-8 safe).
# Args:    $1 = string
# Prints:  byte count
# Returns: 0
byte_len() {
  printf '%s' "$1" | LC_ALL=C wc -c
}

# http_reply — send an HTTP/CGI response.
# Args:    $1=status code, $2=content-type, $3=body
# Prints:  response to stdout
# Returns: 0
http_reply() {
  local status="$1" ctype="$2" body="$3"
  if [[ "${CGI_MODE:-0}" -eq 1 ]]; then
    printf 'Status: %s\r\nContent-Type: %s\r\nCache-Control: no-store\r\n\r\n%s' "$status" "$ctype" "$body"
  else
    # Content-Length must be bytes, not characters, or UTF-8 bodies get truncated.
    printf 'HTTP/1.1 %s\r\nContent-Type: %s\r\nCache-Control: no-store\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' \
      "$status" "$ctype" "$(byte_len "$body")" "$body"
  fi
}

# json_reply — send a JSON response.
# Args:    $1=status code, $2=json body
# Returns: 0
json_reply() { http_reply "$1" "application/json; charset=utf-8" "$2"; }

# parse_query — extract a query parameter value.
# Args:    $1 = query string, $2 = key
# Prints:  value or empty
# Returns: 0
parse_query() {
  local qs="$1" key="$2"
  printf '%s' "$qs" | tr '&' '\n' | awk -F= -v k="$key" '$1==k{print substr($0,index($0,"=")+1); exit}'
}

# url_decode — decode a URL-encoded string (basic percent-decoding).
# Args:    $1 = encoded string
# Prints:  decoded string
# Returns: 0
url_decode() {
  local encoded="${1:-}" hex
  # Reject malformed percent escapes.
  if [[ "$encoded" =~ %[^0-9A-Fa-f] || "$encoded" =~ %[0-9A-Fa-f]([^0-9A-Fa-f]|$) ]]; then
    printf '%s' "$encoded"
    return 0
  fi
  encoded="${encoded//+/ }"
  printf '%b' "${encoded//%/\\x}"
}

# load_runtime_env — load runtime env written by install.sh when running under CGI.
# Args:    none
# Reads:   ~/.cache/csp-install/runtime.env
# Sets:    SERVER_TOKEN, STATE_FILE, LOG_FILE, PID_FILE, MANIFEST_FILE, ROOT_DIR
# Returns: 0
load_runtime_env() {
  local env_file="${CSP_RUNTIME_ENV:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/runtime.env}"
  if [[ -f "$env_file" ]]; then
    # shellcheck source=/dev/null
    source "$env_file"
  fi
}

# require_token — validate the token from query string.
# Args:    $1 = query string
# Reads:   SERVER_TOKEN
# Returns: 0 if valid, 1 otherwise
require_token() {
  local token
  token=$(parse_query "$1" "token")
  [[ -n "${SERVER_TOKEN:-}" && "$token" == "$SERVER_TOKEN" ]]
}

# state_path — print the runtime state file path.
# Args:    none
# Prints:  path
# Returns: 0
state_path() { printf '%s' "${STATE_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/state.json}"; }

# log_path — print the runtime log file path.
# Args:    none
# Prints:  path
# Returns: 0
log_path() { printf '%s' "${LOG_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/csp-install.log}"; }

# pid_path — print the job pid file path.
# Args:    none
# Prints:  path
# Returns: 0
pid_path() { printf '%s' "${PID_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/job.pid}"; }

# rc_value — read one KEY="value" entry from the app config file.
# Args:    $1 = key, $2 = config file path
# Prints:  value or empty
# Returns: 0
rc_value() {
  local key="$1" file="$2"
  [[ -f "$file" ]] || return 0
  sed -n "s/^${key}=\"\(.*\)\"$/\1/p" "$file" | head -n 1
}

# manifest_value — read one "Key: value" entry from the install manifest.
# Args:    $1 = key, $2 = manifest file path
# Prints:  value or empty
# Returns: 0
manifest_value() {
  local key="$1" file="$2"
  [[ -f "$file" ]] || return 0
  sed -n "s/^${key}: //p" "$file" | head -n 1
}

# build_config_payload — merge the generated config with runtime detection.
# Args:    none
# Reads:   core/ui/cgi-bin/config.json, ~/.config/csp-rc, install prefix
# Prints:  complete JSON payload for /cgi-bin/config
# Returns: 0
build_config_payload() {
  local cf="$ROOT_DIR/core/ui/cgi-bin/config.json"
  local rc="${CONFIG_PATH:-${XDG_CONFIG_HOME:-$HOME/.config}/csp-rc}"
  local body='{"app":"Clip Studio Paint","versions":[],"cjk":[]}'

  if [[ -f "$cf" ]]; then
    body=$(cat "$cf")
  fi
  # Strip the trailing "}" so runtime fields can be appended.
  body="${body%"${body##*[![:space:]]}"}"
  body="${body%\}}"

  local inst ver cjk existing="false" swine="false"
  inst=$(rc_value "CSP_VERSION" "$rc")
  ver="$inst"
  cjk=$(rc_value "CJK_MODE" "$rc")
  [[ "$inst" =~ ^[0-9.]+$ ]] || inst=""
  [[ "$ver" =~ ^[A-Za-z0-9._-]+$ ]] || ver=""
  [[ "$cjk" =~ ^(none|wqy|sourcehan|both)$ ]] || cjk=""

  if [[ -n "$inst" || -d "${APP_PATH:-$HOME/.local/share/clip-studio}/prefix" ]]; then
    existing="true"
  fi
  command -v wine >/dev/null 2>&1 && swine="true"

  printf '%s,"defaults":{"version":"%s","cjk":"%s"},"existing":%s,"installedVersion":"%s","systemWine":%s}\n' \
    "$body" "$ver" "$cjk" "$existing" "$inst" "$swine"
}

# read_file_reply — serve a static file from core/ui (socat fallback mode).
# Args:    $1 = path relative to core/ui (no "..", absolute parts rejected)
# Returns: 0
read_file_reply() {
  local rel="$1"
  # Refuse traversal: only plain relative names inside core/ui are served.
  if [[ -z "$rel" || "$rel" == *..* || "$rel" == /* ]]; then
    http_reply "404 Not Found" "text/plain; charset=utf-8" "Not found"
    return 0
  fi
  local file="$ROOT_DIR/core/ui/$rel"
  [[ -f "$file" ]] || { http_reply "404 Not Found" "text/plain; charset=utf-8" "Not found"; return 0; }
  local ctype="application/octet-stream"
  case "$file" in
    *.html) ctype="text/html; charset=utf-8" ;;
    *.css)  ctype="text/css; charset=utf-8" ;;
    *.js)   ctype="application/javascript; charset=utf-8" ;;
    *.svg)  ctype="image/svg+xml" ;;
    *.png)  ctype="image/png" ;;
    *.ico)  ctype="image/vnd.microsoft.icon" ;;
    *.webp) ctype="image/webp" ;;
    *.json) ctype="application/json; charset=utf-8" ;;
  esac
  if [[ "${CGI_MODE:-0}" -eq 1 ]]; then
    printf 'Content-Type: %s\r\nCache-Control: no-store\r\n\r\n' "$ctype"
    cat "$file"
  else
    # Stream the file with a byte-accurate Content-Length (no char-count truncation).
    printf 'HTTP/1.1 200 OK\r\nContent-Type: %s\r\nCache-Control: no-store\r\nContent-Length: %s\r\nConnection: close\r\n\r\n' \
      "$ctype" "$(LC_ALL=C wc -c < "$file")"
    cat "$file"
  fi
}

# json_escape_file — read a file and output JSON-escaped content.
# Args:    $1 = file path
# Prints:  escaped content (no surrounding quotes)
# Returns: 0
json_escape_file() {
  sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' "$1" | awk 'BEGIN{ORS=""} {if(NR>1) printf "\\n"; printf "%s", $0}'
}

# json_str — print a value as a quoted, escaped JSON string.
# Args:    $1 = raw string
# Prints:  "escaped"
# Returns: 0
json_str() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  printf '"%s"' "$s"
}

# json_str_value — read a "key":"value" string field from a small JSON file.
# Args:    $1 = key, $2 = file path
# Prints:  value or empty
# Returns: 0
json_str_value() {
  local key="$1" file="$2"
  [[ -f "$file" ]] || return 0
  sed -n "s/.*\"${key}\":\"\([^\"]*\)\".*/\1/p" "$file" | head -n 1
}

# cfg_label — look up a display label for an id in config.json.
# Args:    $1 = id (version or CJK option id)
# Prints:  label or empty
# Returns: 0
cfg_label() {
  local id="$1" cf="$ROOT_DIR/core/ui/cgi-bin/config.json"
  [[ -n "$id" && -f "$cf" ]] || return 0
  sed -n "s/.*\"id\":\"${id}\",\"label\":\"\([^\"]*\)\".*/\1/p" "$cf" | head -n 1
}

# handle_request — route one HTTP request.
# Args:    $1 = method, $2 = path, $3 = query string
# Returns: 0
handle_request() {
  local method="$1" path="$2" qs="$3"

  case "$path" in
    /|/index.html) read_file_reply "index.html" ;;
    /app.css)      read_file_reply "app.css" ;;
    /app.js)       read_file_reply "app.js" ;;
    /defaults.js)  read_file_reply "defaults.js" ;;
    /assets/*)     read_file_reply "${path#/}" ;;

    /cgi-bin/status|/status)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local sf; sf=$(state_path)
      if [[ -f "$sf" ]]; then json_reply "200 OK" "$(cat "$sf")"; else json_reply "200 OK" '{"state":"idle","step":0,"total":10,"percent":0,"phase":"idle","message":"Idle"}'; fi
      ;;

    /cgi-bin/log|/log)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local lf tail_n
      lf=$(log_path)
      tail_n=$(parse_query "$qs" "tail")
      [[ "$tail_n" =~ ^[0-9]+$ ]] || tail_n=200
      if [[ -f "$lf" ]]; then
        local content
        content=$(tail -n "$tail_n" "$lf" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' | awk 'BEGIN{ORS=""} {if(NR>1) printf "\\n"; printf "%s", $0}')
        json_reply "200 OK" "{\"log\":\"$content\"}"
      else
        json_reply "200 OK" '{"log":""}'
      fi
      ;;

    /cgi-bin/config|/config)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      json_reply "200 OK" "$(build_config_payload)"
      ;;

    /cgi-bin/start|/start)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local version cjk custom mode system_wine
      version=$(parse_query "$qs" "version")
      cjk=$(parse_query "$qs" "cjk")
      custom=$(url_decode "$(parse_query "$qs" "custom")")
      mode=$(parse_query "$qs" "mode")
      system_wine=$(parse_query "$qs" "systemWine")
      [[ "$version" =~ ^[A-Za-z0-9._-]+$ ]] || version="521"
      [[ "$cjk" =~ ^(none|wqy|sourcehan|both)$ ]] || cjk="none"
      [[ "$mode" =~ ^(install|update|update-wine)$ ]] || mode="install"
      [[ "$system_wine" == "1" ]] || system_wine="0"
      mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}/csp-install"
      local job pidf
      job="$ROOT_DIR/core/ui/cgi-bin/job.sh"
      pidf="$(pid_path)"
      if [[ -f "$job" ]]; then
        nohup setsid bash "$job" "$version" "$cjk" "$custom" "$mode" "$system_wine" >"${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/job.out" 2>&1 &
        echo $! > "$pidf"
        json_reply "200 OK" '{"ok":true,"state":"starting"}'
      else
        json_reply "500 Internal Server Error" '{"error":"job script missing"}'
      fi
      ;;

    /cgi-bin/cancel|/cancel)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local pf pid
      pf="$(pid_path)"
      if [[ -f "$pf" ]]; then
        pid=$(cat "$pf" 2>/dev/null || true)
        if [[ -n "$pid" ]]; then
          kill -- -"$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
          sleep 0.2
          kill -9 -- -"$pid" 2>/dev/null || kill -9 "$pid" 2>/dev/null || true
        fi
      fi
      local sf; sf=$(state_path)
      printf '{"state":"cancelled","step":0,"total":10,"percent":0,"phase":"cancelled","message":"Installation cancelled by user."}\n' > "$sf" 2>/dev/null || true
      json_reply "200 OK" '{"ok":true,"state":"cancelled"}'
      ;;

    /cgi-bin/continue|/continue)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      json_reply "200 OK" '{"ok":true}'
      ;;

    /cgi-bin/result|/result)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local mf="${MANIFEST_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/csp-install/install-manifest.txt}"
      local sf; sf=$(state_path)
      local summary ver_id ver_label wine_ver wine_kind wine_line cjk_id cjk_label app_home
      summary=$(json_str_value "message" "$sf")
      [[ -n "$summary" ]] || summary="Everything finished."
      ver_id=$(manifest_value "CSP Version" "$mf")
      ver_label=$(cfg_label "$ver_id"); [[ -n "$ver_label" ]] || ver_label="$ver_id"
      wine_ver=$(manifest_value "Wine Version" "$mf")
      wine_kind=$(manifest_value "Wine Runtime" "$mf")
      wine_line=""
      if [[ -n "$wine_ver" ]]; then
        wine_line="$wine_ver"
        [[ -n "$wine_kind" && "$wine_kind" != "unknown" ]] && wine_line="$wine_ver ($wine_kind)"
      fi
      cjk_id=$(manifest_value "CJK Mode" "$mf")
      cjk_label=$(cfg_label "$cjk_id"); [[ -n "$cjk_label" ]] || cjk_label="$cjk_id"
      app_home=$(manifest_value "App Path" "$mf")
      json_reply "200 OK" "{\"ok\":true,\"summary\":$(json_str "$summary"),\"version\":$(json_str "$ver_label"),\"wine\":$(json_str "$wine_line"),\"cjk\":$(json_str "$cjk_label"),\"appHome\":$(json_str "$app_home"),\"manifest\":$(json_str "$(json_escape_file "$mf" 2>/dev/null || true)")}"
      ;;

    /cgi-bin/open-folder|/open-folder)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local target="$HOME/.local/share/clip-studio"
      mkdir -p "$target"
      if command -v xdg-open >/dev/null 2>&1; then (xdg-open "$target" >/dev/null 2>&1 &); fi
      json_reply "200 OK" '{"ok":true}'
      ;;

    /cgi-bin/launch-dashboard|/launch-dashboard)
      require_token "$qs" || { json_reply "401 Unauthorized" '{"error":"unauthorized"}'; return 0; }
      local launcher="$HOME/.local/bin/clip-studio"
      if [[ -x "$launcher" ]]; then
        (nohup "$launcher" >/dev/null 2>&1 &)
        json_reply "200 OK" '{"ok":true}'
      else
        json_reply "404 Not Found" '{"ok":false,"error":"clip-studio launcher not found"}'
      fi
      ;;

    *)
      http_reply "404 Not Found" "text/plain; charset=utf-8" "Not found"
      ;;
  esac
}

# main — entry point for CGI or socat mode.
# Args:    $1 may be "serve" (socat raw-HTTP mode)
# Reads:   REQUEST_METHOD, REQUEST_URI, QUERY_STRING, SCRIPT_NAME, PATH_INFO
# Returns: 0
main() {
  load_runtime_env
  if [[ "${1:-}" == "serve" ]]; then
    CGI_MODE=0
    local req_line method target path qs
    IFS= read -r req_line || exit 0
    req_line=${req_line%$'\r'}
    method=$(printf '%s' "$req_line" | awk '{print $1}')
    target=$(printf '%s' "$req_line" | awk '{print $2}')
    while IFS= read -r h; do h=${h%$'\r'}; [[ -z "$h" ]] && break; done
    path="${target%%\?*}"
    qs=""; [[ "$target" == *\?* ]] && qs="${target#*\?}"
    handle_request "${method:-GET}" "${path:-/}" "$qs"
  else
    CGI_MODE=1
    local method path qs
    method="${REQUEST_METHOD:-GET}"
    path="${PATH_INFO:-}"
    if [[ -z "$path" || "$path" == "/" ]]; then
      path="${REQUEST_URI:-${SCRIPT_NAME:-/}}"
    fi
    path="${path%%\?*}"
    qs="${QUERY_STRING:-}"
    handle_request "$method" "$path" "$qs"
  fi
}

main "$@"
