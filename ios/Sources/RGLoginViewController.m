#import "RGLoginViewController.h"
#import "RGAccounts.h"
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
@property (nonatomic, strong) UIImageView *rgQrView;   // 1.7.2: the QR code
@property (nonatomic, strong) NSArray *rgQrRows;
@property (nonatomic, assign) BOOL rgPolling;
@property (nonatomic, assign) NSTimeInterval rgResendAt;   // 1.13.2: when the code may be sent again
@property (nonatomic, strong) NSTimer *rgResendTimer;
@end

@implementation RGLoginViewController

- (id)initWithState:(NSDictionary *)state {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.rgState = state;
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
- (BOOL)isQr { return [[self step] isEqualToString:@"qr"]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);   // (1.1.18: it was light in the dark theme)
    [self setUpForState];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // (1.7.2: not the phone number: the keyboard covered "Log in with QR
    // Code". The code and the password still get it.)
    if ([self isQr]) {
        // (1.7.2) The phone pad stayed on screen with nothing holding it
        // (iOS 6 orphans a keyboard whose screen goes while it closes): a
        // hidden field takes it and gives it back, which closes it.
        [self.view.window endEditing:YES];
        UITextField *poke = [[UITextField alloc] initWithFrame:CGRectMake(-100, -100, 10, 10)];
        [self.view addSubview:poke];
        [poke becomeFirstResponder];
        [poke resignFirstResponder];
        [poke removeFromSuperview];
    }
    else if (![self isPhone]) [self.rgField becomeFirstResponder];
    if ([self isQr] && !self.rgPolling) { self.rgPolling = YES; [self pollQr]; }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if ([self isQr]) [self.view.window endEditing:YES];
}

- (void)setRgState:(NSDictionary *)state {
    _rgState = state;
    self.rgResendAt = [NSDate timeIntervalSinceReferenceDate] + [state[@"resendIn"] doubleValue];
    [self.rgResendTimer invalidate];
    self.rgResendTimer = nil;
    if ([state[@"resendIn"] doubleValue] > 0 && [state[@"canResend"] boolValue]) {
        self.rgResendTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(resendTick) userInfo:nil repeats:YES];
    }
}

- (NSInteger)resendLeft {
    return MAX(0, (NSInteger)ceil(self.rgResendAt - [NSDate timeIntervalSinceReferenceDate]));
}

- (void)resendTick {
    if (![self isCode] || !self.isViewLoaded || [self.tableView numberOfSections] < 2) return;
    if (![self resendLeft]) { [self.rgResendTimer invalidate]; self.rgResendTimer = nil; }
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:1]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.rgPolling = NO;
    [self.rgResendTimer invalidate];
    self.rgResendTimer = nil;
}

- (void)setUpForState {
    if ([self isQr]) {
        // (1.7.2) The code to scan, renewed by Telegram as it expires (the
        // state is asked every 2 s while it shows); no field, no Next.
        self.title = @"QR Code";
        self.navigationItem.rightBarButtonItem = nil;
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
            initWithTitle:@"Start Over" style:UIBarButtonItemStyleBordered target:self action:@selector(startOver)];
        self.rgField = nil;
        self.rgServerField = nil;
        self.rgQrView = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 240, 240)];
        [self showQr];
        [self.tableView reloadData];
        return;
    }
    self.title = [self isPhone] ? @"Your Phone" : [self isCode] ? @"Your Code" : @"Password";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Next"
        style:UIBarButtonItemStyleDone target:self action:@selector(next)];
    self.navigationItem.leftBarButtonItem = [self isPhone] ? nil : [[UIBarButtonItem alloc]
        initWithTitle:@"Start Over" style:UIBarButtonItemStyleBordered target:self action:@selector(startOver)];
    // (1.10.0) Adding an account (or this one's session ended) while
    // there's another: back to it.
    if ([self isPhone] && [RGAccounts canGoBack])
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Cancel"
            style:UIBarButtonItemStyleBordered target:self action:@selector(cancelAdding)];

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
        // (1.10.0: every account on the phone uses the same server; it's
        // changed in Settings, which logs them all out.)
        if ([RGAccounts canGoBack]) { s.enabled = NO; s.alpha = 0.5; }
        self.rgServerField = s;
    } else {
        self.rgServerField = nil;
    }
    [self.tableView reloadData];
}

#pragma mark - table

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
    if ([self isQr]) {   // (the code's own card, on the table's background)
        cell.backgroundView = [[UIView alloc] init];
        cell.backgroundColor = [UIColor clearColor];
    }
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
    if ([self isQr]) return 1;
    return [self isPhone] ? 3 : [self isCode] && [self.rgState[@"canResend"] boolValue] ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self isQr] ? 260 : 44;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self isQr]) return @"Log in with a QR code";
    if (section == 2) return nil;
    if (section == 1) return [self isPhone] ? @"Server" : nil;
    if ([self isPhone]) return @"Log in with your Telegram account";
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self isQr]) return @"1. Open Telegram on another phone or computer.\n2. Go to Settings > Devices > Link Desktop Device.\n3. Point it at this code to log in.";
    if (section == 2) return @"Already logged in to Telegram on another device? Scan a code with it instead.";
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
    if ([self isQr]) {
        UIImageView *qr = self.rgQrView;
        qr.frame = CGRectMake(roundf((cell.contentView.bounds.size.width - 240) / 2), 10, 240, 240);
        qr.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [cell.contentView addSubview:qr];
        return cell;
    }
    if ((indexPath.section == 1 && [self isCode]) || indexPath.section == 2) {
        // Resend the code another way.
        NSString *next = self.rgState[@"nextVia"];
        NSString *resend = [next isEqual:@"sms"] ? @"Send the code by SMS" : [next isEqual:@"call"] ? @"Call me with the code"
            : [next isEqual:@"telegram"] ? @"Send the code to Telegram" : @"Send the code another way";
        NSInteger left = indexPath.section == 1 ? [self resendLeft] : 0;
        if (left) resend = [NSString stringWithFormat:@"%@ in %ld:%02ld", resend, (long)(left / 60), (long)(left % 60)];
        cell.textLabel.text = indexPath.section == 2 ? @"Log in with QR Code" : resend;
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = left ? [UIColor grayColor] : [RGTheme dark] ? RGColor(0, 0x6fb0f0) : [UIColor colorWithRed:0.22 green:0.33 blue:0.53 alpha:1];
        cell.selectionStyle = left ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleBlue;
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
    if (indexPath.section == 1 && [self isCode] && ![self resendLeft]) [self send:@"/api/v1/login/resend" value:@""];
    if (indexPath.section == 2 && [self isPhone]) {
        // (The keyboard closes first: going on while it did left it on
        // screen, 1.7.2.)
        BOOL typing = self.rgField.isFirstResponder || self.rgServerField.isFirstResponder;
        [self.view.window endEditing:YES];
        if (![self takeServer]) return;
        if (!typing) { [self send:@"/api/v1/login/qr" value:@""]; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self send:@"/api/v1/login/qr" value:@""];
        });
    }
}

// (1.7.2) The code as black squares on white, a quiet zone of 4 around,
// each square a whole number of pixels (sharp for the camera).
- (void)showQr {
    NSArray *rows = [self.rgState[@"qr"] isKindOfClass:[NSArray class]] ? self.rgState[@"qr"] : nil;
    if (!rows.count || [rows isEqual:self.rgQrRows]) return;
    self.rgQrRows = rows;
    NSUInteger n = rows.count;
    CGFloat scale = [UIScreen mainScreen].scale, side = 240;
    CGFloat px = floorf(side * scale / (n + 8));
    CGFloat dot = px / scale, origin = roundf((side * scale - px * n) / 2) / scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    // A rounded light card (cameras want dark squares on light), with a
    // thin edge in the dark theme; the squares in a deep blue-gray.
    UIBezierPath *card = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5f, 0.5f, side - 1, side - 1) cornerRadius:20];
    [[UIColor colorWithRed:0.98f green:0.98f blue:0.99f alpha:1] setFill];
    [card fill];
    if ([RGTheme dark]) {
        [[UIColor colorWithWhite:1 alpha:0.15f] setStroke];
        [card stroke];
    }
    CGContextSetAllowsAntialiasing(c, NO);
    [[UIColor colorWithRed:0.11f green:0.16f blue:0.22f alpha:1] setFill];
    for (NSUInteger y = 0; y < n; y++) {
        NSString *row = [rows[y] isKindOfClass:[NSString class]] ? rows[y] : @"";
        for (NSUInteger x = 0; x < row.length && x < n; x++) {
            if ([row characterAtIndex:x] == '1') CGContextFillRect(c, CGRectMake(origin + x * dot, origin + y * dot, dot, dot));
        }
    }
    self.rgQrView.image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
}

// While the code shows: a new code, or the next step once it's scanned.
- (void)pollQr {
    __weak RGLoginViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RGLoginViewController *me = weakSelf;
        if (!me || !me.rgPolling || ![me isQr]) return;
        [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
            RGLoginViewController *me2 = weakSelf;
            if (!me2 || !me2.rgPolling) return;
            if ([json isKindOfClass:[NSDictionary class]] && [json[@"state"] isKindOfClass:[NSString class]]) {
                if ([json[@"state"] isEqualToString:@"qr"]) {
                    me2.rgState = json;
                    [me2 showQr];
                } else {
                    me2.rgPolling = NO;
                    [me2 showState:json];
                    return;
                }
            }
            [me2 pollQr];
        }];
    });
}

// The server field's address in use (the phone screen), or NO after
// asking for one.
- (BOOL)takeServer {
    if (!self.rgServerField) return YES;
    if (![[self.rgServerField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length]) {
        [[[UIAlertView alloc] initWithTitle:@"Server" message:@"Enter the address of a Retrogram server (yours, or one you were given)."
            delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        [self.rgServerField becomeFirstResponder];
        return NO;
    }
    NSString *before = [[RGAPI shared] server];
    [[RGAPI shared] setServer:self.rgServerField.text];
    [RGImages updateEmojiPack];
    if (![before isEqualToString:[[RGAPI shared] server]]) self.rgServerField.text = [[RGAPI shared] server];
    return YES;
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
    if (![self takeServer]) return;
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
        self.navigationItem.rightBarButtonItem = [self isQr] ? nil : [[UIBarButtonItem alloc] initWithTitle:@"Next"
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
            RGAppDelegate *app = (RGAppDelegate *)[UIApplication sharedApplication].delegate;
            [app showChats];
            [app noteState:state];   // (1.10.0: the account's profile; the same account twice goes)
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
        [self.view.window endEditing:YES];
        [self.navigationController setViewControllers:@[next] animated:YES];
    } @catch (NSException *e) {
        [[[UIAlertView alloc] initWithTitle:@"Something went wrong" message:[NSString stringWithFormat:@"%@: %@", e.name, e.reason]
            delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
    }
}

- (void)cancelAdding {
    if (self.rgBusy) return;
    [self.view.window endEditing:YES];
    [(RGAppDelegate *)[UIApplication sharedApplication].delegate cancelAdding];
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
