include $(TOPDIR)/rules.mk

PKG_VERSION:=0.1.5
PKG_RELEASE:=1
PKG_LICENSE:=NOASSERTION
LUCI_TITLE:=Internet LED monitor for Xiaomi AX3200
LUCI_DEPENDS:=+xqled +luci-base
LUCI_PKGARCH:=all

# LuCI hides individual translation symbols by default. Allow xqled to select
# Russian independently of the global LUCI_LANG_ru switch.
define Package/luci-app-xqled/config
	config PACKAGE_luci-i18n-xqled-ru
		tristate "Russian translation for xqled"
		depends on PACKAGE_luci-app-xqled
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
