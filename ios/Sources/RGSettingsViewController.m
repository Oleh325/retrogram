#import "RGSettingsViewController.h"
#import "RGProfileViewController.h"
#import "RGAppDelegate.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"

static NSDictionary *lastSettings;
static NSString *lastServer;

enum { kProfileSection, kThemeSection, kMediaSection, kLogOutSection, kSections };

@interface RGSettingsViewController ()
@property (nonatomic, strong) UISwitch *rgDarkSwitch, *rgAutoSwitch;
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
        self.title = @"Settings";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.rgDarkSwitch = [[UISwitch alloc] init];
    self.rgDarkSwitch.on = [RGTheme dark];
    [self.rgDarkSwitch addTarget:self action:@selector(darkChanged) forControlEvents:UIControlEventValueChanged];
    self.rgAutoSwitch = [[UISwitch alloc] init];
    self.rgAutoSwitch.on = [RGTheme autoDownload];
    [self.rgAutoSwitch addTarget:self action:@selector(autoChanged) forControlEvents:UIControlEventValueChanged];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];   // (back from Edit profile: what it saved)
    [[RGAPI shared] get:@"/api/v1/state" done:^(NSInteger status, id json, NSString *error) {
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"server"] isKindOfClass:[NSString class]]) {
            lastServer = json[@"server"];
            [self.tableView reloadData];
        }
    }];
    [[RGAPI shared] get:@"/api/v1/settings" done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || !json[@"name"]) return;
        [RGSettingsViewController setLastSettings:json];
        [self.tableView reloadData];
    }];
}

- (void)darkChanged {
    [RGTheme setDark:self.rgDarkSwitch.on];
    // After the switch has moved: every screen again, in the new colors.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate restyle];
    });
}

- (void)autoChanged {
    [RGTheme setAutoDownload:self.rgAutoSwitch.on];
}

#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return kSections; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == kProfileSection ? 80 : 44;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == kThemeSection) return @"Appearance";
    if (section == kMediaSection) return @"Media";
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == kMediaSection)
        return @"Photos and media load by themselves as they come into view (videos and GIFs up to 10 MB, voice messages, music and files up to 1 MB). When off, they wait for a tap, to save data. For this phone.";
    if (section == kLogOutSection) {
        NSString *app = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
        return lastServer.length ? [NSString stringWithFormat:@"Retrogram %@ · Server %@", app, lastServer]
                                 : [NSString stringWithFormat:@"Retrogram %@", app];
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
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.section == kThemeSection) {
        cell.textLabel.text = @"Dark theme";
        cell.accessoryView = self.rgDarkSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.section == kMediaSection) {
        cell.textLabel.text = @"Auto-download media";
        cell.accessoryView = self.rgAutoSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.textLabel.text = @"Log Out";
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
    NSString *name = [me[@"name"] isKindOfClass:[NSString class]] ? me[@"name"] : @"";
    UIImageView *photo = [[UIImageView alloc] initWithFrame:CGRectMake(10, 10, 60, 60)];
    NSString *url = [me[@"photo"] isKindOfClass:[NSString class]] ? me[@"photo"] : nil;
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
    title.text = name.length ? name : @"Loading...";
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
    } else if (indexPath.section == kLogOutSection) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:@"Log out? Your session will be deleted from this server."
            delegate:self cancelButtonTitle:@"Cancel" destructiveButtonTitle:@"Log Out" otherButtonTitles:nil];
        [sheet showInView:self.view.window];
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index != sheet.destructiveButtonIndex) return;
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error && status != 403) {
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [RGSettingsViewController setLastSettings:nil];
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate showLogin:[json isKindOfClass:[NSDictionary class]] ? json : nil];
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
    return RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}

@end
