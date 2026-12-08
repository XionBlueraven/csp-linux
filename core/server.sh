#!/usr/bin/env bash
# core/server.sh - local UI server lifecycle.
# Uses busybox httpd (preferred) or a minimal socat handler.

# server_pick_port — pick a free localhost TCP port.
# Args:    none
# Prints:  port number
# Returns: 0
server_pick_port() {
  local port
  for _ in $(seq 1 50); do
    port=$(( 20000 + RANDOM % 30000 ))
    if ! (echo >/dev/tcp/127.0.0.1/"$port") 2>/dev/null; then
      echo "$port"
      return 0
    fi
  done
  echo "24680"
}

# server_make_token — generate a one-time request token.
# Args:    none
# Prints:  token string
# Returns: 0
server_make_token() {
  if have_cmd openssl; then
    openssl rand -hex 16
  else
    date +%s%N | sha256sum | awk '{print $1}' | cut -c1-32
  fi
}

# server_start — start the local CGI server.
# Args:    $1 = root dir, $2 = port, $3 = token, $4 = cache bin dir
# Sets:    SERVER_PID, SERVER_PORT, SERVER_TOKEN, SERVER_ROOT, SERVER_HELPER
# Returns: 0 on success, 1 on failure
server_start() {
  local root="$1" port="$2" token="$3" cache_bin="$4"
  local helper
  helper=$(ensure_server_helper "$cache_bin") || return 1
  SERVER_ROOT="$root"
  SERVER_PORT="$port"
  SERVER_TOKEN="$token"
  export SERVER_ROOT SERVER_PORT SERVER_TOKEN STATE_FILE LOG_FILE PID_FILE MANIFEST_FILE

  if [[ "$(basename "$helper")" == "socat" ]]; then
    # Minimal socat HTTP server (loopback only). Serves static UI and CGI scripts.
    socat TCP-LISTEN:"$port",bind=127.0.0.1,reuseaddr,fork SYSTEM:"bash '$root/core/ui/cgi-bin/router.cgi' serve '$root'" >/dev/null 2>&1 &
    SERVER_PID=$!
  else
    # busybox httpd serves static files and executes CGI in cgi-bin.
    "$helper" httpd -f -p "127.0.0.1:${port}" -h "$root/core/ui" >/dev/null 2>&1 &
    SERVER_PID=$!
  fi
  sleep 0.2
  kill -0 "$SERVER_PID" 2>/dev/null
}

# server_url — print the local UI URL with token.
# Args:    none
# Reads:   SERVER_PORT, SERVER_TOKEN
# Prints:  URL
# Returns: 0
server_url() {
  printf 'http://127.0.0.1:%s/?token=%s' "$SERVER_PORT" "$SERVER_TOKEN"
}

# server_stop — stop the local server.
# Args:    none
# Reads:   SERVER_PID
# Returns: 0
server_stop() {
  if [[ -n "${SERVER_PID:-}" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
  fi
}
