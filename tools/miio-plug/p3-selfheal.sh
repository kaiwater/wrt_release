#!/bin/sh
# p3-selfheal - auto power-cycle AP8220-P3 via the chuangmi plug on this AP.
#
#   probe : read-only liveness check (no relay access)
#   check : cron entry; probes, and after FAILS minutes cycles the plug
#   run   : manual single cycle
#
# Actions go through logger -t p3-selfheal -> local syslog -> Graylog
# (remote syslog is configured via /etc/config/system log_ip).
set -u

PLUG=/usr/bin/miio-plug
CONF=/etc/miio-plug.conf
STATE=/tmp/p3-selfheal.state
MAINT=/tmp/p3-selfheal.maintenance

# Local-only values (target IP) live here, not in the repository.
[ -f /etc/p3-selfheal.conf ] && . /etc/p3-selfheal.conf
TARGET=${TARGET:-}
[ -n "$TARGET" ] || { echo "p3-selfheal: TARGET not set (see /etc/p3-selfheal.conf)" >&2; exit 2; }

log() { logger -t p3-selfheal "$*"; }

alive() {
    # P3 filters ICMP; BusyBox nc to :22 is unreliable from this AP.
    # LuCI on :80 answers in ~2ms when the box is alive.
    curl -s -o /dev/null --max-time 3 --connect-timeout 2 "http://$TARGET/"
}

# probe: read-only; never touches the relay, never takes the cycle lock.
if [ "${1:-check}" = "probe" ]; then
    if alive; then log "ACTION=probe status=up"; else log "ACTION=probe status=down"; fi
    exit 0
fi

# Single-instance lock: cron can fire again while a cycle (off + on retries) runs.
if ! command -v flock >/dev/null 2>&1; then
    log "ACTION=critical reason=flock_missing"
    exit 1
fi
exec 9>/tmp/p3-selfheal.lock
flock -n 9 || exit 0

FAILS=${FAILS:-5}           # consecutive missed checks before acting (1/min => ~5 min)
COOLDOWN=${COOLDOWN:-1800}  # min seconds between cycles (30 min)
OFF_SEC=${OFF_SEC:-45}      # base power-off duration
OFF_STEP=${OFF_STEP:-5}     # add per consecutive cycle in the same outage
OFF_MAX=${OFF_MAX:-90}      # cap
MAX_RUNS=${MAX_RUNS:-3}     # max cycles per window
WINDOW=${WINDOW:-3600}      # window seconds for MAX_RUNS

load() {
    fails=0; last=0; runs=0; window_start=0; attempt=0
    [ -f "$STATE" ] && . "$STATE" 2>/dev/null || true
}

save() {
    printf 'fails=%s\nlast=%s\nruns=%s\nwindow_start=%s\nattempt=%s\n' \
        "$fails" "$last" "$runs" "$window_start" "$attempt" > "$STATE"
}

case "${1:-check}" in
check)
    load
    now=$(date +%s)

    if alive; then
        if [ "$fails" -ne 0 ] || [ "$attempt" -ne 0 ]; then
            log "ACTION=recovered attempt=$attempt fails=$fails"
        fi
        fails=0; attempt=0; save; exit 0
    fi

    # Do not cut power during sysupgrade/flash or an explicit maintenance pause.
    if [ -e "$MAINT" ] || ps w 2>/dev/null | grep -qE "[s]ysupgrade|[u]biformat"; then
        log "ACTION=skip reason=maintenance"
        fails=0; save; exit 0
    fi

    fails=$((fails + 1))
    log "ACTION=offline fails=$fails/$FAILS"
    if [ "$fails" -lt "$FAILS" ]; then save; exit 0; fi

    if [ $((now - last)) -lt "$COOLDOWN" ]; then
        log "ACTION=skip reason=cooldown elapsed=$((now - last))s"
        fails=0; save; exit 0
    fi

    if [ "$window_start" -eq 0 ] || [ $((now - window_start)) -ge "$WINDOW" ]; then
        window_start=$now; runs=0
    fi
    if [ "$runs" -ge "$MAX_RUNS" ]; then
        log "ACTION=skip reason=max_runs runs=$runs"
        fails=0; save; exit 0
    fi

    off_this=$((OFF_SEC + OFF_STEP * attempt))
    [ "$off_this" -gt "$OFF_MAX" ] && off_this=$OFF_MAX
    log "ACTION=power_cycle mode=auto attempt=$((attempt + 1)) off=${off_this}s fails=$fails"

    if "$PLUG" -c "$CONF" off; then log "ACTION=off result=ok"; else log "ACTION=off result=fail"; fi
    sleep "$off_this"

    on_ok=0
    for i in 1 2 3; do
        if "$PLUG" -c "$CONF" on; then on_ok=1; log "ACTION=on result=ok tries=$i"; break; fi
        log "ACTION=on result=fail try=$i/3"
        sleep 10
    done
    [ "$on_ok" -eq 1 ] || log "ACTION=critical reason=on_failed P3_may_stay_off"

    last=$now
    runs=$((runs + 1))
    fails=0
    attempt=$((attempt + 1))
    save
    ;;
run)
    load
    off_this=$((OFF_SEC + OFF_STEP * attempt))
    [ "$off_this" -gt "$OFF_MAX" ] && off_this=$OFF_MAX
    log "ACTION=power_cycle mode=manual attempt=$((attempt + 1)) off=${off_this}s"

    if "$PLUG" -c "$CONF" off; then
        log "ACTION=off result=ok"
        sleep "$off_this"
        on_ok=0
        for i in 1 2 3; do
            if "$PLUG" -c "$CONF" on; then on_ok=1; log "ACTION=on result=ok tries=$i"; break; fi
            log "ACTION=on result=fail try=$i/3"
            sleep 10
        done
        attempt=$((attempt + 1)); save
        [ "$on_ok" -eq 1 ] || { log "ACTION=critical reason=on_failed"; exit 1; }
    else
        log "ACTION=off result=fail"
        exit 1
    fi
    ;;
pause)
    touch "$MAINT"
    log "ACTION=maintenance mode=on"
    ;;
resume)
    rm -f "$MAINT"
    log "ACTION=maintenance mode=off"
    ;;
*)
    echo "usage: $0 probe|check|run|pause|resume" >&2
    exit 2
    ;;
esac
