#import "RGLang.h"
#import "RGCreateViewController.h"
#import "RGChatViewController.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"

enum { kNameSection, kSecondSection, kContactsSection };

@interface RGCreateViewController ()
@property (nonatomic, assign) BOOL rgChannel;
@property (nonatomic, strong) UITextField *rgName, *rgSearch;
@property (nonatomic, strong) UITextView *rgAbout;
@property (nonatomic, strong) NSArray *rgContacts;      // { id, name, photo, color }
@property (nonatomic, strong) NSArray *rgShown;         // filtered, ticked first
@property (nonatomic, strong) NSMutableOrderedSet *rgPicked;   // user ids
@property (nonatomic, assign) NSInteger rgState;        // 0 loading, 1 loaded, 2 failed
@property (nonatomic, assign) BOOL rgCreating;
@property (nonatomic, assign) long long rgAddTo;        // 1.10.7: adding members to this chat
@property (nonatomic, strong) NSSet *rgExcept;          // its members we know
@property (nonatomic, assign) NSInteger rgLoadSeq;
@property (nonatomic, weak) UILabel *rgMembersTitle;   // "Members · N selected"
@end

@implementation RGCreateViewController

- (id)initChannel:(BOOL)channel {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgChannel = channel;
        _rgPicked = [NSMutableOrderedSet orderedSet];
        _rgContacts = _rgShown = @[];
        self.title = channel ? RGL(@"New Channel") : RGL(@"New Group");
    }
    return self;
}

- (id)initAddingTo:(long long)chatId except:(NSSet *)memberIds {
    if ((self = [self initChannel:NO])) {
        _rgAddTo = chatId;
        _rgExcept = memberIds ?: [NSSet set];
        self.title = RGL(@"Add Members");
    }
    return self;
}

- (UITextField *)field:(NSString *)placeholder {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(10, 0, 280, 44)];
    f.placeholder = placeholder;
    f.font = [UIFont systemFontOfSize:17];
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.delegate = self;
    f.backgroundColor = [UIColor clearColor];
    RGStyleField(f);
    return f;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:self.rgAddTo ? RGL(@"Add") : RGL(@"Create")
        style:UIBarButtonItemStyleDone target:self action:@selector(create)];
    self.rgName = [self field:self.rgChannel ? RGL(@"Channel name") : RGL(@"Group name")];
    self.rgName.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    self.rgName.returnKeyType = self.rgChannel ? UIReturnKeyNext : UIReturnKeyDone;
    if (self.rgChannel) {
        self.rgAbout = [[UITextView alloc] initWithFrame:CGRectMake(2, 2, 296, 84)];
        self.rgAbout.font = [UIFont systemFontOfSize:17];
        self.rgAbout.backgroundColor = [UIColor clearColor];
        self.rgAbout.textColor = RGColor(0x000000, 0xe8eaed);
        if ([RGTheme dark]) self.rgAbout.keyboardAppearance = UIKeyboardAppearanceAlert;
        self.rgAbout.delegate = self;
        return;
    }
    self.rgSearch = [self field:RGL(@"Search contacts")];
    self.rgSearch.autocorrectionType = UITextAutocorrectionTypeNo;
    self.rgSearch.returnKeyType = UIReturnKeyDone;
    [self.rgSearch addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
    if (self.rgAddTo) self.rgSearch.placeholder = RGL(@"Search people and bots");
    [self loadContacts];
}

- (void)loadContacts {
    if (!(self.rgAddTo && self.rgState == 1)) self.rgState = 0;   // (a search keeps the rows meanwhile)
    // (1.10.7: adding members, everyone who may be added: people and bots
    // from the chats, contacts, and with a search Telegram's results.)
    NSString *path = @"/api/v1/contacts";
    if (self.rgAddTo) {
        NSString *q = [self.rgSearch.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
        path = [NSString stringWithFormat:@"/api/v1/chat/%lld/members/candidates?q=%@", self.rgAddTo,
            [q stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: @""];
    }
    NSInteger seq = ++self.rgLoadSeq;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (seq != self.rgLoadSeq) return;   // (a newer search's)
        NSArray *list = [json isKindOfClass:[NSDictionary class]] ? json[self.rgAddTo ? @"people" : @"contacts"] : nil;
        if (![list isKindOfClass:[NSArray class]]) {
            self.rgState = 2;
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:kContactsSection] withRowAnimation:UITableViewRowAnimationNone];
            return;
        }
        self.rgState = 1;
        // (Picked ones a search no longer finds stay listed, ticked.)
        if (self.rgAddTo && self.rgPicked.count) {
            NSMutableArray *with = [list mutableCopy];
            NSMutableSet *have = [NSMutableSet set];
            for (NSDictionary *c in list) if ([c isKindOfClass:[NSDictionary class]]) [have addObject:@([c[@"id"] longLongValue])];
            for (NSDictionary *c in self.rgContacts) {
                NSNumber *uid = [c isKindOfClass:[NSDictionary class]] ? @([c[@"id"] longLongValue]) : nil;
                if (uid && [self.rgPicked containsObject:c[@"id"]] && ![have containsObject:uid]) [with insertObject:c atIndex:0];
            }
            list = with;
        }
        if (self.rgAddTo) {
            NSMutableArray *left = [NSMutableArray array];
            for (NSDictionary *c in list) if ([c isKindOfClass:[NSDictionary class]] && ![self.rgExcept containsObject:@([c[@"id"] longLongValue])]) [left addObject:c];
            list = left;
        }
        self.rgContacts = list;
        [self filter];
    }];
}

// Contacts matching the search line (any word starting with it), the
// ticked ones first.
- (void)searchChanged {
    if (!self.rgAddTo) { [self filter]; return; }
    [self filter];   // (what's loaded at once, then the server's)
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadContacts) object:nil];
    [self performSelector:@selector(loadContacts) withObject:nil afterDelay:0.4];
}

- (void)filter {
    NSString *q = [[self.rgSearch.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
    NSMutableArray *ticked = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSDictionary *c in self.rgContacts) {
        if (![c isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = [c[@"name"] isKindOfClass:[NSString class]] ? [c[@"name"] lowercaseString] : @"";
        if (q.length && ![name hasPrefix:q] && [name rangeOfString:[@" " stringByAppendingString:q]].location == NSNotFound) continue;
        [([self.rgPicked containsObject:c[@"id"]] ? ticked : rest) addObject:c];
    }
    self.rgShown = [ticked arrayByAddingObjectsFromArray:rest];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:kContactsSection] withRowAnimation:UITableViewRowAnimationNone];
    [self showPickedCount];
}

- (void)showPickedCount {
    // (Its own label: one line whatever the count, so no new height.)
    self.rgMembersTitle.text = [self tableView:self.tableView titleForHeaderInSection:kSecondSection];
}

#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.rgChannel ? 2 : 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == kNameSection && self.rgAddTo) return 0;
    if (section != kContactsSection) return 1;
    return self.rgState == 1 && self.rgShown.count ? self.rgShown.count : 1;   // (or a status line)
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.rgChannel && indexPath.section == kSecondSection) return 88;
    return indexPath.section == kContactsSection && self.rgShown.count ? 50 : 44;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == kNameSection) return self.rgAddTo ? nil : RGL(@"Name");
    if (section == kSecondSection) {
        if (self.rgChannel) return RGL(@"Description");
        return self.rgPicked.count ? [NSString stringWithFormat:RGL(@"Members · %lu selected"), (unsigned long)self.rgPicked.count] : RGL(@"Members");
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.rgChannel && section == kSecondSection) return RGL(@"Optional: what the channel is about.");
    if (self.rgAddTo && section == kContactsSection)
        return RGL(@"Some people's privacy settings don't let others add them; you'll see how many couldn't be added.");
    if (!self.rgChannel && section == kContactsSection)
        return RGL(@"Some people's privacy settings don't let others add them; you'll see how many couldn't be added.");
    return nil;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section { RGStyleGroupedTitle(view); }
- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section { RGStyleGroupedTitle(view); }

- (UITableViewCell *)holding:(UIView *)content {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    [content removeFromSuperview];
    [cell.contentView addSubview:content];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kNameSection) return [self holding:self.rgName];
    if (indexPath.section == kSecondSection) return [self holding:self.rgChannel ? (UIView *)self.rgAbout : self.rgSearch];
    if (self.rgState != 1 || !self.rgShown.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.text = self.rgState == 0 ? (self.rgAddTo ? RGL(@"Loading...") : RGL(@"Loading contacts...")) : self.rgState == 2 ? RGL(@"Couldn't load contacts. Tap to try again.")
            : self.rgAddTo ? (self.rgSearch.text.length ? RGL(@"Nobody found.") : RGL(@"Nobody to add yet. Search by name or @username."))
            : self.rgContacts.count ? RGL(@"No contacts match.") : RGL(@"No contacts yet.");
        cell.selectionStyle = self.rgState == 2 ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"contact"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:self.rgAddTo ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault reuseIdentifier:@"contact"];
    NSDictionary *c = self.rgShown[indexPath.row];
    NSString *name = [c[@"name"] isKindOfClass:[NSString class]] ? c[@"name"] : @"";
    cell.textLabel.text = name;
    if (self.rgAddTo) {
        // (1.10.7: "bot" / @username under the name.)
        NSString *username = [c[@"username"] isKindOfClass:[NSString class]] ? c[@"username"] : @"";
        cell.detailTextLabel.text = [c[@"bot"] boolValue] ? (username.length ? [NSString stringWithFormat:@"bot · @%@", username] : @"bot")
            : (username.length ? [@"@" stringByAppendingString:username] : @"");
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
        cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
    }
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.accessoryType = [self.rgPicked containsObject:c[@"id"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    NSString *url = [c[@"photo"] isKindOfClass:[NSString class]] ? c[@"photo"] : nil;
    UIImage *pic = [RGImages cachedCircle:url side:34];
    cell.imageView.image = pic ?: [RGFormat avatarForTitle:name colorId:[c[@"color"] integerValue] chatId:[c[@"id"] longLongValue] saved:NO side:34];
    if (url.length && !pic) {
        NSNumber *userId = c[@"id"];
        __weak UITableViewCell *weakCell = cell;
        __weak RGCreateViewController *weakSelf = self;
        [RGImages circle:url side:34 done:^(UIImage *image) {
            NSUInteger row = [weakSelf.rgShown indexOfObject:c];
            // (Still showing this contact: the cell may have been reused.)
            if (image && row != NSNotFound && [weakSelf.rgShown[row][@"id"] isEqual:userId] &&
                [[weakSelf.tableView indexPathForCell:weakCell] isEqual:[NSIndexPath indexPathForRow:row inSection:kContactsSection]])
                weakCell.imageView.image = image;
        }];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == kNameSection) { [self.rgName becomeFirstResponder]; return; }
    if (indexPath.section == kSecondSection) { [self.rgChannel ? (UIView *)self.rgAbout : self.rgSearch becomeFirstResponder]; return; }
    if (self.rgState == 2) { [self loadContacts]; [tableView reloadData]; return; }
    if (self.rgState != 1 || indexPath.row >= (NSInteger)self.rgShown.count) return;
    NSNumber *userId = self.rgShown[indexPath.row][@"id"];
    if ([self.rgPicked containsObject:userId]) [self.rgPicked removeObject:userId];
    else [self.rgPicked addObject:userId];
    // Only the tick changes (the order stays until the next search).
    [tableView cellForRowAtIndexPath:indexPath].accessoryType =
        [self.rgPicked containsObject:userId] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    [self showPickedCount];
}

#pragma mark - typing

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field == self.rgName && self.rgChannel) [self.rgAbout becomeFirstResponder];
    else [field resignFirstResponder];
    return NO;
}

- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)text {
    return field != self.rgName || field.text.length - range.length + text.length <= 128 || text.length == 0;
}

- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    return view.text.length - range.length + text.length <= 255 || text.length == 0;
}

#pragma mark - creating

- (void)create {
    if (self.rgCreating) return;
    if (self.rgAddTo) { [self addPicked]; return; }
    NSString *title = [self.rgName.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!title.length) {
        [[[UIAlertView alloc] initWithTitle:nil message:self.rgChannel ? RGL(@"Enter a channel name.") : RGL(@"Enter a group name.")
            delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    [self.view endEditing:YES];
    self.rgCreating = YES;
    UIBarButtonItem *button = self.navigationItem.rightBarButtonItem;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    [spin startAnimating];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spin];
    NSString *path = self.rgChannel ? @"/api/v1/new/channel" : @"/api/v1/new/group";
    NSMutableArray *ids = [NSMutableArray array];
    for (NSNumber *n in self.rgPicked) [ids addObject:[n description]];
    NSDictionary *fields = self.rgChannel ? @{ @"title": title, @"description": self.rgAbout.text ?: @"" }
                                          : @{ @"title": title, @"members": [ids componentsJoinedByString:@","] };
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        self.rgCreating = NO;
        self.navigationItem.rightBarButtonItem = button;
        NSDictionary *chat = [json isKindOfClass:[NSDictionary class]] ? json[@"chat"] : nil;
        if (error || ![chat isKindOfClass:[NSDictionary class]]) {
            [[[UIAlertView alloc] initWithTitle:RGL(@"Not created") message:error ?: RGL(@"Try again.") delegate:nil
                cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        // Into the new chat, with the chat list under it.
        UINavigationController *nav = self.navigationController;
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat];
        [nav setViewControllers:@[nav.viewControllers[0], vc] animated:YES];
        NSInteger failed = [json[@"failed"] integerValue];
        if (failed > 0) {
            [[[UIAlertView alloc] initWithTitle:RGL(@"Group created")
                message:RGPlural(failed, @"%ld person couldn't be added because of their privacy settings. You can send them an invite link instead.",
                         @"%ld people couldn't be added because of their privacy settings. You can send them an invite link instead.")
                delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        }
    }];
}

// 1.10.7: POST /members/add; back to the info, which reloads.
- (void)addPicked {
    if (!self.rgPicked.count) {
        [[[UIAlertView alloc] initWithTitle:nil message:RGL(@"Pick the people to add.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    [self.view endEditing:YES];
    self.rgCreating = YES;
    UIBarButtonItem *button = self.navigationItem.rightBarButtonItem;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    [spin startAnimating];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spin];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSNumber *n in self.rgPicked) [ids addObject:[n description]];
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/members/add", self.rgAddTo];
    [[RGAPI shared] post:path fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        self.rgCreating = NO;
        self.navigationItem.rightBarButtonItem = button;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            [[[UIAlertView alloc] initWithTitle:RGL(@"Not added") message:error ?: RGL(@"Try again.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        NSInteger failed = [json[@"failed"] integerValue], added = [json[@"added"] integerValue];
        if (self.onAdded) self.onAdded();
        [self.navigationController popViewControllerAnimated:YES];
        if (failed > 0) {
            NSString *who = RGPlural(failed, @"%ld person", @"%ld people");
            [[[UIAlertView alloc] initWithTitle:added ? [NSString stringWithFormat:RGL(@"%ld added"), (long)added] : RGL(@"Not added")
                message:[NSString stringWithFormat:RGL(@"%@ couldn't be added: their privacy settings, or they're already in it. You can send them an invite link instead."), who]
                delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        }
    }];
}

#pragma mark - section titles (0.6.2: drawn by the app)

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    UILabel *label = nil;
    UIView *v = RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, &label);
    if (section == kSecondSection && !self.rgChannel) self.rgMembersTitle = label;
    return v;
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

@end
