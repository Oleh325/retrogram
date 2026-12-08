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
+ (void)data:(NSString *)url done:(void (^)(NSData *data))done {
    NSString *local = localFiles[url];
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
    NSMutableArray *blocks = waiting[url];
    if (blocks) { [blocks addObject:[done copy]]; return; }
    waiting[url] = [NSMutableArray arrayWithObject:[done copy]];
    [queue addObject:url];
    [self next];
}

+ (void)prioritize:(NSArray *)urls {
    // (The queue is taken from its end.)
    for (NSString *url in [urls reverseObjectEnumerator]) {
        if (![url isKindOfClass:[NSString class]] || ![queue containsObject:url]) continue;
        [queue removeObject:url];
        [queue addObject:url];
    }
}

+ (void)next {
    while (active < kMaxActive && queue.count) {
        // Newest first: what was just scrolled to matters most.
        NSString *url = [queue lastObject];
        [queue removeLastObject];
        active++;
        NSURL *u = [NSURL URLWithString:[[RGAPI shared].server stringByAppendingString:url]];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
        req.timeoutInterval = 60;
        RGImageFetch *fetch = [[RGImageFetch alloc] init];
        running[url] = fetch;
        __weak RGImageFetch *weakFetch = fetch;
        fetch.done = ^(NSData *ok) {
            active--;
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

+ (void)full:(NSString *)url done:(RGImageDone)done {
    if (!url.length) { done(nil); return; }
    UIImage *have = [fulls objectForKey:url];
    if (have) { done(have); return; }
    [self data:url done:^(NSData *data) {
        // Decode now (UIImage decodes lazily, on the main thread, when drawn).
        UIImage *image = [UIImage imageWithData:data];
        image = image ? render(image, image.size, NO, UIEdgeInsetsZero) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) [fulls setObject:image forKey:url];
            done(image);
        });
    }];
}

// Fetches, makes the picture on the drawing queue, caches it, and calls
// done on the main thread.
+ (void)drawn:(NSString *)url key:(NSString *)key make:(UIImage *(^)(UIImage *image))make done:(RGImageDone)done {
    if (!url.length) { done(nil); return; }
    UIImage *have = [drawn objectForKey:key];
    if (have) { done(have); return; }
    [self data:url done:^(NSData *data) {
        UIImage *image = data ? make([UIImage imageWithData:data]) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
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
    if (!url.length) { done(nil); return; }
    NSString *key = [self stickerKey:url size:size];
    UIImage *have = [animations objectForKey:key];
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
                UIImage *frame = fitted([UIImage imageWithCGImage:f], size, 1);
                CGImageRelease(f);
                if (frame) [frames addObject:frame];
            }
            CFRelease(src);
            if (frames.count > 1) animated = [UIImage animatedImageWithImages:frames duration:total];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (animated) [animations setObject:animated forKey:key];
            done(animated);
        });
    }];
}

+ (UIImage *)mini:(NSString *)base64 size:(CGSize)size corners:(UIEdgeInsets)corners {
    if (!base64.length) return nil;
    NSString *key = [NSString stringWithFormat:@"m%.0fx%.0f|%lu|%lu", size.width, size.height, (unsigned long)base64.hash, (unsigned long)base64.length];
    UIImage *have = [drawn objectForKey:key];
    if (have) return have;
    NSData *data = [self decodeBase64:base64];
    UIImage *image = render([UIImage imageWithData:data], size, NO, corners);
    if (image) [drawn setObject:image forKey:key];
    return image;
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
