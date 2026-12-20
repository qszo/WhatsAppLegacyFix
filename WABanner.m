// Banner, alert and expiry-warning filtering.
// Adapted from WAOSVersion's WABanner.m (551UK). See THIRD_PARTY_LICENSES.md.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <string.h>

static char hiddenByWALF;

static BOOL WALFSkipContent(UIView *view) {
    return [view isKindOfClass:UITableViewCell.class] ||
           [view isKindOfClass:UICollectionViewCell.class] ||
           [view isKindOfClass:UINavigationBar.class] ||
           [view isKindOfClass:UITabBar.class];
}

// Language-independent matcher for WhatsApp's "update iOS" warnings. The
// localized phrases are conservative candidates, not an exhaustive list.
static BOOL WALFIsUpdateText(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return NO;
    NSString *normalized = [[text precomposedStringWithCanonicalMapping]
        stringByReplacingOccurrencesOfString:@"\u00a0" withString:@" "];
    normalized = [normalized stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
    BOOL accountSafety = [normalized containsString:@"सुरक्षित रखने के लिए"];
    if (accountSafety) {
        for (NSString *phrase in @[@"सॉफ़्टवेयर अपडेट", @"सॉफ्टवेयर अपडेट",
                                   @"सॉफ़्टवेयर को अपडेट", @"सॉफ्टवेयर को अपडेट"])
            if ([normalized containsString:phrase]) return YES;
    }
    for (NSString *phrase in @[
        // English
        @"iOS update required", @"update your software to protect your account", @"stop supporting this version of iOS",
        @"update your phone’s software", @"update your phone's software", @"update your phone to a newer version of iOS",
        @"stop supporting your version of iOS", @"update to the latest version of iOS", @"unsupported version of iOS",
        // Hindi
        @"iOS अपडेट करना ज़रूरी है", @"iOS अपडेट करना जरूरी है", @"आईओएस अपडेट करना ज़रूरी है", @"आईओएस अपडेट करना जरूरी है",
        @"अब iOS के पुराने वर्शन को सपोर्ट नहीं करता है", @"अपने फ़ोन को iOS के नए वर्शन पर अपडेट करें",
        @"अपने फ़ोन को नए iOS वर्शन से अपडेट करें", @"iOS के इस वर्शन को सपोर्ट करना बंद कर देगा",
        // Spanish
        @"Se requiere una actualización de iOS", @"Actualización de iOS necesaria",
        @"Actualiza tu teléfono a una versión más reciente de iOS", @"dejará de ser compatible con esta versión de iOS",
        // French
        @"Mise à jour d’iOS requise", @"Mise à jour d'iOS requise", @"Mise à jour iOS nécessaire",
        @"ne prendra plus en charge cette version d’iOS", @"mettez à jour votre téléphone vers une version plus récente d’iOS",
        // German
        @"iOS-Update erforderlich", @"iOS muss aktualisiert werden",
        @"aktualisiere dein Telefon auf eine neuere iOS-Version", @"diese iOS-Version nicht mehr unterstützen",
        // Italian
        @"Aggiornamento di iOS richiesto", @"È necessario aggiornare iOS",
        @"aggiorna il telefono a una versione più recente di iOS", @"non supporterà più questa versione di iOS",
        // Portuguese
        @"Atualização do iOS necessária", @"É necessário atualizar o iOS",
        @"atualize seu celular para uma versão mais recente do iOS", @"deixará de oferecer suporte a esta versão do iOS",
        @"deixará de suportar esta versão do iOS",
        // Dutch
        @"iOS-update vereist", @"iOS moet worden bijgewerkt", @"deze versie van iOS niet meer ondersteunen",
        // Polish
        @"Wymagana aktualizacja iOS", @"Zaktualizuj system iOS do nowszej wersji", @"przestanie obsługiwać tę wersję iOS",
        // Russian
        @"Требуется обновление iOS", @"Необходимо обновить iOS", @"перестанет поддерживать эту версию iOS",
        // Ukrainian
        @"Потрібне оновлення iOS", @"Необхідно оновити iOS", @"припинить підтримку цієї версії iOS",
        // Turkish
        @"iOS güncellemesi gerekiyor", @"iOS güncellemesi gerekli", @"bu iOS sürümünü desteklemeyi bırakacak",
        // Arabic
        @"يلزم تحديث iOS", @"تحديث iOS مطلوب", @"يجب تحديث iOS", @"سيتوقف عن دعم هذا الإصدار من iOS",
        // Urdu
        @"iOS اپ ڈیٹ درکار ہے", @"iOS کو اپ ڈیٹ کرنا ضروری ہے", @"iOS کے اس ورژن کو سپورٹ کرنا بند",
        // Bengali
        @"iOS আপডেট করা প্রয়োজন", @"iOS আপডেট করা প্রয়োজন", @"iOS আপডেট প্রয়োজন", @"iOS-এর এই সংস্করণটি আর সমর্থন করবে না",
        // Persian
        @"به‌روزرسانی iOS لازم است", @"به‌روزرسانی iOS ضروری است", @"این نسخه از iOS را دیگر پشتیبانی نخواهد کرد",
        // Indonesian
        @"Pembaruan iOS diperlukan", @"iOS perlu diperbarui", @"berhenti mendukung versi iOS ini",
        // Malay
        @"Kemas kini iOS diperlukan", @"iOS perlu dikemas kini", @"berhenti menyokong versi iOS ini",
        // Vietnamese
        @"Cần cập nhật iOS", @"Yêu cầu cập nhật iOS", @"ngừng hỗ trợ phiên bản iOS này",
        // Thai
        @"จำเป็นต้องอัปเดต iOS", @"ต้องอัปเดต iOS", @"จะหยุดรองรับ iOS เวอร์ชันนี้",
        // Chinese simplified
        @"需要更新iOS", @"需要更新 iOS", @"需要升级 iOS", @"不再支持此版本的 iOS", @"不再支持此 iOS 版本",
        // Chinese traditional
        @"需要更新iOS", @"需要更新 iOS", @"需要升級 iOS", @"不再支援此版本的 iOS", @"不再支援此 iOS 版本",
        // Japanese
        @"iOSのアップデートが必要", @"iOS のアップデートが必要", @"iOSをアップデートする必要があります", @"このバージョンのiOSのサポートを終了",
        // Korean
        @"iOS 업데이트 필요", @"iOS를 업데이트해야 합니다", @"이 iOS 버전에 대한 지원을 중단",
        // Swedish
        @"iOS-uppdatering krävs", @"Du måste uppdatera iOS", @"slutar stödja den här versionen av iOS",
        // Norwegian
        @"iOS-oppdatering kreves", @"Du må oppdatere iOS", @"slutter å støtte denne versjonen av iOS",
        // Danish
        @"iOS-opdatering påkrævet", @"Du skal opdatere iOS", @"stopper med at understøtte denne version af iOS",
        // Finnish
        @"iOS-päivitys vaaditaan", @"iOS on päivitettävä", @"lopettaa tämän iOS-version tukemisen",
        // Greek
        @"Απαιτείται ενημέρωση iOS", @"Πρέπει να ενημερώσετε το iOS", @"θα σταματήσει να υποστηρίζει αυτήν την έκδοση του iOS",
        // Romanian
        @"Este necesară actualizarea iOS", @"Actualizare iOS necesară", @"nu va mai accepta această versiune de iOS",
        // Czech
        @"Je vyžadována aktualizace iOS", @"Je nutné aktualizovat iOS", @"přestane podporovat tuto verzi iOS",
        // Hebrew
        @"נדרש עדכון iOS", @"יש לעדכן את iOS", @"יפסיק לתמוך בגרסה זו של iOS",
        // Tamil
        @"iOS புதுப்பிப்பு தேவை", @"iOS ஐப் புதுப்பிக்க வேண்டும்",
        // Telugu
        @"iOS అప్‌డేట్ అవసరం", @"iOSను అప్‌డేట్ చేయాలి",
        // Marathi
        @"iOS अपडेट करणे आवश्यक आहे", @"iOS अपडेट आवश्यक आहे",
        // Gujarati
        @"iOS અપડેટ જરૂરી છે", @"iOS અપડેટ કરવું જરૂરી છે",
        // Punjabi
        @"iOS ਅੱਪਡੇਟ ਦੀ ਲੋੜ ਹੈ", @"iOS ਨੂੰ ਅੱਪਡੇਟ ਕਰਨਾ ਜ਼ਰੂਰੀ ਹੈ",
        // Kannada
        @"iOS ಅಪ್‌ಡೇಟ್ ಅಗತ್ಯವಿದೆ", @"iOS ಅನ್ನು ಅಪ್‌ಡೇಟ್ ಮಾಡಬೇಕು",
        // Malayalam
        @"iOS അപ്‌ഡേറ്റ് ആവശ്യമാണ്", @"iOS അപ്‌ഡേറ്റ് ചെയ്യേണ്ടതുണ്ട്",
        // Swahili
        @"Sasisho la iOS linahitajika", @"iOS inahitaji kusasishwa",
        // Filipino
        @"Kailangan ang update ng iOS", @"Kailangang i-update ang iOS"
    ]) {
        NSString *candidate = [[phrase precomposedStringWithCanonicalMapping]
            stringByReplacingOccurrencesOfString:@"\u2019" withString:@"'"];
        if ([normalized rangeOfString:candidate options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound)
            return YES;
    }
    return NO;
}

static BOOL WALFIsAcknowledgement(NSString *title) {
    if (!title.length) return NO;
    NSString *candidate = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    for (NSString *label in @[@"OK", @"Dismiss", @"Okay", @"ठीक है", @"Aceptar", @"Entendido",
        @"D'accord", @"Fermer", @"Schließen", @"Verstanden", @"Va bene", @"Fechar", @"Entendi",
        @"Sluiten", @"Zamknij", @"Закрыть", @"Понятно", @"Закрити", @"Tamam", @"حسنًا", @"موافق",
        @"ٹھیک ہے", @"ঠিক আছে", @"باشه", @"Tutup", @"Đã hiểu", @"ตกลง", @"确定", @"確認",
        @"確定", @"好", @"閉じる", @"了解", @"확인", @"Stäng", @"Lukk", @"Luk", @"Sulje",
        @"Εντάξει", @"Închide", @"Zavřít", @"אישור", @"சரி", @"సరే", @"ठीक आहे", @"બરાબર",
        @"ਠੀਕ ਹੈ", @"ಸರಿ", @"ശരി", @"Sawa", @"Sige"])
        if ([candidate caseInsensitiveCompare:label] == NSOrderedSame) return YES;
    return NO;
}

static BOOL WALFContainsUpdateMessage(UIView *view, NSUInteger depth) {
    if (depth > 8 || WALFSkipContent(view)) return NO;
    NSString *text = nil;
    if ([view isKindOfClass:UILabel.class]) text = ((UILabel *)view).text;
    else if ([view isKindOfClass:UITextView.class]) text = ((UITextView *)view).text;
    if (WALFIsUpdateText(text)) return YES;
    for (UIView *child in view.subviews)
        if (WALFContainsUpdateMessage(child, depth + 1)) return YES;
    return NO;
}

static BOOL WALFIsNoticeView(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"Banner"] || [name containsString:@"Notice"] || [name containsString:@"Promotion"];
}

static BOOL WALFIsChatList(UIViewController *controller) {
    NSString *name = NSStringFromClass(controller.class);
    return [name containsString:@"ChatList"] && ![name containsString:@"Conversation"];
}

static void WALFUpdateBanners(UIView *view, NSUInteger depth) {
    if (!view || depth > 12 || WALFSkipContent(view)) return;
    if (WALFIsNoticeView(view)) {
        BOOL owned = objc_getAssociatedObject(view, &hiddenByWALF) != nil;
        if (WALFContainsUpdateMessage(view, 0)) {
            if (!view.hidden) {
                objc_setAssociatedObject(view, &hiddenByWALF, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                view.hidden = YES;
            }
            return;
        }
        if (owned) {
            objc_setAssociatedObject(view, &hiddenByWALF, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden = NO;
        }
    }
    for (UIView *child in view.subviews) WALFUpdateBanners(child, depth + 1);
}

static BOOL WALFBannerIneligible(id receiver, SEL command) { return NO; }
static void WALFIgnoreExpiryWarning(id receiver, SEL command, id sender) {}
static void WALFIgnoreDatedExpiryWarning(id receiver, SEL command, id sender, id date) {}

static void WALFInstallNoticeMethod(Class cls, SEL selector, IMP replacement, unsigned int arguments, BOOL returnsBool) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!method || method_getNumberOfArguments(method) != arguments) return;
    char type[32] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (returnsBool ? (strcmp(type, "B") && strcmp(type, "c")) : strcmp(type, "v")) return;
    for (unsigned int i = 2; i < arguments; i++) {
        method_getArgumentType(method, i, type, sizeof(type));
        if (type[0] != '@' || type[1] == '?') return;
    }
    class_replaceMethod(cls, selector, replacement, method_getTypeEncoding(method));
}

// Suppress the legacy "WhatsApp build expired" warning banners.
void WALFInstallExpiryWarningFilter(void) {
    Class root = NSClassFromString(@"WARootViewController");
    WALFInstallNoticeMethod(root, NSSelectorFromString(@"showWarningIfBuildExpiredFrom:"), (IMP)WALFIgnoreExpiryWarning, 3, NO);
    WALFInstallNoticeMethod(root, NSSelectorFromString(@"showWarningIfBuildExpiredFrom:appExpirationDate:"), (IMP)WALFIgnoreDatedExpiryWarning, 4, NO);
}

// Run after the chat list lays out its notices, including notices added after launch.
void WALFInstallChatListBannerFilter(void) {
    WALFInstallNoticeMethod(NSClassFromString(@"WADeprecationBanner"), NSSelectorFromString(@"isEligible"), (IMP)WALFBannerIneligible, 2, YES);
    SEL attached = @selector(didMoveToWindow);
    Method move = class_getInstanceMethod(UIView.class, attached);
    if (move) {
        IMP previous = method_getImplementation(move);
        method_setImplementation(move, imp_implementationWithBlock(^(UIView *view) {
            ((void (*)(id, SEL))previous)(view, attached);
            if (!view.window || !WALFIsNoticeView(view)) return;
            for (UIResponder *parent = view.nextResponder; parent; parent = parent.nextResponder) {
                if ([parent isKindOfClass:UIView.class] && WALFSkipContent((UIView *)parent)) return;
                if ([parent isKindOfClass:UIViewController.class]) {
                    if (WALFIsChatList((UIViewController *)parent)) WALFUpdateBanners(view, 0);
                    return;
                }
            }
        }));
    }
    SEL selector = @selector(viewDidLayoutSubviews);
    Method method = class_getInstanceMethod(UIViewController.class, selector);
    if (!method) return;
    IMP original = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(UIViewController *controller) {
        ((void (*)(id, SEL))original)(controller, selector);
        if (WALFIsChatList(controller)) WALFUpdateBanners(controller.viewIfLoaded, 0);
    });
    method_setImplementation(method, replacement);
}

static BOOL WALFIsUpdateScreenClass(NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length) return NO;
    return [@[@"WAExpiredBuildViewController", @"WABuildExpiredViewController",
              @"WAOSDeprecatedViewController", @"WAPlatformDeprecatedViewController",
              @"WAUnsupportedOSViewController", @"WAUpdateRequiredViewController"] containsObject:name] ||
           [name containsString:@"BuildExpired"] || [name containsString:@"ExpiredBuild"] ||
           [name containsString:@"OSDeprecated"] || [name containsString:@"PlatformDeprecated"] ||
           [name containsString:@"UnsupportedOS"];
}

// Drop forced-update view controllers and single-button acknowledgement
// alerts that only tell the user to update iOS. Other alerts pass through.
void WALFInstallUpdateAlertFilter(BOOL alerts, BOOL screens) {
    if (!alerts && !screens) return;
    SEL present = @selector(presentViewController:animated:completion:);
    Method method = class_getInstanceMethod(UIViewController.class, present);
    if (!method) return;
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(UIViewController *sender, UIViewController *target, BOOL animated, void (^completion)(void)) {
        if (screens && target) {
            NSString *name = NSStringFromClass(object_getClass(target));
            if (WALFIsUpdateScreenClass(name)) {
                if (completion) completion();
                return;
            }
        }
        if (alerts && [target isKindOfClass:UIAlertController.class]) {
            UIAlertController *alert = (UIAlertController *)target;
            UIAlertAction *button = alert.actions.firstObject;
            if (alert.preferredStyle == UIAlertControllerStyleAlert && alert.actions.count == 1 &&
                !alert.textFields.count && WALFIsAcknowledgement(button.title) &&
                (WALFIsUpdateText(alert.title) || WALFIsUpdateText(alert.message))) {
                if (completion) completion();
                return;
            }
        }
        ((void (*)(id, SEL, id, BOOL, void (^)(void)))original)(sender, present, target, animated, completion);
    }));
}
