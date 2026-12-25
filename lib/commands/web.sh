#!/bin/bash
# hop - Local HTML console
# Serves an authenticated, loopback-only HTML console for servers, session
# logs, SFTP files, and host-key status. The server listens on 127.0.0.1 only.

set -euo pipefail

show_web_help() {
    cat << 'HELP'
Usage: hop web [--port N] [--no-open]

Start the local hop HTML console on 127.0.0.1. It shows saved servers with
cached health, session logs (viewer with optional secret redaction), an SFTP
file browser with download/upload, and host-key trust status. The page requires
a random per-run token and is never bound to a non-loopback interface.

The console translates actions into the same hop CLI operations:
  - SFTP listings use 'hop sftp <name> ls' with strict host-key checking
  - Logs use 'hop logs list/show --json' and optional --redact
  - Host keys use 'hop trust list --json'

Options:
      --port N     Listen port on 127.0.0.1 (default: 8765; 0 picks a free port)
      --no-open    Print the URL instead of opening it in the browser
  -h, --help       Show this help

Examples:
  hop web
  hop web --port 9000 --no-open
HELP
}

web_command() {
    local port=8765 open_browser=0 arg
    while [ $# -gt 0 ]; do
        arg=$1
        case "$arg" in
            -h | --help)
                show_web_help
                return 0
                ;;
            --port)
                [ $# -ge 2 ] || die "--port requires a value (run 'hop web --help')"
                port=$2
                shift
                ;;
            --port=*)
                port=${arg#--port=}
                ;;
            --no-open)
                open_browser=-1
                ;;
            *)
                die "Unknown option for web: ${arg} (run 'hop web --help')"
                ;;
        esac
        shift
    done
    if [[ ! "$port" =~ ^[0-9]+$ ]] || [ "${#port}" -gt 5 ] || [ "$((10#$port))" -gt 65535 ]; then
        die "Invalid port: ${port} (expected 0-65535)"
    fi
    port=$((10#$port))
    local python_bin=""
    if command -v python3 > /dev/null 2>&1; then
        python_bin=$(command -v python3)
    fi
    if [ -z "$python_bin" ]; then
        die "python3 is required for the HTML console"
    fi
    local root_dir="${HOP_LIB_DIR%/lib}"
    if [ ! -x "${root_dir}/hop" ]; then
        die "Cannot locate hop executable at ${root_dir}/hop"
    fi
    if [ "$open_browser" -eq 0 ] && [ -t 1 ]; then
        open_browser=1
    fi
    local -a server_args=(--port "$port")
    if [ "$open_browser" -eq 1 ]; then
        server_args+=(--open)
    fi
    HOP_WEB_STATIC="${HOP_LIB_DIR}/web/static" \
    HOP_WEB_HOP_BIN="${root_dir}/hop" \
        exec "$python_bin" "${HOP_LIB_DIR}/web/server.py" ${server_args[@]+"${server_args[@]}"}
}
