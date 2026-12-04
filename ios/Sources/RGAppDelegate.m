#import "RGAppDelegate.h"
#import "RGAPI.h"
#import "RGLoginViewController.h"
#import "RGChatListViewController.h"

@implementation RGAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.backgroundColor = [UIColor whiteColor];
    [self showStart];
    [self.window makeKeyAndVisible];
    return YES;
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
            [self showLogin:@{ @"state": @"phone" }];
            [[[UIAlertView alloc] initWithTitle:@"Can't reach the server"
                message:[NSString stringWithFormat:@"%@\n%@", [[RGAPI shared] server], error ?: @""]
                delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        }
    }];
}

- (void)showChats {
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[RGChatListViewController alloc] init]];
}

- (void)showLogin:(NSDictionary *)state {
    if (!state) {
        [self showStart];
        return;
    }
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[RGLoginViewController alloc] initWithState:state]];
}

@end
