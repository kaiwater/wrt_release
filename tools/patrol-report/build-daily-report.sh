#!/bin/sh
# build-daily-report.sh — build one Markdown daily report from AP-local data.
#
# Runs on AX6600-P1 (.150), reads:
#   /mnt/emmc/ap-patrol/data/ap-patrol-YYYYMMDD.tsv
#   /mnt/emmc/sta-patrol/data/YYYY-MM-DD.tsv
#   /mnt/emmc/sta-patrol/lease-audit/summary-YYYY-MM-DD.tsv
# Writes:
#   /mnt/emmc/patrol-reports/patrol-report-YYYYMMDD.md
#   /mnt/emmc/patrol-reports/latest.md -> newest report
#
# Usage: build-daily-report.sh [YYYY-MM-DD|YYYYMMDD]
# Default: yesterday (local time).

PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

BASE=/mnt/emmc
OUT_DIR=$BASE/patrol-reports
AP_DIR=$BASE/ap-patrol/data
STA_DIR=$BASE/sta-patrol/data
LEASE_DIR=$BASE/sta-patrol/lease-audit

[ -f /root/ap-patrol/config.env ] && . /root/ap-patrol/config.env
EMMC_UUID=${EMMC_UUID:-}

if ! grep -qs ' /mnt/emmc ' /proc/mounts; then
    mkdir -p /mnt/emmc
    dev=$(blkid -U "$EMMC_UUID" 2>/dev/null)
    [ -n "$dev" ] && mount -t ext4 "$dev" /mnt/emmc 2>/dev/null
fi
if ! grep -qs ' /mnt/emmc ' /proc/mounts; then
    echo "eMMC not mounted" >&2
    exit 1
fi

ARG=${1:-}
if [ -n "$ARG" ]; then
    case "$ARG" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9])
            DATE=$(printf '%s' "$ARG" | sed 's/^\(....\)\(..\)\(..\)$/\1-\2-\3/')
            ;;
        *)
            DATE="$ARG"
            ;;
    esac
else
    DATE=$(date -d "@$(( $(date +%s) - 86400 ))" '+%F')
fi
DATE=$(date -d "$DATE" '+%F' 2>/dev/null) || {
    echo "invalid date: $ARG" >&2
    exit 2
}
YMD=$(date -d "$DATE" '+%Y%m%d')
AP_FILE=$AP_DIR/ap-patrol-$YMD.tsv
STA_FILE=$STA_DIR/$DATE.tsv
LEASE_FILE=$LEASE_DIR/summary-$DATE.tsv
OUT=$OUT_DIR/patrol-report-$YMD.md
TMP=$OUT.tmp

mkdir -p "$OUT_DIR"

# --- ap-patrol ----------------------------------------------------------
AP_SUM="missing"
AP_TABLE=""
AP_FAILS=""
if [ -f "$AP_FILE" ]; then
    AP_SUM=$(awk -F'\t' '
        NR>1 { n++; c[$7]++ }
        END { printf "总样本 %d，OK %d，WARN %d，FAIL %d", n, c["OK"], c["WARN"], c["FAIL"] }
    ' "$AP_FILE")
    AP_TABLE=$(awk -F'\t' '
        NR>1 {
            key=$3 "\t" $2
            n[key]++; st[key]=$7
            if ($7=="OK") ok[key]++
            else if ($7=="WARN") warn[key]++
            else fail[key]++
            if ($8 !~ /(^| )5G=/) miss5[key]++
            split($8, p, " ")
            for (i in p) {
                t=p[i]
                if (t ~ /^2\.4G=/) {
                    split(t,a,"="); split(a[2],b,"/"); v=b[2]+0
                    if (b[2] ~ /^-?[0-9]+$/) {
                        if (!(key in min24) || v<min24[key]) min24[key]=v
                        if (!(key in max24) || v>max24[key]) max24[key]=v
                    }
                } else if (t ~ /^5G=/) {
                    split(t,a,"="); split(a[2],b,"/"); v=b[2]+0
                    if (b[2] ~ /^-?[0-9]+$/) {
                        if (!(key in min5) || v<min5[key]) min5[key]=v
                        if (!(key in max5) || v>max5[key]) max5[key]=v
                    }
                }
            }
        }
        END {
            for (k in n) {
                split(k,z,"\t")
                a=(k in min24)?min24[k]".."max24[k]:"-"
                b=(k in min5)?min5[k]".."max5[k]:"-"
                printf "%s\t%s\t%d\t%d\t%d\t%d\t%d\t%s\t%s\n", z[1],z[2],n[k],ok[k]+0,warn[k]+0,fail[k]+0,miss5[k]+0,a,b
            }
        }
    ' "$AP_FILE" | sort)
    AP_FAILS=$(awk -F'\t' '
        NR>1 && $7!="OK" {
            printf "- %s %s: %s\n", $1, $3, ($9!=""?$9:"")
        }
    ' "$AP_FILE" | head -20)
fi

# --- sta-patrol --------------------------------------------------------
STA_SUM="missing"
STA_TABLE=""
STA_DOWN=""
if [ -f "$STA_FILE" ]; then
    STA_SUM=$(awk -F'\t' '
        NR>1 { n++; if ($19!="ok") d++ }
        END { printf "总样本 %d，unreachable %d", n, d }
    ' "$STA_FILE")
    STA_TABLE=$(awk -F'\t' '
        NR>1 {
            h=$2; n[h]++
            if ($19!="ok") {
                down[h]++
            } else {
                if (!(h in fmin) || $6<fmin[h]) fmin[h]=$6
                if (!(h in kmin) || $7<kmin[h]) kmin[h]=$7
                if (!(h in imax) || $13>imax[h]) imax[h]=$13
                rc[h]=$8; iot[h]=$13; lea[h]=$14; seen[h]=$15; kick[h]=$16
                if ($17==0) dnsfail[h]++
                sysmiss[h]=$18
            }
            status[h]=$19
        }
        END {
            for (h in n) {
                f=(h in fmin)?fmin[h]:"-"
                k=(h in kmin)?kmin[h]:"-"
                printf "%s\t%d\t%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n",
                    h,n[h],down[h]+0,f,k,rc[h],imax[h],lea[h],seen[h],kick[h],sysmiss[h],status[h]
            }
        }
    ' "$STA_FILE" | sort)
    STA_DOWN=$(awk -F'\t' '
        NR>1 && $19!="ok" { printf "- %s %s: status=%s\n", $1,$2,$19 }
    ' "$STA_FILE" | head -10)
fi

# --- lease-audit -------------------------------------------------------
LEASE_SUM="missing"
LEASE_BAD=""
if [ -f "$LEASE_FILE" ]; then
    LEASE_SUM=$(awk -F'\t' '
        NR>1 { n++; if ($13!="ok") d++ }
        END { printf "总样本 %d，非 ok %d", n, d }
    ' "$LEASE_FILE")
    LEASE_BAD=$(awk -F'\t' '
        NR>1 && $13!="ok" { printf "- %s %s: status=%s\n", $1,$3,$13 }
    ' "$LEASE_FILE" | head -10)
fi

# --- render ------------------------------------------------------------
{
    echo "# 巡检日报 $DATE（AX6600-P1 / .150）"
    echo
    echo "- 生成时间：$(date '+%F %T %Z')"
    echo "- 数据日期：$DATE"
    echo "- eMMC：$(df -h /mnt/emmc | awk 'NR==2{print $3" used / "$2" total / "$4" available"}')"
    echo "- 数据文件：ap \`$(basename "$AP_FILE")\`；sta \`$(basename "$STA_FILE")\`"
    echo
    echo "## 一、ap-patrol（5 分钟）"
    echo
    echo "$AP_SUM"
    echo
    if [ -n "$AP_TABLE" ]; then
        echo "| AP | 样本 | OK | WARN | FAIL | 5G缺 | 2.4G noise | 5G noise |"
        echo "|---|---:|---:|---:|---:|---:|---|---|"
        echo "$AP_TABLE" | awk -F'\t' '{printf "| %s | %s | %s | %s | %s | %s | %s | %s |\n",$1,$3,$4,$5,$6,$7,$8,$9}'
    else
        echo "无数据。"
    fi
    echo
    echo "异常样本（最多 20 条）："
    if [ -n "$AP_FAILS" ]; then echo "$AP_FAILS"; else echo "- 无"; fi
    echo
    echo "## 二、sta-patrol（10 分钟）"
    echo
    echo "$STA_SUM"
    echo
    if [ -n "$STA_TABLE" ]; then
        echo "| 主机 | 样本 | unreachable | files_min | keep_min | rc | iot_max | leases | seen | kicks | sysmiss | 最后状态 |"
        echo "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|"
        echo "$STA_TABLE" | awk -F'\t' '{printf "| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |\n",$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12}'
    else
        echo "无数据。"
    fi
    echo
    echo "unreachable 样本："
    if [ -n "$STA_DOWN" ]; then echo "$STA_DOWN"; else echo "- 无"; fi
    echo
    echo "## 三、lease-audit"
    echo
    echo "$LEASE_SUM"
    if [ -n "$LEASE_BAD" ]; then
        echo
        echo "$LEASE_BAD"
    fi
    echo
    echo "## 四、结论"
    echo
    if [ "$AP_SUM" = "missing" ] && [ "$STA_SUM" = "missing" ]; then
        echo "- 当日没有巡检数据，请检查 cron/服务。"
    else
        echo "- 详细原始数据见 \`/mnt/emmc/ap-patrol/data/\` 和 \`/mnt/emmc/sta-patrol/data/\`。"
        echo "- 异常优先看 ap-patrol FAIL（HTTP/5G/字段）和 sta-patrol unreachable。"
        echo "- 本报告由 \`/root/patrol-report/build-daily-report.sh\` 生成。"
    fi
} > "$TMP"

mv "$TMP" "$OUT"
ln -sf "$OUT" "$OUT_DIR/latest.md"
sync 2>/dev/null
echo "wrote $OUT"
