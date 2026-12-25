#import "RGLang.h"
#import "RGFiles.h"
#import "RGAlert.h"
#import "RGJSON.h"
#import "RGInfoViewController.h"
#import "RGMedia.h"
#import "RGMessageCell.h"
#import "RGEmojiLabel.h"
#import "RGChatViewController.h"
#import "RGForwardViewController.h"
#import "RGCreateViewController.h"
#import "RGPhotoViewer.h"
#import "RGSaver.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"
#import "RGManage.h"

// 1.18.1: Add Members' row: the icon and the label centered together.
@interface RGAddCell : UITableViewCell
@property (nonatomic, strong) UIImageView *icon;
@end

@implementation RGAddCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        _icon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 30, 24)];
        [self.contentView addSubview:_icon];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    UILabel *l = self.textLabel;
    CGFloat W = self.contentView.bounds.size.width, H = self.contentView.bounds.size.height, gap = 8;
    CGFloat w = MIN(ceilf([l.text sizeWithFont:l.font].width), W - 30 - gap - 20);
    CGFloat x = roundf((W - (30 + gap + w)) / 2);
    self.icon.frame = CGRectMake(x, roundf((H - 24) / 2), 30, 24);
    l.textAlignment = NSTextAlignmentLeft;
    l.frame = CGRectMake(x + 30 + gap, l.frame.origin.y, w, l.frame.size.height);
}
@end

static UIColor *buttonBlue(void) { return RGColor(0x385487, 0x6fb0f0); }
static UIColor *buttonRed(void) { return RGColor(0xd9383a, 0xff6b6b); }

static void showError(NSString *title, NSString *message) {
    RGAlert(title, message ?: RGL(@"Try again."));
}


// Opens a chat row's chat at a message: back to that chat's screen when it's
// right behind (an info opened from it), else a new one.
static void openChatAt(UIViewController *from, NSDictionary *chat, long long msg) {
    UINavigationController *nav = from.navigationController;
    long long chatId = [chat[@"id"] longLongValue];
    NSArray *stack = nav.viewControllers;
    for (NSInteger i = (NSInteger)stack.count - 1; i >= 0; i--) {
        UIViewController *vc = stack[i];
        if ([vc isKindOfClass:[RGChatViewController class]] && ((RGChatViewController *)vc).rgChatId == chatId) {
            if (msg) [(RGChatViewController *)vc openAt:msg];
            [nav popToViewController:vc animated:YES];
            return;
        }
    }
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat];
    if (msg) [vc openAt:msg];
    [nav pushViewController:vc animated:YES];
}

enum { kAlertContact = 1, kSheetBlock = 2, kSheetLink = 3, kSheetDelete = 4, kSheetMenu = 5, kSheetPhone = 6, kSheetLeave = 7 };

@interface RGInfoViewController ()
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSDictionary *rgInfo;
@property (nonatomic, strong) NSArray *rgSections;   // [{ title, rows: [{ kind, ... }] }]
@property (nonatomic, strong) UIImageView *rgAvatar;
@property (nonatomic, strong) UILabel *rgName, *rgStatus;
@property (nonatomic, strong) UISwitch *rgMute;
@property (nonatomic, assign) BOOL rgBusy;
@property (nonatomic, strong) NSArray *rgMenuActs;   // the "..." sheet's actions, by button
@end

@implementation RGInfoViewController

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgChat = chat;
        _rgSections = @[];
        self.title = RGL(@"Info");
    }
    return self;
}

- (void)dealloc {
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

+ (void)openSender:(NSDictionary *)m from:(UIViewController *)from {
    long long sid = [m[@"senderId"] longLongValue];
    if (!sid) return;
    NSString *path = [m[@"senderChat"] boolValue] ? [NSString stringWithFormat:@"/api/v1/chat/%lld/info", sid]
                                                  : [NSString stringWithFormat:@"/api/v1/user/%lld", sid];
    __weak UIViewController *weakFrom = from;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        UIViewController *f = weakFrom;
        if (!f) return;
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] isKindOfClass:[NSNumber class]]) {
            showError(nil, error ?: RGL(@"Couldn't open it."));
            return;
        }
        NSMutableDictionary *chat = [@{ @"id": json[@"id"], @"title": RGStr(json[@"title"]) } mutableCopy];
        if (json[@"color"]) chat[@"color"] = json[@"color"];
        if ([json[@"photo"] isKindOfClass:[NSString class]]) chat[@"photo"] = json[@"photo"];
        [f.navigationController pushViewController:[[RGInfoViewController alloc] initWithChat:chat] animated:YES];
    }];
}

- (long long)chatId { return [self.rgChat[@"id"] longLongValue]; }

- (NSString *)path:(NSString *)sub {
    return [NSString stringWithFormat:@"/api/v1/chat/%lld/info%@", [self chatId], sub ?: @""];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.rgMute = [[UISwitch alloc] init];
    [self.rgMute addTarget:self action:@selector(muteChanged) forControlEvents:UIControlEventValueChanged];

    // The header: the picture, the name and the status line (like iOS 6's
    // contact card).
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 96)];
    head.backgroundColor = [UIColor clearColor];
    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(18, 18, 64, 64)];
    avatar.userInteractionEnabled = YES;
    [avatar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(photoTapped)]];
    [head addSubview:avatar];
    UILabel *name = [[RGEmojiLabel alloc] initWithFrame:CGRectMake(96, 28, head.bounds.size.width - 110, 24)];
    name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    name.font = [UIFont boldSystemFontOfSize:20];
    name.backgroundColor = [UIColor clearColor];
    name.textColor = RGColor(0x000000, 0xe8eaed);
    name.shadowColor = [RGTheme dark] ? nil : [UIColor colorWithWhite:1 alpha:0.8];
    name.shadowOffset = CGSizeMake(0, 1);
    [head addSubview:name];
    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(96, 53, head.bounds.size.width - 110, 18)];
    status.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    status.font = [UIFont systemFontOfSize:14];
    status.backgroundColor = [UIColor clearColor];
    status.textColor = RGColor(0x4c566c, 0x8b96a2);
    [head addSubview:status];
    self.tableView.tableHeaderView = head;
    self.rgAvatar = avatar;
    self.rgName = name;
    self.rgStatus = status;
    [self showHead];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self load];
}

- (void)load {
    __weak RGInfoViewController *weakSelf = self;
    [[RGAPI shared] get:[self path:nil] done:^(NSInteger status, id json, NSString *error) {
        RGInfoViewController *me = weakSelf;
        if (!me) return;
        if (![json isKindOfClass:[NSDictionary class]] || !json[@"kind"]) {
            if (!me.rgInfo) showError(nil, error ?: RGL(@"Couldn't load the info."));
            return;
        }
        me.rgInfo = json;
        [me showHead];
        [me build];
    }];
}

- (void)showHead {
    NSDictionary *i = self.rgInfo;
    NSString *title = RGStr(i[@"title"]).length ? i[@"title"] : RGStr(self.rgChat[@"title"]);
    self.rgName.text = title;
    self.rgStatus.text = RGStr(i[@"status"]);
    NSString *url = i ? RGStr(i[@"photo"]) : RGStr(self.rgChat[@"photo"]);
    NSInteger color = [(i ?: self.rgChat)[@"color"] isKindOfClass:[NSNumber class]] ? [(i ?: self.rgChat)[@"color"] integerValue] : -1;
    BOOL saved = [(i ?: self.rgChat)[@"saved"] boolValue];
    UIImage *pic = [RGImages cachedCircle:url side:64];
    self.rgAvatar.image = pic ?: [RGFormat avatarForTitle:title colorId:color chatId:[self chatId] saved:saved side:64];
    if (url.length && !pic) {
        __weak UIImageView *weakAvatar = self.rgAvatar;
        [RGImages circle:url side:64 done:^(UIImage *image) { if (image) weakAvatar.image = image; }];
    }
}

- (void)photoTapped {
    // 1.6.2: all their pictures, newest first, to swipe through.
    NSString *full = RGStr(self.rgInfo[@"full"]);
    NSString *small = RGStr(self.rgInfo[@"photo"]).length ? RGStr(self.rgInfo[@"photo"]) : RGStr(self.rgChat[@"photo"]);
    if (!full.length && !small.length) return;
    [RGPhotoViewer showPhotosOfChat:[self chatId] fallback:full.length ? @{ @"full": full, @"src": small } : nil from:self];
}

// The rows, from the answer.
- (void)build {
    NSDictionary *i = self.rgInfo;
    BOOL user = [i[@"kind"] isEqual:@"user"];
    BOOL saved = [i[@"saved"] boolValue];
    self.rgMute.on = ![i[@"muted"] boolValue];
    NSMutableArray *sections = [NSMutableArray array];
    NSMutableArray *details = [NSMutableArray array];
    if (user) {
        if (RGStr(i[@"phone"]).length) [details addObject:@{ @"kind": @"field", @"label": RGL(@"phone"), @"value": [@"+" stringByAppendingString:i[@"phone"]], @"act": @"phone" }];
        if (RGStr(i[@"username"]).length) [details addObject:@{ @"kind": @"field", @"label": RGL(@"username"), @"value": [@"@" stringByAppendingString:i[@"username"]], @"act": @"copy" }];
        if (RGStr(i[@"bio"]).length) [details addObject:@{ @"kind": @"field", @"label": RGL(@"bio"), @"value": i[@"bio"] }];
    } else {
        if (RGStr(i[@"description"]).length) [details addObject:@{ @"kind": @"field", @"label": RGL(@"description"), @"value": i[@"description"] }];
        if (RGStr(i[@"link"]).length) [details addObject:@{ @"kind": @"field", @"label": RGL(@"link"), @"value": i[@"link"], @"act": @"link" }];
    }
    if (details.count) [sections addObject:@{ @"rows": details }];

    if (!saved) [sections addObject:@{ @"rows": @[@{ @"kind": @"switch", @"text": RGL(@"Notifications") }] }];
    // The rest of the actions are under "..." in the header.
    self.rgMenuActs = [self menuActions];
    // (A plain picture, no button background, like the chat list's ☰.)
    UIButton *dots = nil;
    if (self.rgMenuActs.count) {
        dots = [UIButton buttonWithType:UIButtonTypeCustom];
        dots.frame = CGRectMake(0, 0, 36, 30);
        dots.showsTouchWhenHighlighted = YES;
        dots.accessibilityLabel = RGL(@"More");
        [dots setImage:[RGInfoViewController dotsImage] forState:UIControlStateNormal];
        [dots addTarget:self action:@selector(menuTapped) forControlEvents:UIControlEventTouchUpInside];
    }
    self.navigationItem.rightBarButtonItem = dots ? [[UIBarButtonItem alloc] initWithCustomView:dots] : nil;

    [sections addObject:@{ @"title": RGL(@"Shared"), @"rows": @[
        @{ @"kind": @"shared", @"text": RGL(@"Photos and Videos"), @"type": @"photos" },
        @{ @"kind": @"shared", @"text": RGL(@"Music"), @"type": @"music" },   // (1.16.0)
        @{ @"kind": @"shared", @"text": RGL(@"Voice Messages"), @"type": @"voice" },
        @{ @"kind": @"shared", @"text": RGL(@"Files"), @"type": @"files" },
        @{ @"kind": @"shared", @"text": RGL(@"Links"), @"type": @"links" } ] }];
    // 1.9.2: the groups and channels shared with this person.
    long common = [i[@"common"] longValue];
    if (common > 0) {
        NSMutableArray *rows = [[sections lastObject][@"rows"] mutableCopy];
        [rows addObject:@{ @"kind": @"common", @"text": RGL(@"Groups"), @"value": [NSString stringWithFormat:@"%ld", common] }];
        [sections replaceObjectAtIndex:sections.count - 1 withObject:@{ @"title": RGL(@"Shared"), @"rows": rows }];
    }

    NSArray *members = RGArr(i[@"memberList"]);
    // 1.10.7: Add Members (where we may), atop the members.
    if ([i[@"canAdd"] boolValue]) [sections addObject:@{ @"rows": @[ @{ @"kind": @"add", @"text": RGL(@"Add Members") } ] }];
    if (members.count) {
        NSMutableArray *rows = [NSMutableArray array];
        for (NSDictionary *m in members) [rows addObject:@{ @"kind": @"member", @"member": m }];
        long total = [i[@"members"] longValue];
        [sections addObject:@{ @"title": total > (long)members.count ? [NSString stringWithFormat:RGL(@"Members (%ld)"), total] : RGL(@"Members"), @"rows": rows }];
    }
    self.rgSections = sections;
    [self.tableView reloadData];
}

// 1.10.7: Add Members' icon, 30 x 24: a plus, then an outlined head
// and shoulders to its right.
+ (UIImage *)addPersonImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 24), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [color setStroke];
    CGContextSetLineWidth(c, 1.8);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextMoveToPoint(c, 5.5, 7); CGContextAddLineToPoint(c, 5.5, 16);
    CGContextMoveToPoint(c, 1, 11.5); CGContextAddLineToPoint(c, 10, 11.5);
    CGContextStrokePath(c);
    CGContextStrokeEllipseInRect(c, CGRectMake(15.5, 2.5, 8, 8));
    UIBezierPath *body = [UIBezierPath bezierPath];
    [body moveToPoint:CGPointMake(12.5, 21.5)];
    [body addCurveToPoint:CGPointMake(19.5, 13.5) controlPoint1:CGPointMake(12.5, 16.5) controlPoint2:CGPointMake(15.5, 13.5)];
    [body addCurveToPoint:CGPointMake(26.5, 21.5) controlPoint1:CGPointMake(23.5, 13.5) controlPoint2:CGPointMake(26.5, 16.5)];
    [body closePath];
    body.lineWidth = 1.8;
    body.lineJoinStyle = kCGLineJoinRound;
    [body stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

#pragma mark - table

- (NSDictionary *)rowAt:(NSIndexPath *)p { return self.rgSections[p.section][@"rows"][p.row]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.rgSections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.rgSections[section][@"rows"] count];
}

- (NSString *)titleOf:(NSInteger)section {
    id t = self.rgSections[section][@"title"];
    return RGStrOrNil(t);
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self titleOf:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self titleOf:section], YES);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = [self rowAt:indexPath];
    if ([r[@"kind"] isEqual:@"field"]) {
        CGSize s = [r[@"value"] sizeWithFont:[UIFont systemFontOfSize:16] constrainedToSize:CGSizeMake(tableView.bounds.size.width - 60, 2000)
            lineBreakMode:NSLineBreakByWordWrapping];
        return MAX(56, ceilf(s.height) + 34);
    }
    if ([r[@"kind"] isEqual:@"member"]) return 52;
    return 44;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = [self rowAt:indexPath];
    NSString *kind = r[@"kind"];
    if ([kind isEqual:@"field"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        // The label small on top, the value under it (several lines).
        cell.textLabel.text = r[@"label"];
        cell.textLabel.font = [UIFont systemFontOfSize:13];
        cell.textLabel.textColor = RGColor(0x5d7392, 0x8b96a2);
        cell.detailTextLabel.text = r[@"value"];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:16];
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.textColor = RGColor(0x000000, 0xe8eaed);
        cell.selectionStyle = r[@"act"] ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        return cell;
    }
    if ([kind isEqual:@"member"]) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"member"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"member"];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
            cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        NSDictionary *m = r[@"member"];
        NSString *name = RGStr(m[@"name"]);
        cell.textLabel.text = name;
        // (1.18.1: a custom title / tag as it is, else the role in words.)
        NSString *role = RGStr(m[@"title"]).length ? m[@"title"]
            : [RGStr(m[@"role"]) isEqualToString:@"owner"] ? RGL(@"owner") : [RGStr(m[@"role"]) isEqualToString:@"admin"] ? RGL(@"admin") : @"";
        NSString *status = RGStr(m[@"status"]);
        cell.detailTextLabel.text = role.length ? [NSString stringWithFormat:@"%@ · %@", status, role] : status;
        cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
        NSString *url = RGStr(m[@"photo"]);
        long long mid = [m[@"id"] longLongValue];
        UIImage *pic = [RGImages cachedCircle:url side:36];
        cell.imageView.image = pic ?: [RGFormat avatarForTitle:name colorId:[m[@"color"] integerValue] chatId:mid saved:NO side:36];
        if (url.length && !pic) {
            __weak UITableViewCell *weakCell = cell;
            [RGImages circle:url side:36 done:^(UIImage *image) {
                UITableViewCell *c = weakCell;
                if (image && c && [c.textLabel.text isEqualToString:name]) c.imageView.image = image;
            }];
        }
        return cell;
    }
    if ([kind isEqual:@"add"]) {
        // 1.10.7: the icon (a plus, then a person) and the words, centered
        // together like the other buttons. (1.18.1: the words are the
        // cell's own label, placed with the icon in RGAddCell's layout:
        // a label of our own, sized before the cell had its font, showed
        // nothing on the 4S.)
        RGAddCell *cell = [[RGAddCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = r[@"text"];
        cell.textLabel.textColor = buttonBlue();
        cell.icon.image = [RGInfoViewController addPersonImage:buttonBlue()];
        return cell;
    }
    if ([kind isEqual:@"common"]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = r[@"text"];
        cell.detailTextLabel.text = r[@"value"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = r[@"text"];
    if ([kind isEqual:@"switch"]) {
        cell.accessoryView = self.rgMute;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([kind isEqual:@"shared"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = [r[@"red"] boolValue] ? buttonRed() : buttonBlue();
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *r = [self rowAt:indexPath];
    NSString *kind = r[@"kind"], *act = r[@"act"];
    if ([kind isEqual:@"shared"]) {
        [self.navigationController pushViewController:[[RGSharedViewController alloc] initWithChat:self.rgChat type:r[@"type"] title:r[@"text"]] animated:YES];
    } else if ([kind isEqual:@"common"]) {
        [self.navigationController pushViewController:[[RGCommonChatsViewController alloc] initWithChat:self.rgChat] animated:YES];
    } else if ([kind isEqual:@"add"]) {
        NSMutableSet *inIt = [NSMutableSet set];
        for (NSDictionary *m in RGArr(self.rgInfo[@"memberList"]))
            if ([m isKindOfClass:[NSDictionary class]]) [inIt addObject:@([m[@"id"] longLongValue])];
        RGCreateViewController *vc = [[RGCreateViewController alloc] initAddingTo:[self.rgChat[@"id"] longLongValue] except:inIt];
        __weak RGInfoViewController *weakSelf = self;
        vc.onAdded = ^{ [weakSelf load]; };
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([kind isEqual:@"member"]) {
        NSDictionary *m = r[@"member"];
        [RGInfoViewController openSender:@{ @"senderId": m[@"id"] ?: @0 } from:self];
    } else if ([act isEqual:@"phone"]) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:RGL(@"Cancel")
            destructiveButtonTitle:nil otherButtonTitles:[RGL(@"Call ") stringByAppendingString:r[@"value"]], RGL(@"Copy"), nil];
        sheet.tag = kSheetPhone;
        [sheet showInView:self.view];
    } else if ([act isEqual:@"copy"]) {
        [UIPasteboard generalPasteboard].string = r[@"value"];
        showError(nil, RGL(@"Copied."));
    } else if ([act isEqual:@"link"]) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:r[@"value"] delegate:self cancelButtonTitle:RGL(@"Cancel")
            destructiveButtonTitle:nil otherButtonTitles:RGL(@"Copy Link"), RGL(@"Share Link"), nil];
        sheet.tag = kSheetLink;
        [sheet showInView:self.view];
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0) return;
    if (sheet.tag == kSheetMenu) {
        if (index < (NSInteger)self.rgMenuActs.count) [self run:self.rgMenuActs[index][@"act"]];
        return;
    }
    if (sheet.tag == kSheetPhone) {
        NSString *phone = [@"+" stringByAppendingString:RGStr(self.rgInfo[@"phone"])];
        if (index == sheet.firstOtherButtonIndex) {
            NSURL *url = [NSURL URLWithString:[@"tel:" stringByAppendingString:phone]];
            if (url) [[UIApplication sharedApplication] openURL:url];
        } else {
            [UIPasteboard generalPasteboard].string = phone;
        }
        return;
    }
    if (sheet.tag == kSheetLeave) { [self leave]; return; }
    if (sheet.tag == kSheetBlock) [self setBlocked:YES];
    else if (sheet.tag == kSheetDelete) [self post:@"/contact/delete" fields:@{}];
    else if (sheet.tag == kSheetLink) {
        if (index == sheet.firstOtherButtonIndex) [UIPasteboard generalPasteboard].string = RGStr(self.rgInfo[@"link"]);
        else [self share];
    }
}

#pragma mark - the "..." menu

// Three dots for the header button, drawn like the list's ☰ (white with
// a dark line above each: RGSidebar burgerImage).
+ (UIImage *)dotsImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 7), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    for (int k = 0; k < 3; k++) {
        [[UIColor colorWithWhite:0 alpha:0.3] setFill];
        CGContextFillEllipseInRect(c, CGRectMake(1 + k * 7.5f, 0, 5, 5));
        [[UIColor whiteColor] setFill];
        CGContextFillEllipseInRect(c, CGRectMake(1 + k * 7.5f, 1, 5, 5));
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// [{ title, act, red }] for the answer shown.
- (NSArray *)menuActions {
    NSDictionary *i = self.rgInfo;
    NSMutableArray *a = [NSMutableArray array];
    // Search Messages (1.4.0) goes right after Send Message.
    NSDictionary *search = @{ @"title": RGL(@"Search Messages"), @"act": @"search" };
    if ([i[@"saved"] boolValue]) { [a addObject:search]; return a; }
    if ([i[@"kind"] isEqual:@"user"]) {
        if ([i[@"deleted"] boolValue]) { [a addObject:search]; return a; }
        [a addObject:@{ @"title": RGL(@"Send Message"), @"act": @"message" }];
        [a addObject:search];
        if ([i[@"self"] boolValue]) return a;
        BOOL isContact = [i[@"contact"] boolValue];
        [a addObject:@{ @"title": isContact ? RGL(@"Edit Contact") : RGL(@"Add to Contacts"), @"act": @"contact" }];
        if ([i[@"canShare"] boolValue]) [a addObject:@{ @"title": RGL(@"Share Contact"), @"act": @"share" }];
        if (isContact) [a addObject:@{ @"title": RGL(@"Delete Contact"), @"act": @"delete" }];
        BOOL blocked = [i[@"blocked"] boolValue];
        [a addObject:@{ @"title": blocked ? RGL(@"Unblock User") : RGL(@"Block User"), @"act": @"block", @"red": @(!blocked) }];
        return a;
    }
    BOOL channel = [i[@"kind"] isEqual:@"channel"];
    // (1.6.3: a channel is viewed, not written to.)
    [a addObject:@{ @"title": [i[@"kind"] isEqual:@"channel"] ? RGL(@"View Channel") : RGL(@"Send Message"), @"act": @"message" }];
    [a addObject:search];
    // 1.18.0: owners and admins manage it.
    if ([i[@"canManage"] boolValue]) [a addObject:@{ @"title": channel ? RGL(@"Manage Channel") : RGL(@"Manage Group"), @"act": @"manage" }];
    if ([i[@"canShare"] boolValue]) [a addObject:@{ @"title": RGL(@"Share Link"), @"act": @"share" }];
    if ([i[@"canJoin"] boolValue]) [a addObject:@{ @"title": channel ? RGL(@"Join Channel") : RGL(@"Join Group"), @"act": @"join" }];
    if ([i[@"canLeave"] boolValue]) [a addObject:@{ @"title": channel ? RGL(@"Leave Channel") : RGL(@"Leave Group"), @"act": @"leave", @"red": @YES }];
    return a;
}

- (void)menuTapped {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    sheet.tag = kSheetMenu;
    for (NSDictionary *m in self.rgMenuActs) {
        NSInteger k = [sheet addButtonWithTitle:m[@"title"]];
        if ([m[@"red"] boolValue]) sheet.destructiveButtonIndex = k;
    }
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    [sheet showInView:self.view];
}

- (void)run:(NSString *)act {
    if ([act isEqual:@"message"]) openChatAt(self, self.rgChat, 0);
    else if ([act isEqual:@"search"]) [self.navigationController pushViewController:[[RGChatSearchViewController alloc] initWithChat:self.rgChat] animated:YES];
    else if ([act isEqual:@"contact"]) [self editContact];
    else if ([act isEqual:@"manage"]) {
        __weak RGInfoViewController *weakSelf = self;
        [self.navigationController pushViewController:[[RGManageViewController alloc] initWithChat:self.rgChat onChanged:^{ [weakSelf load]; }] animated:YES];
    }
    else if ([act isEqual:@"share"]) [self share];
    else if ([act isEqual:@"delete"]) [self confirm:RGL(@"Delete Contact") title:nil tag:kSheetDelete];
    else if ([act isEqual:@"block"]) {
        if ([self.rgInfo[@"blocked"] boolValue]) [self setBlocked:NO];
        else [self confirm:RGL(@"Block User") title:RGL(@"They won't be able to message or call you.") tag:kSheetBlock];
    } else if ([act isEqual:@"join"]) {
        [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/join", [self chatId]] fields:@{} done:^(NSInteger status, id json, NSString *error) {
            if (error || status >= 300) showError(RGL(@"Couldn't join"), error);
            [self load];
        }];
    } else if ([act isEqual:@"leave"]) {
        [self confirm:[self.rgMenuActs.lastObject[@"title"] description] title:nil tag:kSheetLeave];
    }
}

// The second step of something that can't be undone at once.
- (void)confirm:(NSString *)button title:(NSString *)title tag:(NSInteger)tag {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:RGL(@"Cancel") destructiveButtonTitle:button otherButtonTitles:nil];
    sheet.tag = tag;
    // (After the first sheet has gone: two at once confuse iOS 6.)
    dispatch_async(dispatch_get_main_queue(), ^{ [sheet showInView:self.view]; });
}

- (void)leave {
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/leave", [self chatId]] fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error || status >= 300) { showError(nil, error); [self load]; return; }
        // Gone from the list: back to it.
        [self.navigationController popToRootViewControllerAnimated:YES];
    }];
}

#pragma mark - actions

// A POST to /info/...; the info loads again after it.
- (void)post:(NSString *)sub fields:(NSDictionary *)fields {
    if (self.rgBusy) return;
    self.rgBusy = YES;
    __weak RGInfoViewController *weakSelf = self;
    [[RGAPI shared] post:[self path:sub] fields:fields done:^(NSInteger status, id json, NSString *error) {
        RGInfoViewController *me = weakSelf;
        if (!me) return;
        me.rgBusy = NO;
        if (error || status >= 300) showError(nil, error);
        [me load];
    }];
}

- (void)setBlocked:(BOOL)on {
    [self post:@"/block" fields:@{ @"on": on ? @"1" : @"0" }];
}

- (void)muteChanged {
    BOOL mute = !self.rgMute.on;
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/mute", [self chatId]] fields:@{ @"mute": mute ? @"1" : @"0" }
        done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            showError(nil, error);
            self.rgMute.on = mute;
        }
    }];
}

// Add / Edit Contact: first and last name in an alert (iOS 6's two-field
// style, the second field made plain).
- (void)editContact {
    BOOL isContact = [self.rgInfo[@"contact"] boolValue];
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:isContact ? RGL(@"Edit Contact") : RGL(@"Add to Contacts") message:nil delegate:self
        cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Save"), nil];
    alert.alertViewStyle = UIAlertViewStyleLoginAndPasswordInput;
    alert.tag = kAlertContact;
    UITextField *first = [alert textFieldAtIndex:0], *last = [alert textFieldAtIndex:1];
    first.placeholder = RGL(@"First name");
    last.placeholder = RGL(@"Last name");
    last.secureTextEntry = NO;
    first.autocapitalizationType = last.autocapitalizationType = UITextAutocapitalizationTypeWords;
    first.text = RGStr(self.rgInfo[@"first"]);
    last.text = RGStr(self.rgInfo[@"last"]);
    [alert show];
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (alert.tag != kAlertContact || index == alert.cancelButtonIndex) return;
    NSString *first = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
    NSString *last = [[alert textFieldAtIndex:1].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
    if (!first.length) { showError(nil, RGL(@"Enter a first name.")); return; }
    [self post:@"/contact" fields:@{ @"first": first, @"last": last }];
}

// Share Contact / Share Link: a chat picked like Forward's; that chat opens.
- (void)share {
    RGForwardViewController *picker = [[RGForwardViewController alloc] init];
    picker.title = [self.rgInfo[@"kind"] isEqual:@"user"] ? RGL(@"Share Contact") : RGL(@"Share Link");
    __weak RGInfoViewController *weakSelf = self;
    picker.onPick = ^(NSDictionary *target) {
        RGInfoViewController *me = weakSelf;
        if (!me) return;
        [me dismissViewControllerAnimated:YES completion:nil];
        [[RGAPI shared] post:[me path:@"/share"] fields:@{ @"to": target[@"id"] ?: @0 } done:^(NSInteger status, id json, NSString *error) {
            RGInfoViewController *again = weakSelf;
            NSDictionary *chat = [json isKindOfClass:[NSDictionary class]] ? json[@"chat"] : nil;
            if (![chat isKindOfClass:[NSDictionary class]]) { showError(RGL(@"Not shared"), error); return; }
            if (again) openChatAt(again, chat, 0);
        }];
    };
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
}

@end

#pragma mark - shared media

static const CGFloat kGridGap = 2;
static const NSInteger kGridColumns = 4;

#pragma mark - Chats in common (1.9.2)

// The groups and channels shared with a person (/api/v1/chat/:id/common),
// 50 at a time; a tap opens the chat.
@interface RGCommonChatsViewController ()
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSMutableArray *rgChats;
@property (nonatomic, assign) long long rgNext;
@property (nonatomic, assign) BOOL rgLoading, rgLoaded;
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
@end

@implementation RGCommonChatsViewController

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChat = chat;
        _rgChats = [NSMutableArray array];
        self.title = RGL(@"Groups");
    }
    return self;
}

- (void)dealloc {
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.rowHeight = 56;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
        [RGTheme dark] ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray];
    spin.frame = CGRectMake(0, 0, self.view.bounds.size.width, 50);
    spin.hidesWhenStopped = YES;
    self.tableView.tableFooterView = spin;
    self.rgSpinner = spin;
    [self loadMore];
}

- (void)loadMore {
    if (self.rgLoading || (self.rgLoaded && !self.rgNext)) return;
    self.rgLoading = YES;
    [self.rgSpinner startAnimating];
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/common%@", [self.rgChat[@"id"] longLongValue],
        self.rgNext ? [NSString stringWithFormat:@"?from=%lld", self.rgNext] : @""];
    __weak RGCommonChatsViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGCommonChatsViewController *me = weakSelf;
        if (!me) return;
        me.rgLoading = NO;
        [me.rgSpinner stopAnimating];
        NSArray *chats = [json isKindOfClass:[NSDictionary class]] && [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : nil;
        if (!chats) {
            if (!me.rgLoaded) showError(nil, error ?: RGL(@"Couldn't load them."));
            return;
        }
        me.rgLoaded = YES;
        me.rgNext = [json[@"next"] longLongValue];
        for (id c in chats) if ([c isKindOfClass:[NSDictionary class]]) [me.rgChats addObject:c];
        [me.tableView reloadData];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgChats.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"common"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"common"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
        cell.textLabel.backgroundColor = cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
        cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
    }
    NSDictionary *c = self.rgChats[indexPath.row];
    NSString *title = RGStr(c[@"title"]);
    cell.textLabel.text = title;
    cell.detailTextLabel.text = RGStr(c[@"status"]);
    NSString *url = RGStr(c[@"photo"]);
    long long cid = [c[@"id"] longLongValue];
    UIImage *pic = [RGImages cachedCircle:url side:40];
    cell.imageView.image = pic ?: [RGFormat avatarForTitle:title colorId:[c[@"color"] integerValue] chatId:cid saved:NO side:40];
    if (url.length && !pic) {
        __weak UITableViewCell *weakCell = cell;
        [RGImages circle:url side:40 done:^(UIImage *image) {
            UITableViewCell *x = weakCell;
            if (image && x && [x.textLabel.text isEqualToString:title]) x.imageView.image = image;
        }];
    }
    // (More near the end.)
    if (indexPath.row + 10 >= (NSInteger)self.rgChats.count) [self loadMore];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.navigationController pushViewController:[RGChatViewController screenFor:self.rgChats[indexPath.row]] animated:YES];
}

@end

@interface RGSharedViewController () <UIActionSheetDelegate>
@property (nonatomic, strong) NSDictionary *rgChat;
// 1.10.6: the viewer's hold sheet (Save Image / Go to Message), and
// selecting (a hold starts it): ids, the toolbar's Save.
@property (nonatomic, weak) RGPhotoViewer *rgHeldViewer;
@property (nonatomic, strong) NSDictionary *rgHeldItem;
@property (nonatomic, strong) UIImage *rgHeldImage;
@property (nonatomic, assign) BOOL rgSelecting, rgBusy;
@property (nonatomic, strong) NSMutableOrderedSet *rgSelected;
// 1.16.1: Select like the chat's: ✕ + count, Save / Delete / Show in
// Chat icons (hidden when they can't be used), Forward at the bottom.
@property (nonatomic, strong) UIView *rgSelHead, *rgSelTools;
@property (nonatomic, strong) UILabel *rgSelCount;
@property (nonatomic, strong) UIButton *rgSelSave, *rgSelDelete, *rgSelShow, *rgSelForward;
@property (nonatomic, copy) NSString *rgPlayingKey;   // (1.16.1: the row playing, for the blue)
@property (nonatomic, copy) NSString *rgType;
@property (nonatomic, strong) NSMutableArray *rgItems;   // messages (links: one row per link)
@property (nonatomic, assign) long long rgNext;
@property (nonatomic, assign) BOOL rgLoading, rgLoaded;
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
@end

@implementation RGSharedViewController

- (id)initWithChat:(NSDictionary *)chat type:(NSString *)type title:(NSString *)title {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChat = chat;
        _rgType = [type copy];
        _rgItems = [NSMutableArray array];
        self.title = title;
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (BOOL)grid { return [self.rgType isEqualToString:@"photos"]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    if ([self grid]) self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
        [RGTheme dark] ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray];
    spin.frame = CGRectMake(0, 0, self.view.bounds.size.width, 50);
    spin.hidesWhenStopped = YES;
    self.tableView.tableFooterView = spin;
    self.rgSpinner = spin;
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    [self.tableView addGestureRecognizer:hold];
    if ([self.rgType isEqualToString:@"voice"] || [self.rgType isEqualToString:@"music"])
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mediaChanged) name:RGMediaChanged object:nil];
    [self loadMore];
}

// (1.16.1) What plays changed: the rows' blue follows it.
- (void)mediaChanged {
    NSString *key = [RGMedia keyOf:[RGMedia shared].currentMedia] ?: @"";
    if ([key isEqualToString:self.rgPlayingKey ?: @""]) return;
    self.rgPlayingKey = key;
    [self.tableView reloadRowsAtIndexPaths:self.tableView.indexPathsForVisibleRows withRowAnimation:UITableViewRowAnimationNone];
}

- (void)loadMore {
    if (self.rgLoading || (self.rgLoaded && !self.rgNext)) return;
    self.rgLoading = YES;
    [self.rgSpinner startAnimating];
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/info/%@%@", [self.rgChat[@"id"] longLongValue], self.rgType,
        self.rgNext ? [NSString stringWithFormat:@"?from=%lld", self.rgNext] : @""];
    __weak RGSharedViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGSharedViewController *me = weakSelf;
        if (!me) return;
        me.rgLoading = NO;
        [me.rgSpinner stopAnimating];
        NSArray *items = [json isKindOfClass:[NSDictionary class]] && [json[@"items"] isKindOfClass:[NSArray class]] ? json[@"items"] : nil;
        if (!items) {
            if (!me.rgLoaded) showError(nil, error ?: RGL(@"Couldn't load them."));
            return;
        }
        me.rgLoaded = YES;
        me.rgNext = [json[@"next"] longLongValue];
        for (NSDictionary *m in items) {
            if ([me.rgType isEqualToString:@"links"]) {
                for (NSDictionary *l in (RGArr(m[@"links"])))
                    [me.rgItems addObject:@{ @"msg": m, @"link": l }];
            } else if (![me grid] || [m[@"photo"] isKindOfClass:[NSDictionary class]]) {
                [me.rgItems addObject:@{ @"msg": m }];
            }
        }
        if (!me.rgItems.count) [me showEmpty];
        [me.tableView reloadData];
    }];
}

- (void)showEmpty {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 80)];
    l.text = RGL(@"Nothing here yet.");
    l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:15];
    l.textColor = RGColor(0x6d7884, 0x8b96a2);
    l.backgroundColor = [UIColor clearColor];
    self.tableView.tableFooterView = l;
}

- (void)scrollViewDidScroll:(UIScrollView *)s {
    if (s.contentOffset.y + s.bounds.size.height > s.contentSize.height - 600) [self loadMore];
}

- (CGFloat)tileSide {
    return floorf((self.tableView.bounds.size.width - kGridGap * (kGridColumns - 1)) / kGridColumns);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self grid]) return (self.rgItems.count + kGridColumns - 1) / kGridColumns;
    return self.rgItems.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self grid] ? [self tileSide] + kGridGap : 58;
}

- (NSString *)byLine:(NSDictionary *)m {
    NSString *who = RGStr(m[@"sender"]);
    NSString *when = [RGFormat listTime:[m[@"date"] doubleValue]];
    return who.length ? [NSString stringWithFormat:@"%@ · %@", who, when] : when;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self grid]) return [self gridCell:indexPath.row];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"row"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
    }
    cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
    cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
    NSDictionary *item = self.rgItems[indexPath.row];
    NSDictionary *m = item[@"msg"];
    NSDictionary *media = RGDict(m[@"media"]);
    if (item[@"link"]) {
        cell.textLabel.text = RGStr(item[@"link"][@"label"]);
        cell.textLabel.textColor = RGColor(0x2a74c4, 0x8fc1f2);
    } else if ([self.rgType isEqualToString:@"music"]) {
        // (1.16.0) The song and artist; a tap plays it (the one playing in blue).
        NSString *song = RGStr(media[@"song"]).length ? media[@"song"] : (RGStr(media[@"title"]).length ? media[@"title"] : RGL(@"Unknown Track"));
        NSString *artist = RGStr(media[@"artist"]);
        cell.textLabel.text = artist.length ? [NSString stringWithFormat:@"%@ – %@", artist, song] : song;
        if (media && [[RGMedia shared] isCurrent:media]) cell.textLabel.textColor = RGColor(0x2a74c4, 0x8fc1f2);
    } else if ([self.rgType isEqualToString:@"voice"]) {
        long d = [media[@"duration"] longValue];
        cell.textLabel.text = [NSString stringWithFormat:[media[@"kind"] isEqual:@"note"] ? RGL(@"Video message · %ld:%02ld") : RGL(@"Voice message · %ld:%02ld"), d / 60, d % 60];
        if (media && [[RGMedia shared] isCurrent:media]) cell.textLabel.textColor = RGColor(0x2a74c4, 0x8fc1f2);
    } else {
        NSString *name = RGStr(media[@"name"]);
        cell.textLabel.text = name.length ? name : (RGStr(m[@"text"]).length ? m[@"text"] : RGL(@"File"));
    }
    cell.detailTextLabel.text = [self byLine:m];
    // (1.21.1) Files: their preview, else the extension's page. (1.21.2)
    // Music and voice: a round play button, on the song's cover or the
    // video message's preview when there is one (like Telegram's lists).
    BOOL files = [self.rgType isEqualToString:@"files"];
    BOOL round = [self.rgType isEqualToString:@"music"] || [self.rgType isEqualToString:@"voice"];
    cell.accessibilityValue = [m[@"id"] description];
    NSDictionary *pic = RGDict(media[@"pic"]);
    if ([media[@"kind"] isEqual:@"note"]) {
        NSDictionary *p = RGDict(m[@"photo"]);
        pic = @{ @"src": RGStr(p[@"src"]), @"mini": RGStr(p[@"mini"]) };
    }
    cell.imageView.image = media && files ? [self pictureOf:media pic:pic round:NO cell:cell]
        : media && round ? [self pictureOf:media pic:pic round:YES cell:cell] : nil;
    return cell;
}

// A row's picture: kept, else the blur (or the drawn stand-in) now and
// the picture once it comes. round: the play button on it.
- (UIImage *)pictureOf:(NSDictionary *)media pic:(NSDictionary *)pic round:(BOOL)round cell:(UITableViewCell *)cell {
    NSString *src = RGStr(pic[@"src"]);
    CGSize size = CGSizeMake(40, 40);
    UIEdgeInsets corners = round ? UIEdgeInsetsMake(20, 20, 20, 20) : UIEdgeInsetsMake(6, 6, 6, 6);
    UIImage *stand = round ? [RGSharedViewController playOn:nil] : [RGFiles fileTile:RGStr(media[@"ext"]) side:40];
    if (!src.length) return stand;
    UIImage *have = round ? [RGImages cachedCircle:src side:40] : [RGImages cachedPhoto:src size:size corners:corners];
    if (have) return round ? [RGSharedViewController playOn:have] : have;
    __weak UITableViewCell *weakCell = cell;
    NSString *mid = cell.accessibilityValue;
    RGImageDone done = ^(UIImage *image) {
        UITableViewCell *c = weakCell;
        if (!image || !c || ![c.accessibilityValue isEqualToString:mid]) return;
        c.imageView.image = round ? [RGSharedViewController playOn:image] : image;
    };
    if (round) [RGImages circle:src side:40 done:done];
    else [RGImages photo:src size:size corners:corners done:done];
    NSString *mini = RGStr(pic[@"mini"]);
    UIImage *blur = mini.length ? [RGImages mini:mini size:size corners:corners] : nil;
    return blur ? (round ? [RGSharedViewController playOn:blur] : blur) : stand;
}

// (1.21.2) A round play button: on a picture (darkened under the
// triangle), else in the app's blue.
+ (UIImage *)playOn:(UIImage *)picture {
    static NSCache *plain;
    if (!plain) plain = [[NSCache alloc] init];
    NSNumber *key = @(RGThemeIndex);   // (the app color's too)
    if (!picture && [plain objectForKey:key]) return [plain objectForKey:key];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect box = CGRectMake(0, 0, 40, 40);
    [[UIBezierPath bezierPathWithOvalInRect:box] addClip];
    if (picture) {
        [picture drawInRect:box];
        [[UIColor colorWithWhite:0 alpha:0.35f] setFill];
    } else {
        [RGColor(0x3a8bd6, 0x4a8fd0) setFill];
    }
    CGContextFillRect(c, box);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(15, 11)];
    [p addLineToPoint:CGPointMake(30, 20)];
    [p addLineToPoint:CGPointMake(15, 29)];
    [p closePath];
    [[UIColor whiteColor] setFill];
    [p fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (!picture) [plain setObject:image forKey:key];
    return image;
}

// A row of the grid: up to 4 tiles (photos, videos with their length).
- (UITableViewCell *)gridCell:(NSInteger)row {
    UITableViewCell *cell = [self.tableView dequeueReusableCellWithIdentifier:@"grid"];
    CGFloat side = [self tileSide];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"grid"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
        for (NSInteger k = 0; k < kGridColumns; k++) {
            UIImageView *tile = [[UIImageView alloc] initWithFrame:CGRectMake(k * (side + kGridGap), 0, side, side)];
            tile.tag = 10 + k;
            tile.userInteractionEnabled = YES;
            [tile addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tileTapped:)]];
            UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(0, side - 18, side - 4, 16)];
            badge.tag = 5;
            badge.textAlignment = NSTextAlignmentRight;
            badge.font = [UIFont boldSystemFontOfSize:11];
            badge.textColor = [UIColor whiteColor];
            badge.shadowColor = [UIColor colorWithWhite:0 alpha:0.7];
            badge.shadowOffset = CGSizeMake(0, 1);
            badge.backgroundColor = [UIColor clearColor];
            [tile addSubview:badge];
            [cell.contentView addSubview:tile];
        }
    }
    for (NSInteger k = 0; k < kGridColumns; k++) {
        UIImageView *tile = (UIImageView *)[cell.contentView viewWithTag:10 + k];
        NSInteger index = row * kGridColumns + k;
        tile.hidden = index >= (NSInteger)self.rgItems.count;
        if (tile.hidden) continue;
        NSDictionary *m = self.rgItems[index][@"msg"];
        NSDictionary *p = m[@"photo"];
        tile.accessibilityValue = [m[@"id"] description];
        UILabel *badge = (UILabel *)[tile viewWithTag:5];
        badge.text = [p[@"label"] isKindOfClass:[NSString class]] ? p[@"label"] : ([p[@"video"] boolValue] ? RGL(@"Video") : @"");
        NSString *src = RGStr(p[@"src"]);
        CGSize size = CGSizeMake(side, side);
        UIImage *have = [RGImages cachedPhoto:src size:size corners:UIEdgeInsetsZero];
        tile.image = have ?: [RGImages mini:RGStr(p[@"mini"]) size:size corners:UIEdgeInsetsZero];
        if (!have && src.length) {
            __weak UIImageView *weakTile = tile;
            NSString *mid = tile.accessibilityValue;
            [RGImages photo:src size:size corners:UIEdgeInsetsZero done:^(UIImage *image) {
                UIImageView *t = weakTile;
                if (image && t && [t.accessibilityValue isEqualToString:mid]) t.image = image;
            }];
        }
    }
    return cell;
}

- (NSDictionary *)itemWithId:(long long)mid {
    for (NSDictionary *item in self.rgItems) if ([item[@"msg"][@"id"] longLongValue] == mid) return item;
    return nil;
}

// A photo opens the viewer (swiping through the chat's photos); a video
// opens the chat at it, where it plays.
- (void)tileTapped:(UITapGestureRecognizer *)tap {
    UIImageView *tile = (UIImageView *)tap.view;
    NSDictionary *m = [self itemWithId:[tile.accessibilityValue longLongValue]][@"msg"];
    if (!m) return;
    if (self.rgSelecting) { [self toggle:[m[@"id"] longLongValue]]; return; }
    NSDictionary *p = m[@"photo"];
    if ([p[@"video"] boolValue] || [p[@"media"] isKindOfClass:[NSDictionary class]]) {
        openChatAt(self, self.rgChat, [m[@"id"] longLongValue]);
        return;
    }
    NSString *full = RGStr(p[@"full"]).length ? p[@"full"] : RGStr(p[@"src"]);
    RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithChat:[self.rgChat[@"id"] longLongValue] msg:[m[@"id"] longLongValue]
        full:full placeholder:tile.image];
    __weak RGSharedViewController *weakSelf = self;
    viewer.onHold = ^(RGPhotoViewer *v, NSDictionary *item, UIImage *image) {
        // Holding a photo (1.10.6): Save Image / Go to Message / Cancel.
        RGSharedViewController *me = weakSelf;
        if (!me || ![item[@"id"] longLongValue]) return;
        me.rgHeldViewer = v;
        me.rgHeldItem = item;
        me.rgHeldImage = image;
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:me cancelButtonTitle:nil destructiveButtonTitle:nil
            otherButtonTitles:RGL(@"Save Image"), RGL(@"Go to Message"), nil];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        sheet.tag = 1;
        [sheet showInView:v.view];
    };
    [self presentViewController:viewer animated:YES completion:nil];
}

// Links open in Safari; voice messages and files open the chat at them.
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self grid]) return;
    NSDictionary *item = self.rgItems[indexPath.row];
    if (self.rgSelecting) { [self toggle:[item[@"msg"][@"id"] longLongValue]]; return; }
    if (item[@"link"]) {
        if ([RGLinks isTelegramLink:RGStr(item[@"link"][@"url"])]) { [RGLinks open:item[@"link"][@"url"] in:self.navigationController]; return; }
        NSURL *url = [NSURL URLWithString:RGStr(item[@"link"][@"url"])];
        NSString *scheme = url.scheme.lowercaseString;
        if (url && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) [[UIApplication sharedApplication] openURL:url];
        return;
    }
    NSDictionary *media = [item[@"msg"][@"media"] isKindOfClass:[NSDictionary class]] ? item[@"msg"][@"media"] : nil;
    if ([self.rgType isEqualToString:@"music"] && [media[@"kind"] isEqual:@"audio"]) {
        [[RGMedia shared] toggle:media];
        return;
    }
    // (1.21.1) A picture sent as a file: the photo viewer.
    RGPhotoViewer *pictures = [media[@"kind"] isEqual:@"file"] ? [RGPhotoViewer imageFileViewer:media] : nil;
    if (pictures) { [self presentViewController:pictures animated:YES completion:nil]; return; }
    if ([self.rgType isEqualToString:@"voice"] && ([media[@"kind"] isEqual:@"voice"] || [media[@"kind"] isEqual:@"note"])) {
        // (1.16.1) Plays here; the newer ones (above it) follow.
        RGMedia *rm = [RGMedia shared];
        if (![rm isCurrent:media]) {
            NSMutableArray *next = [NSMutableArray array];
            for (NSInteger i = indexPath.row - 1; i >= 0; i--) {
                NSDictionary *o = self.rgItems[i][@"msg"][@"media"];
                if ([o isKindOfClass:[NSDictionary class]] && ([o[@"kind"] isEqual:@"voice"] || [o[@"kind"] isEqual:@"note"])) [next addObject:o];
            }
            [rm stopAudio];
            rm.upNext = next;
        }
        [rm toggle:media];
        return;
    }
    openChatAt(self, self.rgChat, [item[@"msg"][@"id"] longLongValue]);
}

// Holding an item (1.10.6) starts selecting with it (Delete / Save /
// Forward below); while selecting, it picks it.
- (void)held:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan) return;
    CGPoint at = [hold locationInView:self.tableView];
    NSIndexPath *p = [self.tableView indexPathForRowAtPoint:at];
    if (!p) return;
    NSInteger index = p.row;
    if ([self grid]) {
        NSInteger column = MIN((NSInteger)(at.x / ([self tileSide] + kGridGap)), kGridColumns - 1);
        index = p.row * kGridColumns + column;
    }
    if (index < 0 || index >= (NSInteger)self.rgItems.count) return;
    long long mid = [self.rgItems[index][@"msg"][@"id"] longLongValue];
    if (!self.rgSelecting) [self startSelecting];
    if (![self.rgSelected containsObject:@(mid)]) [self toggle:mid];
}

- (void)makeSelectViews {
    if (self.rgSelHead) return;
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 160, 44)];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(0, 0, 36, 44);
    [close setImage:[RGFormat selectIcon:@"close" color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [close addTarget:self action:@selector(endSelecting) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:close];
    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(40, 11, 120, 22)];
    count.font = [UIFont boldSystemFontOfSize:17];
    count.textColor = [UIColor whiteColor];
    count.shadowColor = [UIColor colorWithWhite:0 alpha:0.4];
    count.shadowOffset = CGSizeMake(0, -1);
    count.backgroundColor = [UIColor clearColor];
    count.adjustsFontSizeToFitWidth = YES;
    count.minimumScaleFactor = 0.7;
    [head addSubview:count];
    self.rgSelHead = head;
    self.rgSelCount = count;
    UIView *tools = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 120, 44)];
    self.rgSelSave = [self toolButton:@"save" color:[UIColor whiteColor] action:@selector(saveSelected)];
    self.rgSelDelete = [self toolButton:@"delete" color:[RGFormat hex:0xff5c5c] action:@selector(deleteSelected)];
    self.rgSelShow = [self toolButton:@"eye" color:[UIColor whiteColor] action:@selector(showSelected)];
    for (UIButton *b in @[self.rgSelSave, self.rgSelDelete, self.rgSelShow]) [tools addSubview:b];
    self.rgSelTools = tools;
}

// (1.16.1: a new button each time: one custom view put in a second bar
// item went missing the next time.)
- (UIButton *)newForwardButton {
    UIButton *fwd = [RGFormat selectBarButton:RGL(@"Forward") icon:@"forward" right:YES];
    fwd.frame = CGRectMake(0, 0, 130, 44);
    [fwd addTarget:self action:@selector(forwardSelected) forControlEvents:UIControlEventTouchUpInside];
    return fwd;
}

- (UIButton *)toolButton:(NSString *)icon color:(UIColor *)color action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, 40, 44);
    [b setImage:[RGFormat selectIcon:icon color:color] forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// (The bottom bar: the chat's select bar's look while selecting.)
- (void)styleToolbar:(BOOL)selecting {
    UIToolbar *bar = self.navigationController.toolbar;
    [bar setBackgroundImage:selecting ? [RGFormat composeBarImage:44] : nil forToolbarPosition:0 barMetrics:UIBarMetricsDefault];   // (0 = Any: the SDK names it after iOS 7)
}

- (void)startSelecting {
    self.rgSelecting = YES;
    self.rgSelected = [NSMutableOrderedSet orderedSet];
    [self makeSelectViews];
    [self.navigationItem setHidesBackButton:YES animated:NO];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.rgSelHead];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.rgSelTools];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL];
    self.rgSelForward = [self newForwardButton];
    UIBarButtonItem *fwd = [[UIBarButtonItem alloc] initWithCustomView:self.rgSelForward];
    self.toolbarItems = @[flex, fwd];
    [self styleToolbar:YES];
    [self.navigationController setToolbarHidden:NO animated:YES];
    [self updateSelection];
}

- (void)endSelecting {
    if (!self.rgSelecting) return;
    self.rgSelecting = NO;
    [self.rgSelected removeAllObjects];
    self.navigationItem.leftBarButtonItem = nil;
    self.navigationItem.rightBarButtonItem = nil;
    [self.navigationItem setHidesBackButton:NO animated:NO];
    [self.navigationController setToolbarHidden:YES animated:YES];
    [self updateSelection];
}

// Show in Chat (one selected): the chat at it.
- (void)showSelected {
    if (self.rgSelected.count != 1) return;
    long long mid = [self.rgSelected[0] longLongValue];
    [self endSelecting];
    openChatAt(self, self.rgChat, mid);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
    [self styleToolbar:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.rgSelecting) { [self styleToolbar:YES]; [self.navigationController setToolbarHidden:NO animated:animated]; }
    [self.tableView reloadData];
}

- (void)toggle:(long long)mid {
    if (!mid) return;
    if ([self.rgSelected containsObject:@(mid)]) [self.rgSelected removeObject:@(mid)];
    else if (self.rgSelected.count >= 100) { showError(nil, RGL(@"You can select up to 100 items.")); return; }
    else [self.rgSelected addObject:@(mid)];
    // (1.16.1: nothing left selected ends it, like the chat's.)
    if (!self.rgSelected.count) { [self endSelecting]; return; }
    [self updateSelection];
}

- (void)updateSelection {
    NSUInteger n = self.rgSelected.count;
    // (No title while selecting: it ran under the count and the icons.)
    self.navigationItem.titleView = self.rgSelecting ? [[UIView alloc] initWithFrame:CGRectZero] : nil;
    self.rgSelCount.text = !n ? RGL(@"Select Items") : RGPlural(n, @"%ld Selected", @"%ld Selected");
    // (Only what can be used shows: no Save for links, Show in Chat for one.)
    NSMutableArray *shown = [NSMutableArray array];
    if (n && ![self.rgType isEqualToString:@"links"] && [self selectedSaveItems].count) [shown addObject:self.rgSelSave];
    if (n) [shown addObject:self.rgSelDelete];
    if (n == 1) [shown addObject:self.rgSelShow];
    for (UIButton *b in @[self.rgSelSave, self.rgSelDelete, self.rgSelShow]) b.hidden = ![shown containsObject:b];
    CGFloat x = self.rgSelTools.bounds.size.width;
    for (UIButton *b in [shown reverseObjectEnumerator]) { x -= 40; b.frame = CGRectMake(x, 0, 40, 44); }
    self.rgSelForward.hidden = n == 0;
    // (The ticks: on the visible rows; new ones get theirs as they're made.)
    for (UITableViewCell *cell in self.tableView.visibleCells) [self showTicks:cell];
}

// A tile's or row's tick while selecting.
- (void)showTicks:(UITableViewCell *)cell {
    if ([self grid]) {
        for (NSInteger k = 0; k < kGridColumns; k++) {
            UIImageView *tile = (UIImageView *)[cell.contentView viewWithTag:10 + k];
            // (1.16.1) The chat's circles: on every tile while selecting,
            // ticked on the chosen ones.
            UIImageView *tick = (UIImageView *)[tile viewWithTag:6];
            BOOL show = self.rgSelecting && !tile.hidden;
            if (show && !tick) {
                tick = [[UIImageView alloc] initWithFrame:CGRectMake(tile.bounds.size.width - 24, 4, 20, 20)];
                tick.tag = 6;
                tick.userInteractionEnabled = NO;
                [tile addSubview:tick];
            }
            tick.hidden = !show;
            if (show) tick.image = [RGMessageCell checkImage:[self.rgSelected containsObject:@([tile.accessibilityValue longLongValue])] small:YES];
        }
        return;
    }
    NSIndexPath *p = [self.tableView indexPathForCell:cell];
    long long mid = p && p.row < (NSInteger)self.rgItems.count ? [self.rgItems[p.row][@"msg"][@"id"] longLongValue] : 0;
    // (1.21.2: the chat's round check, not iOS's checkmark)
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (!self.rgSelecting) { cell.accessoryView = nil; return; }
    UIImageView *tick = [cell.accessoryView isKindOfClass:[UIImageView class]] ? (UIImageView *)cell.accessoryView : nil;
    if (!tick) cell.accessoryView = tick = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
    tick.image = [RGMessageCell checkImage:[self.rgSelected containsObject:@(mid)] small:NO];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    [self showTicks:cell];
}

- (NSString *)selectedIds {
    return [[self.rgSelected.array sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
}

// Photos and videos of everything selected (nothing when one has none).
- (NSArray *)selectedSaveItems {
    NSMutableArray *items = [NSMutableArray array];
    for (NSNumber *n in [self.rgSelected.array sortedArrayUsingSelector:@selector(compare:)]) {
        NSArray *one = [RGSaver itemsWithFilesOf:[self itemWithId:[n longLongValue]][@"msg"] ?: @{}];
        if (!one.count) return nil;
        [items addObjectsFromArray:one];
    }
    return items;
}

- (void)saveSelected {
    NSArray *items = [self selectedSaveItems];
    if (!items.count) return;
    [RGSaver save:items];
    [self endSelecting];
}

- (void)forwardSelected {
    NSUInteger n = self.rgSelected.count;
    if (!n || self.rgBusy) return;
    NSString *ids = [self selectedIds];
    long long from = [self.rgChat[@"id"] longLongValue];
    self.rgBusy = YES;
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/props?ids=%@", from, ids] done:^(NSInteger status, id json, NSString *error) {
        self.rgBusy = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) { showError(nil, error ?: RGL(@"Couldn't reach the server. Try again.")); return; }
        if (![json[@"forward"] boolValue]) { showError(nil, n == 1 ? RGL(@"This message can't be forwarded.") : RGL(@"Some of these messages can't be forwarded.")); return; }
        NSString *line = RGPlural(n, @"%ld message", @"%ld messages");
        RGForwardViewController *picker = [[RGForwardViewController alloc] init];
        __weak UINavigationController *weakNav = self.navigationController;
        picker.onPick = ^(NSDictionary *chat) {
            UINavigationController *nav = weakNav;
            RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
            [target startForwardFrom:from ids:ids line:line];
            [nav dismissViewControllerAnimated:YES completion:nil];
            NSArray *stack = nav.viewControllers.count ? @[nav.viewControllers[0], target] : @[target];
            [nav setViewControllers:stack animated:YES];
        };
        [self endSelecting];
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
    }];
}

- (void)deleteSelected {
    NSUInteger n = self.rgSelected.count;
    if (!n || self.rgBusy) return;
    self.rgBusy = YES;
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/props?ids=%@", [self.rgChat[@"id"] longLongValue], [self selectedIds]] done:^(NSInteger status, id json, NSString *error) {
        self.rgBusy = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) { showError(nil, error ?: RGL(@"Couldn't reach the server. Try again.")); return; }
        BOOL all = [json[@"deleteForAll"] boolValue], me = [json[@"deleteForMe"] boolValue];
        if (!all && !me) { showError(nil, n == 1 ? RGL(@"This message can't be deleted.") : RGL(@"Some of these messages can't be deleted.")); return; }
        NSString *title = RGPlural(n, @"Delete %ld message?", @"Delete %ld messages?");
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = 2;
        if (all) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete for everyone")];
        if (me) {
            NSInteger i = [sheet addButtonWithTitle:RGL(@"Delete for me")];
            if (!all) sheet.destructiveButtonIndex = i;
        }
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showFromToolbar:self.navigationController.toolbar];
    }];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    if (sheet.tag == 1) {
        RGPhotoViewer *v = self.rgHeldViewer;
        NSDictionary *item = self.rgHeldItem;
        if ([title isEqualToString:RGL(@"Save Image")]) {
            NSString *full = RGStr(item[@"full"]);
            [RGSaver save:@[full.length ? @{ @"full": full } : self.rgHeldImage ? @{ @"image": self.rgHeldImage } : @{}]];
        } else {
            long long at = [item[@"id"] longLongValue];
            [v close];
            __weak RGSharedViewController *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                RGSharedViewController *me = weakSelf;
                if (me) openChatAt(me, me.rgChat, at);
            });
        }
        return;
    }
    // Delete (for everyone / for me), then the rows go.
    BOOL forAll = [title isEqualToString:RGL(@"Delete for everyone")];
    NSString *ids = [self selectedIds];
    NSDictionary *fields = @{ @"ids": ids, @"revoke": forAll ? @"1" : @"0" };
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/delete", [self.rgChat[@"id"] longLongValue]] fields:fields
        done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) { showError(nil, error ?: RGL(@"Couldn't delete them.")); return; }
        NSSet *gone = [NSSet setWithArray:self.rgSelected.array];
        NSMutableArray *left = [NSMutableArray array];
        for (NSDictionary *item in self.rgItems) if (![gone containsObject:@([item[@"msg"][@"id"] longLongValue])]) [left addObject:item];
        self.rgItems = left;
        [self endSelecting];
        [self.tableView reloadData];
        if (!left.count) [self showEmpty];
    }];
}

@end


#pragma mark - search in a chat (1.4.0)

@interface RGChatSearchViewController ()
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) UISearchBar *rgSearchBar;
@property (nonatomic, strong) NSMutableArray *rgResults;   // { id, date, who, text, out }
@property (nonatomic, copy) NSString *rgQuery;              // what the results are for
@property (nonatomic, assign) NSInteger rgTotal, rgSeq;
@property (nonatomic, assign) long long rgNext;
@property (nonatomic, assign) BOOL rgLoading;
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
@property (nonatomic, strong) UILabel *rgNote;              // No matches / the error
@property (nonatomic, copy) NSString *rgStart;              // 1.22.0: the query it opened with
@property (nonatomic, strong) UISegmentedControl *rgScopes; // This Chat / All Chats / Public Posts
@property (nonatomic, assign) NSInteger rgScope;            // 0 / 1 / 2 (shown only for a hashtag)
@property (nonatomic, copy) NSString *rgOffset;             // all chats' / public posts' next page
@end

@implementation RGChatSearchViewController

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChat = chat;
        _rgResults = [NSMutableArray array];
        self.title = RGL(@"Search");
    }
    return self;
}

- (id)initWithChat:(NSDictionary *)chat query:(NSString *)query {
    if ((self = [self initWithChat:chat])) _rgStart = [query copy];
    return self;
}

// (1.22.0) A hashtag or cashtag, as Telegram makes them: the server's isTag.
+ (BOOL)isTag:(NSString *)q {
    if (q.length < 2 || q.length > 65) return NO;
    unichar c = [q characterAtIndex:0];
    if (c != '#' && c != '$') return NO;
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@" \t\n#$@"];
    return [[q substringFromIndex:1] rangeOfCharacterFromSet:bad].location == NSNotFound;
}

// The scopes under the box while the query is a tag (the header grows).
- (void)showScopes {
    BOOL on = [RGChatSearchViewController isTag:[self trimmed]];
    if (!on) self.rgScope = 0;
    UIView *head = self.tableView.tableHeaderView;
    CGFloat h = on ? 44 + 40 : 44;
    if (head.frame.size.height == h) return;
    CGRect f = head.frame;
    f.size.height = h;
    head.frame = f;
    self.rgScopes.hidden = !on;
    self.rgScopes.selectedSegmentIndex = self.rgScope;
    self.tableView.tableHeaderView = head;   // (set again: the table takes the new height)
}

- (void)scopeChanged:(UISegmentedControl *)control {
    self.rgScope = control.selectedSegmentIndex;
    [self.rgSearchBar resignFirstResponder];
    [self search];
}

- (void)dealloc {
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
    self.rgSearchBar.delegate = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.rowHeight = 58;
    UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    bar.placeholder = RGL(@"Search messages");
    bar.delegate = self;
    bar.autocorrectionType = UITextAutocorrectionTypeNo;
    bar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    RGStyleSearchBar(bar);   // (1.6.1: the chat list's look)
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    head.clipsToBounds = YES;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [head addSubview:bar];
    UISegmentedControl *scopes = [[UISegmentedControl alloc] initWithItems:@[ RGL(@"This Chat"), RGL(@"All Chats"), RGL(@"Public Posts") ]];
    scopes.segmentedControlStyle = UISegmentedControlStyleBar;
    scopes.frame = CGRectMake(8, 50, head.bounds.size.width - 16, 28);
    scopes.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    scopes.selectedSegmentIndex = 0;
    scopes.tintColor = RGColor(0x6f89a6, 0x2f3b48);
    scopes.hidden = YES;
    [scopes setTitleTextAttributes:@{ UITextAttributeFont: [UIFont boldSystemFontOfSize:12] } forState:UIControlStateNormal];
    [scopes addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
    [head addSubview:scopes];
    head.backgroundColor = RGColor(0xc9d1da, 0x151b21);
    self.rgScopes = scopes;
    self.tableView.tableHeaderView = head;
    self.rgSearchBar = bar;
    if (self.rgStart.length) {
        bar.text = self.rgStart;
        [self showScopes];
        [self search];
    }
    UIView *foot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 60)];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
        [RGTheme dark] ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray];
    spin.frame = foot.bounds;
    spin.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    spin.hidesWhenStopped = YES;
    [foot addSubview:spin];
    UILabel *note = [[UILabel alloc] initWithFrame:CGRectInset(foot.bounds, 10, 0)];
    note.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    note.textAlignment = NSTextAlignmentCenter;
    note.numberOfLines = 2;
    note.font = [UIFont systemFontOfSize:15];
    note.textColor = RGColor(0x6d7884, 0x8b96a2);
    note.backgroundColor = [UIColor clearColor];
    [foot addSubview:note];
    self.tableView.tableFooterView = foot;
    self.rgSpinner = spin;
    self.rgNote = note;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.rgQuery.length) [self.rgSearchBar becomeFirstResponder];
}

- (NSString *)trimmed {
    return [self.rgSearchBar.text ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// Searches 350 ms after the last key.
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self showScopes];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(search) object:nil];
    [self performSelector:@selector(search) withObject:nil afterDelay:0.35];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(search) object:nil];
    [searchBar resignFirstResponder];
    if (![[self trimmed] isEqualToString:self.rgQuery ?: @""]) [self search];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self.rgSearchBar resignFirstResponder];
}

- (void)search {
    NSString *q = [self trimmed];
    self.rgSeq++;
    self.rgQuery = q;
    [self.rgResults removeAllObjects];
    self.rgNext = 0;
    self.rgOffset = nil;
    self.rgTotal = 0;
    self.rgLoading = NO;
    self.rgNote.text = @"";
    [self.tableView reloadData];
    if (q.length) [self load];
    else [self.rgSpinner stopAnimating];
}

- (void)load {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    self.rgNote.text = @"";
    [self.rgSpinner startAnimating];
    NSInteger seq = self.rgSeq;
    NSString *q = [self.rgQuery stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    q = [q stringByReplacingOccurrencesOfString:@"&" withString:@"%26"];
    q = [q stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    q = [q stringByReplacingOccurrencesOfString:@"#" withString:@"%23"];
    q = [q stringByReplacingOccurrencesOfString:@"$" withString:@"%24"];
    if (self.rgScope) { [self loadEverywhere:q seq:seq]; return; }
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/search?q=%@%@", [self.rgChat[@"id"] longLongValue], q,
        self.rgNext ? [NSString stringWithFormat:@"&after=%lld", self.rgNext] : @""];
    __weak RGChatSearchViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGChatSearchViewController *me = weakSelf;
        if (!me || seq != me.rgSeq) return;
        me.rgLoading = NO;
        [me.rgSpinner stopAnimating];
        NSArray *results = [json isKindOfClass:[NSDictionary class]] && [json[@"results"] isKindOfClass:[NSArray class]] ? json[@"results"] : nil;
        if (!results) {
            me.rgNote.text = error ?: RGL(@"Couldn't search.");
            return;
        }
        for (NSDictionary *r in results) if ([r isKindOfClass:[NSDictionary class]]) [me.rgResults addObject:r];
        me.rgNext = [json[@"next"] longLongValue];
        me.rgTotal = MAX([json[@"total"] integerValue], (NSInteger)me.rgResults.count);
        if (!me.rgResults.count) me.rgNote.text = [NSString stringWithFormat:RGL(@"Nothing found for “%@”."), me.rgQuery];
        [me.tableView reloadData];
    }];
}

// (1.22.0) All chats (/api/v1/search) or public posts (scope=public):
// chat rows with msg, shown as { id, date, who, text, chat }.
- (void)loadEverywhere:(NSString *)q seq:(NSInteger)seq {
    NSString *offset = [self.rgOffset ?: @"" stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    offset = [offset stringByReplacingOccurrencesOfString:@"&" withString:@"%26"];
    offset = [offset stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    NSString *path = [NSString stringWithFormat:@"/api/v1/search?q=%@%@%@", q, self.rgScope == 2 ? @"&scope=public" : @"",
        offset.length ? [@"&offset=" stringByAppendingString:offset] : @""];
    __weak RGChatSearchViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGChatSearchViewController *me = weakSelf;
        if (!me || seq != me.rgSeq) return;
        me.rgLoading = NO;
        [me.rgSpinner stopAnimating];
        NSArray *rows = RGArrOrNil(RGDict(json)[@"messages"]);
        if (!rows) {
            me.rgNote.text = error ?: RGL(@"Couldn't search.");
            return;
        }
        for (NSDictionary *row in rows) {
            if (![row isKindOfClass:[NSDictionary class]] || ![row[@"msg"] longLongValue]) continue;
            NSString *who = RGStr(row[@"who"]), *text = RGStr(row[@"preview"]);
            [me.rgResults addObject:@{ @"id": row[@"msg"], @"date": row[@"date"] ?: @0, @"who": RGStr(row[@"title"]),
                @"text": who.length ? [NSString stringWithFormat:@"%@: %@", who, text] : text, @"chat": row }];
        }
        me.rgOffset = RGStr(RGDict(json)[@"next"]);
        me.rgTotal = me.rgResults.count;
        if (!me.rgResults.count) me.rgNote.text = [NSString stringWithFormat:RGL(@"Nothing found for “%@”."), me.rgQuery];
        [me.tableView reloadData];
    }];
}

- (BOOL)hasMore {
    return self.rgScope ? self.rgOffset.length > 0 : self.rgNext != 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgResults.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.rgScope) return self.rgResults.count ? (self.rgScope == 2 ? RGL(@"Public Posts") : RGL(@"Messages")) : nil;
    return self.rgResults.count ? RGPlural(self.rgTotal, @"%ld message", @"%ld messages") : nil;
}

// (1.19.1) The "N messages" title in the theme's colors, like the chat
// list's search results (iOS's own stays light in the dark theme).
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self tableView:tableView titleForHeaderInSection:section];
    if (!title) return nil;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 24)];
    v.backgroundColor = RGColor(0xeef1f4, 0x151b21);
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, tableView.bounds.size.width - 24, 24)];
    l.font = [UIFont boldSystemFontOfSize:14];
    l.text = title;
    l.textColor = RGColor(0x6d7884, 0x8b96a2);
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 23, tableView.bounds.size.width, 1)];
    line.backgroundColor = RGColor(0xd9d9d9, 0x0b0f14);
    [v addSubview:line];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [self tableView:tableView titleForHeaderInSection:section] ? 24 : 0;
}

// The text around the first match, the match in bold.
- (NSAttributedString *)snippet:(NSString *)text {
    text = [[text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
    NSRange r = self.rgQuery.length ? [text rangeOfString:self.rgQuery options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch] : NSMakeRange(NSNotFound, 0);
    if (r.location != NSNotFound && r.location > 25) {
        NSUInteger cut = r.location - 20;
        NSRange space = [text rangeOfString:@" " options:0 range:NSMakeRange(cut, r.location - cut)];
        if (space.location != NSNotFound) cut = space.location + 1;
        cut = [text rangeOfComposedCharacterSequenceAtIndex:cut].location;
        text = [@"…" stringByAppendingString:[text substringFromIndex:cut]];
        r.location = r.location - cut + 1;
    }
    UIColor *gray = RGColor(0x6d7884, 0x8b96a2);
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:14], NSForegroundColorAttributeName: gray }];
    if (r.location != NSNotFound && NSMaxRange(r) <= text.length)
        [s addAttributes:@{ NSFontAttributeName: [UIFont boldSystemFontOfSize:14], NSForegroundColorAttributeName: RGColor(0x000000, 0xe8eaed) } range:r];
    return s;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"found"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"found"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
        UILabel *when = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 70, 20)];
        when.textAlignment = NSTextAlignmentRight;
        when.font = [UIFont systemFontOfSize:13];
        when.backgroundColor = [UIColor clearColor];
        cell.accessoryView = when;
    }
    NSDictionary *r = self.rgResults[indexPath.row];
    cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
    cell.textLabel.text = RGStr(r[@"who"]);
    cell.detailTextLabel.attributedText = [self snippet:RGStr(r[@"text"])];
    UILabel *when = (UILabel *)cell.accessoryView;
    when.textColor = RGColor(0x6d7884, 0x8b96a2);
    when.text = [RGFormat listTime:[r[@"date"] doubleValue]];
    if (indexPath.row >= (NSInteger)self.rgResults.count - 10 && [self hasMore]) [self load];
    return cell;
}

// Opens the chat at the match: back to its screen when it's in the stack
// (the info was opened from it), else a new one.
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.rgSearchBar resignFirstResponder];
    long long msg = [self.rgResults[indexPath.row][@"id"] longLongValue];
    NSDictionary *other = RGDict(self.rgResults[indexPath.row][@"chat"]);
    if (other.count) {
        // (1.22.0) Another chat's message: that chat, at it.
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:other];
        [vc openAt:msg];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *r in self.rgResults) if (r[@"id"]) [ids addObject:r[@"id"]];
    NSDictionary *found = @{ @"ids": ids, @"total": @(self.rgTotal), @"next": @(self.rgNext) };
    UINavigationController *nav = self.navigationController;
    long long chatId = [self.rgChat[@"id"] longLongValue];
    NSArray *stack = nav.viewControllers;
    for (NSInteger i = (NSInteger)stack.count - 1; i >= 0; i--) {
        UIViewController *vc = stack[i];
        if ([vc isKindOfClass:[RGChatViewController class]] && ((RGChatViewController *)vc).rgChatId == chatId) {
            [(RGChatViewController *)vc openAt:msg search:self.rgQuery found:found];
            [nav popToViewController:vc animated:YES];
            return;
        }
    }
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:self.rgChat];
    [vc openAt:msg search:self.rgQuery found:found];
    [nav pushViewController:vc animated:YES];
}

@end
