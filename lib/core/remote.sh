#!/bin/bash
# hop - Remote Command Execution
# Runs fixed remote commands over existing connection scripts without opening
# an interactive session. Used by status/monitor and later batch operations.

set -euo pipefail

if [[ -n "${HOP_REMOTE_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_REMOTE_LOADED=1

readonly HOP_PROBE_BEGIN="__HOP_PROBE_BEGIN__"
readonly HOP_PROBE_END="__HOP_PROBE_END__"

# Read-only probe executed on the remote host. Output is line-oriented and
# parsed locally; no user input is interpolated into this script.
readonly HOP_PROBE_COMMAND=$(cat << 'PROBE'
echo __HOP_PROBE_BEGIN__
printf 'HOST=%s\n' "$(hostname 2>/dev/null || uname -n)"
printf 'KERNEL=%s\n' "$(uname -r 2>/dev/null)"
if [ -r /proc/uptime ]; then
    set -- $(cat /proc/uptime)
    printf 'UPTIME=%s\n' "${1%.*}"
fi
if [ -r /proc/loadavg ]; then
    set -- $(cat /proc/loadavg)
    printf 'LOAD1=%s\nLOAD5=%s\nLOAD15=%s\n' "$1" "$2" "$3"
fi
cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
if [ -z "$cores" ]; then
    cores=$(nproc 2>/dev/null || true)
fi
printf 'CORES=%s\n' "$cores"
if [ -r /proc/meminfo ]; then
    awk '/^MemTotal:/{print "MEM_TOTAL_KB="$2} /^MemAvailable:/{print "MEM_AVAIL_KB="$2} /^MemFree:/{print "MEM_FREE_KB="$2} /^Buffers:/{print "MEM_BUFFERS_KB="$2} /^Cached:/{print "MEM_CACHED_KB="$2} /^SwapTotal:/{print "SWAP_TOTAL_KB="$2} /^SwapFree:/{print "SWAP_FREE_KB="$2}' /proc/meminfo
fi
if [ -r /proc/stat ]; then
    set -- $(awk '/^cpu / {t=0; for (i=2;i<=9;i++) t+=$i; print t, $5}' /proc/stat)
    t1=$1
    i1=$2
    sleep 1
    set -- $(awk '/^cpu / {t=0; for (i=2;i<=9;i++) t+=$i; print t, $5}' /proc/stat)
    t2=$1
    i2=$2
    awk -v t1="$t1" -v i1="$i1" -v t2="$t2" -v i2="$i2" 'BEGIN { dt=t2-t1; di=i2-i1; if (dt>0) printf "CPU=%.1f\n", (dt-di)*100/dt; else print "CPU=0.0" }'
fi
df -Pk 2>/dev/null | awk 'NR>1 { gsub(/%/,"",$5); if ($1 ~ /^(tmpfs|devtmpfs|udev|overlay|shm|none)$/) next; if ($2+0 < 1024) next; print "DISK " $6, $2, $3, $4, $5 }' | sort -k5,5nr | head -6
if [ -r /proc/diskstats ]; then
    awk '$3 ~ /^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$/ {r+=$6; w+=$10} END {printf "DISKIO %d %d\n", r*512, w*512}' /proc/diskstats
fi
if [ -r /proc/net/dev ]; then
    awk 'NR>2 { gsub(/:/," ",$1); if ($1 != "lo") { rx+=$2; tx+=$10 } } END { if (NR>2) printf "NET %d %d\n", rx, tx }' /proc/net/dev
fi
ps -eo pcpu,pmem,rss,comm --sort=-pcpu 2>/dev/null | awk 'NR>1 && NR<=4 { gsub(/ +/,"_",$4); printf "PROC %s %s %s\n", $1, $3, $4 }'
if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>/dev/null | awk -F',' '{ for (i=1;i<=6;i++) { gsub(/^[ \t]+|[ \t]+$/,"",$i) } gsub(/ /,"_",$2); print "GPU " $1, $2, $3, $4, $5, $6 }'
fi
echo __HOP_PROBE_END__
PROBE
)

# Fixed read-only diagnostic brief for batch inspection from the monitor.
# No user input is interpolated; unavailable subsystems are reported explicitly.
readonly HOP_DIAG_COMMAND=$(cat << 'DIAG'
printf 'Host      %s\n' "$(hostname 2>/dev/null || uname -n)"
if [ -r /proc/uptime ]; then
    secs=$(awk '{print int($1)}' /proc/uptime)
    printf 'Uptime    %dd %dh %dm\n' "$((secs / 86400))" "$(((secs % 86400) / 3600))" "$(((secs % 3600) / 60))"
else
    printf 'Uptime    unavailable\n'
fi
if [ -r /proc/loadavg ]; then
    set -- $(cat /proc/loadavg)
    printf 'Load      %s %s %s\n' "$1" "$2" "$3"
else
    printf 'Load      unavailable\n'
fi
if [ -r /proc/meminfo ]; then
    awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END { if (t>0) printf "Memory    %d MB used / %d MB total (%d%%)\n", (t-a)/1024, t/1024, (t-a)*100/t; else print "Memory    unavailable" }' /proc/meminfo
else
    printf 'Memory    unavailable\n'
fi
df -hP 2>/dev/null | awk 'NR>1 && $1 !~ /^(tmpfs|devtmpfs|udev|overlay|shm|none)$/ { out = out sprintf("%s %s/%s (%s)  ", $6, $3, $2, $5); n++ } END { if (n==0) out="unavailable"; sub(/  $/, "", out); print "Disk      " out }'
ps -eo pcpu,pmem,comm --sort=-pcpu 2>/dev/null | awk 'NR>1 && NR<=4 { out = out sprintf("%s%% cpu %s%% mem %s; ", $1, $2, $3) } END { if (out=="") out="unavailable"; sub(/; $/, "", out); print "Top CPU   " out }'
if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits 2>/dev/null | awk -F',' '{ for (i=1;i<=6;i++) { gsub(/^[ \t]+|[ \t]+$/, "", $i) } out = out sprintf("%s%s:%s util=%s%% mem=%s/%sMB temp=%sC", (n ? "; " : ""), $1, $2, $3, $4, $5, $6); n++ } END { if (n==0) out="unavailable"; print "GPU       " out }'
else
    printf 'GPU       none\n'
fi
DIAG
)

# Extract the inline password from the legacy expect script template:
# the send line inside the top-level "*assword:" branch.
legacy_script_password() {
    local file=$1
    awk '
        /^[[:space:]]*"\*assword:"[[:space:]]*\{/ { in_password_branch = 1; next }
        in_password_branch && /send[[:space:]]+"/ {
            line = $0
            sub(/^.*send[[:space:]]+"/, "", line)
            sub(/"[[:space:]]*$/, "", line)
            sub(/\\r$/, "", line)
            print line
            exit
        }
        in_password_branch && /\}/ { in_password_branch = 0 }
    ' "$file"
}

# Run a command remotely through ssh-<name>. Output streams to stdout.
# Error codes: 20 host key failed, 21 host key changed, 22 auth failed,
# 23 timeout, 24 network error, 25 credential/expect unavailable,
# 26 unsupported script.
remote_exec() {
    local name=$1
    local command=$2
    local timeout="${3:-${HOP_REMOTE_TIMEOUT:-8}}"
    local script_file="${SCRIPTS_DIR}/ssh-${name}"

    if [ ! -f "$script_file" ]; then
        echo "Script not found: ssh-${name}" >&2
        return 26
    fi
    if [ ! -x "$EXPECT_BIN" ]; then
        echo "${EXPECT_BIN} not found: install expect first" >&2
        return 25
    fi

    local first_line=""
    IFS= read -r first_line < "$script_file" || true

    local kind="" password="" user="" host="" port=""
    local proxy_jump="" extra_options="" option nl=$'\n'
    case "$first_line" in
        *expect*)
            kind="expect"
            load_script_target "$script_file"
            user=$SCRIPT_TARGET_USER
            host=$SCRIPT_TARGET_HOST
            port=$SCRIPT_TARGET_PORT
            if [ -z "$user" ] || [ -z "$host" ]; then
                echo "Cannot parse ssh target from ssh-${name}" >&2
                return 26
            fi
            if grep -q '^# hop-profile: 1$' "$script_file"; then
                profile_load_from_script "$script_file"
                proxy_jump=$PROFILE_PROXY_JUMP
                for option in ${PROFILE_OPTIONS[@]+"${PROFILE_OPTIONS[@]}"}; do
                    extra_options="${extra_options:+${extra_options}${nl}}${option}"
                done
            fi
            if grep -q '^# Credential: service hop:' "$script_file"; then
                if ! keyring_available; then
                    keyring_missing_hint >&2
                    return 25
                fi
                if ! password=$(keyring_lookup "$name" 2> /dev/null) || [ -z "$password" ]; then
                    echo "No stored credential for ssh-${name} (service ${KEYRING_SERVICE_PREFIX}${name})" >&2
                    return 25
                fi
            else
                password=$(legacy_script_password "$script_file")
                if [ -z "$password" ]; then
                    echo "No inline password found in legacy script ssh-${name}" >&2
                    return 25
                fi
            fi
            ;;
        *)
            kind="script"
            ;;
    esac

    local rc=0
    HOP_REMOTE_KIND="$kind" \
    HOP_REMOTE_SCRIPT="$script_file" \
    HOP_REMOTE_USER="$user" \
    HOP_REMOTE_HOST="$host" \
    HOP_REMOTE_PORT="$port" \
    HOP_REMOTE_PASSWORD="$password" \
    HOP_REMOTE_PROXY_JUMP="$proxy_jump" \
    HOP_REMOTE_EXTRA_OPTIONS="$extra_options" \
    HOP_REMOTE_COMMAND="$command" \
    HOP_REMOTE_TIMEOUT="$timeout" \
    HOP_REMOTE_SSH_BIN="$SSH_BIN" \
        "$EXPECT_BIN" -f "$HOP_LIB_DIR/core/remote_exec.exp" || rc=$?

    # Expect classifies SSH failures (20-24) from the client output; any other
    # non-zero status is returned unchanged for the caller to report.
    return "$rc"
}
