#!/bin/sh
# p3-selfheal - auto power-cycle AP8220-P3 via the chuangmi plug on this AP.
#
#   probe : read-only liveness check (no relay access, no lock)
#   check : cron entry; probes and cycles after FAILS minutes
#   run   : manual cycle (respects maintenance / pending_on)
#   pause : acquire the lock (wait), ensure relay on, persist maintenance flag
#   resume: clear the maintenance flag
#
# Safety guarantees:
#   - pending_on is persisted in /etc BEFORE any off, and cleared only after get=on.
#   - check/run recover pending_on first and never send a new off while it is set.
#   - pause returns 0 only after it owns the lock, the relay is on, and the flag readback works.
set -u

PLUG=${PLUG:-/usr/bin/miio-plug}
CONF=${CONF:-/etc/miio-plug.conf}
PSTATE=${PSTATE:-/etc/p3-selfheal.state}
FTMP=${FTMP:-/tmp/p3-selfheal.fails}
MAINT=${MAINT:-/etc/p3-selfheal.maintenance}
LOCK=${LOCK:-/tmp/p3-selfheal.lock}

# Local-only values (target IP) live here, not in the repository.
[ -f /etc/p3-selfheal.conf ] && . /etc/p3-selfheal.conf
TARGET=${TARGET:-}
[ -n "$TARGET" ] || { echo "p3-selfheal: TARGET not set (see /etc/p3-selfheal.conf)" >&2; exit 2; }

log() { logger -t p3-selfheal "$*"; }

alive() {
    # P3 filters ICMP; BusyBox nc to :22 is unreliable from this AP.
    curl -s -o /dev/null --max-time 3 --connect-timeout 2 "http://$TARGET/"
}

# ---- persistent state: whitelist parse, atomic write (same filesystem) ----
load_pstate() {
    pending_on=0; last=0; runs=0; window_start=0; attempt=0
    [ -f "$PSTATE" ] || return 0
    while IFS='=' read -r k v; do
        case "$k" in
            pending_on) pending_on=$v ;;
            last) last=$v ;;
            runs) runs=$v ;;
            window_start) window_start=$v ;;
            attempt) attempt=$v ;;
        esac
    done < "$PSTATE"
}

save_pstate() {
    _tmp="$PSTATE.tmp"
    printf 'pending_on=%s\nlast=%s\nruns=%s\nwindow_start=%s\nattempt=%s\n' \
        "$pending_on" "$last" "$runs" "$window_start" "$attempt" > "$_tmp" || return 1
    sync
    mv "$_tmp" "$PSTATE" || return 1
    return 0
}

load_fails() {
    fails=0
    [ -f "$FTMP" ] || return 0
    IFS='=' read -r k v < "$FTMP" 2>/dev/null || true
    [ "${k:-}" = "fails" ] && fails=${v:-0}
}

save_fails() { printf 'fails=%s\n' "$fails" > "$FTMP" 2>/dev/null || true; }

# ---- relay helpers ----
plug_get() {
    out=$("$PLUG" -c "$CONF" get 2>/dev/null) || return 2
    printf '%s\n' "$out"
    case "$out" in
        *'"result":["on"]'*) return 0 ;;
        *'"result":["off"]'*) return 1 ;;
        *) return 2 ;;
    esac
}

plug_on_verify() {
    i=0
    while [ "$i" -lt 3 ]; do
        i=$((i + 1))
        "$PLUG" -c "$CONF" on >/dev/null 2>&1 || true
        sleep 2
        if plug_get >/dev/null 2>&1; then
            log "ACTION=on result=ok tries=$i"
            return 0
        fi
        log "ACTION=on result=fail try=$i/3"
        sleep 8
    done
    return 1
}

plug_off_verify() {
    i=0
    while [ "$i" -lt 3 ]; do
        i=$((i + 1))
        "$PLUG" -c "$CONF" off >/dev/null 2>&1 || true
        sleep 3
        plug_get >/dev/null 2>&1
        rc=$?
        if [ "$rc" -eq 1 ]; then
            log "ACTION=off result=off tries=$i"
            return 0
        fi
        log "ACTION=off result=not_off try=$i/3"
        sleep 2
    done
    log "ACTION=off result=unconfirmed continuing_to_on"
    return 1
}

off_seconds() {
    s=$((OFF_SEC + OFF_STEP * attempt))
    [ "$s" -gt "$OFF_MAX" ] && s=$OFF_MAX
    echo "$s"
}

# ---- lock helpers (BusyBox flock: no -w, use a bounded -n loop) ----
lock_nowait() { exec 9>"$LOCK" 2>/dev/null || return 1; flock -n 9; }

lock_wait() {
    exec 9>"$LOCK" 2>/dev/null || return 1
    i=0
    while [ "$i" -lt 120 ]; do
        flock -n 9 && return 0
        i=$((i + 1)); sleep 1
    done
    return 1
}

FAILS=${FAILS:-5}
COOLDOWN=${COOLDOWN:-1800}
OFF_SEC=${OFF_SEC:-45}
OFF_STEP=${OFF_STEP:-5}
OFF_MAX=${OFF_MAX:-90}
MAX_RUNS=${MAX_RUNS:-3}
WINDOW=${WINDOW:-3600}

# probe: read-only; never locks or touches the relay
if [ "${1:-check}" = "probe" ]; then
    if alive; then log "ACTION=probe status=up"; else log "ACTION=probe status=down"; fi
    exit 0
fi

case "${1:-check}" in
check)
    lock_nowait || exit 0
    load_pstate
    load_fails
    now=$(date +%s)

    # Any outstanding off must be completed before anything else. Never off here.
    if [ "$pending_on" = "1" ]; then
        log "ACTION=pending_on recovery_start"
        if plug_on_verify; then
            pending_on=0; attempt=0; save_pstate
            log "ACTION=recovered source=pending_on"
            exit 0
        fi
        log "ACTION=critical reason=pending_on_on_failed"
        exit 1
    fi

    if alive; then
        if [ "$fails" -ne 0 ] || [ "$attempt" -ne 0 ]; then
            log "ACTION=recovered attempt=$attempt fails=$fails"
            fails=0; attempt=0
            save_fails; save_pstate
        fi
        exit 0
    fi

    if [ -e "$MAINT" ] || ps w 2>/dev/null | grep -qE "[s]ysupgrade|[u]biformat"; then
        log "ACTION=skip reason=maintenance"
        fails=0; save_fails
        exit 0
    fi

    fails=$((fails + 1))
    save_fails
    log "ACTION=offline fails=$fails/$FAILS"
    [ "$fails" -lt "$FAILS" ] && exit 0

    if [ $((now - last)) -lt "$COOLDOWN" ]; then
        log "ACTION=skip reason=cooldown elapsed=$((now - last))s"
        fails=0; save_fails
        exit 0
    fi

    if [ "$window_start" -eq 0 ] || [ $((now - window_start)) -ge "$WINDOW" ]; then
        window_start=$now; runs=0
    fi
    if [ "$runs" -ge "$MAX_RUNS" ]; then
        log "ACTION=skip reason=max_runs runs=$runs"
        fails=0; save_fails
        exit 0
    fi

    off_this=$(off_seconds)
    pending_on=1
    if ! save_pstate; then
        pending_on=0
        log "ACTION=critical reason=pending_on_persist_failed abort_off"
        exit 1
    fi
    log "ACTION=power_cycle mode=auto attempt=$((attempt + 1)) off=${off_this}s fails=$fails"

    plug_off_verify || true
    sleep "$off_this"
    if ! plug_on_verify; then
        log "ACTION=critical reason=on_failed P3_may_stay_off"
        exit 1
    fi
    pending_on=0
    last=$now; runs=$((runs + 1)); fails=0; attempt=$((attempt + 1))
    save_fails; save_pstate
    ;;
run)
    lock_wait || { log "ACTION=error reason=lock_timeout mode=run"; exit 1; }
    load_pstate
    if [ -e "$MAINT" ]; then
        log "ACTION=skip reason=maintenance mode=run"
        exit 1
    fi
    if [ "$pending_on" = "1" ]; then
        log "ACTION=pending_on recovery_start mode=run"
        if plug_on_verify; then
            pending_on=0; attempt=0; save_pstate
            log "ACTION=recovered source=pending_on"
            exit 0
        fi
        log "ACTION=critical reason=pending_on_on_failed"
        exit 1
    fi

    off_this=$(off_seconds)
    pending_on=1
    if ! save_pstate; then
        pending_on=0
        log "ACTION=critical reason=pending_on_persist_failed abort_off"
        exit 1
    fi
    log "ACTION=power_cycle mode=manual attempt=$((attempt + 1)) off=${off_this}s"

    plug_off_verify || true
    sleep "$off_this"
    if ! plug_on_verify; then
        log "ACTION=critical reason=on_failed"
        exit 1
    fi
    pending_on=0; attempt=$((attempt + 1))
    save_pstate
    ;;
pause)
    lock_wait || { log "ACTION=error reason=lock_timeout mode=pause"; exit 1; }
    if ! plug_get >/dev/null 2>&1; then
        log "ACTION=maintenance relay_not_on; turning_on"
        plug_on_verify || { log "ACTION=critical reason=pause_on_failed"; exit 1; }
    fi
    : > "$MAINT" || { log "ACTION=critical reason=maintenance_write_failed"; exit 1; }
    sync
    [ -f "$MAINT" ] || { log "ACTION=critical reason=maintenance_readback_failed"; exit 1; }
    log "ACTION=maintenance mode=on result=ok"
    exit 0
    ;;
resume)
    lock_wait || { log "ACTION=error reason=lock_timeout mode=resume"; exit 1; }
    rm -f "$MAINT"
    log "ACTION=maintenance mode=off result=ok"
    exit 0
    ;;
*)
    echo "usage: $0 probe|check|run|pause|resume" >&2
    exit 2
    ;;
esac
