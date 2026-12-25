#!/bin/bash
# hop - Status Probe Parser
# Turns remote probe output into normalized per-host metric fields.

set -euo pipefail

if [[ -n "${HOP_STATUS_PARSE_LOADED:-}" ]]; then
    return 0
fi
readonly HOP_STATUS_PARSE_LOADED=1

status_parse_host() {
    local idx=$1 name=$2 work=$3
    local rc=""
    if [ -f "$work/$name.rc" ]; then
        IFS= read -r rc < "$work/$name.rc" || true
    fi
    case "$rc" in
        '' | *[!0-9]*) rc=1 ;;
    esac
    STAT_RC[$idx]=$rc

    if [ "$rc" -ne 0 ]; then
        STAT_STATUS[$idx]="offline"
        STAT_ERROR[$idx]=$(status_error_message "$rc" "$name" "$work")
        return 0
    fi

    local probe_file="$work/$name.probe"
    if ! awk -v b="$HOP_PROBE_BEGIN" -v e="$HOP_PROBE_END" '
        index($0, b) { inprobe = 1; next }
        index($0, e) { inprobe = 0; found = 1; exit }
        inprobe { sub(/\r+$/, ""); print }
        END { if (!found) exit 1 }
    ' "$work/$name.raw" > "$probe_file"; then
        STAT_STATUS[$idx]="offline"
        STAT_ERROR[$idx]="No probe response"
        return 0
    fi
    if [ ! -s "$probe_file" ]; then
        STAT_STATUS[$idx]="offline"
        STAT_ERROR[$idx]="Empty probe response"
        return 0
    fi

    local line="" hostname="" kernel="" uptime="" cores="" load1="" load5="" load15=""
    local cpu="" mem_total=0 mem_avail=0 mem_free=0 mem_buffers=0 mem_cached=0
    local swap_total=0 swap_free=0
    local disk_lines="" proc_lines="" gpu_lines=""
    local net_rx=0 net_tx=0 have_net=0
    local dio_r=0 dio_w=0 have_dio=0

    while IFS= read -r line; do
        case "$line" in
            HOST=*) hostname=${line#HOST=} ;;
            KERNEL=*) kernel=${line#KERNEL=} ;;
            UPTIME=*) uptime=${line#UPTIME=} ;;
            CORES=*) cores=${line#CORES=} ;;
            LOAD1=*) load1=${line#LOAD1=} ;;
            LOAD5=*) load5=${line#LOAD5=} ;;
            LOAD15=*) load15=${line#LOAD15=} ;;
            CPU=*) cpu=${line#CPU=} ;;
            MEM_TOTAL_KB=*) mem_total=${line#MEM_TOTAL_KB=} ;;
            MEM_AVAIL_KB=*) mem_avail=${line#MEM_AVAIL_KB=} ;;
            MEM_FREE_KB=*) mem_free=${line#MEM_FREE_KB=} ;;
            MEM_BUFFERS_KB=*) mem_buffers=${line#MEM_BUFFERS_KB=} ;;
            MEM_CACHED_KB=*) mem_cached=${line#MEM_CACHED_KB=} ;;
            SWAP_TOTAL_KB=*) swap_total=${line#SWAP_TOTAL_KB=} ;;
            SWAP_FREE_KB=*) swap_free=${line#SWAP_FREE_KB=} ;;
            DISK\ *)
                local disk_item=${line#DISK }
                if [ -n "$disk_lines" ]; then
                    disk_lines="${disk_lines}"$'\n'"$disk_item"
                else
                    disk_lines="$disk_item"
                fi
                ;;
            DISKIO\ *)
                local dio_line=${line#DISKIO }
                local d_r="" d_w=""
                read -r d_r d_w <<< "$dio_line"
                case "$d_r" in '' | *[!0-9]*) ;; *) dio_r=$d_r ;; esac
                case "$d_w" in '' | *[!0-9]*) ;; *) dio_w=$d_w ;; esac
                if [ -n "$d_r" ] && [ -n "$d_w" ]; then
                    have_dio=1
                fi
                ;;
            NET\ *)
                local net_line=${line#NET }
                local n_rx="" n_tx=""
                read -r n_rx n_tx <<< "$net_line"
                case "$n_rx" in '' | *[!0-9]*) ;; *) net_rx=$n_rx ;; esac
                case "$n_tx" in '' | *[!0-9]*) ;; *) net_tx=$n_tx ;; esac
                if [ -n "$n_rx" ] && [ -n "$n_tx" ]; then
                    have_net=1
                fi
                ;;
            PROC\ *)
                local proc_item=${line#PROC }
                if [ -n "$proc_lines" ]; then
                    proc_lines="${proc_lines}"$'\n'"$proc_item"
                else
                    proc_lines="$proc_item"
                fi
                ;;
            GPU\ *)
                local gpu_item=${line#GPU }
                if [ -n "$gpu_lines" ]; then
                    gpu_lines="${gpu_lines}"$'\n'"$gpu_item"
                else
                    gpu_lines="$gpu_item"
                fi
                ;;
        esac
    done < "$probe_file"

    case "$cores" in '' | *[!0-9]*) cores="" ;; esac
    STAT_HOSTNAME[$idx]=$hostname
    STAT_KERNEL[$idx]=$kernel
    STAT_UPTIME[$idx]=$uptime
    STAT_CORES[$idx]=$cores
    STAT_LOAD1[$idx]=$load1
    STAT_LOAD5[$idx]=$load5
    STAT_LOAD15[$idx]=$load15
    STAT_CPU[$idx]=$cpu
    STAT_DISK_LINES[$idx]=$disk_lines
    STAT_PROC_LINES[$idx]=$proc_lines
    STAT_GPU_LINES[$idx]=$gpu_lines
    STAT_NET_RX_RATE[$idx]=""
    STAT_NET_TX_RATE[$idx]=""
    STAT_DISKIO_R_RATE[$idx]=""
    STAT_DISKIO_W_RATE[$idx]=""

    # Memory: prefer MemAvailable; fall back to the classic free formula only
    # when the kernel does not expose MemAvailable.
    case "$mem_total" in '' | *[!0-9]*) mem_total=0 ;; esac
    case "$mem_avail" in '' | *[!0-9]*) mem_avail=0 ;; esac
    case "$mem_free" in '' | *[!0-9]*) mem_free=0 ;; esac
    case "$mem_buffers" in '' | *[!0-9]*) mem_buffers=0 ;; esac
    case "$mem_cached" in '' | *[!0-9]*) mem_cached=0 ;; esac
    case "$swap_total" in '' | *[!0-9]*) swap_total=0 ;; esac
    case "$swap_free" in '' | *[!0-9]*) swap_free=0 ;; esac

    local mem_used=0 mem_pct10=0 swap_pct10=0
    if [ "$mem_total" -gt 0 ]; then
        if [ "$mem_avail" -gt 0 ]; then
            mem_used=$((mem_total - mem_avail))
        else
            mem_used=$((mem_total - mem_free - mem_buffers - mem_cached))
        fi
        if [ "$mem_used" -lt 0 ]; then
            mem_used=0
        fi
        mem_pct10=$(((mem_used * 1000 + mem_total / 2) / mem_total))
    fi
    if [ "$swap_total" -gt 0 ]; then
        local swap_used=$((swap_total - swap_free))
        if [ "$swap_used" -lt 0 ]; then
            swap_used=0
        fi
        swap_pct10=$(((swap_used * 1000 + swap_total / 2) / swap_total))
    fi
    STAT_MEM_TOTAL_KB[$idx]=$mem_total
    STAT_MEM_USED_KB[$idx]=$mem_used
    STAT_MEM_AVAIL_KB[$idx]=$mem_avail
    STAT_MEM_FREE_KB[$idx]=$mem_free
    STAT_MEM_BUFFERS_KB[$idx]=$mem_buffers
    STAT_MEM_CACHED_KB[$idx]=$mem_cached
    STAT_MEM_PCT10[$idx]=$mem_pct10
    STAT_MEM_PCT[$idx]=$(((mem_pct10 + 5) / 10))
    STAT_SWAP_TOTAL_KB[$idx]=$swap_total
    STAT_SWAP_FREE_KB[$idx]=$swap_free
    STAT_SWAP_PCT10[$idx]=$swap_pct10

    local disk_pct=0 disk_mount="" disk_used=0 disk_total=0 disk_count=0
    if [ -n "$disk_lines" ]; then
        local d_mount d_total d_used d_avail d_pct
        while read -r d_mount d_total d_used d_avail d_pct; do
            case "$d_pct" in '' | *[!0-9]*) continue ;; esac
            disk_count=$((disk_count + 1))
            case "$d_total" in '' | *[!0-9]*) d_total=0 ;; esac
            case "$d_used" in '' | *[!0-9]*) d_used=0 ;; esac
            if [ "$d_pct" -gt "$disk_pct" ]; then
                disk_pct=$d_pct
                disk_mount=$d_mount
                disk_used=$d_used
                disk_total=$d_total
            fi
        done <<< "$disk_lines"
    fi
    STAT_DISK_PCT[$idx]=$disk_pct
    STAT_DISK_MOUNT[$idx]=$disk_mount
    STAT_DISK_USED_KB[$idx]=$disk_used
    STAT_DISK_TOTAL_KB[$idx]=$disk_total
    STAT_DISK_COUNT[$idx]=$disk_count
    if [ -n "$disk_lines" ]; then
        HIST_DISK[$idx]=$(status_append_history "${HIST_DISK[$idx]:-}" "$disk_pct")
    fi

    local gpu_count=0 gpu_util_max=-1 gpu_util_idx="" gpu_mem_pct10=0 gpu_temp=-1
    local gpu_mem_used_sum=0 gpu_mem_total_sum=0
    if [ -n "$gpu_lines" ]; then
        local g_idx g_name g_util g_mused g_mtotal g_temp
        while read -r g_idx g_name g_util g_mused g_mtotal g_temp; do
            [ -n "$g_idx" ] || continue
            case "$g_idx" in *[!0-9]*) continue ;; esac
            gpu_count=$((gpu_count + 1))
            case "$g_util" in '' | *[!0-9]*) ;; *)
                if [ "$gpu_util_max" -lt 0 ] || [ "$g_util" -gt "$gpu_util_max" ]; then
                    gpu_util_max=$g_util
                    gpu_util_idx=$g_idx
                fi
                ;;
            esac
            case "$g_mused" in '' | *[!0-9]*) ;; *) gpu_mem_used_sum=$((gpu_mem_used_sum + g_mused)) ;; esac
            case "$g_mtotal" in '' | *[!0-9]*) ;; *) gpu_mem_total_sum=$((gpu_mem_total_sum + g_mtotal)) ;; esac
            case "$g_temp" in '' | *[!0-9]*) ;; *)
                if [ "$gpu_temp" -lt 0 ] || [ "$g_temp" -gt "$gpu_temp" ]; then
                    gpu_temp=$g_temp
                fi
                ;;
            esac
        done <<< "$gpu_lines"
    fi
    if [ "$gpu_mem_total_sum" -gt 0 ]; then
        gpu_mem_pct10=$(((gpu_mem_used_sum * 1000 + gpu_mem_total_sum / 2) / gpu_mem_total_sum))
    fi
    STAT_GPU_COUNT[$idx]=$gpu_count
    if [ "$gpu_util_max" -ge 0 ]; then
        STAT_GPU_UTIL[$idx]=$gpu_util_max
        STAT_GPU_UTIL_IDX[$idx]=$gpu_util_idx
    else
        STAT_GPU_UTIL[$idx]=""
        STAT_GPU_UTIL_IDX[$idx]=""
    fi
    STAT_GPU_MEM_PCT10[$idx]=$gpu_mem_pct10
    STAT_GPU_MEM_PCT[$idx]=$(((gpu_mem_pct10 + 5) / 10))
    if [ "$gpu_temp" -ge 0 ]; then
        STAT_GPU_TEMP[$idx]=$gpu_temp
    else
        STAT_GPU_TEMP[$idx]=""
    fi

    local now now_hms
    now=$(date +%s)
    now_hms=$(date +%H:%M:%S)
    STAT_COLLECT_TS[$idx]=$now
    STAT_LAST_OK[$idx]=$now_hms

    if [ "$have_net" -eq 1 ]; then
        if [ -n "${PREV_NET_RX[$idx]+present}" ] && [ -n "${PREV_NET_TS[$idx]:-}" ] && [ "$now" -gt "${PREV_NET_TS[$idx]}" ]; then
            local dt=$((now - PREV_NET_TS[$idx]))
            local dr=$((net_rx - PREV_NET_RX[$idx]))
            local dt_x=$((net_tx - PREV_NET_TX[$idx]))
            if [ "$dr" -lt 0 ]; then dr=0; fi
            if [ "$dt_x" -lt 0 ]; then dt_x=0; fi
            STAT_NET_RX_RATE[$idx]=$((dr / dt))
            STAT_NET_TX_RATE[$idx]=$((dt_x / dt))
        fi
        PREV_NET_RX[$idx]=$net_rx
        PREV_NET_TX[$idx]=$net_tx
        PREV_NET_TS[$idx]=$now
    fi
    if [ "$have_dio" -eq 1 ]; then
        if [ -n "${PREV_DIO_R[$idx]+present}" ] && [ -n "${PREV_DIO_TS[$idx]:-}" ] && [ "$now" -gt "${PREV_DIO_TS[$idx]}" ]; then
            local dt_d=$((now - PREV_DIO_TS[$idx]))
            local dr_d=$((dio_r - PREV_DIO_R[$idx]))
            local dw_d=$((dio_w - PREV_DIO_W[$idx]))
            if [ "$dr_d" -lt 0 ]; then dr_d=0; fi
            if [ "$dw_d" -lt 0 ]; then dw_d=0; fi
            STAT_DISKIO_R_RATE[$idx]=$((dr_d / dt_d))
            STAT_DISKIO_W_RATE[$idx]=$((dw_d / dt_d))
        fi
        PREV_DIO_R[$idx]=$dio_r
        PREV_DIO_W[$idx]=$dio_w
        PREV_DIO_TS[$idx]=$now
    fi

    case "$cpu" in
        '' | *[!0-9.]*) ;;
        *)
            HIST_CPU[$idx]=$(status_append_history "${HIST_CPU[$idx]:-}" "$cpu")
            ;;
    esac
    HIST_MEM[$idx]=$(status_append_history "${HIST_MEM[$idx]:-}" "$mem_pct10")
    if [ -n "${STAT_NET_RX_RATE[$idx]}" ]; then
        HIST_NET_DOWN[$idx]=$(status_append_history "${HIST_NET_DOWN[$idx]:-}" "${STAT_NET_RX_RATE[$idx]}")
    fi
    if [ -n "${STAT_NET_TX_RATE[$idx]}" ]; then
        HIST_NET_UP[$idx]=$(status_append_history "${HIST_NET_UP[$idx]:-}" "${STAT_NET_TX_RATE[$idx]}")
    fi
    if [ "$gpu_util_max" -ge 0 ]; then
        HIST_GPU[$idx]=$(status_append_history "${HIST_GPU[$idx]:-}" "$gpu_util_max")
    fi
    if [ -n "${STAT_DISKIO_R_RATE[$idx]}" ]; then
        HIST_IO_R[$idx]=$(status_append_history "${HIST_IO_R[$idx]:-}" "${STAT_DISKIO_R_RATE[$idx]}")
    fi
    if [ -n "${STAT_DISKIO_W_RATE[$idx]}" ]; then
        HIST_IO_W[$idx]=$(status_append_history "${HIST_IO_W[$idx]:-}" "${STAT_DISKIO_W_RATE[$idx]}")
    fi

    STAT_STATUS[$idx]="online"
    STAT_ERROR[$idx]=""
}
