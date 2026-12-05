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

LAST_OUT=""
emit_focused() {
    local info title app_id pid cname="" short_title text tooltip cls out

    info="$(swaymsg -t get_tree 2>/dev/null | jq -r '
        [.. | objects | select(.focused? == true and .type? != "workspace" and .type? != "output")] | .[0] // empty
        | [(.name // ""), (.app_id // .window_properties?.class // ""), ((.pid // 0) | tostring)] | @tsv
    ' 2>/dev/null || true)"

    if [[ -z "$info" ]]; then
        out='{"text":""}'
    else
        IFS=$'\t' read -r title app_id pid <<<"$info"
        cname="$(detect_container_for_pid "$pid" || true)"

        if [[ ${#title} -gt 55 ]]; then
            short_title="${title:0:52}..."
        else
            short_title="$title"
        fi

        if [[ -n "$cname" ]]; then
            text="${short_title} — container: ${cname}"
            tooltip="Container: ${cname}"$'\n'"App: ${app_id:-unknown}"$'\n'"${title}"
            cls="container"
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
