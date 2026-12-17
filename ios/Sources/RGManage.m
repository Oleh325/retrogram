#import "RGManage.h"
#import "RGLang.h"
#import "RGAPI.h"
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGInfoViewController.h"
#import "RGChatViewController.h"

// (1.18.0) The screens of Manage Group / Manage Channel. Each is a grouped
// table of sections { title, footer, rows }, rows { kind, text, value, act,
// key, on, red, member }, like the info screen's.

static NSString *str(id v) { return [v isKindOfClass:[NSString class]] ? v : @""; }
static NSDictionary *dict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : nil; }

static void tell(NSString *title, NSString *message) {
    [[[UIAlertView alloc] initWithTitle:title message:message ?: RGL(@"Try again.") delegate:nil
        cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

static NSString *chatPath(NSDictionary *chat, NSString *sub) {
    return [NSString stringWithFormat:@"/api/v1/chat/%lld/manage%@", [chat[@"id"] longLongValue], sub];
}

static NSString *jsonString(id object) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
}

// 1.18.0: a basic group became a supergroup (a new chat): back to the
// list, and the new chat opens.
static void movedTo(UIViewController *from, NSNumber *chatId, NSDictionary *old) {
    UINavigationController *nav = from.navigationController;
    [nav popToRootViewControllerAnimated:NO];
    NSMutableDictionary *chat = [old mutableCopy] ?: [NSMutableDictionary dictionary];
    chat[@"id"] = chatId;
    [nav pushViewController:[RGChatViewController screenFor:chat] animated:YES];
}

// "1 day", "Off"... for auto-delete and slow mode.
static NSString *durationText(long seconds) {
    if (seconds <= 0) return RGL(@"Off");
    if (seconds < 60) return [NSString stringWithFormat:RGL(@"%lds"), seconds];
    if (seconds < 3600) return [NSString stringWithFormat:RGL(@"%ldm"), seconds / 60];
    if (seconds < 86400) return [NSString stringWithFormat:RGL(@"%ldh"), seconds / 3600];
    if (seconds == 604800) return RGL(@"1 week");
    if (seconds == 2678400) return RGL(@"1 month");
    return RGPlural(seconds / 86400, @"%ld day", @"%ld days");
}

#pragma mark - the shared table

@interface RGManageTable : UITableViewController <UIActionSheetDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSArray *rgSections;
@property (nonatomic, assign) BOOL rgBusy;
@property (nonatomic, copy) void (^rgSheetDone)(NSString *title);   // the open sheet's choice
- (NSDictionary *)rowAt:(NSIndexPath *)p;
- (void)sheet:(NSString *)title buttons:(NSArray *)buttons red:(NSString *)red done:(void (^)(NSString *title))done;
- (UITableViewCell *)memberCell:(NSDictionary *)m detail:(NSString *)detail;
@end

@implementation RGManageTable

- (id)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
}

- (NSDictionary *)rowAt:(NSIndexPath *)p { return self.rgSections[p.section][@"rows"][p.row]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.rgSections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.rgSections[section][@"rows"] count]; }

- (NSString *)titleOf:(NSInteger)section key:(NSString *)key {
    if (section >= (NSInteger)self.rgSections.count) return nil;
    id t = self.rgSections[section][key];
    return [t isKindOfClass:[NSString class]] ? t : nil;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self titleOf:section key:@"title"], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self titleOf:section key:@"title"], YES);
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return RGGroupTitleView([self titleOf:section key:@"footer"], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self titleOf:section key:@"footer"], NO);
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *kind = [self rowAt:indexPath][@"kind"];
    if ([kind isEqual:@"member"]) return 52;
    if ([kind isEqual:@"photo"]) return 80;
    return 44;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = [self rowAt:indexPath];
    NSString *kind = r[@"kind"];
    if ([kind isEqual:@"member"]) return [self memberCell:r[@"member"] detail:r[@"value"]];
    if ([kind isEqual:@"switch"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = r[@"text"];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [r[@"on"] boolValue];
        sw.enabled = ![r[@"off"] boolValue];
        sw.tag = indexPath.section * 1000 + indexPath.row;
        [sw addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }
    if ([kind isEqual:@"button"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = r[@"text"];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [r[@"red"] boolValue] ? RGColor(0xd9383a, 0xff6b6b) : RGColor(0x385487, 0x6fb0f0);
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = r[@"text"];
    cell.textLabel.adjustsFontSizeToFitWidth = YES;
    cell.detailTextLabel.text = r[@"value"];
    if (r[@"act"]) cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    else cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (UITableViewCell *)memberCell:(NSDictionary *)m detail:(NSString *)detail {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
    NSString *name = str(m[@"name"]);
    cell.textLabel.text = name;
    cell.detailTextLabel.text = detail;
    cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
    NSString *url = str(m[@"photo"]);
    UIImage *pic = [RGImages cachedCircle:url side:36];
    cell.imageView.image = pic ?: [RGFormat avatarForTitle:name colorId:[m[@"color"] integerValue] chatId:[m[@"id"] longLongValue] saved:NO side:36];
    if (url.length && !pic) {
        __weak UITableViewCell *weakCell = cell;
        [RGImages circle:url side:36 done:^(UIImage *image) {
            UITableViewCell *c = weakCell;
            if (image && c && [c.textLabel.text isEqualToString:name]) c.imageView.image = image;
        }];
    }
    return cell;
}

- (void)switched:(UISwitch *)sw {
    NSIndexPath *p = [NSIndexPath indexPathForRow:sw.tag % 1000 inSection:sw.tag / 1000];
    [self row:[self rowAt:p] switchedTo:sw.on];
}
- (void)row:(NSDictionary *)row switchedTo:(BOOL)on {}

// An action sheet whose choice comes back by title.
- (void)sheet:(NSString *)title buttons:(NSArray *)buttons red:(NSString *)red done:(void (^)(NSString *))done {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSString *b in buttons) [sheet addButtonWithTitle:b];
    if (red) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:red];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    self.rgSheetDone = done;
    // (After a sheet that's closing: two at once confuse iOS 6.)
    dispatch_async(dispatch_get_main_queue(), ^{ [sheet showInView:self.view.window ?: self.view]; });
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    void (^done)(NSString *) = self.rgSheetDone;
    self.rgSheetDone = nil;
    if (index < 0 || index == sheet.cancelButtonIndex || !done) return;
    done([sheet buttonTitleAtIndex:index]);
}

@end

#pragma mark - text editing

// A name or description to type (Save in the bar).
@interface RGManageTextViewController : UIViewController <UITextViewDelegate>
- (id)initWithTitle:(NSString *)title text:(NSString *)text max:(NSUInteger)max save:(void (^)(NSString *text, void (^finished)(NSString *error)))save;
@end

@interface RGManageTextViewController ()
@property (nonatomic, copy) NSString *rgText;
@property (nonatomic, assign) NSUInteger rgMax;
@property (nonatomic, copy) void (^rgSave)(NSString *, void (^)(NSString *));
@property (nonatomic, strong) UITextView *rgBox;
@property (nonatomic, strong) UILabel *rgLeft;
@end

@implementation RGManageTextViewController

- (id)initWithTitle:(NSString *)title text:(NSString *)text max:(NSUInteger)max save:(void (^)(NSString *, void (^)(NSString *)))save {
    if ((self = [super init])) {
        self.title = title;
        _rgText = [text copy] ?: @"";
        _rgMax = max;
        _rgSave = [save copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UITableView *back = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
    RGStyleGroupedTable(back);
    self.view.backgroundColor = back.backgroundColor;
    if (back.backgroundView) {
        back.backgroundView.frame = self.view.bounds;
        back.backgroundView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:back.backgroundView];
    }
    UITextView *box = [[UITextView alloc] initWithFrame:CGRectMake(10, 12, self.view.bounds.size.width - 20, 120)];
    box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    box.font = [UIFont systemFontOfSize:17];
    box.text = self.rgText;
    box.delegate = self;
    box.backgroundColor = RGColor(0xffffff, 0x232c36);
    box.textColor = RGColor(0x000000, 0xe8eaed);
    box.layer.cornerRadius = 8;
    box.layer.borderWidth = 1;
    box.layer.borderColor = RGColor(0xc8ccd0, 0x2f3a45).CGColor;
    [self.view addSubview:box];
    self.rgBox = box;
    UILabel *left = [[UILabel alloc] initWithFrame:CGRectMake(10, 136, self.view.bounds.size.width - 20, 18)];
    left.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    left.textAlignment = NSTextAlignmentRight;
    left.font = [UIFont systemFontOfSize:13];
    left.backgroundColor = [UIColor clearColor];
    left.textColor = RGColor(0x6d7884, 0x8b96a2);
    [self.view addSubview:left];
    self.rgLeft = left;
    [self textViewDidChange:box];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Save") style:UIBarButtonItemStyleDone target:self action:@selector(save)];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.rgBox becomeFirstResponder];
}

- (void)textViewDidChange:(UITextView *)textView {
    long left = (long)self.rgMax - (long)textView.text.length;
    self.rgLeft.text = [NSString stringWithFormat:@"%ld", left];
    self.rgLeft.textColor = left < 0 ? RGColor(0xd9383a, 0xff6b6b) : RGColor(0x6d7884, 0x8b96a2);
}

- (void)save {
    self.navigationItem.rightBarButtonItem.enabled = NO;
    __weak RGManageTextViewController *weakSelf = self;
    self.rgSave([self.rgBox.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]], ^(NSString *error) {
        RGManageTextViewController *me = weakSelf;
        if (!me) return;
        me.navigationItem.rightBarButtonItem.enabled = YES;
        if (error) { tell(nil, error); return; }
        [me.navigationController popViewControllerAnimated:YES];
    });
}

@end

#pragma mark - an admin's rights

@interface RGAdminRightsViewController : RGManageTable
// done: the answer ({ chat } when a basic group became a supergroup).
- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage member:(NSDictionary *)member done:(void (^)(NSDictionary *answer))done;
@end

@interface RGAdminRightsViewController ()
@property (nonatomic, strong) NSDictionary *rgManage;
@property (nonatomic, strong) NSDictionary *rgMember;
@property (nonatomic, strong) NSMutableDictionary *rgRights;
@property (nonatomic, strong) UITextField *rgTitleField;
@property (nonatomic, copy) void (^rgDone)(NSDictionary *);
@property (nonatomic, assign) BOOL rgReadOnly;   // (1.18.0: looking only)
@end

@implementation RGAdminRightsViewController

- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage member:(NSDictionary *)member done:(void (^)(NSDictionary *))done {
    if ((self = [super init])) {
        self.rgChat = chat;
        _rgManage = manage;
        _rgMember = member;
        _rgDone = [done copy];
        _rgReadOnly = ![member[@"canEdit"] boolValue];
        self.title = RGL(@"Admin Rights");
        NSDictionary *had = dict(member[@"rights"]);
        if ([member[@"role"] isEqual:@"owner"] || ([manage[@"basic"] boolValue] && [member[@"role"] isEqual:@"admin"])) {
            // (An owner, and a basic group's admins, have every right.)
            _rgRights = [NSMutableDictionary dictionary];
            for (NSArray *k in [self rightRows]) _rgRights[k[0]] = @(![k[0] isEqual:@"is_anonymous"]);
        }
        else if (had) _rgRights = [had mutableCopy];
        else {
            // (Telegram's default for a new admin: everything but adding
            // admins and staying anonymous.)
            _rgRights = [NSMutableDictionary dictionary];
            for (NSArray *k in [self rightRows]) _rgRights[k[0]] = @(![k[0] isEqual:@"can_promote_members"] && ![k[0] isEqual:@"is_anonymous"]);
        }
    }
    return self;
}

- (BOOL)channel { return [self.rgManage[@"kind"] isEqual:@"channel"]; }

// [key, words] for this kind of chat.
- (NSArray *)rightRows {
    if ([self channel]) return @[
        @[@"can_change_info", RGL(@"Change Channel Info")], @[@"can_post_messages", RGL(@"Post Messages")],
        @[@"can_edit_messages", RGL(@"Edit Messages of Others")], @[@"can_delete_messages", RGL(@"Delete Messages of Others")],
        @[@"can_invite_users", RGL(@"Add Subscribers")], @[@"can_manage_video_chats", RGL(@"Manage Live Streams")],
        @[@"can_promote_members", RGL(@"Add New Admins")] ];
    NSMutableArray *a = [@[
        @[@"can_change_info", RGL(@"Change Group Info")], @[@"can_delete_messages", RGL(@"Delete Messages")],
        @[@"can_restrict_members", RGL(@"Ban Users")], @[@"can_invite_users", RGL(@"Add Members")],
        @[@"can_pin_messages", RGL(@"Pin Messages")] ] mutableCopy];
    if ([self.rgManage[@"forum"] boolValue]) [a addObject:@[@"can_manage_topics", RGL(@"Manage Topics")]];
    [a addObject:@[@"can_manage_tags", RGL(@"Edit Member Tags")]];
    [a addObject:@[@"can_manage_video_chats", RGL(@"Manage Video Chats")]];
    if (![self.rgManage[@"basic"] boolValue]) [a addObject:@[@"is_anonymous", RGL(@"Remain Anonymous")]];
    [a addObject:@[@"can_promote_members", RGL(@"Add New Admins")]];
    return a;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (!self.rgReadOnly)
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Save") style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    [self build];
}

- (void)build {
    NSMutableArray *sections = [NSMutableArray array];
    [sections addObject:@{ @"rows": @[@{ @"kind": @"member", @"member": self.rgMember, @"value": str(self.rgMember[@"status"]) }] }];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *k in [self rightRows])
        [rows addObject:@{ @"kind": @"switch", @"text": k[1], @"key": k[0], @"on": self.rgRights[k[0]] ?: @NO, @"off": @(self.rgReadOnly) }];
    [sections addObject:@{ @"title": RGL(@"What can this admin do?"), @"rows": rows }];
    // (Titles are member tags now: basic groups have them too; a channel
    // has none.)
    if (![self channel] && (!self.rgReadOnly || str(self.rgMember[@"title"]).length))
        [sections addObject:@{ @"title": RGL(@"Custom Title"), @"rows": @[@{ @"kind": @"title" }],
        @"footer": RGL(@"A title shown instead of \"admin\" next to their name, up to 16 characters.") }];
    if (!self.rgReadOnly && [self.rgMember[@"role"] isEqual:@"admin"]) [sections addObject:@{ @"rows": @[@{ @"kind": @"button", @"text": RGL(@"Dismiss Admin"), @"red": @YES, @"act": @"dismiss" }] }];
    self.rgSections = sections;
    [self.tableView reloadData];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = [self rowAt:indexPath];
    if (![r[@"kind"] isEqual:@"title"]) return [super tableView:tableView cellForRowAtIndexPath:indexPath];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!self.rgTitleField) {
        self.rgTitleField = [[UITextField alloc] init];
        self.rgTitleField.text = str(self.rgMember[@"title"]);
        self.rgTitleField.placeholder = RGL(@"admin");
        self.rgTitleField.font = [UIFont systemFontOfSize:17];
        self.rgTitleField.clearButtonMode = UITextFieldViewModeWhileEditing;
        self.rgTitleField.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        self.rgTitleField.enabled = !self.rgReadOnly;
        RGStyleField(self.rgTitleField);
    }
    self.rgTitleField.frame = CGRectInset(cell.contentView.bounds, 10, 0);
    self.rgTitleField.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [cell.contentView addSubview:self.rgTitleField];
    return cell;
}

- (void)row:(NSDictionary *)row switchedTo:(BOOL)on {
    self.rgRights[row[@"key"]] = @(on);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (![[self rowAt:indexPath][@"act"] isEqual:@"dismiss"]) return;
    [self sheet:nil buttons:@[] red:RGL(@"Dismiss Admin") done:^(NSString *title) { [self send:@"dismiss"]; }];
}

// A basic group gives its admins every right (Telegram ignores the
// switches there): fewer need a supergroup, which its owner can make.
- (void)save {
    BOOL limited = NO;
    for (NSArray *k in [self rightRows])
        if (![k[0] isEqual:@"is_anonymous"] && ![self.rgRights[k[0]] boolValue]) limited = YES;
    if ([self.rgManage[@"basic"] boolValue] && limited) {
        __weak RGAdminRightsViewController *weakSelf = self;
        [self sheet:RGL(@"Warning: this action is irreversible. It is not possible to downgrade a supergroup to a regular group.")
            buttons:@[] red:RGL(@"Convert to Supergroup") done:^(NSString *title) { [weakSelf send:@"admin" upgrade:YES]; }];
        return;
    }
    [self send:@"admin" upgrade:NO];
}

- (void)send:(NSString *)action { [self send:action upgrade:NO]; }

- (void)send:(NSString *)action upgrade:(BOOL)upgrade {
    if (self.rgBusy) return;
    self.rgBusy = YES;
    NSMutableDictionary *fields = [@{ @"user": self.rgMember[@"id"] ?: @0, @"action": action } mutableCopy];
    if ([action isEqual:@"admin"]) {
        fields[@"rights"] = jsonString(self.rgRights);
        fields[@"title"] = self.rgTitleField.text ?: @"";
        if (upgrade) fields[@"upgrade"] = @"1";
    }
    __weak RGAdminRightsViewController *weakSelf = self;
    [[RGAPI shared] post:chatPath(self.rgChat, @"/member") fields:fields done:^(NSInteger status, id json, NSString *error) {
        RGAdminRightsViewController *me = weakSelf;
        if (!me) return;
        me.rgBusy = NO;
        if (error || status >= 300) { tell(nil, error); return; }
        NSDictionary *answer = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        if ([answer[@"chat"] longLongValue]) { movedTo(me, answer[@"chat"], me.rgChat); return; }
        if (me.rgDone) me.rgDone(answer);
        [me.navigationController popViewControllerAnimated:YES];
    }];
}

@end

#pragma mark - members, admins, removed users

@interface RGManageMembersViewController : RGManageTable <UISearchBarDelegate>
// filter: admins, banned or recent. pick: a tap picks the person (Add
// Admin) instead of opening their options.
- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage filter:(NSString *)filter
             title:(NSString *)title pick:(void (^)(NSDictionary *member))pick changed:(void (^)(void))changed;
@end

@interface RGManageMembersViewController ()
@property (nonatomic, strong) NSDictionary *rgManage;
@property (nonatomic, copy) NSString *rgFilter;
@property (nonatomic, copy) NSString *rgQuery;
@property (nonatomic, strong) NSMutableArray *rgMembers;
@property (nonatomic, assign) NSInteger rgNext;
@property (nonatomic, assign) BOOL rgLoading;
@property (nonatomic, assign) NSInteger rgSeq;
@property (nonatomic, copy) void (^rgPick)(NSDictionary *);
@property (nonatomic, copy) void (^rgChanged)(void);
@end

@implementation RGManageMembersViewController

- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage filter:(NSString *)filter title:(NSString *)title
              pick:(void (^)(NSDictionary *))pick changed:(void (^)(void))changed {
    if ((self = [super init])) {
        self.rgChat = chat;
        _rgManage = manage;
        _rgFilter = [filter copy];
        _rgPick = [pick copy];
        _rgChanged = [changed copy];
        _rgMembers = [NSMutableArray array];
        self.title = title;
    }
    return self;
}

- (BOOL)channel { return [self.rgManage[@"kind"] isEqual:@"channel"]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    if ([self.rgFilter isEqual:@"recent"] || [self.rgFilter isEqual:@"banned"]) {
        UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
        bar.delegate = self;
        bar.placeholder = RGL(@"Search");
        RGStyleSearchBar(bar);
        self.tableView.tableHeaderView = bar;
    }
    [self reload];
}

- (void)reload {
    [self.rgMembers removeAllObjects];
    self.rgNext = 0;
    self.rgSeq++;
    self.rgLoading = NO;
    [self loadMore];
}

- (void)loadMore {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSInteger seq = self.rgSeq;
    NSString *q = [self.rgQuery stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: @"";
    NSString *path = [NSString stringWithFormat:@"%@?filter=%@&q=%@&offset=%ld", chatPath(self.rgChat, @"/members"), self.rgFilter, q, (long)self.rgNext];
    __weak RGManageMembersViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGManageMembersViewController *me = weakSelf;
        if (!me || seq != me.rgSeq) return;
        me.rgLoading = NO;
        if (![json isKindOfClass:[NSDictionary class]]) { if (error) tell(nil, error); return; }
        for (NSDictionary *m in [json[@"members"] isKindOfClass:[NSArray class]] ? json[@"members"] : @[])
            if ([m isKindOfClass:[NSDictionary class]]) [me.rgMembers addObject:m];
        me.rgNext = [json[@"next"] integerValue];
        [me build];
    }];
}

- (NSString *)detailOf:(NSDictionary *)m {
    NSString *role = [m[@"role"] isEqual:@"owner"] ? RGL(@"owner") : [m[@"role"] isEqual:@"admin"] ? (str(m[@"title"]).length ? m[@"title"] : RGL(@"admin")) : @"";
    if ([self.rgFilter isEqual:@"admins"] && role.length) return role;
    return role.length ? [NSString stringWithFormat:@"%@ · %@", str(m[@"status"]), role] : str(m[@"status"]);
}

- (void)build {
    NSMutableArray *sections = [NSMutableArray array];
    BOOL promote = [dict(self.rgManage[@"rights"])[@"promote"] boolValue];
    if ([self.rgFilter isEqual:@"admins"] && promote && !self.rgPick)
        [sections addObject:@{ @"rows": @[@{ @"kind": @"button", @"text": RGL(@"Add Admin"), @"act": @"add" }] }];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *m in self.rgMembers) [rows addObject:@{ @"kind": @"member", @"member": m, @"value": [self detailOf:m] }];
    NSString *footer = nil;
    if (!rows.count && !self.rgLoading) footer = [self.rgFilter isEqual:@"banned"] ? RGL(@"No removed users.") : RGL(@"No one found.");
    else if ([self.rgFilter isEqual:@"banned"]) footer = RGL(@"Removed users can't come back by invite links.");
    [sections addObject:@{ @"rows": rows, @"footer": footer ?: [NSNull null] }];
    self.rgSections = sections;
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    if (self.rgNext && indexPath.section == (NSInteger)self.rgSections.count - 1 && indexPath.row >= (NSInteger)self.rgMembers.count - 10) [self loadMore];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text {
    self.rgQuery = text;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
    [self performSelector:@selector(reload) withObject:nil afterDelay:0.4];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *r = [self rowAt:indexPath];
    if ([r[@"act"] isEqual:@"add"]) { [self addAdmin]; return; }
    NSDictionary *m = r[@"member"];
    if (!m) return;
    if (self.rgPick) { self.rgPick(m); return; }
    [self optionsFor:m];
}

- (void)addAdmin {
    __weak RGManageMembersViewController *weakSelf = self;
    RGManageMembersViewController *pick = [[RGManageMembersViewController alloc] initWithChat:self.rgChat manage:self.rgManage filter:@"recent"
        title:RGL(@"Add Admin") pick:^(NSDictionary *member) {
            RGManageMembersViewController *me = weakSelf;
            if (!me) return;
            RGAdminRightsViewController *vc = [[RGAdminRightsViewController alloc] initWithChat:me.rgChat manage:me.rgManage member:member done:^(NSDictionary *answer) {
                [me changed];
                [me.navigationController popToViewController:me animated:YES];
            }];
            [me.navigationController pushViewController:vc animated:YES];
        } changed:nil];
    [self.navigationController pushViewController:pick animated:YES];
}

// (Again after 2 s: Telegram's own follow-ups, like a dismissed bot
// being removed, come a little later.)
- (void)changed {
    if (self.rgChanged) self.rgChanged();
    [self reload];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(changedLater) object:nil];
    [self performSelector:@selector(changedLater) withObject:nil afterDelay:2];
}

- (void)changedLater {
    if (self.rgChanged) self.rgChanged();
    [self reload];
}

- (void)optionsFor:(NSDictionary *)m {
    NSMutableArray *buttons = [NSMutableArray arrayWithObject:RGL(@"View Profile")];
    NSString *red = nil;
    BOOL banned = [m[@"role"] isEqual:@"banned"];
    if (banned && [dict(self.rgManage[@"rights"])[@"restrict"] boolValue]) red = RGL(@"Unban");
    if ([m[@"canEdit"] boolValue]) [buttons addObject:[m[@"role"] isEqual:@"admin"] ? RGL(@"Edit Admin Rights") : RGL(@"Promote to Admin")];
    if ([m[@"canEdit"] boolValue] && [m[@"role"] isEqual:@"admin"]) [buttons addObject:RGL(@"Dismiss Admin")];
    // (1.18.0: any admin can look at another's rights.)
    if (![m[@"canEdit"] boolValue] && [m[@"view"] boolValue]) [buttons addObject:RGL(@"Admin Rights")];
    if ([m[@"canRemove"] boolValue]) red = [self channel] ? RGL(@"Remove from Channel") : RGL(@"Remove from Group");
    __weak RGManageMembersViewController *weakSelf = self;
    [self sheet:str(m[@"name"]) buttons:buttons red:red done:^(NSString *title) {
        RGManageMembersViewController *me = weakSelf;
        if (!me) return;
        if ([title isEqual:RGL(@"View Profile")]) [RGInfoViewController openSender:@{ @"senderId": m[@"id"] ?: @0 } from:me];
        else if ([title isEqual:RGL(@"Edit Admin Rights")] || [title isEqual:RGL(@"Promote to Admin")] || [title isEqual:RGL(@"Admin Rights")]) {
            RGAdminRightsViewController *vc = [[RGAdminRightsViewController alloc] initWithChat:me.rgChat manage:me.rgManage member:m
                done:^(NSDictionary *answer) { [weakSelf changed]; }];
            [me.navigationController pushViewController:vc animated:YES];
        }
        else if ([title isEqual:RGL(@"Dismiss Admin")]) [me act:@"dismiss" on:m];
        else if ([title isEqual:RGL(@"Unban")]) [me act:@"unban" on:m];
        else [me act:@"remove" on:m];
    }];
}

- (void)act:(NSString *)action on:(NSDictionary *)m {
    __weak RGManageMembersViewController *weakSelf = self;
    [[RGAPI shared] post:chatPath(self.rgChat, @"/member") fields:@{ @"user": m[@"id"] ?: @0, @"action": action } done:^(NSInteger status, id json, NSString *error) {
        if (error || status >= 300) { tell(nil, error); return; }
        [weakSelf changed];
    }];
}

@end

#pragma mark - join requests

@interface RGJoinRequestsViewController : RGManageTable
- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage changed:(void (^)(void))changed;
@end

@interface RGJoinRequestsViewController ()
@property (nonatomic, strong) NSDictionary *rgManage;
@property (nonatomic, strong) NSArray *rgRequests;
@property (nonatomic, copy) void (^rgChanged)(void);
@end

@implementation RGJoinRequestsViewController

- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage changed:(void (^)(void))changed {
    if ((self = [super init])) {
        self.rgChat = chat;
        _rgManage = manage;
        _rgChanged = [changed copy];
        self.title = RGL(@"Join Requests");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self load];
}

- (void)load {
    __weak RGJoinRequestsViewController *weakSelf = self;
    [[RGAPI shared] get:chatPath(self.rgChat, @"/requests") done:^(NSInteger status, id json, NSString *error) {
        RGJoinRequestsViewController *me = weakSelf;
        if (!me) return;
        if (![json isKindOfClass:[NSDictionary class]]) { if (error) tell(nil, error); return; }
        me.rgRequests = [json[@"requests"] isKindOfClass:[NSArray class]] ? json[@"requests"] : @[];
        NSMutableArray *rows = [NSMutableArray array];
        for (NSDictionary *q in me.rgRequests) {
            if (![q isKindOfClass:[NSDictionary class]]) continue;
            NSString *when = [RGFormat listTime:[q[@"date"] doubleValue]];
            NSString *detail = str(q[@"bio"]).length ? [NSString stringWithFormat:@"%@ · %@", when, q[@"bio"]] : when;
            [rows addObject:@{ @"kind": @"member", @"member": q, @"value": detail }];
        }
        me.rgSections = @[@{ @"rows": rows, @"footer": rows.count ? [NSNull null] : RGL(@"No one is asking to join.") }];
        [me.tableView reloadData];
    }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *q = [self rowAt:indexPath][@"member"];
    BOOL channel = [self.rgManage[@"kind"] isEqual:@"channel"];
    NSString *add = channel ? RGL(@"Add to Channel") : RGL(@"Add to Group");
    __weak RGJoinRequestsViewController *weakSelf = self;
    [self sheet:str(q[@"name"]) buttons:@[add, RGL(@"View Profile")] red:RGL(@"Dismiss") done:^(NSString *title) {
        RGJoinRequestsViewController *me = weakSelf;
        if (!me) return;
        if ([title isEqual:RGL(@"View Profile")]) { [RGInfoViewController openSender:@{ @"senderId": q[@"id"] ?: @0 } from:me]; return; }
        [[RGAPI shared] post:chatPath(me.rgChat, @"/request") fields:@{ @"user": q[@"id"] ?: @0, @"approve": [title isEqual:add] ? @"1" : @"0" }
            done:^(NSInteger status, id json, NSString *error) {
            if (error || status >= 300) tell(nil, error);
            RGJoinRequestsViewController *again = weakSelf;
            if (again.rgChanged) again.rgChanged();
            [again load];
        }];
    }];
}

@end

#pragma mark - permissions

@interface RGPermissionsViewController : RGManageTable
- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage changed:(void (^)(NSDictionary *manage))changed;
@end

@interface RGPermissionsViewController ()
@property (nonatomic, strong) NSDictionary *rgManage;
@property (nonatomic, copy) void (^rgChanged)(NSDictionary *);
@end

@implementation RGPermissionsViewController

- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage changed:(void (^)(NSDictionary *))changed {
    if ((self = [super init])) {
        self.rgChat = chat;
        _rgManage = manage;
        _rgChanged = [changed copy];
        self.title = RGL(@"Permissions");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self build];
}

- (void)build {
    NSDictionary *p = dict(self.rgManage[@"permissions"]) ?: @{};
    NSMutableArray *keys = [@[
        @[@"can_send_basic_messages", RGL(@"Send Messages")], @[@"can_send_photos", RGL(@"Send Photos")],
        @[@"can_send_videos", RGL(@"Send Videos")], @[@"can_send_other_messages", RGL(@"Send Stickers & GIFs")],
        @[@"can_send_audios", RGL(@"Send Music")], @[@"can_send_documents", RGL(@"Send Files")],
        @[@"can_send_voice_notes", RGL(@"Send Voice Messages")], @[@"can_send_video_notes", RGL(@"Send Video Messages")],
        @[@"can_add_link_previews", RGL(@"Embed Links")], @[@"can_send_polls", RGL(@"Send Polls")],
        @[@"can_invite_users", RGL(@"Add Members")], @[@"can_pin_messages", RGL(@"Pin Messages")],
        @[@"can_change_info", RGL(@"Change Group Info")] ] mutableCopy];
    if ([self.rgManage[@"forum"] boolValue]) [keys addObject:@[@"can_create_topics", RGL(@"Create Topics")]];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *k in keys) if (p[k[0]]) [rows addObject:@{ @"kind": @"switch", @"text": k[1], @"key": k[0], @"on": p[k[0]] }];
    NSMutableArray *sections = [NSMutableArray arrayWithObject:@{ @"title": RGL(@"What can members of this group do?"), @"rows": rows }];
    if (![self.rgManage[@"basic"] boolValue])
        [sections addObject:@{ @"rows": @[@{ @"kind": @"value", @"text": RGL(@"Slow Mode"), @"value": durationText([self.rgManage[@"slowMode"] longValue]), @"act": @"slow" }],
            @"footer": RGL(@"Members can send one message in this time.") }];
    self.rgSections = sections;
    [self.tableView reloadData];
}

- (void)row:(NSDictionary *)row switchedTo:(BOOL)on {
    NSMutableDictionary *p = [dict(self.rgManage[@"permissions"]) mutableCopy] ?: [NSMutableDictionary dictionary];
    p[row[@"key"]] = @(on);
    [self post:@"/permissions" fields:@{ @"permissions": jsonString(p) }];
}

- (void)post:(NSString *)sub fields:(NSDictionary *)fields {
    __weak RGPermissionsViewController *weakSelf = self;
    [[RGAPI shared] post:chatPath(self.rgChat, sub) fields:fields done:^(NSInteger status, id json, NSString *error) {
        RGPermissionsViewController *me = weakSelf;
        if (!me) return;
        if (error || status >= 300 || ![json isKindOfClass:[NSDictionary class]]) tell(nil, error);
        else { me.rgManage = json; if (me.rgChanged) me.rgChanged(json); }
        [me build];
    }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (![[self rowAt:indexPath][@"act"] isEqual:@"slow"]) return;
    NSArray *steps = @[@0, @10, @30, @60, @300, @900, @3600];
    NSMutableArray *titles = [NSMutableArray array];
    for (NSNumber *n in steps) [titles addObject:durationText([n longValue])];
    __weak RGPermissionsViewController *weakSelf = self;
    [self sheet:RGL(@"Slow Mode") buttons:titles red:nil done:^(NSString *title) {
        NSUInteger i = [titles indexOfObject:title];
        if (i != NSNotFound) [weakSelf post:@"/slowmode" fields:@{ @"seconds": steps[i] }];
    }];
}

@end

#pragma mark - reactions (1.18.0: which ones, for Some Reactions)

@interface RGReactionChoiceViewController : UIViewController
- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage changed:(void (^)(NSDictionary *manage))changed;
@end

@interface RGReactionChoiceViewController ()
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSArray *rgChoices;          // [{ emoji, pic }]
@property (nonatomic, strong) NSMutableOrderedSet *rgChosen;
@property (nonatomic, strong) NSMutableArray *rgButtons;
@property (nonatomic, strong) UIScrollView *rgScroll;
@property (nonatomic, copy) void (^rgChanged)(NSDictionary *);
@property (nonatomic, assign) BOOL rgBusy;
@end

@implementation RGReactionChoiceViewController

- (id)initWithChat:(NSDictionary *)chat manage:(NSDictionary *)manage changed:(void (^)(NSDictionary *))changed {
    if ((self = [super init])) {
        _rgChat = chat;
        _rgChanged = [changed copy];
        NSMutableArray *choices = [NSMutableArray array];
        for (NSDictionary *c in [manage[@"reactionChoices"] isKindOfClass:[NSArray class]] ? manage[@"reactionChoices"] : @[])
            if ([c isKindOfClass:[NSDictionary class]] && str(c[@"emoji"]).length) [choices addObject:c];
        _rgChoices = choices;
        _rgChosen = [NSMutableOrderedSet orderedSet];
        // (Now allowed; none yet: all of them ticked, to untick some.)
        NSArray *now = [manage[@"reactions"] isEqual:@"some"] && [manage[@"reactionList"] isKindOfClass:[NSArray class]] ? manage[@"reactionList"] : nil;
        for (NSDictionary *c in choices)
            if (!now || [now containsObject:c[@"emoji"]]) [_rgChosen addObject:c[@"emoji"]];
        _rgButtons = [NSMutableArray array];
        self.title = RGL(@"Some Reactions");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Save") style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.rgScroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.rgScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.rgScroll.alwaysBounceVertical = YES;
    [self.view addSubview:self.rgScroll];
    for (NSUInteger i = 0; i < self.rgChoices.count; i++) {
        NSDictionary *c = self.rgChoices[i];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = (NSInteger)i;
        b.layer.cornerRadius = 22;
        [b addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
        UIImageView *pic = [[UIImageView alloc] initWithFrame:CGRectMake(9, 9, 26, 26)];
        pic.contentMode = UIViewContentModeScaleAspectFit;
        pic.userInteractionEnabled = NO;
        [b addSubview:pic];
        NSString *emoji = c[@"emoji"];
        __weak UIImageView *weakPic = pic;
        __weak UIButton *weakButton = b;
        [RGImages full:str(c[@"pic"]) done:^(UIImage *image) {
            if (image) { weakPic.image = image; return; }
            [weakButton setTitle:emoji forState:UIControlStateNormal];
            weakButton.titleLabel.font = [UIFont systemFontOfSize:24];
        }];
        [self.rgButtons addObject:b];
        [self.rgScroll addSubview:b];
        [self look:b];
    }
    [self layout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layout];
}

// Rows of 44 pt circles, as many as fit, centered.
- (void)layout {
    CGFloat W = self.rgScroll.bounds.size.width, side = 44, gap = 8, pad = 12;
    NSInteger per = MAX(1, (NSInteger)floorf((W - 2 * pad + gap) / (side + gap)));
    CGFloat left = roundf((W - per * side - (per - 1) * gap) / 2);
    for (NSUInteger i = 0; i < self.rgButtons.count; i++) {
        NSInteger row = (NSInteger)i / per, col = (NSInteger)i % per;
        ((UIButton *)self.rgButtons[i]).frame = CGRectMake(left + col * (side + gap), pad + row * (side + gap), side, side);
    }
    NSInteger rows = ((NSInteger)self.rgButtons.count + per - 1) / per;
    self.rgScroll.contentSize = CGSizeMake(W, 2 * pad + rows * (side + gap));
}

- (void)look:(UIButton *)b {
    BOOL on = [self.rgChosen containsObject:self.rgChoices[(NSUInteger)b.tag][@"emoji"]];
    b.backgroundColor = on ? RGColor(0xc7ddf7, 0x34506e) : [UIColor clearColor];
    b.alpha = on ? 1 : 0.45f;
}

- (void)tapped:(UIButton *)b {
    NSString *emoji = self.rgChoices[(NSUInteger)b.tag][@"emoji"];
    if ([self.rgChosen containsObject:emoji]) [self.rgChosen removeObject:emoji];
    else [self.rgChosen addObject:emoji];
    [self look:b];
}

- (void)save {
    if (self.rgBusy) return;
    if (!self.rgChosen.count) { tell(nil, RGL(@"Choose at least one reaction.")); return; }
    self.rgBusy = YES;
    // (In Telegram's order.)
    NSMutableArray *chosen = [NSMutableArray array];
    for (NSDictionary *c in self.rgChoices) if ([self.rgChosen containsObject:c[@"emoji"]]) [chosen addObject:c[@"emoji"]];
    __weak RGReactionChoiceViewController *weakSelf = self;
    [[RGAPI shared] post:chatPath(self.rgChat, @"/reactions") fields:@{ @"mode": @"some", @"chosen": jsonString(chosen) }
        done:^(NSInteger status, id json, NSString *error) {
        RGReactionChoiceViewController *me = weakSelf;
        if (!me) return;
        me.rgBusy = NO;
        if (error || status >= 300 || ![json isKindOfClass:[NSDictionary class]]) { tell(nil, error); return; }
        if (me.rgChanged) me.rgChanged(json);
        [me.navigationController popViewControllerAnimated:YES];
    }];
}

@end

#pragma mark - Manage Group / Channel

@interface RGManageViewController () <UIActionSheetDelegate, UIAlertViewDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSDictionary *rgData;
@property (nonatomic, strong) NSArray *rgSections;
@property (nonatomic, copy) void (^rgOnChanged)(void);
@property (nonatomic, copy) void (^rgSheetDone)(NSString *title);
@property (nonatomic, strong) UIImage *rgNewPhoto;   // shown while it uploads
@property (nonatomic, assign) BOOL rgBusy;
@end

static const NSInteger kNameAlert = 61, kLinkAlert = 62;

@implementation RGManageViewController

- (id)initWithChat:(NSDictionary *)chat onChanged:(void (^)(void))onChanged {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgChat = chat;
        _rgOnChanged = [onChanged copy];
    }
    return self;
}

- (BOOL)channel { return [self.rgData[@"kind"] isEqual:@"channel"]; }
- (NSDictionary *)rights { return dict(self.rgData[@"rights"]) ?: @{}; }

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.title = RGL(@"Manage");
    [self load];
}

- (void)load {
    __weak RGManageViewController *weakSelf = self;
    [[RGAPI shared] get:chatPath(self.rgChat, @"") done:^(NSInteger status, id json, NSString *error) {
        RGManageViewController *me = weakSelf;
        if (!me) return;
        if (![json isKindOfClass:[NSDictionary class]]) { tell(nil, error); return; }
        [me show:json];
    }];
}

- (void)show:(NSDictionary *)data {
    self.rgData = data;
    self.title = [self channel] ? RGL(@"Manage Channel") : RGL(@"Manage Group");
    [self build];
}

// An answer to a change: the screen as it is now, and the info screen
// loads again.
- (void)changedTo:(id)json error:(NSString *)error status:(NSInteger)status {
    if (error || status >= 300 || ![json isKindOfClass:[NSDictionary class]]) {
        tell(nil, error);
        [self build];   // (switches back)
        return;
    }
    [self show:json];
    if (self.rgOnChanged) self.rgOnChanged();
}

- (void)post:(NSString *)sub fields:(NSDictionary *)fields {
    __weak RGManageViewController *weakSelf = self;
    [[RGAPI shared] post:chatPath(self.rgChat, sub) fields:fields done:^(NSInteger status, id json, NSString *error) {
        [weakSelf changedTo:json error:error status:status];
    }];
}

- (void)build {
    NSDictionary *d = self.rgData, *r = [self rights];
    BOOL channel = [self channel], basic = [d[@"basic"] boolValue];
    NSMutableArray *sections = [NSMutableArray array];
    if ([r[@"info"] boolValue]) {
        [sections addObject:@{ @"rows": @[
            @{ @"kind": @"photo", @"act": @"photo" },
            @{ @"kind": @"value", @"text": RGL(@"Name"), @"value": str(d[@"title"]), @"act": @"name" },
            @{ @"kind": @"value", @"text": RGL(@"Description"), @"value": str(d[@"description"]).length ? d[@"description"] : RGL(@"None"), @"act": @"description" } ] }];
    }
    NSMutableArray *links = [NSMutableArray array];
    if (!basic && [r[@"info"] boolValue])
        [links addObject:@{ @"kind": @"value", @"text": RGL(@"Public Link"), @"value": str(d[@"username"]).length ? [@"t.me/" stringByAppendingString:d[@"username"]] : RGL(@"Off"), @"act": @"username" }];
    if ([r[@"invite"] boolValue] && !str(d[@"username"]).length)
        [links addObject:@{ @"kind": @"value", @"text": RGL(@"Invite Link"), @"value": str(d[@"link"]).length ? [str(d[@"link"]) stringByReplacingOccurrencesOfString:@"https://" withString:@""] : RGL(@"None"), @"act": @"invite" }];
    if (links.count) [sections addObject:@{ @"rows": links,
        @"footer": channel ? RGL(@"With a public link, anyone can find and join the channel.") : RGL(@"With a public link, anyone can find and join the group.") }];

    NSDictionary *counts = dict(d[@"counts"]) ?: @{};
    NSMutableArray *people = [NSMutableArray array];
    if (!channel && [r[@"restrict"] boolValue]) [people addObject:@{ @"kind": @"value", @"text": RGL(@"Permissions"), @"act": @"permissions" }];
    [people addObject:@{ @"kind": @"value", @"text": RGL(@"Administrators"), @"value": [NSString stringWithFormat:@"%ld", [counts[@"admins"] longValue]], @"act": @"admins" }];
    if ([r[@"restrict"] boolValue] || [r[@"promote"] boolValue])
        [people addObject:@{ @"kind": @"value", @"text": channel ? RGL(@"Subscribers") : RGL(@"Members"), @"value": [NSString stringWithFormat:@"%ld", [counts[@"members"] longValue]], @"act": @"members" }];
    if (!basic && [r[@"restrict"] boolValue])
        [people addObject:@{ @"kind": @"value", @"text": RGL(@"Removed Users"), @"value": [NSString stringWithFormat:@"%ld", [counts[@"banned"] longValue]], @"act": @"banned" }];
    if ([r[@"invite"] boolValue] && ([counts[@"requests"] longValue] > 0 || [d[@"joinRequests"] boolValue]))
        [people addObject:@{ @"kind": @"value", @"text": RGL(@"Join Requests"), @"value": [NSString stringWithFormat:@"%ld", [counts[@"requests"] longValue]], @"act": @"requests" }];
    [sections addObject:@{ @"rows": people }];

    NSMutableArray *settings = [NSMutableArray array];
    if (!basic && !channel && [r[@"info"] boolValue]) {
        [settings addObject:@{ @"kind": @"switch", @"text": RGL(@"Chat History for New Members"), @"key": @"history", @"on": d[@"history"] ?: @NO }];
        [settings addObject:@{ @"kind": @"switch", @"text": RGL(@"Topics"), @"key": @"forum", @"on": d[@"forum"] ?: @NO }];
    }
    if (!basic && !channel && [r[@"invite"] boolValue] && str(d[@"username"]).length)
        [settings addObject:@{ @"kind": @"switch", @"text": RGL(@"Approve New Members"), @"key": @"joinRequests", @"on": d[@"joinRequests"] ?: @NO }];
    if (channel && [r[@"info"] boolValue])
        [settings addObject:@{ @"kind": @"switch", @"text": RGL(@"Sign Messages"), @"key": @"signatures", @"on": d[@"signatures"] ?: @NO }];
    if ([r[@"info"] boolValue]) {
        [settings addObject:@{ @"kind": @"switch", @"text": RGL(@"Restrict Saving Content"), @"key": @"protect", @"on": d[@"protect"] ?: @NO }];
        NSString *mode = str(d[@"reactions"]);
        [settings addObject:@{ @"kind": @"value", @"text": RGL(@"Reactions"), @"act": @"reactions",
            @"value": [mode isEqual:@"all"] ? RGL(@"All") : [mode isEqual:@"some"] ? RGL(@"Some") : RGL(@"None") }];
        [settings addObject:@{ @"kind": @"value", @"text": RGL(@"Auto-Delete Messages"), @"act": @"autodelete", @"value": durationText([d[@"autoDelete"] longValue]) }];
    }
    if (settings.count) [sections addObject:@{ @"rows": settings,
        @"footer": RGL(@"Restrict Saving Content: members can't forward, save or copy messages from here.") }];

    if ([r[@"delete"] boolValue])
        [sections addObject:@{ @"rows": @[@{ @"kind": @"button", @"text": channel ? RGL(@"Delete Channel") : RGL(@"Delete Group"), @"red": @YES, @"act": @"delete" }] }];
    self.rgSections = sections;
    [self.tableView reloadData];
}

#pragma mark - table

- (NSDictionary *)rowAt:(NSIndexPath *)p { return self.rgSections[p.section][@"rows"][p.row]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.rgSections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.rgSections[section][@"rows"] count]; }
- (NSString *)footerOf:(NSInteger)section {
    id t = self.rgSections[section][@"footer"];
    return [t isKindOfClass:[NSString class]] ? t : nil;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section { return RGGroupTitleView(nil, YES, NULL); }
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return RGGroupTitleHeight(nil, YES); }
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section { return RGGroupTitleView([self footerOf:section], NO, NULL); }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return RGGroupTitleHeight([self footerOf:section], NO); }
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath { RGStyleGroupedCell(cell); }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [[self rowAt:indexPath][@"kind"] isEqual:@"photo"] ? 80 : 44;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = [self rowAt:indexPath];
    NSString *kind = r[@"kind"];
    if ([kind isEqual:@"photo"]) {
        // The picture, and "Set New Photo" beside it.
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Set New Photo");
        cell.textLabel.textColor = RGColor(0x385487, 0x6fb0f0);
        NSString *url = str(self.rgData[@"photo"]);
        NSString *title = str(self.rgData[@"title"]);
        long long chatId = [self.rgChat[@"id"] longLongValue];
        UIImage *pic = self.rgNewPhoto ?: [RGImages cachedCircle:url side:60];
        cell.imageView.image = pic ?: [RGFormat avatarForTitle:title colorId:[self.rgData[@"color"] integerValue] chatId:chatId saved:NO side:60];
        if (url.length && !pic) {
            __weak UITableViewCell *weakCell = cell;
            [RGImages circle:url side:60 done:^(UIImage *image) { if (image) weakCell.imageView.image = image; }];
        }
        return cell;
    }
    if ([kind isEqual:@"switch"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = r[@"text"];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [r[@"on"] boolValue];
        sw.tag = indexPath.section * 1000 + indexPath.row;
        [sw addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }
    if ([kind isEqual:@"button"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = r[@"text"];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = RGColor(0xd9383a, 0xff6b6b);
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = r[@"text"];
    cell.detailTextLabel.text = r[@"value"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)switched:(UISwitch *)sw {
    NSDictionary *r = [self rowAt:[NSIndexPath indexPathForRow:sw.tag % 1000 inSection:sw.tag / 1000]];
    [self post:@"/toggle" fields:@{ @"what": r[@"key"], @"on": sw.on ? @"1" : @"0" }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *act = [self rowAt:indexPath][@"act"];
    NSDictionary *d = self.rgData;
    BOOL channel = [self channel];
    __weak RGManageViewController *weakSelf = self;
    void (^changed)(void) = ^{ [weakSelf load]; if (weakSelf.rgOnChanged) weakSelf.rgOnChanged(); };
    if ([act isEqual:@"photo"]) [self photoTapped];
    else if ([act isEqual:@"name"]) {
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:channel ? RGL(@"Channel Name") : RGL(@"Group Name") message:nil delegate:self
            cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Save"), nil];
        a.alertViewStyle = UIAlertViewStylePlainTextInput;
        [a textFieldAtIndex:0].text = str(d[@"title"]);
        a.tag = kNameAlert;
        [a show];
    } else if ([act isEqual:@"description"]) {
        RGManageTextViewController *vc = [[RGManageTextViewController alloc] initWithTitle:RGL(@"Description") text:str(d[@"description"]) max:255
            save:^(NSString *text, void (^finished)(NSString *)) {
                RGManageViewController *me = weakSelf;
                [[RGAPI shared] post:chatPath(me.rgChat, @"/info") fields:@{ @"title": str(me.rgData[@"title"]), @"description": text }
                    done:^(NSInteger status, id json, NSString *error) {
                    if (error || status >= 300 || ![json isKindOfClass:[NSDictionary class]]) { finished(error ?: RGL(@"Try again.")); return; }
                    [weakSelf changedTo:json error:nil status:status];
                    finished(nil);
                }];
            }];
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([act isEqual:@"username"]) {
        UIAlertView *a = [[UIAlertView alloc] initWithTitle:RGL(@"Public Link") message:nil delegate:self
            cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Save"), nil];
        a.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *f = [a textFieldAtIndex:0];
        f.text = str(d[@"username"]);
        f.placeholder = RGL(@"Empty = private");
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        a.tag = kLinkAlert;
        [a show];
    } else if ([act isEqual:@"invite"]) {
        NSString *link = str(d[@"link"]);
        NSMutableArray *buttons = [NSMutableArray array];
        if (link.length) [buttons addObject:RGL(@"Copy Link")];
        [self sheet:link buttons:buttons red:link.length ? RGL(@"Revoke Link") : RGL(@"Make a Link") done:^(NSString *title) {
            if ([title isEqual:RGL(@"Copy Link")]) { [UIPasteboard generalPasteboard].string = link; return; }
            if ([title isEqual:RGL(@"Make a Link")]) { [weakSelf post:@"/revoke" fields:@{}]; return; }
            [weakSelf sheet:RGL(@"The old link will stop working.") buttons:@[] red:RGL(@"Revoke Link") done:^(NSString *t) {
                [weakSelf post:@"/revoke" fields:@{}];
            }];
        }];
    } else if ([act isEqual:@"permissions"]) {
        [self.navigationController pushViewController:[[RGPermissionsViewController alloc] initWithChat:self.rgChat manage:d changed:^(NSDictionary *m) {
            [weakSelf show:m];
            if (weakSelf.rgOnChanged) weakSelf.rgOnChanged();
        }] animated:YES];
    } else if ([act isEqual:@"admins"] || [act isEqual:@"members"] || [act isEqual:@"banned"]) {
        NSString *filter = [act isEqual:@"members"] ? @"recent" : act;
        NSString *title = [act isEqual:@"admins"] ? RGL(@"Administrators") : [act isEqual:@"banned"] ? RGL(@"Removed Users") : channel ? RGL(@"Subscribers") : RGL(@"Members");
        [self.navigationController pushViewController:[[RGManageMembersViewController alloc] initWithChat:self.rgChat manage:d filter:filter title:title
            pick:nil changed:changed] animated:YES];
    } else if ([act isEqual:@"requests"]) {
        [self.navigationController pushViewController:[[RGJoinRequestsViewController alloc] initWithChat:self.rgChat manage:d changed:changed] animated:YES];
    } else if ([act isEqual:@"reactions"]) {
        NSArray *titles = @[RGL(@"All Reactions"), RGL(@"Some Reactions"), RGL(@"No Reactions")];
        NSArray *modes = @[@"all", @"some", @"none"];
        [self sheet:RGL(@"Reactions") buttons:titles red:nil done:^(NSString *title) {
            NSUInteger i = [titles indexOfObject:title];
            if (i == 1) {
                // (1.18.0: which ones.)
                RGManageViewController *me = weakSelf;
                [me.navigationController pushViewController:[[RGReactionChoiceViewController alloc] initWithChat:me.rgChat manage:me.rgData changed:^(NSDictionary *m) {
                    [weakSelf show:m];
                    if (weakSelf.rgOnChanged) weakSelf.rgOnChanged();
                }] animated:YES];
            }
            else if (i != NSNotFound) [weakSelf post:@"/reactions" fields:@{ @"mode": modes[i] }];
        }];
    } else if ([act isEqual:@"autodelete"]) {
        NSArray *steps = @[@0, @86400, @604800, @2678400];
        NSMutableArray *titles = [NSMutableArray array];
        for (NSNumber *n in steps) [titles addObject:durationText([n longValue])];
        [self sheet:RGL(@"Auto-Delete Messages") buttons:titles red:nil done:^(NSString *title) {
            NSUInteger i = [titles indexOfObject:title];
            if (i != NSNotFound) [weakSelf post:@"/autodelete" fields:@{ @"seconds": steps[i] }];
        }];
    } else if ([act isEqual:@"delete"]) {
        NSString *button = channel ? RGL(@"Delete Channel") : RGL(@"Delete Group");
        NSString *warn = channel ? RGL(@"The channel and all its messages will be deleted for everyone.") : RGL(@"The group and all its messages will be deleted for everyone.");
        [self sheet:warn buttons:@[] red:button done:^(NSString *title) { [weakSelf deleteAll]; }];
    }
}

- (void)deleteAll {
    __weak RGManageViewController *weakSelf = self;
    [[RGAPI shared] post:chatPath(self.rgChat, @"/delete") fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error || status >= 300) { tell(nil, error); return; }
        [weakSelf.navigationController popToRootViewControllerAnimated:YES];
    }];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)index {
    if (index == alertView.cancelButtonIndex) return;
    NSString *text = [[alertView textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if (alertView.tag == kNameAlert) [self post:@"/info" fields:@{ @"title": text, @"description": str(self.rgData[@"description"]) }];
    else if (alertView.tag == kLinkAlert) [self post:@"/username" fields:@{ @"name": text }];
}

#pragma mark - sheets, picture

- (void)sheet:(NSString *)title buttons:(NSArray *)buttons red:(NSString *)red done:(void (^)(NSString *))done {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSString *b in buttons) [sheet addButtonWithTitle:b];
    if (red) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:red];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    self.rgSheetDone = done;
    dispatch_async(dispatch_get_main_queue(), ^{ [sheet showInView:self.view.window ?: self.view]; });
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    void (^done)(NSString *) = self.rgSheetDone;
    self.rgSheetDone = nil;
    if (index < 0 || index == sheet.cancelButtonIndex || !done) return;
    done([sheet buttonTitleAtIndex:index]);
}

- (void)photoTapped {
    NSMutableArray *buttons = [NSMutableArray array];
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) [buttons addObject:RGL(@"Take Photo")];
    [buttons addObject:RGL(@"Choose Photo")];
    __weak RGManageViewController *weakSelf = self;
    [self sheet:nil buttons:buttons red:str(self.rgData[@"photo"]).length ? RGL(@"Delete Photo") : nil done:^(NSString *title) {
        if ([title isEqual:RGL(@"Delete Photo")]) { [weakSelf post:@"/photo/delete" fields:@{}]; return; }
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = [title isEqual:RGL(@"Take Photo")] ? UIImagePickerControllerSourceTypeCamera : UIImagePickerControllerSourceTypePhotoLibrary;
        picker.allowsEditing = YES;   // (iOS's Move and Scale: a square)
        picker.delegate = weakSelf;
        [weakSelf presentViewController:picker animated:YES completion:nil];
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!image) return;
    // The square drawn at 640 x 640 (drawing turns it upright), as the
    // profile photo is.
    CGFloat side = 640;
    CGSize size = image.size;
    CGFloat k = MAX(side / size.width, side / size.height);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1);
    [image drawInRect:CGRectMake((side - size.width * k) / 2, (side - size.height * k) / 2, size.width * k, size.height * k)];
    UIImage *square = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *jpeg = UIImageJPEGRepresentation(square, 0.9f);
    if (!jpeg) return;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(60, 60), NO, 0);
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 60, 60)] addClip];
    [square drawInRect:CGRectMake(0, 0, 60, 60)];
    self.rgNewPhoto = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [self.tableView reloadData];
    __weak RGManageViewController *weakSelf = self;
    [[RGAPI shared] upload:chatPath(self.rgChat, @"/photo") name:@"photo" data:jpeg type:@"image/jpeg" done:^(NSInteger status, id json, NSString *error) {
        RGManageViewController *me = weakSelf;
        if (!me) return;
        if (error || status >= 300) me.rgNewPhoto = nil;
        [me changedTo:json error:error status:status];
    }];
}

@end
