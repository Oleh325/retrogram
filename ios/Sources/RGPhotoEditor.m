#import "RGLang.h"
#import "RGPhotoEditor.h"
#import "RGTheme.h"

enum { kModeNone, kModeCrop, kModeDraw };
enum { kHandleNone, kHandleMove, kHandleLeft = 1 << 2, kHandleRight = 1 << 3, kHandleTop = 1 << 4, kHandleBottom = 1 << 5 };

static const CGFloat kMinCrop = 44;   // the frame's smallest side, in points

// The picture's overlay: the drawing, and the crop frame with the rest
// dimmed. Everything is kept in the picture's pixels; `scale` = points
// per pixel here.
@interface RGEditCanvas : UIView
@property (nonatomic, assign) CGFloat scale;
@property (nonatomic, assign) CGRect crop;           // pixels
@property (nonatomic, assign) BOOL cropping;
@property (nonatomic, strong) NSMutableArray *strokes;   // { color, width (px), points (NSValue px) }
@end

@implementation RGEditCanvas

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSaveGState(c);
    CGContextScaleCTM(c, self.scale, self.scale);
    [RGEditCanvas drawStrokes:self.strokes in:c];
    CGContextRestoreGState(c);
    CGRect f = CGRectMake(self.crop.origin.x * self.scale, self.crop.origin.y * self.scale,
        self.crop.size.width * self.scale, self.crop.size.height * self.scale);
    BOOL whole = CGRectEqualToRect(CGRectIntegral(f), CGRectIntegral(self.bounds));
    if (!self.cropping && whole) return;
    // Outside the frame: dimmed (darker once it's decided).
    [[UIColor colorWithWhite:0 alpha:self.cropping ? 0.5 : 0.75] setFill];
    CGContextAddRect(c, self.bounds);
    CGContextAddRect(c, f);
    CGContextEOFillPath(c);
    if (!self.cropping) return;
    [[UIColor whiteColor] setStroke];
    CGContextSetLineWidth(c, 1);
    CGContextStrokeRect(c, CGRectInset(f, 0.5, 0.5));
    // Thirds, and thick corners to hold.
    [[UIColor colorWithWhite:1 alpha:0.4] setStroke];
    for (int i = 1; i < 3; i++) {
        CGFloat x = f.origin.x + f.size.width * i / 3, y = f.origin.y + f.size.height * i / 3;
        CGContextMoveToPoint(c, x, f.origin.y); CGContextAddLineToPoint(c, x, CGRectGetMaxY(f));
        CGContextMoveToPoint(c, f.origin.x, y); CGContextAddLineToPoint(c, CGRectGetMaxX(f), y);
    }
    CGContextStrokePath(c);
    [[UIColor whiteColor] setFill];
    CGFloat l = 18, t = 3;
    CGFloat xs[2] = { f.origin.x - t, CGRectGetMaxX(f) }, ys[2] = { f.origin.y - t, CGRectGetMaxY(f) };
    for (int i = 0; i < 2; i++) for (int j = 0; j < 2; j++) {
        CGFloat x = xs[i], y = ys[j];
        CGContextFillRect(c, CGRectMake(i ? x + t - l : x, y, l, t));
        CGContextFillRect(c, CGRectMake(x, j ? y + t - l : y, t, l));
    }
}

+ (void)drawStrokes:(NSArray *)strokes in:(CGContextRef)c {
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    for (NSDictionary *s in strokes) {
        NSArray *points = s[@"points"];
        if (!points.count) continue;
        [(UIColor *)s[@"color"] set];
        CGContextSetLineWidth(c, [s[@"width"] floatValue]);
        CGPoint p = [points[0] CGPointValue];
        if (points.count == 1) {
            CGFloat r = [s[@"width"] floatValue] / 2;
            CGContextFillEllipseInRect(c, CGRectMake(p.x - r, p.y - r, 2 * r, 2 * r));
            continue;
        }
        CGContextMoveToPoint(c, p.x, p.y);
        for (NSUInteger i = 1; i < points.count; i++) {
            CGPoint q = [points[i] CGPointValue];
            // (Smooth: through the middles, the points as controls.)
            CGContextAddQuadCurveToPoint(c, p.x, p.y, (p.x + q.x) / 2, (p.y + q.y) / 2);
            p = q;
        }
        CGContextAddLineToPoint(c, p.x, p.y);
        CGContextStrokePath(c);
    }
}

@end

@interface RGPhotoEditor ()
@property (nonatomic, strong) UIImage *rgImage;
@property (nonatomic, copy) void (^rgDone)(UIImage *);
@property (nonatomic, strong) UIImageView *rgView;
@property (nonatomic, strong) RGEditCanvas *rgCanvas;
@property (nonatomic, strong) UIView *rgColors;
@property (nonatomic, strong) UIBarButtonItem *rgCropItem, *rgDrawItem, *rgUndoItem;
@property (nonatomic, assign) NSInteger rgMode, rgHandle;
@property (nonatomic, assign) CGPoint rgLast;           // the drag's last point (pixels)
@property (nonatomic, strong) UIColor *rgColor;
@property (nonatomic, strong) NSArray *rgPalette;
@property (nonatomic, assign) CGFloat rgWidth;   // the line, in points on screen
@end

@implementation RGPhotoEditor

- (id)initWithImage:(UIImage *)image done:(void (^)(UIImage *))done {
    if ((self = [super init])) {
        _rgImage = image;
        _rgDone = done;
        self.title = RGL(@"Edit Photo");
        self.wantsFullScreenLayout = YES;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.rgView = [[UIImageView alloc] initWithImage:self.rgImage];
    [self.view addSubview:self.rgView];
    RGEditCanvas *canvas = [[RGEditCanvas alloc] init];
    canvas.backgroundColor = [UIColor clearColor];
    canvas.opaque = NO;
    canvas.contentMode = UIViewContentModeRedraw;
    canvas.strokes = [NSMutableArray array];
    CGSize px = [self pixelSize];
    canvas.crop = CGRectMake(0, 0, px.width, px.height);
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
    pan.maximumNumberOfTouches = 1;
    [self.view addGestureRecognizer:pan];
    [self.view addSubview:canvas];
    self.rgCanvas = canvas;
    // The tools: Crop | Draw, and Undo while drawing.
    self.rgCropItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Crop") style:UIBarButtonItemStyleBordered target:self action:@selector(cropTapped)];
    self.rgDrawItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Draw") style:UIBarButtonItemStyleBordered target:self action:@selector(drawTapped)];
    self.rgUndoItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Undo") style:UIBarButtonItemStyleBordered target:self action:@selector(undo)];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    self.toolbarItems = @[self.rgCropItem, flex, self.rgDrawItem, flex, self.rgUndoItem];
    // The colors, over the toolbar while drawing.
    NSArray *colors = self.rgPalette = @[[UIColor colorWithRed:0.95 green:0.23 blue:0.2 alpha:1], [UIColor colorWithRed:1 green:0.8 blue:0.1 alpha:1],
        [UIColor colorWithRed:0.2 green:0.78 blue:0.35 alpha:1], [UIColor colorWithRed:0.2 green:0.55 blue:0.95 alpha:1],
        [UIColor whiteColor], [UIColor blackColor]];
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    strip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    strip.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    // Three thicknesses at the left, then the colors.
    NSArray *widths = @[@3, @6, @12];
    CGFloat wstep = 34, step = 36;
    CGFloat x0 = roundf((strip.bounds.size.width - wstep * widths.count - 8 - step * colors.count) / 2);
    for (NSUInteger i = 0; i < widths.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x0 + i * wstep, 0, wstep, 44);
        b.tag = 100 + [widths[i] integerValue];
        b.accessibilityLabel = RGL(@"Line width");
        b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [b setImage:[RGPhotoEditor widthDot:[widths[i] floatValue] chosen:NO] forState:UIControlStateNormal];
        [b setImage:[RGPhotoEditor widthDot:[widths[i] floatValue] chosen:YES] forState:UIControlStateSelected];
        [b addTarget:self action:@selector(widthTapped:) forControlEvents:UIControlEventTouchUpInside];
        [strip addSubview:b];
    }
    x0 += wstep * widths.count + 8;
    self.rgWidth = 6;
    for (NSUInteger i = 0; i < colors.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(x0 + i * step, 0, step, 44);
        b.tag = i;
        b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        b.accessibilityLabel = RGL(@"Color");
        [b setImage:[RGPhotoEditor dot:colors[i] chosen:NO] forState:UIControlStateNormal];
        [b setImage:[RGPhotoEditor dot:colors[i] chosen:YES] forState:UIControlStateSelected];
        [b addTarget:self action:@selector(colorTapped:) forControlEvents:UIControlEventTouchUpInside];
        [strip addSubview:b];
    }
    strip.hidden = YES;
    self.rgColor = colors[0];
    [self.view addSubview:strip];
    self.rgColors = strip;
    [self showColors];
    [self updateTools];
}

// A thickness's button: a white dot that wide, in a ring when chosen.
+ (UIImage *)widthDot:(CGFloat)width chosen:(BOOL)chosen {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor whiteColor] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(15 - width / 2, 15 - width / 2, width, width));
    [[UIColor colorWithWhite:1 alpha:chosen ? 1 : 0.35] setStroke];
    CGContextSetLineWidth(c, chosen ? 2.5 : 1);
    CGContextStrokeEllipseInRect(c, CGRectMake(2.25, 2.25, 25.5, 25.5));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// A color's button: a filled circle, ringed in white when chosen.
+ (UIImage *)dot:(UIColor *)color chosen:(BOOL)chosen {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [color setFill];
    CGContextFillEllipseInRect(c, CGRectMake(6, 6, 18, 18));
    [[UIColor colorWithWhite:1 alpha:chosen ? 1 : 0.35] setStroke];
    CGContextSetLineWidth(c, chosen ? 2.5 : 1);
    CGContextStrokeEllipseInRect(c, chosen ? CGRectMake(2.25, 2.25, 25.5, 25.5) : CGRectMake(6.5, 6.5, 17, 17));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:NO animated:NO];
    self.navigationController.navigationBar.barStyle = UIBarStyleBlackTranslucent;
    self.navigationController.toolbar.barStyle = UIBarStyleBlackTranslucent;
    [[UIApplication sharedApplication] setStatusBarStyle:UIStatusBarStyleBlackTranslucent animated:animated];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication] setStatusBarStyle:UIStatusBarStyleDefault animated:animated];
}

- (CGSize)pixelSize {
    return CGSizeMake(self.rgImage.size.width * self.rgImage.scale, self.rgImage.size.height * self.rgImage.scale);
}

// The picture fits between the bars (with a margin for the frame's corners).
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGRect area = CGRectInset(CGRectMake(0, 64, self.view.bounds.size.width, self.view.bounds.size.height - 64 - 44 - 44), 14, 10);
    CGSize px = [self pixelSize];
    CGFloat scale = MIN(area.size.width / px.width, area.size.height / px.height);
    CGSize s = CGSizeMake(roundf(px.width * scale), roundf(px.height * scale));
    CGRect f = CGRectMake(roundf(CGRectGetMidX(area) - s.width / 2), roundf(CGRectGetMidY(area) - s.height / 2), s.width, s.height);
    self.rgView.frame = f;
    self.rgCanvas.frame = f;
    self.rgCanvas.scale = scale;
    [self.rgCanvas setNeedsDisplay];
    self.rgColors.frame = CGRectMake(0, self.view.bounds.size.height - 44 - 44, self.view.bounds.size.width, 44);
}

#pragma mark - tools

- (void)updateTools {
    self.rgCropItem.style = self.rgMode == kModeCrop ? UIBarButtonItemStyleDone : UIBarButtonItemStyleBordered;
    self.rgDrawItem.style = self.rgMode == kModeDraw ? UIBarButtonItemStyleDone : UIBarButtonItemStyleBordered;
    self.rgUndoItem.enabled = self.rgCanvas.strokes.count > 0;
    self.rgColors.hidden = self.rgMode != kModeDraw;
    self.rgCanvas.cropping = self.rgMode == kModeCrop;
    [self.rgCanvas setNeedsDisplay];
}

- (void)cropTapped {
    self.rgMode = self.rgMode == kModeCrop ? kModeNone : kModeCrop;
    [self updateTools];
}

- (void)drawTapped {
    self.rgMode = self.rgMode == kModeDraw ? kModeNone : kModeDraw;
    [self updateTools];
}

- (void)undo {
    [self.rgCanvas.strokes removeLastObject];
    [self updateTools];
}

- (void)colorTapped:(UIButton *)b {
    if (b.tag < (NSInteger)self.rgPalette.count) self.rgColor = self.rgPalette[b.tag];
    [self showColors];
}

- (void)widthTapped:(UIButton *)b {
    self.rgWidth = b.tag - 100;
    [self showColors];
}

- (void)showColors {
    for (UIButton *b in self.rgColors.subviews)
        if ([b isKindOfClass:[UIButton class]] && b.tag >= 100) b.selected = b.tag - 100 == (NSInteger)self.rgWidth;
    for (UIButton *b in self.rgColors.subviews)
        if ([b isKindOfClass:[UIButton class]] && b.tag < 100) b.selected = b.tag < (NSInteger)self.rgPalette.count && self.rgPalette[b.tag] == self.rgColor;
}

#pragma mark - touches

- (CGPoint)pixelAt:(CGPoint)p {
    CGFloat s = self.rgCanvas.scale;
    return CGPointMake(p.x / s, p.y / s);
}

- (void)dragged:(UIPanGestureRecognizer *)g {
    CGPoint px = [self pixelAt:[g locationInView:self.rgCanvas]];
    if (self.rgMode == kModeDraw) [self draw:g at:px];
    else if (self.rgMode == kModeCrop) [self crop:g at:px];
}

- (void)draw:(UIPanGestureRecognizer *)g at:(CGPoint)px {
    CGSize size = [self pixelSize];
    px.x = MAX(0, MIN(size.width, px.x));
    px.y = MAX(0, MIN(size.height, px.y));
    if (g.state == UIGestureRecognizerStateBegan) {
        // As wide on screen as chosen, whatever the picture's size.
        [self.rgCanvas.strokes addObject:@{ @"color": self.rgColor, @"width": @(self.rgWidth / self.rgCanvas.scale),
            @"points": [NSMutableArray arrayWithObject:[NSValue valueWithCGPoint:px]] }];
        [self updateTools];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [[self.rgCanvas.strokes lastObject][@"points"] addObject:[NSValue valueWithCGPoint:px]];
        [self.rgCanvas setNeedsDisplay];
    }
}

- (void)crop:(UIPanGestureRecognizer *)g at:(CGPoint)px {
    CGRect r = self.rgCanvas.crop;
    if (g.state == UIGestureRecognizerStateBegan) {
        // Which part was taken: a corner or edge within 30 points, or inside.
        CGFloat near = 30 / self.rgCanvas.scale;
        NSInteger h = kHandleNone;
        if (fabs(px.x - CGRectGetMinX(r)) < near) h |= kHandleLeft;
        else if (fabs(px.x - CGRectGetMaxX(r)) < near) h |= kHandleRight;
        if (fabs(px.y - CGRectGetMinY(r)) < near) h |= kHandleTop;
        else if (fabs(px.y - CGRectGetMaxY(r)) < near) h |= kHandleBottom;
        if (h == kHandleNone && CGRectContainsPoint(r, px)) h = kHandleMove;
        self.rgHandle = h;
        self.rgLast = px;
        return;
    }
    if (g.state != UIGestureRecognizerStateChanged || self.rgHandle == kHandleNone) return;
    CGFloat dx = px.x - self.rgLast.x, dy = px.y - self.rgLast.y;
    self.rgLast = px;
    CGSize size = [self pixelSize];
    CGFloat min = kMinCrop / self.rgCanvas.scale;
    CGFloat x0 = CGRectGetMinX(r), y0 = CGRectGetMinY(r), x1 = CGRectGetMaxX(r), y1 = CGRectGetMaxY(r);
    if (self.rgHandle == kHandleMove) {
        dx = MAX(-x0, MIN(size.width - x1, dx));
        dy = MAX(-y0, MIN(size.height - y1, dy));
        x0 += dx; x1 += dx; y0 += dy; y1 += dy;
    } else {
        if (self.rgHandle & kHandleLeft) x0 = MAX(0, MIN(x1 - min, x0 + dx));
        if (self.rgHandle & kHandleRight) x1 = MIN(size.width, MAX(x0 + min, x1 + dx));
        if (self.rgHandle & kHandleTop) y0 = MAX(0, MIN(y1 - min, y0 + dy));
        if (self.rgHandle & kHandleBottom) y1 = MIN(size.height, MAX(y0 + min, y1 + dy));
    }
    self.rgCanvas.crop = CGRectMake(x0, y0, x1 - x0, y1 - y0);
    [self.rgCanvas setNeedsDisplay];
}

#pragma mark - done

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)done {
    CGSize size = [self pixelSize];
    CGRect crop = CGRectIntegral(self.rgCanvas.crop);
    BOOL cropped = !CGRectEqualToRect(crop, CGRectMake(0, 0, size.width, size.height));
    UIImage *out = nil;
    if (cropped || self.rgCanvas.strokes.count) {
        // The picture with the drawing at full size, then the frame cut out.
        UIGraphicsBeginImageContextWithOptions(crop.size, YES, 1);
        CGContextRef c = UIGraphicsGetCurrentContext();
        CGContextTranslateCTM(c, -crop.origin.x, -crop.origin.y);
        [self.rgImage drawInRect:CGRectMake(0, 0, size.width, size.height)];
        [RGEditCanvas drawStrokes:self.rgCanvas.strokes in:c];
        out = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    void (^finish)(UIImage *) = self.rgDone;
    [self dismissViewControllerAnimated:YES completion:nil];
    if (finish && out) finish(out);
}

@end
