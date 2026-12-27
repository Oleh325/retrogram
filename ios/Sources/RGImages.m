#import "RGLang.h"
#import <Accelerate/Accelerate.h>
#import "RGPerf.h"
#import "RGImages.h"
#import "RGAPI.h"
#import <ImageIO/ImageIO.h>

static NSCache *drawn;                 // finished pictures, by key
static NSCache *fulls;                 // full-size pictures (big: only a few)
static NSCache *animations;            // video stickers' frames (1.1.17)
static NSMutableDictionary *localFiles; // url -> a file on the phone (1.1.18)
static NSMutableDictionary *waiting;   // url -> blocks waiting for its data
static NSMutableArray *queue;          // urls not started yet
static NSInteger active;
static NSMutableDictionary *running;   // url -> its RGImageFetch (0.5.6: can be cancelled)
static dispatch_queue_t drawing;
static const NSInteger kMaxActive = 3;
// Emoji pictures (/emoji/...) have their own 1 (1.4.2): the server can take
// seconds for a new one, and a chat full of them held every photo back.
static const NSInteger kMaxEmoji = 1;   // (iOS opens only a few connections to one server: uploads and polls need theirs)
static NSInteger activeEmoji = 0;
static NSMutableDictionary *owners;    // url -> the screen it was asked for (1.4.4)
// Emoji pictures (ours, and 1.20.0's custom emoji) have download slots
// of their own (kMaxEmoji).
static NSString * const kCustomEmoji = @"/api/v1/custom-emoji/";
static BOOL isEmojiURL(NSString *url) {
    return [url hasPrefix:@"/emoji/"] || [url hasPrefix:kCustomEmoji];
}
static NSString *focusKey;

// One download that can be stopped (sendAsynchronousRequest can't be).
@interface RGImageFetch : NSObject <NSURLConnectionDataDelegate>
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSMutableData *data;
@property (nonatomic, assign) NSInteger status;
@property (nonatomic, assign) BOOL offline;   // failed for want of a connection (0.5.7)
@property (nonatomic, assign) BOOL keepable;  // the server says it never changes (0.6.2)
@property (nonatomic, copy) void (^done)(NSData *data);   // nil data: failed
@end

@implementation RGImageFetch
- (void)start:(NSURLRequest *)req {
    self.data = [NSMutableData data];
    self.connection = [[NSURLConnection alloc] initWithRequest:req delegate:self startImmediately:YES];
}
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)response {
    self.status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    // Only a file the server vouches for (?u= matched it: a max-age) goes on
    // disk; a stale link once saved another picture under that name.
    NSString *cache = self.status ? [((NSHTTPURLResponse *)response).allHeaderFields[@"Cache-Control"] description] : nil;
    self.keepable = cache && [cache rangeOfString:@"max-age"].location != NSNotFound && [cache rangeOfString:@"no-store"].location == NSNotFound;
}
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data { [self.data appendData:data]; }
- (void)connectionDidFinishLoading:(NSURLConnection *)c { [self finish:self.status == 200 && self.data.length ? self.data : nil]; }
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error {
    // No network, or the server out of reach: worth trying again later.
    NSInteger code = error.code;
    self.offline = [error.domain isEqualToString:NSURLErrorDomain] &&
        (code == NSURLErrorNotConnectedToInternet || code == NSURLErrorNetworkConnectionLost ||
         code == NSURLErrorTimedOut || code == NSURLErrorCannotFindHost || code == NSURLErrorCannotConnectToHost ||
         code == NSURLErrorDNSLookupFailed || code == NSURLErrorInternationalRoamingOff || code == NSURLErrorDataNotAllowed);
    [self finish:nil];
}
- (void)cancel {
    [self.connection cancel];
    self.offline = NO;
    [self finish:nil];
}
- (void)finish:(NSData *)data {
    void (^done)(NSData *) = self.done;
    self.done = nil;
    self.connection = nil;
    if (done) done(data);
}
@end

// ---- The emoji pack's download (1.4.4) ----
NSString * const RGEmojiPackChanged = @"RGEmojiPackChanged";
static NSDictionary *packState;   // { state, got, total, count } for the preparing screen

static void setPackState(NSString *state, long long got, long long total) {
    packState = @{ @"state": state, @"got": @(got), @"total": @(total) };
    [[NSNotificationCenter defaultCenter] postNotificationName:RGEmojiPackChanged object:nil];
}

// The pack's download, with progress (sendAsynchronousRequest has none).
@interface RGPackDownload : NSObject <NSURLConnectionDataDelegate>
@property (nonatomic) NSMutableData *data;
@property (nonatomic) long long expected;
@property (nonatomic) NSInteger code;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) void (^done)(NSInteger code, NSData *data, NSString *version);
@property (nonatomic) NSURLConnection *connection;
@end

@implementation RGPackDownload
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)response {
    NSHTTPURLResponse *r = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
    self.code = r.statusCode;
    if (r.allHeaderFields[@"X-Pack-Version"]) self.version = r.allHeaderFields[@"X-Pack-Version"];
    if (response.expectedContentLength > 0) self.expected = response.expectedContentLength;
    self.data = [NSMutableData dataWithCapacity:(NSUInteger)MAX(self.expected, 0)];
}
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data {
    [self.data appendData:data];
    if (self.code == 200) setPackState(@"downloading", self.data.length, self.expected);
}
- (void)connectionDidFinishLoading:(NSURLConnection *)c {
    self.done(self.code, self.data, self.version);
    self.connection = nil;
}
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error {
    self.done(0, nil, nil);
    self.connection = nil;
}
@end


@implementation RGImages

+ (void)initialize {
    if (self != [RGImages class]) return;
    drawn = [[NSCache alloc] init];
    drawn.countLimit = 300;
    fulls = [[NSCache alloc] init];
    fulls.countLimit = 4;
    animations = [[NSCache alloc] init];
    animations.countLimit = 3;
    waiting = [NSMutableDictionary dictionary];
    queue = [NSMutableArray array];
    owners = [NSMutableDictionary dictionary];
    running = [NSMutableDictionary dictionary];
    drawing = dispatch_queue_create("retrogram.images", DISPATCH_QUEUE_SERIAL);
    [[NSFileManager defaultManager] createDirectoryAtPath:[self folder] withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *old = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"images"];
    dispatch_async(drawing, ^{ [[NSFileManager defaultManager] removeItemAtPath:old error:NULL]; });
}

+ (NSString *)folder {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
    // images2 (0.6.2): "images" may hold wrong pictures saved under other
    // files' names (see keepable); it's dropped once.
    return [caches stringByAppendingPathComponent:@"images2"];
}

// Disk name for a link that never changes (?u=), else nil. Unique ids are
// [A-Za-z0-9_-]; the server name keeps two servers' files apart.
+ (NSString *)diskPath:(NSString *)url {
    NSRange u = [url rangeOfString:@"?u="];
    NSString *key;
    if (u.location != NSNotFound) key = [url substringFromIndex:u.location + 3];
    // Emoji pictures (reactions, 0.9.8): their link names the picture and
    // its version (?v=), so it never changes either.
    else if ([url hasPrefix:@"/emoji/"] && [url rangeOfString:@"?v="].location != NSNotFound) key = [@"emoji-" stringByAppendingString:[url substringFromIndex:7]];
    // (1.20.0) Custom emoji: their link names the emoji (an id Telegram
    // never reuses); kept for good like the emoji ("-emoji-" files).
    else if ([url hasPrefix:kCustomEmoji]) key = [@"emoji-c" stringByAppendingString:[url substringFromIndex:kCustomEmoji.length]];
    else return nil;
    NSString *name = [NSString stringWithFormat:@"%lu-%@", (unsigned long)[[RGAPI shared].server hash], key];
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"] invertedSet];
    name = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    return [[self folder] stringByAppendingPathComponent:name];
}

+ (void)useLocal:(NSString *)file forURL:(NSString *)url {
    if (!file.length || !url.length) return;
    if (!localFiles) localFiles = [NSMutableDictionary dictionary];
    if ([localFiles[url] isEqualToString:file]) return;
    localFiles[url] = file;
    NSRange u = [url rangeOfString:@"?u="];
    NSString *path = u.location != NSNotFound && NSMaxRange(u) < url.length ? [self diskPath:url] : nil;
    if (path) dispatch_async(drawing, ^{
        NSFileManager *fm = [[NSFileManager alloc] init];
        if (![fm fileExistsAtPath:path]) [fm copyItemAtPath:file toPath:path error:NULL];
    });
}

// A sticker's picture: /sticker/<id>?u=<uid>&m=still|anim&s=... on disk.
+ (BOOL)isStickerFile:(NSString *)name {
    return [name rangeOfString:@"_m_still_s_"].location != NSNotFound || [name rangeOfString:@"_m_anim_s_"].location != NSNotFound;
}

// Emoji pictures (reactions) are kept for good: never cleared (1.1.18).
+ (BOOL)isEmojiFile:(NSString *)name {
    return [name rangeOfString:@"-emoji-"].location != NSNotFound;
}

+ (NSDictionary *)usage {
    NSFileManager *fm = [[NSFileManager alloc] init];
    NSString *folder = [self folder];
    unsigned long long images = 0, stickers = 0;
    for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL]) {
        if ([self isEmojiFile:name]) continue;
        unsigned long long n = [[fm attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL] fileSize];
        if ([self isStickerFile:name]) stickers += n; else images += n;
    }
    return @{ @"images": @(images), @"stickers": @(stickers) };
}

+ (void)clearImages:(BOOL)images stickers:(BOOL)stickers {
    if (!images && !stickers) return;
    [drawn removeAllObjects];
    [fulls removeAllObjects];
    if (stickers) [animations removeAllObjects];
    NSString *folder = [self folder];
    dispatch_async(drawing, ^{
        NSFileManager *fm = [[NSFileManager alloc] init];
        for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL]) {
            if ([self isEmojiFile:name]) continue;
            BOOL sticker = [self isStickerFile:name];
            if ((sticker && stickers) || (!sticker && images))
                [fm removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
        }
    });
}

// 1.10.0: another account. Files kept by their unique id are the same for
// everyone; what's drawn in memory goes (a link without one names another
// file in another session).
+ (void)accountChanged {
    [drawn removeAllObjects];
    [fulls removeAllObjects];
    [animations removeAllObjects];
}

+ (void)clearAll {
    [drawn removeAllObjects];
    [fulls removeAllObjects];
    [animations removeAllObjects];
    [localFiles removeAllObjects];
    NSString *folder = [self folder];
    dispatch_async(drawing, ^{
        NSFileManager *fm = [[NSFileManager alloc] init];
        for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL])
            if (![self isEmojiFile:name]) [fm removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
    });
}

+ (BOOL)haveFile:(NSString *)url {
    if (!url.length) return NO;
    if (localFiles[url] && [[NSFileManager defaultManager] fileExistsAtPath:localFiles[url]]) return YES;
    if ([fulls objectForKey:url]) return YES;
    NSString *path = [self diskPath:url];
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

#pragma mark - fetching

// Gets the file's bytes (disk, else the server) and calls back on the
// drawing queue.
// The emoji pack (1.4.4): Telegram's emoji pictures from this server,
// downloaded at once (GET /api/v1/emoji/pack) when the server has a new
// version, kept in Application Support/RGEmoji. An /emoji/ picture in it
// is never asked for.
static NSMutableSet *packNames;

static NSString *packFolder(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *base = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
        dir = [base stringByAppendingPathComponent:@"RGEmoji"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    });
    return dir;
}

// (Also asked from the background, where rows are measured: 1.6.1.)
static NSString *bundledEmoji(NSString *url) {
    if (![url hasPrefix:@"/emoji/"]) return nil;
    NSString *name = [[url substringFromIndex:7] componentsSeparatedByString:@"?"][0];
    if (![name hasSuffix:@".png"]) return nil;
    name = [name stringByDeletingPathExtension];
    @synchronized ([RGImages class]) {
        if (!packNames) {
            NSMutableSet *names = [NSMutableSet set];
            for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:packFolder() error:NULL])
                if ([f hasSuffix:@".png"]) [names addObject:[f stringByDeletingPathExtension]];
            packNames = names;
        }
        if (![packNames containsObject:name]) return nil;
    }
    return [packFolder() stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
}

+ (BOOL)packHas:(NSString *)url {
    return bundledEmoji(url) != nil;
}

static NSString * const RGEmojiPackKey = @"RGEmojiPackVersion";
static BOOL packBusy;
static RGPackDownload *packDownload;

+ (BOOL)hasEmojiPack {
    return [[[NSUserDefaults standardUserDefaults] stringForKey:RGEmojiPackKey] length] > 0;
}

+ (NSDictionary *)emojiPackState {
    return packState;
}

// (Asked at launch, before login too, and on coming back; a server still
// making its pack, or no network, is asked again: every 10 s while the
// phone has none, then every minute.)
static int packRetries;
+ (void)retryEmojiPack:(NSString *)state {
    packBusy = NO;
    setPackState(state, 0, 0);
    if (++packRetries > 120) return;
    int64_t wait = [self hasEmojiPack] ? 60 : 10;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, wait * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self updateEmojiPack]; });
}

+ (void)updateEmojiPack {
    if (packBusy || ![[[RGAPI shared] server] length]) return;
    packBusy = YES;
    if (!packState || [packState[@"state"] isEqualToString:@"done"]) setPackState(@"checking", 0, 0);
    [[RGAPI shared] get:@"/api/v1/emoji/pack?info=1" done:^(NSInteger status, id json, NSString *error) {
        NSString *version = [json isKindOfClass:[NSDictionary class]] && [json[@"version"] isKindOfClass:[NSString class]] ? json[@"version"] : nil;
        NSString *have = [[NSUserDefaults standardUserDefaults] stringForKey:RGEmojiPackKey];
        if (!version) {
            BOOL making = [json isKindOfClass:[NSDictionary class]] && [json[@"error"] isEqual:@"making"];
            [self retryEmojiPack:making ? @"making" : status == 0 ? @"offline" : @"failed"];
            return;
        }
        if ([version isEqualToString:have]) { packBusy = NO; packRetries = 0; setPackState(@"done", 0, 0); return; }
        long long bytes = [json[@"bytes"] respondsToSelector:@selector(longLongValue)] ? [json[@"bytes"] longLongValue] : 0;
        setPackState(@"downloading", 0, bytes);
        NSURL *u = [NSURL URLWithString:[[RGAPI shared].server stringByAppendingString:@"/api/v1/emoji/pack"]];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
        req.timeoutInterval = 60;
        req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        packDownload = [[RGPackDownload alloc] init];
        packDownload.expected = bytes;
        packDownload.version = version;
        packDownload.done = ^(NSInteger code, NSData *data, NSString *got) {
            packDownload = nil;
            if (code != 200 || data.length < 6) { [self retryEmojiPack:code == 0 ? @"offline" : @"failed"]; return; }
            setPackState(@"unpacking", 0, 0);
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSMutableSet *names = [self unpackEmoji:data];
                dispatch_async(dispatch_get_main_queue(), ^{
                    packBusy = NO;
                    if (!names) { [self retryEmojiPack:@"failed"]; return; }
                    packRetries = 0;
                    // (Kept for good: a new version only adds or replaces.)
                    @synchronized ([RGImages class]) { if (packNames) [packNames unionSet:names]; else packNames = names; }
                    [drawn removeAllObjects];   // (pictures fetched before give way)
                    [[NSUserDefaults standardUserDefaults] setObject:got ?: version forKey:RGEmojiPackKey];
                    [[NSUserDefaults standardUserDefaults] synchronize];
                    setPackState(@"done", 0, 0);
                });
            });
        };
        // (Common modes: it goes on while a list scrolls.)
        NSURLConnection *c = [[NSURLConnection alloc] initWithRequest:req delegate:packDownload startImmediately:NO];
        [c scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        packDownload.connection = c;
        [c start];
    }];
}

// "RGEP1\n", then per picture: name length (1 byte), name, length (4
// bytes, big-endian), PNG. nil when it isn't one.
+ (NSMutableSet *)unpackEmoji:(NSData *)data {
    const uint8_t *b = data.bytes;
    NSUInteger n = data.length, i = 6;
    if (memcmp(b, "RGEP1\n", 6) != 0) return nil;
    NSMutableSet *names = [NSMutableSet set];
    NSString *dir = packFolder();
    while (i < n) {
        NSUInteger nameLen = b[i++];
        if (i + nameLen + 4 > n) break;
        NSString *name = [[NSString alloc] initWithBytes:b + i length:nameLen encoding:NSASCIIStringEncoding];
        i += nameLen;
        NSUInteger len = ((NSUInteger)b[i] << 24) | ((NSUInteger)b[i + 1] << 16) | ((NSUInteger)b[i + 2] << 8) | b[i + 3];
        i += 4;
        if (i + len > n) break;
        // (Names are codepoints and dashes only: nothing else becomes a path.)
        if (name.length && [name rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef-"] invertedSet]].location == NSNotFound) {
            [[data subdataWithRange:NSMakeRange(i, len)] writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
            [names addObject:name];
        }
        i += len;
    }
    return names;
}

+ (void)data:(NSString *)url done:(void (^)(NSData *data))done {
    NSString *local = localFiles[url] ?: bundledEmoji(url);
    if (local) {
        dispatch_async(drawing, ^{
            NSData *data = [NSData dataWithContentsOfFile:local];
            if (data.length) { done(data); return; }
            dispatch_async(dispatch_get_main_queue(), ^{ [localFiles removeObjectForKey:url]; [self data:url done:done]; });
        });
        return;
    }
    NSString *path = [self diskPath:url];
    if (path) {
        dispatch_async(drawing, ^{
            NSData *data = [NSData dataWithContentsOfFile:path];
            if (data.length) { done(data); return; }
            dispatch_async(dispatch_get_main_queue(), ^{ [self fetch:url done:done]; });
        });
        return;
    }
    [self fetch:url done:done];
}

+ (void)fetch:(NSString *)url done:(void (^)(NSData *data))done {
    owners[url] = focusKey ?: @"";   // (asked again: wanted by this screen now)
    NSMutableArray *blocks = waiting[url];
    if (blocks) {
        [blocks addObject:[done copy]];
        if ([queue containsObject:url]) { [queue removeObject:url]; [queue addObject:url]; }
        return;
    }
    waiting[url] = [NSMutableArray arrayWithObject:[done copy]];
    [queue addObject:url];
    [self next];
}

// (1.6.1: kept as a ranking, so pictures asked for later still go in
// this order: most are first looked for on disk, and only then queued,
// after this was called, so the sticker panel loaded from the bottom up.)
static NSDictionary *ranks;   // url -> its place (NSNumber)

+ (void)prioritize:(NSArray *)urls {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    for (NSString *url in urls) {
        if ([url isKindOfClass:[NSString class]] && !r[url]) r[url] = @(r.count);
    }
    ranks = r;
    [self next];
}

// The ranked url to fetch first (that a slot is free for), or nil.
+ (NSString *)rankedNext {
    if (!ranks.count) return nil;
    NSString *best = nil;
    NSInteger bestRank = NSIntegerMax;
    for (NSString *u in queue) {
        NSNumber *r = ranks[u];
        if (!r || [r integerValue] >= bestRank) continue;
        BOOL emoji = isEmojiURL(u);
        if (emoji ? activeEmoji >= kMaxEmoji : active >= kMaxActive) continue;
        best = u;
        bestRank = [r integerValue];
    }
    return best;
}

+ (void)next {
    for (;;) {
        // Newest first: what was just scrolled to matters most; an emoji
        // only while one of its own slots is free, others likewise.
        // (1.4.4: the shown screen's first.)
        NSString *url = [self rankedNext];
        for (int pass = 0; pass < 2 && !url; pass++) {
            for (NSString *u in [queue reverseObjectEnumerator]) {
                if (pass == 0 && ![owners[u] isEqual:focusKey ?: @""]) continue;
                BOOL emoji = isEmojiURL(u);
                if (emoji ? activeEmoji < kMaxEmoji : active < kMaxActive) { url = u; break; }
            }
        }
        if (!url) {
            if ([self makeRoom]) continue;
            break;
        }
        BOOL isEmoji = isEmojiURL(url);
        [queue removeObject:url];
        if (isEmoji) activeEmoji++; else active++;
        NSURL *u = [NSURL URLWithString:[[RGAPI shared].server stringByAppendingString:url]];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
        req.timeoutInterval = 60;
        RGImageFetch *fetch = [[RGImageFetch alloc] init];
        running[url] = fetch;
        __weak RGImageFetch *weakFetch = fetch;
        fetch.done = ^(NSData *ok) {
            if (isEmoji) activeEmoji--; else active--;
            [running removeObjectForKey:url];
            if (!ok && weakFetch.offline) {
                // Offline (0.5.7): the loader keeps turning, and it's asked
                // again every 3 s until the phone is back online (or the ✕).
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    if (waiting[url] && !running[url] && ![queue containsObject:url]) {
                        [queue addObject:url];
                        [self next];
                    }
                });
                [self next];
                return;
            }
            NSArray *blocks = waiting[url];
            [waiting removeObjectForKey:url];
            [owners removeObjectForKey:url];
            NSString *path = weakFetch.keepable ? [self diskPath:url] : nil;
            dispatch_async(drawing, ^{
                if (ok && path) [ok writeToFile:path atomically:YES];
                for (void (^b)(NSData *) in blocks) b(ok);
            });
            [self next];
        };
        [fetch start:req];
    }
}

+ (void)setFocus:(NSString *)focus {
    focus = focus ?: @"";
    if ([focus isEqual:focusKey]) return;
    focusKey = [focus copy];
    [self next];
}

// The shown screen has a picture waiting and every slot is taken: one of
// another screen's goes back in the queue (behind; its waiters keep
// waiting, and it starts over later).
+ (BOOL)makeRoom {
    BOOL wanted = NO;
    for (NSString *u in queue) if (!isEmojiURL(u) && [owners[u] isEqual:focusKey ?: @""]) { wanted = YES; break; }
    if (!wanted || active < kMaxActive) return NO;
    for (NSString *url in [running allKeys]) {
        if (isEmojiURL(url) || [owners[url] isEqual:focusKey ?: @""]) continue;
        RGImageFetch *fetch = running[url];
        fetch.done = nil;
        [fetch.connection cancel];
        fetch.connection = nil;
        [running removeObjectForKey:url];
        active--;
        [queue insertObject:url atIndex:0];
        return YES;
    }
    return NO;
}

+ (BOOL)isLoading:(NSString *)url {
    return url.length && waiting[url] != nil;
}

// Stops a download (the loader's ✕): not started yet, it's dropped; running,
// the connection is cancelled. Everyone waiting for it gets nil (failed),
// which puts their download arrow back.
+ (void)cancel:(NSString *)url {
    if (!url.length || !waiting[url]) return;
    RGImageFetch *fetch = running[url];
    if (fetch) { [fetch cancel]; return; }
    [queue removeObject:url];
    NSArray *blocks = waiting[url];
    [waiting removeObjectForKey:url];
    [owners removeObjectForKey:url];
    dispatch_async(drawing, ^{
        for (void (^b)(NSData *) in blocks) b(nil);
    });
}

#pragma mark - drawing

+ (UIImage *)cached:(NSString *)url key:(NSString *)key {
    return url.length ? [drawn objectForKey:key] : nil;
}

static void roundedPath(CGContextRef c, CGRect r, UIEdgeInsets k) {
    CGFloat x0 = CGRectGetMinX(r), y0 = CGRectGetMinY(r), x1 = CGRectGetMaxX(r), y1 = CGRectGetMaxY(r);
    // top = top-left, left = top-right, bottom = bottom-right, right = bottom-left
    CGContextMoveToPoint(c, x0 + k.top, y0);
    CGContextAddArcToPoint(c, x1, y0, x1, y1, k.left);
    CGContextAddArcToPoint(c, x1, y1, x0, y1, k.bottom);
    CGContextAddArcToPoint(c, x0, y1, x0, y0, k.right);
    CGContextAddArcToPoint(c, x0, y0, x1, y0, k.top);
    CGContextClosePath(c);
}

// Draws image filling size (cropped to keep its aspect), clipped.
static UIImage *render(UIImage *image, CGSize size, BOOL circle, UIEdgeInsets corners) {
    if (!image || size.width < 1 || size.height < 1) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = CGRectMake(0, 0, size.width, size.height);
    if (circle) CGContextAddEllipseInRect(c, r);
    else roundedPath(c, r, corners);
    CGContextClip(c);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGSize s = image.size;
    CGFloat scale = MAX(size.width / s.width, size.height / s.height);
    CGSize d = CGSizeMake(s.width * scale, s.height * scale);
    [image drawInRect:CGRectMake((size.width - d.width) / 2, (size.height - d.height) / 2, d.width, d.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

+ (NSString *)circleKey:(NSString *)url side:(CGFloat)side {
    return [NSString stringWithFormat:@"c%.0f|%@", side, url];
}

+ (UIImage *)cachedCircle:(NSString *)url side:(CGFloat)side {
    return [self cached:url key:[self circleKey:url side:side]];
}

+ (void)circle:(NSString *)url side:(CGFloat)side done:(RGImageDone)done {
    [self drawn:url key:[self circleKey:url side:side] make:^UIImage *(UIImage *image) {
        return render(image, CGSizeMake(side, side), YES, UIEdgeInsetsZero);
    } done:done];
}

+ (NSString *)photoKey:(NSString *)url size:(CGSize)size corners:(UIEdgeInsets)k {
    return [NSString stringWithFormat:@"p%.0fx%.0f|%.0f,%.0f,%.0f,%.0f|%@", size.width, size.height, k.top, k.left, k.bottom, k.right, url];
}

+ (UIImage *)cachedPhoto:(NSString *)url size:(CGSize)size corners:(UIEdgeInsets)corners {
    return [self cached:url key:[self photoKey:url size:size corners:corners]];
}

+ (void)photo:(NSString *)url size:(CGSize)size corners:(UIEdgeInsets)corners done:(RGImageDone)done {
    [self drawn:url key:[self photoKey:url size:size corners:corners] make:^UIImage *(UIImage *image) {
        return render(image, size, NO, corners);
    } done:done];
}

// (1.21.2) A full picture decoded at its own pixels (render() drew it at
// the screen's scale: a 2560 px picture sent as a file took 80 MB and iOS
// ended the app), at most kFullSide on its longer side: bigger ones are
// shrunk by ImageIO while decoding, never decoded whole.
static const CGFloat kFullSide = 2048;
static UIImage *fullPicture(NSData *data) {
    if (!data.length) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return nil;
    NSDictionary *props = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(src, 0, NULL);
    CGFloat w = [props[(__bridge id)kCGImagePropertyPixelWidth] floatValue], h = [props[(__bridge id)kCGImagePropertyPixelHeight] floatValue];
    UIImage *out = nil;
    if (MAX(w, h) > kFullSide) {
        NSDictionary *opts = @{ (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @(kFullSide) };
        CGImageRef t = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
        if (t) { out = [UIImage imageWithCGImage:t]; CGImageRelease(t); }
    }
    CFRelease(src);
    if (!out) out = [UIImage imageWithData:data];
    if (!out || out.size.width < 1 || out.size.height < 1) return nil;
    // (Decoded now, at scale 1: its own pixels.)
    UIGraphicsBeginImageContextWithOptions(out.size, NO, 1);
    [out drawInRect:CGRectMake(0, 0, out.size.width, out.size.height)];
    UIImage *decoded = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return decoded;
}

+ (void)full:(NSString *)url done:(RGImageDone)done {
    if (!url.length) { done(nil); return; }
    UIImage *have = [fulls objectForKey:url];
    if (have) { done(have); return; }
    [self data:url done:^(NSData *data) {
        // Decode now (UIImage decodes lazily, on the main thread, when drawn).
        UIImage *image = fullPicture(data);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) [fulls setObject:image forKey:url];
            done(image);
        });
    }];
}

+ (void)bytes:(NSString *)url done:(void (^)(NSData *data))done {
    if (!url.length) { done(nil); return; }
    [self data:url done:^(NSData *data) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(data); });
    }];
}

// Fetches, makes the picture on the drawing queue, caches it, and calls
// done on the main thread.
+ (void)drawn:(NSString *)url key:(NSString *)key make:(UIImage *(^)(UIImage *image))make done:(RGImageDone)done {
    if (!url.length) { done(nil); return; }
    UIImage *have = [drawn objectForKey:key];
    if (have) { done(have); return; }
    [self data:url done:^(NSData *data) {
        UIImage *image = nil;
        { RGPERF("images.draw"); image = data ? make([UIImage imageWithData:data]) : nil; }
        dispatch_async(dispatch_get_main_queue(), ^{
            RGPERF("images.done");
            if (image) [drawn setObject:image forKey:key];
            done(image);
        });
    }];
}

#pragma mark - stickers (1.1.17)

// Fitted inside size, centered, on a clear background.
static UIImage *fitted(UIImage *image, CGSize size, CGFloat scale) {
    if (!image || size.width < 1 || size.height < 1) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, scale);
    CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationHigh);
    CGSize s = image.size;
    CGFloat k = MIN(size.width / MAX(1, s.width), size.height / MAX(1, s.height));
    CGSize d = CGSizeMake(roundf(s.width * k), roundf(s.height * k));
    [image drawInRect:CGRectMake(roundf((size.width - d.width) / 2), roundf((size.height - d.height) / 2), d.width, d.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

+ (NSString *)stickerKey:(NSString *)url size:(CGSize)size {
    return [NSString stringWithFormat:@"s%.0fx%.0f|%@", size.width, size.height, url];
}

+ (UIImage *)cachedSticker:(NSString *)url size:(CGSize)size {
    return [self cached:url key:[self stickerKey:url size:size]];
}

+ (void)sticker:(NSString *)url size:(CGSize)size done:(RGImageDone)done {
    [self drawn:url key:[self stickerKey:url size:size] make:^UIImage *(UIImage *image) {
        return fitted(image, size, [UIScreen mainScreen].scale);
    } done:done];
}

+ (void)animation:(NSString *)url size:(CGSize)size done:(RGImageDone)done {
    [self animation:url size:size scale:1 cache:animations done:done];
}

+ (void)emojiAnimation:(NSString *)url size:(CGSize)size done:(RGImageDone)done {
    static NSCache *small;
    if (!small) { small = [[NSCache alloc] init]; small.countLimit = 28; }
    [self animation:url size:size scale:[UIScreen mainScreen].scale cache:small done:done];
}

+ (void)animation:(NSString *)url size:(CGSize)size scale:(CGFloat)scale cache:(NSCache *)cache done:(RGImageDone)done {
    if (!url.length) { done(nil); return; }
    NSString *key = [self stickerKey:url size:size];
    UIImage *have = [cache objectForKey:key];
    if (have) { done(have); return; }
    [self data:url done:^(NSData *data) {
        UIImage *animated = nil;
        CGImageSourceRef src = data ? CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL) : NULL;
        if (src) {
            size_t n = CGImageSourceGetCount(src);
            NSMutableArray *frames = [NSMutableArray array];
            NSTimeInterval total = 0;
            for (size_t i = 0; i < n && i < 90; i++) {
                CGImageRef f = CGImageSourceCreateImageAtIndex(src, i, NULL);
                if (!f) continue;
                NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, i, NULL));
                NSDictionary *gif = props[(__bridge NSString *)kCGImagePropertyGIFDictionary];
                double delay = [gif[(__bridge NSString *)kCGImagePropertyGIFDelayTime] doubleValue];
                total += delay >= 0.02 ? delay : 0.1;
                UIImage *frame = fitted([UIImage imageWithCGImage:f], size, scale);
                CGImageRelease(f);
                if (frame) [frames addObject:frame];
            }
            CFRelease(src);
            if (frames.count > 1) animated = [UIImage animatedImageWithImages:frames duration:total];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (animated) [cache setObject:animated forKey:key];
            done(animated);
        });
    }];
}

+ (UIImage *)spoilerCover:(CGSize)size corners:(UIEdgeInsets)k {
    if (size.width < 1 || size.height < 1) return nil;
    static NSCache *covers;
    if (!covers) covers = [[NSCache alloc] init];
    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f|%.0f,%.0f,%.0f,%.0f", size.width, size.height, k.top, k.left, k.bottom, k.right];
    UIImage *have = [covers objectForKey:key];
    if (have) return have;
    UIGraphicsBeginImageContextWithOptions(size, NO, [UIScreen mainScreen].scale);
    CGContextRef c = UIGraphicsGetCurrentContext();
    roundedPath(c, CGRectMake(0, 0, size.width, size.height), k);
    CGContextClip(c);
    [[UIColor colorWithRed:0.12 green:0.13 blue:0.16 alpha:0.55f] setFill];
    CGContextFillRect(c, CGRectMake(0, 0, size.width, size.height));
    // The specks: the same scatter each time (a fixed seed), a few sizes.
    unsigned seed = 12345;
    NSInteger n = (NSInteger)(size.width * size.height / 60);
    for (NSInteger i = 0; i < n; i++) {
        seed = seed * 1103515245u + 12345u;
        CGFloat x = (seed >> 8) % 10000 / 10000.0f * size.width;
        seed = seed * 1103515245u + 12345u;
        CGFloat y = (seed >> 8) % 10000 / 10000.0f * size.height;
        seed = seed * 1103515245u + 12345u;
        CGFloat r = 0.35f + ((seed >> 8) % 100) / 100.0f * 0.5f;
        [[UIColor colorWithWhite:1 alpha:0.45f + ((seed >> 16) % 50) / 100.0f] setFill];
        CGContextFillEllipseInRect(c, CGRectMake(x - r, y - r, r * 2, r * 2));
    }
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (out) [covers setObject:out forKey:key];
    return out;
}

+ (NSString *)miniKey:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners {
    return [NSString stringWithFormat:@"m%.0fx%.0f|%.0f,%.0f,%.0f,%.0f|%lu|%lu", size.width, size.height, corners.top, corners.left, corners.bottom, corners.right,
        (unsigned long)base64.hash, (unsigned long)base64.length];
}

// (1.22.2) A minithumbnail (a few dozen pixels) blurred smoothly, like
// Telegram's: drawn into a small bitmap (about a sixth of the tile), box-
// blurred three times with vImage (close to a Gaussian), then stretched to
// the tile at 1x (a blur needs no Retina pixels). Made in the background:
// at the screen's scale on the main thread an album's took up to 400 ms.
static UIImage *miniPicture(NSString *base64, CGSize size, UIEdgeInsets corners) {
    UIImage *small = [UIImage imageWithData:[RGImages decodeBase64:base64]];
    if (!small || size.width < 1 || size.height < 1 || small.size.width < 1 || small.size.height < 1) return nil;
    size_t w = MAX(8, (size_t)ceilf(size.width / 6)), h = MAX(8, (size_t)ceilf(size.height / 6));
    size_t row = w * 4;
    void *bytes = calloc(row * h, 1), *spare = calloc(row * h, 1);
    if (!bytes || !spare) { free(bytes); free(spare); return nil; }
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef bc = CGBitmapContextCreate(bytes, w, h, 8, row, rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    if (!bc) { free(bytes); free(spare); return nil; }
    CGContextSetInterpolationQuality(bc, kCGInterpolationHigh);
    CGSize s = small.size;
    CGFloat fill = MAX(w / s.width, h / s.height);
    CGContextDrawImage(bc, CGRectMake((w - s.width * fill) / 2, (h - s.height * fill) / 2, s.width * fill, s.height * fill), small.CGImage);
    vImage_Buffer a = { bytes, h, w, row }, b = { spare, h, w, row };
    uint32_t k = (uint32_t)MAX(3, MIN(w, h) / 6) | 1;
    for (int pass = 0; pass < 3; pass++) {
        vImageBoxConvolve_ARGB8888(&a, &b, NULL, 0, 0, k, k, NULL, kvImageEdgeExtend);
        vImageBoxConvolve_ARGB8888(&b, &a, NULL, 0, 0, k, k, NULL, kvImageEdgeExtend);
    }
    CGImageRef blurred = CGBitmapContextCreateImage(bc);
    CGContextRelease(bc);
    free(bytes);
    free(spare);
    if (!blurred) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, 1);
    CGContextRef c = UIGraphicsGetCurrentContext();
    roundedPath(c, CGRectMake(0, 0, size.width, size.height), corners);
    CGContextClip(c);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    [[UIImage imageWithCGImage:blurred] drawInRect:CGRectMake(0, 0, size.width, size.height)];
    CGImageRelease(blurred);
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

+ (UIImage *)mini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners {
    if (!base64.length) return nil;
    NSString *key = [self miniKey:base64 size:size corners:corners];
    UIImage *have = [drawn objectForKey:key];
    if (have) return have;
    RGPERF("images.miniMain");
    UIImage *image = miniPicture(base64, size, corners);
    if (image) [drawn setObject:image forKey:key];
    return image;
}

+ (UIImage *)cachedMini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners {
    return base64.length ? [drawn objectForKey:[self miniKey:base64 size:size corners:corners]] : nil;
}

// The same, made in the background; done on the main thread (nil: none).
+ (void)mini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners done:(RGImageDone)done {
    UIImage *have = [self cachedMini:base64 size:size corners:corners];
    if (have || !base64.length) { done(have); return; }
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("retrogram.mini", DISPATCH_QUEUE_SERIAL); });
    NSString *key = [self miniKey:base64 size:size corners:corners];
    dispatch_async(q, ^{
        UIImage *image = nil;
        { RGPERF("images.mini"); image = miniPicture(base64, size, corners); }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) [drawn setObject:image forKey:key];
            done(image);
        });
    });
}

+ (CGSize)miniSize:(NSString *)base64 {
    if (!base64.length) return CGSizeZero;
    UIImage *image = [UIImage imageWithData:[self decodeBase64:base64]];
    return image ? image.size : CGSizeZero;
}

// NSData's base64 methods came with iOS 7.
+ (NSData *)decodeBase64:(NSString *)s {
    static signed char map[256];
    static BOOL ready;
    if (!ready) {
        memset(map, -1, sizeof map);
        const char *abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        for (int i = 0; i < 64; i++) map[(unsigned char)abc[i]] = (signed char)i;
        ready = YES;
    }
    NSData *in = [s dataUsingEncoding:NSASCIIStringEncoding];
    const unsigned char *b = in.bytes;
    NSMutableData *out = [NSMutableData dataWithCapacity:in.length * 3 / 4];
    unsigned int acc = 0;
    int bits = 0;
    for (NSUInteger i = 0; i < in.length; i++) {
        signed char v = map[b[i]];
        if (v < 0) continue;   // '=', line breaks
        acc = (acc << 6) | (unsigned int)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            unsigned char byte = (acc >> bits) & 0xff;
            [out appendBytes:&byte length:1];
        }
    }
    return out;
}

@end
