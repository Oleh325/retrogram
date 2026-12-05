#import "RGPhotoViewer.h"
#import "RGImages.h"
#import "RGAPI.h"

static const CGFloat kGap = 20;   // between pages while swiping

#pragma mark - one zoomable photo

@interface RGZoomPage : UIScrollView <UIScrollViewDelegate>
@property (nonatomic, strong) UIImageView *rgImage;
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
@property (nonatomic, strong) UITapGestureRecognizer *rgDoubleTap;
@property (nonatomic, copy) NSString *rgURL;
- (void)setPicture:(UIImage *)image;
- (void)load:(NSString *)url;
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
        _rgSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
        _rgSpinner.hidesWhenStopped = YES;
        _rgDoubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)];
        _rgDoubleTap.numberOfTapsRequired = 2;
        [self addGestureRecognizer:_rgDoubleTap];
    }
    return self;
}

- (void)load:(NSString *)url {
    if ([self.rgURL isEqualToString:url] && self.rgImage.image && ![self.rgSpinner isAnimating]) return;
    self.rgURL = url;
    if (!self.rgSpinner.superview) [self.superview addSubview:self.rgSpinner];
    self.rgSpinner.center = self.center;
    [self.rgSpinner startAnimating];
    __weak RGZoomPage *weakSelf = self;
    [RGImages full:url done:^(UIImage *image) {
        RGZoomPage *me = weakSelf;
        if (!me || ![me.rgURL isEqualToString:url]) return;
        [me.rgSpinner stopAnimating];
        if (image) [me setPicture:image];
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
    [self.rgSpinner stopAnimating];
}

- (void)removeFromSuperview {
    [self.rgSpinner removeFromSuperview];
    [super removeFromSuperview];
}

// The picture fitted into the page at zoom 1; up to 4x.
- (void)fit {
    UIImage *image = self.rgImage.image;
    self.zoomScale = 1;
    if (!image) return;
    CGSize box = self.bounds.size;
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

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView { return self.rgImage; }
- (void)scrollViewDidZoom:(UIScrollView *)scrollView { [self centerImage]; }

- (void)doubleTap:(UITapGestureRecognizer *)tap {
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
@property (nonatomic, assign) NSInteger rgTotal;
@property (nonatomic, assign) BOOL rgFetching, rgOlderDone, rgNewerDone;
@property (nonatomic, strong) UIScrollView *rgScroll;
@property (nonatomic, strong) UILabel *rgCounter, *rgInfo;
@property (nonatomic, strong) UITapGestureRecognizer *rgSingleTap;
@property (nonatomic, assign) BOOL rgStatusWasHidden;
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
    [view addSubview:scroll];
    self.rgScroll = scroll;

    UITapGestureRecognizer *one = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)];
    [scroll addGestureRecognizer:one];
    self.rgSingleTap = one;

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
        [page load:item[@"full"]];
    }
    [self showCounter];
    // More near the ends.
    if (!self.rgFetching && self.rgItems.count) {
        if (at <= 2 && !self.rgOlderDone) [self fetchAround:[self.rgItems[0][@"id"] longLongValue]];
        else if (at >= (NSInteger)self.rgItems.count - 3 && !self.rgNewerDone) [self fetchAround:[[self.rgItems lastObject][@"id"] longLongValue]];
    }
}

- (void)showCounter {
    NSDictionary *item = self.rgIndex < (NSInteger)self.rgItems.count ? self.rgItems[self.rgIndex] : nil;
    NSNumber *pos = [item[@"pos"] isKindOfClass:[NSNumber class]] ? item[@"pos"] : nil;
    self.rgCounter.text = pos && self.rgTotal ? [NSString stringWithFormat:@"%@ of %ld", pos, (long)self.rgTotal] : @"";
    self.rgInfo.text = [item[@"info"] isKindOfClass:[NSString class]] ? item[@"info"] : @"";
}

- (void)fetchAround:(long long)msgId {
    self.rgFetching = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/media?at=%lld", self.rgChatId, msgId];
    __weak RGPhotoViewer *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGPhotoViewer *me = weakSelf;
        if (!me) return;
        me.rgFetching = NO;
        NSArray *items = [json isKindOfClass:[NSDictionary class]] && [json[@"items"] isKindOfClass:[NSArray class]] ? json[@"items"] : nil;
        if (!items) { me.rgOlderDone = me.rgNewerDone = YES; return; }
        me.rgTotal = [json[@"total"] integerValue];
        [me merge:items];
    }];
}

// Adds fetched items (by id; message ids grow with time, so sorting by id
// keeps the chat's order) and stays on the shown photo.
- (void)merge:(NSArray *)items {
    long long shown = [self.rgItems[self.rgIndex][@"id"] longLongValue];
    long long oldFirst = [self.rgItems[0][@"id"] longLongValue], oldLast = [[self.rgItems lastObject][@"id"] longLongValue];
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (NSDictionary *i in self.rgItems) byId[i[@"id"]] = i;
    for (NSDictionary *i in items) {
        if (![i isKindOfClass:[NSDictionary class]] || ![i[@"id"] isKindOfClass:[NSNumber class]] || ![i[@"full"] isKindOfClass:[NSString class]]) continue;
        byId[i[@"id"]] = i;   // the server's has the position and info
    }
    NSArray *ids = [[byId allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *merged = [NSMutableArray arrayWithCapacity:ids.count];
    for (NSNumber *k in ids) [merged addObject:byId[k]];
    BOOL grewOlder = merged.count && [merged[0][@"id"] longLongValue] < oldFirst;
    BOOL grewNewer = merged.count && [[merged lastObject][@"id"] longLongValue] > oldLast;
    // An end that didn't grow (or holds the chat's first / last photo) is done.
    if (!grewOlder) self.rgOlderDone = YES;
    if (!grewNewer) self.rgNewerDone = YES;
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
    if (scrollView != self.rgScroll) return;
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

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }

@end
