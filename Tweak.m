// WhatsAppLegacyFix - unified compatibility tweak for WhatsApp / WhatsApp Business.
//
// Combines:
//   * WhatsApp app-version spoofing and build-expiry blocking (Axolotl / fckzck ideas)
//   * iOS version/build spoofing and update banner/alert filtering (WAOSVersion ideas)
//   * Optional jailbreak-flag hiding (WAImmortal ideas)
// for iOS 14.0 through early iOS 15, on both rootful and rootless jailbreaks.
//
// No Logos is used: every hook is installed with validated Objective-C runtime
// calls, MSHookFunction (resolved at runtime) or dyld import rebinding.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/getsect.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <dispatch/dispatch.h>

#import "WALFSettings.h"
#import "HTTPUserAgent.h"
#import "HookSafety.h"
#import "StatusDiagnostics.h"
#include "Rebind.h"

extern void WALFInstallExpiryWarningFilter(void);
extern void WALFInstallChatListBannerFilter(void);
extern void WALFInstallUpdateAlertFilter(BOOL alerts, BOOL screens);

// ---------------------------------------------------------------------------
// Process state. Everything below is written once in the constructor before
// any hook is installed, so hook callbacks only read immutable values.
// ---------------------------------------------------------------------------
static NSDictionary *hookSettings;
static BOOL enabled;
static BOOL spoofAppEnabled;
static BOOL spoofOSEnabled;
static BOOL blockExpiryEnabled;
static BOOL hideBannerEnabled;
static BOOL hideAlertsEnabled;
static BOOL hideJailbreakEnabled;
static BOOL fixCompanionSyncEnabled;
static BOOL fixMessageDeliveryEnabled;

static NSString *spoofAppVersion;
static NSString *spoofAppVersionHash;
static int appVerPrimary, appVerSecondary, appVerTertiary, appVerQuaternary;
static NSString *spoofOSVersion;
static NSString *spoofOSBuild;
static NSOperatingSystemVersion actualOS;
static NSOperatingSystemVersion targetOS;
static char selectedVersionC[32];
static char selectedBuildC[32];

static void (*hookFunction)(void *, void *, void **);
static NSString *(*originalWASystemVersion)(void);
static NSString *(*originalHTTPUserAgent)(void);
static NSString *(*originalFormatter)(NSOperatingSystemVersion);

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSString *WALFMD5HexDigest(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char result[CC_MD5_DIGEST_LENGTH];
    CC_MD5(data.bytes, (CC_LONG)data.length, result);
    NSMutableString *ret = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) [ret appendFormat:@"%02x", result[i]];
    return ret;
}
#pragma clang diagnostic pop

// ---------------------------------------------------------------------------
// Diagnostics (optional; never allocates inside hook callbacks)
// ---------------------------------------------------------------------------
static void WALFWriteStatus(void) {
    if (!walfDiagEnabled) return;
    @autoreleasepool {
        walfDiagWriting = true;
        @try {
            NSArray *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
            NSString *docs = documents.firstObject;
            NSDictionary *current = WALFReadSettingsAtPath(WALFSettingsPathForDocuments(docs));
            if (!WALFBool(current, @"StatusDiagnostics")) return;
            NSMutableArray *states = [NSMutableArray arrayWithCapacity:WALFDiagCount];
            NSMutableArray *calls = [NSMutableArray arrayWithCapacity:WALFDiagCount];
            for (unsigned i = 0; i < WALFDiagCount; i++) {
                [states addObject:@(atomic_load_explicit(&walfDiagState[i], memory_order_relaxed))];
                [calls addObject:@(atomic_load_explicit(&walfDiagCalled[i], memory_order_relaxed))];
            }
            id hostVersion = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
            if (![hostVersion isKindOfClass:NSString.class] || [hostVersion length] > 64) hostVersion = @"Unknown";
            id generation = current[@"StatusGeneration"];
            if (![generation isKindOfClass:NSString.class] || ![generation length] || [generation length] > 64)
                generation = @"legacy";
            NSDictionary *report = @{
                @"schema": @1,
                @"captured": [NSDate date],
                @"generation": generation,
                @"bundle": NSBundle.mainBundle.bundleIdentifier ?: @"Unknown",
                @"hostVersion": hostVersion,
                @"enabled": @(enabled),
                @"appVersionSpoof": spoofAppVersion ?: @"",
                @"osVersionSpoof": spoofOSVersion ?: @"",
                @"osBuildSpoof": spoofOSBuild ?: @"",
                @"states": states,
                @"calls": calls,
            };
            NSString *path = WALFStatusPathForDocuments(docs);
            if (path.length) [report writeToFile:path atomically:YES];
        } @finally {
            walfDiagWriting = false;
        }
    }
}

static void WALFScheduleStatus(void) {
    if (!walfDiagEnabled) return;
    const int seconds[] = {0, 1, 5, 20};
    for (unsigned i = 0; i < sizeof(seconds) / sizeof(seconds[0]); i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)seconds[i] * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            WALFWriteStatus();
        });
    }
    for (NSString *name in @[UIApplicationDidEnterBackgroundNotification, UIApplicationDidBecomeActiveNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            (void)note;
            WALFWriteStatus();
        }];
    }
}

// ---------------------------------------------------------------------------
// Symbol helpers
// ---------------------------------------------------------------------------
static void *WALFSharedModulesSymbol(const char *name) {
    void *target = dlsym(RTLD_DEFAULT, name);
    Dl_info info = {0};
    if (!target || !dladdr(target, &info) || !info.dli_fname) return NULL;
    const char *suffix = "/SharedModules.framework/SharedModules";
    size_t n = strlen(info.dli_fname), m = strlen(suffix);
    if (n < m || strcmp(info.dli_fname + n - m, suffix) != 0) return NULL;
    return target;
}

static void *WALFImportSymbol(const char *name) {
    return dlsym(RTLD_DEFAULT, name);
}

// Dedicated OS-deprecation functions observed in SharedModules. Resolve the
// verified B +4 veneer form used by recent builds, rejecting arbitrary thunks.
static void *WALFDeprecationTarget(const char *name) {
    void *target = dlsym(RTLD_DEFAULT, name);
    Dl_info info = {0};
    if (!target || !dladdr(target, &info) || !info.dli_fname) return NULL;
    const char *suffix = "/SharedModules.framework/SharedModules";
    size_t n = strlen(info.dli_fname), m = strlen(suffix);
    if (n < m || strcmp(info.dli_fname + n - m, suffix) != 0) return NULL;
#if defined(__aarch64__) || defined(__arm64__)
    if (!strcmp(name, "WAIsPlatformDeprecated") || !strcmp(name, "WAShouldShowPlatformDeprecationNags")) {
        const struct mach_header_64 *header = (const struct mach_header_64 *)info.dli_fbase;
        if (header->magic != MH_MAGIC_64) return NULL;
        const struct section_64 *section = getsectbynamefromheader_64(header, "__TEXT", "__text");
        if (!section || !(section->flags & S_ATTR_PURE_INSTRUCTIONS)) return NULL;
        for (uint32_t i = 0; i < _dyld_image_count(); i++) {
            if (_dyld_get_image_header(i) != (const struct mach_header *)header) continue;
            const void *start = (const void *)(section->addr + _dyld_get_image_vmaddr_slide(i));
            return (void *)WAResolveDeprecationEntry(target, start, (size_t)section->size);
        }
        return NULL;
    }
#endif
    return WAHookTargetSupported(target) ? target : NULL;
}

// Safe method lookup that also asks Swift classes to resolve dynamically
// without enumerating the runtime class list.
static Method WALFResolveMethod(Class cls, SEL selector, BOOL classMethod) {
    if (!cls) return NULL;
    Class target = classMethod ? object_getClass(cls) : cls;
    Method found = class_getInstanceMethod(target, selector);
    if (found) return found;
    SEL resolver = classMethod ? @selector(resolveClassMethod:) : @selector(resolveInstanceMethod:);
    if (!class_respondsToSelector(object_getClass(cls), resolver)) return NULL;
    @try {
        if (classMethod) [cls resolveClassMethod:selector];
        else [cls resolveInstanceMethod:selector];
    } @catch (NSException *exception) {
        return NULL;
    }
    return class_getInstanceMethod(target, selector);
}

static BOOL WALFHookSharedSymbol(const char *name, void *replacement, void **original, unsigned diagIndex) {
    void *target = WALFSharedModulesSymbol(name);
    if (!target || !hookFunction || !WAHookTargetSupported(target)) {
        WALFDiagFail(diagIndex, WALFDiagUnavailable);
        return NO;
    }
    *original = NULL;
    hookFunction(target, replacement, original);
    if (*original) {
        WALFDiagSuccess(diagIndex, WALFDiagInstalled);
        return YES;
    }
    WALFDiagFail(diagIndex, WALFDiagUnavailable);
    return NO;
}

// ---------------------------------------------------------------------------
// Generic Objective-C accessor hooks
// ---------------------------------------------------------------------------
static BOOL WALFInstallStringGetter(Class cls, SEL selector, NSString *replacement, unsigned diagIndex) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char type[64] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "@")) return NO;
    IMP original = method_getImplementation(method);
    if (!original) return NO;
    IMP hook = imp_implementationWithBlock(^id(id receiver) {
        (void)((id (*)(id, SEL))original)(receiver, selector);
        WALFDiagSeen(diagIndex);
        return replacement;
    });
    class_replaceMethod(cls, selector, hook, method_getTypeEncoding(method));
    return YES;
}

// Hooks setX:/x for an NSString property. Both accessors are validated before
// either is replaced; the replacement passes the spoofed value to the original
// setter so any internal bookkeeping still runs.
static BOOL WALFInstallStringAccessor(Class cls, NSString *field, NSString *setterName, NSString *replacement, unsigned diagIndex) {
    objc_property_t property = class_getProperty(cls, field.UTF8String);
    const char *attributes = property ? property_getAttributes(property) : NULL;
    if (!attributes || !strstr(attributes, "T@\"NSString\"")) return NO;
    SEL setter = NSSelectorFromString(setterName);
    Method method = WALFResolveMethod(cls, setter, NO);
    if (!method || method_getNumberOfArguments(method) != 3) return NO;
    char resultType[16] = {0}, argumentType[16] = {0};
    method_getReturnType(method, resultType, sizeof(resultType));
    method_getArgumentType(method, 2, argumentType, sizeof(argumentType));
    if (strcmp(resultType, "v") || strcmp(argumentType, "@")) return NO;
    SEL getter = NSSelectorFromString(field);
    Method getterMethod = WALFResolveMethod(cls, getter, NO);
    char getterType[64] = {0};
    if (getterMethod) method_getReturnType(getterMethod, getterType, sizeof(getterType));
    if (!getterMethod || method_getNumberOfArguments(getterMethod) != 2 || getterType[0] != '@' || getterType[1] != 0) return NO;
    IMP original = method_getImplementation(method);
    if (!original) return NO;
    IMP hook = imp_implementationWithBlock(^(id receiver, id value) {
        (void)value;
        WALFDiagSeen(diagIndex);
        ((void (*)(id, SEL, id))original)(receiver, setter, replacement);
    });
    class_replaceMethod(cls, setter, hook, method_getTypeEncoding(method));
    return WALFInstallStringGetter(cls, getter, replacement, diagIndex);
}

// ---------------------------------------------------------------------------
// App-version payload: WAPBClientPayload_UserAgent_AppVersion
// ---------------------------------------------------------------------------
// Protobuf uint32 fields are exposed as unsigned int ("I") in some WhatsApp
// builds and signed int ("i") in others, so accept every integer encoding.
static BOOL WALFIntEncodingSupported(const char *enc) {
    if (!enc || enc[0] == '\0' || enc[1] != '\0') return NO;
    return strchr("iIqQlLsS", enc[0]) != NULL;
}

static BOOL WALFIntEncodingIs64(const char *enc) {
    return enc[0] == 'q' || enc[0] == 'Q' || enc[0] == 'l' || enc[0] == 'L';
}

// Hook only the getter. Replacing the generated protobuf setters changed
// internal state while WhatsApp was building its client payload and crashed at
// launch; getter hooks (the approach used by WALegacy) are enough because the
// payload serializer reads the getters and are safe to call at any time.
static BOOL WALFInstallIntGetter(Class cls, NSString *getterName, int value) {
    SEL getter = NSSelectorFromString(getterName);
    Method getterMethod = WALFResolveMethod(cls, getter, NO);
    if (!getterMethod || method_getNumberOfArguments(getterMethod) != 2) return NO;
    char getterResult[16] = {0};
    method_getReturnType(getterMethod, getterResult, sizeof(getterResult));
    if (!WALFIntEncodingSupported(getterResult)) return NO;
    if (WALFIntEncodingIs64(getterResult)) {
        class_replaceMethod(cls, getter, imp_implementationWithBlock(^long long(id receiver) {
            (void)receiver;
            WALFDiagSeen(WALFDiagAppPayload);
            return (long long)value;
        }), method_getTypeEncoding(getterMethod));
    } else {
        class_replaceMethod(cls, getter, imp_implementationWithBlock(^int(id receiver) {
            (void)receiver;
            WALFDiagSeen(WALFDiagAppPayload);
            return value;
        }), method_getTypeEncoding(getterMethod));
    }
    return YES;
}

// SharedModules build identity functions. These are plain C exports patched
// in place with MSHookFunction after checking for unsupported branch stubs.
static NSString *WALFBuildVersion(void *unused1, void *unused2) {
    (void)unused1;
    (void)unused2;
    WALFDiagSeen(WALFDiagAppFunctions);
    return spoofAppVersion;
}
static NSString *WALFBuildHash(void) {
    WALFDiagSeen(WALFDiagAppFunctions);
    return spoofAppVersionHash;
}
static NSDate *WALFBuildDate(void) {
    WALFDiagSeen(WALFDiagAppFunctions);
    return [NSDate date];
}

static void WALFInstallBuildIdentityHooks(void) {
    static void *origBuildVersion, *origBuildHash, *origBuildDate;
    static BOOL versionDone, hashDone, dateDone;
    if (!versionDone)
        versionDone = WALFHookSharedSymbol("WABuildVersion", (void *)WALFBuildVersion, &origBuildVersion, WALFDiagAppFunctions);
    if (!hashDone)
        hashDone = WALFHookSharedSymbol("WABuildHash", (void *)WALFBuildHash, &origBuildHash, WALFDiagAppFunctions);
    if (!dateDone)
        dateDone = WALFHookSharedSymbol("WABuildDate", (void *)WALFBuildDate, &origBuildDate, WALFDiagAppFunctions);
}

static void WALFInstallAppVersionHooks(void) {
    Class cls = NSClassFromString(@"WAPBClientPayload_UserAgent_AppVersion");
    if (!cls) {
        WALFDiagSet(WALFDiagAppPayload, WALFDiagNoClass);
    } else {
        BOOL installed = WALFInstallIntGetter(cls, @"primary", appVerPrimary);
        installed |= WALFInstallIntGetter(cls, @"secondary", appVerSecondary);
        installed |= WALFInstallIntGetter(cls, @"tertiary", appVerTertiary);
        installed |= WALFInstallIntGetter(cls, @"quaternary", appVerQuaternary);

        if (installed) {
            WALFDiagSuccess(WALFDiagAppPayload, WALFDiagInstalled);
        } else {
            WALFDiagFail(WALFDiagAppPayload, WALFDiagMismatch);
        }
    }
    WALFInstallBuildIdentityHooks();
}

// ---------------------------------------------------------------------------
// Outgoing message reporting token (WAMsgFix approach)
// ---------------------------------------------------------------------------
// WhatsApp attaches a reporting token to outgoing texts, photos, videos and
// voice notes. AB property 8860 (rt_sender_reporting_token_version, default 1)
// selects the token version; version 1 can leave ordinary messages stuck on
// one tick. Raising only key 8860 to at least 2 fixes delivery without
// removing the token. Pattern from WAMsgFix 1.0.1 by 551UK (MIT); see
// THIRD_PARTY_LICENSES.md.
#define WALF_REPORTING_TOKEN_VERSION_KEY @"8860"
#define WALF_MIN_REPORTING_TOKEN_VERSION 2L

static BOOL walfMessageDeliveryInstalled;
static long (*walfOriginalIntegerForKey)(id, SEL, id, long);

static long WALFIntegerForKey(id self, SEL _cmd, id key, long fallback) {
    long value = walfOriginalIntegerForKey ? walfOriginalIntegerForKey(self, _cmd, key, fallback) : fallback;
    if ([key isKindOfClass:NSString.class] && [key isEqualToString:WALF_REPORTING_TOKEN_VERSION_KEY]) {
        WALFDiagSeen(WALFDiagMessageDelivery);
        if (value < WALF_MIN_REPORTING_TOKEN_VERSION) return WALF_MIN_REPORTING_TOKEN_VERSION;
    }
    return value;
}

// Exact method only (no class-list enumeration). A missing property class is
// retried by WALFScheduleMessageDeliveryHook; a found method with an
// unexpected signature is skipped and reported as a mismatch.
static void WALFInstallMessageDeliveryHook(void) {
    if (!fixMessageDeliveryEnabled || walfMessageDeliveryInstalled) return;
    Class cls = NSClassFromString(@"WAABProperties");
    if (!cls) return;
    SEL selector = NSSelectorFromString(@"integerForKey:defaultValue:");
    Method method = WALFResolveMethod(cls, selector, NO);
    if (!method) return;
    if (method_getNumberOfArguments(method) != 4) {
        WALFDiagFail(WALFDiagMessageDelivery, WALFDiagMismatch);
        return;
    }
    char returnType[16] = {0}, keyType[16] = {0}, fallbackType[16] = {0};
    method_getReturnType(method, returnType, sizeof(returnType));
    method_getArgumentType(method, 2, keyType, sizeof(keyType));
    method_getArgumentType(method, 3, fallbackType, sizeof(fallbackType));
    if (strcmp(returnType, "q") != 0 || keyType[0] != '@' || fallbackType[0] != 'q') {
        WALFDiagFail(WALFDiagMessageDelivery, WALFDiagMismatch);
        return;
    }
    IMP original = method_getImplementation(method);
    if (!original) {
        WALFDiagFail(WALFDiagMessageDelivery, WALFDiagUnavailable);
        return;
    }
    // Another tweak (for example WAMsgFix itself) may already be installed at
    // this exact method. Wrapping is still safe when the signature matches.
    if (original != (IMP)WALFIntegerForKey) {
        walfOriginalIntegerForKey = (long (*)(id, SEL, id, long))original;
        class_replaceMethod(cls, selector, (IMP)WALFIntegerForKey, method_getTypeEncoding(method));
    }
    walfMessageDeliveryInstalled = YES;
    WALFDiagSuccess(WALFDiagMessageDelivery, WALFDiagInstalled);
}

static void WALFScheduleMessageDeliveryHook(void) {
    if (!fixMessageDeliveryEnabled) return;
    // Match WAMsgFix's post-launch timing so launch stays clean. The class is
    // normally available by 200 ms; later attempts only handle slow loads.
    static const int delaysMs[] = {200, 500, 1000, 2000, 4000};
    for (unsigned i = 0; i < sizeof(delaysMs) / sizeof(delaysMs[0]); i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delaysMs[i] * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
            if (!fixMessageDeliveryEnabled || walfMessageDeliveryInstalled) return;
            WALFInstallMessageDeliveryHook();
            if (!walfMessageDeliveryInstalled && i + 1 == sizeof(delaysMs) / sizeof(delaysMs[0])) {
                // The class was never found: report "Class missing". If the
                // class exists but the selector is absent, report mismatch.
                Class cls = NSClassFromString(@"WAABProperties");
                if (cls) WALFDiagFail(WALFDiagMessageDelivery, WALFDiagMismatch);
                else WALFDiagFail(WALFDiagMessageDelivery, WALFDiagNoClass);
            }
        });
    }
}

// Local Info.plist version spoof. Some in-app "device no longer supported"
// checks read CFBundleShortVersionString / CFBundleVersion from the main
// bundle instead of the version sent in the client payload, which can make
// sending messages fail even though the server-facing version is spoofed.
// Only the main bundle is matched, and its pointers are cached before the
// hooks are installed so the hooks never call back into NSBundle/CFBundle.
static NSString *walfBundleSpoofVersion;
static NSBundle *walfMainBundle;
static void *walfOriginalBundleInfoKey;
static void *walfOriginalBundleInfoDict;

static NSString *WALFBundleSpoofValue(NSString *key) {
    if (!spoofAppEnabled || !walfBundleSpoofVersion || ![key isKindOfClass:NSString.class]) return nil;
    if ([key isEqualToString:@"CFBundleShortVersionString"] || [key isEqualToString:@"CFBundleVersion"])
        return walfBundleSpoofVersion;
    return nil;
}

static id WALFBundleInfoKey(id self, SEL _cmd, NSString *key) {
    if (spoofAppEnabled && self && self == walfMainBundle) {
        NSString *value = WALFBundleSpoofValue(key);
        if (value) return value;
    }
    return ((id (*)(id, SEL, id))walfOriginalBundleInfoKey)(self, _cmd, key);
}

static NSDictionary *WALFBundleInfoDictionary(id self, SEL _cmd) {
    NSDictionary *result = ((NSDictionary *(*)(id, SEL))walfOriginalBundleInfoDict)(self, _cmd);
    if (spoofAppEnabled && self && self == walfMainBundle && walfBundleSpoofVersion) {
        NSMutableDictionary *copy = [NSMutableDictionary dictionaryWithDictionary:result ?: @{}];
        copy[@"CFBundleShortVersionString"] = walfBundleSpoofVersion;
        copy[@"CFBundleVersion"] = walfBundleSpoofVersion;
        return [copy copy];
    }
    return result;
}

static void WALFInstallBundleVersionHooks(void) {
    if (!spoofAppEnabled || !spoofAppVersion) return;
    NSArray<NSString *> *parts = [spoofAppVersion componentsSeparatedByString:@"."];
    if (parts.count == 4)
        walfBundleSpoofVersion = [[NSString stringWithFormat:@"%@.%@.%@", parts[1], parts[2], parts[3]] copy];
    else
        walfBundleSpoofVersion = [spoofAppVersion copy];

    // Resolve the main bundle before installing the hooks so they only compare
    // against a cached pointer and cannot recurse through NSBundle.
    walfMainBundle = [NSBundle mainBundle];

    Method infoKey = class_getInstanceMethod(NSBundle.class, @selector(objectForInfoDictionaryKey:));
    if (infoKey && method_getNumberOfArguments(infoKey) == 3) {
        IMP original = method_getImplementation(infoKey);
        if (original) {
            walfOriginalBundleInfoKey = (void *)original;
            class_replaceMethod(NSBundle.class, @selector(objectForInfoDictionaryKey:),
                                (IMP)WALFBundleInfoKey, method_getTypeEncoding(infoKey));
        }
    }
    Method dict = class_getInstanceMethod(NSBundle.class, @selector(infoDictionary));
    if (dict && method_getNumberOfArguments(dict) == 2) {
        char type[16] = {0};
        method_getReturnType(dict, type, sizeof(type));
        IMP original = method_getImplementation(dict);
        if (original && type[0] == '@') {
            walfOriginalBundleInfoDict = (void *)original;
            class_replaceMethod(NSBundle.class, @selector(infoDictionary),
                                (IMP)WALFBundleInfoDictionary, method_getTypeEncoding(dict));
        }
    }
}

static BOOL WALFReturnTrue(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return YES;
}

// Axolotl / fckzck keep local notifications enabled for compatibility.
static void WALFInstallLocalNotificationHook(void) {
    Class cls = NSClassFromString(@"WAMessage");
    if (!cls) return;
    SEL sel = NSSelectorFromString(@"needsLocalNotification");
    Method method = WALFResolveMethod(cls, sel, NO);
    if (!method || method_getNumberOfArguments(method) != 2) return;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "B") && strcmp(type, "c")) return;
    class_replaceMethod(cls, sel, (IMP)WALFReturnTrue, method_getTypeEncoding(method));
}

// ---------------------------------------------------------------------------
// Build expiry
// ---------------------------------------------------------------------------
static NSDate *WALFAppExpirationDate(void) {
    WALFDiagSeen(WALFDiagExpiry);
    return [NSDate dateWithTimeIntervalSinceNow:31536000];
}

static void WALFIgnoreServerExpiry(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
}
static BOOL WALFBuildNotExpired(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return NO;
}

// Private build-expiry methods are optional and checked before replacement.
// class_replaceMethod adds a class-local override for inherited methods.
static void WALFInstallBuildExpiryHooks(void) {
    NSString *classes[] = {
        @"WhatsAppAppDelegate",
        @"WARootViewControllerInitializationManager",
        @"WARootViewControllerInitializationManager",
        @"WARootViewController",
        @"WhatsAppAppDelegate",
        @"WARootViewController"
    };
    const char *selectors[] = {
        "setBuildExpiredByServer", "setBuildExpiredByServer", "isBuildExpired",
        "isBuildExpired", "isBuildExpired", "expireBuild"
    };
    for (NSUInteger i = 0; i < 6; i++) {
        Class cls = NSClassFromString(classes[i]);
        SEL sel = sel_registerName(selectors[i]);
        Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
        if (!cls || !method || method_getNumberOfArguments(method) != 2) continue;
        char result[16] = {0};
        method_getReturnType(method, result, sizeof(result));
        BOOL returnsVoid = i < 2 || i == 5;
        // ARM64 BOOL is B; older Objective-C declarations may use signed char c.
        if (returnsVoid ? strcmp(result, "v") != 0 : (strcmp(result, "B") != 0 && strcmp(result, "c") != 0)) continue;
        IMP replacement = returnsVoid ? (IMP)WALFIgnoreServerExpiry : (IMP)WALFBuildNotExpired;
        class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(method));
        if (class_getMethodImplementation(cls, sel) == replacement)
            WALFDiagSuccess(WALFDiagExpiry, WALFDiagInstalled);
    }
}

// Hide a server-provided app expiry date stored in NSUserDefaults.
static void WALFInstallStoredExpiryFilter(void) {
    SEL read = @selector(objectForKey:);
    Method method = class_getInstanceMethod(NSUserDefaults.class, read);
    if (!method) return;
    IMP original = method_getImplementation(method);
    if (!original) return;
    IMP filtered = imp_implementationWithBlock(^id(NSUserDefaults *defaults, NSString *key) {
        if ([key isKindOfClass:NSString.class] && [key isEqualToString:@"appExpirationDeviceDateFromServer"]) return nil;
        return ((id (*)(id, SEL, id))original)(defaults, read, key);
    });
    class_replaceMethod(NSUserDefaults.class, read, filtered, method_getTypeEncoding(method));
    WALFDiagSuccess(WALFDiagExpiry, WALFDiagInstalled);
}

// ---------------------------------------------------------------------------
// OS deprecation helpers in SharedModules
// ---------------------------------------------------------------------------
static BOOL WALFDeprecationFalse(void) { return NO; }
static NSDate *WALFDeprecationFutureDate(void) {
    WALFDiagSeen(WALFDiagOSFunctions);
    return [NSDate dateWithTimeIntervalSinceNow:31536000];
}

// Import-slot rebinding for the deprecation helpers. Rebinding only changes
// calls made from images inside WhatsApp.app; no inline patch is required.
static void WALFInstallDeprecationImports(void) {
    const char *names[] = {
        "WAIsPlatformDeprecated", "WAShouldShowPlatformDeprecationNags",
        "WADeprecatedPlatformCutOffDate", "WAIsAfterDeprecatedPlatformCutoffDate"
    };
    void *targets[4] = {0};
    for (NSUInteger i = 0; i < 4; i++) targets[i] = WALFImportSymbol(names[i]);
    struct wa_rebinding bindings[4];
    size_t count = 0;
    for (NSUInteger i = 0; i < 4; i++) {
        if (!targets[i]) continue;
        // A date-returning export must never share an implementation with a boolean one.
        BOOL unsafe = NO;
        for (NSUInteger j = 0; j < 4; j++)
            if (j != i && targets[j] == targets[i] && ((i == 2) != (j == 2))) unsafe = YES;
        if (unsafe) continue;
        bindings[count++] = (struct wa_rebinding){names[i], i == 2 ? (void *)WALFDeprecationFutureDate : (void *)WALFDeprecationFalse};
    }
    if (!count) return;
    int result = wa_rebind_symbols(bindings, count);
    if (result == 0) WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagRegistered);
    else WALFDiagFail(WALFDiagOSFunctions, WALFDiagUnavailable);
}

// Inline hooks for the same deprecation helpers. Boolean exports can alias
// one implementation, so install each unique target only once.
static void WALFInstallDeprecationHooks(void) {
    if (!hookFunction) return;
    const char *names[] = {
        "WAIsPlatformDeprecated", "WAShouldShowPlatformDeprecationNags",
        "WADeprecatedPlatformCutOffDate", "WAIsAfterDeprecatedPlatformCutoffDate"
    };
    void *targets[4] = {0};
    static void *originals[4] = {0};
    for (NSUInteger i = 0; i < 4; i++) targets[i] = WALFDeprecationTarget(names[i]);
    for (NSUInteger i = 0; i < 4; i++) {
        if (!targets[i]) continue;
        BOOL unsafe = NO;
        for (NSUInteger j = 0; j < 4; j++)
            if (j != i && targets[j] == targets[i] && ((i == 2) != (j == 2))) unsafe = YES;
        if (unsafe) continue;
        BOOL duplicate = NO;
        for (NSUInteger j = 0; j < i; j++)
            if (targets[j] == targets[i]) duplicate = YES;
        if (duplicate) continue;
        void *replacement = i == 2 ? (void *)WALFDeprecationFutureDate : (void *)WALFDeprecationFalse;
        hookFunction(targets[i], replacement, &originals[i]);
        if (originals[i]) WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagInstalled);
    }
}

// ---------------------------------------------------------------------------
// OS version payload: WAPBClientPayload_UserAgent osVersion / osBuildNumber
// ---------------------------------------------------------------------------
static void WALFInstallOSPayloadHooks(void) {
    Class cls = NSClassFromString(@"WAPBClientPayload_UserAgent");
    if (!cls) {
        WALFDiagSet(WALFDiagOSPayload, WALFDiagNoClass);
        return;
    }
    BOOL installed = WALFInstallStringAccessor(cls, @"osVersion", @"setOsVersion:", spoofOSVersion, WALFDiagOSPayload);
    installed |= WALFInstallStringAccessor(cls, @"osBuildNumber", @"setOsBuildNumber:", spoofOSBuild, WALFDiagOSPayload);
    if (installed) WALFDiagSuccess(WALFDiagOSPayload, WALFDiagInstalled);
    else WALFDiagFail(WALFDiagOSPayload, WALFDiagMismatch);
}

// ---------------------------------------------------------------------------
// sysctlbyname / sysctl (no Objective-C, allocation or lazy init in callbacks)
// ---------------------------------------------------------------------------
static int WALFRespond(const char *value, void *out, size_t *size) {
    if (!size) {
        errno = EFAULT;
        return -1;
    }
    size_t required = strlen(value) + 1;
    if (!out) {
        *size = required;
        return 0;
    }
    size_t copied = MIN(*size, required);
    memcpy(out, value, copied);
    *size = copied;
    if (copied < required) {
        errno = ENOMEM;
        return -1;
    }
    return 0;
}

static int (*originalByName)(const char *, void *, size_t *, void *, size_t);

static int WALFByName(const char *name, void *out, size_t *size, void *in, size_t inSize) {
    if (name && !in && !inSize) {
        if (!strcmp(name, "kern.osproductversion")) {
            WALFDiagSeen(WALFDiagOSLocal);
            return WALFRespond(selectedVersionC, out, size);
        }
        if (!strcmp(name, "kern.iossupportversion")) {
            WALFDiagSeen(WALFDiagOSLocal);
            return WALFRespond(selectedVersionC, out, size);
        }
        if (!strcmp(name, "kern.osversion")) {
            WALFDiagSeen(WALFDiagOSLocal);
            return WALFRespond(selectedBuildC, out, size);
        }
    }
    if (originalByName) return originalByName(name, out, size, in, inSize);
    errno = ENOSYS;
    return -1;
}

static void WALFInstallByName(void) {
    originalByName = dlsym(RTLD_NEXT, "sysctlbyname");
    if (!originalByName || originalByName == WALFByName) {
        originalByName = NULL;
        WALFDiagFail(WALFDiagOSLocal, WALFDiagUnavailable);
        return;
    }
    struct wa_rebinding binding = {"sysctlbyname", (void *)WALFByName};
    if (wa_rebind_symbols(&binding, 1) == 0) WALFDiagSuccess(WALFDiagOSLocal, WALFDiagRegistered);
    else WALFDiagFail(WALFDiagOSLocal, WALFDiagUnavailable);
}

// Match only resolved, read-only kernel queries from app import slots.
typedef struct {
    int path[CTL_MAXNAME];
    size_t count;
    const char *value;
} WALFVersionQuery;

static WALFVersionQuery queries[3];
static int (*systemQuery)(int *, unsigned int, void *, size_t *, void *, size_t);

static int WALFQueryVersion(int *path, unsigned int count, void *out, size_t *size, void *input, size_t length) {
    if (path && count && count <= CTL_MAXNAME && !input && !length) {
        for (unsigned i = 0; i < 3; i++) {
            const WALFVersionQuery *q = &queries[i];
            if (q->count == count && !memcmp(q->path, path, count * sizeof(int))) {
                WALFDiagSeen(WALFDiagOSLocal);
                return WALFRespond(q->value, out, size);
            }
        }
    }
    if (systemQuery) return systemQuery(path, count, out, size, input, length);
    errno = ENOSYS;
    return -1;
}

static void WALFInstallVersionQueries(void) {
    const char *names[] = {"kern.osproductversion", "kern.iossupportversion", "kern.osversion"};
    systemQuery = dlsym(RTLD_NEXT, "sysctl");
    if (!systemQuery || systemQuery == WALFQueryVersion) return;
    BOOL found = NO;
    for (unsigned i = 0; i < 3; i++) {
        size_t count = CTL_MAXNAME;
        if (sysctlnametomib(names[i], queries[i].path, &count) || !count || count > CTL_MAXNAME) continue;
        queries[i].value = i == 2 ? selectedBuildC : selectedVersionC;
        queries[i].count = count;
        found = YES;
    }
    if (!found) return;
    struct wa_rebinding binding = {"sysctl", (void *)WALFQueryVersion};
    if (wa_rebind_symbols(&binding, 1) == 0) WALFDiagSuccess(WALFDiagOSLocal, WALFDiagRegistered);
    else WALFDiagFail(WALFDiagOSLocal, WALFDiagUnavailable);
}

// ---------------------------------------------------------------------------
// SystemVersion.plist readers
// ---------------------------------------------------------------------------
static id WALFVersionDictionary(id result, id location) {
    if (!spoofOSEnabled || ![result isKindOfClass:NSDictionary.class]) return result;
    if ([location isKindOfClass:NSURL.class]) {
        if (![location isFileURL] || [[location host] length]) return result;
        location = [location path];
    }
    if (![location isKindOfClass:NSString.class] ||
        (![location isEqualToString:@"/System/Library/CoreServices/SystemVersion.plist"] &&
         ![location isEqualToString:@"/System/Library/CoreServices//SystemVersion.plist"]) ||
        ![result[@"ProductVersion"] isKindOfClass:NSString.class] ||
        ![result[@"ProductBuildVersion"] isKindOfClass:NSString.class]) return result;
    NSMutableDictionary *pair = [NSMutableDictionary dictionaryWithDictionary:result];
    pair[@"ProductVersion"] = spoofOSVersion;
    pair[@"ProductBuildVersion"] = spoofOSBuild;
    return [result isKindOfClass:NSMutableDictionary.class] ? pair : [NSDictionary dictionaryWithDictionary:pair];
}

static BOOL WALFInstallVersionDictionary(Class cls, SEL sel) {
    Class meta = object_getClass(cls);
    Method m = class_getInstanceMethod(meta, sel);
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char type[32] = {0};
    method_getReturnType(m, type, sizeof(type));
    if (strcmp(type, "@")) return NO;
    method_getArgumentType(m, 2, type, sizeof(type));
    if (strcmp(type, "@")) return NO;
    IMP original = method_getImplementation(m);
    if (!original) return NO;
    IMP replacement = imp_implementationWithBlock(^id(id receiver, id location) {
        id result = ((id (*)(id, SEL, id))original)(receiver, sel, location);
        WALFDiagSeen(WALFDiagOSLocal);
        return WALFVersionDictionary(result, location);
    });
    class_replaceMethod(meta, sel, replacement, method_getTypeEncoding(m));
    return YES;
}

// Immutable after installation. Each reader has an independent file position.
static FILE *(*originalVersionRead)(const char *, const char *);
static const unsigned char *plistBytes;
static size_t plistSize;

static int WALFReadVersionBytes(void *cursor, char *out, int count) {
    size_t *offset = cursor;
    if (count <= 0 || *offset >= plistSize) return 0;
    size_t amount = MIN((size_t)count, plistSize - *offset);
    memcpy(out, plistBytes + *offset, amount);
    *offset += amount;
    return (int)amount;
}

static fpos_t WALFSeekVersionBytes(void *cursor, fpos_t delta, int origin) {
    size_t *offset = cursor;
    fpos_t base;
    switch (origin) {
        case SEEK_SET: base = 0; break;
        case SEEK_CUR: base = (fpos_t)*offset; break;
        case SEEK_END: base = (fpos_t)plistSize; break;
        default: errno = EINVAL; return -1;
    }
    fpos_t position;
    if (__builtin_add_overflow(base, delta, &position) || position < 0) {
        errno = EINVAL;
        return -1;
    }
    *offset = (size_t)position;
    return position;
}

static int WALFCloseVersionBytes(void *cursor) { free(cursor); return 0; }

static FILE *WALFVersionRead(const char *path, const char *mode) {
    if (plistBytes && path && mode && (!strcmp(mode, "r") || !strcmp(mode, "rb")) &&
        (!strcmp(path, "/System/Library/CoreServices/SystemVersion.plist") ||
         !strcmp(path, "/System/Library/CoreServices//SystemVersion.plist"))) {
        size_t *cursor = calloc(1, sizeof(*cursor));
        if (cursor) {
            FILE *reader = funopen(cursor, WALFReadVersionBytes, NULL, WALFSeekVersionBytes, WALFCloseVersionBytes);
            if (reader) {
                WALFDiagSeen(WALFDiagOSLocal);
                return reader;
            }
            free(cursor);
        }
    }
    return originalVersionRead(path, mode);
}

static NSData *WALFVersionFileData(NSData *source) {
    if (!source.length || source.length > 1024 * 1024) return nil;
    NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
    id raw = [NSPropertyListSerialization propertyListWithData:source options:NSPropertyListImmutable format:&format error:NULL];
    id updated = WALFVersionDictionary(raw, @"/System/Library/CoreServices/SystemVersion.plist");
    if (updated == raw || (format != NSPropertyListXMLFormat_v1_0 && format != NSPropertyListBinaryFormat_v1_0)) return nil;
    return [NSPropertyListSerialization dataWithPropertyList:updated format:format options:0 error:NULL];
}

static CFReadStreamRef (*originalVersionStream)(CFAllocatorRef, CFURLRef);
static CFURLRef systemVersionURL;

static CFReadStreamRef WALFScopedVersionStream(CFAllocatorRef allocator, CFURLRef url) {
    // No filesystem operations, Foundation parsing or URL construction in this callback.
    if (url && systemVersionURL && plistBytes && CFEqual(url, systemVersionURL)) {
        CFReadStreamRef reader = CFReadStreamCreateWithBytesNoCopy(allocator, plistBytes, (CFIndex)plistSize, kCFAllocatorNull);
        if (reader) {
            WALFDiagSeen(WALFDiagOSLocal);
            return reader;
        }
    }
    return originalVersionStream(allocator, url);
}

static void WALFInstallVersionReaders(void) {
    NSString *path = @"/System/Library/CoreServices/SystemVersion.plist";
    NSData *data = WALFVersionFileData([NSData dataWithContentsOfFile:path]);
    if (!data.length) return;
    // A single process-lifetime copy backs independent readers and survives autorelease.
    unsigned char *bytes = malloc(data.length);
    if (!bytes) return;
    memcpy(bytes, data.bytes, data.length);
    plistSize = data.length;
    plistBytes = bytes;
    struct wa_rebinding bindings[5];
    size_t count = 0;
    originalVersionRead = dlsym(RTLD_NEXT, "fopen");
    if (originalVersionRead && originalVersionRead != WALFVersionRead) {
        bindings[count++] = (struct wa_rebinding){"fopen", (void *)WALFVersionRead, ""};
        bindings[count++] = (struct wa_rebinding){"fopen", (void *)WALFVersionRead, "/SharedModules.framework/SharedModules"};
        bindings[count++] = (struct wa_rebinding){"fopen$DARWIN_EXTSN", (void *)WALFVersionRead, ""};
        bindings[count++] = (struct wa_rebinding){"fopen$DARWIN_EXTSN", (void *)WALFVersionRead, "/SharedModules.framework/SharedModules"};
    }
    originalVersionStream = dlsym(RTLD_NEXT, "CFReadStreamCreateWithFile");
    systemVersionURL = CFURLCreateWithFileSystemPath(NULL, CFSTR("/System/Library/CoreServices/SystemVersion.plist"), kCFURLPOSIXPathStyle, false);
    if (systemVersionURL && originalVersionStream && originalVersionStream != WALFScopedVersionStream)
        bindings[count++] = (struct wa_rebinding){"CFReadStreamCreateWithFile", (void *)WALFScopedVersionStream, "/SharedModules.framework/SharedModules"};
    if (count && wa_rebind_symbols(bindings, count) == 0)
        WALFDiagSuccess(WALFDiagOSLocal, WALFDiagRegistered);
    else
        WALFDiagFail(WALFDiagOSLocal, WALFDiagUnavailable);
}

// ---------------------------------------------------------------------------
// Local OS queries: UIDevice, NSProcessInfo
// ---------------------------------------------------------------------------
static void WALFInstallLocalOSQueries(void) {
    if (WALFInstallStringGetter(UIDevice.class, @selector(systemVersion), spoofOSVersion, WALFDiagOSLocal)) {
        WALFDiagSuccess(WALFDiagOSLocal, WALFDiagInstalled);
    } else {
        WALFDiagFail(WALFDiagOSLocal, WALFDiagMismatch);
    }

    Method versionMethod = class_getInstanceMethod(NSProcessInfo.class, @selector(operatingSystemVersion));
    if (versionMethod) {
        IMP original = method_getImplementation(versionMethod);
        class_replaceMethod(NSProcessInfo.class, @selector(operatingSystemVersion),
            imp_implementationWithBlock(^NSOperatingSystemVersion(id receiver) {
                if (!spoofOSEnabled) {
                    return ((NSOperatingSystemVersion (*)(id, SEL))original)(receiver, @selector(operatingSystemVersion));
                }
                WALFDiagSeen(WALFDiagOSLocal);
                return targetOS;
            }), method_getTypeEncoding(versionMethod));
        WALFDiagSuccess(WALFDiagOSLocal, WALFDiagInstalled);
    }
    // This is the check WhatsApp (and most apps) use to gate features such as
    // "companion device" mode behind a minimum iOS version. It must answer
    // from the spoofed target, otherwise an iOS 14 device still fails an
    // "at least iOS 15.5" test even though systemVersion is spoofed.
    Method checkMethod = class_getInstanceMethod(NSProcessInfo.class, @selector(isOperatingSystemAtLeastVersion:));
    if (checkMethod) {
        class_replaceMethod(NSProcessInfo.class, @selector(isOperatingSystemAtLeastVersion:),
            imp_implementationWithBlock(^BOOL(id receiver, NSOperatingSystemVersion query) {
                (void)receiver;
                NSOperatingSystemVersion reference = spoofOSEnabled ? targetOS : actualOS;
                if (reference.majorVersion != query.majorVersion) return reference.majorVersion > query.majorVersion;
                if (reference.minorVersion != query.minorVersion) return reference.minorVersion > query.minorVersion;
                return reference.patchVersion >= query.patchVersion;
            }), method_getTypeEncoding(checkMethod));
    }

    // "Version 15.8.8 (Build 19H422)"-style string used by some diagnostics.
    SEL stringSel = @selector(operatingSystemVersionString);
    Method stringMethod = class_getInstanceMethod(NSProcessInfo.class, stringSel);
    if (stringMethod) {
        IMP original = method_getImplementation(stringMethod);
        class_replaceMethod(NSProcessInfo.class, stringSel,
            imp_implementationWithBlock(^NSString *(id receiver) {
                if (!spoofOSEnabled) return ((NSString *(*)(id, SEL))original)(receiver, stringSel);
                return [NSString stringWithFormat:@"Version %@ (Build %@)", spoofOSVersion, spoofOSBuild];
            }), method_getTypeEncoding(stringMethod));
    }
}

// ---------------------------------------------------------------------------
// MobileGestalt: ProductVersion / ProductBuildVersion
// ---------------------------------------------------------------------------
typedef CFTypeRef (*WALFMGGetStringAnswerFn)(CFStringRef);
static WALFMGGetStringAnswerFn originalMGGetStringAnswer;

static CFTypeRef WALFMGGetStringAnswer(CFStringRef key) {
    if (key && spoofOSEnabled) {
        if (CFEqual(key, CFSTR("ProductVersion"))) {
            WALFDiagSeen(WALFDiagOSLocal);
            return (__bridge CFTypeRef)spoofOSVersion;
        }
        if (CFEqual(key, CFSTR("ProductBuildVersion"))) {
            WALFDiagSeen(WALFDiagOSLocal);
            return (__bridge CFTypeRef)spoofOSBuild;
        }
    }
    return originalMGGetStringAnswer ? originalMGGetStringAnswer(key) : NULL;
}

static void WALFInstallMobileGestaltHooks(void) {
    if (!hookFunction || !spoofOSEnabled) return;
    void *target = dlsym(RTLD_DEFAULT, "MGGetStringAnswer");
    if (!target) return;
    hookFunction(target, (void *)WALFMGGetStringAnswer, (void **)&originalMGGetStringAnswer);
}

// ---------------------------------------------------------------------------
// SharedModules OS reporting and HTTP User-Agent rewrite
// ---------------------------------------------------------------------------
static NSString *WALFReportedWASystemVersion(void) {
    WALFDiagSeen(WALFDiagOSFunctions);
    return spoofOSVersion;
}
static NSString *WALFReportedVersionImport(void) {
    WALFDiagSeen(WALFDiagOSFunctions);
    return spoofOSVersion;
}
static NSString *WALFReportedMetaVersion(void) {
    WALFDiagSeen(WALFDiagOSFunctions);
    return spoofOSVersion;
}

static NSString *WALFFormatInstalledVersion(NSOperatingSystemVersion input) {
    WALFDiagSeen(WALFDiagOSFunctions);
    if (input.majorVersion == actualOS.majorVersion && input.minorVersion == actualOS.minorVersion &&
        input.patchVersion == actualOS.patchVersion)
        return spoofOSVersion;
    return originalFormatter ? originalFormatter(input) : nil;
}

static BOOL WALFMatchesInstalledOS(NSString *current) {
    if (![current isKindOfClass:NSString.class]) return NO;
    NSString *shortOS = [NSString stringWithFormat:@"%ld.%ld", (long)actualOS.majorVersion, (long)actualOS.minorVersion];
    NSString *fullOS = [shortOS stringByAppendingFormat:@".%ld", (long)actualOS.patchVersion];
    return [current isEqual:shortOS] || [current isEqual:fullOS];
}

// Rewrites WhatsApp ("iOS/<ver>") and Facebook/Tigon ("FBSV/<ver>;") tokens.
static id WALFAdjustedFields(id agent, BOOL whatsapp, BOOL facebook) {
    if (![agent isKindOfClass:NSString.class] || [agent length] > 4096) return agent;
    NSString *text = whatsapp ? WALFUserAgentWithSpoof(agent, spoofOSEnabled ? spoofOSVersion : nil,
                                                       spoofAppEnabled ? spoofAppVersion : nil) : agent;
    if (!facebook || !spoofOSEnabled || !spoofOSVersion.length) return text;
    NSRange marker = [text rangeOfString:@"FBSV/"];
    if (marker.location == NSNotFound) return text;
    if ([text rangeOfString:@"[FB"].location == NSNotFound || ![text hasSuffix:@"]"] ||
        marker.location != [text rangeOfString:@"FBSV/" options:NSBackwardsSearch].location) return text;
    NSRange field = [text rangeOfString:@"(?<=;FBSV/)[0-9]+(\\.[0-9]+){1,2}(?=;|\\])"
                                  options:NSRegularExpressionSearch range:NSMakeRange(0, text.length - 1)];
    if (field.location == NSNotFound) return text;
    NSString *current = [text substringWithRange:field];
    if (!WALFMatchesInstalledOS(current) || [current isEqual:spoofOSVersion]) return text;
    return [text stringByReplacingCharactersInRange:field withString:spoofOSVersion];
}

static id WALFAdjustedAgent(id agent) {
    WALFDiagSeen(WALFDiagOSFunctions);
    return WALFAdjustedFields(agent, YES, YES);
}

// Export called by app images that import WABuildHTTPUserAgentString.
// originalHTTPUserAgent points at the real SharedModules implementation.
static NSString *WALFReportedHTTPUserAgent(void) {
    NSString *agent = originalHTTPUserAgent ? originalHTTPUserAgent() : nil;
    if (![agent isKindOfClass:NSString.class] || [agent length] > 4096) return agent;
    return WALFAdjustedAgent(agent);
}

static void WALFInstallHTTPUserAgentImport(void) {
    if (!spoofOSEnabled && !spoofAppEnabled) return;
    void *target = WALFSharedModulesSymbol("WABuildHTTPUserAgentString");
    if (!target || target == (void *)WALFReportedHTTPUserAgent) return;
    originalHTTPUserAgent = (NSString *(*)(void))target;
    struct wa_rebinding binding = {"WABuildHTTPUserAgentString", (void *)WALFReportedHTTPUserAgent};
    if (wa_rebind_symbols(&binding, 1) == 0) WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagRegistered);
    else WALFDiagFail(WALFDiagOSFunctions, WALFDiagUnavailable);
}

static void WALFInstallInternalVersionImport(void) {
    if (!WALFSharedModulesSymbol("WASystemVersion")) return;
    struct wa_rebinding binding = {"WASystemVersion", (void *)WALFReportedVersionImport};
    if (wa_rebind_symbols(&binding, 1) == 0) WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagRegistered);
    else WALFDiagFail(WALFDiagOSFunctions, WALFDiagUnavailable);
}

static void WALFInstallAgentMethod(NSString *name, NSString *methodName, BOOL classMethod) {
    Class cls = NSClassFromString(name);
    if (!cls) return;
    SEL sel = NSSelectorFromString(methodName);
    Method method = WALFResolveMethod(cls, sel, classMethod);
    if (classMethod) cls = object_getClass(cls);
    BOOL takesObject = [methodName hasSuffix:@":"];
    if (!method || method_getNumberOfArguments(method) != (takesObject ? 3 : 2)) return;
    char type[64] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "@")) return;
    IMP original = method_getImplementation(method);
    if (!original) return;
    IMP replacement;
    if (takesObject) {
        method_getArgumentType(method, 2, type, sizeof(type));
        if (type[0] != '@' || type[1] != 0) return;
        replacement = imp_implementationWithBlock(^id(id receiver, id argument) {
            return WALFAdjustedAgent(((id (*)(id, SEL, id))original)(receiver, sel, argument));
        });
    } else {
        replacement = imp_implementationWithBlock(^id(id receiver) {
            return WALFAdjustedAgent(((id (*)(id, SEL))original)(receiver, sel));
        });
    }
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(method));
    WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagInstalled);
}

static void WALFInstallOptionalReporting(void) {
    if (!spoofOSEnabled || !spoofOSVersion.length) return;
    if (WALFImportSymbol("METAOSGetVersionString")) {
        struct wa_rebinding binding = {"METAOSGetVersionString", (void *)WALFReportedMetaVersion};
        if (wa_rebind_symbols(&binding, 1) == 0) WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagRegistered);
    }
    void *formatter = WALFSharedModulesSymbol("WASystemVersionFromOSVersion");
    if (formatter) {
        originalFormatter = (NSString *(*)(NSOperatingSystemVersion))formatter;
        struct wa_rebinding binding = {"WASystemVersionFromOSVersion", (void *)WALFFormatInstalledVersion};
        if (wa_rebind_symbols(&binding, 1) == 0) WALFDiagSuccess(WALFDiagOSFunctions, WALFDiagRegistered);
    }
    WALFInstallAgentMethod(@"WAFOASessionStatelessAdapterImpl", @"httpLoggedOutUserAgent", NO);
    WALFInstallAgentMethod(@"WAFOASessionStatelessAdapterImpl", @"httpUserAgentForABProperties:", NO);
}

// ---------------------------------------------------------------------------
// Optional jailbreak-flag hiding (off by default)
// ---------------------------------------------------------------------------
static BOOL WALFJailbreakFalse(void) {
    WALFDiagSeen(WALFDiagOSLocal);
    return NO;
}
static BOOL WALFDeviceNotSupportedOne(id a) { (void)a; WALFDiagSeen(WALFDiagBanner); return NO; }
static BOOL WALFDeviceNotSupportedThree(id a, id b, id c) { (void)a; (void)b; (void)c; WALFDiagSeen(WALFDiagBanner); return NO; }

static void WALFInstallJailbreakFlagHooks(void) {
    const char *names[] = {
        "WAGetIsDeviceJailbroken", "WADeferredCheckMethodExistsInClass",
        "WADeferredCheckMethodExistsInClassFastCheck", "METADeviceAppearsJailbroken"
    };
    struct wa_rebinding bindings[4];
    size_t count = 0;
    for (unsigned i = 0; i < 4; i++) {
        if (!WALFImportSymbol(names[i])) continue;
        bindings[count++] = (struct wa_rebinding){names[i], (void *)WALFJailbreakFalse};
    }
    if (count) wa_rebind_symbols(bindings, count);

    Class daily = NSClassFromString(@"WamEventDaily");
    if (daily) {
        SEL sel = NSSelectorFromString(@"iphone_jailbroken");
        Method method = WALFResolveMethod(daily, sel, NO);
        char result[16] = {0};
        if (method && method_getNumberOfArguments(method) == 2) {
            method_getReturnType(method, result, sizeof(result));
            if (strcmp(result, "d") == 0) {
                class_replaceMethod(daily, sel, imp_implementationWithBlock(^double(id receiver) {
                    (void)receiver;
                    WALFDiagSeen(WALFDiagOSLocal);
                    return 0.0;
                }), method_getTypeEncoding(method));
            }
        }
    }
}

// Hide the "device / OS not supported" alert helpers if they exist.
static void WALFInstallUnsupportedAlertSuppression(void) {
    if (!WALFImportSymbol("WAPresentDeviceNotSupportedAlertViewIfNeeded") &&
        !WALFImportSymbol("WAPresentJailbrokenDeviceNotSupportedAlertViewIfNeededWithCompletion")) return;
    struct wa_rebinding bindings[2];
    size_t count = 0;
    if (WALFImportSymbol("WAPresentDeviceNotSupportedAlertViewIfNeeded"))
        bindings[count++] = (struct wa_rebinding){"WAPresentDeviceNotSupportedAlertViewIfNeeded", (void *)WALFDeviceNotSupportedOne};
    if (WALFImportSymbol("WAPresentJailbrokenDeviceNotSupportedAlertViewIfNeededWithCompletion"))
        bindings[count++] = (struct wa_rebinding){"WAPresentJailbrokenDeviceNotSupportedAlertViewIfNeededWithCompletion", (void *)WALFDeviceNotSupportedThree};
    if (count) {
        if (wa_rebind_symbols(bindings, count) == 0) WALFDiagSuccess(WALFDiagBanner, WALFDiagRegistered);
        else WALFDiagFail(WALFDiagBanner, WALFDiagUnavailable);
    }
}

// ---------------------------------------------------------------------------
// Companion history-sync bootstrap
// ---------------------------------------------------------------------------
// Older WhatsApp builds can complete companion-device pairing and app-state
// sync, then never finish the initial history-sync bootstrap. The app sits on
// "Loading chats...", and after about a minute removes the companion with
// history_sync_timeout (logout reason 11). These validated hooks complete the
// two bootstrap steps, run the initial-sync continuation and ignore only that
// timeout logout. Pattern adapted from FckZck-Revival 1.26
// (see THIRD_PARTY_LICENSES.md).

static id walfCompanionBootstrap;
static BOOL walfCompanionInitialCalled;
static BOOL walfCompanionSecurityCalled;
static BOOL walfCompanionBootstrapSeen;
static BOOL walfCompanionForceScheduled;
static BOOL walfCompanionFinishRunning;
static int walfCompanionFinishTries;

static void (*walfOriginalInitialHistorySync)(id, SEL);
static void (*walfOriginalSecuritySetting)(id, SEL);
static BOOL (*walfOriginalInitialSyncFinished)(id, SEL);
static void (*walfOriginalRunWhenInitialSyncFinished)(id, SEL, id);
static void (*walfOriginalCriticalBlock)(id, SEL, id);
static void (*walfOriginalHistoryFailure)(id, SEL, id);
static void (*walfOriginalHistoryMessage)(id, SEL, id, id);
static void (*walfOriginalLogoutAuthenticated)(id, SEL, long long, BOOL, id);
static void (*walfOriginalLogoutCompanion)(id, SEL, long long, id, id);

// Replaces an existing Objective-C method only after matching its return type
// and every argument type. Returns the previous IMP, or NULL if not hooked.
static IMP WALFHookValidatedMethod(Class cls, const char *selectorName, const char *returnType,
                                   const char *argumentTypes, IMP replacement) {
    if (!cls || !selectorName || !returnType || !argumentTypes || !replacement) return NULL;
    SEL selector = sel_registerName(selectorName);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) method = WALFResolveMethod(cls, selector, NO);
    if (!method) return NULL;
    size_t count = strlen(argumentTypes);
    if (method_getNumberOfArguments(method) != count + 2) return NULL;
    char type[64] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, returnType) != 0) return NULL;
    for (size_t i = 0; i < count; i++) {
        char arg[64] = {0};
        method_getArgumentType(method, (unsigned)(i + 2), arg, sizeof(arg));
        char expected = argumentTypes[i];
        BOOL ok;
        if (expected == '@') ok = (arg[0] == '@');
        else if (expected == 'B') ok = (arg[0] == 'B' || arg[0] == 'c');
        else if (expected == 'q') ok = (arg[0] == 'q' || arg[0] == 'l');
        else ok = (arg[0] == expected);
        if (!ok) return NULL;
    }
    IMP previousImp = method_getImplementation(method);
    IMP previous = class_replaceMethod(cls, selector, replacement, method_getTypeEncoding(method));
    if (!previous) previous = previousImp;
    return previous && previous != replacement ? previous : NULL;
}

// Requests full history from the primary at link time. Without this the
// primary can treat the inline bootstrap (a handful of recent chats) as the
// whole history and never send RECENT/FULL chunks, leaving only a few
// contacts and no usable Signal sessions. The generated protobuf class names
// and setters differ between builds, so KVC is used and failures are ignored.
static BOOL walfFullSyncPairHooked;
static void (*walfOriginalPairRequest)(id, SEL, id, id, id, id, id, id, id, id, id);

static void WALFSetHistoryValue(id object, NSString *key, id value) {
    if (!object || !key) return;
    @try {
        [object setValue:value forKey:key];
    } @catch (NSException *exception) {
    }
}

static void WALFForceFullHistoryConfig(id props) {
    if (!props) return;
    WALFSetHistoryValue(props, @"requireFullSync", @YES);
    WALFSetHistoryValue(props, @"historyRequireFullSync", @YES);
    WALFSetHistoryValue(props, @"historyFullSyncDaysLimit", @365);
    WALFSetHistoryValue(props, @"historyFullSyncSizeMbLimit", @512);
    WALFSetHistoryValue(props, @"historyStorageQuotaMb", @1024);
    WALFSetHistoryValue(props, @"historyRecentSyncDaysLimit", @90);
    WALFSetHistoryValue(props, @"onDemandReady", @YES);
    WALFSetHistoryValue(props, @"isOnDemandReady", @YES);
}

static void WALFPairRequest(id self, SEL _cmd, id session, id ref, id authKey, id identityKey,
                            id hmac, id keyIndexList, id refCert, id clientProps, id completion) {
    WALFDiagSeen(WALFDiagCompanion);
    WALFForceFullHistoryConfig(clientProps);
    if (walfOriginalPairRequest)
        walfOriginalPairRequest(self, _cmd, session, ref, authKey, identityKey, hmac,
                                keyIndexList, refCert, clientProps, completion);
}

static BOOL WALFInstallPairRequestHook(void) {
    if (walfFullSyncPairHooked) return YES;
    Class pairing = NSClassFromString(@"WADevicePairingSession");
    if (!pairing) return NO;
    SEL selector = sel_registerName("devicePairingSession:didRequestPairDeviceWithRef:authKey:identityKey:hmacSignedDeviceIdentity:keyIndexList:refCert:clientProps:completion:");
    Method method = class_getInstanceMethod(pairing, selector);
    if (!method) method = WALFResolveMethod(pairing, selector, NO);
    if (!method || method_getNumberOfArguments(method) != 11) return NO;
    char type[64] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (strcmp(type, "v") != 0) return NO;
    for (unsigned i = 2; i < 11; i++) {
        method_getArgumentType(method, i, type, sizeof(type));
        if (type[0] != '@') return NO;
    }
    IMP original = method_getImplementation(method);
    if (!original || original == (IMP)WALFPairRequest) return NO;
    // Store the original before replacing the method so another thread can
    // never enter the replacement with a NULL original.
    walfOriginalPairRequest = (void *)original;
    class_replaceMethod(pairing, selector, (IMP)WALFPairRequest, method_getTypeEncoding(method));
    walfFullSyncPairHooked = YES;
    return YES;
}

static void WALFInstallFullHistoryHooks(void) {
    if (!fixCompanionSyncEnabled) return;
    // The pair-request hook is the only full-history hook we need. Do NOT
    // enumerate the Objective-C class list here: on iOS both
    // objc_getClassList() and objc_copyClassList() call realizeAllClasses(),
    // which forces Swift metadata initialization for every class in WhatsApp.
    // One of WhatsApp 25.1.83's lazy metadata initializers binds a symbol late
    // during that scan and makes dyld halt the app at launch. Forcing
    // requireFullSync on the pairing client-props is the exact point where the
    // value is serialized into the pair request, so class enumeration adds
    // nothing but crash risk.
    if (WALFInstallPairRequestHook())
        WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
}

static void WALFFinishCompanionBootstrap(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (walfCompanionInitialCalled && walfCompanionSecurityCalled) return;
        id bootstrap = walfCompanionBootstrap;
        if (!bootstrap || !walfOriginalInitialHistorySync) {
            if (walfCompanionFinishTries++ < 30) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    WALFFinishCompanionBootstrap();
                });
            }
            return;
        }
        if (walfCompanionFinishRunning) return;
        walfCompanionFinishRunning = YES;
        @try {
            if (!walfCompanionInitialCalled) {
                walfCompanionInitialCalled = YES;
                walfOriginalInitialHistorySync(bootstrap, sel_registerName("handleInitialHistorySync"));
            }
        } @catch (NSException *exception) {
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @try {
                if (!walfCompanionSecurityCalled && walfOriginalSecuritySetting) {
                    walfCompanionSecurityCalled = YES;
                    walfOriginalSecuritySetting(bootstrap, sel_registerName("handleSecurityNotificationSetting"));
                }
            } @catch (NSException *exception) {
            }
            walfCompanionFinishRunning = NO;
        });
    });
}

static void WALFCompanionInitialHistorySync(id self, SEL _cmd) {
    WALFDiagSeen(WALFDiagCompanion);
    walfCompanionInitialCalled = YES;
    if (walfOriginalInitialHistorySync) walfOriginalInitialHistorySync(self, _cmd);
}

static void WALFCompanionSecuritySetting(id self, SEL _cmd) {
    WALFDiagSeen(WALFDiagCompanion);
    walfCompanionSecurityCalled = YES;
    if (walfOriginalSecuritySetting) walfOriginalSecuritySetting(self, _cmd);
}

static void WALFCompanionCriticalBlock(id self, SEL _cmd, id argument) {
    WALFDiagSeen(WALFDiagCompanion);
    if (walfCompanionBootstrap != self) {
        walfCompanionBootstrap = self;
        walfCompanionInitialCalled = NO;
        walfCompanionSecurityCalled = NO;
        walfCompanionForceScheduled = NO;
        walfCompanionFinishTries = 0;
    }
    if (!walfCompanionForceScheduled) {
        walfCompanionForceScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            WALFFinishCompanionBootstrap();
        });
    }
    if (walfOriginalCriticalBlock) walfOriginalCriticalBlock(self, _cmd, argument);
}

static void WALFCompanionHistoryFailure(id self, SEL _cmd, id reason) {
    WALFDiagSeen(WALFDiagCompanion);
    if (walfOriginalHistoryFailure) walfOriginalHistoryFailure(self, _cmd, reason);
}

static void WALFCompanionHistoryMessage(id self, SEL _cmd, id message, id stanza) {
    WALFDiagSeen(WALFDiagCompanion);
    BOOL bootstrapInline = NO;
    @try {
        id syncType = [message valueForKeyPath:@"historySyncNotification.syncType"];
        id hasInline = [message valueForKeyPath:@"historySyncNotification.hasInitialHistBootstrapInlinePayload"];
        bootstrapInline = [syncType respondsToSelector:@selector(integerValue)] &&
                          [syncType integerValue] == 0 &&
                          [hasInline respondsToSelector:@selector(boolValue)] &&
                          [hasInline boolValue];
    } @catch (NSException *exception) {
        bootstrapInline = NO;
    }
    if (walfOriginalHistoryMessage) walfOriginalHistoryMessage(self, _cmd, message, stanza);
    if (bootstrapInline && !walfCompanionBootstrapSeen &&
        walfOriginalInitialHistorySync && walfOriginalSecuritySetting) {
        walfCompanionBootstrapSeen = YES;
        // Do not mark initial sync as finished here: the primary must keep
        // sending RECENT/FULL history chunks after the bootstrap.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            WALFFinishCompanionBootstrap();
        });
    }
}

static BOOL WALFCompanionIsInitialSyncFinished(id self, SEL _cmd) {
    WALFDiagSeen(WALFDiagCompanion);
    // Observation only. Spoofing this value made the primary believe history
    // sync was already complete, so it stopped sending the full history.
    return walfOriginalInitialSyncFinished ? walfOriginalInitialSyncFinished(self, _cmd) : NO;
}

static void WALFCompanionRunWhenInitialSyncFinished(id self, SEL _cmd, id block) {
    WALFDiagSeen(WALFDiagCompanion);
    if (block) {
        BOOL realFinished = NO;
        @try {
            if (walfOriginalInitialSyncFinished)
                realFinished = walfOriginalInitialSyncFinished(self, sel_registerName("isInitialSyncFinished"));
        } @catch (NSException *exception) {
            realFinished = NO;
        }
        if (!realFinished) {
            // Release the loading UI without marking the sync as finished.
            @try {
                void (^continuation)(void) = (void (^)(void))block;
                continuation();
                return;
            } @catch (NSException *exception) {
            }
        }
    }
    if (walfOriginalRunWhenInitialSyncFinished)
        walfOriginalRunWhenInitialSyncFinished(self, _cmd, block);
}

static void WALFCompanionLogoutAuthenticated(id self, SEL _cmd, long long reason, BOOL restart, id context) {
    WALFDiagSeen(WALFDiagCompanion);
    if (reason == 11 && walfOriginalInitialHistorySync && walfOriginalSecuritySetting) {
        // history_sync_timeout: finish the bootstrap instead of unlinking.
        WALFFinishCompanionBootstrap();
        return;
    }
    if (walfOriginalLogoutAuthenticated)
        walfOriginalLogoutAuthenticated(self, _cmd, reason, restart, context);
}

static void WALFCompanionLogoutCompanion(id self, SEL _cmd, long long reason, id context, id completion) {
    WALFDiagSeen(WALFDiagCompanion);
    if (walfOriginalLogoutCompanion)
        walfOriginalLogoutCompanion(self, _cmd, reason, context, completion);
}

static BOOL walfCompanionCleanerDone;
static BOOL walfCompanionBootstrapDone;
static BOOL walfCompanionServiceDone;

static Class WALFCompanionBootstrapClass(void) {
    Class cls = NSClassFromString(@"WACompanionRegistration.CompanionBootstrapLoading");
    if (!cls) cls = NSClassFromString(@"_TtC23WACompanionRegistration25CompanionBootstrapLoading");
    return cls;
}

static BOOL WALFInstallCompanionHistoryHooks(void) {
    if (!fixCompanionSyncEnabled) return YES;
    BOOL anyClass = NO;

    if (!walfCompanionCleanerDone) {
        Class cleaner = NSClassFromString(@"WAAccountCleaner");
        if (cleaner) {
            walfCompanionCleanerDone = YES;
            anyClass = YES;
            IMP authenticated = WALFHookValidatedMethod(cleaner,
                "logoutAuthenticatedCompanionWithReason:shouldRestartIfPossible:userContext:",
                "v", "qB@", (IMP)WALFCompanionLogoutAuthenticated);
            if (authenticated) {
                walfOriginalLogoutAuthenticated = (void *)authenticated;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
            IMP companion = WALFHookValidatedMethod(cleaner,
                "logoutCompanionWithReason:userContext:completion:",
                "v", "q@@", (IMP)WALFCompanionLogoutCompanion);
            if (companion) {
                walfOriginalLogoutCompanion = (void *)companion;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
        }
    }

    if (!walfCompanionBootstrapDone) {
        Class bootstrap = WALFCompanionBootstrapClass();
        if (bootstrap) {
            walfCompanionBootstrapDone = YES;
            anyClass = YES;
            IMP initial = WALFHookValidatedMethod(bootstrap, "handleInitialHistorySync",
                "v", "", (IMP)WALFCompanionInitialHistorySync);
            if (initial) {
                walfOriginalInitialHistorySync = (void *)initial;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
            IMP security = WALFHookValidatedMethod(bootstrap, "handleSecurityNotificationSetting",
                "v", "", (IMP)WALFCompanionSecuritySetting);
            if (security) {
                walfOriginalSecuritySetting = (void *)security;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
            IMP critical = WALFHookValidatedMethod(bootstrap, "handleSyncdCriticalBlockCollection:",
                "v", "@", (IMP)WALFCompanionCriticalBlock);
            if (critical) {
                walfOriginalCriticalBlock = (void *)critical;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
            IMP failure = WALFHookValidatedMethod(bootstrap, "handleHistorySyncFailure:",
                "v", "@", (IMP)WALFCompanionHistoryFailure);
            if (failure) {
                walfOriginalHistoryFailure = (void *)failure;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
        }
    }

    if (!walfCompanionServiceDone) {
        Class service = NSClassFromString(@"WAHistorySyncCompanionService");
        if (service) {
            walfCompanionServiceDone = YES;
            anyClass = YES;
            IMP message = WALFHookValidatedMethod(service, "handleMessage:stanza:",
                "v", "@@", (IMP)WALFCompanionHistoryMessage);
            if (message) {
                walfOriginalHistoryMessage = (void *)message;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
            IMP finished = WALFHookValidatedMethod(service, "isInitialSyncFinished",
                "B", "", (IMP)WALFCompanionIsInitialSyncFinished);
            if (finished) {
                walfOriginalInitialSyncFinished = (void *)finished;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
            IMP runWhen = WALFHookValidatedMethod(service, "runWhenInitialSyncFinished:",
                "v", "@", (IMP)WALFCompanionRunWhenInitialSyncFinished);
            if (runWhen) {
                walfOriginalRunWhenInitialSyncFinished = (void *)runWhen;
                WALFDiagSuccess(WALFDiagCompanion, WALFDiagInstalled);
            }
        }
    }

    if (!anyClass) WALFDiagFail(WALFDiagCompanion, WALFDiagNoClass);
    return walfCompanionCleanerDone && walfCompanionBootstrapDone && walfCompanionServiceDone;
}

static void WALFScheduleCompanionHooks(void) {
    if (!fixCompanionSyncEnabled) return;
    WALFInstallCompanionHistoryHooks();
    // Keep the constructor minimal: the pair-request hook is installed after
    // launch like the other companion retries, and only touches the exact
    // WADevicePairingSession method (no class-list enumeration).
    const int delays[] = {1, 3, 6, 10, 20};
    for (unsigned i = 0; i < sizeof(delays) / sizeof(delays[0]); i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delays[i] * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            if (!fixCompanionSyncEnabled) return;
            WALFInstallCompanionHistoryHooks();
            WALFInstallFullHistoryHooks();
        });
    }
}

// ---------------------------------------------------------------------------
// Helper: component-wise version comparison (fixes "15.1" vs "15.1.0")
// ---------------------------------------------------------------------------
static BOOL WALFVersionNotOlder(NSString *candidate, NSOperatingSystemVersion actual) {
    if (![candidate isKindOfClass:NSString.class] || candidate.length == 0) return NO;

    NSArray<NSString *> *parts = [candidate componentsSeparatedByString:@"."];
    NSInteger major = parts.count > 0 ? [parts[0] integerValue] : 0;
    NSInteger minor = parts.count > 1 ? [parts[1] integerValue] : 0;
    NSInteger patch = parts.count > 2 ? [parts[2] integerValue] : 0;

    if (major != actual.majorVersion) return major > actual.majorVersion;
    if (minor != actual.minorVersion) return minor > actual.minorVersion;
    return patch >= actual.patchVersion;
}

// ---------------------------------------------------------------------------
// Constructor
// ---------------------------------------------------------------------------
static BOOL WALFIsExtensionProcess(void) {
    NSBundle *main = [NSBundle mainBundle];
    if ([[main bundlePath] hasSuffix:@".appex"]) return YES;
    if ([main objectForInfoDictionaryKey:@"NSExtension"] != nil) return YES;
    return [[main bundleIdentifier] hasSuffix:@"Extension"];
}

__attribute__((constructor)) static void WALFInitialize(void) {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        BOOL business = [bundleID isEqualToString:@"net.whatsapp.WhatsAppSMB"];
        if (![bundleID isEqualToString:@"net.whatsapp.WhatsApp"] && !business) return;
        if (WALFIsExtensionProcess()) return;

        NSDictionary *loaded = WALFLoadSettingsForApp();
        hookSettings = [loaded copy];
        if (!WALFBool(hookSettings, @"Enabled")) return;
        if (business && !WALFBool(hookSettings, @"IncludeBusiness")) return;

        enabled = YES;
        walfDiagEnabled = WALFBool(hookSettings, @"StatusDiagnostics");
        spoofAppEnabled = WALFBool(hookSettings, @"SpoofAppVersion");
        spoofOSEnabled = WALFBool(hookSettings, @"SpoofOSVersion");
        blockExpiryEnabled = WALFBool(hookSettings, @"BlockBuildExpiry");
        hideBannerEnabled = WALFBool(hookSettings, @"HideUpdateBanner");
        hideAlertsEnabled = WALFBool(hookSettings, @"HideUpdateAlerts");
        hideJailbreakEnabled = WALFBool(hookSettings, @"HideJailbreakFlag");
        fixCompanionSyncEnabled = WALFBool(hookSettings, @"FixCompanionSync");
        fixMessageDeliveryEnabled = WALFBool(hookSettings, @"FixMessageDelivery");

        if (!spoofAppEnabled) {
            WALFDiagSet(WALFDiagAppPayload, WALFDiagOff);
            WALFDiagSet(WALFDiagAppFunctions, WALFDiagOff);
        }
        if (!spoofOSEnabled) {
            WALFDiagSet(WALFDiagOSPayload, WALFDiagOff);
            WALFDiagSet(WALFDiagOSFunctions, WALFDiagOff);
            WALFDiagSet(WALFDiagOSLocal, WALFDiagOff);
        }
        if (!blockExpiryEnabled) WALFDiagSet(WALFDiagExpiry, WALFDiagOff);
        if (!hideBannerEnabled && !hideAlertsEnabled) WALFDiagSet(WALFDiagBanner, WALFDiagOff);
        if (!hideJailbreakEnabled) WALFDiagSet(WALFDiagOSLocal, WALFDiagOff); // consistent Off state
        if (!fixCompanionSyncEnabled) WALFDiagSet(WALFDiagCompanion, WALFDiagOff);
        if (!fixMessageDeliveryEnabled) WALFDiagSet(WALFDiagMessageDelivery, WALFDiagOff);

        WALFScheduleStatus();

        // Snapshot the real OS before any hook is installed.
        actualOS = NSProcessInfo.processInfo.operatingSystemVersion;
        hookFunction = dlsym(RTLD_DEFAULT, "MSHookFunction");

        // Make sure SharedModules is loaded before resolving its exports.
        NSString *sharedPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/SharedModules.framework/SharedModules"];
        if (access(sharedPath.fileSystemRepresentation, R_OK) == 0)
            dlopen(sharedPath.fileSystemRepresentation, RTLD_LAZY);

        // --- WhatsApp app version spoof -----------------------------------
        if (spoofAppEnabled) {
            NSString *normalized = WALFNormalizeAppVersion(hookSettings[@"AppVersion"]);
            if (!normalized) normalized = WALF_DEFAULT_APP_VERSION;
            spoofAppVersion = [normalized copy];
            spoofAppVersionHash = [WALFMD5HexDigest(spoofAppVersion) copy];
            int parts[4] = {0};
            if (WALFAppVersionParts(spoofAppVersion, parts)) {
                appVerPrimary = parts[0];
                appVerSecondary = parts[1];
                appVerTertiary = parts[2];
                appVerQuaternary = parts[3];
            }
            WALFInstallAppVersionHooks();
            WALFInstallBundleVersionHooks();
            if (WALFBool(hookSettings, @"KeepLocalNotifications")) WALFInstallLocalNotificationHook();
        }

        // --- iOS version / build spoof ------------------------------------
        if (spoofOSEnabled) {
            NSDictionary *firmware = WALFEffectiveFirmware(hookSettings);
            BOOL accepted = NO;
            if (WALFPairValid(firmware)) {
                NSString *version = firmware[@"ProductVersion"];
                NSString *build = firmware[@"ProductBuildVersion"];

                // Fixed comparison: component-wise instead of string compare
                if (WALFVersionNotOlder(version, actualOS) &&
                    version.UTF8String && build.UTF8String &&
                    strlen(version.UTF8String) < sizeof(selectedVersionC) &&
                    strlen(build.UTF8String) < sizeof(selectedBuildC) &&
                    build.UTF8String[0] != '\0') {

                    spoofOSVersion = [version copy];
                    spoofOSBuild = [build copy];
                    strcpy(selectedVersionC, version.UTF8String);
                    strcpy(selectedBuildC, build.UTF8String);

                    NSArray<NSString *> *parts = [version componentsSeparatedByString:@"."];
                    targetOS = (NSOperatingSystemVersion){
                        [parts[0] integerValue],
                        parts.count > 1 ? [parts[1] integerValue] : 0,
                        parts.count > 2 ? [parts[2] integerValue] : 0
                    };
                    accepted = YES;
                }
            }
            if (!accepted) {
                spoofOSEnabled = NO;
                WALFDiagSet(WALFDiagOSPayload, WALFDiagMismatch);
                WALFDiagSet(WALFDiagOSFunctions, WALFDiagMismatch);
                WALFDiagSet(WALFDiagOSLocal, WALFDiagMismatch);
            } else {
                WALFInstallOSPayloadHooks();
                WALFInstallLocalOSQueries();
                WALFInstallMobileGestaltHooks();
                WALFInstallInternalVersionImport();
                // Also patch the SharedModules export itself so internal callers
                // that bypass the import slot still see the spoofed version.
                WALFHookSharedSymbol("WASystemVersion", (void *)WALFReportedWASystemVersion,
                                     (void **)&originalWASystemVersion, WALFDiagOSFunctions);
                WALFInstallByName();
                WALFInstallVersionQueries();
                WALFInstallVersionReaders();
                if (WALFInstallVersionDictionary(NSDictionary.class, NSSelectorFromString(@"dictionaryWithContentsOfFile:")))
                    WALFDiagSuccess(WALFDiagOSLocal, WALFDiagInstalled);
                if (WALFInstallVersionDictionary(NSDictionary.class, NSSelectorFromString(@"dictionaryWithContentsOfURL:")))
                    WALFDiagSuccess(WALFDiagOSLocal, WALFDiagInstalled);
                WALFInstallOptionalReporting();
            }
        }

        // User-Agent rewriting applies whenever either version is spoofed.
        WALFInstallHTTPUserAgentImport();

        // --- Build expiry blocking ----------------------------------------
        if (blockExpiryEnabled) {
            WALFInstallBuildExpiryHooks();
            WALFInstallStoredExpiryFilter();
            static void *originalAppExpiry;
            WALFHookSharedSymbol("WAAppExpirationDate", (void *)WALFAppExpirationDate, &originalAppExpiry, WALFDiagExpiry);
        }

        // OS deprecation checks are suppressed when spoofing the OS or
        // blocking server-side expiry. Neither depends on a valid profile.
        if (spoofOSEnabled || blockExpiryEnabled) {
            WALFInstallDeprecationImports();
            WALFInstallDeprecationHooks();
        }

        // --- Banners, alerts and expiry warnings --------------------------
        if (hideBannerEnabled) WALFInstallChatListBannerFilter();
        if (hideAlertsEnabled) {
            WALFInstallUpdateAlertFilter(YES, YES);
            WALFInstallUnsupportedAlertSuppression();
        }
        if (hideBannerEnabled || hideAlertsEnabled) WALFDiagSuccess(WALFDiagBanner, WALFDiagInstalled);
        if (hideBannerEnabled || hideAlertsEnabled || blockExpiryEnabled) WALFInstallExpiryWarningFilter();

        if (hideJailbreakEnabled) WALFInstallJailbreakFlagHooks();

        // Companion history-sync bootstrap hooks load with Swift frameworks,
        // so install now and retry briefly while they register.
        WALFScheduleCompanionHooks();

        // Outgoing message reporting-token hook is installed just after
        // launch (like WAMsgFix), with short retries.
        WALFScheduleMessageDeliveryHook();
    }
}
