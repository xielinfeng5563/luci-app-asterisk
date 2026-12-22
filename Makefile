include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-asterisk
PKG_VERSION:=1.0.11
PKG_RELEASE:=1

LUCI_TITLE:=Asterisk PBX Web Management
LUCI_DESCRIPTION:=Web interface for Asterisk on OpenWrt: extensions, trunks, dialplan, live AMI monitoring and CDR statistics.
# Asterisk itself is expected to be installed separately (pjsip / chan_sip).
LUCI_DEPENDS:=+luasocket +luci-compat
LUCI_PKGARCH:=all

include ../../luci.mk

# call BuildPackage - OpenWrt buildroot signature
