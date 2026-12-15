#!/usr/bin/env bash
# Archive the AX6000 firmware to iCloud following the local convention:
#   <iCloud>/ax6000/firmware/
#     openwrt-qualcommax-ipq50xx-xiaomi_ax6000-squashfs-sysupgrade.bin
#     YYYYMMDD-HHMMSS-<hostname>.tar.gz   (pre-upgrade system backup)
#     SHA256SUMS
#
# The firmware directory keeps exactly one firmware image (the sysupgrade
# .bin used for upgrade/rollback).  Other image variants stay in the local
# build output / GitHub release, not in iCloud.
#
# Usage:
#   DEV=root@<device> \
#   ICLOUD_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs/ax6000/firmware" \
#   ./scripts/archive-icloud.sh /path/to/openwrt-...-squashfs-sysupgrade.bin
#
# Run this BEFORE sysupgrade so the backup really is pre-upgrade.

set -Eeuo pipefail

: "${DEV:?set DEV=root@<device>}"
ICLOUD_DIR=${ICLOUD_DIR:-"$HOME/Library/Mobile Documents/com~apple~CloudDocs/ax6000/firmware"}
IMAGE=${1:-}

die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing command: $1"; }

need ssh
need shasum
[ -n "$IMAGE" ] || die "usage: $0 <openwrt-...-squashfs-sysupgrade.bin>"
[ -f "$IMAGE" ] || die "image not found: $IMAGE"
case "$(basename "$IMAGE")" in
*-squashfs-sysupgrade.bin) ;;
*) die "expected *-squashfs-sysupgrade.bin, got: $IMAGE" ;;
esac

mkdir -p "$ICLOUD_DIR"

ts=$(ssh -o BatchMode=yes "$DEV" 'date +%Y%m%d-%H%M%S')
host=$(ssh -o BatchMode=yes "$DEV" 'cat /proc/sys/kernel/hostname' 2>/dev/null |
	tr -d '\r\n' | tr -c 'A-Za-z0-9_.-' '_')
[ -n "$ts" ] || die "failed to read device time"
[ -n "$host" ] || host=unknown
backup_name="${ts}-${host}.tar.gz"
remote_backup="/tmp/${backup_name}"

echo "==> backup ${DEV}:${remote_backup}"
ssh -o BatchMode=yes "$DEV" "sysupgrade -b '$remote_backup' >/dev/null"
remote_sha=$(ssh -o BatchMode=yes "$DEV" "sha256sum '$remote_backup' | cut -d' ' -f1")
[ -n "$remote_sha" ] || die "backup sha256 failed"
ssh -o BatchMode=yes "$DEV" "cat '$remote_backup'" >"$ICLOUD_DIR/$backup_name"
local_sha=$(shasum -a 256 "$ICLOUD_DIR/$backup_name" | awk '{print $1}')
[ "$local_sha" = "$remote_sha" ] || die "backup sha mismatch"
echo "    $ICLOUD_DIR/$backup_name  $local_sha"

echo "==> firmware"
image_base=$(basename "$IMAGE")
cp -f "$IMAGE" "$ICLOUD_DIR/$image_base"

# Keep exactly one firmware image in the iCloud firmware directory.
shopt -s nullglob
for extra in "$ICLOUD_DIR"/*.bin "$ICLOUD_DIR"/*.ubi "$ICLOUD_DIR"/*.itb; do
	extra_base=$(basename "$extra")
	if [ "$extra_base" != "$image_base" ]; then
		rm -f -- "$extra"
		echo "    removed old firmware: $extra_base"
	fi
done
shopt -u nullglob

(
	cd "$ICLOUD_DIR"
	shasum -a 256 ./*.bin ./*.tar.gz >SHA256SUMS
)

echo "==> iCloud firmware directory"
ls -lh "$ICLOUD_DIR"
echo "==> SHA256SUMS"
cat "$ICLOUD_DIR/SHA256SUMS"
