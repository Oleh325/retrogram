#import "RGAppearance.h"
#import "RGTheme.h"
#import "RGAPI.h"
#import "RGJSON.h"

NSString * const RGLookChanged = @"RGLookChanged";
static NSString * const kLookKey = @"RGLook";

static UIColor *hexColor(unsigned rgb) {
    static NSMutableDictionary *made;
    @synchronized ([RGAppearance class]) {
        if (!made) made = [NSMutableDictionary dictionary];
        UIColor *c = made[@(rgb)];
        if (!c) {
            c = [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1];
            made[@(rgb)] = c;
        }
        return c;
    }
}

static unsigned blend(unsigned a, unsigned b, float t) {
    unsigned out = 0;
    for (int shift = 16; shift >= 0; shift -= 8) {
        float x = (a >> shift) & 0xff, y = (b >> shift) & 0xff;
        out |= ((unsigned)lroundf(x + (y - x) * t) & 0xff) << shift;
    }
    return out;
}

static void toHSV(unsigned rgb, float *h, float *s, float *v) {
    float r = ((rgb >> 16) & 0xff) / 255.0f, g = ((rgb >> 8) & 0xff) / 255.0f, b = (rgb & 0xff) / 255.0f;
    float mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b)), d = mx - mn;
    *v = mx;
    *s = mx > 0 ? d / mx : 0;
    if (d <= 0) { *h = 0; return; }
    float hh = mx == r ? fmodf((g - b) / d, 6) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
    *h = hh / 6; if (*h < 0) *h += 1;
}

static unsigned fromHSV(float h, float s, float v) {
    UIColor *c = [UIColor colorWithHue:h saturation:s brightness:v alpha:1];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return ((unsigned)lroundf(r * 255) << 16) | ((unsigned)lroundf(g * 255) << 8) | (unsigned)lroundf(b * 255);
}

static float lightness(unsigned rgb) {
    return (0.299f * ((rgb >> 16) & 0xff) + 0.587f * ((rgb >> 8) & 0xff) + 0.114f * (rgb & 0xff)) / 255.0f;
}

#pragma mark - the look now

@interface RGLookState : NSObject
@property (nonatomic, copy) NSString *ident;
@property (nonatomic) NSInteger palette;   // (1.19.1: the app color it was made in)
@property (nonatomic, strong) NSNumber *outFill, *inFill, *outAccent;
@property (nonatomic) CGFloat radius, textSize;
@property (nonatomic, strong) NSDictionary *background;
@property (nonatomic) unsigned back;
@property (nonatomic) BOOL flat, dark;
@end
@implementation RGLookState
@end

static RGLookState *state;
static NSDictionary *chatLook;
static NSMutableDictionary *averages;   // picture path -> its average color

static unsigned defaultBack(BOOL dark) { return RGTinted(dark ? 0x0f151b : 0xcfdce8); }   // (1.19.1: the app color's)   // (the website's chat page)

static NSDictionary *settings(void) {
    return [[NSUserDefaults standardUserDefaults] dictionaryForKey:kLookKey] ?: @{};
}

static NSString *pathOf(NSDictionary *bg) {
    if ([bg[@"kind"] isEqual:@"telegram"]) return [RGAppearance backgroundPath:RGStr(bg[@"key"]) thumb:NO];
    if ([bg[@"kind"] isEqual:@"photo"] && RGStr(bg[@"file"]).length)
        return [[RGAppearance folder] stringByAppendingPathComponent:[RGStr(bg[@"file"]) lastPathComponent]];
    return nil;
}

static unsigned backOf(NSDictionary *bg, BOOL dark) {
    NSArray *colors = RGArr(bg[@"colors"]);
    NSString *path = pathOf(bg);
    if (path) {
        NSNumber *avg;
        @synchronized ([RGAppearance class]) { avg = averages[path]; }
        if (avg) return [avg unsignedIntValue];
    }
    if (colors.count == 1) return [colors[0] unsignedIntValue];
    if (colors.count >= 2) return blend([colors[0] unsignedIntValue], [colors[1] unsignedIntValue], 0.5f);
    return defaultBack(dark);
}

static RGLookState *makeState(void) {
    RGLookState *s = [[RGLookState alloc] init];
    BOOL dark = [RGTheme dark];
    s.dark = dark;
    NSDictionary *all = settings();
    NSDictionary *side = RGDict(all[dark ? @"dark" : @"light"]) ?: @{};
    s.outFill = [side[@"out"] isKindOfClass:[NSNumber class]] ? side[@"out"] : nil;
    s.inFill = [side[@"in"] isKindOfClass:[NSNumber class]] ? side[@"in"] : nil;
    NSDictionary *bg = RGDict(side[@"bg"]);
    s.radius = [all[@"radius"] isKindOfClass:[NSNumber class]] ? MIN(18, MAX(6, [all[@"radius"] floatValue])) : 16;
    s.textSize = [all[@"text"] isKindOfClass:[NSNumber class]] ? MIN(22, MAX(13, [all[@"text"] floatValue])) : 16;
    NSDictionary *own = chatLook && ![all[@"noChatThemes"] boolValue] ? RGDict(chatLook[dark ? @"dark" : @"light"]) : nil;
    if ([own[@"out"] isKindOfClass:[NSNumber class]]) {
        s.outFill = own[@"out"];
        s.outAccent = [own[@"accent"] isKindOfClass:[NSNumber class]] ? own[@"accent"] : nil;
    }
    if (RGStr(own[@"bg"]).length) bg = @{ @"kind": @"telegram", @"key": own[@"bg"], @"dim": own[@"dim"] ?: @0 };
    s.background = bg;
    s.flat = !bg || [bg[@"kind"] isEqual:@"color"];
    s.back = backOf(bg, dark);
    s.palette = [RGTheme appColor];
    s.ident = [NSString stringWithFormat:@"%d.%ld|%@|%@|%@|%.0f|%.0f", dark, (long)s.palette, s.outFill ?: @"-", s.inFill ?: @"-", s.outAccent ?: @"-", s.radius, s.textSize];
    return s;
}

static RGLookState *current(void) {
    @synchronized ([RGAppearance class]) {
        if (!state || state.dark != [RGTheme dark] || state.palette != [RGTheme appColor]) state = makeState();
        return state;
    }
}

static void changed(void) {
    @synchronized ([RGAppearance class]) { state = nil; }
    void (^post)(void) = ^{ [[NSNotificationCenter defaultCenter] postNotificationName:RGLookChanged object:nil]; };
    if ([NSThread isMainThread]) post(); else dispatch_async(dispatch_get_main_queue(), post);
}

static void store(NSString *key, id value, BOOL perTheme) {
    NSMutableDictionary *all = [settings() mutableCopy];
    if (perTheme) {
        NSString *name = [RGTheme dark] ? @"dark" : @"light";
        NSMutableDictionary *side = [RGDict(all[name]) ?: @{} mutableCopy];
        if (value) side[key] = value; else [side removeObjectForKey:key];
        all[name] = side;
    } else if (value) all[key] = value;
    else [all removeObjectForKey:key];
    [[NSUserDefaults standardUserDefaults] setObject:all forKey:kLookKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    changed();
}

#pragma mark - colors

static UIColor *derived(unsigned fill, NSNumber *accent, RGRole role) {
    static NSMutableDictionary *made;
    NSString *key = [NSString stringWithFormat:@"%x|%@|%d", fill, accent ?: @"-", role];
    @synchronized ([RGAppearance class]) {
        if (!made) made = [NSMutableDictionary dictionary];
        if (made[key]) return made[key];
    }
    BOOL light = lightness(fill) > 0.55f;
    float h, s, v;
    toHSV(fill, &h, &s, &v);
    unsigned text = light ? 0x000000 : 0xf0f2f4;
    unsigned acc;
    if (accent) acc = [accent unsignedIntValue];
    else if (s < 0.08f) acc = RGTinted(light ? 0x2a74c4 : 0x8fc1f2);   // (a gray bubble: Telegram's blue)
    else acc = light ? fromHSV(h, MIN(0.9f, MAX(0.45f, s * 1.5f + 0.3f)), 0.58f) : fromHSV(h, MIN(0.55f, MAX(0.25f, s * 0.7f)), 0.95f);
    // (an accent too close to the bubble: towards the text)
    if (fabsf(lightness(acc) - lightness(fill)) < 0.3f) acc = blend(acc, text, 0.45f);
    unsigned c;
    switch (role) {
        case RGRoleFill: c = fill; break;
        case RGRoleText: c = text; break;
        case RGRoleAccent: c = acc; break;
        case RGRoleMeta: c = blend(fill, acc, 0.75f); break;
        case RGRoleQuote: c = blend(fill, text, 0.8f); break;
        case RGRolePale: c = blend(fill, acc, 0.35f); break;
        case RGRolePill: c = blend(fill, acc, 0.16f); break;
        case RGRoleEdge: c = blend(fill, acc, 0.4f); break;
        default: c = blend(fill, 0x000000, light ? 0.13f : 0.4f); break;
    }
    UIColor *color = hexColor(c);
    @synchronized ([RGAppearance class]) { made[key] = color; }
    return color;
}

UIColor *RGSide(BOOL out, RGRole role, unsigned outLight, unsigned outDark, unsigned inLight, unsigned inDark) {
    RGLookState *s = current();
    NSNumber *fill = out ? s.outFill : s.inFill;
    if (!fill) return out ? RGColor(outLight, outDark) : RGColor(inLight, inDark);
    return derived([fill unsignedIntValue], out ? s.outAccent : nil, role);
}

UIColor *RGChatBackground(void) {
    return hexColor(current().back);
}

@implementation RGAppearance

+ (NSString *)ident { return current().ident; }

+ (NSNumber *)bubbleColor:(BOOL)out {
    NSDictionary *side = RGDict(settings()[[RGTheme dark] ? @"dark" : @"light"]);
    id v = side[out ? @"out" : @"in"];
    return [v isKindOfClass:[NSNumber class]] ? v : nil;
}
+ (void)setBubbleColor:(NSNumber *)rgb out:(BOOL)out { store(out ? @"out" : @"in", rgb, YES); }

+ (NSDictionary *)background { return RGDict(RGDict(settings()[[RGTheme dark] ? @"dark" : @"light"])[@"bg"]); }
+ (void)setBackground:(NSDictionary *)background { store(@"bg", background, YES); }

+ (CGFloat)radius { return current().radius; }
+ (void)setRadius:(CGFloat)radius { store(@"radius", fabs(radius - 16) < 0.5 ? nil : @(roundf(radius)), NO); }
+ (CGFloat)nearRadius { return MAX(2, roundf(current().radius * 6 / 16)); }
+ (CGFloat)textSize { return current().textSize; }
+ (void)setTextSize:(CGFloat)size { store(@"text", fabs(size - 16) < 0.5 ? nil : @(roundf(size)), NO); }
+ (BOOL)chatThemes { return ![settings()[@"noChatThemes"] boolValue]; }
+ (void)setChatThemes:(BOOL)on { store(@"noChatThemes", on ? nil : @YES, NO); }

+ (BOOL)isDefault {
    NSDictionary *all = settings();
    NSDictionary *side = RGDict(all[[RGTheme dark] ? @"dark" : @"light"]);
    return !all[@"radius"] && !all[@"text"] && !side.count;
}

+ (void)reset {
    NSMutableDictionary *all = [settings() mutableCopy];
    [all removeObjectForKey:[RGTheme dark] ? @"dark" : @"light"];
    [all removeObjectForKey:@"radius"];
    [all removeObjectForKey:@"text"];
    [[NSUserDefaults standardUserDefaults] setObject:all forKey:kLookKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    changed();
}

+ (void)useChatLook:(NSDictionary *)look {
    look = RGDict(look);
    @synchronized ([RGAppearance class]) {
        if (look == chatLook || [look isEqual:chatLook]) return;
        chatLook = look;
    }
    changed();
}

+ (NSDictionary *)currentBackground { return current().background; }
+ (BOOL)flatBackground { return current().flat; }

+ (NSArray *)bubblePresets:(BOOL)out {
    if ([RGTheme dark]) return @[@0x2c4a33, @0x2b5278, @0x3e3562, @0x5a2f45, @0x5a4126, @0x4d4a24, @0x1f4a3e, @0x232c36, @0x3a3f45];
    return @[@0xe3fbcd, @0xd6ecff, @0xe5ddff, @0xffdbea, @0xffe6c7, @0xfff5b8, @0xd3f4e6, @0xffffff, @0xeceff2];
}

+ (NSArray *)colorPresets {
    if ([RGTheme dark]) return @[@0x0f151b, @0x1b2433, @0x22281d, @0x2c2236, @0x1d2a2b, @0x141414, @0x2a2219, @0x101a26];
    return @[@0xcfdce8, @0xdbe8c8, @0xf1e4c9, @0xe7d6ec, @0xd2e3e4, @0xc6d4dc, @0xe9e9e9, @0xa9bfa1];
}

+ (NSArray *)gradientPresets {
    if ([RGTheme dark]) return @[@[@0x1d2a1f, @0x0e1510], @[@0x2a1f1a, @0x140f0c], @[@0x18233a, @0x0b1018], @[@0x261b33, @0x110c18], @[@0x2a2717, @0x12110a], @[@0x16292b, @0x0a1213]];
    return @[@[@0xd4e8c4, @0x9fc8a5], @[@0xfbe5c8, @0xe8b4a2], @[@0xc8d8f0, @0x9fb4dc], @[@0xe8d0f0, @0xb9a6dc], @[@0xf3edc4, @0xd6c98f], @[@0xcfe8e8, @0x92c2c4]];
}

#pragma mark - pictures kept for good

+ (NSString *)folder {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *base = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
        dir = [base stringByAppendingPathComponent:@"RGBackgrounds"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    });
    return dir;
}

static NSString *fileFor(NSString *key, BOOL thumb) {
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
    if (key.length != 16 || [key rangeOfCharacterFromSet:bad].location != NSNotFound) return nil;
    return [[RGAppearance folder] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@%@.jpg", key, thumb ? @"-t" : @""]];
}

+ (NSString *)backgroundPath:(NSString *)key thumb:(BOOL)thumb {
    NSString *file = fileFor(key, thumb);
    return file && [[NSFileManager defaultManager] fileExistsAtPath:file] ? file : nil;
}

+ (void)fetchBackground:(NSString *)key thumb:(BOOL)thumb done:(void (^)(NSString *path))done {
    static NSMutableDictionary *waiting;
    if (!waiting) waiting = [NSMutableDictionary dictionary];
    NSString *file = fileFor(key, thumb);
    if (!file) { if (done) done(nil); return; }
    if ([[NSFileManager defaultManager] fileExistsAtPath:file]) { if (done) done(file); return; }
    NSMutableArray *list = waiting[file];
    if (list) { if (done) [list addObject:[done copy]]; return; }
    list = [NSMutableArray array];
    if (done) [list addObject:[done copy]];
    waiting[file] = list;
    NSString *url = [[[RGAPI shared] server] stringByAppendingFormat:@"/api/v1/background/%@%@", key, thumb ? @"?thumb=1" : @""];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.timeoutInterval = 60;
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue] completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        BOOL ok = status == 200 && data.length > 100 && [data writeToFile:file atomically:YES];
        if (ok && !thumb) {
            [RGAppearance pictureAt:file];   // (its average, for the chat's color)
            changed();
        }
        NSArray *those = waiting[file];
        [waiting removeObjectForKey:file];
        for (void (^d)(NSString *) in those) d(ok ? file : nil);
    }];
}

+ (UIImage *)pictureAt:(NSString *)path {
    static NSString *keptPath;
    static UIImage *kept;
    if (!path) return nil;
    if ([path isEqualToString:keptPath]) return kept;
    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (!image) return nil;
    BOOL known;
    @synchronized ([RGAppearance class]) { known = averages[path] != nil; }
    if (!known) {
        unsigned char px[4] = { 0, 0, 0, 0 };
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef c = CGBitmapContextCreate(px, 1, 1, 8, 4, space, kCGImageAlphaPremultipliedLast);
        CGContextSetInterpolationQuality(c, kCGInterpolationMedium);
        CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), image.CGImage);
        CGContextRelease(c);
        CGColorSpaceRelease(space);
        @synchronized ([RGAppearance class]) {
            if (!averages) averages = [NSMutableDictionary dictionary];
            averages[path] = @(((unsigned)px[0] << 16) | ((unsigned)px[1] << 8) | px[2]);
            state = nil;
        }
    }
    // (only the big ones are kept: thumbs come and go with their grid)
    if (![path hasSuffix:@"-t.jpg"]) { keptPath = path; kept = image; }
    return image;
}

@end

#pragma mark - the background view

@implementation RGBackdrop {
    UIImageView *_picture;
    CAGradientLayer *_gradient;
    UIView *_dim;
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        _gradient = [CAGradientLayer layer];
        [self.layer addSublayer:_gradient];
        _picture = [[UIImageView alloc] init];
        _picture.contentMode = UIViewContentModeScaleAspectFill;
        [self addSubview:_picture];
        _dim = [[UIView alloc] init];
        _dim.backgroundColor = [UIColor blackColor];
        [self addSubview:_dim];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:RGLookChanged object:nil];
        [self update];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)setShowing:(NSDictionary *)showing {
    _showing = showing;
    [self update];
}

- (void)update {
    NSDictionary *bg = self.showing ?: [RGAppearance currentBackground];
    NSString *kind = RGStr(bg[@"kind"]);
    NSArray *colors = RGArr(bg[@"colors"]);
    BOOL dark = [RGTheme dark];
    self.backgroundColor = hexColor(backOf(bg, dark));
    if ([kind isEqual:@"telegram"] && !colors.count && !pathOf(bg)) self.backgroundColor = hexColor(defaultBack(dark));
    BOOL gradient = colors.count >= 2 && ([kind isEqual:@"gradient"] || ([kind isEqual:@"telegram"] && !pathOf(bg)));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradient.hidden = !gradient;
    if (gradient) _gradient.colors = @[(id)hexColor([colors[0] unsignedIntValue]).CGColor, (id)hexColor([colors[1] unsignedIntValue]).CGColor];
    _gradient.frame = self.bounds;
    [CATransaction commit];
    NSString *path = pathOf(bg);
    _picture.image = path ? [RGAppearance pictureAt:path] : nil;
    _picture.hidden = !_picture.image;
    _dim.alpha = MIN(0.9f, [bg[@"dim"] floatValue] / 100);
    _dim.hidden = _dim.alpha <= 0 || !path;
    if ([kind isEqual:@"telegram"] && !path) {
        NSString *key = RGStr(bg[@"key"]);
        __weak RGBackdrop *me = self;
        [RGAppearance fetchBackground:key thumb:NO done:^(NSString *got) { if (got) [me update]; }];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradient.frame = self.bounds;
    [CATransaction commit];
    _picture.frame = self.bounds;
    _dim.frame = self.bounds;
}

@end
