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
    s.rgDone = s.rgFailed = 0;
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
    NSDictionary *media = item[@"media"];
    RGMedia *rm = [RGMedia shared];
    NSString *file = [rm fileFor:media];
    if (file) { [self saveVideo:file]; return; }
    [rm load:media byHand:NO];
    __weak RGSaver *weakSelf = self;
    self.rgWait = [[NSNotificationCenter defaultCenter] addObserverForName:RGMediaChanged object:[RGMedia keyOf:media] queue:nil usingBlock:^(NSNotification *note) {
        RGSaver *me = weakSelf;
        NSString *have = [rm fileFor:media];
        if (!me || (!have && [rm isLoading:media])) return;
        [[NSNotificationCenter defaultCenter] removeObserver:me.rgWait];
        me.rgWait = nil;
        if (have) [me saveVideo:have];
        else { me.rgFailed++; [me saveNext]; }
    }];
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
    ALAssetsGroup *album = self.rgAlbum;
    if (!album) { [self saveNext]; return; }
    __weak RGSaver *weakSelf = self;
    [[RGAssetPicker library] assetForURL:url resultBlock:^(ALAsset *asset) {
        if (asset) [album addAsset:asset];
        [weakSelf saveNext];
    } failureBlock:^(NSError *e) { [weakSelf saveNext]; }];
}

@end
