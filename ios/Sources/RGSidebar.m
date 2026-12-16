#import "RGLang.h"
#import "RGSidebar.h"
#import "RGEmojiLabel.h"
#import <QuartzCore/QuartzCore.h>
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"
#import "RGSettingsViewController.h"
#import "RGFolderViewController.h"
#import "RGChatListViewController.h"
#import "RGCreateViewController.h"
#import "RGStorageViewController.h"
#import "RGAccounts.h"

static const CGFloat kWidth = 260;

// (1.10.1) Every row is a button, and a scroll view doesn't take a drag
// that starts on a control unless asked: the panel never scrolled.
@interface RGSidebarScroll : UIScrollView
@end

@implementation RGSidebarScroll
- (BOOL)touchesShouldCancelInContentView:(UIView *)view { return YES; }
@end

@interface RGSidebar ()
@property (nonatomic, strong) UIView *rgBackdrop;
@property (nonatomic, strong) UIView *rgPanel;
@property (nonatomic, strong) UIImageView *rgPhoto;
@property (nonatomic, strong) UILabel *rgName, *rgSub, *rgVersion;
// What's on the panel, scrolling when it's taller than the screen (1.2.0:
// the version line went under Log out on the 4S).
@property (nonatomic, strong) UIScrollView *rgContent;
@property (nonatomic, copy) NSString *rgPhotoURL;
@property (nonatomic, weak) UINavigationController *rgNav;
@property (nonatomic, strong) NSArray *rgAccounts;   // (1.10.0) the other accounts' keys, by button tag
@property (nonatomic, strong) NSMutableArray *rgUnreadPills;   // (1.10.1) their unread counts, by tag
@end

@implementation RGSidebar

+ (UIImage *)burgerImage {
    // 20 x 3 bars, 6 apart, corners 1, with the website's dark line above
    // each (box-shadow 0 -1px rgba(0, 0, 0, 0.3)).
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(20, 16), NO, 0);
    for (int i = 0; i < 3; i++) {
        [[UIColor colorWithWhite:0 alpha:0.3] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, i * 6, 20, 3) cornerRadius:1] fill];
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, i * 6 + 1, 20, 3) cornerRadius:1] fill];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The menu's line icons (0.6.2), 22 pt, drawn on a 24 grid: two people,
// a megaphone, a gear, a door with an arrow.
+ (UIImage *)menuIcon:(NSString *)name color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(c, 22.0f / 24, 22.0f / 24);
    [color setStroke];
    UIBezierPath *p = [UIBezierPath bezierPath];
    p.lineWidth = 1.8f;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    if ([name isEqualToString:@"group"]) {
        [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(5, 4.5, 7.5, 7.5)]];
        [p moveToPoint:CGPointMake(2.5, 20)];
        [p addArcWithCenter:CGPointMake(8.75, 20) radius:6.25 startAngle:M_PI endAngle:0 clockwise:YES];
        [p moveToPoint:CGPointMake(15.5, 5.2)];
        [p addArcWithCenter:CGPointMake(17, 8.5) radius:3.3 startAngle:-1.98 endAngle:1.98 clockwise:YES];
        [p moveToPoint:CGPointMake(17.5, 14.3)];
        [p addArcWithCenter:CGPointMake(17, 20) radius:5.5 startAngle:-1.48 endAngle:0 clockwise:YES];
    } else if ([name isEqualToString:@"channel"]) {
        [p moveToPoint:CGPointMake(3.5, 9.5)];
        [p addLineToPoint:CGPointMake(3.5, 14.5)];
        [p addLineToPoint:CGPointMake(8, 14.5)];
        [p addLineToPoint:CGPointMake(18, 19.5)];
        [p addLineToPoint:CGPointMake(18, 4.5)];
        [p addLineToPoint:CGPointMake(8, 9.5)];
        [p closePath];
        [p moveToPoint:CGPointMake(8, 14.5)];
        [p addLineToPoint:CGPointMake(9.5, 20)];
        [p moveToPoint:CGPointMake(21, 10)];
        [p addLineToPoint:CGPointMake(21, 14)];
    } else if ([name isEqualToString:@"settings"]) {
        [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9, 9, 6, 6)]];
        [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(5, 5, 14, 14)]];
        [p stroke];
        UIBezierPath *teeth = [UIBezierPath bezierPath];
        teeth.lineWidth = 3.2f;
        for (int i = 0; i < 8; i++) {
            CGFloat a = (CGFloat)(i * M_PI_4);
            [teeth moveToPoint:CGPointMake(12 + 7 * cosf(a), 12 + 7 * sinf(a))];
            [teeth addLineToPoint:CGPointMake(12 + 9.6f * cosf(a), 12 + 9.6f * sinf(a))];
        }
        [teeth stroke];
        p = nil;
    } else if ([name isEqualToString:@"trash"]) {
        // A bin with a lid (1.1.18).
        [p moveToPoint:CGPointMake(4, 6.5)];
        [p addLineToPoint:CGPointMake(20, 6.5)];
        [p moveToPoint:CGPointMake(9.5, 6.5)];
        [p addLineToPoint:CGPointMake(10, 4)];
        [p addLineToPoint:CGPointMake(14, 4)];
        [p addLineToPoint:CGPointMake(14.5, 6.5)];
        [p moveToPoint:CGPointMake(6, 6.5)];
        [p addLineToPoint:CGPointMake(7, 20)];
        [p addLineToPoint:CGPointMake(17, 20)];
        [p addLineToPoint:CGPointMake(18, 6.5)];
        [p moveToPoint:CGPointMake(10, 10)];
        [p addLineToPoint:CGPointMake(10.3, 16.5)];
        [p moveToPoint:CGPointMake(14, 10)];
        [p addLineToPoint:CGPointMake(13.7, 16.5)];
    } else if ([name isEqualToString:@"folders"]) {
        [p moveToPoint:CGPointMake(3, 6.5)];
        [p addLineToPoint:CGPointMake(3, 19)];
        [p addLineToPoint:CGPointMake(21, 19)];
        [p addLineToPoint:CGPointMake(21, 8.5)];
        [p addLineToPoint:CGPointMake(11.5, 8.5)];
        [p addLineToPoint:CGPointMake(9.5, 5)];
        [p addLineToPoint:CGPointMake(4.5, 5)];
        [p closePath];
    } else if ([name isEqualToString:@"archive"]) {
        [p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 4.5, 18, 4.5) cornerRadius:1]];
        [p moveToPoint:CGPointMake(4.5, 9)];
        [p addLineToPoint:CGPointMake(4.5, 19.5)];
        [p addLineToPoint:CGPointMake(19.5, 19.5)];
        [p addLineToPoint:CGPointMake(19.5, 9)];
        [p moveToPoint:CGPointMake(9.5, 13)];
        [p addLineToPoint:CGPointMake(14.5, 13)];
    } else if ([name isEqualToString:@"add"]) {
        [p moveToPoint:CGPointMake(12, 4.5)];
        [p addLineToPoint:CGPointMake(12, 19.5)];
        [p moveToPoint:CGPointMake(4.5, 12)];
        [p addLineToPoint:CGPointMake(19.5, 12)];
    } else {   // logout
        [p moveToPoint:CGPointMake(13, 4)];
        [p addLineToPoint:CGPointMake(5, 4)];
        [p addLineToPoint:CGPointMake(5, 20)];
        [p addLineToPoint:CGPointMake(13, 20)];
        [p moveToPoint:CGPointMake(10, 12)];
        [p addLineToPoint:CGPointMake(20.5, 12)];
        [p moveToPoint:CGPointMake(16.5, 8)];
        [p addLineToPoint:CGPointMake(20.5, 12)];
        [p addLineToPoint:CGPointMake(16.5, 16)];
    }
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (void)showIn:(UIView *)container nav:(UINavigationController *)nav {
    RGSidebar *bar = [[RGSidebar alloc] initWithFrame:container.bounds];
    bar.rgNav = nav;
    [container addSubview:bar];
    [bar open];
}

- (UILabel *)label:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[RGEmojiLabel alloc] init];
    l.font = font;
    l.textColor = color;
    l.backgroundColor = [UIColor clearColor];
    [self.rgContent addSubview:l];
    return l;
}

// The website's lines between parts: #1b2129, then a faint light one.
- (void)lineAt:(CGFloat)y {
    UIView *dark = [[UIView alloc] initWithFrame:CGRectMake(0, y, kWidth, 1)];
    dark.backgroundColor = [RGFormat hex:0x1b2129];
    UIView *light = [[UIView alloc] initWithFrame:CGRectMake(0, y + 1, kWidth, 1)];
    light.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    [self.rgContent addSubview:dark];
    [self.rgContent addSubview:light];
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UIView *backdrop = [[UIView alloc] initWithFrame:self.bounds];
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        [backdrop addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
        [self addSubview:backdrop];
        self.rgBackdrop = backdrop;
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(close)];
        swipe.direction = UISwipeGestureRecognizerDirectionLeft;
        [self addGestureRecognizer:swipe];

        CGFloat h = self.bounds.size.height;
        UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kWidth, h)];
        panel.autoresizingMask = UIViewAutoresizingFlexibleHeight;
        // The gradient as a stretched picture (no layer kept animating).
        UIImageView *back = [[UIImageView alloc] initWithFrame:panel.bounds];
        back.autoresizingMask = UIViewAutoresizingFlexibleHeight;
        back.image = [self gradientHeight:h];
        [panel addSubview:back];
        panel.layer.shadowColor = [UIColor blackColor].CGColor;
        panel.layer.shadowOpacity = 0.4;
        panel.layer.shadowRadius = 3;
        panel.layer.shadowOffset = CGSizeMake(2, 0);
        panel.layer.shadowPath = [UIBezierPath bezierPathWithRect:panel.bounds].CGPath;
        [self addSubview:panel];
        self.rgPanel = panel;
        UIScrollView *content = [[RGSidebarScroll alloc] initWithFrame:panel.bounds];
        content.autoresizingMask = UIViewAutoresizingFlexibleHeight;
        content.backgroundColor = [UIColor clearColor];
        content.scrollsToTop = NO;
        content.delaysContentTouches = NO;   // (the items light up at once)
        content.indicatorStyle = UIScrollViewIndicatorStyleWhite;
        [panel addSubview:content];
        self.rgContent = content;

        // Profile (0.6.2): the 56 pt picture with the name, @username and
        // phone beside it, not under it, so it takes little room.
        self.rgPhoto = [[UIImageView alloc] initWithFrame:CGRectMake(16, 36, 56, 56)];
        [content addSubview:self.rgPhoto];
        self.rgName = [self label:[UIFont boldSystemFontOfSize:18] color:[UIColor whiteColor]];
        self.rgName.shadowColor = [UIColor colorWithWhite:0 alpha:0.4];
        self.rgName.shadowOffset = CGSizeMake(0, -1);
        self.rgName.font = [UIFont boldSystemFontOfSize:17];
        self.rgName.frame = CGRectMake(84, 36, kWidth - 84 - 12, 21);
        self.rgSub = [self label:[UIFont systemFontOfSize:14] color:[RGFormat hex:0x9aa7b5]];
        self.rgSub.numberOfLines = 2;
        self.rgSub.frame = CGRectMake(84, 58, kWidth - 84 - 12, 34);
        // (1.1.18: 16 pt above and below the picture; the status bar's
        // 20 pt cover the top, so it was 6 above.)
        CGFloat y = 36 + 56 + 16;
        // The profile opens Settings (a clear button over it).
        UIButton *profile = [UIButton buttonWithType:UIButtonTypeCustom];
        profile.frame = CGRectMake(0, 0, kWidth, y);
        [profile setBackgroundImage:[self fill:[UIColor colorWithWhite:1 alpha:0.06]] forState:UIControlStateHighlighted];
        [profile addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
        [content insertSubview:profile atIndex:0];
        [self lineAt:y];
        y += 2;

        // 1.10.0: the other accounts (a tap switches), then Add Account.
        NSArray *others = [RGAccounts others];
        NSMutableArray *keys = [NSMutableArray array];
        self.rgUnreadPills = [NSMutableArray array];
        for (NSDictionary *e in others) {
            NSDictionary *me = e[@"me"];
            NSString *name = [me[@"name"] isKindOfClass:[NSString class]] ? me[@"name"] : @"";
            UIButton *b = [self item:name y:y];
            b.tag = keys.count;
            [keys addObject:e[@"key"]];
            b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 56);   // (room for the count)
            UIButton *pill = [UIButton buttonWithType:UIButtonTypeCustom];
            pill.userInteractionEnabled = NO;
            pill.titleLabel.font = [UIFont boldSystemFontOfSize:14];
            pill.contentEdgeInsets = UIEdgeInsetsMake(1, 6, 0, 6);
            [pill setBackgroundImage:[RGFormat badgeImageWithColor:[UIColor colorWithRed:0.24 green:0.56 blue:0.90 alpha:1]] forState:UIControlStateNormal];
            [pill setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
            pill.frame = CGRectMake(0, y + 14, 20, 20);
            pill.hidden = YES;
            [content addSubview:pill];
            [self.rgUnreadPills addObject:pill];
            b.titleEdgeInsets = UIEdgeInsetsMake(0, 12, 0, -12);
            NSString *url = [me[@"photo"] isKindOfClass:[NSString class]] ? me[@"photo"] : nil;
            UIImage *pic = [RGImages cachedCircle:url side:30];
            [b setImage:pic ?: [RGFormat avatarForTitle:name colorId:[me[@"color"] isKindOfClass:[NSNumber class]] ? [me[@"color"] integerValue] : 5
                chatId:[me[@"id"] longLongValue] saved:NO side:30] forState:UIControlStateNormal];
            if (url.length && !pic) {
                __weak UIButton *weakButton = b;
                [RGImages circle:url side:30 done:^(UIImage *image) { if (image) [weakButton setImage:image forState:UIControlStateNormal]; }];
            }
            [b addTarget:self action:@selector(switchAccount:) forControlEvents:UIControlEventTouchUpInside];
            y += 48;
        }
        self.rgAccounts = keys;
        [self showUnread];
        if ([RGAccounts canAdd]) {
            UIButton *add = [self item:RGL(@"Add Account") y:y];
            [add setImage:[RGSidebar menuIcon:@"add" color:[UIColor colorWithWhite:1 alpha:0.75]] forState:UIControlStateNormal];
            [add addTarget:self action:@selector(addAccount) forControlEvents:UIControlEventTouchUpInside];
            y += 48;
        }
        [self lineAt:y];
        y += 2;

        // The website's menu items (0.6.2).
        // 0.7.5: Folders, and Archived Chats while its row is hidden.
        NSMutableArray *items = [@[@[RGL(@"New Group"), @"newGroup", @"group"], @[RGL(@"New Channel"), @"newChannel", @"channel"],
                                   @[RGL(@"Folders"), @"openFolders", @"folders"]] mutableCopy];
        if ([RGChatListViewController archiveHidden]) [items addObject:@[RGL(@"Archived Chats"), @"openArchive", @"archive"]];
        [items addObject:@[RGL(@"Clear Cache"), @"openStorage", @"trash"]];
        [items addObject:@[RGL(@"Settings"), @"openSettings", @"settings"]];
        for (NSArray *item in items) {
            UIButton *b = [self item:item[0] y:y];
            [b setImage:[RGSidebar menuIcon:item[2] color:[UIColor colorWithWhite:1 alpha:0.75]] forState:UIControlStateNormal];
            [b addTarget:self action:NSSelectorFromString(item[1]) forControlEvents:UIControlEventTouchUpInside];
            y += 48;
        }
        [self lineAt:y];
        y += 2;

        UIButton *logout = [UIButton buttonWithType:UIButtonTypeCustom];
        logout.frame = CGRectMake(0, y, kWidth, 48);
        logout.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        logout.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
        logout.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        logout.titleLabel.shadowOffset = CGSizeMake(0, -1);
        [logout setTitle:RGL(@"Log out") forState:UIControlStateNormal];
        [logout setImage:[RGSidebar menuIcon:@"logout" color:[RGFormat hex:0xff8a8a]] forState:UIControlStateNormal];
        logout.titleEdgeInsets = UIEdgeInsetsMake(0, 14, 0, -14);
        [logout setTitleColor:[RGFormat hex:0xff8a8a] forState:UIControlStateNormal];
        [logout setTitleShadowColor:[UIColor colorWithWhite:0 alpha:0.4] forState:UIControlStateNormal];
        [logout setBackgroundImage:[self fill:[UIColor colorWithWhite:1 alpha:0.08]] forState:UIControlStateHighlighted];
        [logout addTarget:self action:@selector(askLogOut) forControlEvents:UIControlEventTouchUpInside];
        [content addSubview:logout];
        y += 48;
        [self lineAt:y];

        self.rgVersion = [self label:[UIFont systemFontOfSize:12] color:[RGFormat hex:0x6f7c8a]];
        self.rgVersion.numberOfLines = 2;
        // At the bottom of the screen, or under Log out when that's lower.
        CGFloat vy = MAX(h - 14 - 32, y + 14);
        self.rgVersion.frame = CGRectMake(16, vy, kWidth - 32, 32);
        content.contentSize = CGSizeMake(kWidth, vy + 32 + 14);
        [self showMe:[RGAccounts currentMe] ?: [RGSettingsViewController lastSettings] server:nil];
    }
    return self;
}

- (UIButton *)item:(NSString *)title y:(CGFloat)y {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, y, kWidth, 48);
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 14, 0, -14);   // (after the icon)
    b.adjustsImageWhenHighlighted = NO;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    b.titleLabel.shadowOffset = CGSizeMake(0, -1);
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleShadowColor:[UIColor colorWithWhite:0 alpha:0.4] forState:UIControlStateNormal];
    [b setBackgroundImage:[self fill:[UIColor colorWithWhite:1 alpha:0.08]] forState:UIControlStateHighlighted];
    [self.rgContent addSubview:b];
    return b;
}

// Closes, and the screen slides in on the chat list's navigation.
- (void)push:(UIViewController *)vc {
    UINavigationController *nav = self.rgNav;
    [self close];
    [nav pushViewController:vc animated:YES];
}

// The other accounts' unread chats (notifications on), as last heard.
- (void)showUnread {
    for (NSUInteger i = 0; i < self.rgUnreadPills.count && i < self.rgAccounts.count; i++) {
        UIButton *pill = self.rgUnreadPills[i];
        NSInteger n = [RGAccounts unreadOf:self.rgAccounts[i]];
        pill.hidden = n <= 0;
        if (n <= 0) continue;
        [pill setTitle:n > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)n] forState:UIControlStateNormal];
        CGSize s = [pill sizeThatFits:CGSizeMake(80, 20)];
        CGFloat w = MAX(20, ceilf(s.width));
        CGRect f = pill.frame;
        pill.frame = CGRectMake(kWidth - 16 - w, f.origin.y, w, 20);
    }
}

- (void)switchAccount:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)self.rgAccounts.count) return;
    NSString *key = self.rgAccounts[b.tag];
    [self removeFromSuperview];
    [(RGAppDelegate *)[UIApplication sharedApplication].delegate switchToAccount:key];
}

- (void)addAccount {
    [self removeFromSuperview];
    [(RGAppDelegate *)[UIApplication sharedApplication].delegate addAccount];
}

- (void)openSettings { [self push:[[RGSettingsViewController alloc] init]]; }
- (void)openStorage { [self push:[[RGStorageViewController alloc] init]]; }
- (void)openFolders { [self push:[[RGFoldersViewController alloc] init]]; }
- (void)openArchive { [self push:[[RGChatListViewController alloc] initArchive:YES]]; }
- (void)newGroup { [self push:[[RGCreateViewController alloc] initChannel:NO]]; }
- (void)newChannel { [self push:[[RGCreateViewController alloc] initChannel:YES]]; }

- (UIImage *)fill:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 1), NO, 0);
    [color setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// #34404e at the top to #222a34 at the bottom, 1 pt wide.
- (UIImage *)gradientHeight:(CGFloat)h {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, h), YES, 0);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat colors[8] = { 0x34 / 255.0, 0x40 / 255.0, 0x4e / 255.0, 1, 0x22 / 255.0, 0x2a / 255.0, 0x34 / 255.0, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, colors, NULL, 2);
    CGContextDrawLinearGradient(UIGraphicsGetCurrentContext(), g, CGPointZero, CGPointMake(0, h), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)showMe:(NSDictionary *)me server:(NSString *)server {
    NSString *name = [me[@"name"] isKindOfClass:[NSString class]] ? me[@"name"] : @"";
    self.rgName.text = name;
    NSMutableArray *lines = [NSMutableArray array];
    if ([me[@"username"] isKindOfClass:[NSString class]] && [me[@"username"] length]) [lines addObject:[@"@" stringByAppendingString:me[@"username"]]];
    if ([me[@"phone"] isKindOfClass:[NSString class]] && [me[@"phone"] length]) [lines addObject:[@"+" stringByAppendingString:me[@"phone"]]];
    self.rgSub.text = [lines componentsJoinedByString:@"\n"];
    CGRect f = self.rgSub.frame;
    f.size.height = lines.count > 1 ? 34 : 17;
    // One line under the name: the three lines centered on the picture.
    self.rgName.frame = CGRectMake(84, lines.count > 1 ? 36 : 45, kWidth - 84 - 12, 21);
    f.origin.y = CGRectGetMaxY(self.rgName.frame) + 1;
    self.rgSub.frame = f;
    NSInteger color = [me[@"color"] isKindOfClass:[NSNumber class]] ? [me[@"color"] integerValue] : 5;
    NSString *url = [me[@"photo"] isKindOfClass:[NSString class]] ? me[@"photo"] : nil;
    UIImage *pic = [RGImages cachedCircle:url side:56];
    if (pic) self.rgPhoto.image = pic;
    else if (!me) self.rgPhoto.image = RGBlankCircle(56, [RGFormat hex:0x3a4654]);   // (nothing yet: no "?")
    else if (![self.rgPhotoURL isEqualToString:url] || !self.rgPhoto.image)
        self.rgPhoto.image = [RGFormat avatarForTitle:name colorId:color chatId:[me[@"id"] longLongValue] saved:NO side:56];
    if (url.length && !pic && ![self.rgPhotoURL isEqualToString:url]) {
        __weak RGSidebar *weakSelf = self;
        [RGImages circle:url side:56 done:^(UIImage *image) {
            if (image && [weakSelf.rgPhotoURL isEqualToString:url]) weakSelf.rgPhoto.image = image;
        }];
    }
    self.rgPhotoURL = url;
    NSString *app = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
    // One number since 1.1.17: the app and the server share it.
    self.rgVersion.text = [NSString stringWithFormat:@"Retrogram %@", app];
}

- (void)open {
    self.rgBackdrop.alpha = 0;
    self.rgPanel.transform = CGAffineTransformMakeTranslation(-kWidth - 10, 0);
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.rgBackdrop.alpha = 1;
        self.rgPanel.transform = CGAffineTransformIdentity;
    } completion:nil];
    __weak RGSidebar *weakSelf = self;
    [RGAccounts refreshUnread:^{ [weakSelf showUnread]; }];   // (1.10.1)
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"me"] isKindOfClass:[NSDictionary class]]) return;
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate noteState:json];
        [weakSelf showMe:json[@"me"] server:nil];
    }];
}

- (void)close {
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        self.rgBackdrop.alpha = 0;
        self.rgPanel.transform = CGAffineTransformMakeTranslation(-kWidth - 10, 0);
    } completion:^(BOOL done) {
        [self removeFromSuperview];
    }];
}

- (void)askLogOut {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Log out? Your session will be deleted from this server.")
        delegate:self cancelButtonTitle:RGL(@"Cancel") destructiveButtonTitle:RGL(@"Log Out") otherButtonTitles:nil];
    [sheet showInView:self.window];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index != sheet.destructiveButtonIndex) return;
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error && status != 403) {
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        [self removeFromSuperview];
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate loggedOut:json];   // (1.10.0: another account, if any)
    }];
}

@end
