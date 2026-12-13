#import "RGSaver.h"
#import "RGImages.h"
#import "RGMedia.h"

@interface RGSaver ()
@property (nonatomic, strong) NSMutableArray *rgQueue;
@property (nonatomic, assign) NSInteger rgDone, rgFailed;
@property (nonatomic, strong) id rgWait;
@end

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
    if (n == 1) return videos ? @"Save Video" : @"Save Photo";
    if (videos == n) return [NSString stringWithFormat:@"Save %ld Videos", (long)n];
    if (!videos) return [NSString stringWithFormat:@"Save %ld Photos", (long)n];
    return [NSString stringWithFormat:@"Save %ld Media", (long)n];
}

+ (void)save:(NSArray *)items {
    RGSaver *s = [self shared];
    if (s.rgQueue.count) {
        [[[UIAlertView alloc] initWithTitle:nil message:@"Still saving the last ones." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        return;
    }
    s.rgQueue = [items mutableCopy];
    s.rgDone = s.rgFailed = 0;
    [s saveNext];
}

// One at a time: a photo is fetched whole, a video loaded onto the phone
// first if it isn't there yet.
- (void)saveNext {
    if (!self.rgQueue.count) {
        NSInteger n = self.rgDone, failed = self.rgFailed;
        self.rgQueue = nil;
        NSString *text = !failed ? (n == 1 ? @"Saved to your Camera Roll." : [NSString stringWithFormat:@"All %ld saved to your Camera Roll.", (long)n])
            : !n ? @"Couldn't save it. If Retrogram has no access to your photos, allow it in Settings > Privacy > Photos."
            : [NSString stringWithFormat:@"%ld saved, %ld couldn't be.", (long)n, (long)failed];
        [[[UIAlertView alloc] initWithTitle:nil message:text delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        return;
    }
    NSDictionary *item = self.rgQueue[0];
    [self.rgQueue removeObjectAtIndex:0];
    if ([item[@"image"] isKindOfClass:[UIImage class]]) {   // (one already shown: the viewer's)
        UIImageWriteToSavedPhotosAlbum(item[@"image"], self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
        return;
    }
    if (item[@"full"]) {
        [RGImages full:item[@"full"] done:^(UIImage *image) {
            if (image) UIImageWriteToSavedPhotosAlbum(image, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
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
        UISaveVideoAtPathToSavedPhotosAlbum(file, self, @selector(video:didFinishSavingWithError:contextInfo:), NULL);
    } else {
        self.rgFailed++;
        [self saveNext];
    }
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
    if (error) self.rgFailed++; else self.rgDone++;
    [self saveNext];
}

- (void)video:(NSString *)path didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
    if (error) self.rgFailed++; else self.rgDone++;
    [self saveNext];
}

@end
