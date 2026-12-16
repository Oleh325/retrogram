#import "RGLang.h"
#import "RGAccounts.h"
#import "RGAPI.h"

NSString * const RGAccountChanged = @"RGAccountChanged";
// Telegram's own apps allow 3 without Premium.
const NSUInteger RGMaxAccounts = 3;

// NSUserDefaults: [{ key, me, cookies (the session's, while another is
// live), used (when it was last live) }] and the live one's key.
static NSString * const kListKey = @"RGAccountList";
static NSString * const kCurrentKey = @"RGAccountKey";
static NSString * const kMain = @"main";

static NSString *currentKey;

// A request with a session's own cookies, not the live one's (nothing
// from its answer is kept).
static NSMutableURLRequest *requestAs(NSString *server, NSArray *cookies, NSString *path) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[server stringByAppendingString:path]]];
    r.HTTPShouldHandleCookies = NO;
    r.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    r.timeoutInterval = 30;
    [r setAllHTTPHeaderFields:[NSHTTPCookie requestHeaderFieldsWithCookies:cookies]];
    [r setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [r setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    return r;
}

static NSArray *cookiesOf(NSDictionary *entry) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *props in ([entry[@"cookies"] isKindOfClass:[NSArray class]] ? entry[@"cookies"] : @[])) {
        NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:props];
        if (c) [out addObject:c];
    }
    return out;
}

static NSMutableDictionary *unreadCounts, *unreadAskedAt;

@implementation RGAccounts

+ (NSString *)current {
    @synchronized(self) {
        if (!currentKey) currentKey = [[NSUserDefaults standardUserDefaults] stringForKey:kCurrentKey] ?: kMain;
        return currentKey;
    }
}

#pragma mark - folders

+ (NSString *)baseFor:(NSString *)key caches:(BOOL)caches {
    NSString *base = NSSearchPathForDirectoriesInDomains(caches ? NSCachesDirectory : NSLibraryDirectory, NSUserDomainMask, YES)[0];
    if ([key isEqualToString:kMain]) return base;
    return [[base stringByAppendingPathComponent:@"Accounts"] stringByAppendingPathComponent:key];
}

+ (NSString *)folder:(NSString *)name caches:(BOOL)caches {
    static NSMutableSet *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ made = [NSMutableSet set]; });
    NSString *path = [[self baseFor:[self current] caches:caches] stringByAppendingPathComponent:name];
    @synchronized(made) {
        if (![made containsObject:path]) {
            [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL];
            [made addObject:path];
        }
    }
    return path;
}

// An account's files, when it's dropped. "main" keeps the shared root
// folders: only its own folders in them go.
+ (void)deleteFilesOf:(NSString *)key {
    NSArray *paths;
    if ([key isEqualToString:kMain]) {
        NSString *caches = [self baseFor:kMain caches:YES], *library = [self baseFor:kMain caches:NO];
        paths = @[[caches stringByAppendingPathComponent:@"data"], [caches stringByAppendingPathComponent:@"media"],
                  [caches stringByAppendingPathComponent:@"stickers"], [library stringByAppendingPathComponent:@"Outbox"]];
    } else {
        paths = @[[self baseFor:key caches:YES], [self baseFor:key caches:NO]];
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        NSFileManager *fm = [[NSFileManager alloc] init];
        for (NSString *p in paths) [fm removeItemAtPath:p error:NULL];
    });
}

#pragma mark - the list

+ (NSMutableArray *)list {
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kListKey];
    NSMutableArray *out = [NSMutableArray array];
    for (id e in saved) if ([e isKindOfClass:[NSDictionary class]] && [e[@"key"] isKindOfClass:[NSString class]]) [out addObject:[e mutableCopy]];
    if (![self entry:[self current] in:out]) [out addObject:[@{ @"key": [self current] } mutableCopy]];
    return out;
}

+ (void)saveList:(NSArray *)list {
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kListKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSMutableDictionary *)entry:(NSString *)key in:(NSArray *)list {
    for (NSMutableDictionary *e in list) if ([e[@"key"] isEqualToString:key]) return e;
    return nil;
}

+ (NSArray *)others {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in [self list])
        if (![e[@"key"] isEqualToString:[self current]] && [e[@"me"] isKindOfClass:[NSDictionary class]]) [out addObject:e];
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"used"] ?: @0 compare:a[@"used"] ?: @0];
    }];
    return out;
}

+ (NSDictionary *)currentMe {
    NSDictionary *me = [self entry:[self current] in:[self list]][@"me"];
    return [me isKindOfClass:[NSDictionary class]] ? me : nil;
}

+ (NSInteger)unreadOf:(NSString *)key {
    NSNumber *n = unreadCounts[key];
    return n ? [n integerValue] : -1;
}

+ (void)refreshUnread:(void (^)(void))changed {
    if (!unreadCounts) { unreadCounts = [NSMutableDictionary dictionary]; unreadAskedAt = [NSMutableDictionary dictionary]; }
    NSString *server = [[RGAPI shared] server];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSDictionary *e in [self others]) {
        NSString *key = e[@"key"];
        NSArray *cookies = cookiesOf(e);
        if (!cookies.count || now - [unreadAskedAt[key] doubleValue] < 60) continue;
        unreadAskedAt[key] = @(now);
        [NSURLConnection sendAsynchronousRequest:requestAs(server, cookies, @"/api/v1/unread") queue:[NSOperationQueue mainQueue]
                               completionHandler:^(NSURLResponse *res, NSData *data, NSError *error) {
            id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if (![json isKindOfClass:[NSDictionary class]] || ![json[@"unread"] isKindOfClass:[NSNumber class]]) {
                [unreadAskedAt removeObjectForKey:key];   // (asked again next time)
                return;
            }
            if ([unreadCounts[key] isEqual:json[@"unread"]]) return;
            unreadCounts[key] = json[@"unread"];
            if (changed) changed();
        }];
    }
}

+ (BOOL)canGoBack {
    for (NSDictionary *e in [self list])
        if (![e[@"key"] isEqualToString:[self current]] && ([e[@"me"] isKindOfClass:[NSDictionary class]] || [e[@"cookies"] count])) return YES;
    return NO;
}

+ (BOOL)canAdd {
    return [self others].count + 1 < RGMaxAccounts;
}

+ (void)noteState:(NSDictionary *)state {
    if (![state isKindOfClass:[NSDictionary class]] || ![state[@"me"] isKindOfClass:[NSDictionary class]]) return;
    NSMutableArray *list = [self list];
    NSMutableDictionary *e = [self entry:[self current] in:list];
    // (Only what's shown: name, @username, phone, picture, color, id.)
    NSMutableDictionary *me = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"id", @"name", @"username", @"phone", @"photo", @"color"])
        if (state[@"me"][k] && state[@"me"][k] != [NSNull null]) me[k] = state[@"me"][k];
    if ([e[@"me"] isEqual:me]) return;
    e[@"me"] = me;
    [self saveList:list];
}

+ (NSString *)otherWithUser:(long long)userId {
    if (!userId) return nil;
    for (NSDictionary *e in [self others]) if ([e[@"me"][@"id"] longLongValue] == userId) return e[@"key"];
    return nil;
}

#pragma mark - cookies

+ (NSURL *)serverURL {
    return [NSURL URLWithString:[[RGAPI shared] server]];
}

+ (NSArray *)liveCookies {
    NSURL *url = [self serverURL];
    NSMutableArray *out = [NSMutableArray array];
    if (url) for (NSHTTPCookie *c in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url])
        if (c.properties) [out addObject:c.properties];
    return out;
}

// The live account's cookies into its entry (before another goes live).
+ (void)storeLive:(NSMutableArray *)list {
    NSMutableDictionary *e = [self entry:[self current] in:list];
    e[@"cookies"] = [self liveCookies];
    e[@"used"] = @([[NSDate date] timeIntervalSince1970]);
}

+ (void)activate:(NSString *)key list:(NSMutableArray *)list {
    NSHTTPCookieStorage *jar = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    NSURL *url = [self serverURL];
    if (url) for (NSHTTPCookie *c in [[jar cookiesForURL:url] copy]) [jar deleteCookie:c];
    NSMutableDictionary *e = [self entry:key in:list];
    for (NSDictionary *props in ([e[@"cookies"] isKindOfClass:[NSArray class]] ? e[@"cookies"] : @[])) {
        NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:props];
        if (c) [jar setCookie:c];
    }
    [e removeObjectForKey:@"cookies"];   // (live now: iOS's storage has them)
    e[@"used"] = @([[NSDate date] timeIntervalSince1970]);
    [self saveList:list];
    @synchronized(self) { currentKey = [key copy]; }
    [[NSUserDefaults standardUserDefaults] setObject:key forKey:kCurrentKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[RGAPI shared] accountSwitched];
    [[NSNotificationCenter defaultCenter] postNotificationName:RGAccountChanged object:nil];
}

#pragma mark - switching

+ (void)startAdding {
    NSMutableArray *list = [self list];
    [self storeLive:list];
    NSString *key = [[[NSUUID UUID] UUIDString] substringToIndex:8];
    [list addObject:[@{ @"key": key } mutableCopy]];
    [self activate:key list:list];
}

+ (void)switchTo:(NSString *)key {
    if ([key isEqualToString:[self current]]) return;
    NSMutableArray *list = [self list];
    if (![self entry:key in:list]) return;
    [self storeLive:list];
    [self activate:key list:list];
}

+ (BOOL)dropCurrent {
    NSMutableArray *others = [[self others] mutableCopy];
    // (Also one whose profile wasn't noted yet: it still has its session.)
    if (!others.count) for (NSDictionary *e in [self list])
        if (![e[@"key"] isEqualToString:[self current]] && [e[@"cookies"] count]) [others addObject:e];
    if (!others.count) return NO;
    NSString *gone = [self current];
    NSMutableArray *list = [self list];
    [list removeObject:[self entry:gone in:list]];
    [self activate:others[0][@"key"] list:list];
    [self deleteFilesOf:gone];
    return YES;
}

+ (void)logOutOthers {
    NSMutableArray *list = [self list];
    NSString *server = [[RGAPI shared] server];
    for (NSDictionary *e in [list copy]) {
        if ([e[@"key"] isEqualToString:[self current]]) continue;
        NSArray *cookies = cookiesOf(e);
        if (cookies.count) [self logOut:server cookies:cookies];
        [list removeObject:e];
        [self deleteFilesOf:e[@"key"]];
    }
    [self saveList:list];
}

// A session that isn't live: its state (for the token), then /logout,
// with its own cookie and nothing kept from the answers.
+ (void)logOut:(NSString *)server cookies:(NSArray *)cookies {
    NSMutableURLRequest *(^request)(NSString *) = ^NSMutableURLRequest *(NSString *path) { return requestAs(server, cookies, path); };
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    [NSURLConnection sendAsynchronousRequest:request(@"/api/v1/state") queue:queue completionHandler:^(NSURLResponse *res, NSData *data, NSError *error) {
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSString *csrf = [json isKindOfClass:[NSDictionary class]] && [json[@"csrf"] isKindOfClass:[NSString class]] ? json[@"csrf"] : nil;
        if (!csrf) return;
        NSMutableURLRequest *post = request(@"/api/v1/logout");
        post.HTTPMethod = @"POST";
        NSString *token = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)csrf,
            NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
        post.HTTPBody = [[@"_csrf=" stringByAppendingString:token] dataUsingEncoding:NSUTF8StringEncoding];
        [post setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        [NSURLConnection sendAsynchronousRequest:post queue:queue completionHandler:^(NSURLResponse *r2, NSData *d2, NSError *e2) {}];
    }];
}

@end
