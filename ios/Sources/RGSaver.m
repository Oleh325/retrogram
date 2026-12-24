#import "RGLang.h"
#import "RGAlert.h"
#import "RGJSON.h"
#import "RGSaver.h"
#import "RGImages.h"
#import "RGAPI.h"
#import "RGMedia.h"
#import "RGAssetPicker.h"
#import <AssetsLibrary/AssetsLibrary.h>

@interface RGSaver ()
@property (nonatomic, strong) NSMutableArray *rgQueue;
@property (nonatomic, assign) NSInteger rgDone, rgFailed;
@property (nonatomic, strong) id rgWait;
@property (nonatomic, assign) NSInteger rgFiles, rgPhotos;
@property (nonatomic, assign) NSInteger rgFileFailed;   // 1.21.2: failures that weren't the photos'
@property (nonatomic, copy) NSString *rgReason;          // and why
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
        NSDictionary *media = RGDict(p[@"media"]);
        if (media) [items addObject:@{ @"media": media }];
        else if (![p[@"video"] boolValue] && [p[@"full"] length]) [items addObject:@{ @"full": p[@"full"] }];
    }
    NSDictionary *media = RGDict(m[@"media"]);
    NSString *kind = media[@"kind"];
    if (!photos.count && ([kind isEqual:@"video"] || [kind isEqual:@"note"] || [kind isEqual:@"gif"])) [items addObject:@{ @"media": media }];
    return items;
}

+ (NSArray *)itemsWithFilesOf:(NSDictionary *)m {
    NSArray *items = [self itemsOf:m];
    if (items.count) return items;
    NSDictionary *media = RGDict(m[@"media"]);
    NSString *kind = media[@"kind"];
    // (1.21.2) A picture sent as a file: into the photos, as the original.
    if ([kind isEqual:@"file"] && RGStr(media[@"image"]).length) return @[@{ @"imageFile": media }];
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
        RGAlert(nil, RGL(@"Still saving the last ones."));
        return;
    }
    s.rgQueue = [items mutableCopy];
    s.rgDone = s.rgFailed = s.rgFiles = s.rgPhotos = s.rgFileFailed = 0;
    s.rgReason = nil;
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
            // (1.21.2: the photos' hint only when photos failed)
            : !n && self.rgFileFailed == failed ? (self.rgReason.length ? self.rgReason : RGL(@"Couldn't save it."))
            : !n ? RGL(@"Couldn't save it. If Retrogram has no access to your photos, allow it in Settings > Privacy > Photos.")
            : [NSString stringWithFormat:RGL(@"%ld saved, %ld couldn't be."), (long)n, (long)failed];
        RGAlert(nil, text);
        return;
    }
    NSDictionary *item = self.rgQueue[0];
    [self.rgQueue removeObjectAtIndex:0];
    if ([item[@"image"] isKindOfClass:[UIImage class]]) {   // (one already shown: the viewer's)
        [self writeImage:item[@"image"]];
        return;
    }
    if (item[@"full"]) {
        // (1.21.2: the bytes as they came: drawn again, a JPEG lost quality)
        [RGImages bytes:item[@"full"] done:^(NSData *data) { [self writePicture:data]; }];
        return;
    }
    BOOL copy = item[@"file"] != nil;
    NSDictionary *media = copy ? item[@"file"] : item[@"imageFile"] ?: item[@"media"];
    RGMedia *rm = [RGMedia shared];
    NSString *file = [rm fileFor:media];
    if (file) { if (copy) [self copyOrSong:file item:item]; else if (item[@"imageFile"]) [self saveImageFile:file media:media]; else [self saveVideo:file]; return; }
    // (1.21.2: by hand, so another screen showing doesn't drop it and a
    // failure says why; notes are matched by key: the object is another
    // string each time)
    __weak RGSaver *weakSelf = self;
    NSString *key = [RGMedia keyOf:media];
    self.rgWait = [[NSNotificationCenter defaultCenter] addObserverForName:RGMediaChanged object:nil queue:nil usingBlock:^(NSNotification *note) {
        RGSaver *me = weakSelf;
        if (![note.object isEqual:key]) return;
        NSString *have = [rm fileFor:media];
        if (!me || (!have && [rm isLoading:media])) return;
        [[NSNotificationCenter defaultCenter] removeObserver:me.rgWait];
        me.rgWait = nil;
        if (have && copy) [me copyOrSong:have item:item];
        else if (have && item[@"imageFile"]) [me saveImageFile:have media:media];
        else if (have) [me saveVideo:have];
        else { me.rgFailed++; if (copy) me.rgFileFailed++; [me saveNext]; }
    }];
    [rm load:media byHand:YES];
}

// (1.21.2) A song with a cover: the server's copy with the cover, title
// and artist inside (Telegram keeps the cover apart, so the file alone
// has none); the file as it is when that fails.
- (void)copyOrSong:(NSString *)file item:(NSDictionary *)item {
    NSDictionary *media = item[@"file"];
    NSString *url = RGStr(media[@"url"]);
    if (![media[@"kind"] isEqual:@"audio"] || !RGStr(media[@"cover"]).length || !url.length) { [self copyFile:file item:item]; return; }
    NSURL *u = [NSURL URLWithString:[[[RGAPI shared] server] stringByAppendingFormat:@"%@/song", url]];
    if (!u) { [self copyFile:file item:item]; return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:120];
    __weak RGSaver *weakSelf = self;
    [NSURLConnection sendAsynchronousRequest:req queue:[NSOperationQueue mainQueue] completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        RGSaver *me = weakSelf;
        if (!me) return;
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
        NSString *type = http.MIMEType.lowercaseString;
        NSString *ext = [type isEqualToString:@"audio/mpeg"] ? @"mp3" : [type isEqualToString:@"audio/mp4"] ? @"m4a" : nil;
        if (error || http.statusCode != 200 || data.length < 1000 || !ext) { [me copyFile:file item:item]; return; }
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"song-%u.%@", arc4random(), ext]];
        if (![data writeToFile:tmp atomically:YES]) { [me copyFile:file item:item]; return; }
        [me copyFile:tmp item:item];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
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
    NSError *error = nil;
    BOOL ok = [fm copyItemAtPath:file toPath:target error:&error];
    NSString *home = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    if (!ok && ![dir isEqualToString:home]) {
        // (1.21.2) A folder that said it could be written to but refused
        // (the sandbox): the app's own Documents instead.
        [fm createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:NULL];
        self.rgFileDir = home;
        target = [home stringByAppendingPathComponent:name];
        for (NSInteger n = 2; [fm fileExistsAtPath:target] && n < 1000; n++) {
            NSString *alt = [NSString stringWithFormat:@"%@ (%ld)", [name stringByDeletingPathExtension], (long)n];
            if (name.pathExtension.length) alt = [alt stringByAppendingPathExtension:name.pathExtension];
            target = [home stringByAppendingPathComponent:alt];
        }
        ok = [fm copyItemAtPath:file toPath:target error:&error];
    }
    if (ok) { self.rgDone++; self.rgFiles++; }
    else {
        self.rgFailed++;
        self.rgFileFailed++;
        if (error.localizedDescription.length) self.rgReason = [NSString stringWithFormat:@"%@ (%@)", RGL(@"Couldn't save it."), error.localizedDescription];
    }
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

// (1.21.2) A picture's bytes as they are, when the Camera Roll takes
// them (JPEG, PNG, GIF); else drawn again.
static BOOL albumTakes(NSData *data) {
    if (data.length < 8) return NO;
    const unsigned char *b = data.bytes;
    return (b[0] == 0xff && b[1] == 0xd8) || (b[0] == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') || (b[0] == 'G' && b[1] == 'I' && b[2] == 'F');
}

- (void)writePicture:(NSData *)data {
    if (albumTakes(data)) {
        __weak RGSaver *weakSelf = self;
        [[RGAssetPicker library] writeImageDataToSavedPhotosAlbum:data metadata:nil
            completionBlock:^(NSURL *url, NSError *error) { [weakSelf saved:url error:error]; }];
        return;
    }
    UIImage *image = data ? [UIImage imageWithData:data] : nil;
    if (image) [self writeImage:image];
    else { self.rgFailed++; [self saveNext]; }
}

// (1.21.2) A picture sent as a file: the file itself; one the Camera
// Roll can't take (HEIC, WebP) as the server's full-size JPEG.
- (void)saveImageFile:(NSString *)file media:(NSDictionary *)media {
    NSData *data = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:NULL];
    if (albumTakes(data)) { [self writePicture:data]; return; }
    NSString *url = RGStr(media[@"image"]);
    if (!url.length) { self.rgFailed++; [self saveNext]; return; }
    url = [url stringByAppendingString:[url rangeOfString:@"?"].location == NSNotFound ? @"?full=1" : @"&full=1"];
    [RGImages bytes:url done:^(NSData *jpeg) { [self writePicture:jpeg]; }];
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
