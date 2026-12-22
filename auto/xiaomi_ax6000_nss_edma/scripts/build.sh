#!/usr/bin/env bash
# Build the Xiaomi AX6000 (qualcommax/ipq50xx) image from
# kuncy7/openwrt-nss-edma without vendoring the source tree.
#
# The source is cloned into SRC_DIR (default: /mnt/build/... on a Lima build
# host, or ~/nss-edma-src otherwise).  This repository only carries the
# workflow, the config overlay, local patches, the rootfs overlay and this
# script.

set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PKG_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(cd "$PKG_DIR/../.." && pwd)

# shellcheck source=../upstream.env
. "$PKG_DIR/upstream.env"

log() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

retry() {
	local attempts=$1
	shift
	local n=1
	while true; do
		if "$@"; then
			return 0
		fi
		if [ "$n" -ge "$attempts" ]; then
			return 1
		fi
		warn "command failed (attempt $n/$attempts): $*"
		n=$((n + 1))
		sleep 5
	done
}

TMP_DIRS=()
cleanup() {
	local dir
	for dir in "${TMP_DIRS[@]:-}"; do
		[ -n "$dir" ] && rm -rf "$dir"
	done
}
trap cleanup EXIT

need_cmd() {
	command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

need_cmd git
need_cmd make
need_cmd rsync
need_cmd sha256sum

JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)}
DEBUG=${DEBUG:-0}
CLEAN=${CLEAN:-0}
SKIP_DOWNLOAD=${SKIP_DOWNLOAD:-0}
FEEDS_UPDATE=${FEEDS_UPDATE:-1}
WITH_KMODS_EXTRA=${WITH_KMODS_EXTRA:-0}
UPDATE_PIN=${UPDATE_PIN:-0}
CONFIG_ONLY=${CONFIG_ONLY:-0}
REF=${REF:-}

if [ -z "${SRC_DIR:-}" ]; then
	if [ -d /mnt/build ]; then
		SRC_DIR=/mnt/build/projects/wrt/nss-edma-src
	else
		SRC_DIR="$HOME/nss-edma-src"
	fi
fi
if [ -z "${DL_DIR:-}" ] && [ -d /mnt/build/dl ]; then
	DL_DIR=/mnt/build/dl
fi
if [ -z "${CCACHE_DIR:-}" ] && [ -d /mnt/build/ccache ]; then
	CCACHE_DIR=/mnt/build/ccache
fi
OUT_DIR=${OUT_DIR:-"$PKG_DIR/out"}

log "source: $UPSTREAM_REPO ($UPSTREAM_BRANCH)"
log "work tree: $SRC_DIR"
log "jobs: $JOBS"

# --- 1. source tree -------------------------------------------------------
if [ ! -d "$SRC_DIR/.git" ]; then
	log "cloning upstream"
	mkdir -p "$(dirname "$SRC_DIR")"
	retry 3 git clone --depth 1 -b "$UPSTREAM_BRANCH" "$UPSTREAM_REPO" "$SRC_DIR" ||
		die "failed to clone $UPSTREAM_REPO"
else
	log "updating upstream"
	# SRC_DIR is a scratch build tree: reset tracked files, keep the
	# intentionally untracked caches (dl/, feeds/, staging_dir/).
	retry 3 git -C "$SRC_DIR" fetch --depth 1 origin "$UPSTREAM_BRANCH" ||
		die "failed to fetch $UPSTREAM_BRANCH"
	git -C "$SRC_DIR" reset --hard FETCH_HEAD
fi

if [ -n "$REF" ]; then
	log "checking out requested ref: $REF"
	# Prefer a commit already present locally: upstream force-push/rebase
	# can make an old pinned commit unfetchable by SHA after the branch moved.
	if git -C "$SRC_DIR" cat-file -e "${REF}^{commit}" 2>/dev/null; then
		git -C "$SRC_DIR" checkout --detach "$REF"
	else
		retry 3 git -C "$SRC_DIR" fetch --depth 1 origin "$REF" ||
			die "failed to fetch ref $REF"
		git -C "$SRC_DIR" checkout --detach FETCH_HEAD
	fi
fi

SOURCE_REV=$(git -C "$SRC_DIR" rev-parse HEAD)
SOURCE_SHORT=${SOURCE_REV:0:12}
BUILD_DATE=$(TZ=Asia/Shanghai date +%Y%m%d-%H%M%S)
BUILD_STAMP=$(TZ=Asia/Shanghai date '+%Y%m%d %H%M%S')
BUILD_ID="ax6000-nss-${BUILD_DATE}-${SOURCE_SHORT}"
log "source revision: $SOURCE_REV"
log "build id: $BUILD_ID"

# --- 2. shared download / ccache directories ------------------------------
if [ -n "$DL_DIR" ]; then
	mkdir -p "$DL_DIR"
	if [ -L "$SRC_DIR/dl" ] || [ ! -e "$SRC_DIR/dl" ]; then
		ln -sfn "$DL_DIR" "$SRC_DIR/dl"
	else
		warn "$SRC_DIR/dl is a real directory; keeping it instead of linking to $DL_DIR"
	fi
fi
if [ -n "$CCACHE_DIR" ]; then
	mkdir -p "$CCACHE_DIR"
fi

# --- 3. feeds: upstream feeds + a small sparse custom feed ----------------
sync_sparse_packages() {
	local repo_url=$1
	local branch=$2
	local label=$3
	shift 3
	local packages=("$@")
	local tmp
	local pkg
	local leaf
	local missing=0

	tmp=$(mktemp -d)
	TMP_DIRS+=("$tmp")

	log "syncing sparse feed: $label"
	local clone_args=(clone --depth 1 --filter=blob:none --sparse)
	[ -n "$branch" ] && clone_args+=(-b "$branch")
	retry 3 git "${clone_args[@]}" "$repo_url" "$tmp" ||
		die "failed to clone $label"

	if ! retry 3 git -C "$tmp" sparse-checkout set "${packages[@]}"; then
		die "failed to sparse-checkout $label"
	fi

	for pkg in "${packages[@]}"; do
		if [ ! -d "$tmp/$pkg" ]; then
			warn "$label is missing $pkg (upstream may have moved it)"
			missing=1
			continue
		fi
		leaf=$(basename "$pkg")
		rm -rf "${CUSTOM_FEED:?}/$leaf"
		cp -a "$tmp/$pkg" "$CUSTOM_FEED/$leaf"
	done

	[ "$missing" = 0 ] || die "$label did not provide every requested package"
}

clean_feed_worktrees() {
	# Local package patches modify tracked files inside feeds/luci (and
	# potentially other feeds).  Those worktrees survive a reset of the
	# main source tree, so discard the previous build's patches before
	# updating feeds; apply_local_patches() re-applies them afterwards.
	local feed
	for feed in "$SRC_DIR"/feeds/*; do
		[ -e "$feed/.git" ] || continue
		log "resetting feed worktree: $(basename "$feed")"
		git -C "$feed" reset --hard HEAD >/dev/null
		git -C "$feed" clean -fd >/dev/null
	done
}

fix_custom_feed_conflicts() {
	# open-app-filter and luci-app-oaf both install
	# usr/share/rpcd/acl.d/luci-app-oaf.json.  Rename appfilter's copy, as
	# the local ImmortalWrt build does, so both ACLs can coexist.
	local mf="$CUSTOM_FEED/open-app-filter/Makefile"
	if [ -f "$mf" ] && grep -q 'INSTALL_DATA.*luci-app-oaf\.json' "$mf"; then
		sed -i '/INSTALL_DATA.*luci-app-oaf\.json/ s#acl\.d/$#acl.d/appfilter-oaf.json#' "$mf"
		log "patched appfilter ACL filename (appfilter-oaf.json)"
	fi

	# The ImmortalWrt LuCI package includes ../../luci.mk, which does not
	# resolve under package/feeds/custom_feed.  Point it at the luci feed.
	local zt="$CUSTOM_FEED/luci-app-zerotier/Makefile"
	if [ -f "$zt" ]; then
		sed -i 's|^[[:space:]]*include[[:space:]]\+\.\./\.\./luci\.mk[[:space:]]*$|include $(TOPDIR)/feeds/luci/luci.mk|' "$zt"
	fi
}

prepare_custom_feed() {
	CUSTOM_FEED="$SRC_DIR/custom_feed"
	rm -rf "$CUSTOM_FEED"
	mkdir -p "$CUSTOM_FEED"

	# Packages that vanilla OpenWrt main does not carry.  Keep the list
	# minimal: only what the AX3600-aligned config actually selects.
	sync_sparse_packages \
		"https://github.com/kenzok8/small-package.git" "" \
		"kenzok8/small-package" \
		chinadns-ng dns2socks ipt2socks tcping shadowsocks-rust geoview v2ray-plugin \
		oaf open-app-filter \
		luci-app-oaf luci-app-socat luci-app-vlmcsd \
		luci-theme-argon luci-app-argon-config \
		other/lean/luci-app-autoreboot

	sync_sparse_packages \
		"https://github.com/Openwrt-Passwall/openwrt-passwall.git" "main" \
		"Openwrt-Passwall/openwrt-passwall" \
		luci-app-passwall

	sync_sparse_packages \
		"https://github.com/immortalwrt/luci.git" "openwrt-25.12" \
		"immortalwrt/luci" \
		applications/luci-app-zerotier

	sync_sparse_packages \
		"https://github.com/immortalwrt/packages.git" "openwrt-25.12" \
		"immortalwrt/packages" \
		net/bonding net/vlmcsd

	fix_custom_feed_conflicts

	local feeds_conf="$SRC_DIR/feeds.conf"
	cp -f "$SRC_DIR/feeds.conf.default" "$feeds_conf"
	# video/telephony are large and nothing in this image needs them.
	sed -i '/^src-git[[:space:]]\+video[[:space:]]/d; /^src-git[[:space:]]\+telephony[[:space:]]/d' "$feeds_conf"
	printf 'src-link custom_feed %s\n' "$CUSTOM_FEED" >>"$feeds_conf"

	# Drop the previous install tree so packages removed from the sparse
	# list cannot linger in package/feeds/custom_feed.
	rm -rf "$SRC_DIR/package/feeds/custom_feed"

	if [ "$FEEDS_UPDATE" = 1 ]; then
		clean_feed_worktrees
		log "feeds update / install (this can take a while)"
		(cd "$SRC_DIR" && retry 2 ./scripts/feeds update -a) ||
			die "feeds update failed"
		(cd "$SRC_DIR" && ./scripts/feeds install -a) ||
			die "feeds install failed"
	else
		[ -d "$SRC_DIR/package/feeds/custom_feed" ] ||
			die "FEEDS_UPDATE=0 but package/feeds/custom_feed is missing"
	fi
}

# --- 4. config assembly ---------------------------------------------------
assemble_config() {
	local base_files=(
		"$SRC_DIR/.github/ci/ipq50xx/common.config"
		"$SRC_DIR/.github/ci/ipq50xx/std.config"
	)
	if [ "$WITH_KMODS_EXTRA" = 1 ]; then
		base_files+=("$SRC_DIR/.github/ci/ipq50xx/kmods-extra.config")
	fi

	local f
	for f in "${base_files[@]}"; do
		[ -f "$f" ] || die "upstream config missing: $f"
	done
	grep -qx "CONFIG_TARGET_DEVICE_${TARGET//\//_}_DEVICE_${DEVICE_KEY}=y" \
		"$SRC_DIR/.github/ci/ipq50xx/std.config" ||
		die "upstream std.config no longer contains ${DEVICE_KEY}"

	log "assembling .config"
	# Keep only our board from the upstream multi-profile list: building the
	# other 20+ profiles would multiply rootfs assembly for no benefit.
	: >"$SRC_DIR/.config"
	for f in "${base_files[@]}"; do
		grep -v '^CONFIG_TARGET_DEVICE_qualcommax_ipq50xx_DEVICE_' "$f" >>"$SRC_DIR/.config" || true
	done
	printf 'CONFIG_TARGET_DEVICE_%s_DEVICE_%s=y\n' "${TARGET//\//_}" "$DEVICE_KEY" >>"$SRC_DIR/.config"
	cat "$PKG_DIR/config/ax6000-nss-edma.config" >>"$SRC_DIR/.config"

	if [ -n "$CCACHE_DIR" ]; then
		sed -i '/^CONFIG_CCACHE_DIR=/d' "$SRC_DIR/.config"
		printf 'CONFIG_CCACHE_DIR="%s"\n' "$CCACHE_DIR" >>"$SRC_DIR/.config"
	fi
	if [ "$(uname -m)" = "aarch64" ] && [ -x /opt/go-bootstrap/bin/go ]; then
		sed -i '/^CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT=/d' "$SRC_DIR/.config"
		printf 'CONFIG_GOLANG_EXTERNAL_BOOTSTRAP_ROOT="/opt/go-bootstrap"\n' >>"$SRC_DIR/.config"
	fi

	(cd "$SRC_DIR" && make defconfig) || die "make defconfig failed"

	local dropped=()
	local line pkg
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		grep -qx "$line" "$SRC_DIR/.config" && continue
		pkg=${line#CONFIG_}
		pkg=${pkg%=y}
		# These are target defaults rather than image packages; upstream may
		# legitimately resolve them differently.
		case "$pkg" in
		PACKAGE_wpad-* | PACKAGE_libustream-*) warn "optional default not applied: $line" ;;
		*) dropped+=("$line") ;;
		esac
	done < <(grep -E '^CONFIG_[A-Za-z0-9_]+=y$' "$PKG_DIR/config/ax6000-nss-edma.config")

	if [ ${#dropped[@]} -gt 0 ]; then
		printf 'ERROR: defconfig dropped %d requested symbols:\n' "${#dropped[@]}" >&2
		printf '  %s\n' "${dropped[@]}" >&2
		die "refusing to build an image that does not match the requested config"
	fi

	local required=(
		"CONFIG_TARGET_DEVICE_${TARGET//\//_}_DEVICE_${DEVICE_KEY}=y"
		"CONFIG_PACKAGE_nss-tools-dwmac=y"
		"CONFIG_NSS_MEM_PROFILE_MEDIUM=y"
		"CONFIG_NSS_FIRMWARE_VERSION_12_5=y"
		"CONFIG_PACKAGE_luci=y"
		"CONFIG_PACKAGE_luci-app-passwall=y"
		"CONFIG_PACKAGE_sing-box=y"
		"CONFIG_PACKAGE_appfilter=y"
		"CONFIG_PACKAGE_vlmcsd=y"
		"CONFIG_PACKAGE_kmod-oaf=y"
		"CONFIG_PACKAGE_luci-theme-argon=y"
		"CONFIG_PACKAGE_dnsmasq-full=y"
	)
	local req
	for req in "${required[@]}"; do
		grep -qx "$req" "$SRC_DIR/.config" ||
			die "required symbol missing after defconfig: $req"
	done
}

# --- 5. local patches and rootfs overlay ----------------------------------
apply_local_patches() {
	local patch

	# patches/luci/*.patch apply to the LuCI feed worktree.
	for patch in "$PKG_DIR"/patches/luci/*.patch; do
		[ -e "$patch" ] || continue
		[ -d "$SRC_DIR/feeds/luci" ] || die "LuCI feed missing: $SRC_DIR/feeds/luci"
		if git -C "$SRC_DIR/feeds/luci" apply --reverse --check "$patch" >/dev/null 2>&1; then
			log "luci patch already applied: $(basename "$patch")"
			continue
		fi
		log "applying luci patch: $(basename "$patch")"
		git -C "$SRC_DIR/feeds/luci" apply --check "$patch" ||
			die "luci patch does not apply: $patch"
		git -C "$SRC_DIR/feeds/luci" apply "$patch"
	done

	# patches/custom-feed/*.patch apply to the custom feed tree.
	for patch in "$PKG_DIR"/patches/custom-feed/*.patch; do
		[ -e "$patch" ] || continue
		[ -d "$SRC_DIR/custom_feed" ] || die "custom feed missing: $SRC_DIR/custom_feed"
		log "applying custom-feed patch: $(basename "$patch")"
		if patch --batch --fuzz=0 -p1 -R --dry-run -d "$SRC_DIR/custom_feed" <"$patch" >/dev/null 2>&1; then
			log "custom-feed patch already applied: $(basename "$patch")"
			continue
		fi
		patch --batch --fuzz=0 -p1 --dry-run -d "$SRC_DIR/custom_feed" <"$patch" >/dev/null ||
			die "custom-feed patch does not apply: $patch"
		patch --batch --fuzz=0 -p1 -d "$SRC_DIR/custom_feed" <"$patch" >/dev/null ||
			die "failed to apply custom-feed patch: $patch"
	done

	for patch in "$PKG_DIR"/patches/source/*.patch; do
		[ -e "$patch" ] || continue
		# 0003 is only needed for the old 5b38de02 pin (Dropbear 2026.94).
		# Upstream HEAD (e9d530f5 and later) already carries 2026.95-r1.
		case "$(basename "$patch")" in
		0003-dropbear-2026.95*)
			if grep -q '^PKG_VERSION:=2026\.95' \
				"$SRC_DIR/package/network/services/dropbear/Makefile" 2>/dev/null; then
				log "skipping $(basename "$patch"): upstream already has Dropbear 2026.95"
				continue
			fi
			;;
		esac
		log "applying source patch: $(basename "$patch")"
		git -C "$SRC_DIR" apply --check "$patch" ||
			die "patch does not apply: $patch"
		git -C "$SRC_DIR" apply "$patch"
	done

	# ca-certificates uses a Debian source layout; its patch belongs in the
	# package's patches/ directory, not at the tree root.
	local cert_patch="$PKG_DIR/patches/ca-certificates/1000-blacklist-certs.patch"
	if [ -f "$cert_patch" ]; then
		local dir
		for dir in "$SRC_DIR/package/system/ca-certificates" \
			"$SRC_DIR/package/feeds/packages/ca-certificates"; do
			[ -f "$dir/Makefile" ] || continue
			if grep -qE 'DEBIAN|debian\.org' "$dir/Makefile"; then
				mkdir -p "$dir/patches"
				cp -f "$cert_patch" "$dir/patches/1000-blacklist-certs.patch"
				log "installed ca-certificates blacklist patch in $dir"
			else
				warn "ca-certificates is not a Debian source layout; skipped blacklist patch"
			fi
			break
		done
	fi
}

install_rootfs_overlay() {
	log "installing rootfs overlay"
	mkdir -p "$SRC_DIR/files"
	cp -a "$PKG_DIR/files/." "$SRC_DIR/files/"

	local uci_dir="$SRC_DIR/files/etc/uci-defaults"
	chmod 0755 "$uci_dir"/* 2>/dev/null || true
	cp -f "$PKG_DIR/templates/98-wrt-release.in" "$uci_dir/98-wrt-release"
	chmod 0755 "$uci_dir/98-wrt-release"

	cat >"$SRC_DIR/files/etc/wrt_release" <<EOF
RELEASE_ID='$BUILD_ID'
BUILD_DATE='$BUILD_DATE'
BUILD_MODEL='${DEVICE_KEY}'
SOURCE_REPO='$UPSTREAM_REPO'
SOURCE_BRANCH='$UPSTREAM_BRANCH'
SOURCE_REV='$SOURCE_REV'
BUILD_STAMP='$BUILD_STAMP'
EOF
	chmod 0644 "$SRC_DIR/files/etc/wrt_release"
}

# --- 6. build and collect -------------------------------------------------
build_image() {
	cd "$SRC_DIR"

	if [ "$CLEAN" = 1 ]; then
		log "make clean"
		make clean
	fi

	if [ "$SKIP_DOWNLOAD" != 1 ]; then
		log "make download -j$((JOBS * 2))"
		make download -j$((JOBS * 2)) || warn "make download had failures; continuing"
	fi

	if [ "$DEBUG" = 1 ]; then
		log "make -j1 V=s"
		make -j1 V=s
	else
		log "make -j$((JOBS + 1))"
		make -j$((JOBS + 1)) || {
			warn "parallel build failed; retrying serially for a clean error"
			make -j1 V=s
		}
	fi
}

collect_artifacts() {
	local target_dir="$SRC_DIR/bin/targets/qualcommax/ipq50xx"
	local dest="$OUT_DIR/$BUILD_ID"

	[ -d "$target_dir" ] || die "target output directory missing: $target_dir"
	mkdir -p "$dest"

	find "$target_dir" -maxdepth 1 -type f \
		\( -name '*.bin' -o -name '*.ubi' -o -name '*.itb' -o -name '*.manifest' \
		-o -name 'config.buildinfo' -o -name 'feeds.buildinfo' \
		-o -name 'version.buildinfo' -o -name 'sha256sums' -o -name 'profiles.json' \) \
		-exec cp -f {} "$dest/" \;

	cp -f "$SRC_DIR/.config" "$dest/config.txt"
	cat >"$dest/SOURCE.txt" <<EOF
build_id=$BUILD_ID
source_repo=$UPSTREAM_REPO
source_branch=$UPSTREAM_BRANCH
source_rev=$SOURCE_REV
build_date=$BUILD_DATE
upstream_url=https://github.com/$UPSTREAM_NAME/commit/$SOURCE_REV
EOF

	(
		cd "$dest"
		find . -maxdepth 1 -type f ! -name SHA256SUMS -print0 |
			sort -z | xargs -0 sha256sum >SHA256SUMS
	)

	local image
	image=$(find "$dest" -maxdepth 1 -name '*sysupgrade.bin' -print -quit)
	[ -n "$image" ] || die "no sysupgrade image was produced"

	log "artifacts: $dest"
	ls -lh "$dest"
}

# --- main -----------------------------------------------------------------
prepare_custom_feed
# Source patches may add Kconfig symbols or packages, so apply them before
# defconfig is generated.
apply_local_patches
assemble_config

if [ "$CONFIG_ONLY" = 1 ]; then
	log "CONFIG_ONLY=1: stopping after defconfig"
	printf 'config: %s\n' "$SRC_DIR/.config"
	exit 0
fi

install_rootfs_overlay
build_image
collect_artifacts

if [ "$UPDATE_PIN" = 1 ]; then
	printf '%s\n' "$SOURCE_REV" >"$PKG_DIR/.last_sync_commit"
	log "recorded source revision in $PKG_DIR/.last_sync_commit"
fi

printf '\nDone.  Source: %s\n' "$SOURCE_REV"
printf 'Firmware: %s\n' "$OUT_DIR/$BUILD_ID"
