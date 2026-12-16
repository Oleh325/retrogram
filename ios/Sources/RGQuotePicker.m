#import "RGLang.h"
#import "RGQuotePicker.h"
#import "RGTheme.h"

// (iOS's Copy / Select All / Define menu covered the Quote button: none
// here, selecting still works. On iOS 6 the menu belongs to the web view
// inside the text view, so it's also hidden whenever it shows.)
@interface RGQuoteTextView : UITextView
@end

@implementation RGQuoteTextView
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    return NO;
}
@end

@interface RGQuotePicker ()
@property (nonatomic, copy) NSString *rgText;
@property (nonatomic, copy) void (^rgPicked)(NSString *, NSUInteger);
@property (nonatomic, strong) UITextView *rgView;
@end

@implementation RGQuotePicker

- (id)initWithText:(NSString *)text picked:(void (^)(NSString *, NSUInteger))picked {
    if ((self = [super init])) {
        _rgText = text ?: @"";
        _rgPicked = picked;
        self.title = RGL(@"Quote");
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(menuShown)
        name:UIMenuControllerWillShowMenuNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(menuShown)
        name:UIMenuControllerDidShowMenuNotification object:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIMenuControllerWillShowMenuNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIMenuControllerDidShowMenuNotification object:nil];
}

- (void)menuShown {
    // (Next turn: hiding it while it's opening doesn't take.)
    dispatch_async(dispatch_get_main_queue(), ^{
        [[UIMenuController sharedMenuController] setMenuVisible:NO animated:NO];
    });
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Quote") style:UIBarButtonItemStyleDone target:self action:@selector(quote)];
    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, self.view.bounds.size.width - 24, 20)];
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    hint.text = RGL(@"Select the part to quote (hold a word, then drag).");
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = RGColor(0x6d7884, 0x8b96a2);
    hint.backgroundColor = [UIColor clearColor];
    [self.view addSubview:hint];
    UITextView *v = [[RGQuoteTextView alloc] initWithFrame:CGRectMake(4, 30, self.view.bounds.size.width - 8, self.view.bounds.size.height - 30)];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    v.editable = NO;   // (still selectable on iOS 6)
    v.text = self.rgText;
    v.font = [UIFont systemFontOfSize:17];
    v.textColor = RGColor(0x000000, 0xe8eaed);
    v.backgroundColor = [UIColor clearColor];
    if ([RGTheme dark]) v.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [self.view addSubview:v];
    self.rgView = v;
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)quote {
    NSRange r = self.rgView.selectedRange;
    if (r.location == NSNotFound || r.location > self.rgText.length) r = NSMakeRange(0, 0);
    r.length = MIN(r.length, self.rgText.length - r.location);
    if (!r.length) r = NSMakeRange(0, self.rgText.length);
    // (Spaces at its ends aren't quoted.)
    NSString *piece = [self.rgText substringWithRange:r];
    NSString *trimmed = [piece stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) { [self cancel]; return; }
    NSUInteger lead = [piece rangeOfString:trimmed].location;
    if (trimmed.length > 1024) trimmed = [trimmed substringToIndex:1024];
    void (^picked)(NSString *, NSUInteger) = self.rgPicked;
    NSUInteger position = r.location + (lead == NSNotFound ? 0 : lead);
    [self dismissViewControllerAnimated:YES completion:nil];
    if (picked) picked(trimmed, position);
}

@end
