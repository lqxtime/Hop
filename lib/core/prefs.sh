#!/bin/bash
# hop - Favorite and Recent Connection Preferences
# Stores pinned connection names and the most recent successful picks in
# HOP_STATE_DIR. Files are plain one-name-per-line lists written atomically.

set -euo pipefail

if [[ -n "${HOP_PREFS_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_PREFS_LOADED=1

PREFS_FAVORITES_FILE="${HOP_STATE_DIR}/favorites"
PREFS_RECENT_FILE="${HOP_STATE_DIR}/recent"
PREFS_RECENT_LIMIT=20

PREFS_FAVORITES=()
PREFS_RECENT=()
PREFS_READ_LINES=()
PREFS_ERROR=""

# Read a name list file into PREFS_READ_LINES. Missing files are empty lists;
# unreadable files are reported through PREFS_ERROR instead of being hidden.
_prefs_read_lines() {
    local file=$1 line
    PREFS_READ_LINES=()
    PREFS_ERROR=""
    if [ ! -e "$file" ]; then
        return 0
    fi
    if [ ! -f "$file" ]; then
        PREFS_ERROR="State path is not a regular file: ${file}"
        return 1
    fi
    if [ ! -r "$file" ]; then
        PREFS_ERROR="Cannot read state file: ${file}"
        return 1
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        line=${line%$'\r'}
        [ -n "$line" ] || continue
        PREFS_READ_LINES+=("$line")
    done < "$file"
}

# Write the given names to file atomically with mode 600.
_prefs_write_lines() {
    local file=$1
    shift
    local dir tmp line
    dir=$(dirname "$file")
    PREFS_ERROR=""
    if ! mkdir -p -- "$dir"; then
        PREFS_ERROR="Failed to create state directory: ${dir}"
        return 1
    fi
    if ! tmp=$(mktemp "${dir}/.hop-prefs.XXXXXX"); then
        PREFS_ERROR="Failed to create temporary state file in ${dir}"
        return 1
    fi
    if ! {
        for line in ${1+"$@"}; do
            printf '%s\n' "$line"
        done
    } > "$tmp"; then
        rm -f -- "$tmp"
        PREFS_ERROR="Failed to write state file: ${file}"
        return 1
    fi
    if ! chmod 600 "$tmp"; then
        rm -f -- "$tmp"
        PREFS_ERROR="Failed to set permissions on state file: ${file}"
        return 1
    fi
    if ! mv -f -- "$tmp" "$file"; then
        rm -f -- "$tmp"
        PREFS_ERROR="Failed to replace state file: ${file}"
        return 1
    fi
}

prefs_load_favorites() {
    if ! _prefs_read_lines "$PREFS_FAVORITES_FILE"; then
        return 1
    fi
    PREFS_FAVORITES=(${PREFS_READ_LINES[@]+"${PREFS_READ_LINES[@]}"})
}

prefs_load_recent() {
    if ! _prefs_read_lines "$PREFS_RECENT_FILE"; then
        return 1
    fi
    PREFS_RECENT=(${PREFS_READ_LINES[@]+"${PREFS_READ_LINES[@]}"})
}

prefs_is_favorite() {
    local name=$1 item
    for item in ${PREFS_FAVORITES[@]+"${PREFS_FAVORITES[@]}"}; do
        if [ "$item" = "$name" ]; then
            return 0
        fi
    done
    return 1
}

# Add or remove name from favorites and persist the list. On write failure the
# in-memory list is restored and PREFS_ERROR describes what went wrong.
prefs_toggle_favorite() {
    local name=$1 item
    local -a previous
    local -a next
    previous=(${PREFS_FAVORITES[@]+"${PREFS_FAVORITES[@]}"})
    next=()
    if ! prefs_load_favorites; then
        return 1
    fi

    if prefs_is_favorite "$name"; then
        for item in ${PREFS_FAVORITES[@]+"${PREFS_FAVORITES[@]}"}; do
            if [ "$item" != "$name" ]; then
                next+=("$item")
            fi
        done
    else
        for item in ${PREFS_FAVORITES[@]+"${PREFS_FAVORITES[@]}"}; do
            next+=("$item")
        done
        next+=("$name")
    fi

    if ! _prefs_write_lines "$PREFS_FAVORITES_FILE" ${next[@]+"${next[@]}"}; then
        PREFS_FAVORITES=(${previous[@]+"${previous[@]}"})
        return 1
    fi
    PREFS_FAVORITES=(${next[@]+"${next[@]}"})
}

# Move name to the front of the recent list, keeping at most PREFS_RECENT_LIMIT.
prefs_record_recent() {
    local name=$1 item count=1
    local -a previous
    local -a next
    previous=(${PREFS_RECENT[@]+"${PREFS_RECENT[@]}"})
    next=("$name")
    if ! prefs_load_recent; then
        return 1
    fi

    for item in ${PREFS_RECENT[@]+"${PREFS_RECENT[@]}"}; do
        [ "$item" = "$name" ] && continue
        [ "$count" -ge "$PREFS_RECENT_LIMIT" ] && break
        next+=("$item")
        count=$((count + 1))
    done

    if ! _prefs_write_lines "$PREFS_RECENT_FILE" ${next[@]+"${next[@]}"}; then
        PREFS_RECENT=(${previous[@]+"${previous[@]}"})
        return 1
    fi
    PREFS_RECENT=(${next[@]+"${next[@]}"})
}
