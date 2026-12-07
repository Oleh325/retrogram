#import "RGAPI.h"

NSString * const RGServerKey = @"RGServer";
NSString * const RGDefaultServer = @"https://retrogram.duckdns.org";

@implementation RGAPI

+ (RGAPI *)shared {
    static RGAPI *api = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        api = [[RGAPI alloc] init];
        [api restoreCookies];
    });
    return api;
}

// The session cookie is kept in NSUserDefaults too: iOS writes its cookie
// storage to disk only now and then, so a closed app could lose it and
// start a new session (losing a login halfway, or a logged-in session).
static NSString * const RGCookiesKey = @"RGCookies";

- (void)saveCookies {
    NSURL *url = [NSURL URLWithString:[self server]];
    if (!url) return;
    NSMutableArray *saved = [NSMutableArray array];
    for (NSHTTPCookie *c in [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:url]) {
        if (c.properties) [saved addObject:c.properties];
    }
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:@{ @"server": [self server], @"cookies": saved } forKey:RGCookiesKey];
    [d synchronize];
}

- (void)restoreCookies {
    NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:RGCookiesKey];
    if (![saved[@"server"] isEqual:[self server]]) return;
    for (NSDictionary *props in saved[@"cookies"]) {
        NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:props];
        if (c) [[NSHTTPCookieStorage sharedHTTPCookieStorage] setCookie:c];
    }
}

- (NSString *)server {
    NSString *s = [[NSUserDefaults standardUserDefaults] stringForKey:RGServerKey];
    return s.length ? s : RGDefaultServer;
}

- (void)setServer:(NSString *)server {
    NSString *s = [server stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([s hasSuffix:@"/"]) s = [s substringToIndex:s.length - 1];
    if (s.length && [s rangeOfString:@"://"].location == NSNotFound) s = [@"https://" stringByAppendingString:s];
    [[NSUserDefaults standardUserDefaults] setObject:s forKey:RGServerKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    self.csrf = nil;
}

static NSString *formEscape(NSString *s) {
    return (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)s,
        NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
}

- (void)send:(NSMutableURLRequest *)req done:(RGAPIDone)done {
    if (req.timeoutInterval == 60) req.timeoutInterval = 45;   // (60 = not chosen; uploads choose more)
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    // Answers arrive and are parsed in the background (0.5.6: parsing a
    // big one froze the screen); the rest goes on on the main thread.
    static NSOperationQueue *background;
    if (!background) { background = [[NSOperationQueue alloc] init]; background.maxConcurrentOperationCount = 2; }
    [NSURLConnection sendAsynchronousRequest:req queue:background
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        id parsed = data.length && !error ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finish:response data:data error:error json:parsed done:done];
        });
    }];
}

- (void)finish:(NSURLResponse *)response data:(NSData *)data error:(NSError *)error json:(id)json done:(RGAPIDone)done {
    {
        if (error || ![response isKindOfClass:[NSHTTPURLResponse class]]) {
            done(0, nil, error.localizedDescription ?: @"Couldn't reach the server.");
            return;
        }
        NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
        [self saveCookies];
        // (0.7.5: a list is an answer too, e.g. the @ suggestions.)
        if (status < 300 && status != 204 && ![json isKindOfClass:[NSDictionary class]] && ![json isKindOfClass:[NSArray class]]) {
            // Not JSON (a page instead?): say what came, to find out why.
            NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
            if (body.length > 160) body = [body substringToIndex:160];
            done(status, nil, [NSString stringWithFormat:@"Unexpected answer (%ld): %@", (long)status, body]);
            return;
        }
        NSString *message = nil;
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSString *token = json[@"csrf"];
            if ([token isKindOfClass:[NSString class]]) self.csrf = token;
            if ([json[@"message"] isKindOfClass:[NSString class]]) message = json[@"message"];
        }
        if (status >= 400 && !message) {
            message = status == 503 ? @"The server is busy. Try again in a minute."
                : [NSString stringWithFormat:@"The server answered %ld.", (long)status];
        }
        done(status, json, status >= 400 ? message : nil);
    }
}

- (NSURL *)urlFor:(NSString *)path {
    return [NSURL URLWithString:[[self server] stringByAppendingString:path]];
}

- (void)get:(NSString *)path done:(RGAPIDone)done {
    NSURL *url = [self urlFor:path];
    if (!url) { done(0, nil, @"The server address isn't valid."); return; }
    [self send:[NSMutableURLRequest requestWithURL:url] done:done];
}

- (void)post:(NSString *)path fields:(NSDictionary *)fields done:(RGAPIDone)done {
    if (!self.csrf) {
        // No token yet: get one from the state first.
        [self get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
            if (!self.csrf) { done(status, json, error ?: @"Couldn't reach the server."); return; }
            [self post:path fields:fields done:done];
        }];
        return;
    }
    NSURL *url = [self urlFor:path];
    if (!url) { done(0, nil, @"The server address isn't valid."); return; }
    NSMutableArray *pairs = [NSMutableArray arrayWithObject:[@"_csrf=" stringByAppendingString:formEscape(self.csrf)]];
    for (NSString *key in fields) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", formEscape(key), formEscape([fields[key] description])]];
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.HTTPBody = [[pairs componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
    [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [self send:req done:done];
}

- (void)upload:(NSString *)path name:(NSString *)name data:(NSData *)data type:(NSString *)type done:(RGAPIDone)done {
    if (!self.csrf) {
        [self get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
            if (!self.csrf) { done(status, json, error ?: @"Couldn't reach the server."); return; }
            [self upload:path name:name data:data type:type done:done];
        }];
        return;
    }
    NSURL *url = [self urlFor:path];
    if (!url) { done(0, nil, @"The server address isn't valid."); return; }
    NSString *boundary = [NSString stringWithFormat:@"RGBoundary%08x%08x", arc4random(), arc4random()];
    NSMutableData *body = [NSMutableData data];
    NSString *head = [NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"_csrf\"\r\n\r\n%@\r\n"
        "--%@\r\nContent-Disposition: form-data; name=\"%@\"; filename=\"photo.jpg\"\r\nContent-Type: %@\r\n\r\n",
        boundary, self.csrf, boundary, name, type];
    [body appendData:[head dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:data];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.HTTPBody = body;
    [req setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
    req.timeoutInterval = 180;   // (a slow connection)
    [self send:req done:done];
}

@end
