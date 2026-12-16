#import "RGLang.h"
#import "RGFolderViewController.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - the list of folders

@interface RGFoldersViewController ()
@property (nonatomic, strong) NSArray *rgFolders;   // { id, name }
@property (nonatomic, assign) BOOL rgLoaded;
@end

@implementation RGFoldersViewController

- (id)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = RGL(@"Folders");
        _rgFolders = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // (The chat list's answer has them.)
    [[RGAPI shared] get:@"/api/v1/chats?n=1" done:^(NSInteger status, id json, NSString *error) {
        NSArray *folders = [json isKindOfClass:[NSDictionary class]] ? json[@"folders"] : nil;
        if (![folders isKindOfClass:[NSArray class]]) return;
        self.rgFolders = folders;
        self.rgLoaded = YES;
        [self.tableView reloadData];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : MAX(1, self.rgFolders.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0 ? RGL(@"Folders sort your chats into tabs above the chat list. Hold a chat there to add it to one.") : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.section == 0) {
        cell.textLabel.text = RGL(@"New Folder");
        cell.textLabel.textColor = RGColor(0x2481cc, 0x6fb0f0);
        return cell;
    }
    if (!self.rgFolders.count) {
        cell.textLabel.text = self.rgLoaded ? RGL(@"No folders yet.") : RGL(@"Loading...");
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    cell.textLabel.text = [self.rgFolders[indexPath.row][@"name"] description];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
    if (indexPath.section == 0) cell.textLabel.textColor = RGColor(0x2481cc, 0x6fb0f0);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        [self.navigationController pushViewController:[[RGFolderViewController alloc] initWithFolder:0 chat:0] animated:YES];
    } else if (indexPath.row < (NSInteger)self.rgFolders.count) {
        NSInteger fid = [self.rgFolders[indexPath.row][@"id"] integerValue];
        [self.navigationController pushViewController:[[RGFolderViewController alloc] initWithFolder:fid chat:0] animated:YES];
    }
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}

@end

#pragma mark - one folder

enum { kNameSection, kSearchSection, kChatsSection, kDeleteSection };
// The chats are a short box that scrolls by itself (the website's
// .picker): about four and a half rows, so Save and Delete stay near.
static const CGFloat kPickerH = 225, kPickerRow = 50;

@interface RGFolderViewController ()
@property (nonatomic, assign) NSInteger rgFolderId;
@property (nonatomic, assign) long long rgPreset;
@property (nonatomic, strong) UITextField *rgName, *rgSearch;
@property (nonatomic, strong) NSArray *rgChats;            // { id, title, photo, color, saved }
@property (nonatomic, strong) NSArray *rgShown;
@property (nonatomic, strong) NSMutableOrderedSet *rgPicked;
@property (nonatomic, assign) NSInteger rgState;           // 0 loading, 1 loaded, 2 failed
@property (nonatomic, assign) BOOL rgSaving;
@property (nonatomic, weak) UILabel *rgChatsTitle;
@property (nonatomic, strong) UITableView *rgPicker;
@end

@implementation RGFolderViewController

- (id)initWithFolder:(NSInteger)folderId chat:(long long)chatId {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgFolderId = folderId;
        _rgPreset = chatId;
        _rgPicked = [NSMutableOrderedSet orderedSet];
        _rgChats = _rgShown = @[];
        self.title = folderId ? RGL(@"Edit Folder") : RGL(@"New Folder");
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
    f.returnKeyType = UIReturnKeyDone;
    f.backgroundColor = [UIColor clearColor];
    RGStyleField(f);
    return f;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Save")
        style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.rgName = [self field:RGL(@"Folder name")];
    self.rgName.autocapitalizationType = UITextAutocapitalizationTypeWords;
    self.rgSearch = [self field:RGL(@"Search chats")];
    self.rgSearch.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.rgSearch addTarget:self action:@selector(filter) forControlEvents:UIControlEventEditingChanged];
    UITableView *picker = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 300, kPickerH) style:UITableViewStylePlain];
    picker.dataSource = self;
    picker.delegate = self;
    picker.rowHeight = kPickerRow;
    picker.backgroundColor = RGColor(0xffffff, 0x1b2128);
    picker.separatorColor = RGColor(0xe0e0e0, 0x0b0f14);
    picker.layer.cornerRadius = 9;
    picker.layer.masksToBounds = YES;   // (one box: the grouped cell's round corners)
    self.rgPicker = picker;
    [self load];
}

- (void)load {
    self.rgState = 0;
    NSString *path = self.rgFolderId ? [NSString stringWithFormat:@"/api/v1/folders/%ld", (long)self.rgFolderId]
        : [NSString stringWithFormat:@"/api/v1/folders/new?chat=%lld", self.rgPreset];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        NSArray *chats = [json isKindOfClass:[NSDictionary class]] ? json[@"chats"] : nil;
        if (![chats isKindOfClass:[NSArray class]]) {
            self.rgState = 2;
            [self.rgPicker reloadData];
            return;
        }
        self.rgState = 1;
        self.rgChats = chats;
        if (!self.rgName.text.length && [json[@"name"] isKindOfClass:[NSString class]]) self.rgName.text = json[@"name"];
        for (id c in [json[@"chatIds"] isKindOfClass:[NSArray class]] ? json[@"chatIds"] : @[]) {
            if ([c isKindOfClass:[NSNumber class]]) [self.rgPicked addObject:c];
        }
        [self filter];
    }];
}

// Chats matching the search line (any word starting with it), ticked first.
- (void)filter {
    NSString *q = [[self.rgSearch.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
    NSMutableArray *ticked = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSDictionary *c in self.rgChats) {
        if (![c isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = [c[@"title"] isKindOfClass:[NSString class]] ? [c[@"title"] lowercaseString] : @"";
        if (q.length && ![name hasPrefix:q] && [name rangeOfString:[@" " stringByAppendingString:q]].location == NSNotFound) continue;
        [([self.rgPicked containsObject:c[@"id"]] ? ticked : rest) addObject:c];
    }
    self.rgShown = [ticked arrayByAddingObjectsFromArray:rest];
    [self.rgPicker reloadData];
    [self.rgPicker setContentOffset:CGPointZero animated:NO];
    self.rgChatsTitle.text = [self tableView:self.tableView titleForHeaderInSection:kSearchSection];
}

#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (tableView == self.rgPicker) return 1;
    return self.rgFolderId ? 4 : 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.rgPicker) return self.rgState == 1 && self.rgShown.count ? self.rgShown.count : 1;
    return 1;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.rgPicker) return kPickerRow;
    return indexPath.section == kChatsSection ? kPickerH : 44;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (tableView == self.rgPicker) return nil;
    if (section == kNameSection) return RGL(@"Name");
    if (section == kSearchSection) {
        return self.rgPicked.count ? [NSString stringWithFormat:RGL(@"Chats · %lu selected"), (unsigned long)self.rgPicked.count] : RGL(@"Chats");
    }
    return nil;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
    if (tableView == self.rgPicker) return;
    if (indexPath.section == kDeleteSection) cell.textLabel.textColor = RGColor(0xd9383a, 0xff6b6b);
}

- (UITableViewCell *)holding:(UIView *)content {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    [content removeFromSuperview];
    [cell.contentView addSubview:content];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.tableView) {
        if (indexPath.section == kNameSection) return [self holding:self.rgName];
        if (indexPath.section == kSearchSection) return [self holding:self.rgSearch];
        if (indexPath.section == kChatsSection) {
            UITableViewCell *cell = [self holding:self.rgPicker];
            self.rgPicker.frame = cell.contentView.bounds;
            self.rgPicker.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            return cell;
        }
    }
    if (tableView == self.tableView && indexPath.section == kDeleteSection) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = RGL(@"Delete Folder");
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        return cell;
    }
    if (self.rgState != 1 || !self.rgShown.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.text = self.rgState == 0 ? RGL(@"Loading chats...") : self.rgState == 2 ? RGL(@"Couldn't load the chats. Tap to try again.")
            : RGL(@"No chats match.");
        cell.selectionStyle = self.rgState == 2 ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"chat"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
    NSDictionary *c = self.rgShown[indexPath.row];
    NSString *title = [c[@"title"] isKindOfClass:[NSString class]] ? c[@"title"] : @"";
    cell.textLabel.text = title;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.accessoryType = [self.rgPicked containsObject:c[@"id"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    NSString *url = [c[@"photo"] isKindOfClass:[NSString class]] ? c[@"photo"] : nil;
    UIImage *pic = [RGImages cachedCircle:url side:34];
    cell.imageView.image = pic ?: [RGFormat avatarForTitle:title colorId:[c[@"color"] isKindOfClass:[NSNumber class]] ? [c[@"color"] integerValue] : -1
        chatId:[c[@"id"] longLongValue] saved:[c[@"saved"] boolValue] side:34];
    if (url.length && !pic) {
        NSNumber *chatId = c[@"id"];
        __weak UITableViewCell *weakCell = cell;
        __weak RGFolderViewController *weakSelf = self;
        [RGImages circle:url side:34 done:^(UIImage *image) {
            NSUInteger row = [weakSelf.rgShown indexOfObject:c];
            if (image && row != NSNotFound && [weakSelf.rgShown[row][@"id"] isEqual:chatId] &&
                [[weakSelf.rgPicker indexPathForCell:weakCell] isEqual:[NSIndexPath indexPathForRow:row inSection:0]])
                weakCell.imageView.image = image;
        }];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (tableView == self.tableView) {
        if (indexPath.section == kNameSection) [self.rgName becomeFirstResponder];
        if (indexPath.section == kSearchSection) [self.rgSearch becomeFirstResponder];
        if (indexPath.section != kDeleteSection) return;
    }
    if (tableView == self.tableView) {
        [self.view endEditing:YES];
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Delete this folder? Its chats stay in your chat list.")
            delegate:self cancelButtonTitle:RGL(@"Cancel") destructiveButtonTitle:RGL(@"Delete Folder") otherButtonTitles:nil];
        [sheet showInView:self.view.window];
        return;
    }
    if (self.rgState == 2) { [self load]; [self.rgPicker reloadData]; return; }
    if (self.rgState != 1 || indexPath.row >= (NSInteger)self.rgShown.count) return;
    NSNumber *chatId = self.rgShown[indexPath.row][@"id"];
    if ([self.rgPicked containsObject:chatId]) [self.rgPicked removeObject:chatId];
    else [self.rgPicked addObject:chatId];
    [tableView cellForRowAtIndexPath:indexPath].accessoryType =
        [self.rgPicked containsObject:chatId] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    self.rgChatsTitle.text = [self tableView:tableView titleForHeaderInSection:kSearchSection];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [field resignFirstResponder];
    return NO;
}

- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)text {
    return field != self.rgName || field.text.length - range.length + text.length <= 12 || text.length == 0;
}

#pragma mark - saving

- (void)busy:(BOOL)busy {
    self.rgSaving = busy;
    if (busy) {
        UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        [spin startAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spin];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Save")
            style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    }
}

- (void)save {
    if (self.rgSaving) return;
    NSString *name = [self.rgName.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *problem = !name.length ? RGL(@"Enter a folder name.") : !self.rgPicked.count ? RGL(@"Choose at least one chat.") : nil;
    if (problem) {
        [[[UIAlertView alloc] initWithTitle:nil message:problem delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    [self.view endEditing:YES];
    [self busy:YES];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSNumber *n in self.rgPicked) [ids addObject:[n description]];
    NSDictionary *fields = @{ @"id": @(self.rgFolderId), @"name": name, @"chats": [ids componentsJoinedByString:@","] };
    [[RGAPI shared] post:@"/api/v1/folders/save" fields:fields done:^(NSInteger status, id json, NSString *error) {
        [self busy:NO];
        if (error) {
            [[[UIAlertView alloc] initWithTitle:RGL(@"Not saved") message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        [self.navigationController popViewControllerAnimated:YES];
    }];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index != sheet.destructiveButtonIndex) return;
    [self busy:YES];
    NSString *path = [NSString stringWithFormat:@"/api/v1/folders/%ld/delete", (long)self.rgFolderId];
    [[RGAPI shared] post:path fields:@{} done:^(NSInteger status, id json, NSString *error) {
        [self busy:NO];
        if (error) {
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        [self.navigationController popViewControllerAnimated:YES];
    }];
}

#pragma mark - section titles

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (tableView == self.rgPicker) return nil;
    UILabel *label = nil;
    UIView *v = RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, &label);
    if (section == kSearchSection) self.rgChatsTitle = label;
    return v;
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    if (tableView == self.rgPicker) return 0;
    return RGGroupTitleHeight([self tableView:tableView titleForHeaderInSection:section], YES);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return tableView == self.rgPicker ? 0 : 10;
}

@end
