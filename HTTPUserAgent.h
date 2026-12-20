#import <Foundation/Foundation.h>

// Rewrites the app version and iOS version tokens inside a WhatsApp
// User-Agent string while preserving the prefix, device and all optional
// suffixes. Unknown formats pass through unchanged.
static inline NSString *WALFUserAgentWithSpoof(NSString *agent, NSString *targetOS, NSString *targetApp) {
    if (![agent isKindOfClass:NSString.class] || ![agent length] || [agent length] > 4096) return agent;
    if (![agent hasPrefix:@"WhatsApp/"] && ![agent hasPrefix:@"WhatsAppBusiness/"] && ![agent hasPrefix:@"WhatsAppSMB/"])
        return agent;
    NSString *output = agent;

    if ([targetApp isKindOfClass:NSString.class] &&
        [targetApp rangeOfString:@"^[0-9]{1,3}(\\.[0-9]{1,3}){2,3}\\z" options:NSRegularExpressionSearch].location != NSNotFound) {
        NSRange slash = [output rangeOfString:@"/"];
        if (slash.location != NSNotFound && slash.location < 32) {
            NSRange rest = NSMakeRange(slash.location + 1, output.length - slash.location - 1);
            NSRange token = [output rangeOfString:@"[0-9]+(?:\\.[0-9]+){1,3}(?=[ ;]|$)"
                                           options:NSRegularExpressionSearch range:rest];
            if (token.location == rest.location && token.length > 0)
                output = [output stringByReplacingCharactersInRange:token withString:targetApp];
        }
    }

    if ([targetOS isKindOfClass:NSString.class] &&
        [targetOS rangeOfString:@"^[1-9][0-9]{0,2}\\.[0-9]{1,3}(\\.[0-9]{1,3})?\\z" options:NSRegularExpressionSearch].location != NSNotFound) {
        NSRange token = [output rangeOfString:@"(?<= )[iI]OS/[0-9]+(?:\\.[0-9]+){1,2}(?= |$)"
                                       options:NSRegularExpressionSearch];
        if (token.location != NSNotFound && token.location >= 1) {
            if ([output rangeOfString:@" iOS/" options:NSCaseInsensitiveSearch].location == token.location - 1) {
                NSRange remaining = NSMakeRange(NSMaxRange(token), output.length - NSMaxRange(token));
                if ([output rangeOfString:@" iOS/" options:NSCaseInsensitiveSearch range:remaining].location == NSNotFound) {
                    NSRange value = NSMakeRange(token.location + 4, token.length - 4);
                    output = [output stringByReplacingCharactersInRange:value withString:targetOS];
                }
            }
        }
    }
    return output;
}
