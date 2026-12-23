// WhatsAppLegacyFix preferences bundle.
// Writes the global settings file and mirrors it into every installed
// WhatsApp / WhatsApp Business data container, where the tweak reads it.
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "../WALFSettings.h"
#include <dlfcn.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

static NSArray<NSString *> *WALFDiagNames(void) {
    return @[
        @"App version payload accessors",
        @"App build identity exports",
        @"Build expiry blocking",
        @"iOS payload fields",
        @"iOS reporting & User-Agent",
        @"Local iOS queries & SystemVersion.plist",
        @"Banner, alert & warning filters",
        @"Companion history-sync bootstrap",
        @"Outgoing message reporting token",
    ];
}

static NSArray<NSString *> *WALFDiagStateNames(void) {
    return @[
        @"Not checked",
        @"Off",
        @"Class missing",
        @"Property or signature mismatch",
        @"Unavailable",
        @"Installed",
        @"Rebind registered (call not yet seen)",
    ];
}

static NSString *WALFAppContainer(NSString *identifier) {
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    if (!proxyClass) {
        // LSApplicationProxy lives in MobileCoreServices. It is normally already
        // mapped inside Settings, but load it explicitly rather than adding a
        // hard link dependency that could stop the bundle from loading.
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
        proxyClass = NSClassFromString(@"LSApplicationProxy");
    }
    SEL lookup = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!proxyClass || ![proxyClass respondsToSelector:lookup]) return nil;
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyClass, lookup, identifier);
    if (!proxy) return nil;
    SEL installedSel = NSSelectorFromString(@"isInstalled");
    if ([proxy respondsToSelector:installedSel] && !((BOOL (*)(id, SEL))objc_msgSend)(proxy, installedSel)) return nil;
    SEL containerSel = NSSelectorFromString(@"dataContainerURL");
    if (![proxy respondsToSelector:containerSel]) return nil;
    NSURL *url = ((id (*)(id, SEL))objc_msgSend)(proxy, containerSel);
    return [url isKindOfClass:NSURL.class] && url.isFileURL ? url.path : nil;
}

// Save the effective settings globally, verify them, then mirror them into
// each installed app container. Failed copies are removed so an app can never
// keep running with an older copy that disagrees with what Settings shows.
static BOOL WALFSaveSettings(NSDictionary *settings, BOOL *anyContainer, BOOL *syncFailed) {
    if (anyContainer) *anyContainer = NO;
    if (syncFailed) *syncFailed = NO;
    if (![settings isKindOfClass:NSDictionary.class]) return NO;

    NSDictionary *effective = WALFMergeSettings(settings);
    if (![effective writeToFile:WALF_SETTINGS_PATH atomically:YES]) return NO;
    NSDictionary *reloaded = WALFMergeSettings(WALFReadSettingsAtPath(WALF_SETTINGS_PATH));
    if (![reloaded isEqualToDictionary:effective]) return NO;

    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL found = NO, failed = NO;
    for (NSString *identifier in @[@"net.whatsapp.WhatsApp", @"net.whatsapp.WhatsAppSMB"]) {
        NSString *home = WALFAppContainer(identifier);
        if (!home.length) continue;
        found = YES;
        NSString *path = WALFSettingsPathForDocuments([home stringByAppendingPathComponent:@"Documents"]);
        if (!path.length) continue;
        BOOL ok = [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent
                withIntermediateDirectories:YES attributes:nil error:nil];
        if (ok) ok = [effective writeToFile:path atomically:YES];
        NSDictionary *copy = [NSDictionary dictionaryWithContentsOfFile:path];
        if (!ok || ![copy isEqual:effective]) {
            [fm removeItemAtPath:path error:nil];
            failed = YES;
        }
    }
    if (anyContainer) *anyContainer = found;
    if (syncFailed) *syncFailed = failed;
    return YES;
}

static NSDictionary *WALFReadStatusFile(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length) return nil;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (!attributes) return nil;
    NSNumber *size = attributes[NSFileSize];
    if (![size isKindOfClass:NSNumber.class] || size.unsignedLongLongValue == 0 || size.unsignedLongLongValue > 32768) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data.length || data.length > 32768) return nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

static NSString *WALFStatusText(NSDictionary *settings) {
    if (!WALFBool(settings, @"StatusDiagnostics"))
        return @"Diagnostics are off.\n\nTurn on Collect Hook Status, fully close and reopen WhatsApp, then return here.";

    NSArray<NSString *> *names = WALFDiagNames();
    NSArray<NSString *> *stateNames = WALFDiagStateNames();
    NSArray<NSArray<NSString *> *> *apps = @[
        @[@"WHATSAPP", @"net.whatsapp.WhatsApp"],
        @[@"WHATSAPP BUSINESS", @"net.whatsapp.WhatsAppSMB"],
    ];
    BOOL includeBusiness = WALFBool(settings, @"IncludeBusiness");
    id expectedGeneration = settings[@"StatusGeneration"];
    NSMutableString *output = [NSMutableString string];
    BOOL anyContainer = NO;

    for (NSUInteger a = 0; a < apps.count; a++) {
        if (output.length) [output appendString:@"\n\n"];
        [output appendFormat:@"%@\n", apps[a][0]];
        if (a == 1 && !includeBusiness) {
            [output appendString:@"Business support is turned off."];
            continue;
        }
        NSString *home = WALFAppContainer(apps[a][1]);
        if (!home.length) {
            [output appendString:@"Not installed, or its data container is not available."];
            continue;
        }
        anyContainer = YES;
        NSString *path = WALFStatusPathForDocuments([home stringByAppendingPathComponent:@"Documents"]);
        NSDictionary *report = WALFReadStatusFile(path);
        if (!report) {
            [output appendString:@"No saved status. Fully close and reopen WhatsApp, then return here."];
            continue;
        }
        id states = report[@"states"], calls = report[@"calls"], captured = report[@"captured"];
        NSString *generation = report[@"generation"];
        BOOL current = [report[@"schema"] isEqual:@1] &&
                       [generation isKindOfClass:NSString.class] && [generation isEqual:expectedGeneration] &&
                       [states isKindOfClass:NSArray.class] && [calls isKindOfClass:NSArray.class] &&
                       [states count] == names.count && [calls count] == names.count &&
                       [captured isKindOfClass:NSDate.class];
        if (!current) {
            [output appendString:@"No current status. Fully close and reopen WhatsApp, then return here."];
            continue;
        }
        [output appendFormat:@"Captured: %@\n", [NSDateFormatter localizedStringFromDate:captured
            dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle]];
        id hostVersion = [report[@"hostVersion"] isKindOfClass:NSString.class] ? report[@"hostVersion"] : @"Unknown";
        [output appendFormat:@"Installed app: %@\n", hostVersion];
        NSString *appSpoof = [report[@"appVersionSpoof"] isKindOfClass:NSString.class] ? report[@"appVersionSpoof"] : @"";
        NSString *osSpoof = [report[@"osVersionSpoof"] isKindOfClass:NSString.class] ? report[@"osVersionSpoof"] : @"";
        NSString *buildSpoof = [report[@"osBuildSpoof"] isKindOfClass:NSString.class] ? report[@"osBuildSpoof"] : @"";
        [output appendFormat:@"Spoofed app version: %@\niOS spoof: %@ (%@)\n",
            appSpoof.length ? appSpoof : @"(not spoofed)",
            osSpoof.length ? osSpoof : @"(not spoofed)",
            buildSpoof.length ? buildSpoof : @"-"];
        for (NSUInteger i = 0; i < names.count; i++) {
            NSUInteger state = [states[i] isKindOfClass:NSNumber.class] ? [states[i] unsignedIntegerValue] : NSUIntegerMax;
            BOOL called = [calls[i] isKindOfClass:NSNumber.class] && [calls[i] boolValue];
            NSString *label = state < stateNames.count ? stateNames[state] : @"Unknown";
            if (state == 6 && called) label = @"Rebind registered and called";
            else if (state == 5 && !called) label = @"Installed (no call seen yet)";
            [output appendFormat:@"\n%@\n  %@\n  Hook reached: %@\n", names[i], label, called ? @"Yes" : @"No"];
        }
    }

    if (!anyContainer) {
        [output insertString:@"No WhatsApp data container was found. Install or open WhatsApp once, then return here.\n\n"
                      atIndex:0];
    }
    [output appendString:@"\n\nStatus is local to this device and only shows which hooks were installed or reached. "
                            @"A hook being reached does not guarantee the server accepts the spoofed values."];
    return output;
}

@interface WAPreferences : PSListController
@end

@interface WALFStatusController : UIViewController
@property (nonatomic, copy) NSString *statusText;
@end

@implementation WALFStatusController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Hook Status";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextView *textView = [[UITextView alloc] initWithFrame:CGRectZero];
    textView.translatesAutoresizingMaskIntoConstraints = NO;
    textView.editable = NO;
    textView.selectable = YES;
    textView.alwaysBounceVertical = YES;
    textView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    textView.adjustsFontForContentSizeCategory = YES;
    textView.textColor = UIColor.labelColor;
    textView.backgroundColor = UIColor.systemBackgroundColor;
    textView.textContainerInset = UIEdgeInsetsMake(16, 12, 24, 12);
    textView.text = self.statusText ?: @"";
    [self.view addSubview:textView];
    UILayoutGuide *guide = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [textView.topAnchor constraintEqualToAnchor:guide.topAnchor],
        [textView.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor],
        [textView.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
        [textView.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
    ]];
}
@end

@implementation WAPreferences

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadSpecifiers];
    // Opening this page seeds/synchronizes each installed app's private copy.
    WALFSaveSettings(WALFLoadSettingsForPreferences(), NULL, NULL);
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    NSDictionary *settings = WALFLoadSettingsForPreferences();
    if ([key isKindOfClass:NSString.class] && key.length) return @(WALFBool(settings, key));
    id fallback = [specifier propertyForKey:@"default"];
    return fallback ?: @NO;
}

- (BOOL)commitSettings:(NSDictionary *)settings successMessage:(NSString *)message {
    BOOL anyContainer = NO, syncFailed = NO;
    BOOL saved = WALFSaveSettings(settings, &anyContainer, &syncFailed);
    [self reloadSpecifiers];
    if (!saved) {
        [self showMessage:@"Could not save settings. Your change was not applied."];
        return NO;
    }
    if (!anyContainer) {
        [self showMessage:@"Saved, but no WhatsApp app data container was found. Open WhatsApp once, then return to this page to copy the settings."];
        return NO;
    }
    if (syncFailed) {
        [self showMessage:@"Saved, but the settings could not be copied into a WhatsApp app container. Reopen this page to retry. Without a valid copy the tweak stays off in that app."];
        return NO;
    }
    if (message.length) [self showMessage:message];
    return YES;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class] || !key.length) return;
    BOOL on = [value boolValue];
    NSMutableDictionary *settings = [WALFLoadSettingsForPreferences() mutableCopy];
    if ([key isEqualToString:@"DeviceSpecificVersion"] && !on && !WALFPairValid(settings[@"ManualFirmware"])) {
        [self reloadSpecifiers];
        [self showMessage:@"Set a target iOS version and build first, then turn off Automatic Device Matching."];
        return;
    }
    settings[key] = @(on);
    if ([key isEqualToString:@"DeviceSpecificVersion"] && on) [settings removeObjectForKey:@"ManualFirmware"];
    settings[@"StatusGeneration"] = NSUUID.UUID.UUIDString;
    NSString *message = nil;
    if ([key isEqualToString:@"StatusDiagnostics"] && on)
        message = @"Diagnostics enabled. Fully close and reopen WhatsApp, then return here and choose View Hook Status.";
    [self commitSettings:settings successMessage:message];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    PSSpecifier *specifier = [self specifierAtIndexPath:indexPath];
    NSString *identifier = [specifier propertyForKey:@"id"];
    if ([identifier isEqualToString:@"editAppVersion"] || [identifier isEqualToString:@"editFirmware"]) {
        NSDictionary *settings = WALFLoadSettingsForPreferences();
        NSString *summary = [identifier isEqualToString:@"editAppVersion"]
            ? ([NSString stringWithFormat:@"%@", settings[@"AppVersion"] ?: WALF_DEFAULT_APP_VERSION])
            : WALFFirmwareSummary(settings);
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 150, 32)];
        label.text = summary;
        label.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
        label.textColor = UIColor.secondaryLabelColor;
        label.textAlignment = NSTextAlignmentRight;
        label.numberOfLines = 2;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.backgroundColor = UIColor.clearColor;
        cell.accessoryView = label;
    } else {
        cell.accessoryView = nil;
    }
    return cell;
}

- (void)showMessage:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"WhatsAppLegacyFix"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)editAppVersion {
    NSDictionary *settings = WALFLoadSettingsForPreferences();
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"WhatsApp App Version"
        message:@"Enter the version WhatsApp should report, for example 26.49.75 or 2.26.49.75. An App Store style version automatically receives the leading 2."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"26.49.75";
        field.text = settings[@"AppVersion"] ?: WALF_DEFAULT_APP_VERSION;
        field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    __weak WAPreferences *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *raw = weakAlert.textFields.firstObject.text ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf saveAppVersion:raw]; });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)saveAppVersion:(NSString *)raw {
    NSString *normalized = WALFNormalizeAppVersion(raw);
    if (!normalized) {
        [self showMessage:@"That is not a valid app version. Use three or four number groups separated by dots, such as 26.49.75 or 2.26.49.75."];
        return;
    }
    NSMutableDictionary *settings = [WALFLoadSettingsForPreferences() mutableCopy];
    settings[@"AppVersion"] = normalized;
    settings[@"StatusGeneration"] = NSUUID.UUID.UUIDString;
    [self commitSettings:settings successMessage:[NSString stringWithFormat:@"Saved app version %@. Fully close and reopen WhatsApp to apply.", normalized]];
}

- (void)editFirmware {
    NSDictionary *pair = WALFEffectiveFirmware(WALFLoadSettingsForPreferences());
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Target iOS Version & Build"
        message:@"Enter an iOS version and its matching build number. Saving switches to manual mode and does not update your installed iOS."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"iOS version, e.g. 15.8.8";
        field.text = pair[@"ProductVersion"];
        field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Build, e.g. 19H422";
        field.text = pair[@"ProductBuildVersion"];
        field.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    __weak WAPreferences *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSArray<UITextField *> *fields = weakAlert.textFields;
        NSString *version = [fields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        NSString *build = [fields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf saveManualFirmware:@{@"ProductVersion": version, @"ProductBuildVersion": build}];
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)saveManualFirmware:(NSDictionary *)pair {
    if (!WALFPairValid(pair)) {
        [self showMessage:@"Enter a valid iOS version (for example 15.8.8) and a matching build number (for example 19H422)."];
        return;
    }
    NSMutableDictionary *settings = [WALFLoadSettingsForPreferences() mutableCopy];
    settings[@"ManualFirmware"] = WALFPair(pair[@"ProductVersion"], pair[@"ProductBuildVersion"]);
    settings[@"DeviceSpecificVersion"] = @NO;
    settings[@"StatusGeneration"] = NSUUID.UUID.UUIDString;
    [self commitSettings:settings successMessage:@"Saved manual iOS target. Fully close and reopen WhatsApp to apply."];
}

- (void)resetFirmware {
    NSMutableDictionary *settings = [WALFLoadSettingsForPreferences() mutableCopy];
    [settings removeObjectForKey:@"ManualFirmware"];
    settings[@"DeviceSpecificVersion"] = @YES;
    settings[@"StatusGeneration"] = NSUUID.UUID.UUIDString;
    [self commitSettings:settings successMessage:@"Restored automatic device matching. Fully close and reopen WhatsApp to apply."];
}

- (void)resetAll {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Reset All Settings?"
        message:@"Every switch returns to its default, and any custom app version or manual iOS target is cleared."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak WAPreferences *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableDictionary *settings = [WALFMergeSettings(nil) mutableCopy];
            settings[@"StatusGeneration"] = NSUUID.UUID.UUIDString;
            [weakSelf commitSettings:settings successMessage:@"All settings restored to defaults. Fully close and reopen WhatsApp to apply."];
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showStatus {
    WALFStatusController *controller = [WALFStatusController new];
    controller.statusText = WALFStatusText(WALFLoadSettingsForPreferences());
    if (self.navigationController) {
        [self.navigationController pushViewController:controller animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:controller];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)copyStatus {
    UIPasteboard.generalPasteboard.string = WALFStatusText(WALFLoadSettingsForPreferences());
    [self showMessage:@"Hook status copied."];
}

- (void)clearStatus {
    NSMutableDictionary *settings = [WALFLoadSettingsForPreferences() mutableCopy];
    settings[@"StatusGeneration"] = NSUUID.UUID.UUIDString;
    if (![self commitSettings:settings successMessage:nil]) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL removed = YES;
    for (NSString *identifier in @[@"net.whatsapp.WhatsApp", @"net.whatsapp.WhatsAppSMB"]) {
        NSString *home = WALFAppContainer(identifier);
        if (!home.length) continue;
        NSString *path = WALFStatusPathForDocuments([home stringByAppendingPathComponent:@"Documents"]);
        if (path.length && [fm fileExistsAtPath:path] && ![fm removeItemAtPath:path error:nil]) removed = NO;
    }
    [self showMessage:removed ? @"Saved hook status cleared. Fully close and reopen WhatsApp to collect new results."
                              : @"The session was reset, but an old status file could not be removed."];
}

@end
