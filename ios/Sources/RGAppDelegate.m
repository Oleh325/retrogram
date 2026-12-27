#import "RGLang.h"
#import "RGJSON.h"
#import "RGAppDelegate.h"
#import "RGFiles.h"
#import <MediaPlayer/MediaPlayer.h>
#import "RGGifViewer.h"
#import "RGPhotoViewer.h"
#import "RGStorageViewController.h"
#import "RGNowPlaying.h"
#import "RGChatViewController.h"
#import "RGAPI.h"
#import "RGLoginViewController.h"
#import "RGChatListViewController.h"
#import "RGCrash.h"
#import "RGOutbox.h"
#import "RGFormat.h"
#import "RGCache.h"
#import "RGTheme.h"
#import "RGPerf.h"
#import "RGSettingsViewController.h"
#import "RGImages.h"
#import "RGMedia.h"
#import "RGStickers.h"
#import "RGAccounts.h"
#import "RGLocation.h"

@interface RGAppDelegate () <UIAlertViewDelegate>
@end

// Showing the login screen only because the server couldn't be reached.
static BOOL keepOutbox;

// "Preparing emoji" (1.4.4): over everything the first time the chats show
// without the emoji pack on the phone, with the download's progress.
// Later hides it (the download goes on); it goes by itself when done.
@interface RGPrepareView : UIView
@property (nonatomic) UILabel *status;
@property (nonatomic) UIProgressView *bar;
@end

@implementation RGPrepareView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        BOOL dark = [RGTheme dark];
        self.backgroundColor = dark ? [RGFormat hex:0x1d2733] : [UIColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UIView *box = [[UIView alloc] initWithFrame:CGRectMake(20, 0, frame.size.width - 40, 210)];
        box.center = CGPointMake(frame.size.width / 2, frame.size.height / 2 - 20);
        box.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [self addSubview:box];
        CGFloat w = box.bounds.size.width;
        UIColor *text = dark ? [UIColor whiteColor] : [RGFormat hex:0x2c3e50];
        UIColor *soft = dark ? [RGFormat hex:0x9aa8b6] : [RGFormat hex:0x5d6d7e];

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, w, 28)];
        title.text = RGL(@"Preparing emoji");
        title.font = [UIFont boldSystemFontOfSize:20];
        title.textColor = text;
        title.shadowColor = dark ? [UIColor blackColor] : [UIColor whiteColor];
        title.shadowOffset = CGSizeMake(0, dark ? -1 : 1);
        title.backgroundColor = [UIColor clearColor];
        title.textAlignment = NSTextAlignmentCenter;
        [box addSubview:title];

        UILabel *about = [[UILabel alloc] initWithFrame:CGRectMake(0, 36, w, 54)];
        about.text = RGL(@"Downloading pictures of the emoji iOS 6 doesn't have. This happens only once.");
        about.numberOfLines = 3;
        about.font = [UIFont systemFontOfSize:14];
        about.textColor = soft;
        about.backgroundColor = [UIColor clearColor];
        about.textAlignment = NSTextAlignmentCenter;
        [box addSubview:about];

        self.bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        self.bar.frame = CGRectMake(10, 104, w - 20, 9);
        [box addSubview:self.bar];

        self.status = [[UILabel alloc] initWithFrame:CGRectMake(0, 120, w, 20)];
        self.status.font = [UIFont systemFontOfSize:13];
        self.status.textColor = soft;
        self.status.backgroundColor = [UIColor clearColor];
        self.status.textAlignment = NSTextAlignmentCenter;
        [box addSubview:self.status];

        UIButton *later = [UIButton buttonWithType:UIButtonTypeRoundedRect];
        later.frame = CGRectMake((w - 120) / 2, 160, 120, 40);
        [later setTitle:RGL(@"Later") forState:UIControlStateNormal];
        [later addTarget:self action:@selector(later) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:later];

        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:RGEmojiPackChanged object:nil];
        [self update];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)update {
    NSDictionary *st = [RGImages emojiPackState];
    NSString *state = st[@"state"] ?: @"checking";
    double got = [st[@"got"] doubleValue], total = [st[@"total"] doubleValue];
    if ([state isEqualToString:@"downloading"]) {
        self.bar.progress = total > 0 ? (float)MIN(got / total, 1) : 0;
        self.status.text = total > 0
            ? [NSString stringWithFormat:@"%.1f of %.1f MB", got / 1048576, total / 1048576]
            : [NSString stringWithFormat:@"%.1f MB", got / 1048576];
    } else if ([state isEqualToString:@"unpacking"]) {
        self.bar.progress = 1;
        self.status.text = RGL(@"Unpacking...");
    } else if ([state isEqualToString:@"done"]) {
        self.bar.progress = 1;
        self.status.text = RGL(@"Done");
        [self performSelector:@selector(later) withObject:nil afterDelay:0.4];
    } else {
        self.bar.progress = 0;
        self.status.text = [state isEqualToString:@"making"] ? RGL(@"The server is making them (a minute or two)...")
            : [state isEqualToString:@"offline"] ? RGL(@"Can't reach the server. Trying again...")
            : [state isEqualToString:@"failed"] ? RGL(@"That didn't work. Trying again...")
            : RGL(@"Asking the server...");
    }
}

- (void)later {
    if (!self.superview || self.alpha < 1) return;
    [UIView animateWithDuration:0.3 animations:^{ self.alpha = 0; } completion:^(BOOL finished) { [self removeFromSuperview]; }];
}

@end

@implementation RGAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [RGCrash install];
    [RGPerf start];   // (1.22.2: the performance log, when on)
    [RGMedia quietSession];   // (1.6.3: GIFs don't stop the phone's music)
    [RGOutbox shared];   // (1.3.0: what's waiting to be sent goes on)
    [[RGLiveLocation shared] resume];   // (1.15.0: live locations go on)
    // 1.14.0: the cache limits, now and whenever the app comes back.
    [RGStorageViewController applyLimits];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
        usingBlock:^(NSNotification *note) { [RGStorageViewController applyLimits]; }];
    [self applyAppearance];
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.backgroundColor = [UIColor whiteColor];
    // Logged in before (a kept chat list): the chats at once, also offline;
    // the server is asked in the background, and only a real "not logged
    // in" answer goes to the login screen.
    if ([RGCache chatList]) {
        [self showChats];
        [self checkStateQuietly];
    } else {
        [self showStart];
    }
    [self.window makeKeyAndVisible];
    // (1.4.4: the emoji pack on the first launch, before login too; kept.)
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(emojiPackChanged) name:RGEmojiPackChanged object:nil];
    [RGImages updateEmojiPack];
    if ([RGCrash lastReport]) {
        [[[UIAlertView alloc] initWithTitle:RGL(@"Retrogram closed unexpectedly")
            message:RGL(@"Send the crash report to the server? It says where the app stopped, not what was on screen.")
            delegate:self cancelButtonTitle:RGL(@"Don't Send") otherButtonTitles:RGL(@"Send"), nil] show];
    }
    return YES;
}

// The website's glossy header on every navigation bar (0.2.0), blue or
// dark (0.6.2); only bars made after this get it.
- (void)applyAppearance {
    UINavigationBar *bar = [UINavigationBar appearance];
    [bar setBackgroundImage:[RGFormat navBarImage] forBarMetrics:UIBarMetricsDefault];
    [bar setTitleTextAttributes:@{ UITextAttributeTextColor: [UIColor whiteColor],
        UITextAttributeTextShadowColor: [UIColor colorWithWhite:0 alpha:0.4],
        UITextAttributeTextShadowOffset: [NSValue valueWithUIOffset:UIOffsetMake(0, -1)] }];
    [[UIBarButtonItem appearance] setTintColor:[RGTheme dark] ? [RGFormat hex:0x2b3846] : [RGFormat hex:0x3a6aa3]];   // (hex: follows the app color)
    [[UISearchBar appearance] setTintColor:[RGTheme dark] ? [RGFormat hex:0x2a333d] : nil];
}

// After a theme change (0.6.2): the screens are made again in its colors,
// like the website reloading the page, back on Settings.
- (void)restyle {
    [self restyleShowing:nil];
}

- (void)restyleShowing:(UIViewController *)screen {
    [self applyAppearance];
    [RGChatViewController clearMemory];   // (rows hold their text in the old colors)
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[RGChatListViewController alloc] init]];
    [nav pushViewController:[[RGSettingsViewController alloc] init] animated:NO];
    if (screen) [nav pushViewController:screen animated:NO];
    self.window.rootViewController = nav;
    [RGNowPlaying attach:nav];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)index {
    NSString *report = [RGCrash lastReport];
    [RGCrash forgetReport];
    if (index == alertView.cancelButtonIndex || !report) return;
    [[RGAPI shared] post:@"/api/v1/crash" fields:@{ @"report": report } done:^(NSInteger status, id json, NSString *error) {}];
}

// While asking the server where we are: a plain screen with a spinner.
- (void)showStart {
    UIViewController *wait = [[UIViewController alloc] init];
    wait.view.backgroundColor = [UIColor colorWithRed:0.86 green:0.88 blue:0.91 alpha:1];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    spin.center = wait.view.center;
    spin.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [spin startAnimating];
    [wait.view addSubview:spin];
    self.window.rootViewController = wait;
    [self checkState];
}

- (void)checkState {
    // (1.4.4: no server yet, so nothing to ask: the login screen asks for one.)
    if (![[[RGAPI shared] server] length]) {
        [self showLogin:@{ @"state": @"phone" }];
        return;
    }
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"state"] isEqualToString:@"ready"]) {
            [self showChats];
            [self noteState:json];
        } else if ([self isLoginState:json]) {
            [self showLogin:json];
        } else if ([RGAccounts currentMe] || [json isKindOfClass:[NSDictionary class]]) {
            // (1.14.1) Logged in before, and the server can't be reached
            // (or its Telegram is still starting, "wait"): the chats, as
            // kept, with "Waiting for network..."; asked again in the
            // background. Before, this went to the login screen, which
            // cleared everything kept: the app looked logged out offline.
            [self showChats];
            [self retryStateLater];
        } else {
            // No answer: the login screen, where the server can be changed.
            // (Messages waiting to be sent stay: nobody logged out.)
            keepOutbox = YES;
            [self showLogin:@{ @"state": @"phone" }];
            keepOutbox = NO;
            [[[UIAlertView alloc] initWithTitle:RGL(@"Can't reach the server")
                message:[NSString stringWithFormat:@"%@\n%@", [[RGAPI shared] server], error ?: @""]
                delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        }
    }];
}

- (void)checkStateQuietly {
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        // (1.14.1: only a login step means logged out. "wait" (the
        // server's Telegram still starting) or no answer keeps what's
        // shown and asks again.)
        if ([self isLoginState:json]) [self showLogin:json];
        else if ([json isKindOfClass:[NSDictionary class]] && [json[@"state"] isEqual:@"ready"]) [self noteState:json];
        else [self retryStateLater];
    }];
}

// (1.14.1) The server says we're at a login step: really logged out.
- (BOOL)isLoginState:(id)json {
    if (![json isKindOfClass:[NSDictionary class]] || ![json[@"state"] isKindOfClass:[NSString class]]) return NO;
    return [@[@"phone", @"code", @"password", @"qr"] containsObject:json[@"state"]];
}

// Asked again in a while (no answer, or "wait"), once at a time.
- (void)retryStateLater {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkStateQuietly) object:nil];
    [self performSelector:@selector(checkStateQuietly) withObject:nil afterDelay:5];
}

// (1.14.1) A screen got a 401: logged out only if the server says so
// (a login step); else nothing changes, the screens keep trying.
- (void)sessionLost {
    static BOOL asking;
    if (asking) return;
    asking = YES;
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        asking = NO;
        if ([self isLoginState:json]) [self showLogin:json];
    }];
}

#pragma mark - accounts (1.10.0)

// Another account is live (RGAccounts has swapped the cookies): nothing
// of the one before stays in memory, and its screens are made again.
- (void)accountSwitched {
    [[RGMedia shared] accountChanged];
    [RGImages accountChanged];
    [RGChatViewController accountChanged];
    [RGCache accountChanged];
    [RGStickerPanel accountChanged];
    [RGSettingsViewController setLastSettings:nil];
    [[RGOutbox shared] accountChanged];
    [[RGLiveLocation shared] resume];   // (1.15.0: that account's)
    if ([RGCache chatList]) {
        [self showChats];
        [self checkStateQuietly];
    } else {
        [self showStart];
    }
}

- (void)addAccount {
    if (![RGAccounts canAdd]) return;
    [RGAccounts startAdding];
    [self accountSwitched];
}

- (void)switchToAccount:(NSString *)key {
    if ([key isEqualToString:[RGAccounts current]]) return;
    [RGAccounts switchTo:key];
    [self accountSwitched];
}

- (void)cancelAdding {
    if ([RGAccounts dropCurrent]) [self accountSwitched];
}

- (void)loggedOut:(NSDictionary *)state {
    [RGSettingsViewController setLastSettings:nil];
    if ([RGAccounts dropCurrent]) [self accountSwitched];
    else [self showLogin:RGDict(state)];
}

- (void)noteState:(NSDictionary *)state {
    [self noteState:state tries:3];
}

- (void)noteState:(NSDictionary *)state tries:(int)tries {
    if (![state isKindOfClass:[NSDictionary class]] || ![state[@"state"] isEqual:@"ready"]) return;
    NSDictionary *me = RGDict(state[@"me"]);
    if (!me) {
        // (Just logged in: Telegram may not have said who we are yet.)
        if (tries > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
                [self noteState:json tries:tries - 1];
            }];
        });
        return;
    }
    NSString *same = [RGAccounts otherWithUser:[me[@"id"] longLongValue]];
    if (!same) { [RGAccounts noteState:state]; return; }
    // Logged in again to an account that's already here: this session
    // goes (logged out on the server), and that account shows.
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        [RGAccounts dropCurrent];
        [RGAccounts switchTo:same];
        [self accountSwitched];
        [[[UIAlertView alloc] initWithTitle:nil message:RGL(@"This account is already logged in.") delegate:nil
            cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
    }];
}

- (void)showChats {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[RGChatListViewController alloc] init]];
    self.window.rootViewController = nav;
    [RGNowPlaying attach:nav];   // (1.8.0)
    // (A server just chosen at login may have a pack of its own.)
    [RGImages updateEmojiPack];
    [RGTheme updateDefaultReactions];   // (1.22.1)
    [self showPreparing];
    // (1.21.0: a file handed over by another app before the chats showed)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [RGFiles chatsShown:nav]; });
}

// 1.21.0: Open in Retrogram (Mail, Safari...): the file goes to a chat
// picked next (Documents/Inbox holds it until it's moved to the outbox).
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url sourceApplication:(NSString *)source annotation:(id)annotation {
    return [RGFiles openURL:url];
}

// While the chats show: when there's no emoji pack yet, or one is being
// downloaded (a new version: rare, the server's fingerprint of its
// contents). Once per launch: Later is final.
static BOOL chatsShown, preparingShown;
- (void)showPreparing {
    chatsShown = YES;
    NSString *state = [RGImages emojiPackState][@"state"];
    BOOL downloading = [state isEqualToString:@"downloading"] || [state isEqualToString:@"unpacking"];
    if (preparingShown || ([RGImages hasEmojiPack] && !downloading)) return;
    preparingShown = YES;
    [self.window addSubview:[[RGPrepareView alloc] initWithFrame:self.window.bounds]];
}

- (void)emojiPackChanged {
    if (chatsShown) [self showPreparing];
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    [RGImages updateEmojiPack];
    [RGTheme updateDefaultReactions];
}

- (unsigned long long)clearKept {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long before = 0;
    // (1.10.0: the live account's media, chats and sticker lists; pictures are shared)
    for (NSString *root in @[[caches stringByAppendingPathComponent:@"images2"], [RGAccounts folder:@"media" caches:YES],
                             [RGAccounts folder:@"data" caches:YES], [RGAccounts folder:@"stickers" caches:YES]]) {
        NSDirectoryEnumerator *e = [fm enumeratorAtPath:root];
        while ([e nextObject]) before += [[e fileAttributes] fileSize];
    }
    [RGChatViewController clearCache];
    [RGImages clearAll];
    [[RGMedia shared] clearFiles];
    [RGStickerPanel forget];
    return before;
}

- (void)showLogin:(NSDictionary *)state {
    [RGChatViewController clearCache];   // (another account may log in)
    if (!keepOutbox) [[RGOutbox shared] clear];   // (they were the old session's)
    [RGSettingsViewController setLastSettings:nil];
    if (!state) {
        [self showStart];
        return;
    }
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[RGLoginViewController alloc] initWithState:state]];
}

// (1.16.0) The lock screen's and the headphones' buttons end up here
// (the end of the responder chain): what plays takes them.
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    [[RGMedia shared] remoteEvent:event];
}

// (1.16.2) Only the photo / GIF viewers and the video player turn
// sideways; every other screen stays upright (Info.plist allows
// landscape, this narrows it down for the rest).
- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    if ([top isKindOfClass:[RGPhotoViewer class]] || [top isKindOfClass:[RGGifViewer class]] || [top isKindOfClass:[MPMoviePlayerViewController class]])
        return UIInterfaceOrientationMaskAllButUpsideDown;
    return UIInterfaceOrientationMaskPortrait;
}

@end
