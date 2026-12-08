include $(TOPDIR)/rules.mk

PKG_NAME:=xqled
PKG_VERSION:=0.1.5
PKG_RELEASE:=1
PKG_LICENSE:=NOASSERTION
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/xqled
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=Xiaomi AX3200 Internet LED monitor
  DEPENDS:=+base-files +busybox +procd +uci +ubus +jsonfilter +netifd +rpcd
  PKGARCH:=all
endef

define Package/xqled/description
 Independent Internet LED monitor for the AX3200/AX6S using netifd and procd.
endef

define Build/Compile
endef

define Package/xqled/conffiles
/etc/config/xqled_monitor
endef

define Package/xqled/install
	$(INSTALL_DIR) $(1)/etc/config $(1)/etc/init.d $(1)/etc/uci-defaults $(1)/usr/sbin $(1)/etc/hotplug.d/iface $(1)/usr/libexec/rpcd
	$(INSTALL_CONF) ./files/xqled_monitor.config $(1)/etc/config/xqled_monitor
	$(INSTALL_BIN) ./files/xqled.init $(1)/etc/init.d/xqled
	$(INSTALL_DATA) ./files/98-xqled-drop-stock-wan-led $(1)/etc/uci-defaults/98-xqled-drop-stock-wan-led
	$(INSTALL_BIN) ./files/xqled-monitor $(1)/usr/sbin/xqled-monitor
	$(INSTALL_DATA) ./files/90-xqled-monitor $(1)/etc/hotplug.d/iface/90-xqled-monitor
	$(INSTALL_BIN) ./files/xqled.rpc $(1)/usr/libexec/rpcd/xqled
endef

$(eval $(call BuildPackage,xqled))
