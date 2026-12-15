#!/usr/bin/env bash
# Archive one AX6000 build to iCloud, keeping every build as its own
# version directory:
#   <iCloud>/ax6000/firmware/<build-id>/
#     openwrt-qualcommax-ipq50xx-xiaomi_ax6000-squashfs-sysupgrade.bin
#     YYYYMMDD-HHMMSS-<hostname>.tar.gz   (pre-upgrade system backup)
#     SHA256SUMS
#
# Each build contributes exactly one firmware image (the sysupgrade .bin used
# for upgrade/rollback).  Historical <build-id> directories are never removed.
# Other image variants stay in the local build output / GitHub release.
#
# Usage:
#   DEV=root@<device> \
#   ICLOUD_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs/ax6000/firmware" \
#   ./scripts/archive-icloud.sh /path/to/ax6000-nss-.../openwrt-...-squashfs-sysupgrade.bin
#
# The build id defaults to the image's parent directory name when it looks
# like ax6000-nss-<date>-<time>-<sha>; override with BUILD_ID=...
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

BUILD_ID=${BUILD_ID:-}
if [ -z "$BUILD_ID" ]; then
	parent=$(basename "$(dirname "$IMAGE")")
	case "$parent" in
	ax6000-nss-*) BUILD_ID=$parent ;;
	*) die "cannot infer build id; set BUILD_ID=ax6000-nss-<date>-<time>-<sha>" ;;
	esac
fi
case "$BUILD_ID" in
ax6000-nss-*) ;;
*) die "invalid BUILD_ID: $BUILD_ID" ;;
esac

VERSION_DIR="$ICLOUD_DIR/$BUILD_ID"
mkdir -p "$VERSION_DIR"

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
ssh -o BatchMode=yes "$DEV" "cat '$remote_backup'" >"$VERSION_DIR/$backup_name"
local_sha=$(shasum -a 256 "$VERSION_DIR/$backup_name" | awk '{print $1}')
[ "$local_sha" = "$remote_sha" ] || die "backup sha mismatch"
echo "    $VERSION_DIR/$backup_name  $local_sha"

echo "==> firmware"
image_base=$(basename "$IMAGE")
cp -f "$IMAGE" "$VERSION_DIR/$image_base"

# Keep exactly one firmware image in THIS build directory; never touch
# historical build directories.
shopt -s nullglob
for extra in "$VERSION_DIR"/*.bin "$VERSION_DIR"/*.ubi "$VERSION_DIR"/*.itb; do
	extra_base=$(basename "$extra")
	if [ "$extra_base" != "$image_base" ]; then
		rm -f -- "$extra"
		echo "    removed old firmware in this build: $extra_base"
	fi
done
shopt -u nullglob

(
	cd "$VERSION_DIR"
	shasum -a 256 ./*.bin ./*.tar.gz >SHA256SUMS
)

echo "==> iCloud build directory"
ls -lh "$VERSION_DIR"
echo "==> SHA256SUMS"
cat "$VERSION_DIR/SHA256SUMS"
