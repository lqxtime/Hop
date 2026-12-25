#!/bin/bash
# hop - Visual Primitives
# Bars, section leaders, text sizing and side-by-side layout for the
# Mole-style status dashboard. All glyphs are byte escapes for Bash 3.2.

set -euo pipefail

if [[ -n "${HOP_VISUAL_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_VISUAL_LOADED=1

# In-place line clearing is only useful on a terminal; piped one-shot output
# stays clean so it can be grepped or archived.
if [ -t 1 ]; then
    readonly HOP_CLEAR=$'\r\033[2K'
else
    readonly HOP_CLEAR=""
fi

HOP_WARN_PCT="${HOP_STATUS_WARN_PCT:-70}"
HOP_CRIT_PCT="${HOP_STATUS_CRIT_PCT:-85}"

readonly VISUAL_DOT=$'\342\227\217'      # ●
readonly VISUAL_WARN=$'\342\226\262'     # ▲
readonly VISUAL_CRIT=$'\342\227\206'     # ◆
readonly VISUAL_OFF=$'\342\234\225'      # ✕
readonly VISUAL_LINE=$'\342\224\200'     # ─
readonly VISUAL_CARET=$'\342\226\270'    # ▸
readonly VISUAL_RIGHT=$'\342\206\222'    # →
readonly VISUAL_BAR_FULL=$'\342\226\210'  # █
readonly VISUAL_BAR_EMPTY=$'\342\226\221' # ░
readonly VISUAL_SQUARE=$'\342\226\243'   # ▣
readonly VISUAL_DISK_ICON=$'\342\226\244' # ▤
readonly VISUAL_NET_ICON=$'\342\207\205'  # ⇅
readonly VISUAL_WAIT=$'\342\200\246'     # …
readonly VISUAL_STAR=$'\342\230\205'      # ★
readonly VISUAL_CURSOR=$'\342\226\217'    # ▏

# Normalize a numeric input to an integer percentage in 0..100.
visual_clamp_pct() {
    local pct=$1
    case "$pct" in
        '' | *[!0-9-]*) pct=0 ;;
    esac
    if [ "$pct" -lt 0 ]; then
        pct=0
    elif [ "$pct" -gt 100 ]; then
        pct=100
    fi
    printf '%s\n' "$pct"
}

# Resolve the color variable contents for a percentage.
visual_pct_color() {
    local pct
    pct=$(visual_clamp_pct "$1")
    if [ "$pct" -ge "$HOP_CRIT_PCT" ]; then
        printf '%s' "$RED"
    elif [ "$pct" -ge "$HOP_WARN_PCT" ]; then
        printf '%s' "$YELLOW"
    else
        printf '%s' "$GREEN"
    fi
}

# Render a compact horizontal bar without brackets: a colored block run and
# a dim dotted track. invert=1 keeps the fill length but colors from 100-pct.
visual_bar() {
    local pct=$1 width=$2 invert=${3:-0} forced_color=${4:-}
    local filled=0 color danger
    pct=$(visual_clamp_pct "$pct")
    if [ "$width" -lt 1 ]; then
        width=1
    fi
    filled=$(((pct * width + 50) / 100))
    if [ "$pct" -gt 0 ] && [ "$filled" -eq 0 ]; then
        filled=1
    fi
    if [ "$filled" -gt "$width" ]; then
        filled=$width
    fi
    danger=$pct
    if [ "$invert" = "1" ]; then
        danger=$((100 - pct))
    fi
    color=$(visual_pct_color "$danger")
    if [ -n "$forced_color" ]; then
        color=$forced_color
    fi
    printf '%s%s%s%s%s%s' "$color" "$(visual_repeat "$VISUAL_BAR_FULL" "$filled")" "$NC" \
        "$GRAY" "$(visual_repeat "$VISUAL_BAR_EMPTY" "$((width - filled))")$NC"
}

# Repeat one string a number of times.
visual_repeat() {
    local glyph=$1 count=$2 out="" i=0
    while [ "$i" -lt "$count" ]; do
        out="${out}${glyph}"
        i=$((i + 1))
    done
    printf '%s' "$out"
}

# Indented menu group heading used by the main and Tools menus.
visual_menu_section() {
    local title=$1
    local display
    display=$(visual_fit_text "$title" "$(( $(visual_term_width) - 5 ))")
    printf '%s  %s%s%s %s%s%s\n' "$HOP_CLEAR" "$CYAN" "$VISUAL_DOT" "$NC" "$BOLD" "$display" "$NC"
}

# Section heading: cyan icon and bold title.
visual_section_heading() {
    local icon=$1 title=$2
    printf '%s%s%s %s%s%s\n' "$CYAN" "$icon" "$NC" "$BOLD" "$title" "$NC"
}

# Dashed rule that fits the requested width, alternating dashes and
# single-cell gaps so it stays clearly distinct from the solid frame rules.
visual_dashed_rule() {
    local width=${1:-}
    if [ -z "$width" ]; then
        width=$(($(visual_term_width) - 2))
    fi
    if [ "$width" -lt 1 ]; then
        width=1
    fi
    local fill
    fill=$(visual_repeat "${VISUAL_LINE} " "$((width / 2))")
    if [ $((width % 2)) -ne 0 ]; then
        fill="${fill}${VISUAL_LINE}"
    fi
    printf '%s%s%s' "$GRAY" "$fill" "$NC"
}

# Section heading with a dashed rule filling the requested width.
visual_section_bar() {
    local title=$1 width=${2:-}
    if [ -z "$width" ]; then
        width=$(( $(visual_term_width) - 2 ))
    fi
    if [ "$width" -lt 4 ]; then
        width=4
    fi
    local title_max=$((width - 3))
    local title_display avail
    title_display=$(visual_fit_text "$title" "$title_max")
    printf '%s%s%s %s%s%s' "$CYAN" "$VISUAL_DOT" "$NC" "$BOLD" "$title_display" "$NC"
    avail=$((width - 2 - ${#title_display} - 1))
    if [ "$avail" -gt 0 ]; then
        printf ' %s' "$(visual_dashed_rule "$avail")"
    fi
    printf '\n'
}

# Screen title bar: green hop wordmark, cyan caret, bold title, optional gray
# right-aligned context. Fits the current terminal without wrapping.
visual_screen_title() {
    local title=$1 right=${2:-}
    local term_width budget left_plain left_colored title_max right_display pad
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi
    title_max=$((budget - 6))
    if [ -n "$right" ] && [ "${#right}" -le $((budget - 18)) ]; then
        title_max=$((budget - 6 - ${#right} - 2))
    else
        right=""
    fi
    if [ "$title_max" -lt 1 ]; then
        title_max=1
    fi
    title=$(visual_fit_text "$title" "$title_max")
    left_plain="hop $VISUAL_CARET ${title}"
    left_colored="${BOLD}${GREEN}hop${NC} ${CYAN}${VISUAL_CARET}${NC} ${BOLD}${title}${NC}"
    printf '%s%s' "$HOP_CLEAR" "$left_colored"
    if [ -n "$right" ]; then
        right_display=$(visual_fit_text "$right" "$((budget - ${#left_plain} - 2))")
        pad=$((budget - ${#left_plain} - ${#right_display}))
        if [ "$pad" -ge 2 ]; then
            printf '%*s%s%s%s' "$pad" "" "$GRAY" "$right_display" "$NC"
        fi
    fi
    printf '\n'
}

# Clear the screen and print a titled prompt header above a solid rule.
visual_screen_header() {
    local title=$1 right=${2:-}
    printf '\033[H\033[J'
    visual_screen_title "$title" "$right"
    printf '%s\n' "$(visual_rule)"
    printf '\n'
}

# Print the terminal width, defaulting to 100 when not attached to a terminal.
# Command substitution pipes stdout, so check the process file descriptors and
# query the controlling terminal directly instead of testing fd 1.
visual_term_width() {
    local cols="" size=""
    if [ -t 0 ] || [ -t 1 ] || [ -t 2 ]; then
        size=$(stty size 2> /dev/null < /dev/tty || true)
        cols=${size#* }
    fi
    case "$cols" in
        '' | *[!0-9]*) cols=100 ;;
    esac
    if [ "$cols" -eq 0 ]; then
        cols=100
    fi
    printf '%s\n' "$cols"
}

# Horizontal rule that always fits the current terminal width. Two columns are
# left unused so terminal auto-wrap never pushes the rule onto a new line.
visual_rule() {
    local width
    width=$(($(visual_term_width) - 2))
    if [ "$width" -lt 1 ]; then
        width=1
    fi
    printf '%s%s%s' "$GRAY" "$(visual_repeat "$VISUAL_LINE" "$width")" "$NC"
}

# Apple Terminal draws square-bracket marks around shell prompt lines. Those
# marks belong to the terminal's own line model, are not part of hop's output,
# and cannot be removed by an escape sequence. For full-screen views, scroll
# the current page into scrollback once so no marked prompt line remains in
# the visible viewport. Other terminals do not need this.
visual_scroll_past_prompt_marks() {
    if [ "${TERM_PROGRAM:-}" != "Apple_Terminal" ]; then
        return 0
    fi
    if [ "${HOP_PROMPT_MARKS_CLEARED:-}" = "1" ]; then
        return 0
    fi
    HOP_PROMPT_MARKS_CLEARED=1
    local height row=0
    height=$(visual_term_height)
    printf '\033[%d;1H' "$height"
    while [ "$row" -lt "$height" ]; do
        printf '\n'
        row=$((row + 1))
    done
    printf '\033[H'
}

# Print the terminal height, defaulting to 24 when not attached to a terminal.
visual_term_height() {
    local rows="" size=""
    if [ -t 0 ] || [ -t 1 ] || [ -t 2 ]; then
        size=$(stty size 2> /dev/null < /dev/tty || true)
        rows=${size%% *}
    fi
    case "$rows" in
        '' | *[!0-9]*) rows=24 ;;
    esac
    if [ "$rows" -eq 0 ]; then
        rows=24
    fi
    printf '%s\n' "$rows"
}

# Count terminal columns of a rendered line (ANSI escapes stripped, UTF-8
# continuation bytes removed so every glyph counts as one column).
visual_visible_width() {
    local count
    count=$(printf '%s\n' "$1" |
        sed $'s/\x1b\\[[0-9;]*m//g' |
        LC_ALL=C tr -d '\200-\277' |
        wc -c | tr -d ' ')
    if [ "$count" -lt 1 ]; then
        count=1
    fi
    printf '%s\n' "$((count - 1))"
}

# Truncate plain text to at most max columns, marking a cut with "~".
visual_fit_text() {
    local text=$1 max=$2
    if [ "$max" -lt 1 ]; then
        return 0
    fi
    if [ "${#text}" -le "$max" ]; then
        printf '%s' "$text"
        return 0
    fi
    if [ "$max" -eq 1 ]; then
        printf '~'
        return 0
    fi
    printf '%s~' "${text:0:$((max - 1))}"
}

# Truncate from the middle so both a long path's start and its trailing
# explanation or suffix remain visible.
visual_fit_middle() {
    local text=$1 max=$2 head tail
    if [ "$max" -lt 1 ]; then
        return 0
    fi
    if [ "${#text}" -le "$max" ]; then
        printf '%s' "$text"
        return 0
    fi
    if [ "$max" -eq 1 ]; then
        printf '~'
        return 0
    fi
    head=$(((max - 1) / 2))
    tail=$((max - 1 - head))
    printf '%s~%s' "${text:0:$head}" "${text:$(( ${#text} - tail ))}"
}

# Print two multi-line blocks side by side. Each row is redrawn with a clear
# escape so the monitor can update in place. With stack=1 the blocks are
# printed one after the other for narrow terminals.
visual_side_by_side() {
    local left=$1 right=$2 left_width=$3 stack=${4:-0}
    local -a left_lines=() right_lines=()
    local line i max pad
    while IFS= read -r line; do
        left_lines+=("$line")
    done <<< "$left"
    while IFS= read -r line; do
        right_lines+=("$line")
    done <<< "$right"

    if [ "$stack" = "1" ]; then
        for line in "${left_lines[@]}"; do
            printf '%s%s\n' "$HOP_CLEAR" "$line"
        done
        printf '%s\n' "$HOP_CLEAR"
        for line in "${right_lines[@]}"; do
            printf '%s%s\n' "$HOP_CLEAR" "$line"
        done
        return 0
    fi

    max=${#left_lines[@]}
    if [ "${#right_lines[@]}" -gt "$max" ]; then
        max=${#right_lines[@]}
    fi
    i=0
    while [ "$i" -lt "$max" ]; do
        local left_line="${left_lines[$i]:-}"
        local right_line="${right_lines[$i]:-}"
        printf '%s%s' "$HOP_CLEAR" "$left_line"
        if [ -n "$right_line" ]; then
            pad=$((left_width - $(visual_visible_width "$left_line")))
            while [ "$pad" -gt 0 ]; do
                printf ' '
                pad=$((pad - 1))
            done
            printf '  %s' "$right_line"
        fi
        printf '\n'
        i=$((i + 1))
    done
}
