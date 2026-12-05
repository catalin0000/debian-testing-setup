#!/usr/bin/env bash
set -euo pipefail

detect_container_from_cmdline() {
    local cmdline="$1"
    local re_perm='waypipe-perm-([^/ ]+)\.sock'
    local re_oneshot='waypipe-([^/ ]+)\.[A-Za-z0-9]{6}[/ ]waypipe\.sock'
    local re_exec='(^|[[:space:]])incus[[:space:]]+exec[[:space:]]+([^[:space:]-][^[:space:]]*)'

    if [[ "$cmdline" =~ $re_perm ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi
    if [[ "$cmdline" =~ $re_oneshot ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi
    if [[ "$cmdline" =~ $re_exec ]]; then
        printf '%s\n' "${BASH_REMATCH[2]}"
        return 0
    fi
    return 1
}

detect_container_for_pid() {
    local root_pid="${1:-}"
    [[ -n "$root_pid" && "$root_pid" -gt 0 && -r "/proc/${root_pid}/cmdline" ]] 2>/dev/null || return 1

    local cmdline cname=""
    cmdline="$(tr '\0' ' ' < "/proc/${root_pid}/cmdline" 2>/dev/null || true)"
    if cname="$(detect_container_from_cmdline "$cmdline")"; then
        printf '%s\n' "$cname"
        return 0
    fi

    # Check child/descendant processes (e.g., alacritty running 'incus exec <name>')
    cname="$(ps -eo pid=,ppid=,args= 2>/dev/null | awk -v root="$root_pid" '
        {
            p = $1; pp = $2;
            parent[p] = pp;
            $1 = ""; $2 = "";
            args[p] = $0;
            pids[++n] = p;
        }
        END {
            for (i = 1; i <= n; i++) {
                p = pids[i];
                cur = p;
                for (d = 0; d < 6 && cur > 1; d++) {
                    if (cur == root) {
                        if (match(args[p], /incus[[:space:]]+exec[[:space:]]+[^[:space:]-][^[:space:]]*/)) {
                            s = substr(args[p], RSTART, RLENGTH);
                            sub(/^incus[[:space:]]+exec[[:space:]]+/, "", s);
                            print s;
                            exit;
                        }
                        break;
                    }
                    cur = parent[cur];
                }
            }
        }
    ' || true)"

    if [[ -n "$cname" ]]; then
        printf '%s\n' "$cname"
        return 0
    fi
    return 1
}

detect_vpn_proxy_for_node() {
    local app_id="${1:-}" root_pid="${2:-}"
    local re_appid='^vpn-proxy-([0-9]+)$'
    if [[ "$app_id" =~ $re_appid ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi

    [[ -n "$root_pid" && "$root_pid" -gt 0 ]] 2>/dev/null || return 1

    local -A ns_map=()
    local d spid PORT="" NETNS_ID=""
    shopt -s nullglob
    for d in /run/vpn-proxy/*; do
        [[ -f "${d}/meta" && -f "${d}/socat.pid" ]] || continue
        spid="$(<"${d}/socat.pid")"
        [[ -n "$spid" && -d "/proc/$spid" ]] || continue
        PORT="" NETNS_ID=""
        # shellcheck disable=SC1090
        source "${d}/meta"
        [[ -n "$PORT" && -n "$NETNS_ID" ]] && ns_map["$NETNS_ID"]="$PORT"
    done
    shopt -u nullglob

    local re_cmd_shell='vpn-proxy[[:space:]]+(shell|_shell_exec)[[:space:]]+([0-9]+)'
    local re_cmd_netns='ip[[:space:]]+netns[[:space:]]+exec[[:space:]]+vpn-([0-9]+)'
    local p args ns_link
    while IFS=$'\t' read -r p args; do
        [[ -n "$p" ]] || continue
        if [[ ${#ns_map[@]} -gt 0 && -r "/proc/${p}/ns/net" ]]; then
            ns_link="$(readlink "/proc/${p}/ns/net" 2>/dev/null || true)"
            if [[ -n "$ns_link" && -n "${ns_map[$ns_link]:-}" ]]; then
                printf '%s\n' "${ns_map[$ns_link]}"
                return 0
            fi
        fi
        if [[ "$args" =~ $re_cmd_shell ]]; then
            printf '%s\n' "${BASH_REMATCH[2]}"
            return 0
        fi
        if [[ "$args" =~ $re_cmd_netns ]]; then
            printf '%s\n' "${BASH_REMATCH[1]}"
            return 0
        fi
    done < <(ps -eo pid=,ppid=,args= 2>/dev/null | awk -v root="$root_pid" '
        {
            p = $1; pp = $2;
            parent[p] = pp;
            $1 = ""; $2 = "";
            sub(/^[[:space:]]+/, "", $0);
            args[p] = $0;
            pids[++n] = p;
        }
        END {
            for (i = 1; i <= n; i++) {
                p = pids[i];
                cur = p;
                for (d = 0; d < 8 && cur > 1; d++) {
                    if (cur == root) {
                        printf "%s\t%s\n", p, args[p];
                        break;
                    }
                    cur = parent[cur];
                }
            }
        }
    ' || true)

    return 1
}

LAST_OUT=""
emit_focused() {
    local info title app_id pid cname="" vport="" short_title text tooltip cls out

    info="$(swaymsg -t get_tree 2>/dev/null | jq -r '
        [.. | objects | select(.focused? == true and .type? != "workspace" and .type? != "output")] | .[0] // empty
        | [(.name // ""), (.app_id // .window_properties?.class // ""), ((.pid // 0) | tostring)] | @tsv
    ' 2>/dev/null || true)"

    if [[ -z "$info" ]]; then
        out='{"text":""}'
    else
        IFS=$'\t' read -r title app_id pid <<<"$info"
        cname="$(detect_container_for_pid "$pid" || true)"
        if [[ -z "$cname" ]]; then
            vport="$(detect_vpn_proxy_for_node "$app_id" "$pid" || true)"
        fi

        if [[ ${#title} -gt 55 ]]; then
            short_title="${title:0:52}..."
        else
            short_title="$title"
        fi

        if [[ -n "$cname" ]]; then
            text="${short_title} — container: ${cname}"
            tooltip="Container: ${cname}"$'\n'"App: ${app_id:-unknown}"$'\n'"${title}"
            cls="container"
        elif [[ -n "$vport" ]]; then
            local TYPE="" CONFIG="" TUN_IF="" exit_ip=""
            if [[ -f "/run/vpn-proxy/${vport}/meta" ]]; then
                # shellcheck disable=SC1090
                source "/run/vpn-proxy/${vport}/meta"
            fi
            [[ -f "/run/vpn-proxy/${vport}/exit_ip" ]] && exit_ip="$(<"/run/vpn-proxy/${vport}/exit_ip")"
            text="${short_title} — vpn-proxy :${vport}"
            tooltip="VPN Proxy Shell: 127.0.0.1:${vport} (${TYPE:-vpn}${TUN_IF:+ | ${TUN_IF}})"
            [[ -n "$CONFIG" ]] && tooltip+=$'\n'"Config: $(basename "$CONFIG")"
            [[ -n "$exit_ip" ]] && tooltip+=$'\n'"Exit IP: ${exit_ip}"
            tooltip+=$'\n'"App: ${app_id:-unknown}"$'\n'"${title}"
            cls="vpn-proxy"
        else
            text="$short_title"
            tooltip="${app_id:-host}"$'\n'"${title}"
            cls="host"
        fi
        out="$(jq -nc --arg text "$text" --arg tooltip "$tooltip" --arg class "$cls" \
            '{text: $text, tooltip: $tooltip, class: $class}')"
    fi

    if [[ "$out" != "$LAST_OUT" ]]; then
        LAST_OUT="$out"
        printf '%s\n' "$out"
    fi
}

ORIG_PPID="$PPID"
SUB_PID=""
cleanup() {
    exec 3<&- 2>/dev/null || true
    [[ -n "$SUB_PID" ]] && kill "$SUB_PID" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 0' TERM INT

emit_focused
[[ "${1:-}" == "--once" ]] && exit 0

exec 3< <(swaymsg -m -t subscribe '["window","workspace"]' 2>/dev/null)
SUB_PID=$!
while [[ -d "/proc/$ORIG_PPID" ]]; do
    rc=0
    IFS= read -r -t 3 _ <&3 || rc=$?
    if [[ "$rc" -ne 0 && "$rc" -le 128 ]]; then
        break
    fi
    emit_focused
done
