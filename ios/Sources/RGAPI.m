#import "RGLang.h"
#import "RGPerf.h"
#import "RGAPI.h"

NSString * const RGMessageGone = @"RGMessageGone";
NSString * const RGServerKey = @"RGServer";
// (No default since 1.4.4: everyone runs their own server, or uses one
// they were given; the login screen asks for it.)
NSString * const RGDefaultServer = @"";

// An upload that says how far it got (1.3.1): NSURLConnection with a
// delegate (sendAsynchronousRequest tells nothing until the end). It runs
// in the common modes, so the percentage moves while a list scrolls.
@interface RGUploadTask : NSObject <NSURLConnectionDataDelegate>
@property (nonatomic, copy) void (^progress)(float sent);
@property (nonatomic, copy) void (^finished)(NSURLResponse *response, NSData *data, NSError *error);
@property (nonatomic, strong) NSURLResponse *response;
@property (nonatomic, strong) NSMutableData *data;
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) RGUploadTask *keepAlive;   // (until it's done)
@end

@implementation RGUploadTask

- (void)start:(NSURLRequest *)req {
    self.data = [NSMutableData data];
    self.keepAlive = self;
    self.connection = [[NSURLConnection alloc] initWithRequest:req delegate:self startImmediately:NO];
    [self.connection scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [self.connection start];
}

- (void)connection:(NSURLConnection *)c didSendBodyData:(NSInteger)written totalBytesWritten:(NSInteger)total totalBytesExpectedToWrite:(NSInteger)expected {
    if (self.progress && expected > 0) self.progress(MIN(1, (float)total / expected));
}

- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)response {
    self.response = response;
    self.data.length = 0;
}

- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data {
    [self.data appendData:data];
}

- (void)connectionDidFinishLoading:(NSURLConnection *)c {
    [self end:nil];
}

- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error {
    [self end:error];
}

- (void)end:(NSError *)error {
    if (self.finished) self.finished(self.response, self.data, error);
    self.finished = nil;
    self.progress = nil;
    self.connection = nil;
    self.keepAlive = nil;
}

@end

@interface RGAPI ()
@property (nonatomic, assign) NSUInteger rgGeneration;
@end

@implementation RGAPI

- (void)accountSwitched {
    self.rgGeneration++;
    self.csrf = nil;
    [self saveCookies];
}

// An answer for the account that asked: dropped after a switch.
- (RGAPIDone)guarded:(RGAPIDone)done {
    NSUInteger generation = self.rgGeneration;
    return ^(NSInteger status, id json, NSString *error) {
        if (self.rgGeneration != generation) return;
        done(status, json, error);
    };
}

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

// 1.10.4: the phone's time zone for the server's own date lines ("last
// seen ..."), as the website's rg_tz cookie: <unix>.<minutes east> from
// the start of 2013 and at every change up to a year ahead.
static NSString *zoneHeader(void) {
    static NSString *made;
    static NSString *madeFor;
    NSTimeZone *tz = [NSTimeZone systemTimeZone];
    NSString *key = [NSString stringWithFormat:@"%@|%ld", tz.name, (long)([[NSDate date] timeIntervalSince1970] / 86400)];
    if (made && [madeFor isEqualToString:key]) return made;
    NSMutableArray *parts = [NSMutableArray array];
    NSDate *at = [NSDate dateWithTimeIntervalSince1970:1356998400];   // 2013-01-01
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:366 * 86400];
    [parts addObject:[NSString stringWithFormat:@"%lld.%ld", (long long)[at timeIntervalSince1970], (long)([tz secondsFromGMTForDate:at] / 60)]];
    while (parts.count < 80) {
        NSDate *next = [tz nextDaylightSavingTimeTransitionAfterDate:at];
        if (!next || [next compare:until] == NSOrderedDescending || [next compare:at] != NSOrderedDescending) break;
        at = next;
        [parts addObject:[NSString stringWithFormat:@"%lld.%ld", (long long)[at timeIntervalSince1970], (long)([tz secondsFromGMTForDate:at] / 60)]];
    }
    made = [parts componentsJoinedByString:@"_"];
    madeFor = key;
    return made;
}

- (void)send:(NSMutableURLRequest *)req done:(RGAPIDone)done {
    [req setValue:zoneHeader() forHTTPHeaderField:@"X-RG-TZ"];
    [req setValue:[RGLang current] forHTTPHeaderField:@"X-RG-Lang"];
    done = [self guarded:done];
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
        id parsed = nil;
        { RGPERF("api.parse"); parsed = data.length && !error ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil; }
        dispatch_async(dispatch_get_main_queue(), ^{
            RGPERF("api.done");
            [self finish:response data:data error:error json:parsed done:done];
        });
    }];
}

- (void)finish:(NSURLResponse *)response data:(NSData *)data error:(NSError *)error json:(id)json done:(RGAPIDone)done {
    {
        if (error || ![response isKindOfClass:[NSHTTPURLResponse class]]) {
            done(0, nil, error.localizedDescription ?: RGL(@"Couldn't reach the server."));
            return;
        }
        NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
        [self saveCookies];
        // (0.7.5: a list is an answer too, e.g. the @ suggestions.)
        if (status < 300 && status != 204 && ![json isKindOfClass:[NSDictionary class]] && ![json isKindOfClass:[NSArray class]]) {
            // Not JSON (a page instead?): say what came, to find out why.
            NSString *body = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
            if (body.length > 160) body = [body substringToIndex:160];
            done(status, nil, [NSString stringWithFormat:RGL(@"Unexpected answer (%ld): %@"), (long)status, body]);
            return;
        }
        NSString *message = nil;
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSString *token = json[@"csrf"];
            if ([token isKindOfClass:[NSString class]]) self.csrf = token;
            if ([json[@"message"] isKindOfClass:[NSString class]]) message = json[@"message"];
            if (status >= 400 && [json[@"error"] isEqual:@"gone"])
                [[NSNotificationCenter defaultCenter] postNotificationName:RGMessageGone object:nil userInfo:@{ @"path": response.URL.path ?: @"" }];
        }
        if (status >= 400 && !message) {
            message = status == 503 ? RGL(@"The server is busy. Try again in a minute.")
                : [NSString stringWithFormat:RGL(@"The server answered %ld."), (long)status];
        }
        done(status, json, status >= 400 ? message : nil);
    }
}

- (NSURL *)urlFor:(NSString *)path {
    return [NSURL URLWithString:[[self server] stringByAppendingString:path]];
}

- (void)get:(NSString *)path done:(RGAPIDone)done {
    NSURL *url = [self urlFor:path];
    if (!url) { done(0, nil, RGL(@"The server address isn't valid.")); return; }
    [self send:[NSMutableURLRequest requestWithURL:url] done:done];
}

- (void)post:(NSString *)path fields:(NSDictionary *)fields done:(RGAPIDone)done {
    if (!self.csrf) {
        // No token yet: get one from the state first.
        [self get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
            if (!self.csrf) { done(status, json, error ?: RGL(@"Couldn't reach the server.")); return; }
            [self post:path fields:fields done:done];
        }];
        return;
    }
    NSURL *url = [self urlFor:path];
    if (!url) { done(0, nil, RGL(@"The server address isn't valid.")); return; }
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
    [self upload:path name:name data:data type:type progress:nil done:done];
}

- (void)upload:(NSString *)path name:(NSString *)name data:(NSData *)data type:(NSString *)type
      progress:(void (^)(float sent))progress done:(RGAPIDone)done {
    [self upload:path name:name data:data type:type filename:nil fields:nil progress:progress done:done];
}

- (void)upload:(NSString *)path name:(NSString *)name data:(NSData *)data type:(NSString *)type
      filename:(NSString *)filename fields:(NSDictionary *)fields progress:(void (^)(float sent))progress done:(RGAPIDone)done {
    if (!self.csrf) {
        [self get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
            if (!self.csrf) { done(status, json, error ?: RGL(@"Couldn't reach the server.")); return; }
            [self upload:path name:name data:data type:type filename:filename fields:fields progress:progress done:done];
        }];
        return;
    }
    NSURL *url = [self urlFor:path];
    if (!url) { done(0, nil, RGL(@"The server address isn't valid.")); return; }
    NSString *boundary = [NSString stringWithFormat:@"RGBoundary%08x%08x", arc4random(), arc4random()];
    NSMutableData *body = [NSMutableData data];
    NSMutableString *head = [NSMutableString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"_csrf\"\r\n\r\n%@\r\n", boundary, self.csrf];
    for (NSString *key in fields)
        [head appendFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n", boundary, key, fields[key]];
    // (A name with quotes or line breaks would break the form: those go.)
    NSString *fname = [[(filename.length ? filename : @"photo.jpg") componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"\"\r\n\\/"]] componentsJoinedByString:@"_"];
    [head appendFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"; filename=\"%@\"\r\nContent-Type: %@\r\n\r\n", boundary, name, fname, type];
    [body appendData:[head dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:data];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.HTTPBody = body;
    [req setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
    req.timeoutInterval = 180;   // (a slow connection)
    if (!progress) { [self send:req done:done]; return; }
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:zoneHeader() forHTTPHeaderField:@"X-RG-TZ"];
    [req setValue:[RGLang current] forHTTPHeaderField:@"X-RG-Lang"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    RGUploadTask *task = [[RGUploadTask alloc] init];
    task.progress = progress;
    done = [self guarded:done];
    task.finished = ^(NSURLResponse *response, NSData *body, NSError *error) {
        id parsed = body.length && !error ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
        [self finish:response data:body error:error json:parsed done:done];
    };
    [task start:req];
}

@end
