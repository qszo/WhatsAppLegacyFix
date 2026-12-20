TARGET := iphone:clang:latest:14.0
# PreferenceLoader runs inside the arm64e Settings process on A12+ devices.
# An arm64-only bundle is rejected by dyld there, so build both slices.
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = WhatsAppLegacyFixPrefs
WhatsAppLegacyFixPrefs_FILES = WAPreferences.m
WhatsAppLegacyFixPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
WhatsAppLegacyFixPrefs_PRIVATE_FRAMEWORKS = Preferences
WhatsAppLegacyFixPrefs_INSTALL_PATH = /Library/PreferenceBundles
WhatsAppLegacyFixPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
