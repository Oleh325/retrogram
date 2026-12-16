#import "RGLang.h"
#import "RGProfileViewController.h"
#import "RGSettingsViewController.h"
#import "RGPhotoViewer.h"
#import "RGLoader.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"

static const CGFloat kPhotoSide = 90;
static const NSInteger kPhotoTakeSheet = 1, kPhotoMenuSheet = 2;

enum { kNameSection, kBioSection, kUsernameSection, kSections };

@interface RGProfileViewController ()
@property (nonatomic, strong) NSDictionary *rgSettings;
@property (nonatomic, strong) UITextField *rgFirst, *rgLast, *rgUsername;
@property (nonatomic, strong) UITextView *rgBio;
@property (nonatomic, strong) UIImageView *rgPhoto;
@property (nonatomic, strong) RGLoader *rgPhotoLoader;      // while a new photo uploads
@property (nonatomic, strong) UILabel *rgPhotoCount;
@property (nonatomic, copy) NSString *rgPhotoURL;
@property (nonatomic, assign) BOOL rgEdited, rgSaving, rgUploading;
@property (nonatomic, weak) RGPhotoViewer *rgViewer;         // the gallery, while open
@property (nonatomic, strong) NSDictionary *rgHeldItem;
@property (nonatomic, strong) RGLoader *rgWaiting;           // until the profile is here
@property (nonatomic, weak) UILabel *rgBioFooter;            // "N left"
@property (nonatomic, strong) UIImage *rgHeldImage;
@end

@implementation RGProfileViewController

- (id)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = RGL(@"Edit Profile");
        _rgSettings = [RGSettingsViewController lastSettings];
    }
    return self;
}

- (UITextField *)field:(NSString *)placeholder {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(10, 0, 280, 44)];
    f.placeholder = placeholder;
    f.font = [UIFont systemFontOfSize:17];
    f.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.returnKeyType = UIReturnKeyNext;
    f.delegate = self;
    f.backgroundColor = [UIColor clearColor];
    RGStyleField(f);
    [f addTarget:self action:@selector(edited) forControlEvents:UIControlEventEditingChanged];
    return f;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Save")
        style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.navigationItem.rightBarButtonItem.enabled = NO;

    self.rgFirst = [self field:RGL(@"First name (required)")];
    self.rgFirst.autocapitalizationType = UITextAutocapitalizationTypeWords;
    self.rgLast = [self field:RGL(@"Last name")];
    self.rgLast.autocapitalizationType = UITextAutocapitalizationTypeWords;
    self.rgUsername = [self field:@"username"];
    self.rgUsername.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.rgUsername.autocorrectionType = UITextAutocorrectionTypeNo;
    self.rgUsername.returnKeyType = UIReturnKeyDone;
    UILabel *at = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 16, 44)];
    at.text = @"@";
    at.font = [UIFont systemFontOfSize:17];
    at.textColor = RGColor(0x8a939c, 0x8b96a2);
    at.backgroundColor = [UIColor clearColor];
    self.rgUsername.leftView = at;
    self.rgUsername.leftViewMode = UITextFieldViewModeAlways;
    self.rgBio = [[UITextView alloc] initWithFrame:CGRectMake(2, 2, 296, 84)];
    self.rgBio.font = [UIFont systemFontOfSize:17];
    self.rgBio.backgroundColor = [UIColor clearColor];
    self.rgBio.textColor = RGColor(0x000000, 0xe8eaed);
    if ([RGTheme dark]) self.rgBio.keyboardAppearance = UIKeyboardAppearanceAlert;
    self.rgBio.delegate = self;

    self.tableView.tableHeaderView = [self photoHeader];
    if (self.rgSettings) {
        [self fill];
    } else {
        // Nothing kept yet: the loader alone, not empty fields under a "?".
        self.tableView.tableHeaderView.hidden = YES;
        RGLoader *wait = [[RGLoader alloc] initWithSide:44];
        wait.rgState = RGLoaderBusy;
        wait.center = CGPointMake(160, 150);
        [self.tableView addSubview:wait];
        self.rgWaiting = wait;
    }
    [self loadSettings];
}

// The profile from the server; tried again every 3 s while it can't be
// reached (and nothing is shown yet).
- (void)loadSettings {
    __weak RGProfileViewController *weakSelf = self;
    [[RGAPI shared] get:@"/api/v1/settings" done:^(NSInteger status, id json, NSString *error) {
        RGProfileViewController *me = weakSelf;
        if (!me) return;
        if (![json isKindOfClass:[NSDictionary class]] || !json[@"name"]) {
            if (me.rgWaiting) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [weakSelf loadSettings]; });
            }
            return;
        }
        BOOL first = me.rgWaiting != nil;
        [me.rgWaiting removeFromSuperview];
        me.rgWaiting = nil;
        me.tableView.tableHeaderView.hidden = NO;
        [me showSettings:json];
        if (first) [me.tableView reloadData];
    }];
}

// The picture (a tap opens the gallery), "N photos", Choose a New Photo.
- (UIView *)photoHeader {
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 178)];
    head.backgroundColor = [UIColor clearColor];
    UIImageView *photo = [[UIImageView alloc] initWithFrame:CGRectMake((320 - kPhotoSide) / 2, 16, kPhotoSide, kPhotoSide)];
    photo.userInteractionEnabled = YES;
    [photo addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openPhotos)]];
    [head addSubview:photo];
    self.rgPhoto = photo;
    RGLoader *loader = [[RGLoader alloc] initWithSide:44];
    loader.center = photo.center;
    loader.rgState = RGLoaderHidden;
    [head addSubview:loader];
    self.rgPhotoLoader = loader;
    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(10, 112, 300, 18)];
    count.font = [UIFont systemFontOfSize:13];
    count.textAlignment = NSTextAlignmentCenter;
    count.textColor = RGColor(0x4c566c, 0x8b96a2);
    count.backgroundColor = [UIColor clearColor];
    [head addSubview:count];
    self.rgPhotoCount = count;
    UIButton *choose = [UIButton buttonWithType:UIButtonTypeCustom];
    choose.frame = CGRectMake(60, 132, 200, 36);
    choose.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [choose setTitle:RGL(@"Choose a New Photo") forState:UIControlStateNormal];
    [choose setTitleColor:RGColor(0x3a6aa3, 0x6fb0f0) forState:UIControlStateNormal];
    [choose setTitleColor:RGColor(0x1d3f66, 0x9ec6f0) forState:UIControlStateHighlighted];
    [choose addTarget:self action:@selector(choosePhoto) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:choose];
    return head;
}

- (void)showSettings:(NSDictionary *)settings {
    self.rgSettings = settings;
    [RGSettingsViewController setLastSettings:settings];
    [self fill];
}

// The fields from the settings, unless the user has started typing; the
// photo and its count always.
- (void)fill {
    NSDictionary *s = self.rgSettings;
    if (!self.rgEdited) {
        self.rgFirst.text = [s[@"first"] isKindOfClass:[NSString class]] ? s[@"first"] : @"";
        self.rgLast.text = [s[@"last"] isKindOfClass:[NSString class]] ? s[@"last"] : @"";
        self.rgUsername.text = [s[@"username"] isKindOfClass:[NSString class]] ? s[@"username"] : @"";
        self.rgBio.text = [s[@"bio"] isKindOfClass:[NSString class]] ? s[@"bio"] : @"";
    }
    NSString *name = [s[@"name"] isKindOfClass:[NSString class]] ? s[@"name"] : @"";
    NSString *url = [s[@"photo"] isKindOfClass:[NSString class]] ? s[@"photo"] : nil;
    UIImage *pic = [RGImages cachedCircle:url side:kPhotoSide];
    if (pic) self.rgPhoto.image = pic;
    else if (![self.rgPhotoURL isEqualToString:url] || !self.rgPhoto.image)
        self.rgPhoto.image = [RGFormat avatarForTitle:name colorId:[s[@"color"] integerValue] chatId:[s[@"id"] longLongValue] saved:NO side:kPhotoSide];
    if (url.length && !pic && ![self.rgPhotoURL isEqualToString:url]) {
        __weak RGProfileViewController *weakSelf = self;
        [RGImages circle:url side:kPhotoSide done:^(UIImage *image) {
            if (image && [weakSelf.rgPhotoURL isEqualToString:url]) weakSelf.rgPhoto.image = image;
        }];
    }
    self.rgPhotoURL = url;
    NSUInteger n = [s[@"photos"] isKindOfClass:[NSArray class]] ? [s[@"photos"] count] : 0;
    self.rgPhotoCount.text = n > 1 ? RGPlural(n, @"%ld photo · tap to see them", @"%ld photos · tap to see them") : @"";
    [self textViewFooter];
}

// The bio's "N left" line, without reloading the box (that would take the
// keyboard away).
- (void)textViewFooter {
    self.rgBioFooter.text = [self tableView:self.tableView titleForFooterInSection:kBioSection];
}

- (NSInteger)bioMax {
    NSInteger max = [self.rgSettings[@"bioMax"] integerValue];
    return max > 0 ? max : 70;
}

- (void)edited {
    self.rgEdited = YES;
    self.navigationItem.rightBarButtonItem.enabled = !self.rgSaving;
}

#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.rgSettings ? kSections : 0; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == kNameSection ? 2 : 1;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == kBioSection ? 88 : 44;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == kNameSection ? RGL(@"Name") : section == kBioSection ? RGL(@"Bio") : RGL(@"Username");
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == kBioSection) {
        NSInteger left = [self bioMax] - (NSInteger)self.rgBio.text.length;
        return [NSString stringWithFormat:RGL(@"A few words about you, up to %ld characters (%ld left)."), (long)[self bioMax], (long)MAX(0, left)];
    }
    if (section == kUsernameSection)
        return RGL(@"People can find you by it and write to you without your phone number. 5–32 characters: a–z, 0–9 and underscores.");
    return nil;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section { RGStyleGroupedTitle(view); }
- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section { RGStyleGroupedTitle(view); }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *content = indexPath.section == kBioSection ? self.rgBio
        : indexPath.section == kUsernameSection ? self.rgUsername
        : indexPath.row == 0 ? self.rgFirst : self.rgLast;
    [content removeFromSuperview];
    [cell.contentView addSubview:content];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kBioSection) [self.rgBio becomeFirstResponder];
}

#pragma mark - typing

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field == self.rgFirst) [self.rgLast becomeFirstResponder];
    else if (field == self.rgLast) [self.rgBio becomeFirstResponder];
    else [field resignFirstResponder];
    return NO;
}

- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)text {
    NSUInteger max = field == self.rgUsername ? 32 : 64;
    return field.text.length - range.length + text.length <= max || text.length == 0;
}

// A bio is one line (Return goes on to the username), at most bioMax long.
- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if ([text rangeOfString:@"\n"].location != NSNotFound) {
        [self.rgUsername becomeFirstResponder];
        return NO;
    }
    return view.text.length - range.length + text.length <= (NSUInteger)[self bioMax] || text.length == 0;
}

- (void)textViewDidChange:(UITextView *)view {
    [self edited];
    [self textViewFooter];
}

#pragma mark - saving

- (void)save {
    NSString *first = [self.rgFirst.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!first.length) {
        [[[UIAlertView alloc] initWithTitle:nil message:RGL(@"Enter a first name.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    [self.view endEditing:YES];
    self.rgSaving = YES;
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    [spin startAnimating];
    UIBarButtonItem *saveButton = self.navigationItem.rightBarButtonItem;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spin];
    NSDictionary *fields = @{ @"first": first, @"last": self.rgLast.text ?: @"",
                              @"bio": self.rgBio.text ?: @"", @"username": self.rgUsername.text ?: @"" };
    [[RGAPI shared] post:@"/api/v1/settings/profile" fields:fields done:^(NSInteger status, id json, NSString *error) {
        self.rgSaving = NO;
        self.navigationItem.rightBarButtonItem = saveButton;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            [[[UIAlertView alloc] initWithTitle:RGL(@"Not saved") message:error ?: RGL(@"Try again.") delegate:nil
                cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        self.rgEdited = NO;
        [self showSettings:json];
        [self.navigationController popViewControllerAnimated:YES];
    }];
}

#pragma mark - a new photo

- (void)choosePhoto {
    if (self.rgUploading) return;
    [self.view endEditing:YES];
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
        [self pickFrom:UIImagePickerControllerSourceTypePhotoLibrary];
        return;
    }
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:RGL(@"Cancel")
        destructiveButtonTitle:nil otherButtonTitles:RGL(@"Take Photo"), RGL(@"Choose Existing"), nil];
    sheet.tag = kPhotoTakeSheet;
    [sheet showInView:self.view.window];
}

- (void)pickFrom:(UIImagePickerControllerSourceType)source {
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = source;
    picker.allowsEditing = YES;   // iOS's own Move and Scale: a square
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (image) [self upload:image];
}

// The square drawn at 640 x 640 (drawing also turns it upright), sent as
// a JPEG; the server sets it as the profile photo.
- (void)upload:(UIImage *)image {
    CGFloat side = 640;
    CGSize size = image.size;
    CGFloat k = MAX(side / size.width, side / size.height);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1);
    [image drawInRect:CGRectMake((side - size.width * k) / 2, (side - size.height * k) / 2, size.width * k, size.height * k)];
    UIImage *square = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *jpeg = UIImageJPEGRepresentation(square, 0.9f);
    if (!jpeg) return;
    self.rgUploading = YES;
    self.rgPhoto.image = [self circle:square];   // shown at once, under the loader
    self.rgPhotoURL = nil;
    self.rgPhotoLoader.rgState = RGLoaderBusy;
    [[RGAPI shared] upload:@"/api/v1/settings/photo" name:@"photo" data:jpeg type:@"image/jpeg"
                      done:^(NSInteger status, id json, NSString *error) {
        self.rgUploading = NO;
        self.rgPhotoLoader.rgState = RGLoaderHidden;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            [[[UIAlertView alloc] initWithTitle:RGL(@"Photo not set") message:error ?: RGL(@"Try again.") delegate:nil
                cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            self.rgPhotoURL = nil;
            self.rgPhoto.image = nil;
            [self fill];
            return;
        }
        UIImage *mine = self.rgPhoto.image;
        [self showSettings:json];
        // (The server's copy loads in the background; ours stays meanwhile.)
        if (![RGImages cachedCircle:self.rgPhotoURL side:kPhotoSide]) self.rgPhoto.image = mine;
    }];
}

- (UIImage *)circle:(UIImage *)image {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(kPhotoSide, kPhotoSide), NO, 0);
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, kPhotoSide, kPhotoSide)] addClip];
    [image drawInRect:CGRectMake(0, 0, kPhotoSide, kPhotoSide)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

#pragma mark - the gallery

- (void)openPhotos {
    NSArray *photos = [self.rgSettings[@"photos"] isKindOfClass:[NSArray class]] ? self.rgSettings[@"photos"] : @[];
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *p in photos) {
        if (![p isKindOfClass:[NSDictionary class]] || ![p[@"full"] isKindOfClass:[NSString class]]) continue;
        [items addObject:@{ @"full": p[@"full"], @"photoId": [p[@"id"] description] ?: @"" }];
    }
    if (!items.count) {
        [self choosePhoto];
        return;
    }
    RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithItems:items index:0];
    __weak RGProfileViewController *weakSelf = self;
    viewer.onHold = ^(RGPhotoViewer *v, NSDictionary *item, UIImage *image) {
        [weakSelf photoHeld:item image:image in:v];
    };
    self.rgViewer = viewer;
    [self presentViewController:viewer animated:YES completion:nil];
}

- (void)photoHeld:(NSDictionary *)item image:(UIImage *)image in:(RGPhotoViewer *)viewer {
    self.rgHeldItem = item;
    self.rgHeldImage = image;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil
        destructiveButtonTitle:nil otherButtonTitles:nil];
    if (image) [sheet addButtonWithTitle:RGL(@"Save Image")];
    sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kPhotoMenuSheet;
    [sheet showInView:viewer.view];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    if (sheet.tag == kPhotoTakeSheet) {
        [self pickFrom:[title isEqualToString:RGL(@"Take Photo")] ? UIImagePickerControllerSourceTypeCamera : UIImagePickerControllerSourceTypePhotoLibrary];
        return;
    }
    if ([title isEqualToString:RGL(@"Save Image")] && self.rgHeldImage) {
        UIImageWriteToSavedPhotosAlbum(self.rgHeldImage, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
    } else if (index == sheet.destructiveButtonIndex) {
        NSString *photoId = self.rgHeldItem[@"photoId"];
        if (!photoId.length) return;
        [[RGAPI shared] post:@"/api/v1/settings/photo/delete" fields:@{ @"id": photoId } done:^(NSInteger status, id json, NSString *error) {
            if (error || ![json isKindOfClass:[NSDictionary class]]) {
                [[[UIAlertView alloc] initWithTitle:RGL(@"Not deleted") message:error ?: RGL(@"Try again.") delegate:nil
                    cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
                return;
            }
            [self.rgViewer close];
            self.rgPhotoURL = nil;
            [self showSettings:json];
        }];
    }
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
    if (!error) return;
    [[[UIAlertView alloc] initWithTitle:RGL(@"Not saved")
        message:RGL(@"Retrogram may not have access to your photos: Settings > Privacy > Photos.") delegate:nil
        cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

#pragma mark - section titles (0.6.2: drawn by the app)

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForHeaderInSection:section], YES);
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    UILabel *label = nil;
    UIView *v = RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, &label);
    if (section == kBioSection) self.rgBioFooter = label;
    return v;
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}

@end
