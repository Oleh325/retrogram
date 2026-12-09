#import "RGAppDelegate.h"
#import "RGChatViewController.h"
#import "RGAPI.h"
#import "RGLoginViewController.h"
#import "RGChatListViewController.h"
#import "RGCrash.h"
#import "RGOutbox.h"
#import "RGFormat.h"
#import "RGCache.h"
#import "RGTheme.h"
#import "RGSettingsViewController.h"
#import "RGImages.h"
#import "RGMedia.h"
#import "RGStickers.h"

@interface RGAppDelegate () <UIAlertViewDelegate>
@end

// Showing the login screen only because the server couldn't be reached.
static BOOL keepOutbox;

@implementation RGAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [RGCrash install];
    [RGOutbox shared];   // (1.3.0: what's waiting to be sent goes on)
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
    if ([RGCrash lastReport]) {
        [[[UIAlertView alloc] initWithTitle:@"Retrogram closed unexpectedly"
            message:@"Send the crash report to the server? It says where the app stopped, not what was on screen."
            delegate:self cancelButtonTitle:@"Don't Send" otherButtonTitles:@"Send", nil] show];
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
    [[UIBarButtonItem appearance] setTintColor:[RGTheme dark] ? [RGFormat hex:0x2b3846] : [RGFormat hex:0x3a6aa3]];
    [[UISearchBar appearance] setTintColor:[RGTheme dark] ? [RGFormat hex:0x2a333d] : nil];
}

// After a theme change (0.6.2): the screens are made again in its colors,
// like the website reloading the page, back on Settings.
- (void)restyle {
    [self applyAppearance];
    [RGChatViewController clearMemory];   // (rows hold their text in the old colors)
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[RGChatListViewController alloc] init]];
    [nav pushViewController:[[RGSettingsViewController alloc] init] animated:NO];
    self.window.rootViewController = nav;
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
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"state"] isEqualToString:@"ready"]) {
            [self showChats];
        } else if ([json isKindOfClass:[NSDictionary class]] && json[@"state"]) {
            [self showLogin:json];
        } else {
            // No answer: the login screen, where the server can be changed.
            // (Messages waiting to be sent stay: nobody logged out.)
            keepOutbox = YES;
            [self showLogin:@{ @"state": @"phone" }];
            keepOutbox = NO;
            [[[UIAlertView alloc] initWithTitle:@"Can't reach the server"
                message:[NSString stringWithFormat:@"%@\n%@", [[RGAPI shared] server], error ?: @""]
                delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        }
    }];
}

- (void)checkStateQuietly {
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        if ([json isKindOfClass:[NSDictionary class]] && json[@"state"] && ![json[@"state"] isEqualToString:@"ready"])
            [self showLogin:json];
    }];
}

- (void)showChats {
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[RGChatListViewController alloc] init]];
}

- (unsigned long long)clearKept {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long before = 0;
    for (NSString *dir in @[@"images2", @"media", @"data", @"stickers"]) {
        NSString *root = [caches stringByAppendingPathComponent:dir];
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

@end
