#import "RGLang.h"

static NSString *const kChosenKey = @"RGLanguage";
static NSDictionary *table;     // the current language's (nil: English)
static NSString *tableCode;

static NSArray *codes(void) { return @[@"en", @"uk", @"pl", @"de", @"fr", @"es", @"nb", @"ja"]; }

@implementation RGLang

+ (NSArray *)languages {
    return @[@[@"", @"Automatic"], @[@"en", @"English"], @[@"uk", @"Українська"], @[@"pl", @"Polski"],
             @[@"de", @"Deutsch"], @[@"fr", @"Français"], @[@"es", @"Español"], @[@"nb", @"Norsk (bokmål)"],
             @[@"ja", @"日本語"]];
}

+ (NSString *)chosen {
    NSString *c = [[NSUserDefaults standardUserDefaults] stringForKey:kChosenKey];
    return [codes() containsObject:c] ? c : @"";
}

+ (NSString *)current {
    NSString *c = [self chosen];
    if (c.length) return c;
    // The phone's first preferred language the app has ("nb" also for
    // "no" / "nn": Norwegian phones on iOS 6 say "nb").
    for (NSString *pref in [NSLocale preferredLanguages]) {
        NSString *base = [[pref componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]] firstObject];
        if ([base isEqual:@"no"] || [base isEqual:@"nn"]) base = @"nb";
        if ([codes() containsObject:base]) return base;
    }
    return @"en";
}

+ (void)choose:(NSString *)code {
    [[NSUserDefaults standardUserDefaults] setObject:code ?: @"" forKey:kChosenKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    @synchronized (self) { tableCode = nil; table = nil; }
}

+ (NSDictionary *)table {
    @synchronized (self) {
        NSString *code = [self current];
        if ([code isEqual:tableCode]) return table;
        tableCode = code;
        table = nil;
        if ([code isEqual:@"en"]) return nil;
        NSString *path = [[NSBundle mainBundle] pathForResource:[@"lang-" stringByAppendingString:code] ofType:@"json"];
        NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        table = [json isKindOfClass:[NSDictionary class]] ? json : nil;
        return table;
    }
}

+ (NSLocale *)locale {
    static NSLocale *locale;
    static NSString *localeCode;
    @synchronized (self) {
        NSString *code = [self current];
        if (![code isEqual:localeCode]) {
            localeCode = code;
            // English keeps the phone's own region (24-hour clocks etc.).
            locale = [code isEqual:@"en"] ? [NSLocale currentLocale] : [[NSLocale alloc] initWithLocaleIdentifier:code];
        }
        return locale;
    }
}

// CLDR's plural forms of the app's languages.
+ (NSString *)formFor:(long)n {
    NSString *code = [self current];
    long a = n < 0 ? -n : n, d = a % 10, h = a % 100;
    if ([code isEqual:@"ja"]) return @"other";
    if ([code isEqual:@"uk"]) {
        if (d == 1 && h != 11) return @"one";
        if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return @"few";
        return @"many";
    }
    if ([code isEqual:@"pl"]) {
        if (a == 1) return @"one";
        if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return @"few";
        return @"many";
    }
    if ([code isEqual:@"fr"]) return a <= 1 ? @"one" : @"other";
    return a == 1 ? @"one" : @"other";
}

@end

NSString *RGL(NSString *english) {
    if (!english.length) return english;
    id t = [RGLang table][english];
    return [t isKindOfClass:[NSString class]] && [t length] ? t : english;
}

NSString *RGPlural(long n, NSString *one, NSString *other) {
    NSDictionary *t = [RGLang table];
    id entry = t[other];
    NSString *format = nil;
    if ([entry isKindOfClass:[NSDictionary class]]) {
        NSString *form = [RGLang formFor:n];
        format = entry[form];
        if (![format isKindOfClass:[NSString class]] || !format.length) format = entry[@"other"];
        if (![format isKindOfClass:[NSString class]] || !format.length) format = entry[@"many"];
    } else if ([entry isKindOfClass:[NSString class]] && [entry length]) format = entry;
    if (!format) format = n == 1 ? one : other;
    // (A form may leave the number out, "%ld" or not.)
    return [NSString stringWithFormat:format, n];
}
