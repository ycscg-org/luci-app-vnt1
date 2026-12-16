#
# Copyright (C) 2008-2014 The LuCI Team <luci@lists.subsignal.org>
#
# This is free software, licensed under the Apache License, Version 2.0 .
#

include $(TOPDIR)/rules.mk

PKG_VERSION:=1.2.16
# 1.2.16-1 -> 1.2.16-2：修复页面“当前版本”被空缓存占住不显示的问题
# 1.2.16-2 -> 1.2.16-3：原“通断检测”并入看门狗（参数更全），旧配置自动迁移
PKG_RELEASE:=3

LUCI_TITLE:=LuCI support for vnt (with watchdog)
LUCI_DEPENDS:=+kmod-tun +luci-compat
LUCI_PKGARCH:=all

# ---------------------------------------------------------------------------
# apk 包（OpenWrt 25.12 起）额外依赖 —— 只给 make-apk.sh 用，不影响 ipk
#
#   25.12 把 LuCI 后端换成了 ucode：luci-base 里只剩 ucode 版
#   dispatcher/template，不再自带 lua 运行时。本插件是 lua 控制器 +
#   CBI 模型 + htm 模板，另外还需要：
#     luci-lua-runtime —— lua 版 dispatcher.lua / template.lua / sys.lua，
#                         缺了它页面根本加载不出来
#     luci-lib-nixio   —— 控制器和 CBI 模型里 require "nixio" 用到的绑定
#   这两项只在 apk 包里声明，不进 LUCI_DEPENDS，
#   避免影响 24.10 及更早 opkg 固件上的安装（那些固件自带 lua 版 LuCI）。
# ---------------------------------------------------------------------------
APK_EXTRA_DEPENDS:=luci-lua-runtime luci-lib-nixio

PKG_NAME:=luci-app-vnt1

define Package/$(PKG_NAME)/prerm
#!/bin/sh
if [ -f /etc/config/vnt1 ] ; then
  echo "备份vnt配置文件/etc/config/vnt1到/tmp/vnt1_backup"
  echo "不重启设备之前再次安装luci-app-vnt1 配置不丢失,不用重新配置"
  mv -f /etc/config/vnt1 /tmp/vnt1_backup
fi
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
chmod +x /etc/init.d/vnt1
chmod +x /usr/bin/vnt1-watchdog
if [ -f /tmp/vnt1_backup ] ; then
  echo "发现vnt备份配置文件/tmp/vnt1_backup，开始恢复到/etc/config/vnt1"
  mv -f /tmp/vnt1_backup /etc/config/vnt1
  echo "请前往 VPN - VNT 界面进行重启插件"
fi
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
