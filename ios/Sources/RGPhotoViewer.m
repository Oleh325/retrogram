#import "RGLang.h"
#import "RGJSON.h"
#import "RGPhotoViewer.h"
#import "RGLoader.h"
#import "RGImages.h"
#import "RGAPI.h"

static const CGFloat kGap = 20;   // between pages while swiping

#pragma mark - one zoomable photo

@interface RGZoomPage : UIScrollView <UIScrollViewDelegate>
@property (nonatomic, strong) UIImageView *rgImage;
@property (nonatomic, strong) RGLoader *rgSpinner;   // the shared loader (0.5.6), over the page
@property (nonatomic, strong) UITapGestureRecognizer *rgDoubleTap;
@property (nonatomic, copy) NSString *rgURL;
@property (nonatomic, strong) NSDictionary *rgItem;
@property (nonatomic, assign) BOOL rgFull;   // the full picture is up
- (void)setPicture:(UIImage *)image;
- (void)load:(NSString *)url item:(NSDictionary *)item;
@end

@implementation RGZoomPage

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.delegate = self;
        self.showsHorizontalScrollIndicator = self.showsVerticalScrollIndicator = NO;
        self.bouncesZoom = YES;
        self.decelerationRate = UIScrollViewDecelerationRateFast;
        self.backgroundColor = [UIColor clearColor];
        _rgImage = [[UIImageView alloc] init];
        [self addSubview:_rgImage];
        _rgSpinner = [[RGLoader alloc] initWithSide:54];
        _rgSpinner.rgState = RGLoaderHidden;
        __weak RGZoomPage *weakSelf = self;
        _rgSpinner.onCancel = ^{
            RGZoomPage *me = weakSelf;
            me.rgSpinner.rgState = RGLoaderDownload;
            [RGImages cancel:me.rgURL];
        };
        _rgSpinner.onStart = ^{
            RGZoomPage *me = weakSelf;
            NSString *url = me.rgURL;
            me.rgURL = nil;
            [me load:url item:me.rgItem];
        };
        _rgDoubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)];
        _rgDoubleTap.numberOfTapsRequired = 2;
        [self addGestureRecognizer:_rgDoubleTap];
    }
    return self;
}

// While the full picture loads: the blurry minithumbnail at once, the
// chat's size if it's on the phone (sharper), and the loader with its ✕.
- (void)load:(NSString *)url item:(NSDictionary *)item {
    if ([self.rgURL isEqualToString:url]) return;   // (already shown or on its way)
    self.rgURL = url;
    self.rgItem = item;
    if (!self.rgSpinner.superview) [self.superview addSubview:self.rgSpinner];
    self.rgSpinner.center = self.center;
    if (!self.rgImage.image) {
        NSString *mini = RGStrOrNil(item[@"mini"]);
        CGSize m = [RGImages miniSize:mini];
        if (m.width > 0 && m.height > 0) {
            CGSize b = self.bounds.size;
            CGFloat k = MIN(b.width / m.width, b.height / m.height);
            UIImage *blur = [RGImages mini:mini size:CGSizeMake(roundf(m.width * k), roundf(m.height * k)) corners:UIEdgeInsetsZero];
            if (blur) [self setPicture:blur];
        }
    }
    NSString *src = RGStrOrNil(item[@"src"]);
    __weak RGZoomPage *weakSelf = self;
    // (1.21.2: a picture file's preview is fetched too: often nothing
    // else shows while the file comes)
    if (src.length && ![src isEqualToString:url] && ([RGImages haveFile:src] || [item[@"thumbFirst"] boolValue])) {
        [RGImages full:src done:^(UIImage *image) {
            RGZoomPage *me = weakSelf;
            if (image && [me.rgURL isEqualToString:url] && !me.rgFull) [me setPicture:image];
        }];
    }
    self.rgFull = NO;
    self.rgSpinner.rgState = [RGImages haveFile:url] ? RGLoaderHidden : RGLoaderLoading;
    [RGImages full:url done:^(UIImage *image) {
        RGZoomPage *me = weakSelf;
        if (!me || ![me.rgURL isEqualToString:url]) return;
        if (!image) {   // failed or stopped: the arrow, for another try
            me.rgSpinner.rgState = RGLoaderDownload;
            return;
        }
        me.rgSpinner.rgState = RGLoaderHidden;
        me.rgFull = YES;
        [me setPicture:image];
    }];
}

- (void)setPicture:(UIImage *)image {
    // Keep the zoom when the full picture replaces the small one.
    CGFloat zoom = self.zoomScale;
    self.rgImage.image = image;
    [self fit];
    if (zoom > 1.01) self.zoomScale = MIN(zoom, self.maximumZoomScale);
}

- (void)unload {
    self.rgImage.image = nil;
    self.rgURL = nil;
    self.rgFull = NO;
    self.rgSpinner.rgState = RGLoaderHidden;
}

- (void)removeFromSuperview {
    [self.rgSpinner removeFromSuperview];
    [super removeFromSuperview];
}

// The picture fitted into the page at zoom 1; up to 4x.
- (void)fit {
    UIImage *image = self.rgImage.image;
    self.zoomScale = 1;
    if (!image || image.size.width < 1 || image.size.height < 1) return;
    CGSize box = self.bounds.size;
    if (box.width < 1 || box.height < 1) return;
    CGFloat k = MIN(box.width / image.size.width, box.height / image.size.height);
    CGSize fitted = CGSizeMake(floorf(image.size.width * k), floorf(image.size.height * k));
    self.rgImage.frame = CGRectMake(0, 0, fitted.width, fitted.height);
    self.contentSize = fitted;
    self.minimumZoomScale = 1;
    self.maximumZoomScale = 4;
    [self centerImage];
}

- (void)centerImage {
    CGSize box = self.bounds.size, content = self.rgImage.frame.size;
    CGFloat x = MAX(0, (box.width - content.width) / 2), y = MAX(0, (box.height - content.height) / 2);
    self.contentInset = UIEdgeInsetsMake(y, x, y, x);
}

// (1.21.2) Nothing to zoom while no picture shows: zooming the empty,
// zero-sized view made NaN sizes, and the app crashed.
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return self.rgImage.image && self.rgImage.bounds.size.width >= 1 ? self.rgImage : nil;
}
- (void)scrollViewDidZoom:(UIScrollView *)scrollView { [self centerImage]; }

- (void)doubleTap:(UITapGestureRecognizer *)tap {
    if (!self.rgImage.image || self.rgImage.bounds.size.width < 1) return;
    if (self.zoomScale > 1.01) {
        [self setZoomScale:1 animated:YES];
        return;
    }
    CGPoint p = [tap locationInView:self.rgImage];
    CGFloat zoom = 2.5f;
    CGSize box = self.bounds.size;
    [self zoomToRect:CGRectMake(p.x - box.width / zoom / 2, p.y - box.height / zoom / 2, box.width / zoom, box.height / zoom) animated:YES];
}

@end

#pragma mark - the viewer

@interface RGPhotoViewer ()
@property (nonatomic, assign) long long rgChatId;
@property (nonatomic, strong) NSMutableArray *rgItems;        // { id, full, info, pos }, oldest first
@property (nonatomic, strong) NSMutableDictionary *rgPages;   // item id -> RGZoomPage
@property (nonatomic, strong) UIImage *rgPlaceholder;
@property (nonatomic, assign) long long rgFirstId;
@property (nonatomic, assign) NSInteger rgIndex;
@property (nonatomic, assign) BOOL rgRotating;   // (1.16.2)
@property (nonatomic, assign) NSInteger rgTotal;
@property (nonatomic, assign) BOOL rgFetching, rgOlderDone, rgNewerDone;
@property (nonatomic, strong) UIScrollView *rgScroll;
@property (nonatomic, strong) UILabel *rgCounter, *rgInfo;
@property (nonatomic, strong) UIView *rgTopBar;   // dark, behind the counter and info
@property (nonatomic, strong) UITapGestureRecognizer *rgSingleTap;
@property (nonatomic, assign) BOOL rgStatusWasHidden;
@property (nonatomic, assign) BOOL rgWraps;   // 1.13.2: a set list goes round (past the first: the last)
@end

@implementation RGPhotoViewer

- (id)initWithChat:(long long)chatId msg:(long long)msgId full:(NSString *)full placeholder:(UIImage *)placeholder {
    if ((self = [super init])) {
        _rgChatId = chatId;
        _rgFirstId = msgId;
        _rgPlaceholder = placeholder;
        _rgItems = [NSMutableArray arrayWithObject:@{ @"id": @(msgId), @"full": full ?: @"" }];
        _rgPages = [NSMutableDictionary dictionary];
        _rgOlderDone = _rgNewerDone = msgId == 0;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
        self.wantsFullScreenLayout = YES;
    }
    return self;
}

- (id)initWithItems:(NSArray *)items index:(NSInteger)index {
    if ((self = [super init])) {
        NSMutableArray *list = [NSMutableArray array];
        for (NSDictionary *item in items) {
            NSMutableDictionary *i = [item mutableCopy];
            i[@"id"] = @(list.count + 1);   // (pages are kept by id)
            i[@"pos"] = @(list.count + 1);
            [list addObject:i];
        }
        _rgItems = list;
        _rgTotal = list.count;
        _rgIndex = MAX(0, MIN(index, (NSInteger)list.count - 1));
        _rgPages = [NSMutableDictionary dictionary];
        _rgOlderDone = _rgNewerDone = YES;
        _rgWraps = list.count > 1;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
        self.wantsFullScreenLayout = YES;
    }
    return self;
}

+ (RGPhotoViewer *)imageFileViewer:(NSDictionary *)media {
    NSString *full = [media[@"image"] isKindOfClass:[NSString class]] ? media[@"image"] : nil;
    if (!full.length) return nil;
    NSMutableDictionary *item = [@{ @"full": full, @"thumbFirst": @YES } mutableCopy];
    NSDictionary *pic = [media[@"pic"] isKindOfClass:[NSDictionary class]] ? media[@"pic"] : nil;
    if ([pic[@"src"] isKindOfClass:[NSString class]]) item[@"src"] = pic[@"src"];
    if ([pic[@"mini"] isKindOfClass:[NSString class]] && [pic[@"mini"] length]) item[@"mini"] = pic[@"mini"];
    return [[RGPhotoViewer alloc] initWithItems:@[item] index:0];
}

+ (void)showPhotosOfChat:(long long)chatId fallback:(NSDictionary *)fallback from:(UIViewController *)vc {
    static BOOL asking;
    if (asking) return;   // (a second tap while the list comes)
    asking = YES;
    __weak UIViewController *weakVC = vc;
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/photos", chatId] done:^(NSInteger status, id json, NSString *error) {
        asking = NO;
        UIViewController *from = weakVC;
        if (!from || from.presentedViewController || !from.view.window) return;
        NSMutableArray *items = [NSMutableArray array];
        NSArray *list = [json isKindOfClass:[NSDictionary class]] && [json[@"items"] isKindOfClass:[NSArray class]] ? json[@"items"] : nil;
        for (NSDictionary *i in list) {
            if ([i isKindOfClass:[NSDictionary class]] && [i[@"full"] isKindOfClass:[NSString class]] && [i[@"full"] length]) [items addObject:i];
        }
        if (!items.count && [fallback[@"full"] length]) [items addObject:fallback];
        if (!items.count) return;
        RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithItems:items index:0];
        [from presentViewController:viewer animated:YES completion:nil];
    }];
}

- (void)held:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan || !self.onHold || self.rgIndex >= (NSInteger)self.rgItems.count) return;
    NSDictionary *item = self.rgItems[self.rgIndex];
    RGZoomPage *page = self.rgPages[item[@"id"]];
    self.onHold(self, item, page.rgFull ? page.rgImage.image : nil);
}

- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    view.backgroundColor = [UIColor blackColor];
    self.view = view;

    // Pages are the screen's width plus a gap, so the gap shows while swiping.
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, view.bounds.size.width + kGap, view.bounds.size.height)];
    scroll.pagingEnabled = YES;
    scroll.delegate = self;
    scroll.showsHorizontalScrollIndicator = scroll.showsVerticalScrollIndicator = NO;
    scroll.backgroundColor = [UIColor blackColor];
    scroll.alwaysBounceHorizontal = YES;
    scroll.autoresizingMask = UIViewAutoresizingNone;   // (sized by fitToView)
    [view addSubview:scroll];
    self.rgScroll = scroll;

    UITapGestureRecognizer *one = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)];
    [scroll addGestureRecognizer:one];
    self.rgSingleTap = one;
    [scroll addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)]];

    // A semi-transparent bar, so the text reads over light photos.
    UIView *topBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, view.bounds.size.width, 60)];
    topBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    topBar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    topBar.userInteractionEnabled = NO;
    topBar.hidden = YES;
    [view addSubview:topBar];
    self.rgTopBar = topBar;
    self.rgCounter = [self label:[UIFont boldSystemFontOfSize:17] y:12];
    self.rgInfo = [self label:[UIFont systemFontOfSize:13] y:34];
    self.rgInfo.textColor = [UIColor colorWithWhite:0.8 alpha:1];
}

- (UILabel *)label:(UIFont *)font y:(CGFloat)y {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(10, y, self.view.bounds.size.width - 20, 20)];
    l.font = font;
    l.textColor = [UIColor whiteColor];
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    l.shadowColor = [UIColor colorWithWhite:0 alpha:0.8];
    l.shadowOffset = CGSizeMake(0, 1);
    l.userInteractionEnabled = NO;
    [self.view addSubview:l];
    return l;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIApplication *app = [UIApplication sharedApplication];
    self.rgStatusWasHidden = app.statusBarHidden;
    [app setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];
    [self layoutPages];
    if (self.rgFirstId) [self fetchAround:self.rgFirstId];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication] setStatusBarHidden:self.rgStatusWasHidden withAnimation:UIStatusBarAnimationFade];
}

- (CGFloat)pageWidth { return self.rgScroll.bounds.size.width; }

// Sizes the strip for the items, scrolls to rgIndex and fills the pages
// around it.
- (void)layoutPages {
    CGFloat w = [self pageWidth], h = self.rgScroll.bounds.size.height;
    self.rgScroll.contentSize = CGSizeMake(w * self.rgItems.count, h);
    self.rgScroll.contentOffset = CGPointMake(w * self.rgIndex, 0);
    for (NSNumber *key in [self.rgPages allKeys]) {
        NSInteger i = [self indexOf:[key longLongValue]];
        RGZoomPage *page = self.rgPages[key];
        if (i == NSNotFound) { [page removeFromSuperview]; [self.rgPages removeObjectForKey:key]; continue; }
        page.frame = CGRectMake(w * i, 0, w - kGap, h);
        page.rgSpinner.center = page.center;
    }
    [self showAround];
}

- (NSInteger)indexOf:(long long)msgId {
    for (NSUInteger i = 0; i < self.rgItems.count; i++) {
        if ([self.rgItems[i][@"id"] longLongValue] == msgId) return i;
    }
    return NSNotFound;
}

// Pages for the shown photo and its neighbours; farther ones let go.
- (void)showAround {
    NSInteger at = self.rgIndex;
    CGFloat w = [self pageWidth], h = self.rgScroll.bounds.size.height;
    for (NSNumber *key in [self.rgPages allKeys]) {
        NSInteger i = [self indexOf:[key longLongValue]];
        if (i == NSNotFound || labs((long)(i - at)) > 1) {
            RGZoomPage *page = self.rgPages[key];
            [page unload];
            [page removeFromSuperview];
            [self.rgPages removeObjectForKey:key];
        }
    }
    for (NSInteger i = MAX(0, at - 1); i <= MIN((NSInteger)self.rgItems.count - 1, at + 1); i++) {
        NSDictionary *item = self.rgItems[i];
        RGZoomPage *page = self.rgPages[item[@"id"]];
        if (!page) {
            page = [[RGZoomPage alloc] initWithFrame:CGRectMake(w * i, 0, w - kGap, h)];
            [self.rgSingleTap requireGestureRecognizerToFail:page.rgDoubleTap];
            [self.rgScroll addSubview:page];
            self.rgPages[item[@"id"]] = page;
            if ([item[@"id"] longLongValue] == self.rgFirstId && self.rgPlaceholder) [page setPicture:self.rgPlaceholder];
        }
        [page load:item[@"full"] item:item];
    }
    [self showCounter];
    // More near the ends.
    if (!self.rgFetching && self.rgItems.count) {
        if (at <= 2 && !self.rgOlderDone) [self fetchFrom:[self.rgItems[0][@"id"] longLongValue] dir:@"older"];
        else if (at >= (NSInteger)self.rgItems.count - 3 && !self.rgNewerDone) [self fetchFrom:[[self.rgItems lastObject][@"id"] longLongValue] dir:@"newer"];
    }
}

- (void)showCounter {
    NSDictionary *item = self.rgIndex < (NSInteger)self.rgItems.count ? self.rgItems[self.rgIndex] : nil;
    NSNumber *pos = [item[@"pos"] isKindOfClass:[NSNumber class]] ? item[@"pos"] : nil;
    self.rgCounter.text = pos && self.rgTotal ? [NSString stringWithFormat:RGL(@"%@ of %ld"), pos, (long)self.rgTotal] : @"";
    self.rgInfo.text = RGStr(item[@"info"]);
    BOOL counter = self.rgCounter.text.length > 0, info = self.rgInfo.text.length > 0;
    self.rgTopBar.hidden = !counter && !info;
    // Only the counter: a shorter bar.
    CGRect tb = self.rgTopBar.frame;
    tb.size.height = info ? 60 : 42;
    self.rgTopBar.frame = tb;
}

- (void)fetchAround:(long long)msgId {
    [self fetchFrom:msgId dir:nil];
}

// dir (1.1.18): "older" / "newer" at an end; that end is done only when
// such an answer brings nothing new (asked around the end, Telegram could
// answer with only the other side, and the viewer stopped after ~10).
- (void)fetchFrom:(long long)msgId dir:(NSString *)dir {
    self.rgFetching = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/media?at=%lld%@", self.rgChatId, msgId,
        dir ? [@"&dir=" stringByAppendingString:dir] : @""];
    __weak RGPhotoViewer *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGPhotoViewer *me = weakSelf;
        if (!me) return;
        me.rgFetching = NO;
        NSArray *items = [json isKindOfClass:[NSDictionary class]] && [json[@"items"] isKindOfClass:[NSArray class]] ? json[@"items"] : nil;
        if (!items) return;   // (tried again on the next swipe)
        me.rgTotal = [json[@"total"] integerValue];
        [me merge:items dir:dir];
    }];
}

// Adds fetched items (by id; message ids grow with time, so sorting by id
// keeps the chat's order) and stays on the shown photo.
- (void)merge:(NSArray *)items dir:(NSString *)dir {
    long long shown = [self.rgItems[self.rgIndex][@"id"] longLongValue];
    long long oldFirst = [self.rgItems[0][@"id"] longLongValue], oldLast = [[self.rgItems lastObject][@"id"] longLongValue];
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (NSDictionary *i in self.rgItems) byId[i[@"id"]] = i;
    for (NSDictionary *i in items) {
        if (![i isKindOfClass:[NSDictionary class]] || ![i[@"id"] isKindOfClass:[NSNumber class]] || ![i[@"full"] isKindOfClass:[NSString class]]) continue;
        // The server's has the position and info (kept from before when
        // this answer has none).
        NSDictionary *had = byId[i[@"id"]], *item = i;
        if (![i[@"pos"] isKindOfClass:[NSNumber class]] && [had[@"pos"] isKindOfClass:[NSNumber class]]) {
            NSMutableDictionary *m = [i mutableCopy];
            m[@"pos"] = had[@"pos"];
            item = m;
        }
        byId[i[@"id"]] = item;
    }
    NSArray *ids = [[byId allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *merged = [NSMutableArray arrayWithCapacity:ids.count];
    for (NSNumber *k in ids) [merged addObject:byId[k]];
    BOOL grewOlder = merged.count && [merged[0][@"id"] longLongValue] < oldFirst;
    BOOL grewNewer = merged.count && [[merged lastObject][@"id"] longLongValue] > oldLast;
    // An end asked for that didn't grow (or holds the chat's first / last
    // photo) is done.
    if (!grewOlder && [dir isEqualToString:@"older"]) self.rgOlderDone = YES;
    if (!grewNewer && [dir isEqualToString:@"newer"]) self.rgNewerDone = YES;
    NSNumber *firstPos = [merged[0][@"pos"] isKindOfClass:[NSNumber class]] ? merged[0][@"pos"] : nil;
    NSNumber *lastPos = [[merged lastObject][@"pos"] isKindOfClass:[NSNumber class]] ? [merged lastObject][@"pos"] : nil;
    if (firstPos && [firstPos integerValue] <= 1) self.rgOlderDone = YES;
    if (lastPos && self.rgTotal && [lastPos integerValue] >= self.rgTotal) self.rgNewerDone = YES;
    self.rgItems = merged;
    NSInteger i = [self indexOf:shown];
    self.rgIndex = i == NSNotFound ? 0 : i;
    [self layoutPages];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.rgScroll || self.rgRotating) return;   // (turning: the strip changes size, the photo stays)
    CGFloat w = [self pageWidth];
    NSInteger i = (NSInteger)floorf((scrollView.contentOffset.x + w / 2) / w);
    i = MAX(0, MIN(i, (NSInteger)self.rgItems.count - 1));
    if (i == self.rgIndex) return;
    // The page left behind goes back to its fitted size.
    RGZoomPage *old = self.rgPages[self.rgItems[self.rgIndex][@"id"]];
    if (old.zoomScale > 1.01) [old setZoomScale:1 animated:NO];
    self.rgIndex = i;
    [self showAround];
}

// Let go past either end of a set list: round to the other end, sliding
// in from the side the finger went.
- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView withVelocity:(CGPoint)velocity targetContentOffset:(inout CGPoint *)target {
    if (scrollView != self.rgScroll || !self.rgWraps) return;
    CGFloat w = [self pageWidth], x = scrollView.contentOffset.x, last = w * (self.rgItems.count - 1);
    NSInteger to = -1;
    if (self.rgIndex == 0 && x < -w * 0.12) to = self.rgItems.count - 1;
    else if (self.rgIndex == (NSInteger)self.rgItems.count - 1 && x > last + w * 0.12) to = 0;
    if (to < 0) return;
    *target = scrollView.contentOffset;
    BOOL toLast = to > 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        RGZoomPage *old = self.rgPages[self.rgItems[self.rgIndex][@"id"]];
        if (old.zoomScale > 1.01) [old setZoomScale:1 animated:NO];
        CATransition *slide = [CATransition animation];
        slide.type = kCATransitionPush;
        slide.subtype = toLast ? kCATransitionFromLeft : kCATransitionFromRight;
        slide.duration = 0.25;
        [self.view.layer addAnimation:slide forKey:@"rgWrap"];
        self.rgIndex = to;
        [self layoutPages];
    });
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// 1.16.2: the viewer turns with the phone (the rest of the app stays
// upright: RGAppDelegate's window mask). Pages take the new size, fitted
// again; the shown photo stays.
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }

- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration {
    [super willRotateToInterfaceOrientation:to duration:duration];
    self.rgRotating = YES;
}

- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)to duration:(NSTimeInterval)duration {
    [super willAnimateRotationToInterfaceOrientation:to duration:duration];
    [self fitToView];
}

- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)from {
    [super didRotateFromInterfaceOrientation:from];
    self.rgRotating = NO;
}

// (Opened with the phone already sideways: the view comes at that size.)
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.rgRotating && fabs(self.rgScroll.frame.size.width - (self.view.bounds.size.width + kGap)) > 0.5) [self fitToView];
}

- (void)fitToView {
    CGSize b = self.view.bounds.size;
    self.rgScroll.frame = CGRectMake(0, 0, b.width + kGap, b.height);
    for (UILabel *l in @[self.rgCounter, self.rgInfo]) {
        CGRect f = l.frame;
        f.size.width = b.width - 20;
        l.frame = f;
    }
    [self layoutPages];
    for (RGZoomPage *page in [self.rgPages allValues]) [page fit];
}

@end
