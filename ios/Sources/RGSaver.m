#import "RGLang.h"
#import "RGSaver.h"
#import "RGImages.h"
#import "RGMedia.h"
#import "RGAssetPicker.h"
#import <AssetsLibrary/AssetsLibrary.h>

@interface RGSaver ()
@property (nonatomic, strong) NSMutableArray *rgQueue;
@property (nonatomic, assign) NSInteger rgDone, rgFailed;
@property (nonatomic, strong) id rgWait;
@property (nonatomic, assign) NSInteger rgFiles, rgPhotos;
@property (nonatomic, copy) NSString *rgFileDir;   // where this batch's files went   // (1.16.1: what went where)
@property (nonatomic, strong) ALAssetsGroup *rgAlbum;   // 1.13.1: "Telegram" in Photos (found per batch)
@end

static NSString *const kAlbumName = @"Telegram";

@implementation RGSaver

+ (RGSaver *)shared {
    static RGSaver *saver;
    if (!saver) saver = [[RGSaver alloc] init];
    return saver;
}

+ (NSArray *)itemsOf:(NSDictionary *)m {
    NSMutableArray *items = [NSMutableArray array];
    NSArray *photos = [m[@"albumItems"] isKindOfClass:[NSArray class]] && [m[@"albumItems"] count] ? m[@"albumItems"]
        : [m[@"photo"] isKindOfClass:[NSDictionary class]] ? @[m[@"photo"]] : @[];
    for (NSDictionary *p in photos) {
        NSDictionary *media = [p[@"media"] isKindOfClass:[NSDictionary class]] ? p[@"media"] : nil;
        if (media) [items addObject:@{ @"media": media }];
        else if (![p[@"video"] boolValue] && [p[@"full"] length]) [items addObject:@{ @"full": p[@"full"] }];
    }
    NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"] : nil;
    NSString *kind = media[@"kind"];
    if (!photos.count && ([kind isEqual:@"video"] || [kind isEqual:@"note"] || [kind isEqual:@"gif"])) [items addObject:@{ @"media": media }];
    return items;
}

+ (NSArray *)itemsWithFilesOf:(NSDictionary *)m {
    NSArray *items = [self itemsOf:m];
    if (items.count) return items;
    NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"] : nil;
    NSString *kind = media[@"kind"];
    if ([kind isEqual:@"voice"] || [kind isEqual:@"audio"] || [kind isEqual:@"file"]) {
        NSMutableDictionary *item = [@{ @"file": media } mutableCopy];
        if (m[@"date"]) item[@"date"] = m[@"date"];
        return @[item];
    }
    return @[];
}

static NSString *const kSaveFolderKey = @"RGSaveFolder";
static NSString *const kDefaultFolder = @"Documents";   // (1.16.1: the app's own, which iTunes shows; /var/mobile/... is out of reach)

+ (NSString *)saveFolderSetting {
    NSString *s = [[NSUserDefaults standardUserDefaults] stringForKey:kSaveFolderKey];
    return s.length ? s : kDefaultFolder;
}

+ (NSString *)resolve:(NSString *)typed {
    typed = [typed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!typed.length) typed = kDefaultFolder;
    if ([typed hasPrefix:@"~/"]) typed = [typed substringFromIndex:2];
    NSString *path = [typed hasPrefix:@"/"] ? typed : [NSHomeDirectory() stringByAppendingPathComponent:typed];
    return [path stringByStandardizingPath];
}

+ (NSString *)saveFolderPath { return [self resolve:[self saveFolderSetting]]; }

+ (BOOL)setSaveFolder:(NSString *)typed {
    NSString *path = [self resolve:typed];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL] || ![fm isWritableFileAtPath:path]) return NO;
    typed = [typed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!typed.length || [typed isEqualToString:kDefaultFolder]) [[NSUserDefaults standardUserDefaults] removeObjectForKey:kSaveFolderKey];
    else [[NSUserDefaults standardUserDefaults] setObject:typed forKey:kSaveFolderKey];
    return YES;
}

+ (NSString *)titleFor:(NSArray *)items {
    if (!items.count) return nil;
    NSInteger videos = 0;
    for (NSDictionary *i in items) if (i[@"media"]) videos++;
    NSInteger n = items.count;
    if (n == 1) return videos ? RGL(@"Save Video") : RGL(@"Save Photo");
    if (videos == n) return RGPlural(n, @"Save %ld Video", @"Save %ld Videos");
    if (!videos) return RGPlural(n, @"Save %ld Photo", @"Save %ld Photos");
    return RGPlural(n, @"Save %ld Media", @"Save %ld Media");
}

+ (void)save:(NSArray *)items {
    RGSaver *s = [self shared];
    if (s.rgQueue.count) {
        [[[UIAlertView alloc] initWithTitle:nil message:RGL(@"Still saving the last ones.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    s.rgQueue = [items mutableCopy];
    s.rgDone = s.rgFailed = s.rgFiles = s.rgPhotos = 0;
    s.rgFileDir = nil;
    s.rgAlbum = nil;
    // (1.13.1) The album first: found, else made (it may have been
    // deleted in Photos since the last time, so it's looked up each time).
    [s findAlbum:^{ [s saveNext]; }];
}

// One at a time: a photo is fetched whole, a video loaded onto the phone
// first if it isn't there yet.
- (void)saveNext {
    if (!self.rgQueue.count) {
        NSInteger n = self.rgDone, failed = self.rgFailed;
        self.rgQueue = nil;
        NSString *where = self.rgAlbum ? RGL(@"the Telegram album") : RGL(@"your Camera Roll");
        // (1.16.1: files go to the save folder; both: "the Telegram album and ...")
        NSString *dir = self.rgFileDir ?: [RGSaver saveFolderPath];
        if (self.rgFiles && !self.rgPhotos) where = dir;
        else if (self.rgFiles) where = [NSString stringWithFormat:RGL(@"%@ and %@"), where, dir];
        NSString *text = !failed ? (n == 1 ? [NSString stringWithFormat:RGL(@"Saved to %@."), where] : [NSString stringWithFormat:RGL(@"All %ld saved to %@."), (long)n, where])
            : !n ? RGL(@"Couldn't save it. If Retrogram has no access to your photos, allow it in Settings > Privacy > Photos.")
            : [NSString stringWithFormat:RGL(@"%ld saved, %ld couldn't be."), (long)n, (long)failed];
        [[[UIAlertView alloc] initWithTitle:nil message:text delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    NSDictionary *item = self.rgQueue[0];
    [self.rgQueue removeObjectAtIndex:0];
    if ([item[@"image"] isKindOfClass:[UIImage class]]) {   // (one already shown: the viewer's)
        [self writeImage:item[@"image"]];
        return;
    }
    if (item[@"full"]) {
        [RGImages full:item[@"full"] done:^(UIImage *image) {
            if (image) [self writeImage:image];
            else { self.rgFailed++; [self saveNext]; }
        }];
        return;
    }
    BOOL copy = item[@"file"] != nil;
    NSDictionary *media = copy ? item[@"file"] : item[@"media"];
    RGMedia *rm = [RGMedia shared];
    NSString *file = [rm fileFor:media];
    if (file) { if (copy) [self copyFile:file item:item]; else [self saveVideo:file]; return; }
    [rm load:media byHand:NO];
    __weak RGSaver *weakSelf = self;
    self.rgWait = [[NSNotificationCenter defaultCenter] addObserverForName:RGMediaChanged object:[RGMedia keyOf:media] queue:nil usingBlock:^(NSNotification *note) {
        RGSaver *me = weakSelf;
        NSString *have = [rm fileFor:media];
        if (!me || (!have && [rm isLoading:media])) return;
        [[NSNotificationCenter defaultCenter] removeObserver:me.rgWait];
        me.rgWait = nil;
        if (have && copy) [me copyFile:have item:item];
        else if (have) [me saveVideo:have];
        else { me.rgFailed++; [me saveNext]; }
    }];
}

// (1.16.1) A file into the save folder, under its own name (voice: the
// date), never over another one.
- (void)copyFile:(NSString *)file item:(NSDictionary *)item {
    NSDictionary *media = item[@"file"];
    NSString *dir = [RGSaver saveFolderPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    // (A folder the app may not write to: its own Documents/Telegram.)
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL] || ![fm isWritableFileAtPath:dir]) {
        dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    self.rgFileDir = dir;
    NSString *ext = file.pathExtension;
    NSString *name = [media[@"name"] isKindOfClass:[NSString class]] ? [media[@"name"] lastPathComponent] : @"";
    if ([media[@"kind"] isEqual:@"audio"] && ![name.pathExtension.lowercaseString isEqualToString:ext.lowercaseString]) {
        // (Music the server converted: the song's name with the new ending.)
        NSString *base = name.length ? [name stringByDeletingPathExtension]
            : [@[media[@"artist"] ?: @"", media[@"song"] ?: @""] componentsJoinedByString:@" - "];
        name = [base stringByAppendingPathExtension:ext];
    }
    if ([media[@"kind"] isEqual:@"voice"] || !name.length || [name isEqualToString:@"."]) {
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.dateFormat = @"yyyy-MM-dd HH.mm.ss";
        NSDate *when = item[@"date"] ? [NSDate dateWithTimeIntervalSince1970:[item[@"date"] doubleValue]] : [NSDate date];
        name = [NSString stringWithFormat:@"%@ %@.%@", [media[@"kind"] isEqual:@"voice"] ? @"Voice" : @"File", [f stringFromDate:when], ext.length ? ext : @"dat"];
    }
    name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:\r\n"]] componentsJoinedByString:@"_"];
    NSString *target = [dir stringByAppendingPathComponent:name];
    for (NSInteger n = 2; [fm fileExistsAtPath:target] && n < 1000; n++) {
        NSString *alt = [NSString stringWithFormat:@"%@ (%ld)", [name stringByDeletingPathExtension], (long)n];
        if (name.pathExtension.length) alt = [alt stringByAppendingPathExtension:name.pathExtension];
        target = [dir stringByAppendingPathComponent:alt];
    }
    if ([fm copyItemAtPath:file toPath:target error:NULL]) { self.rgDone++; self.rgFiles++; }
    else self.rgFailed++;
    [self saveNext];
}

- (void)saveVideo:(NSString *)file {
    if (UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(file)) {
        __weak RGSaver *weakSelf = self;
        [[RGAssetPicker library] writeVideoAtPathToSavedPhotosAlbum:[NSURL fileURLWithPath:file] completionBlock:^(NSURL *url, NSError *error) {
            [weakSelf saved:url error:error];
        }];
    } else {
        self.rgFailed++;
        [self saveNext];
    }
}

- (void)findAlbum:(void (^)(void))done {
    ALAssetsLibrary *lib = [RGAssetPicker library];
    __block BOOL finished = NO;
    __weak RGSaver *weakSelf = self;
    void (^finish)(ALAssetsGroup *) = ^(ALAssetsGroup *g) {
        if (finished) return;
        finished = YES;
        weakSelf.rgAlbum = g;
        done();
    };
    [lib enumerateGroupsWithTypes:ALAssetsGroupAlbum usingBlock:^(ALAssetsGroup *group, BOOL *stop) {
        if (!group) {
            if (finished) return;
            [lib addAssetsGroupAlbumWithName:kAlbumName resultBlock:^(ALAssetsGroup *made) { finish(made); }
                failureBlock:^(NSError *error) { finish(nil); }];
            return;
        }
        if ([[group valueForProperty:ALAssetsGroupPropertyName] isEqualToString:kAlbumName] && group.editable) {
            *stop = YES;
            finish(group);
        }
    } failureBlock:^(NSError *error) { finish(nil); }];   // (no access: the alert at the end says so)
}

- (void)writeImage:(UIImage *)image {
    __weak RGSaver *weakSelf = self;
    [[RGAssetPicker library] writeImageToSavedPhotosAlbum:image.CGImage orientation:(ALAssetOrientation)image.imageOrientation
        completionBlock:^(NSURL *url, NSError *error) { [weakSelf saved:url error:error]; }];
}

// In the Camera Roll: then into the album too.
- (void)saved:(NSURL *)url error:(NSError *)error {
    if (error || !url) { self.rgFailed++; [self saveNext]; return; }
    self.rgDone++;
    self.rgPhotos++;
    ALAssetsGroup *album = self.rgAlbum;
    if (!album) { [self saveNext]; return; }
    __weak RGSaver *weakSelf = self;
    [[RGAssetPicker library] assetForURL:url resultBlock:^(ALAsset *asset) {
        if (asset) [album addAsset:asset];
        [weakSelf saveNext];
    } failureBlock:^(NSError *e) { [weakSelf saveNext]; }];
}

@end
