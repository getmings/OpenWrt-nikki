#!/bin/bash
# Builds OpenWrt packages with an extracted SDK. Works for any package repository.
#
#   SDK_DIR     extracted SDK
#   SRC_DIR     repository with the package(s); a Makefile at its root or in subdirectories
#   PLUGINS     package names to build, space separated (also accepts official feed packages)
#   OUT_DIR     where the .ipk / .apk files go
#   DL_DIR      download cache (optional)
#   PKG_ARCH    architecture written into the packages (optional, default: the SDK's)
#   CPU_FLAGS   replaces the SDK's optimization flags (optional)
#   BUILD_DEPS  true: compile dependencies too (needed for C/Go/Rust sources)
set -eo pipefail

: "${SDK_DIR:?}" "${SRC_DIR:?}" "${PLUGINS:?}" "${OUT_DIR:?}"
SRC_DIR=$(cd "$SRC_DIR" && pwd)
mkdir -p "$OUT_DIR"
OUT_DIR=$(cd "$OUT_DIR" && pwd)

step() { echo "::endgroup::"; echo "::group::$*"; }
die() { echo "::error::$*"; exit 1; }

read -r -a plugins <<< "$PLUGINS"

echo "::group::source"
# work on a copy, so that the fixes below never touch the checkout
src=$(mktemp -d)
if [ -f "$SRC_DIR/Makefile" ]; then
	# a repository that is one package: feeds only look into subdirectories
	name=${plugins[0]}
	mkdir -p "$src/$name"
	cp -a "$SRC_DIR/." "$src/$name/"
else
	cp -a "$SRC_DIR/." "$src/"
fi
rm -rf "$src/.git" "$src/.github"
# packages written to live inside the luci repository
find "$src" -name Makefile -exec sed -i 's,^include \.\./\.\./luci\.mk,include $(TOPDIR)/feeds/luci/luci.mk,' {} +

cd "$SDK_DIR"
[ -z "$DL_DIR" ] || { mkdir -p "$DL_DIR"; rm -rf dl; ln -s "$DL_DIR" dl; }

step "feeds"
sed -e 's,https://git.openwrt.org/feed/,https://github.com/openwrt/,' \
	-e 's,https://git.openwrt.org/openwrt/,https://github.com/openwrt/,' \
	-e 's,https://git.openwrt.org/project/,https://github.com/openwrt/,' \
	feeds.conf.default | grep -E '^src-[a-z-]+( --[^ ]+)* (base|packages|luci|routing) ' > feeds.conf
echo "src-link custom $src" >> feeds.conf
# an SDK that was used before cannot pull its pinned feeds, start those over
./scripts/feeds update -a || { rm -rf feeds; ./scripts/feeds update -a; }
rm -rf package/feeds bin/packages/*/custom
for plugin in "${plugins[@]}"; do
	# the repository wins over an official package of the same name
	./scripts/feeds install -p custom "$plugin"
	[ -n "$(find package/feeds -mindepth 2 -maxdepth 2 -name "$plugin")" ] || ./scripts/feeds install "$plugin"
done

step "config"
{
	echo '# CONFIG_ALL is not set'
	echo '# CONFIG_ALL_KMODS is not set'
	echo '# CONFIG_ALL_NONSHARED is not set'
	echo '# CONFIG_SIGNED_PACKAGES is not set'
	# English is built into the pages, Chinese is the only translation package
	echo 'CONFIG_LUCI_LANG_zh_Hans=y'
	for plugin in "${plugins[@]}"; do echo "CONFIG_PACKAGE_$plugin=m"; done
} > .config
make defconfig
for plugin in "${plugins[@]}"; do
	grep -q "^CONFIG_PACKAGE_$plugin=[my]" .config || die "$plugin does not exist or cannot be built for this SDK"
done

make_args=()
[ -z "$PKG_ARCH" ] || make_args+=("ARCH_PACKAGES=$PKG_ARCH")
[ -z "$CPU_FLAGS" ] || make_args+=("TARGET_OPTIMIZATION=$CPU_FLAGS")
echo "arch: ${PKG_ARCH:-SDK default}, flags: ${CPU_FLAGS:-SDK default}"
build() { make "$@" "${make_args[@]}" -j"$(nproc)" V="${V:-}"; }

step "toolchain libraries and LuCI host tools"
build package/toolchain/compile
[ ! -d package/feeds/luci/luci-base ] || build package/luci-base/host/compile

# everything that came from the repository, plus requested official packages
targets=()
for dir in package/feeds/custom/*; do
	[ -d "$dir" ] && targets+=("$dir")
done
for plugin in "${plugins[@]}"; do
	[ -d "package/feeds/custom/$plugin" ] && continue
	dir=$(find package/feeds -mindepth 2 -maxdepth 2 -name "$plugin" | head -n 1)
	[ -z "$dir" ] || targets+=("$dir")
done
[ "${#targets[@]}" -gt 0 ] || die "nothing to build"

extra=(NO_DEPS=1)
[ "$BUILD_DEPS" != true ] || extra=()
for dir in "${targets[@]}"; do
	step "$dir"
	# on failure, once more on one core with the full log
	build "$dir/compile" "${extra[@]}" || make "$dir/compile" "${extra[@]}" "${make_args[@]}" -j1 V=s
done

step "collect"
find bin/packages -path '*/custom/*' -type f \( -name '*.ipk' -o -name '*.apk' \) -exec cp -v {} "$OUT_DIR/" \;
for plugin in "${plugins[@]}"; do
	find bin -type f \( -name "${plugin}[_-]*.ipk" -o -name "${plugin}[_-]*.apk" \) -exec cp -v {} "$OUT_DIR/" \;
	ls "$OUT_DIR/$plugin"[-_]* > /dev/null || die "$plugin was not built"
done
echo "::endgroup::"
