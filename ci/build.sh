#!/bin/bash
# Generic OpenWrt SDK CI build script.
# Runs on a standard Ubuntu runner with an extracted OpenWrt SDK.
#
# Environment variables:
#   SDK_DIR     Path to extracted OpenWrt SDK (default: /builder or current dir)
#   FEED_DIR    Path to plugin repository/feed (default: current dir)
#   OUT_DIR     Output directory for built .ipk/.apk files (default: $FEED_DIR/out)
#   CACHE_DIR   Persistent cache dir for feeds, dl, and host tools (default: $FEED_DIR/cache)
#   FEED_NAME   Feed name in feeds.conf (default: custom)
#   PACKAGES    Space-separated package names to build (default: concord nikkic luci-app-nikkic)
#   LANGS       Space-separated LuCI language codes; English is built-in (default: zh_Hans)
#   TARGET_ARCH Target arch/tuning: x86_64 | aarch64_generic | aarch64_cortex-a53 | aarch64_cortex-a73 | aarch64_cortex-a76
#   CONFIG_ONLY Set to 1 to stop after generating .config
#   V           Make verbosity (default: s)
set -eo pipefail

step() { echo "::endgroup::"; echo "::group::$*"; }

SDK_DIR="${SDK_DIR:-$PWD}"
FEED_DIR="${FEED_DIR:-$PWD}"
OUT_DIR="${OUT_DIR:-$FEED_DIR/out}"
CACHE_DIR="${CACHE_DIR:-$FEED_DIR/cache}"
FEED_NAME="${FEED_NAME:-custom}"
PACKAGES="${PACKAGES:-concord nikkic luci-app-nikkic}"
LANGS="${LANGS:-zh_Hans}"
TARGET_ARCH="${TARGET_ARCH:-}"
CONFIG_ONLY="${CONFIG_ONLY:-0}"

# Convert space-separated strings into arrays
read -r -a PKG_LIST <<< "$PACKAGES"
read -r -a LANG_LIST <<< "$LANGS"

if [ "${#PKG_LIST[@]}" -eq 0 ]; then
	echo "::error::PACKAGES is empty"
	exit 1
fi

# Detect whether any requested package is a LuCI app
HAS_LUCI=0
for pkg in "${PKG_LIST[@]}"; do
	case "$pkg" in
		luci-*) HAS_LUCI=1 ;;
	esac
done

# CPU optimization and package arch override for shared aarch64 SDKs
CPU_OPT=""
ARCH_PKG=""
case "$TARGET_ARCH" in
	aarch64_generic)
		CPU_OPT="-Os -pipe -mcpu=generic"
		ARCH_PKG="aarch64_generic"
		;;
	aarch64_cortex-a53)
		CPU_OPT="-Os -pipe -mcpu=cortex-a53"
		ARCH_PKG="aarch64_cortex-a53"
		;;
	aarch64_cortex-a73)
		CPU_OPT="-Os -pipe -mcpu=cortex-a73"
		ARCH_PKG="aarch64_cortex-a73"
		;;
	aarch64_cortex-a76)
		CPU_OPT="-Os -pipe -mcpu=cortex-a76"
		ARCH_PKG="aarch64_cortex-a76"
		;;
	x86_64|"")
		# Use SDK default optimization and ARCH_PACKAGES
		;;
	*)
		echo "::warning::Unknown TARGET_ARCH '$TARGET_ARCH', using SDK default optimization"
		;;
esac

echo "::group::prepare SDK"
cd "$SDK_DIR"
[ ! -f setup.sh ] || bash setup.sh

mkdir -p "$OUT_DIR" "$CACHE_DIR/dl"
if [ -d dl ] && [ ! -L dl ]; then
	cp -rn dl/. "$CACHE_DIR/dl/" 2>/dev/null || true
	rm -rf dl
fi
ln -sfn "$CACHE_DIR/dl" dl

step "restore host tools"
if [ -f "$CACHE_DIR/host.tar" ]; then
	tar -xf "$CACHE_DIR/host.tar" || echo "::warning::host tool cache unusable, rebuilding"
fi

step "feeds"
mkdir -p feeds
if [ -d "$CACHE_DIR/feeds" ]; then
	cp -a "$CACHE_DIR/feeds/." feeds/
fi
# Use GitHub mirrors for OpenWrt official feeds (faster and more reliable on CI)
sed -e 's,https://git.openwrt.org/feed/,https://github.com/openwrt/,' \
	-e 's,https://git.openwrt.org/openwrt/,https://github.com/openwrt/,' \
	-e 's,https://git.openwrt.org/project/,https://github.com/openwrt/,' \
	feeds.conf.default | grep -E '^src-[a-z-]+( --[^ ]+)* (base|packages|luci) ' > feeds.conf
echo "src-link $FEED_NAME $FEED_DIR" >> feeds.conf

update() { ./scripts/feeds update -a; }
# A stale cached checkout must not break the build
update || { rm -rf feeds/*; update; }

# Install all packages from the custom feed (resolves inter-package and upstream deps)
./scripts/feeds install -a -p "$FEED_NAME"
# Also ensure explicitly requested packages from any feed are installed
for pkg in "${PKG_LIST[@]}"; do
	./scripts/feeds install "$pkg" || true
done

step "config"
{
	echo "# CONFIG_ALL is not set"
	echo "# CONFIG_ALL_KMODS is not set"
	echo "# CONFIG_ALL_NONSHARED is not set"
	echo "# CONFIG_SIGNED_PACKAGES is not set"
	for pkg in "${PKG_LIST[@]}"; do
		echo "CONFIG_PACKAGE_${pkg}=m"
	done
	if [ "$HAS_LUCI" -eq 1 ]; then
		for lang in "${LANG_LIST[@]}"; do
			[ -n "$lang" ] && echo "CONFIG_LUCI_LANG_${lang}=y"
		done
	fi
	if [ -n "$CPU_OPT" ]; then
		echo "CONFIG_DEVEL=y"
		echo "CONFIG_TARGET_OPTIONS=y"
		echo "CONFIG_TARGET_OPTIMIZATION=\"${CPU_OPT}\""
	fi
} > .config

make defconfig V=s

for pkg in "${PKG_LIST[@]}"; do
	grep -q "^CONFIG_PACKAGE_${pkg}=m" .config || {
		echo "::error::${pkg} is not selectable on this target"
		exit 1
	}
done

if [ -n "$CPU_OPT" ]; then
	echo "Target arch override: ${ARCH_PKG:-default}"
	echo "Target optimization: ${CPU_OPT}"
fi

if [ "$CONFIG_ONLY" = "1" ]; then
	echo "::endgroup::"
	exit 0
fi

step "runtime libraries and host tools"
MAKE_EXTRA=()
[ -n "$ARCH_PKG" ] && MAKE_EXTRA+=("ARCH_PACKAGES=${ARCH_PKG}")
[ -n "$CPU_OPT" ] && MAKE_EXTRA+=("TARGET_OPTIMIZATION=${CPU_OPT}")

make package/toolchain/compile -j"$(nproc)" V="${V:-}"
if [ "$HAS_LUCI" -eq 1 ]; then
	make package/luci-base/host/compile -j"$(nproc)" V="${V:-}"
fi

# NO_DEPS=1: the router installs runtime dependencies (e.g. yq, unzip) from the
# official repository, avoiding slow host/target rebuilds (such as Go).
for pkg in "${PKG_LIST[@]}"; do
	step "$pkg"
	make "package/${pkg}/compile" NO_DEPS=1 V="${V:-s}" "${MAKE_EXTRA[@]}"
done

step "collect"
FIND_EXPR=()
for pkg in "${PKG_LIST[@]}"; do
	[ "${#FIND_EXPR[@]}" -gt 0 ] && FIND_EXPR+=("-o")
	FIND_EXPR+=("-name" "${pkg}[-_]*")
	# Automatically include LuCI i18n packages for luci-app-* entries
	if [[ "$pkg" == luci-app-* ]]; then
		base="${pkg#luci-app-}"
		FIND_EXPR+=("-o" "-name" "luci-i18n-${base}-*")
	fi
done

find bin -type f \( "${FIND_EXPR[@]}" \) \( -name '*.ipk' -o -name '*.apk' \) -exec cp -v {} "$OUT_DIR/" \;

for pkg in "${PKG_LIST[@]}"; do
	ls "$OUT_DIR/${pkg}"[-_]* > /dev/null 2>&1 || {
		echo "::error::${pkg} was not built"
		exit 1
	}
done

step "save caches"
mkdir -p "$CACHE_DIR/feeds"
rm -rf "$CACHE_DIR/feeds/"*
cp -a feeds/. "$CACHE_DIR/feeds/"
tar -cf "$CACHE_DIR/host.tar" staging_dir/hostpkg build_dir/hostpkg 2>/dev/null || true
echo "::endgroup::"
