TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = WhatsApp

# Keep maintainer scripts executable even if a checkout/archive lost the mode.
$(shell chmod +x layout/DEBIAN/postinst layout/DEBIAN/postrm 2>/dev/null || true)

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WhatsAppLegacyFix
WhatsAppLegacyFix_FILES = Tweak.m WABanner.m Rebind.c
WhatsAppLegacyFix_FRAMEWORKS = Foundation UIKit CoreFoundation
WhatsAppLegacyFix_CFLAGS = -fobjc-arc -Os

SUBPROJECTS += prefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
