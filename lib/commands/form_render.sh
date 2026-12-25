#!/bin/bash
# hop - Server Form Rendering
# Full-screen Mole-style form: section headings, open rows, and a cyan caret
# on the active row. No boxes or reverse-video blocks.

set -euo pipefail

readonly FORM_CURSOR=$'\342\226\217' # ▏

form_render() {
    local term_width budget title right_text
    term_width=$(visual_term_width)
    budget=$((term_width - 1))
    if [ "$budget" -lt 1 ]; then
        budget=1
    fi

    local field_count=${#FORM_FIELD_LABELS[@]}
    local current_section=""
    if [ "$field_count" -gt 0 ]; then
        if [ "${#FORM_FIELD_SECTIONS[@]}" -gt 0 ]; then
            current_section=${FORM_FIELD_SECTIONS[$FORM_SELECTED]:-}
        elif [ -n "${FORM_SECTION_TITLE:-}" ]; then
            current_section=$FORM_SECTION_TITLE
        fi
        right_text="$((FORM_SELECTED + 1))/${field_count}"
        if [ -n "$current_section" ]; then
            right_text="${current_section} · ${right_text}"
        fi
    else
        right_text=""
    fi
    title=$FORM_TITLE

    local msg="" msg1="" msg2="" msg_width message_color="$RED" msg_symbol="$VISUAL_OFF"
    if [ "$FORM_CONFIRM" = "delete" ]; then
        msg="Delete ssh-${FORM_NAME}? Press Y to confirm · any other key cancels"
        message_color="$YELLOW"
        msg_symbol="$VISUAL_WARN"
    elif [ -n "$FORM_MESSAGE" ]; then
        msg="$FORM_MESSAGE"
        if [ "$FORM_MESSAGE_KIND" = "notice" ]; then
            message_color="$GREEN"
            msg_symbol="$ICON_SUCCESS"
        fi
    fi
    if [ -n "$msg" ]; then
        msg_width=$((budget - 4))
        if [ "$msg_width" -lt 1 ]; then
            msg_width=1
        fi
        if [ "${#msg}" -le "$msg_width" ]; then
            msg1=$msg
        else
            msg1=${msg:0:$msg_width}
            msg2=$(visual_fit_text "${msg:$msg_width}" "$msg_width")
        fi
    fi

    local selected_hint=""
    if [ -z "$msg1" ] && [ "$field_count" -gt 0 ]; then
        selected_hint=${FORM_FIELD_HINTS[$FORM_SELECTED]:-}
    fi

    local label_width=$FORM_LABEL_WIDTH
    if [ "$label_width" -gt "$((budget - 6))" ]; then
        label_width=$((budget - 6))
    fi
    if [ "$label_width" -lt 4 ]; then
        label_width=4
    fi
    local value_width=$((budget - label_width - 2))
    if [ "$value_width" -lt 1 ]; then
        value_width=1
    fi

    printf '\033[H'
    visual_screen_title "$title" "$right_text"
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    local use_field_sections=0
    if [ "${#FORM_FIELD_SECTIONS[@]}" -gt 0 ]; then
        use_field_sections=1
    else
        printf '%s' "$HOP_CLEAR"
        visual_section_bar "$FORM_SECTION_TITLE" "$((term_width - 2))"
    fi

    # Flatten section headers, separator blanks, and fields into display rows
    # so long profiles scroll in a height-aware viewport around the selection.
    local -a view_kinds=()
    local -a view_fields=()
    local -a view_sections=()
    local i last_section="" section sel_item=0
    for i in "${!FORM_FIELD_LABELS[@]}"; do
        if [ "$use_field_sections" -eq 1 ]; then
            section=${FORM_FIELD_SECTIONS[$i]:-}
            if [ -n "$section" ] && [ "$section" != "$last_section" ]; then
                if [ -n "$last_section" ]; then
                    view_kinds+=("blank")
                    view_fields+=("")
                    view_sections+=("")
                fi
                view_kinds+=("header")
                view_fields+=("")
                view_sections+=("$section")
                last_section=$section
            fi
        fi
        view_kinds+=("field")
        view_fields+=("$i")
        view_sections+=("")
        if [ "$i" -eq "$FORM_SELECTED" ]; then
            sel_item=$((${#view_kinds[@]} - 1))
        fi
    done

    local term_height info_lines=1 available total_items view_start view_end pos
    term_height=$(visual_term_height)
    if [ -n "$msg2" ]; then
        info_lines=2
    fi
    available=$((term_height - 4 - info_lines))
    if [ "$use_field_sections" -eq 0 ]; then
        available=$((available - 1))
    fi
    if [ "$available" -lt 3 ]; then
        available=3
    fi
    total_items=${#view_kinds[@]}
    view_start=0
    if [ "$total_items" -gt "$available" ]; then
        view_start=$((sel_item - available + 1))
        if [ "$view_start" -lt 0 ]; then
            view_start=0
        fi
        local max_start=$((total_items - available))
        if [ "$view_start" -gt "$max_start" ]; then
            view_start=$max_start
        fi
    fi
    view_end=$((view_start + available))
    if [ "$view_end" -gt "$total_items" ]; then
        view_end=$total_items
    fi

    pos=$view_start
    while [ "$pos" -lt "$view_end" ]; do
        case "${view_kinds[$pos]}" in
            blank)
                printf '\r\033[2K\n'
                ;;
            header)
                printf '%s' "$HOP_CLEAR"
                visual_section_bar "${view_sections[$pos]}" "$((term_width - 2))"
                ;;
            field)
                i=${view_fields[$pos]}
                local selected=0
                if [ "$i" -eq "$FORM_SELECTED" ]; then
                    selected=1
                fi
                local marker="  " label_color="" content=""
                if [ "$selected" -eq 1 ]; then
                    marker="${CYAN}${VISUAL_CARET}${NC} "
                    label_color="${BOLD}${CYAN}"
                fi
                local label_text display_label label_raw
                label_raw=${FORM_FIELD_LABELS[$i]}
                if [ "${FORM_FIELD_REQUIRED[$i]:-0}" = "1" ]; then
                    label_raw="${label_raw} *"
                fi
                display_label=$(visual_fit_text "$label_raw" "$label_width")
                label_text=$(printf '%-*s' "$label_width" "$display_label")
                local raw=${FORM_FIELD_VALUES[$i]}
                local hint=${FORM_FIELD_HINTS[$i]}
                local display="$raw"
                if [ "${FORM_FIELD_SECRET[$i]}" = "1" ] && [ -n "$raw" ] && [ "$FORM_REVEAL" -eq 0 ]; then
                    local stars="" j=0 count=${#raw}
                    while [ "$j" -lt "$count" ]; do
                        stars="${stars}*"
                        j=$((j + 1))
                    done
                    display="$stars"
                fi
                if [ "$selected" -eq 1 ]; then
                    if [ -n "$display" ]; then
                        if [ "$value_width" -gt 1 ]; then
                            local max_display=$((value_width - 1)) keep
                            if [ "${#display}" -gt "$max_display" ]; then
                                keep=$((max_display - 1))
                                if [ "$keep" -lt 0 ]; then
                                    keep=0
                                fi
                                display="…${display:$(( ${#display} - keep ))}"
                            fi
                        else
                            display=""
                        fi
                        content="${display}${CYAN}${FORM_CURSOR}${NC}"
                    else
                        hint=$(visual_fit_text "$hint" "$((value_width - 1))")
                        content="${CYAN}${FORM_CURSOR}${NC}"
                        if [ -n "$hint" ]; then
                            content="${content}${GRAY}${hint}${NC}"
                        fi
                    fi
                else
                    if [ -n "$display" ]; then
                        if [ "$value_width" -eq 1 ]; then
                            display="…"
                        else
                            display=$(visual_fit_text "$display" "$value_width")
                        fi
                        content="$display"
                    elif [ -n "$hint" ]; then
                        hint=$(visual_fit_text "$hint" "$value_width")
                        content="${GRAY}${hint}${NC}"
                    fi
                fi
                printf '\r\033[2K%s%s%s%s%s\n' "$marker" "$label_color" "$label_text" "$NC" "$content"
                ;;
        esac
        pos=$((pos + 1))
    done

    if [ -n "$msg1" ]; then
        printf '\r\033[2K  %s%s%s %s%s%s\n' "$message_color" "$msg_symbol" "$NC" "$message_color" "$msg1" "$NC"
        if [ -n "$msg2" ]; then
            printf '\r\033[2K    %s%s%s\n' "$message_color" "$msg2" "$NC"
        fi
    elif [ -n "$selected_hint" ]; then
        local hint_text
        hint_text=$(visual_fit_text "$selected_hint" "$((budget - 8))")
        printf '\r\033[2K  %sHint%s  %s%s%s\n' "$CYAN" "$NC" "$GRAY" "$hint_text" "$NC"
    else
        printf '\r\033[2K\n'
    fi

    local footer_hint="↑↓ Move · Enter Next"
    if [ "${FORM_FIELD_SECRET[$FORM_SELECTED]}" = "1" ] && [ -n "${FORM_FIELD_VALUES[$FORM_SELECTED]}" ]; then
        if [ "$FORM_REVEAL" -eq 1 ]; then
            footer_hint="↑↓ Move · Enter Next · Ctrl+P Hide"
        else
            footer_hint="↑↓ Move · Enter Next · Ctrl+P Show"
        fi
    fi

    local action_hint="" compact_hint="" tiny_hint="↑↓ · Enter"
    local action_sep="" compact_sep="" tiny_sep=" · " compact_label tiny_shortcut
    local j action_key shortcut
    for j in "${!FORM_ACTION_KEYS[@]}"; do
        action_key=${FORM_ACTION_KEYS[$j]}
        compact_label=${FORM_ACTION_LABELS[$j]}
        case "$action_key" in
            save)
                shortcut="Ctrl+S"
                tiny_shortcut="^S"
                ;;
            draft)
                shortcut="Ctrl+A"
                compact_label="Draft"
                tiny_shortcut="^A"
                ;;
            delete)
                shortcut="Ctrl+D"
                compact_label="Delete"
                tiny_shortcut="^D"
                ;;
            reset)
                shortcut="Ctrl+R"
                compact_label="Reset"
                tiny_shortcut="^R"
                ;;
            cancel)
                shortcut="Esc"
                tiny_shortcut="Esc"
                ;;
        esac
        action_hint="${action_hint}${action_sep}${shortcut} ${FORM_ACTION_LABELS[$j]}"
        compact_hint="${compact_hint}${compact_sep}${shortcut} ${compact_label}"
        tiny_hint="${tiny_hint}${tiny_sep}${tiny_shortcut}"
        action_sep=" · "
        compact_sep=" · "
    done
    local full_footer="${footer_hint} · ${action_hint}"
    local compact_footer="${footer_hint} · ${compact_hint}"
    if [ "${#full_footer}" -le "$budget" ]; then
        footer_hint=$full_footer
    elif [ "${#compact_footer}" -le "$budget" ]; then
        footer_hint=$compact_footer
    else
        footer_hint=$(visual_fit_text "$tiny_hint" "$budget")
    fi
    printf '%s%s\n' "$HOP_CLEAR" "$(visual_rule)"
    printf '%s%s%s%s\n' "$HOP_CLEAR" "$GRAY" "$footer_hint" "$NC"
    printf '\033[J'
}
