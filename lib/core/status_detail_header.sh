#!/bin/bash
# hop - Detail Header Rendering
# Hero status line with right-aligned clock and wrapped meta line for the
# single-server detail dashboard.

set -euo pipefail

if [[ -n "${HOP_STATUS_DETAIL_HEADER_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_DETAIL_HEADER_LOADED=1

#!/bin/bash
# hop - Status Detail Rendering
# Responsive single-server dashboard: hero status line with right-aligned
# clock, meta line, hairline rule, then full-width metric sections.

set -euo pipefail

if [[ -n "${HOP_STATUS_DETAIL_LOADED:-}" ]]; then
    return 0
fi

# Print the hero status line. The detail text is fitted so the optional
# right-aligned time/interval suffix never wraps or pushes the screen.
status_detail_print_status_line() {
    local prefix_plain=$1 prefix_colored=$2 detail_plain=$3 detail_color=$4 time=$5 interval=$6
    local budget suffix_full="" suffix="" suffix_len=0 candidate candidate_len avail
    local need_detail=0 detail_max detail_fit pad
    budget=$(($(visual_term_width) - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    if [ -n "$detail_plain" ]; then
        need_detail=1
    fi
    if [ "${#prefix_plain}" -gt "$budget" ]; then
        printf '%s%s\n' "$HOP_CLEAR" "$(visual_fit_text "${prefix_plain}${detail_plain}" "$budget")"
        return 0
    fi
    if [ -n "$time" ]; then
        suffix_full="$time"
        if [ -n "$interval" ]; then
            suffix_full="${time} · live ${interval}s"
        fi
    fi
    local -a suffix_options=()
    if [ -n "$suffix_full" ]; then
        suffix_options+=("$suffix_full")
    fi
    if [ -n "$time" ]; then
        suffix_options+=("$time")
    fi
    suffix_options+=("")
    # Prefer the longest clock suffix that keeps the detail text intact; only
    # truncate the detail when even the shortest suffix leaves too little room.
    local pass min_avail chosen=0
    for pass in 0 1; do
        if [ "$pass" -eq 0 ]; then
            min_avail=${#detail_plain}
        elif [ "$need_detail" -eq 1 ]; then
            min_avail=1
        else
            min_avail=0
        fi
        for candidate in ${suffix_options[@]+"${suffix_options[@]}"}; do
            candidate_len=${#candidate}
            if [ "$candidate_len" -gt 0 ]; then
                avail=$((budget - ${#prefix_plain} - candidate_len - 2))
                if [ "$avail" -lt "$min_avail" ]; then
                    continue
                fi
            elif [ "$need_detail" -eq 1 ]; then
                if [ $((budget - ${#prefix_plain})) -lt "$min_avail" ]; then
                    continue
                fi
            fi
            suffix=$candidate
            suffix_len=$candidate_len
            chosen=1
            break
        done
        if [ "$chosen" -eq 1 ]; then
            break
        fi
    done
    if [ "$chosen" -eq 0 ]; then
        suffix=""
        suffix_len=0
    fi
    if [ "$suffix_len" -gt 0 ]; then
        detail_max=$((budget - ${#prefix_plain} - suffix_len - 2))
    else
        detail_max=$((budget - ${#prefix_plain}))
    fi
    if [ "$detail_max" -lt 0 ]; then
        detail_max=0
    fi
    detail_fit=""
    if [ "$need_detail" -eq 1 ] && [ "$detail_max" -gt 0 ]; then
        detail_fit=$(visual_fit_text "$detail_plain" "$detail_max")
    fi
    printf '%s%s' "$HOP_CLEAR" "$prefix_colored"
    if [ -n "$detail_fit" ]; then
        printf '%s%s%s' "$detail_color" "$detail_fit" "$NC"
    fi
    if [ -n "$suffix" ]; then
        pad=$((budget - ${#prefix_plain} - ${#detail_fit} - ${#suffix}))
        if [ "$pad" -lt 2 ]; then
            pad=2
        fi
        while [ "$pad" -gt 0 ]; do
            printf ' '
            pad=$((pad - 1))
        done
        printf '%s%s%s' "$GRAY" "$suffix" "$NC"
    fi
    printf '\n'
}

# Print meta parts packed greedily onto lines; parts are never cut mid-item.
status_detail_print_meta() {
    local budget line="" part candidate
    STATUS_DETAIL_META_LINES=0
    budget=$(($(visual_term_width) - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    for part in "$@"; do
        [ -n "$part" ] || continue
        part=$(visual_fit_text "$part" "$budget")
        if [ -z "$line" ]; then
            line=$part
            continue
        fi
        candidate="${line} · ${part}"
        if [ "${#candidate}" -le "$budget" ]; then
            line=$candidate
        else
            printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$line" "$NC"
            STATUS_DETAIL_META_LINES=$((STATUS_DETAIL_META_LINES + 1))
            line=$part
        fi
    done
    if [ -n "$line" ]; then
        printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$line" "$NC"
        STATUS_DETAIL_META_LINES=$((STATUS_DETAIL_META_LINES + 1))
    fi
}
