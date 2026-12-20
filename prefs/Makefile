TARGET := iphone:clang:latest:14.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = WhatsAppLegacyFixPrefs
WhatsAppLegacyFixPrefs_FILES = WAPreferences.m
WhatsAppLegacyFixPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
WhatsAppLegacyFixPrefs_PRIVATE_FRAMEWORKS = Preferences
WhatsAppLegacyFixPrefs_INSTALL_PATH = /Library/PreferenceBundles
WhatsAppLegacyFixPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
