#!/bin/bash
# Runs inside the official OpenWrt SDK container.
#   /feed   this repository
#   /cache  kept between runs: feeds checkouts, host tools (dl is mounted on the SDK)
#   /out    packages
set -eo pipefail

step() { echo "::endgroup::"; echo "::group::$*"; }

echo "::group::prepare SDK"
# snapshot images ship without the SDK
[ ! -f setup.sh ] || bash setup.sh

step "restore host tools"
if [ -f /cache/host.tar ]; then
	tar -xf /cache/host.tar || echo "::warning::host tool cache unusable, rebuilding"
fi

step "feeds"
mkdir -p feeds
if [ -d /cache/feeds ]; then
	cp -a /cache/feeds/. feeds/
fi
sed -e 's,https://git.openwrt.org/feed/,https://github.com/openwrt/,' \
	-e 's,https://git.openwrt.org/openwrt/,https://github.com/openwrt/,' \
	-e 's,https://git.openwrt.org/project/,https://github.com/openwrt/,' \
	feeds.conf.default | grep -E '^src-[a-z-]+( --[^ ]+)* (base|packages|luci) ' > feeds.conf
echo "src-link nikkic /feed" >> feeds.conf
update() { ./scripts/feeds update -a; }
# a stale cached checkout must not break the build
update || { rm -rf feeds/*; update; }
# also pulls in every dependency of the three packages
./scripts/feeds install -p nikkic luci-app-nikkic

step "config"
cat > .config <<-'CONFIG'
	# CONFIG_ALL is not set
	# CONFIG_ALL_KMODS is not set
	# CONFIG_ALL_NONSHARED is not set
	# CONFIG_SIGNED_PACKAGES is not set
	CONFIG_PACKAGE_luci-app-nikkic=m
	CONFIG_LUCI_LANG_zh_Hans=y
	CONFIG_LUCI_LANG_zh_Hant=y
	CONFIG_LUCI_LANG_ru=y
	CONFIG_LUCI_LANG_es=y
CONFIG
make defconfig
for package in concord nikkic luci-app-nikkic; do
	grep -q "^CONFIG_PACKAGE_$package=m" .config || { echo "::error::$package is not selectable on this target"; exit 1; }
done

if [ "$CONFIG_ONLY" = 1 ]; then
	exit 0
fi

step "runtime libraries and LuCI host tools"
make package/toolchain/compile -j"$(nproc)" V="${V:-}"
make package/luci-base/host/compile -j"$(nproc)" V="${V:-}"

# NO_DEPS: the router installs dependencies (yq, unzip ...) from the official repository,
# so there is no reason to compile them (and a Go toolchain) here
for package in concord nikkic luci-app-nikkic; do
	step "$package"
	make "package/$package/compile" NO_DEPS=1 V="${V:-s}"
done

step "collect"
find bin -type f \( -name 'concord[-_]*' -o -name 'nikkic[-_]*' -o -name 'luci-app-nikkic[-_]*' -o -name 'luci-i18n-nikkic-*' \) \
	\( -name '*.ipk' -o -name '*.apk' \) -exec cp -v {} /out/ \;
for package in concord nikkic luci-app-nikkic; do
	ls /out/"$package"[-_]* > /dev/null || { echo "::error::$package was not built"; exit 1; }
done

step "save caches"
mkdir -p /cache/feeds
rm -rf /cache/feeds/*
cp -a feeds/. /cache/feeds/
tar -cf /cache/host.tar staging_dir/hostpkg build_dir/hostpkg
echo "::endgroup::"
