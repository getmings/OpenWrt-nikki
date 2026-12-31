include $(TOPDIR)/rules.mk

PKG_NAME:=concord

# The latest upstream release is looked up at build time, nothing to edit on new releases.
# To pin a release: make package/concord/compile CONCORD_TAG=v0.1.1+3
CONCORD_REPO:=concord-net/concord
ifeq ($(CONCORD_TAG),)
  CONCORD_TAG:=$(shell sh $(CURDIR)/latest.sh $(CONCORD_REPO) $(TMP_DIR)/.concord-latest)
endif

# tag v0.1.1+3 -> version and file names 0.1.1.3
PKG_VERSION:=$(subst +,.,$(patsubst v%,%,$(CONCORD_TAG)))
PKG_RELEASE:=2

PKG_LICENSE:=GPL-3.0-or-later
PKG_MAINTAINER:=Joseph Mory <morytyann@gmail.com>

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)

CONCORD_FILE:=concord-v$(PKG_VERSION)-$(ARCH)-unknown-linux-musl
CONCORD_URL:=https://github.com/$(CONCORD_REPO)/releases/download/$(subst +,%2B,$(CONCORD_TAG))

include $(INCLUDE_DIR)/package.mk

define Package/concord
  SECTION:=net
  CATEGORY:=Network
  TITLE:=A proxy core in Rust, compatible with Clash profiles.
  URL:=https://github.com/concord-net/concord
  DEPENDS:=@(x86_64||aarch64) @USE_MUSL +libstdcpp +ca-bundle +ip-full +kmod-inet-diag +kmod-tun
endef

define Package/concord/description
  Prebuilt upstream release of the Concord proxy core, shipped compressed.
endef

# Downloads are checked against SHA256SUMS of the same release, so there is no hash to maintain.
define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	sh $(CURDIR)/fetch.sh $(CONCORD_URL) $(CONCORD_FILE) $(DL_DIR)/concord-$(PKG_VERSION)
	$(CP) $(DL_DIR)/concord-$(PKG_VERSION)/$(CONCORD_FILE) $(PKG_BUILD_DIR)/concord
endef

define Build/Compile
	gzip -9 -n -c $(PKG_BUILD_DIR)/concord > $(PKG_BUILD_DIR)/concord.gz
	sha256sum $(PKG_BUILD_DIR)/concord | cut -d ' ' -f 1 > $(PKG_BUILD_DIR)/concord.gz.sha256
	wc -c < $(PKG_BUILD_DIR)/concord > $(PKG_BUILD_DIR)/concord.gz.size
	echo $(PKG_VERSION) | cut -d . -f 1-3 > $(PKG_BUILD_DIR)/concord.gz.version
endef

# keep the upstream binary as released
STRIP:=:
RSTRIP:=:

define Package/concord/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_DIR) $(1)/usr/libexec/nikkic
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/concord.gz $(PKG_BUILD_DIR)/concord.gz.sha256 \
		$(PKG_BUILD_DIR)/concord.gz.size $(PKG_BUILD_DIR)/concord.gz.version $(1)/usr/libexec/nikkic/
	# nikkic unpacks the core into RAM (or back to flash, as configured) when it starts
	$(LN) /var/run/nikkic/core/concord $(1)/usr/bin/concord
endef

$(eval $(call BuildPackage,concord))
