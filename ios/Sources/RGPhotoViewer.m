#import "RGPhotoViewer.h"
#import "RGImages.h"

@interface RGPhotoViewer ()
@property (nonatomic, copy) NSString *rgURL;
@property (nonatomic, strong) UIImage *rgPlaceholder;
@property (nonatomic, strong) UIScrollView *rgScroll;
@property (nonatomic, strong) UIImageView *rgImage;
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
@property (nonatomic, assign) BOOL rgStatusWasHidden;
@end

@implementation RGPhotoViewer

- (id)initWithURL:(NSString *)full placeholder:(UIImage *)placeholder {
    if ((self = [super init])) {
        _rgURL = [full copy];
        _rgPlaceholder = placeholder;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
        self.wantsFullScreenLayout = YES;
    }
    return self;
}

- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    view.backgroundColor = [UIColor blackColor];
    self.view = view;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scroll.delegate = self;
    scroll.showsHorizontalScrollIndicator = scroll.showsVerticalScrollIndicator = NO;
    scroll.bouncesZoom = YES;
    scroll.backgroundColor = [UIColor blackColor];
    [view addSubview:scroll];
    self.rgScroll = scroll;

    UIImageView *image = [[UIImageView alloc] initWithImage:self.rgPlaceholder];
    [scroll addSubview:image];
    self.rgImage = image;

    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    spin.center = CGPointMake(view.bounds.size.width / 2, view.bounds.size.height / 2);
    spin.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    spin.hidesWhenStopped = YES;
    [view addSubview:spin];
    self.rgSpinner = spin;

    UITapGestureRecognizer *two = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)];
    two.numberOfTapsRequired = 2;
    UITapGestureRecognizer *one = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)];
    [one requireGestureRecognizerToFail:two];
    [scroll addGestureRecognizer:two];
    [scroll addGestureRecognizer:one];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIApplication *app = [UIApplication sharedApplication];
    self.rgStatusWasHidden = app.statusBarHidden;
    [app setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];
    [self fit];
    if (!self.rgImage.image || self.rgPlaceholder) [self.rgSpinner startAnimating];
    __weak RGPhotoViewer *weakSelf = self;
    [RGImages full:self.rgURL done:^(UIImage *image) {
        RGPhotoViewer *me = weakSelf;
        if (!me) return;
        [me.rgSpinner stopAnimating];
        if (!image) return;
        me.rgImage.image = image;
        [me fit];
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication] setStatusBarHidden:self.rgStatusWasHidden withAnimation:UIStatusBarAnimationFade];
}

// The picture fitted into the screen at zoom 1; up to 4x (or its pixels).
- (void)fit {
    UIImage *image = self.rgImage.image;
    if (!image) return;
    UIScrollView *scroll = self.rgScroll;
    scroll.zoomScale = 1;
    CGSize box = scroll.bounds.size;
    CGFloat k = MIN(box.width / image.size.width, box.height / image.size.height);
    CGSize fitted = CGSizeMake(floorf(image.size.width * k), floorf(image.size.height * k));
    self.rgImage.frame = CGRectMake(0, 0, fitted.width, fitted.height);
    scroll.contentSize = fitted;
    scroll.minimumZoomScale = 1;
    scroll.maximumZoomScale = MAX(4, 1 / k);
    [self center];
}

- (void)center {
    UIScrollView *scroll = self.rgScroll;
    CGSize box = scroll.bounds.size, content = self.rgImage.frame.size;
    CGFloat x = MAX(0, (box.width - content.width) / 2), y = MAX(0, (box.height - content.height) / 2);
    scroll.contentInset = UIEdgeInsetsMake(y, x, y, x);
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return self.rgImage;
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
    [self center];
}

- (void)doubleTap:(UITapGestureRecognizer *)tap {
    UIScrollView *scroll = self.rgScroll;
    if (scroll.zoomScale > 1.01) {
        [scroll setZoomScale:1 animated:YES];
        return;
    }
    CGPoint p = [tap locationInView:self.rgImage];
    CGFloat zoom = 2.5f;
    CGSize box = scroll.bounds.size;
    CGRect r = CGRectMake(p.x - box.width / zoom / 2, p.y - box.height / zoom / 2, box.width / zoom, box.height / zoom);
    [scroll zoomToRect:r animated:YES];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }

@end
