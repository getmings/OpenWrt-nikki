include $(TOPDIR)/rules.mk

PKG_NAME:=nikkic
PKG_VERSION:=2026.12.31
PKG_RELEASE:=12

PKG_LICENSE:=GPL3.0+
PKG_MAINTAINER:=Joseph Mory <morytyann@gmail.com>

include $(INCLUDE_DIR)/package.mk

define Package/nikkic
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Transparent Proxy with Concord on OpenWrt.
  URL:=https://github.com/nikkinikki-org
  DEPENDS:=+ca-bundle +curl +yq firewall4 +ip-full +kmod-inet-diag +kmod-nft-socket +kmod-nft-tproxy +kmod-tun +kmod-dummy +unzip +libstdcpp
endef

define Package/nikkic/conffiles
/etc/config/nikkic
/etc/nikkic/mixin.yaml
/etc/nikkic/nftables/geoip_cn.nft
/etc/nikkic/nftables/geoip6_cn.nft
endef

define Package/nikkic/install
	$(INSTALL_DIR) $(1)/etc/nikkic
	$(INSTALL_DIR) $(1)/etc/nikkic/ucode
	$(INSTALL_DIR) $(1)/etc/nikkic/scripts
	$(INSTALL_DIR) $(1)/etc/nikkic/nftables
	$(INSTALL_DIR) $(1)/etc/nikkic/profiles
	$(INSTALL_DIR) $(1)/etc/nikkic/subscriptions
	$(INSTALL_DIR) $(1)/etc/nikkic/run
	$(INSTALL_DIR) $(1)/etc/nikkic/run/providers
	$(INSTALL_DIR) $(1)/etc/nikkic/run/providers/rule
	$(INSTALL_DIR) $(1)/etc/nikkic/run/providers/proxy

	$(INSTALL_DATA) $(CURDIR)/files/mixin.yaml $(1)/etc/nikkic/mixin.yaml

	$(INSTALL_BIN) $(CURDIR)/files/ucode/include.uc $(1)/etc/nikkic/ucode/include.uc
	$(INSTALL_BIN) $(CURDIR)/files/ucode/mixin.uc $(1)/etc/nikkic/ucode/mixin.uc
	$(INSTALL_BIN) $(CURDIR)/files/ucode/hijack.ut $(1)/etc/nikkic/ucode/hijack.ut

	$(INSTALL_BIN) $(CURDIR)/files/scripts/include.sh $(1)/etc/nikkic/scripts/include.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/firewall_include.sh $(1)/etc/nikkic/scripts/firewall_include.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/debug.sh $(1)/etc/nikkic/scripts/debug.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/download.sh $(1)/etc/nikkic/scripts/download.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/update_dashboard.sh $(1)/etc/nikkic/scripts/update_dashboard.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/update_china_ip.sh $(1)/etc/nikkic/scripts/update_china_ip.sh

	$(INSTALL_BIN) $(CURDIR)/files/scripts/core.sh $(1)/etc/nikkic/scripts/core.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/space.sh $(1)/etc/nikkic/scripts/space.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/update_core.sh $(1)/etc/nikkic/scripts/update_core.sh
	$(INSTALL_BIN) $(CURDIR)/files/scripts/auto_core.sh $(1)/etc/nikkic/scripts/auto_core.sh
	$(INSTALL_DATA) $(CURDIR)/files/scripts/adapt_dashboard.uc $(1)/etc/nikkic/scripts/adapt_dashboard.uc

	$(INSTALL_DATA) $(CURDIR)/files/geosite_cn.mrs $(1)/etc/nikkic/nftables/geosite_cn.mrs
	$(INSTALL_BIN) $(CURDIR)/files/nftables/geoip_cn.nft $(1)/etc/nikkic/nftables/geoip_cn.nft
	$(INSTALL_BIN) $(CURDIR)/files/nftables/geoip6_cn.nft $(1)/etc/nikkic/nftables/geoip6_cn.nft

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) $(CURDIR)/files/nikkic.conf $(1)/etc/config/nikkic

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(CURDIR)/files/nikkic.init $(1)/etc/init.d/nikkic

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) $(CURDIR)/files/uci-defaults/firewall.sh $(1)/etc/uci-defaults/99_firewall_nikkic
	$(INSTALL_BIN) $(CURDIR)/files/uci-defaults/init.sh $(1)/etc/uci-defaults/99_init_nikkic
	$(INSTALL_BIN) $(CURDIR)/files/uci-defaults/migrate.sh $(1)/etc/uci-defaults/99_migrate_nikkic

	$(INSTALL_DIR) $(1)/etc/hotplug.d/net
	$(INSTALL_BIN) $(CURDIR)/files/nikkic.hotplug.net $(1)/etc/hotplug.d/net/99-nikkic

	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d
	$(INSTALL_DATA) $(CURDIR)/files/nikkic.upgrade $(1)/lib/upgrade/keep.d/nikkic
endef

define Package/nikkic/prerm
#!/bin/sh
if [ -z $${IPKG_INSTROOT} ] && [ "$$PKG_UPGRADE" != 1 ]; then
	if [ -f /lib/apk/packages/concord.list ] || [ -f /usr/lib/opkg/info/concord.list ]; then
		# leave the concord package with a real executable again
		/etc/nikkic/scripts/core.sh flash
	else
		# the core was downloaded by nikkic, remove it together with nikkic
		rm -rf /usr/bin/concord /usr/libexec/nikkic /var/run/nikkic/core
	fi
fi
exit 0
endef

define Package/nikkic/postrm
#!/bin/sh
if [ -z $${IPKG_INSTROOT} ]; then
	uci -q batch <<-EOF > /dev/null
		del firewall.nikkic
		commit firewall
	EOF
fi
endef

define Build/Compile

endef

$(eval $(call BuildPackage,nikkic))
