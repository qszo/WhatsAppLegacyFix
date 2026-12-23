// WhatsAppLegacyFix - shared settings, validation and device-profile helpers.
// Used by both the injected tweak and the PreferenceLoader bundle.
// Path, validation and profile patterns adapted from WAOSVersion (551UK).
// See THIRD_PARTY_LICENSES.md.
#pragma once
#import <Foundation/Foundation.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <string.h>

#define WALF_SETTINGS_PATH @"/var/mobile/Library/Preferences/com.whatsapplegacyfix.settings.plist"
#define WALF_DEFAULT_APP_VERSION @"26.49.75"

// ---------------------------------------------------------------------------
// Defaults
// ---------------------------------------------------------------------------
static inline NSDictionary *WALFBuiltinDefaults(void) {
    return @{
        @"Enabled": @YES,
        @"IncludeBusiness": @YES,
        @"SpoofAppVersion": @YES,
        @"AppVersion": WALF_DEFAULT_APP_VERSION,
        @"SpoofOSVersion": @YES,
        @"DeviceSpecificVersion": @YES,
        @"HideUpdateBanner": @YES,
        @"HideUpdateAlerts": @YES,
        @"BlockBuildExpiry": @YES,
        @"KeepLocalNotifications": @YES,
        @"FixCompanionSync": @YES,
        @"FixMessageDelivery": @YES,
        @"HideJailbreakFlag": @NO,
        @"StatusDiagnostics": @NO,
    };
}

static inline NSArray *WALFBoolKeys(void) {
    return @[@"Enabled", @"IncludeBusiness", @"SpoofAppVersion", @"SpoofOSVersion",
             @"DeviceSpecificVersion", @"HideUpdateBanner", @"HideUpdateAlerts",
             @"BlockBuildExpiry", @"KeepLocalNotifications", @"FixCompanionSync",
             @"FixMessageDelivery", @"HideJailbreakFlag", @"StatusDiagnostics"];
}

// Files installed by the package: /var/jb/... on rootless, /Library/... on rootful.
static inline NSString *WALFBundledDefaultsPath(void) {
    NSArray *candidates = @[
        @"/var/jb/Library/Application Support/WhatsAppLegacyFix/DefaultSettings.plist",
        @"/Library/Application Support/WhatsAppLegacyFix/DefaultSettings.plist"
    ];
    for (NSString *path in candidates) {
        if (access(path.fileSystemRepresentation, R_OK) == 0) return path;
    }
    return nil;
}

static inline NSDictionary *WALFReadSettingsAtPath(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length) return nil;
    id value = [NSDictionary dictionaryWithContentsOfFile:path];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static inline BOOL WALFBool(NSDictionary *settings, NSString *key) {
    id value = [settings isKindOfClass:NSDictionary.class] ? settings[key] : nil;
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

// Per-app copies live inside the sandboxed app's Documents directory.
static inline NSString *WALFSettingsPathForDocuments(NSString *documents) {
    if (![documents isKindOfClass:NSString.class] || !documents.length) return nil;
    return [documents stringByAppendingPathComponent:@"WhatsAppLegacyFix/settings.plist"];
}
static inline NSString *WALFStatusPathForDocuments(NSString *documents) {
    if (![documents isKindOfClass:NSString.class] || !documents.length) return nil;
    return [documents stringByAppendingPathComponent:@"WhatsAppLegacyFix/hook-status.plist"];
}

// ---------------------------------------------------------------------------
// App version helpers
// ---------------------------------------------------------------------------
static inline BOOL WALFAllDigits(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length || text.length > 3) return NO;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < '0' || c > '9') return NO;
    }
    return YES;
}

// Accepts either the App Store form (26.49.75) or the payload form
// (2.26.49.75) and returns the canonical four-component payload form.
static inline NSString *WALFNormalizeAppVersion(id raw) {
    if (![raw isKindOfClass:NSString.class]) return nil;
    NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasPrefix:@"v"] || [text hasPrefix:@"V"]) text = [text substringFromIndex:1];
    if (!text.length || text.length > 24) return nil;
    NSArray<NSString *> *parts = [text componentsSeparatedByString:@"."];
    for (NSString *part in parts) if (!WALFAllDigits(part)) return nil;
    if (parts.count == 3) {
        if ([parts[0] intValue] <= 2) text = [text stringByAppendingString:@".0"];
        else text = [@"2." stringByAppendingString:text];
    } else if (parts.count != 4) {
        return nil;
    }
    NSArray<NSString *> *canonical = [text componentsSeparatedByString:@"."];
    if (canonical.count != 4) return nil;
    if ([canonical[0] intValue] < 1 || [canonical[0] intValue] > 99) return nil;
    if ([canonical[1] intValue] < 1 || [canonical[1] intValue] > 99) return nil;
    return text;
}

static inline BOOL WALFAppVersionParts(NSString *canonical, int out[4]) {
    NSString *normalized = WALFNormalizeAppVersion(canonical);
    if (!normalized) return NO;
    NSArray<NSString *> *parts = [normalized componentsSeparatedByString:@"."];
    if (parts.count != 4) return NO;
    for (NSUInteger i = 0; i < 4; i++) out[i] = [parts[i] intValue];
    return YES;
}

// ---------------------------------------------------------------------------
// iOS firmware helpers
// ---------------------------------------------------------------------------
static inline BOOL WALFPairValid(id pair) {
    if (![pair isKindOfClass:NSDictionary.class]) return NO;
    id version = pair[@"ProductVersion"], build = pair[@"ProductBuildVersion"];
    if (![version isKindOfClass:NSString.class] || ![build isKindOfClass:NSString.class]) return NO;
    return [version rangeOfString:@"^[1-9][0-9]{0,2}\\.[0-9]{1,3}(\\.[0-9]{1,3})?\\z"
                          options:NSRegularExpressionSearch].location != NSNotFound &&
           [build rangeOfString:@"^[0-9]{2}[A-Z][0-9]{1,5}[a-z]?\\z"
                        options:NSRegularExpressionSearch].location != NSNotFound;
}

static inline NSDictionary *WALFPair(NSString *version, NSString *build) {
    return @{@"ProductVersion": version, @"ProductBuildVersion": build};
}

// Device-matched targets: the newest public iOS release that still supports
// each model (matching the WAOSVersion / WAImmortal profile tables).
static inline NSDictionary *WALFAutoFirmware(NSString *machine) {
    if (![machine isKindOfClass:NSString.class] || !machine.length) return nil;
    NSArray<NSString *> *tier15 = @[@"iPhone8,1", @"iPhone8,2", @"iPhone8,4",
        @"iPhone9,1", @"iPhone9,2", @"iPhone9,3", @"iPhone9,4", @"iPod9,1",
        @"iPad5,1", @"iPad5,2", @"iPad5,3", @"iPad5,4"];
    NSArray<NSString *> *tier16 = @[@"iPhone10,1", @"iPhone10,2", @"iPhone10,3", @"iPhone10,4",
        @"iPhone10,5", @"iPhone10,6", @"iPad6,3", @"iPad6,4", @"iPad6,7", @"iPad6,8",
        @"iPad6,11", @"iPad6,12"];
    NSArray<NSString *> *tier17 = @[@"iPad7,1", @"iPad7,2", @"iPad7,3", @"iPad7,4", @"iPad7,5", @"iPad7,6"];
    NSArray<NSString *> *tier18 = @[@"iPhone11,2", @"iPhone11,4", @"iPhone11,6", @"iPhone11,8",
        @"iPad7,11", @"iPad7,12"];
    if ([tier15 containsObject:machine]) return WALFPair(@"15.8.8", @"19H422");
    if ([tier16 containsObject:machine]) return WALFPair(@"16.7.16", @"20H392");
    if ([tier17 containsObject:machine]) return WALFPair(@"17.7.11", @"21H461");
    if ([tier18 containsObject:machine]) return WALFPair(@"18.7.12", @"22H390");
    return WALFPair(@"27.2.1", @"24B156");
}

// Exact hardware identifier as reported by the kernel.
static inline NSString *WALFHardwareModel(void) {
    char value[64] = {0};
    size_t length = sizeof(value);
    if (sysctlbyname("hw.machine", value, &length, NULL, 0) != 0) return nil;
    if (length < 2 || length > sizeof(value) || value[length - 1] != '\0') return nil;
    return [NSString stringWithUTF8String:value];
}

static inline NSDictionary *WALFEffectiveFirmware(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class]) return nil;
    if (WALFBool(settings, @"DeviceSpecificVersion")) {
        return WALFAutoFirmware(WALFHardwareModel());
    }
    id manual = settings[@"ManualFirmware"];
    if (WALFPairValid(manual)) return manual;
    // An invalid manual target must not disable OS spoofing entirely: fall
    // back to the device table so the app still sees a supported iOS version.
    return WALFAutoFirmware(WALFHardwareModel());
}

static inline NSString *WALFFirmwareSummary(NSDictionary *settings) {
    NSDictionary *pair = WALFEffectiveFirmware(settings);
    if (!WALFPairValid(pair)) {
        return WALFBool(settings, @"DeviceSpecificVersion") ? @"Automatic (device not identified)" : @"Manual (not set)";
    }
    NSString *mode = WALFBool(settings, @"DeviceSpecificVersion") ? @"Automatic" : @"Manual";
    return [NSString stringWithFormat:@"%@ · iOS %@ (%@)", mode, pair[@"ProductVersion"], pair[@"ProductBuildVersion"]];
}

// ---------------------------------------------------------------------------
// Loading / saving
// ---------------------------------------------------------------------------
static inline NSDictionary *WALFMergeSettings(NSDictionary *saved) {
    NSMutableDictionary *merged = [WALFBuiltinDefaults() mutableCopy];
    NSString *defaultsPath = WALFBundledDefaultsPath();
    if (defaultsPath) {
        NSDictionary *bundled = WALFReadSettingsAtPath(defaultsPath);
        if (bundled) [merged addEntriesFromDictionary:bundled];
    }
    if ([saved isKindOfClass:NSDictionary.class]) [merged addEntriesFromDictionary:saved];
    NSString *version = WALFNormalizeAppVersion(merged[@"AppVersion"]);
    merged[@"AppVersion"] = version ?: WALF_DEFAULT_APP_VERSION;
    if (merged[@"ManualFirmware"] && !WALFPairValid(merged[@"ManualFirmware"]))
        [merged removeObjectForKey:@"ManualFirmware"];
    NSDictionary *defaults = WALFBuiltinDefaults();
    for (NSString *key in WALFBoolKeys()) {
        id value = merged[key];
        BOOL on = [value isKindOfClass:NSNumber.class] ? [value boolValue] : [defaults[key] boolValue];
        merged[key] = @(on);
    }
    id generation = merged[@"StatusGeneration"];
    if (![generation isKindOfClass:NSString.class] || ![(NSString *)generation length] || [(NSString *)generation length] > 64)
        merged[@"StatusGeneration"] = @"legacy";
    return [NSDictionary dictionaryWithDictionary:merged];
}

static inline NSString *WALFProcessDocumentsDirectory(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}

// Effective settings for Settings.app (global file + bundled defaults).
static inline NSDictionary *WALFLoadSettingsForPreferences(void) {
    return WALFMergeSettings(WALFReadSettingsAtPath(WALF_SETTINGS_PATH));
}

// WhatsApp reads the verified copy inside its own data container, never the
// external Settings file.
static inline NSDictionary *WALFLoadSettingsForApp(void) {
    NSDictionary *saved = WALFReadSettingsAtPath(WALFSettingsPathForDocuments(WALFProcessDocumentsDirectory()));
    if (saved) return WALFMergeSettings(saved);

    // Fallback: try the global settings file (may be available if jailbreak
    // allows cross-container access or if postinst seeded it but app didn't
    // see it yet).
    NSDictionary *global = WALFReadSettingsAtPath(WALF_SETTINGS_PATH);
    if (global) return WALFMergeSettings(global);

    // Ultimate fallback: bundled defaults.
    NSString *bundled = WALFBundledDefaultsPath();
    if (bundled) return WALFReadSettingsAtPath(bundled);

    return WALFBuiltinDefaults();
}
