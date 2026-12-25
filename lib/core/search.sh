#!/bin/bash
# hop - Script Search Text
# Builds the lowercase text used by list/picker filtering from a script's
# name, target and profile metadata.

set -euo pipefail

if [[ -n "${HOP_SEARCH_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_SEARCH_LOADED=1

script_search_text() {
    local file=$1 name=$2 text
    load_script_metadata "$file"
    text="${name} ${SCRIPT_HOST} ${SCRIPT_NOTE}"
    if grep -q '^# hop-profile: 1$' "$file"; then
        profile_load_from_script "$file"
        text="${text} ${PROFILE_USER} ${PROFILE_HOST} ${PROFILE_PORT} ${PROFILE_PROXY_JUMP} ${PROFILE_COMMENT} ${PROFILE_GROUP} ${PROFILE_TAGS}"
    fi
    printf '%s' "$text" | tr '[:upper:]' '[:lower:]'
}

# True when a script matches a query made of whitespace-separated tokens.
# Supported tokens: tag:X, group:X, user:X, host:X, port:X, proxy:X, auth:X,
# name:X, plus plain text tokens matched against the full search text. All
# tokens must match. Queries are case-insensitive.
script_matches_filter() {
    local file=$1 name=$2 query=$3
    local query_lower search_text token wanted tag_item
    local -a tokens=()
    local -a tag_items=()
    local p_user="" p_host="" p_port="22" p_proxy="" p_auth="" p_group="" p_tags=""
    query_lower=$(printf '%s' "$query" | tr '[:upper:]' '[:lower:]')
    if [ -z "$query_lower" ]; then
        return 0
    fi
    load_script_metadata "$file"
    local meta_host=$SCRIPT_HOST
    if grep -q '^# hop-profile: 1$' "$file"; then
        profile_load_from_script "$file"
        p_user=$PROFILE_USER
        p_host=$PROFILE_HOST
        p_port=$PROFILE_PORT
        p_proxy=$PROFILE_PROXY_JUMP
        p_auth=$PROFILE_AUTH
        p_group=$PROFILE_GROUP
        p_tags=$PROFILE_TAGS
    else
        p_user=$SCRIPT_TARGET_USER
        p_host=$SCRIPT_TARGET_HOST
        if [ -n "$SCRIPT_TARGET_PORT" ]; then p_port=$SCRIPT_TARGET_PORT; fi
    fi
    p_user=$(printf '%s' "$p_user" | tr '[:upper:]' '[:lower:]')
    p_host=$(printf '%s' "$p_host" | tr '[:upper:]' '[:lower:]')
    p_port=$(printf '%s' "$p_port" | tr '[:upper:]' '[:lower:]')
    p_proxy=$(printf '%s' "$p_proxy" | tr '[:upper:]' '[:lower:]')
    p_auth=$(printf '%s' "$p_auth" | tr '[:upper:]' '[:lower:]')
    p_group=$(printf '%s' "$p_group" | tr '[:upper:]' '[:lower:]')
    p_tags=$(printf '%s' "$p_tags" | tr '[:upper:]' '[:lower:]')
    meta_host=$(printf '%s' "$meta_host" | tr '[:upper:]' '[:lower:]')
    search_text=$(script_search_text "$file" "$name")

    read -r -a tokens <<< "$query_lower"
    for token in ${tokens[@]+"${tokens[@]}"}; do
        case "$token" in
            tag:*)
                wanted=${token#tag:}
                [ -n "$wanted" ] || return 1
                local matched_tag=1
                tag_items=()
                IFS=',' read -r -a tag_items <<< "$p_tags"
                matched_tag=0
                for tag_item in ${tag_items[@]+"${tag_items[@]}"}; do
                    tag_item=${tag_item#"${tag_item%%[![:space:]]*}"}
                    tag_item=${tag_item%"${tag_item##*[![:space:]]}"}
                    if [ "$tag_item" = "$wanted" ]; then matched_tag=1; fi
                done
                [ "$matched_tag" -eq 1 ] || return 1
                ;;
            group:*)
                wanted=${token#group:}
                [ -n "$wanted" ] && [ "$p_group" = "$wanted" ] || return 1
                ;;
            user:*)
                wanted=${token#user:}
                [ -n "$wanted" ] && [ "$p_user" = "$wanted" ] || return 1
                ;;
            host:*)
                wanted=${token#host:}
                [ -n "$wanted" ] || return 1
                case "$p_host $meta_host" in
                    *"$wanted"*) ;;
                    *) return 1 ;;
                esac
                ;;
            port:*)
                wanted=${token#port:}
                [ -n "$wanted" ] && [ "$p_port" = "$wanted" ] || return 1
                ;;
            proxy:*)
                wanted=${token#proxy:}
                [ -n "$wanted" ] || return 1
                case "$p_proxy" in
                    *"$wanted"*) ;;
                    *) return 1 ;;
                esac
                ;;
            auth:*)
                wanted=${token#auth:}
                [ -n "$wanted" ] && [ "$p_auth" = "$wanted" ] || return 1
                ;;
            name:*)
                wanted=${token#name:}
                [ -n "$wanted" ] || return 1
                case "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" in
                    *"$wanted"*) ;;
                    *) return 1 ;;
                esac
                ;;
            *)
                case "$search_text" in
                    *"$token"*) ;;
                    *) return 1 ;;
                esac
                ;;
        esac
    done
    return 0
}
