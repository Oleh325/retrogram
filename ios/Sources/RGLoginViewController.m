#import "RGLoginViewController.h"
#import "RGAPI.h"
#import "RGImages.h"
#import "RGAppDelegate.h"
#import "RGTheme.h"

@interface RGLoginViewController ()
// (rg names: UIKit's view controllers have private methods with plain
// names like "state", which a property of ours could override.)
@property (nonatomic, strong) NSDictionary *rgState;
@property (nonatomic, strong) UITextField *rgField;
@property (nonatomic, strong) UITextField *rgServerField;
@property (nonatomic, assign) BOOL rgBusy;
@end

@implementation RGLoginViewController

- (id)initWithState:(NSDictionary *)state {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgState = state;
    }
    return self;
}

- (void)dealloc {
    self.rgField.delegate = nil;
    self.rgServerField.delegate = nil;
}

- (NSString *)step {
    NSString *s = self.rgState[@"state"];
    return [s isKindOfClass:[NSString class]] ? s : @"phone";
}

- (BOOL)isPhone { return [[self step] isEqualToString:@"phone"]; }
- (BOOL)isCode { return [[self step] isEqualToString:@"code"]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);   // (1.1.18: it was light in the dark theme)
    [self setUpForState];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.rgField becomeFirstResponder];
}

- (void)setUpForState {
    self.title = [self isPhone] ? @"Your Phone" : [self isCode] ? @"Your Code" : @"Password";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Next"
        style:UIBarButtonItemStyleDone target:self action:@selector(next)];
    self.navigationItem.leftBarButtonItem = [self isPhone] ? nil : [[UIBarButtonItem alloc]
        initWithTitle:@"Start Over" style:UIBarButtonItemStyleBordered target:self action:@selector(startOver)];

    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 280, 24)];
    f.font = [UIFont systemFontOfSize:17];
    f.delegate = self;
    f.returnKeyType = UIReturnKeyGo;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    if ([self isPhone]) {
        f.placeholder = @"+1 234 567 8900";
        f.keyboardType = UIKeyboardTypePhonePad;
    } else if ([self isCode]) {
        f.placeholder = @"Code";
        f.keyboardType = UIKeyboardTypeNumberPad;
    } else {
        f.placeholder = @"Password";
        f.secureTextEntry = YES;
    }
    RGStyleField(f);
    self.rgField = f;

    if ([self isPhone]) {
        UITextField *s = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 280, 24)];
        s.font = [UIFont systemFontOfSize:15];
        s.text = [[RGAPI shared] server];
        s.placeholder = @"https://your-server.example";
        s.keyboardType = UIKeyboardTypeURL;
        s.autocorrectionType = UITextAutocorrectionTypeNo;
        s.autocapitalizationType = UITextAutocapitalizationTypeNone;
        s.clearButtonMode = UITextFieldViewModeWhileEditing;
        s.delegate = self;
        RGStyleField(s);
        self.rgServerField = s;
    } else {
        self.rgServerField = nil;
    }
    [self.tableView reloadData];
}

#pragma mark - table

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForHeaderInSection:section], YES);
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self isPhone] ? 2 : [self isCode] && [self.rgState[@"canResend"] boolValue] ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 1) return [self isPhone] ? @"Server" : nil;
    if ([self isPhone]) return @"Log in with your Telegram account";
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return [self isPhone] ? @"The Retrogram server that connects this app to Telegram." : nil;
    }
    if ([self isPhone]) return @"Your phone number, with the country code.";
    if ([self isCode]) {
        NSString *via = self.rgState[@"codeVia"];
        NSString *phone = self.rgState[@"phone"];
        NSString *to = [phone length] ? [NSString stringWithFormat:@" (+%@)", phone] : @"";
        if ([via isEqualToString:@"telegram"]) return @"We've sent the code to the Telegram app on your other device.";
        if ([via isEqualToString:@"sms"]) return [NSString stringWithFormat:@"We've sent the code by SMS%@.", to];
        if ([via isEqualToString:@"call"]) return [NSString stringWithFormat:@"You'll get a call with the code%@.", to];
        return @"Enter the code Telegram sent you.";
    }
    NSString *hint = self.rgState[@"hint"];
    NSString *about = @"Your account has two-step verification: enter your password.";
    return [hint length] ? [NSString stringWithFormat:@"%@\nHint: %@", about, hint] : about;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == 1 && [self isCode]) {
        // Resend the code another way.
        cell.textLabel.text = @"Send the code another way";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [RGTheme dark] ? RGColor(0, 0x6fb0f0) : [UIColor colorWithRed:0.22 green:0.33 blue:0.53 alpha:1];
        cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        return cell;
    }
    UITextField *f = indexPath.section == 1 ? self.rgServerField : self.rgField;
    f.frame = CGRectInset(cell.contentView.bounds, 10, 10);
    f.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    [cell.contentView addSubview:f];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1 && [self isCode]) [self send:@"/api/v1/login/resend" value:@""];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self next];
    return NO;
}

#pragma mark - steps

- (void)next {
    NSString *value = [self.rgField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!value.length) {
        [self.rgField becomeFirstResponder];
        return;
    }
    if (self.rgServerField && ![[self.rgServerField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length]) {
        [[[UIAlertView alloc] initWithTitle:@"Server" message:@"Enter the address of a Retrogram server (yours, or one you were given)."
            delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        [self.rgServerField becomeFirstResponder];
        return;
    }
    if (self.rgServerField) {
        NSString *before = [[RGAPI shared] server];
        [[RGAPI shared] setServer:self.rgServerField.text];
        [RGImages updateEmojiPack];
        if (![before isEqualToString:[[RGAPI shared] server]]) self.rgServerField.text = [[RGAPI shared] server];
    }
    NSString *path = [self isPhone] ? @"/api/v1/login/phone" : [self isCode] ? @"/api/v1/login/code" : @"/api/v1/login/password";
    [self send:path value:value];
}

- (void)setRgBusy:(BOOL)busy {
    _rgBusy = busy;
    if (busy) {
        UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        [spin startAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spin];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Next"
            style:UIBarButtonItemStyleDone target:self action:@selector(next)];
    }
    self.navigationItem.leftBarButtonItem.enabled = !busy;
}

- (void)send:(NSString *)path value:(NSString *)value {
    if (self.rgBusy) return;
    self.rgBusy = YES;
    [[RGAPI shared] post:path fields:@{ @"value": value } done:^(NSInteger status, id json, NSString *error) {
        self.rgBusy = NO;
        BOOL stuck = !error && [json isKindOfClass:[NSDictionary class]] &&
            [json[@"state"] isEqualToString:[self step]] && ![path hasSuffix:@"/resend"];
        if ([json isKindOfClass:[NSDictionary class]] && json[@"state"]) {
            [self showState:json];
        } else if (!error) {
            error = [NSString stringWithFormat:@"The server answered %ld without a login state.", (long)status];
        }
        if (stuck) {
            // Accepted, but Telegram hadn't moved on yet: ask again shortly.
            [self recheck:5];
        }
        if (error) {
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        }
    }];
}

- (void)recheck:(NSInteger)triesLeft {
    if (triesLeft <= 0) return;
    NSString *step = [self step];
    self.rgBusy = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
            self.rgBusy = NO;
            if (![json isKindOfClass:[NSDictionary class]] || !json[@"state"]) return;
            if ([json[@"state"] isEqualToString:step]) {
                if (triesLeft == 1) {
                    [[[UIAlertView alloc] initWithTitle:nil message:[NSString stringWithFormat:@"Telegram hasn't moved on from the %@ step. Try again.", step]
                        delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
                }
                [self recheck:triesLeft - 1];
            } else {
                [self showState:json];
            }
        }];
    });
}

- (void)showState:(NSDictionary *)state {
    @try {
        if ([state[@"state"] isEqualToString:@"ready"]) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate showChats];
            return;
        }
        if ([state[@"state"] isEqualToString:[self step]]) {
            self.rgState = state;
            [self.tableView reloadData];
            return;
        }
        // A new step is a new screen, slid in like a push.
        RGLoginViewController *next = [[RGLoginViewController alloc] initWithState:state];
        [self.rgField resignFirstResponder];
        [self.navigationController setViewControllers:@[next] animated:YES];
    } @catch (NSException *e) {
        [[[UIAlertView alloc] initWithTitle:@"Something went wrong" message:[NSString stringWithFormat:@"%@: %@", e.name, e.reason]
            delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
    }
}

- (void)startOver {
    if (self.rgBusy) return;
    self.rgBusy = YES;
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        self.rgBusy = NO;
        if ([json isKindOfClass:[NSDictionary class]] && json[@"state"]) [self showState:json];
        else if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
    }];
}

@end
