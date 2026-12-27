#import "RGLang.h"
#import "RGAlert.h"
#import "RGJSON.h"
#import "RGCache.h"
#import "RGSettingsViewController.h"
#import "RGSaver.h"
#import "RGPickers.h"
#import "RGAccounts.h"
#import "RGProfileViewController.h"
#import "RGAppDelegate.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"
#import "RGPerf.h"
#import "RGChatViewController.h"
#import "RGStickerSetsViewController.h"
#import "RGAppearanceViewController.h"

static NSDictionary *lastSettings;

enum { kSaveFolderAlert = 93 };
enum { kProfileSection, kThemeSection, kChatListSection, kMediaSection, kAdvancedSection, kExperimentalSection, kLogOutSection, kSections };

@interface RGSettingsViewController ()
@property (nonatomic, strong) UISwitch *rgAutoSwitch, *rgGifSwitch, *rgNoteSwitch, *rgUnreadSwitch, *rgEmojiSwitch, *rgPerfSwitch;
@end

// 1.14.0: the app's language, a list with a checkmark (eight languages
// in an action sheet would scroll, which iOS 6 does badly).
@interface RGLanguageViewController : UITableViewController
@end

@implementation RGLanguageViewController

- (id)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) self.title = RGL(@"Language");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [RGLang languages].count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSArray *l = [RGLang languages][indexPath.row];
    cell.textLabel.text = [l[0] length] ? l[1] : RGL(@"Automatic");
    cell.accessoryType = [l[0] isEqual:[RGLang chosen]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return RGL(@"Automatic: the phone's language, if Retrogram has it.");
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *code = [RGLang languages][indexPath.row][0];
    if ([code isEqual:[RGLang chosen]]) return;
    NSString *before = [RGLang current];
    [RGLang choose:code];
    [tableView reloadData];
    if ([before isEqual:[RGLang current]]) return;
    // Every screen again, in the new language (rows kept in memory hold
    // the old words: "Forwarded from", "N comments"). The kept answers
    // stay (1.14.1: clearing them left nothing to show offline, and the
    // app logged out); the new screens' first loads are full answers in
    // the new language (X-RG-Lang), which replace them.
    [RGChatViewController clearMemory];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate restyle];
    });
}

@end

@implementation RGSettingsViewController

// Kept on the phone too (0.6.2), as JSON (it may hold nulls), so the
// profile shows offline and right after a launch.
static NSString * const RGSettingsKey = @"RGLastSettings";

+ (NSDictionary *)lastSettings {
    static BOOL read;
    if (!lastSettings && !read) {
        read = YES;
        NSData *data = [[NSUserDefaults standardUserDefaults] dataForKey:RGSettingsKey];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if ([json isKindOfClass:[NSDictionary class]]) lastSettings = json;
    }
    return lastSettings;
}

+ (void)setLastSettings:(NSDictionary *)settings {
    lastSettings = settings;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSData *data = settings && [NSJSONSerialization isValidJSONObject:settings]
        ? [NSJSONSerialization dataWithJSONObject:settings options:0 error:NULL] : nil;
    if (data) [d setObject:data forKey:RGSettingsKey];
    else [d removeObjectForKey:RGSettingsKey];
    [d synchronize];
}

- (id)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = RGL(@"Settings");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.rgAutoSwitch = [[UISwitch alloc] init];
    self.rgAutoSwitch.on = [RGTheme autoDownload];
    [self.rgAutoSwitch addTarget:self action:@selector(autoChanged) forControlEvents:UIControlEventValueChanged];
    self.rgGifSwitch = [[UISwitch alloc] init];
    self.rgGifSwitch.on = [RGTheme autoplayGifs];
    [self.rgGifSwitch addTarget:self action:@selector(autoplayChanged) forControlEvents:UIControlEventValueChanged];
    self.rgNoteSwitch = [[UISwitch alloc] init];
    self.rgNoteSwitch.on = [RGTheme autoplayNotes];
    [self.rgNoteSwitch addTarget:self action:@selector(autoplayChanged) forControlEvents:UIControlEventValueChanged];
    self.rgEmojiSwitch = [[UISwitch alloc] init];
    self.rgEmojiSwitch.on = [RGTheme animatedEmoji];
    [self.rgEmojiSwitch addTarget:self action:@selector(autoplayChanged) forControlEvents:UIControlEventValueChanged];
    self.rgUnreadSwitch = [[UISwitch alloc] init];
    self.rgUnreadSwitch.on = [RGTheme unreadFirst];
    [self.rgUnreadSwitch addTarget:self action:@selector(unreadFirstChanged) forControlEvents:UIControlEventValueChanged];
    self.rgPerfSwitch = [[UISwitch alloc] init];
    self.rgPerfSwitch.on = [RGPerf on];
    [self.rgPerfSwitch addTarget:self action:@selector(perfChanged) forControlEvents:UIControlEventValueChanged];
}

// 1.22.2: the performance log (RGPerf) on or off; the send row shows with it.
// (Only the send row comes or goes, after the switch's own action: reloading
// the section rebuilt the row whose switch was still sending it, and iOS 6
// froze.)
- (void)perfChanged {
    BOOL on = self.rgPerfSwitch.on;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (on == [RGPerf on]) return;
        [RGPerf setOn:on];
        NSArray *row = @[[NSIndexPath indexPathForRow:2 inSection:kExperimentalSection]];
        if (on) [self.tableView insertRowsAtIndexPaths:row withRowAnimation:UITableViewRowAnimationFade];
        else [self.tableView deleteRowsAtIndexPaths:row withRowAnimation:UITableViewRowAnimationFade];
    });
}

// Sent to the server, which keeps it for the developer (stage names and
// times only).
- (void)sendPerfLog {
    NSString *report = [RGPerf report];
    [[RGAPI shared] post:@"/api/v1/perf" fields:@{ @"report": report } done:^(NSInteger status, id json, NSString *error) {
        if (status >= 200 && status < 300) {
            [RGPerf forget];
            RGAlert(nil, RGL(@"Sent. The log starts again."));
        } else {
            RGAlert(nil, error ?: RGL(@"Couldn't send it."));
        }
    }];
}

- (void)unreadFirstChanged {
    [RGTheme setUnreadFirst:self.rgUnreadSwitch.on];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"RGChatOrderChanged" object:nil];
}


- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];   // (back from Edit profile: what it saved)
    [[RGAPI shared] get:@"/api/v1/settings" done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || !json[@"name"]) return;
        [RGSettingsViewController setLastSettings:json];
        [self.tableView reloadData];
    }];
}

// (1.19.0: Appearance has its own page; then Language)
- (NSInteger)themeRows { return 1; }

- (void)autoplayChanged {
    [RGTheme setAutoplayGifs:self.rgGifSwitch.on];
    [RGTheme setAutoplayNotes:self.rgNoteSwitch.on];
    if (self.rgEmojiSwitch.on != [RGTheme animatedEmoji]) [RGTheme setAnimatedEmoji:self.rgEmojiSwitch.on];
}

- (void)autoChanged {
    [RGTheme setAutoDownload:self.rgAutoSwitch.on];
}


#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return kSections; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == kThemeSection ? [self themeRows] + 1 : section == kMediaSection ? 7 : section == kChatListSection ? 2 : section == kExperimentalSection ? ([RGSettingsViewController experimental] ? ([RGPerf on] ? 3 : 2) : 0) : 1; }

// (1.16.1) Experimental options: shown after 7 taps on the version line.
+ (BOOL)experimental { return [[NSUserDefaults standardUserDefaults] boolForKey:@"RGExperimental"]; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == kProfileSection ? 80 : 44;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == kChatListSection) return RGL(@"Chat List");
    if (section == kMediaSection) return RGL(@"Media");
    if (section == kAdvancedSection) return RGL(@"Advanced");
    if (section == kExperimentalSection && [RGSettingsViewController experimental]) return RGL(@"Experimental");
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == kChatListSection)
        return [[RGTheme swipeAction] isEqual:@"folders"] ? RGL(@"Swipe the chat list left or right to go to the next or previous folder. Double-tap a message to react with the quick reaction.")
            : RGL(@"Swipe a chat to the left to do this. Double-tap a message to react with the quick reaction.");
    if (section == kMediaSection)
        return RGL(@"Photos and media load by themselves as they come into view (videos and GIFs up to 10 MB, voice messages, music and files up to 1 MB). When off, they wait for a tap, to save data. Autoplay: GIFs and video messages play silently in chats; when off, they play when tapped. Animated emoji: custom emoji in messages move, a few on screen at a time. For this phone.");
    if (section == kExperimentalSection && [RGSettingsViewController experimental])
        return RGL(@"Chats with unread messages that aren't muted come right after the pinned ones. Performance log: notes what makes the app slow (how long each step takes, nothing about your chats), to send to the developer.");
    if (section == kAdvancedSection)
        return RGL(@"The Retrogram server this app uses. Changing it logs you out of this one and deletes what's kept from it.");
    if (section == kLogOutSection) {
        NSString *app = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
        return [NSString stringWithFormat:@"Retrogram %@", app];   // (one number for app and server)
    }
    return nil;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section { RGStyleGroupedTitle(view); }
- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    RGStyleGroupedTitle(view);
    if (section == kLogOutSection && [view isKindOfClass:[UITableViewHeaderFooterView class]])
        ((UITableViewHeaderFooterView *)view).textLabel.textAlignment = NSTextAlignmentCenter;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kProfileSection) return [self profileCell];
    if (indexPath.section == kExperimentalSection) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        if (indexPath.row == 2) {
            cell.textLabel.text = RGL(@"Send Performance Log");
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            return cell;
        }
        cell.textLabel.text = indexPath.row == 0 ? RGL(@"Unread unmuted chats first") : RGL(@"Performance Log");
        cell.accessoryView = indexPath.row == 0 ? self.rgUnreadSwitch : self.rgPerfSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (indexPath.section == kChatListSection && indexPath.row == 1) {
        // 1.10.5: a double tap on a message reacts with it.
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Quick Reaction");
        NSString *q = [RGTheme quickReaction];
        cell.detailTextLabel.text = q.length ? @" " : RGL(@"Off");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        NSString *pic = nil;
        for (NSDictionary *c in [RGTheme quickReactionChoices]) if ([c[@"emoji"] isEqual:q]) pic = c[@"pic"];
        if (q.length && pic.length) {
            // (1.12.0: its picture: iOS 6 draws ❤‍🔥 as a heart and a fire.)
            UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(cell.contentView.bounds.size.width - 28, 11, 22, 22)];
            v.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            UIImage *have = [RGImages cachedSticker:pic size:CGSizeMake(22, 22)];
            v.image = have;
            __weak UIImageView *weakV = v;
            if (!have) [RGImages sticker:pic size:CGSizeMake(22, 22) done:^(UIImage *image) { weakV.image = image; }];
            [cell.contentView addSubview:v];
        } else if (q.length) cell.detailTextLabel.text = q;
        return cell;
    }
    if (indexPath.section == kChatListSection) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Swipe Gesture");
        for (NSArray *k in [RGTheme swipeActions]) if ([k[0] isEqual:[RGTheme swipeAction]]) cell.detailTextLabel.text = k[1];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.section == kAdvancedSection) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Server");
        NSString *server = [[RGAPI shared] server];
        NSRange scheme = [server rangeOfString:@"://"];
        cell.detailTextLabel.text = scheme.location != NSNotFound ? [server substringFromIndex:NSMaxRange(scheme)] : server;
        cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.section == kThemeSection && indexPath.row == [self themeRows]) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Language");
        NSString *chosen = [RGLang chosen];
        for (NSArray *l in [RGLang languages]) if ([l[0] isEqual:chosen]) cell.detailTextLabel.text = chosen.length ? l[1] : RGL(@"Automatic");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.section == kMediaSection && indexPath.row == 6) {
        // (1.16.1) Where Save puts voice messages, music and files.
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Save Files To");
        cell.detailTextLabel.text = [RGSaver saveFolderSetting];
        cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.section == kThemeSection) {
        cell.textLabel.text = RGL(@"Appearance");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == kMediaSection && (indexPath.row == 1 || indexPath.row == 2)) {
        cell.textLabel.text = indexPath.row == 1 ? RGL(@"Autoplay GIFs") : RGL(@"Autoplay video messages");
        cell.accessoryView = indexPath.row == 1 ? self.rgGifSwitch : self.rgNoteSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == kMediaSection && indexPath.row == 3) {
        cell.textLabel.text = RGL(@"Animated Emoji");   // (1.20.2)
        cell.accessoryView = self.rgEmojiSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == kMediaSection && (indexPath.row == 4 || indexPath.row == 5)) {
        cell.textLabel.text = indexPath.row == 4 ? RGL(@"Sticker Packs") : RGL(@"Emoji Packs");   // (1.7.0, 1.20.2: their order)
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == kMediaSection) {
        cell.textLabel.text = RGL(@"Auto-download media");
        cell.accessoryView = self.rgAutoSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.textLabel.text = RGL(@"Log Out");
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = RGColor(0xd9383a, 0xff6b6b);
    }
    return cell;
}

// The picture, name, @username and phone, and a chevron to Edit profile.
- (UITableViewCell *)profileCell {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    NSDictionary *me = [RGSettingsViewController lastSettings];
    NSString *name = RGStr(me[@"name"]);
    UIImageView *photo = [[UIImageView alloc] initWithFrame:CGRectMake(10, 10, 60, 60)];
    NSString *url = RGStrOrNil(me[@"photo"]);
    UIImage *pic = [RGImages cachedCircle:url side:60];
    photo.image = pic ?: !me ? RGBlankCircle(60, RGColor(0xd5dbe1, 0x2a323c))   // (nothing yet: no "?")
        : [RGFormat avatarForTitle:name colorId:[me[@"color"] integerValue] chatId:[me[@"id"] longLongValue] saved:NO side:60];
    if (url.length && !pic) {
        __weak UIImageView *weakPhoto = photo;
        [RGImages circle:url side:60 done:^(UIImage *image) { if (image) weakPhoto.image = image; }];
    }
    [cell.contentView addSubview:photo];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(82, 14, 190, 22)];
    title.font = [UIFont boldSystemFontOfSize:18];
    title.text = name.length ? name : RGL(@"Loading...");
    title.textColor = me ? RGColor(0x000000, 0xe8eaed) : RGColor(0x8c8c8c, 0x8b96a2);
    title.backgroundColor = [UIColor clearColor];
    [cell.contentView addSubview:title];
    NSMutableArray *lines = [NSMutableArray array];
    if ([me[@"username"] length]) [lines addObject:[@"@" stringByAppendingString:me[@"username"]]];
    if ([me[@"phone"] length]) [lines addObject:[@"+" stringByAppendingString:me[@"phone"]]];
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(82, 37, 190, 34)];
    sub.font = [UIFont systemFontOfSize:14];
    sub.numberOfLines = 2;
    sub.text = [lines componentsJoinedByString:@"\n"];
    sub.textColor = RGColor(0x6d7884, 0x8b96a2);
    sub.backgroundColor = [UIColor clearColor];
    [sub sizeToFit];
    [cell.contentView addSubview:sub];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == kProfileSection) {
        [self.navigationController pushViewController:[[RGProfileViewController alloc] init] animated:YES];
    } else if (indexPath.section == kMediaSection && (indexPath.row == 4 || indexPath.row == 5)) {
        [self.navigationController pushViewController:[[RGStickerSetsViewController alloc] initEmoji:indexPath.row == 5] animated:YES];
    } else if (indexPath.section == kMediaSection && indexPath.row == 6) {
        // (1.16.1: two buttons and no text: with three and a message,
        // iOS 6 put the box up over the title. Empty = the default.)
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:RGL(@"Save Files To") message:nil
            delegate:self cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Save"), nil];
        alert.alertViewStyle = UIAlertViewStylePlainTextInput;
        alert.tag = kSaveFolderAlert;
        UITextField *field = [alert textFieldAtIndex:0];
        field.text = [RGSaver saveFolderSetting];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.placeholder = @"Documents";
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        RGDarkClear(field);   // (1.18.3)
        [alert show];
    } else if (indexPath.section == kThemeSection && indexPath.row == [self themeRows]) {
        [self.navigationController pushViewController:[[RGLanguageViewController alloc] init] animated:YES];
    } else if (indexPath.section == kThemeSection) {
        [self.navigationController pushViewController:[[RGAppearanceViewController alloc] init] animated:YES];
    } else if (indexPath.section == kChatListSection && indexPath.row == 1) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Double-tap a message to react with it") delegate:self
            cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:RGL(@"Choose Emoji..."), RGL(@"Off"), nil];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        sheet.tag = 72;
        [sheet showInView:self.view.window];
    } else if (indexPath.section == kExperimentalSection) {
        if (indexPath.row == 2) [self sendPerfLog];
        return;   // (else a switch)
    } else if (indexPath.section == kChatListSection) {
        // (1.7.1) What a swipe in the chat list does.
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Swipe in the chat list") delegate:self
            cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        for (NSArray *k in [RGTheme swipeActions]) [sheet addButtonWithTitle:k[1]];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        sheet.tag = 71;
        [sheet showInView:self.view.window];
    } else if (indexPath.section == kAdvancedSection) {
        UIAlertView *ask = [[UIAlertView alloc] initWithTitle:RGL(@"Server") message:[RGAccounts others].count ? RGL(@"Changing it logs every account out of this server.") : RGL(@"Changing it logs you out of this server.")
            delegate:self cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Change"), nil];
        ask.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *field = [ask textFieldAtIndex:0];
        field.text = [[RGAPI shared] server];
        field.keyboardType = UIKeyboardTypeURL;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        [ask show];
    } else if (indexPath.section == kLogOutSection) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Log out? Your session will be deleted from this server.")
            delegate:self cancelButtonTitle:RGL(@"Cancel") destructiveButtonTitle:RGL(@"Log Out") otherButtonTitles:nil];
        [sheet showInView:self.view.window];
    }
}

// A new server address (1.1.18): log out of the old one (as far as it
// answers), forget what's kept from it, then the new one's login.
- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (index == alert.cancelButtonIndex) return;
    if (alert.tag == kSaveFolderAlert) {
        NSString *typed = [alert textFieldAtIndex:0].text;
        if (![RGSaver setSaveFolder:typed])
            RGAlert(nil, RGL(@"Retrogram can't save files there."));
        [self.tableView reloadData];
        return;
    }
    NSString *typed = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!typed.length) return;
    // (setServer: tidies the address up; it also forgets the token, which
    // the logout below still needs.)
    NSString *old = [[RGAPI shared] server], *csrf = [RGAPI shared].csrf;
    [[RGAPI shared] setServer:typed];
    NSString *now = [[RGAPI shared] server];
    [[RGAPI shared] setServer:old];
    [RGAPI shared].csrf = csrf;
    if ([now isEqualToString:old]) return;
    // (1.10.0: the other accounts are logged out of the old server too.)
    [RGAccounts logOutOthers];
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        RGAppDelegate *app = (RGAppDelegate *)[UIApplication sharedApplication].delegate;
        [app clearKept];
        [[RGAPI shared] setServer:now];
        [app showLogin:nil];
    }];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (sheet.tag == 72) {
        if (index == 1) { [RGTheme setQuickReaction:@""]; [self.tableView reloadData]; }
        if (index != 0) return;
        NSString *now = [RGTheme quickReaction];
        __weak RGSettingsViewController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *host = weakSelf.navigationController.view;
            if (!host.window) return;
            [RGReactionGrid showIn:host reactions:[RGTheme quickReactionChoices] chosen:now.length ? [NSSet setWithObject:now] : [NSSet set]
                reacted:^(NSDictionary *r) {
                    [RGTheme setQuickReaction:r[@"emoji"]];
                    [weakSelf.tableView reloadData];
                }];
        });
        return;
    }
    if (sheet.tag == 71) {
        NSArray *all = [RGTheme swipeActions];
        if (index >= 0 && index < (NSInteger)all.count) [RGTheme setSwipeAction:all[index][0]];
        [self.tableView reloadData];
        return;
    }
    if (index != sheet.destructiveButtonIndex) return;
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error && status != 403) {
            RGAlert(nil, error);
            return;
        }
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate loggedOut:json];   // (1.10.0: another account, if any)
    }];
}

#pragma mark - section titles (0.6.2: drawn by the app)

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForHeaderInSection:section], YES);
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    UIView *v = RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
    if (section == kLogOutSection && v) {
        // (1.16.1) The version line: 7 taps turn on Experimental.
        [v addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(versionTapped)]];
        v.userInteractionEnabled = YES;
    }
    return v;
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}

- (void)versionTapped {
    static NSInteger taps;
    static NSTimeInterval last;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    taps = now - last < 1.5 ? taps + 1 : 1;
    last = now;
    if (taps < 7 || [RGSettingsViewController experimental]) return;
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"RGExperimental"];
    [self.tableView reloadData];
    [[[UIAlertView alloc] initWithTitle:nil message:RGL(@"Experimental options are on: see Experimental in Settings.") delegate:nil
        cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

@end
