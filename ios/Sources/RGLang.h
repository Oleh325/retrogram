#import <Foundation/Foundation.h>

// 1.14.0: the app's own text in the chosen language. Strings are written
// in English in the code and looked up in Resources/lang-<code>.json
// ({ English: translation }, Telegram's own wording where it has the same
// text); a missing one stays English. Text from the server (statuses,
// previews, service messages) isn't covered.
NSString *RGL(NSString *english);
// A count: "%ld message" / "%ld messages" in English; a translation keyed
// by the "other" form may hold { one, few, many, other } (Telegram's
// plural forms), picked by the language's rules. Formatted with n.
NSString *RGPlural(long n, NSString *one, NSString *other);

@interface RGLang : NSObject
+ (NSString *)formFor:(long)n;   // one / few / many / other
// [code, name in that language]; "" = the phone's language (if the app
// has it, else English).
+ (NSArray *)languages;
+ (NSString *)chosen;
+ (NSString *)current;      // the code in use ("en", "uk", ...)
+ (void)choose:(NSString *)code;
+ (NSLocale *)locale;       // for dates
@end
