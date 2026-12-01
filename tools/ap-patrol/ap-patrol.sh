#!/bin/sh
# ap-patrol.sh — read-only AP patrol with a tmpfs buffer and 6-hour flush.
#
# Modes:
#   sample   run frequently (cron */5), append one TSV row per AP to tmpfs
#   flush    run every 6 hours, append the tmpfs buffer to eMMC daily files
#   run      sample + flush (manual / first run)
#
# eMMC layout:
#   /mnt/emmc/ap-patrol/data/ap-patrol-YYYYMMDD.tsv   (suffix = ymd)
#   /mnt/emmc/ap-patrol/logs/ap-patrol-YYYYMMDD.log
#   /mnt/emmc/ap-patrol/latest-data.tsv -> data/ap-patrol-YYYYMMDD.tsv
#   /mnt/emmc/ap-patrol/latest.log      -> logs/ap-patrol-YYYYMMDD.log
#   /mnt/emmc/ap-patrol/last-summary
#   /mnt/emmc/ap-patrol/failures.log
#
# tmpfs buffer:
#   /tmp/ap-patrol/buffer.tsv
#
# The sampler never writes to eMMC. The flusher appends the buffer to the
# daily TSV, then truncates it. A failed flush keeps the buffer for retry.

PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

BASE=/mnt/emmc/ap-patrol
TARGETS=/root/ap-patrol/targets.conf
[ -f /root/ap-patrol/config.env ] && . /root/ap-patrol/config.env
EMMC_UUID=${EMMC_UUID:-}
BUF_DIR=/tmp/ap-patrol
BUF=$BUF_DIR/buffer.tsv
LOCKFILE=/tmp/ap-patrol.lock
MODE=${1:-run}

TS=$(date '+%Y-%m-%dT%H:%M:%S%z')
HUMAN_TS=$(date '+%F %T %Z')
YMD=$(date +%Y%m%d)

write_header() {
    printf 'ts\tip\tlabel\thttp\tsec\tblocks\tstatus\tradios\tdetail\n'
}

mount_emmc() {
    [ -n "$EMMC_UUID" ] || {
        logger -t ap-patrol "EMMC_UUID not set (see config.env)" 2>/dev/null
        return 1
    }
    grep -qs ' /mnt/emmc ' /proc/mounts && return 0
    mkdir -p /mnt/emmc
    dev=$(blkid -U "$EMMC_UUID" 2>/dev/null)
    [ -n "$dev" ] && mount -t ext4 "$dev" /mnt/emmc 2>/dev/null
    grep -qs ' /mnt/emmc ' /proc/mounts
}

# One writer at a time. BusyBox flock has no -w; use -n for the frequent
# sampler (skip if a flush is running) and blocking flock for flush/run so a
# 00:00 sample cannot make the 6-hour flush slip to the next slot.
exec 9>"$LOCKFILE"
if command -v flock >/dev/null 2>&1; then
    case "$MODE" in
        sample)
            flock -n 9 || {
                logger -t ap-patrol "busy; skip sample" 2>/dev/null
                exit 0
            }
            ;;
        *)
            flock 9
            ;;
    esac
fi

TMP=$(mktemp -d /tmp/ap-patrol.XXXXXX 2>/dev/null) || TMP=/tmp/ap-patrol.$$
mkdir -p "$TMP"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT INT TERM

# Query one AP and print one TSV row.
query_ap() {
    ip=$1
    section=$2
    expect=$3
    require5=$4
    critical5=$5
    label=$6

    body="$TMP/body"
    err="$TMP/err"
    # Always clear the shared body file: if curl fails before writing, the
    # previous AP's body must not be parsed as this AP's data.
    : > "$body"
    meta=$(curl -sS --max-time 5 -o "$body" -w '%{http_code} %{time_total}' \
        "http://$ip/cgi-bin/luci/command/$section" 2>"$err")
    http=$(echo "$meta" | awk '{print $1}')
    sec=$(echo "$meta" | awk '{print $2}')
    [ -n "$http" ] || http=000
    [ -n "$sec" ] || sec=0
    [ "$http" = "200" ] || : > "$body"

    awk '
        function emit() {
            if (!inb) return;
            printf "%d|%s|%s|%s|%s\n", freq, noise, scope, bg, stas;
            inb=0;
        }
        /^[[:space:]]*frequency:/ {
            emit();
            inb=1; freq=0; noise=""; scope=""; bg=""; stas="";
            s=$0
            sub(/^.*frequency:[[:space:]]*/, "", s)
            sub(/^[[:space:]]+/, "", s)
            split(s, a, /[[:space:]]+/)
            freq=a[1]+0
            next
        }
        inb && /^[[:space:]]*noise:/ {
            s=$0
            sub(/^.*noise:[[:space:]]*/, "", s)
            sub(/^[[:space:]]+/, "", s)
            if (s ~ /^-?[0-9]+[[:space:]]*dBm/) {
                split(s, a, /[[:space:]]+/)
                noise=a[1]+0
            } else {
                noise="n/a"
            }
            next
        }
        inb && /^[[:space:]]*noise_scope:/ {
            s=$0
            sub(/^.*noise_scope:[[:space:]]*/, "", s)
            sub(/[[:space:]].*/, "", s)
            scope=s
            next
        }
        inb && /^[[:space:]]*noise_bg:/ {
            s=$0
            sub(/^.*noise_bg:[[:space:]]*/, "", s)
            sub(/^[[:space:]]+/, "", s)
            if (s ~ /^-?[0-9]+[[:space:]]*dBm/) {
                split(s, a, /[[:space:]]+/)
                bg=a[1]+0
            } else {
                bg="n/a"
            }
            next
        }
        inb && /^[[:space:]]*sta_count:/ {
            s=$0
            sub(/^.*sta_count:[[:space:]]*/, "", s)
            sub(/[[:space:]].*/, "", s)
            stas=s
            next
        }
        END { emit() }
    ' "$body" > "$TMP/radios" 2>/dev/null

    blocks=$(wc -l < "$TMP/radios" 2>/dev/null | tr -d ' ')
    [ -n "$blocks" ] || blocks=0
    bad=0
    warn=0
    seen5=0
    radios=""
    detail=""

    if [ "$http" != "200" ]; then
        bad=1
        detail="$detail http=$http"
        [ -s "$err" ] && detail="$detail $(tr '\n' ' ' < "$err" | cut -c1-120)"
    fi
    if [ "$blocks" -eq 0 ]; then
        bad=1
        detail="$detail no-blocks"
    fi
    if [ "$blocks" -lt "$expect" ]; then
        bad=1
        detail="$detail blocks=$blocks<expected=$expect"
    elif [ "$blocks" -gt "$expect" ]; then
        warn=1
        detail="$detail blocks=$blocks>expected=$expect"
    fi
    awk -v s="$sec" 'BEGIN { exit (s+0 > 3.0 ? 1 : 0) }' || {
        warn=1
        detail="$detail slow=${sec}s"
    }

    while IFS='|' read -r freq noise scope bg stas; do
        [ -n "$freq" ] || continue
        if [ "$freq" -ge 2400 ] && [ "$freq" -le 2500 ]; then
            band=2.4G
        elif [ "$freq" -ge 4900 ] && [ "$freq" -lt 5925 ]; then
            band=5G
            seen5=1
        elif [ "$freq" -ge 5925 ] && [ "$freq" -le 7125 ]; then
            band=6G
        else
            band="?${freq}"
            bad=1
            detail="$detail bad-freq=$freq"
        fi

        case "$scope" in
            client|bg|none) ;;
            *) bad=1; detail="$detail bad-scope=${scope:-missing}@$band" ;;
        esac

        case "$stas" in
            ''|*[!0-9]*) bad=1; detail="$detail bad-sta=${stas:-missing}@$band" ;;
            *) [ "$stas" -le 4096 ] || { bad=1; detail="$detail bad-sta=$stas@$band"; } ;;
        esac

        if [ "$noise" = "n/a" ]; then
            if [ "$critical5" = "1" ] && [ "$band" = "5G" ]; then
                bad=1
                detail="$detail 5G-noise-n/a"
            else
                warn=1
                detail="$detail noise-n/a@$band"
            fi
        else
            case "$noise" in
                ''|*[!0-9-]*) bad=1; detail="$detail bad-noise=$noise@$band" ;;
                *) if [ "$noise" -gt -45 ] || [ "$noise" -lt -125 ]; then
                       bad=1
                       detail="$detail noise-range=$noise@$band"
                   fi ;;
            esac
        fi

        if [ "$bg" = "n/a" ]; then
            [ "$noise" = "n/a" ] || { warn=1; detail="$detail bg-n/a@$band"; }
        else
            case "$bg" in
                ''|*[!0-9-]*) bad=1; detail="$detail bad-bg=$bg@$band" ;;
                *) if [ "$bg" -gt -45 ] || [ "$bg" -lt -125 ]; then
                       bad=1
                       detail="$detail bg-range=$bg@$band"
                   fi ;;
            esac
        fi

        radios="$radios ${band}=${freq}/${noise}/${stas}"
    done < "$TMP/radios"

    if [ "$require5" = "1" ] && [ "$seen5" -eq 0 ]; then
        bad=1
        detail="$detail missing-5G"
    fi

    if [ "$bad" -eq 1 ]; then
        status=FAIL
    elif [ "$warn" -eq 1 ]; then
        status=WARN
    else
        status=OK
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$TS" "$ip" "$label" "$http" "$sec" "$blocks" "$status" "$radios" "$detail"
}

do_sample() {
    mkdir -p "$BUF_DIR"
    [ -f "$BUF" ] || write_header > "$BUF"

    while IFS='|' read -r ip section expect require5 critical5 label; do
        case "$ip" in ''|'#'*) continue ;; esac
        case "$expect" in ''|*[!0-9]*) expect=1 ;; esac
        [ -n "$label" ] || label="$ip"
        query_ap "$ip" "$section" "$expect" "$require5" "$critical5" "$label" >> "$BUF"
    done < "$TARGETS"

    # Keep tmpfs bounded if eMMC has been unavailable for a long time.
    size=$(wc -c < "$BUF" 2>/dev/null | tr -d ' ')
    if [ -n "$size" ] && [ "$size" -gt 52428800 ]; then
        { write_header; tail -n 100000 "$BUF"; } > "$BUF.cap"
        mv "$BUF.cap" "$BUF"
        logger -t ap-patrol "buffer capped at 50MB" 2>/dev/null
    fi
}

do_flush() {
    if ! mount_emmc; then
        logger -t ap-patrol "flush skipped: eMMC not mounted" 2>/dev/null
        return 1
    fi
    mkdir -p "$BASE/data" "$BASE/logs"
    [ -s "$BUF" ] || write_header > "$BUF"

    rows=$(awk -F'\t' 'NR>1 {n++} END {print n+0}' "$BUF")
    if [ "$rows" -eq 0 ]; then
        logger -t ap-patrol "flush: no rows" 2>/dev/null
        return 0
    fi

    # Append rows to per-day files: ap-patrol-YYYYMMDD.tsv
    awk -F'\t' 'NR>1 {d=substr($1,1,10); gsub(/-/,"",d); print d}' "$BUF" \
        | sort -u > "$TMP/dates"
    files=""
    while IFS= read -r d; do
        [ -n "$d" ] || continue
        out="$BASE/data/ap-patrol-$d.tsv"
        awk -F'\t' -v d="$d" '
            NR>1 {
                x=substr($1,1,10); gsub(/-/,"",x);
                if (x == d) print
            }
        ' "$BUF" > "$TMP/rows-$d"
        [ -s "$out" ] || write_header > "$out"
        cat "$TMP/rows-$d" >> "$out"
        files="$files $(basename "$out")"
    done < "$TMP/dates"

    read -r rows ok warn fail <<EOF
$(awk -F'\t' 'NR>1 {n++; c[$7]++} END {printf "%d %d %d %d", n, c["OK"], c["WARN"], c["FAIL"]}' "$BUF")
EOF
    [ -n "$ok" ] || ok=0
    [ -n "$warn" ] || warn=0
    [ -n "$fail" ] || fail=0

    log="$BASE/logs/ap-patrol-$YMD.log"
    {
        echo "===== flush $HUMAN_TS ====="
        echo "buffer rows=$rows OK=$ok WARN=$warn FAIL=$fail"
        echo "data files:$files"
        echo "--- per AP"
        awk -F'\t' '
            NR>1 {
                k=$2" "$3; n[k]++;
                if ($7=="FAIL") f[k]++;
                if ($7=="WARN") w[k]++;
                last[k]=$1;
            }
            END {
                for (k in n)
                    printf "  %-32s samples=%d warn=%d fail=%d last=%s\n",
                        k, n[k], w[k], f[k], last[k]
            }
        ' "$BUF" | sort
        echo "--- non-OK rows"
        awk -F'\t' 'NR>1 && $7!="OK" {print "  " $7 " " $2 " " $3 " " $1 " " $9}' "$BUF" | head -100
    } >> "$log"

    awk -F'\t' 'NR>1 && $7=="FAIL" {
        printf "%s\t%s\t%s\t%s\n", $1, $2, $3, $9
    }' "$BUF" >> "$BASE/failures.log"

    printf '%s rows=%s OK=%s WARN=%s FAIL=%s data=%s\n' \
        "$TS" "$rows" "$ok" "$warn" "$fail" "$(echo "$files" | awk '{print $NF}')" \
        > "$BASE/last-summary"

    # Point latest symlinks at the newest files.
    last_data=$(ls -1 "$BASE/data"/ap-patrol-*.tsv 2>/dev/null | tail -n 1)
    [ -n "$last_data" ] && ln -sfn "$last_data" "$BASE/latest-data.tsv"
    ln -sfn "$log" "$BASE/latest.log"

    # Successful flush: truncate the tmpfs buffer.
    write_header > "$BUF"

    find "$BASE/data" -type f -name 'ap-patrol-*.tsv' -mtime +365 -delete 2>/dev/null
    find "$BASE/logs" -type f -name 'ap-patrol-*.log' -mtime +365 -delete 2>/dev/null
    if [ -f "$BASE/failures.log" ] && [ "$(wc -c < "$BASE/failures.log")" -gt 10485760 ]; then
        tail -n 5000 "$BASE/failures.log" > "$BASE/failures.log.tmp"
        mv "$BASE/failures.log.tmp" "$BASE/failures.log"
    fi
    sync 2>/dev/null
}

case "$MODE" in
    sample) do_sample ;;
    flush)  do_flush || exit 1 ;;
    run)    do_sample; do_flush || exit 1 ;;
    *)      echo "usage: $0 [sample|flush|run]" >&2; exit 2 ;;
esac

exit 0
