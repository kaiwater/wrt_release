#!/bin/sh
# p3-selfheal - auto power-cycle AP8220-P3 via the chuangmi plug on this AP.
#
# Stage only. To enable (after the plug token works):
#   echo '* * * * * /usr/bin/p3-selfheal check' >> /etc/crontabs/root
#   /etc/init.d/cron restart
#
# Manual:  /usr/bin/p3-selfheal run   (off, wait, on)
set -u

PLUG=/usr/bin/miio-plug
CONF=/etc/miio-plug.conf
STATE=/tmp/p3-selfheal.state

# Local-only values (target IP) live here, not in the repository.
[ -f /etc/p3-selfheal.conf ] && . /etc/p3-selfheal.conf
TARGET=${TARGET:-}
[ -n "$TARGET" ] || { echo "p3-selfheal: TARGET not set (see /etc/p3-selfheal.conf)" >&2; exit 2; }

alive() {
    # P3 filters ICMP; BusyBox nc to :22 is unreliable from this AP.
    # LuCI on :80 answers in ~2ms when the box is alive.
    curl -s -o /dev/null --max-time 3 --connect-timeout 2 "http://$TARGET/"
}

# probe: read-only; never touches the relay, never takes the cycle lock.
if [ "${1:-check}" = "probe" ]; then
    if alive; then logger -t p3-selfheal "probe: up"; else logger -t p3-selfheal "probe: down"; fi
    exit 0
fi

# Single-instance lock: cron can fire again while a cycle (off 45s + on retries) runs.
if ! command -v flock >/dev/null 2>&1; then
    logger -t p3-selfheal "CRITICAL: flock missing; refusing to cycle"
    exit 1
fi
exec 9>/tmp/p3-selfheal.lock
flock -n 9 || exit 0

FAILS=${FAILS:-3}           # consecutive missed checks before acting
COOLDOWN=${COOLDOWN:-1800}  # min seconds between cycles (30 min)
OFF_SEC=${OFF_SEC:-45}      # power-off duration; DDR training needs time
MAX_RUNS=${MAX_RUNS:-3}     # max cycles per window
WINDOW=${WINDOW:-3600}      # window seconds for MAX_RUNS

log() { logger -t p3-selfheal "$*"; }

load() {
    fails=0; last=0; runs=0; window_start=0
    # shellcheck disable=SC1090
    [ -f "$STATE" ] && . "$STATE" 2>/dev/null || true
}

save() {
    printf 'fails=%s\nlast=%s\nruns=%s\nwindow_start=%s\n' \
        "$fails" "$last" "$runs" "$window_start" > "$STATE"
}

case "${1:-check}" in
check)
    load
    now=$(date +%s)

    if alive; then
        [ "$fails" -ne 0 ] && log "target reachable, reset fails=$fails"
        fails=0; save; exit 0
    fi

    fails=$((fails + 1))
    log "target unreachable ($fails/$FAILS)"
    if [ "$fails" -lt "$FAILS" ]; then save; exit 0; fi

    if [ $((now - last)) -lt "$COOLDOWN" ]; then
        log "cooldown active ($((now - last))s < ${COOLDOWN}s), skip"
        fails=0; save; exit 0
    fi

    if [ "$window_start" -eq 0 ] || [ $((now - window_start)) -ge "$WINDOW" ]; then
        window_start=$now; runs=0
    fi
    if [ "$runs" -ge "$MAX_RUNS" ]; then
        log "max runs ($MAX_RUNS) reached in window, skip"
        fails=0; save; exit 0
    fi

    log "power-cycling plug (off ${OFF_SEC}s)"
    if ! "$PLUG" -c "$CONF" off; then log "plug off failed"; fi
    sleep "$OFF_SEC"
    on_ok=0
    for i in 1 2 3; do
        if "$PLUG" -c "$CONF" on; then on_ok=1; break; fi
        log "plug on failed (attempt $i/3)"
        sleep 10
    done
    [ "$on_ok" -eq 1 ] || log "CRITICAL: plug on failed, P3 may stay off"

    last=$now
    runs=$((runs + 1))
    fails=0
    save
    ;;
run)
    log "manual cycle"
    if "$PLUG" -c "$CONF" off; then
        sleep "$OFF_SEC"
        on_ok=0
        for i in 1 2 3; do
            if "$PLUG" -c "$CONF" on; then on_ok=1; break; fi
            log "plug on failed (attempt $i/3)"
            sleep 10
        done
        [ "$on_ok" -eq 1 ] || { log "CRITICAL: plug on failed"; exit 1; }
    else
        log "plug off failed"
        exit 1
    fi
    ;;
*)
    echo "usage: $0 check|run" >&2
    exit 2
    ;;
esac
