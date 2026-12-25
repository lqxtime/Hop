#!/bin/bash
# hop - Terminal Key Input
# Raw key decoding shared by the menu, script pickers, monitor, and form.
# Bash 3.2 rejects fractional read timeouts, so escape-sequence tails use a
# one-decisecond stty wait instead of read -t.

set -euo pipefail

if [[ -n "${HOP_INPUT_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_INPUT_LOADED=1

# Read one byte that may follow Esc. On a terminal, wait one decisecond
# (stty VMIN=0 VTIME=1) so a lone Esc returns quickly while arrow-key bytes
# that arrived with it are still consumed.
_hop_read_escape_tail_byte() {
    local saved="" byte=""
    if [ ! -t 0 ]; then
        if IFS= read -r -s -n 1 -t 1 byte 2> /dev/null && [ -n "$byte" ]; then
            printf '%s' "$byte"
            return 0
        fi
        return 1
    fi
    saved=$(stty -g 2> /dev/null) || return 1
    if ! stty -icanon -echo min 0 time 1 2> /dev/null; then
        stty "$saved" 2> /dev/null || true
        return 1
    fi
    byte=$(dd bs=1 count=1 2> /dev/null) || true
    stty "$saved" 2> /dev/null || true
    if [ -z "$byte" ]; then
        return 1
    fi
    printf '%s' "$byte"
}

# Read one key press and print a raw token: UP, DOWN, LEFT, RIGHT, TOP,
# BOTTOM, ENTER, TAB, BACKSPACE, ESC, TIMEOUT, QUIT, REVEAL,
# CTRL_A, CTRL_D, CTRL_E, CTRL_F, CTRL_K, CTRL_L, CTRL_O, CTRL_R, CTRL_S,
# CTRL_T, CTRL_Y, CHAR:<c> or OTHER.
# The optional argument is a timeout in seconds; on timeout TIMEOUT is
# returned. Multi-byte UTF-8 characters are assembled into one CHAR token.
read_key_raw() {
    local wait_seconds="${1:-0}"
    local key="" rest="" sequence="" read_status=0
    local LC_ALL=C utf8_need=0

    if [ "$wait_seconds" -gt 0 ] 2> /dev/null; then
        if IFS= read -r -s -n 1 -t "$wait_seconds" key; then
            read_status=0
        else
            read_status=$?
        fi
        # Bash 3.2 reports a read timeout as status 1 rather than >128;
        # treat any non-zero result here as the refresh tick.
        if [ "$read_status" -ne 0 ]; then
            echo "TIMEOUT"
            return 0
        fi
    else
        if IFS= read -r -s -n 1 key; then
            read_status=0
        else
            read_status=$?
        fi
    fi
    if [ "$read_status" -ne 0 ]; then
        echo "QUIT"
        return 0
    fi

    if [[ "$key" == $'\x1b' ]]; then
        if ! rest=$(_hop_read_escape_tail_byte); then
            echo "ESC"
            return 0
        fi
        if [[ "$rest" == "[" || "$rest" == "O" ]]; then
            if ! sequence=$(_hop_read_escape_tail_byte); then
                echo "OTHER"
                return 0
            fi
            case "$sequence" in
                A) echo "UP" ;;
                B) echo "DOWN" ;;
                C) echo "RIGHT" ;;
                D) echo "LEFT" ;;
                H) echo "TOP" ;;
                F) echo "BOTTOM" ;;
                *) echo "OTHER" ;;
            esac
        else
            echo "OTHER"
        fi
        return 0
    fi

    # Bash 3.2 read -n 1 counts bytes, so collect the continuation bytes of a
    # UTF-8 character before handing it to the form.
    case "$key" in
        [$'\xc0'-$'\xdf']) utf8_need=1 ;;
        [$'\xe0'-$'\xef']) utf8_need=2 ;;
        [$'\xf0'-$'\xf7']) utf8_need=3 ;;
    esac
    if [ "$utf8_need" -gt 0 ]; then
        local extra=""
        while [ "$utf8_need" -gt 0 ]; do
            if ! IFS= read -r -s -n 1 extra 2> /dev/null; then
                echo "OTHER"
                return 0
            fi
            key="${key}${extra}"
            utf8_need=$((utf8_need - 1))
        done
        echo "CHAR:${key}"
        return 0
    fi

    case "$key" in
        $'\n' | $'\r' | '') echo "ENTER" ;;
        $'\t') echo "TAB" ;;
        $'\x7f' | $'\x08') echo "BACKSPACE" ;;
        $'\x03') echo "QUIT" ;;
        $'\x01') echo "CTRL_A" ;;
        $'\x04') echo "CTRL_D" ;;
        $'\x05') echo "CTRL_E" ;;
        $'\x06') echo "CTRL_F" ;;
        $'\x0b') echo "CTRL_K" ;;
        $'\x0c') echo "CTRL_L" ;;
        $'\x0f') echo "CTRL_O" ;;
        $'\x10') echo "REVEAL" ;;
        $'\x12') echo "CTRL_R" ;;
        $'\x13') echo "CTRL_S" ;;
        $'\x14') echo "CTRL_T" ;;
        $'\x19') echo "CTRL_Y" ;;
        [[:print:]]) echo "CHAR:$key" ;;
        *) echo "OTHER" ;;
    esac
}

# Navigation key reader used by menus, pickers, and the monitor. Maps the
# vim-style j/k/m shortcuts; Esc is handled as back/quit by each screen.
read_key() {
    local raw
    raw=$(read_key_raw "${1:-}")
    case "$raw" in
        CHAR:j | CHAR:J) echo "DOWN" ;;
        CHAR:k | CHAR:K) echo "UP" ;;
        CHAR:m | CHAR:M) echo "MORE" ;;
        *) echo "$raw" ;;
    esac
}
