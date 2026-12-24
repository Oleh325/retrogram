#import "RGFiles.h"
#import "RGTheme.h"
#import "RGLang.h"
#import "RGAlert.h"
#import "RGMediaRow.h"
#import "RGForwardViewController.h"
#import "RGAPI.h"
#import "RGJSON.h"
#import "RGStickers.h"
#import "RGChatListViewController.h"
#import "RGChatViewController+Private.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>

#pragma mark - music

@interface RGMusicPicker () <MPMediaPickerControllerDelegate>
@property (nonatomic, copy) void (^done)(NSArray *items);
@property (nonatomic, assign) NSUInteger max;
@end

static RGMusicPicker *showingPicker;   // (kept while iOS's picker shows)

@implementation RGMusicPicker

+ (void)pickFrom:(UIViewController *)screen max:(NSUInteger)max done:(void (^)(NSArray *items))done {
    MPMediaPickerController *picker = [[MPMediaPickerController alloc] initWithMediaTypes:MPMediaTypeMusic];
    picker.allowsPickingMultipleItems = max > 1;
    picker.prompt = max > 1 ? [NSString stringWithFormat:RGL(@"Up to %ld songs"), (long)max] : nil;
    RGMusicPicker *me = [[RGMusicPicker alloc] init];
    me.done = done;
    me.max = max;
    picker.delegate = me;
    showingPicker = me;
    [screen presentViewController:picker animated:YES completion:nil];
}

- (void)mediaPicker:(MPMediaPickerController *)picker didPickMediaItems:(MPMediaItemCollection *)collection {
    NSArray *items = collection.items;
    if (items.count > self.max) items = [items subarrayWithRange:NSMakeRange(0, self.max)];
    void (^done)(NSArray *) = self.done;
    [picker dismissViewControllerAnimated:YES completion:^{ if (done) done(items); }];
    showingPicker = nil;
}

- (void)mediaPickerDidCancel:(MPMediaPickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
    showingPicker = nil;
}

+ (void)export:(id)item to:(NSString *)path done:(void (^)(NSString *error))done {
    MPMediaItem *song = item;
    NSURL *url = [song valueForProperty:MPMediaItemPropertyAssetURL];
    NSString *cant = RGL(@"This song can't be sent: it's protected, or not on the phone.");
    if (!url) { done(cant); return; }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    if (asset.hasProtectedContent) { done(cant); return; }
    AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetAppleM4A];
    if (!export) { done(cant); return; }
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    export.outputURL = [NSURL fileURLWithPath:path];
    export.outputFileType = AVFileTypeAppleM4A;
    export.metadata = asset.commonMetadata;   // (title, artist, the cover)
    [export exportAsynchronouslyWithCompletionHandler:^{
        BOOL ok = export.status == AVAssetExportSessionStatusCompleted;
        if (!ok) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok ? nil : RGL(@"This song couldn't be read.")); });
    }];
}

@end

#pragma mark - files

// What the browser's screens share: the ticked paths, in order.
@interface RGFilePick : NSObject
@property (nonatomic, strong) NSMutableArray *paths;
@property (nonatomic, assign) NSUInteger max;
@property (nonatomic, copy) void (^done)(NSArray *paths);
@end

@implementation RGFilePick
@end

@interface RGFileBrowser ()
@property (nonatomic, copy) NSString *rgFolder;     // nil: the root (Documents + the phone's places)
@property (nonatomic, strong) RGFilePick *rgPick;
@property (nonatomic, strong) NSArray *rgPlaces;    // the root's: [{ title, path }]
@property (nonatomic, strong) NSArray *rgEntries;   // [{ name, path, folder, size, date }]
@property (nonatomic, copy) NSString *rgProblem;
@end

static NSString *documentsFolder(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

@implementation RGFileBrowser

+ (UINavigationController *)browserWithMax:(NSUInteger)max done:(void (^)(NSArray *paths))done {
    RGFilePick *pick = [[RGFilePick alloc] init];
    pick.paths = [NSMutableArray array];
    pick.max = MAX(max, (NSUInteger)1);
    pick.done = done;
    RGFileBrowser *root = [[RGFileBrowser alloc] initWithFolder:nil pick:pick];
    return [[UINavigationController alloc] initWithRootViewController:root];
}

- (id)initWithFolder:(NSString *)folder pick:(RGFilePick *)pick {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgFolder = [folder copy];
        _rgPick = pick;
        self.title = folder ? ([folder isEqualToString:@"/"] ? @"/" : folder.lastPathComponent) : RGL(@"Files");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.rowHeight = 52;
    if (!self.rgFolder)
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Send") style:UIBarButtonItemStyleDone target:self action:@selector(send)];
    [self load];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateSend];
    [self.tableView reloadData];   // (ticks made on other screens)
}

- (void)updateSend {
    NSUInteger n = self.rgPick.paths.count;
    self.navigationItem.rightBarButtonItem.title = n ? [NSString stringWithFormat:RGL(@"Send (%ld)"), (long)n] : RGL(@"Send");
    self.navigationItem.rightBarButtonItem.enabled = n > 0;
}

// Folders the app may read besides its own (a jailbroken phone's).
+ (NSArray *)places {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *out = [NSMutableArray array];
    if ([fm contentsOfDirectoryAtPath:@"/var/mobile/Media" error:NULL].count) [out addObject:@{ @"title": RGL(@"Phone"), @"path": @"/var/mobile/Media" }];
    if ([fm contentsOfDirectoryAtPath:@"/" error:NULL].count > 3) [out addObject:@{ @"title": RGL(@"File System"), @"path": @"/" }];
    return out;
}

- (void)load {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *folder = self.rgFolder ?: documentsFolder();
    if (!self.rgFolder) self.rgPlaces = [RGFileBrowser places];
    NSError *error = nil;
    NSArray *names = [fm contentsOfDirectoryAtPath:folder error:&error];
    if (!names) {
        self.rgEntries = @[];
        self.rgProblem = self.rgFolder ? RGL(@"This folder can't be opened.") : RGL(@"Put files here with iTunes (File Sharing), or save them from chats.");
        return;
    }
    NSMutableArray *list = [NSMutableArray array];
    for (NSString *name in names) {
        if ([name hasPrefix:@"."]) continue;
        // (Documents/Inbox holds what other apps handed over: shown too.)
        NSString *p = [folder stringByAppendingPathComponent:name];
        BOOL dir = NO;
        if (![fm fileExistsAtPath:p isDirectory:&dir]) continue;
        NSDictionary *attrs = [fm attributesOfItemAtPath:p error:NULL];
        [list addObject:@{ @"name": name, @"path": p, @"folder": @(dir), @"size": @(dir ? 0 : [attrs fileSize]),
            @"date": [attrs fileModificationDate] ?: [NSDate distantPast] }];
    }
    [list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        if ([a[@"folder"] boolValue] != [b[@"folder"] boolValue]) return [a[@"folder"] boolValue] ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    self.rgEntries = list;
    self.rgProblem = list.count ? nil : self.rgFolder ? RGL(@"This folder is empty.") : RGL(@"Put files here with iTunes (File Sharing), or save them from chats.");
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)send {
    NSArray *paths = [self.rgPick.paths copy];
    void (^done)(NSArray *) = self.rgPick.done;
    [self dismissViewControllerAnimated:YES completion:^{ if (done && paths.count) done(paths); }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return self.rgFolder ? 0 : self.rgPlaces.count;
    return self.rgEntries.count ?: (self.rgProblem ? 1 : 0);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"file"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"file"];
    cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
    cell.detailTextLabel.textColor = RGColor(0x808080, 0x8b96a2);
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    cell.imageView.image = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleBlue;
    if (path.section == 0) {
        NSDictionary *p = self.rgPlaces[path.row];
        cell.textLabel.text = p[@"title"];
        cell.detailTextLabel.text = p[@"path"];
        cell.imageView.image = [RGFiles fileTile:@"" side:36];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (!self.rgEntries.count) {
        cell.textLabel.text = nil;
        cell.detailTextLabel.text = self.rgProblem;
        cell.detailTextLabel.numberOfLines = 2;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *e = self.rgEntries[path.row];
    cell.textLabel.text = e[@"name"];
    cell.detailTextLabel.numberOfLines = 1;
    if ([e[@"folder"] boolValue]) {
        cell.detailTextLabel.text = nil;
        cell.imageView.image = [RGFiles fileTile:@"" side:36];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        static NSDateFormatter *df;
        if (!df) { df = [[NSDateFormatter alloc] init]; df.dateStyle = NSDateFormatterShortStyle; df.timeStyle = NSDateFormatterShortStyle; }
        df.locale = [RGLang locale];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@, %@", [RGMediaRow sizeText:[e[@"size"] longLongValue]], [df stringFromDate:e[@"date"]]];
        cell.imageView.image = [RGFiles fileTile:[e[@"name"] pathExtension] side:36];
        cell.accessoryType = [self.rgPick.paths containsObject:e[@"path"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.section == 0) {
        [self.navigationController pushViewController:[[RGFileBrowser alloc] initWithFolder:self.rgPlaces[path.row][@"path"] pick:self.rgPick] animated:YES];
        return;
    }
    if (!self.rgEntries.count) return;
    NSDictionary *e = self.rgEntries[path.row];
    if ([e[@"folder"] boolValue]) {
        [self.navigationController pushViewController:[[RGFileBrowser alloc] initWithFolder:e[@"path"] pick:self.rgPick] animated:YES];
        return;
    }
    NSString *p = e[@"path"];
    if ([self.rgPick.paths containsObject:p]) [self.rgPick.paths removeObject:p];
    else {
        if (![[NSFileManager defaultManager] isReadableFileAtPath:p]) { RGAlert(nil, RGL(@"This file couldn't be read.")); return; }
        if ([e[@"size"] longLongValue] > 2000LL * 1024 * 1024) { RGAlert(nil, RGL(@"That file is too big (at most 2000 MB).")); return; }
        if (self.rgPick.paths.count >= self.rgPick.max) {
            RGAlert(nil, [NSString stringWithFormat:RGL(@"Up to %ld files at a time."), (long)self.rgPick.max]);
            return;
        }
        [self.rgPick.paths addObject:p];
    }
    [tableView reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
    [self updateSend];
}

@end

#pragma mark - tiles, Open in

static NSURL *pendingFile;
static NSString *pendingLink;

@implementation RGFiles

+ (UIImage *)fileTile:(NSString *)ext side:(CGFloat)side {
    static NSCache *made;
    if (!made) made = [[NSCache alloc] init];
    ext = [ext.uppercaseString substringToIndex:MIN(ext.length, (NSUInteger)4)];
    NSString *key = [NSString stringWithFormat:@"%@|%.0f|%lu", ext, side, (unsigned long)RGThemeIndex];
    UIImage *have = [made objectForKey:key];
    if (have) return have;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    BOOL folder = !ext.length;
    UIColor *fill = folder ? RGColor(0x8fb8e0, 0x3f6a94) : RGColor(0x5aa0dc, 0x3d7fb8);
    [fill setFill];
    if (folder) {
        // A folder: a tab and a body.
        CGFloat h = roundf(side * 0.62f), top = roundf((side - h) / 2) + 2;
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, top - 4, side * 0.42f, 8) cornerRadius:2] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, top, side - 4, h) cornerRadius:3] fill];
    } else {
        // A page with a folded corner and the extension.
        CGFloat w = roundf(side * 0.78f), x = roundf((side - w) / 2), fold = roundf(side * 0.24f);
        UIBezierPath *page = [UIBezierPath bezierPath];
        [page moveToPoint:CGPointMake(x, 1)];
        [page addLineToPoint:CGPointMake(x + w - fold, 1)];
        [page addLineToPoint:CGPointMake(x + w, 1 + fold)];
        [page addLineToPoint:CGPointMake(x + w, side - 1)];
        [page addLineToPoint:CGPointMake(x, side - 1)];
        [page closePath];
        [page fill];
        [[UIColor colorWithWhite:1 alpha:0.35f] setFill];
        UIBezierPath *corner = [UIBezierPath bezierPath];
        [corner moveToPoint:CGPointMake(x + w - fold, 1)];
        [corner addLineToPoint:CGPointMake(x + w - fold, 1 + fold)];
        [corner addLineToPoint:CGPointMake(x + w, 1 + fold)];
        [corner closePath];
        [corner fill];
        [[UIColor whiteColor] set];
        UIFont *font = [UIFont boldSystemFontOfSize:roundf(side * (ext.length > 3 ? 0.2f : 0.24f))];
        CGSize s = [ext sizeWithFont:font];
        [ext drawAtPoint:CGPointMake(roundf((side - s.width) / 2), roundf(side * 0.58f - s.height / 2)) withFont:font];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) [made setObject:image forKey:key];
    return image;
}

+ (UIImage *)musicTile:(CGFloat)side {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [RGColor(0x5aa0dc, 0x3d7fb8) setFill];
    CGContextFillRect(c, CGRectMake(0, 0, side, side));
    // Two beamed notes.
    [[UIColor whiteColor] setFill];
    CGFloat u = side / 10;
    CGContextFillEllipseInRect(c, CGRectMake(2.4f * u, 6.2f * u, 2.2f * u, 1.7f * u));
    CGContextFillEllipseInRect(c, CGRectMake(5.9f * u, 5.5f * u, 2.2f * u, 1.7f * u));
    CGContextFillRect(c, CGRectMake(4.0f * u, 2.6f * u, 0.55f * u, 4.5f * u));
    CGContextFillRect(c, CGRectMake(7.5f * u, 1.9f * u, 0.55f * u, 4.5f * u));
    CGContextMoveToPoint(c, 4.0f * u, 2.6f * u);
    CGContextAddLineToPoint(c, 8.05f * u, 1.9f * u);
    CGContextAddLineToPoint(c, 8.05f * u, 2.9f * u);
    CGContextAddLineToPoint(c, 4.0f * u, 3.6f * u);
    CGContextClosePath(c);
    CGContextFillPath(c);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIImage *)thumbOfImageFile:(NSString *)path side:(CGFloat)side {
    NSString *ext = path.pathExtension.lowercaseString;
    if (![@[@"jpg", @"jpeg", @"png", @"gif", @"bmp", @"tif", @"tiff"] containsObject:ext]) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return nil;
    NSDictionary *opts = @{ (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @(side * 2) };
    CGImageRef t = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!t) return nil;
    UIImage *image = [RGChatViewController square:[UIImage imageWithCGImage:t] side:side];
    CGImageRelease(t);
    return image;
}

+ (UINavigationController *)chatsNav {
    UIViewController *root = [UIApplication sharedApplication].keyWindow.rootViewController;
    if (![root isKindOfClass:[UINavigationController class]]) return nil;
    UINavigationController *nav = (UINavigationController *)root;
    return [nav.viewControllers.firstObject isKindOfClass:[RGChatListViewController class]] ? nav : nil;
}

+ (BOOL)openFile:(NSURL *)url {
    if (!url.isFileURL) return NO;
    pendingFile = url;
    UINavigationController *nav = [self chatsNav];
    if (nav) [self chatsShown:nav];
    return YES;
}

+ (BOOL)openURL:(NSURL *)url {
    if (url.isFileURL) return [self openFile:url];
    NSString *s = url.absoluteString;
    // (retrogram://resolve?domain=... = tg://resolve?domain=...)
    if ([url.scheme.lowercaseString isEqualToString:@"retrogram"]) s = [@"tg" stringByAppendingString:[s substringFromIndex:url.scheme.length]];
    if (![RGLinks isTelegramLink:s]) return NO;
    pendingLink = s;
    UINavigationController *nav = [self chatsNav];
    if (nav) [self chatsShown:nav];
    return YES;
}

+ (void)chatsShown:(UINavigationController *)nav {
    if (pendingLink && nav) {
        NSString *link = pendingLink;
        pendingLink = nil;
        [nav dismissViewControllerAnimated:NO completion:nil];
        [RGLinks open:link in:nav];
    }
    NSURL *url = pendingFile;
    if (!url || !nav) return;
    pendingFile = nil;
    NSString *path = url.path;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    __weak UINavigationController *weakNav = nav;
    RGForwardViewController *picker = [[RGForwardViewController alloc] init];
    picker.title = RGL(@"Send to...");
    picker.onPick = ^(NSDictionary *chat) {
        UINavigationController *n = weakNav;
        RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
        [target view];
        [target addFiles:@[path] moving:YES];
        [n dismissViewControllerAnimated:YES completion:nil];
        NSArray *stack = n.viewControllers.count ? @[n.viewControllers[0], target] : @[target];
        [n setViewControllers:stack animated:YES];
    };
    UIViewController *top = nav;
    while (top.presentedViewController) top = top.presentedViewController;
    [top presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
}

@end

@implementation RGLinks

+ (BOOL)isTelegramLink:(NSString *)url {
    NSString *u = [url stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([u.lowercaseString hasPrefix:@"tg:"]) return YES;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
        @"^(?:https?://)?(?:www\\.)?(?:t\\.me|telegram\\.me|telegram\\.dog)(?:/|$)" options:NSRegularExpressionCaseInsensitive error:NULL];
    return [re firstMatchInString:u options:0 range:NSMakeRange(0, u.length)] != nil;
}

+ (NSString *)escaped:(NSString *)s {
    return (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)s, NULL,
        CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8);
}

+ (void)open:(NSString *)url in:(UINavigationController *)nav {
    NSString *u = [url stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![u.lowercaseString hasPrefix:@"tg:"] && [u rangeOfString:@"://"].location == NSNotFound) u = [@"https://" stringByAppendingString:u];
    __weak UINavigationController *weakNav = nav;
    [[RGAPI shared] get:[@"/api/v1/link?url=" stringByAppendingString:[self escaped:u]] done:^(NSInteger status, id json, NSString *error) {
        UINavigationController *n = weakNav;
        NSDictionary *d = RGDict(json);
        if (!n) return;
        if (!d) { RGAlert(nil, error ?: RGL(@"Couldn't open it.")); return; }
        if ([d[@"id"] isKindOfClass:[NSNumber class]]) { [self show:d in:n]; return; }
        if (RGStr(d[@"set"]).length) {
            [RGStickerPack showSet:d[@"set"] in:n.view send:nil];
            return;
        }
        NSDictionary *invite = RGDict(d[@"invite"]);
        if (invite) { [self ask:invite in:n]; return; }
        NSURL *web = [NSURL URLWithString:RGStr(d[@"url"])];
        NSString *scheme = web.scheme.lowercaseString;
        if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) [[UIApplication sharedApplication] openURL:web];
    }];
}

// A chat row (+ msg): the chat, at the message; in the open chat, a jump.
+ (void)show:(NSDictionary *)chat in:(UINavigationController *)nav {
    long long msg = [chat[@"msg"] longLongValue];
    UIViewController *top = nav.topViewController;
    if ([top isKindOfClass:[RGChatViewController class]] && ((RGChatViewController *)top).rgChatId == [chat[@"id"] longLongValue]
        && ![(RGChatViewController *)top rgThread]) {
        if (msg) [(RGChatViewController *)top jumpTo:msg];
        return;
    }
    if ([chat[@"forum"] boolValue] && !msg) {
        [nav pushViewController:[RGChatViewController screenFor:chat] animated:YES];
        return;
    }
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat];
    if (msg) [vc openAt:msg];
    [nav pushViewController:vc animated:YES];
}

static NSDictionary *askedInvite;
static __weak UINavigationController *askedNav;

// A group or channel we're not in: its name and size, then Join.
+ (void)ask:(NSDictionary *)invite in:(UINavigationController *)nav {
    askedInvite = invite;
    askedNav = nav;
    BOOL request = [invite[@"request"] boolValue];
    NSString *join = request ? RGL(@"Request to Join") : [invite[@"channel"] boolValue] ? RGL(@"Join Channel") : RGL(@"Join Group");
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:RGStr(invite[@"title"]) message:RGStr(invite[@"about"])
        delegate:(id)self cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:join, nil];
    [alert show];
}

+ (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)index {
    NSDictionary *invite = askedInvite;
    UINavigationController *nav = askedNav;
    askedInvite = nil;
    if (index == alertView.cancelButtonIndex || !invite) return;
    [[RGAPI shared] post:@"/api/v1/link/join" fields:@{ @"link": RGStr(invite[@"link"]) } done:^(NSInteger status, id json, NSString *error) {
        NSDictionary *d = RGDict(json);
        if (!d) { RGAlert(RGL(@"Couldn't join"), error ?: RGL(@"Try again.")); return; }
        if ([d[@"requested"] boolValue]) { RGAlert(nil, RGL(@"Your request to join was sent.")); return; }
        if ([d[@"id"] isKindOfClass:[NSNumber class]] && nav) [self show:d in:nav];
    }];
}

@end
