#import "RGImages.h"
#import "RGAPI.h"

static NSCache *drawn;                 // finished pictures, by key
static NSCache *fulls;                 // full-size pictures (big: only a few)
static NSMutableDictionary *waiting;   // url -> blocks waiting for its data
static NSMutableArray *queue;          // urls not started yet
static NSInteger active;
static dispatch_queue_t drawing;
static const NSInteger kMaxActive = 3;

@implementation RGImages

+ (void)initialize {
    if (self != [RGImages class]) return;
    drawn = [[NSCache alloc] init];
    drawn.countLimit = 300;
    fulls = [[NSCache alloc] init];
    fulls.countLimit = 4;
    waiting = [NSMutableDictionary dictionary];
    queue = [NSMutableArray array];
    drawing = dispatch_queue_create("retrogram.images", DISPATCH_QUEUE_SERIAL);
    [[NSFileManager defaultManager] createDirectoryAtPath:[self folder] withIntermediateDirectories:YES attributes:nil error:NULL];
}

+ (NSString *)folder {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
    return [caches stringByAppendingPathComponent:@"images"];
}

// Disk name for a link that never changes (?u=), else nil. Unique ids are
// [A-Za-z0-9_-]; the server name keeps two servers' files apart.
+ (NSString *)diskPath:(NSString *)url {
    NSRange u = [url rangeOfString:@"?u="];
    if (u.location == NSNotFound) return nil;
    NSString *name = [NSString stringWithFormat:@"%lu-%@", (unsigned long)[[RGAPI shared].server hash],
        [url substringFromIndex:u.location + 3]];
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"] invertedSet];
    name = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    return [[self folder] stringByAppendingPathComponent:name];
}

+ (BOOL)haveFile:(NSString *)url {
    if (!url.length) return NO;
    if ([fulls objectForKey:url]) return YES;
    NSString *path = [self diskPath:url];
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

#pragma mark - fetching

// Gets the file's bytes (disk, else the server) and calls back on the
// drawing queue.
+ (void)data:(NSString *)url done:(void (^)(NSData *data))done {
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

+ (void)next {
    while (active < kMaxActive && queue.count) {
        // Newest first: what was just scrolled to matters most.
        NSString *url = [queue lastObject];
        [queue removeLastObject];
        active++;
        NSURL *u = [NSURL URLWithString:[[RGAPI shared].server stringByAppendingString:url]];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
        req.timeoutInterval = 60;
        [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue]
                               completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
            active--;
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            NSData *ok = !error && status == 200 && data.length ? data : nil;
            NSArray *blocks = waiting[url];
            [waiting removeObjectForKey:url];
            NSString *path = [self diskPath:url];
            dispatch_async(drawing, ^{
                if (ok && path) [ok writeToFile:path atomically:YES];
                for (void (^b)(NSData *) in blocks) b(ok);
            });
            [self next];
        }];
    }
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
