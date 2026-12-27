#import "RGLang.h"
#import "RGPerf.h"
#import "RGAlert.h"
#import "RGJSON.h"
#import "RGMedia.h"
#import "RGAPI.h"
#import "RGAccounts.h"
#import "RGTheme.h"
#import "RGImages.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>

NSString * const RGMediaChanged = @"RGMediaChanged";
NSString * const RGMediaFinished = @"RGMediaFinished";
NSString * const RGMediaStarted = @"RGMediaStarted";
NSString * const RGMediaSoundStarted = @"RGMediaSoundStarted";

// One load: the server's step (polling), then the download to the phone.
@interface RGMediaJob : NSObject <NSURLConnectionDataDelegate>
@property (nonatomic, copy) NSString *key;
@property (nonatomic, strong) NSDictionary *media;
@property (nonatomic, assign) BOOL byHand, cancelled, serverWaited, downloading;
@property (nonatomic, copy) NSString *owner;   // the screen it was asked for (1.4.4)
@property (nonatomic, assign) float progress;
@property (nonatomic, strong) NSURLConnection *connection;
@property (nonatomic, strong) NSFileHandle *out;
@property (nonatomic, copy) NSString *temp, *mime, *failure;
@property (nonatomic, assign) long long expected, received;
@property (nonatomic, assign) NSInteger status;
@end

@interface RGMedia ()
- (void)jobGotResponse:(RGMediaJob *)job response:(NSURLResponse *)response;
- (void)job:(RGMediaJob *)job gotData:(NSData *)data;
- (void)job:(RGMediaJob *)job failedWith:(NSError *)error;
- (void)jobFinished:(RGMediaJob *)job;
@end

// The job is its connection's delegate and hands everything to RGMedia.
@implementation RGMediaJob
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)r { [[RGMedia shared] jobGotResponse:self response:r]; }
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)data { [[RGMedia shared] job:self gotData:data]; }
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)error { [[RGMedia shared] job:self failedWith:error]; }
- (void)connectionDidFinishLoading:(NSURLConnection *)c { [[RGMedia shared] jobFinished:self]; }
@end

@interface RGMedia () <AVAudioPlayerDelegate>
@property (nonatomic, strong) NSMutableDictionary *jobs;     // key -> RGMediaJob
@property (nonatomic, strong) NSMutableDictionary *files;    // key -> path (found on disk)
@property (nonatomic, strong) NSMutableSet *stopped;         // keys cancelled by hand
@property (nonatomic, strong) NSMutableSet *absent;          // keys known not on the phone (1.1.18)
@property (nonatomic, copy) NSString *focus;                 // 1.4.4
@property (nonatomic, strong) NSMutableArray *waitingAuto;   // automatic jobs ready on the server, waiting for a slot
@property (nonatomic, assign) NSTimeInterval rgSeekWanted;   // a video seek to do next, or -1 (1.1.18)
@property (nonatomic, assign) BOOL rgSeeking;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) AVPlayer *videoPlayer;   // a video message with sound (0.8.2)
@property (nonatomic, strong, readwrite) AVPlayerLayer *videoLayer;
@property (nonatomic, copy) NSString *playerKey;
@property (nonatomic, strong, readwrite) NSDictionary *currentMedia;
@property (nonatomic, copy) NSString *playWhenReady;         // audio tapped before it was here
@property (nonatomic, strong) NSTimer *ticker;
@property (nonatomic, strong, readwrite) NSArray *playlist;   // 1.16.0: media, oldest first
@property (nonatomic, copy) NSString *playlistChat;           // whose music it is
@property (nonatomic, assign) NSInteger playlistSeq;
@property (nonatomic, assign) UIBackgroundTaskIdentifier gapTask;   // between two items in the background
@property (nonatomic, strong) UIImage *coverImage;
@property (nonatomic, assign) BOOL userPaused;   // (1.16.1: paused by hand, not by iOS)
@property (nonatomic, copy) NSString *coverURL;
@end

// (1.16.1) iOS 6 shows an app on the lock screen and sends it the
// headphones' buttons only when something of it is the first responder
// (the app delegate at the end of the chain isn't enough there). When
// nothing else is (no box being typed in), this hidden view is.
@interface RGRemoteResponder : UIView
@end
@implementation RGRemoteResponder
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)remoteControlReceivedWithEvent:(UIEvent *)event { [[RGMedia shared] remoteEvent:event]; }
@end

static id rgFirstResponder;
@interface UIResponder (RGFirst)
- (void)rgNoteFirst:(id)sender;
@end
@implementation UIResponder (RGFirst)
- (void)rgNoteFirst:(id)sender { rgFirstResponder = self; }
@end

@implementation RGMedia

+ (RGMedia *)shared {
    static RGMedia *media;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        media = [[RGMedia alloc] init];
        media.jobs = [NSMutableDictionary dictionary];
        media.files = [NSMutableDictionary dictionary];
        media.stopped = [NSMutableSet set];
        media.rgSeekWanted = -1;
        media.absent = [NSMutableSet set];
        [[NSNotificationCenter defaultCenter] addObserver:media selector:@selector(soundStarted:) name:RGMediaSoundStarted object:nil];
        // (A video's player closed: the quiet session again.)
        [[NSNotificationCenter defaultCenter] addObserver:media selector:@selector(quietIfIdle) name:MPMoviePlayerPlaybackDidFinishNotification object:nil];
        [media performSelectorInBackground:@selector(cleanup) withObject:nil];
        // (1.16.0) A video message goes on in the background with its
        // sound: its layer lets go of the player meanwhile (else iOS
        // pauses it), and takes it back on return.
        media.gapTask = UIBackgroundTaskInvalid;
        [[NSNotificationCenter defaultCenter] addObserver:media selector:@selector(wentBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:media selector:@selector(cameBack) name:UIApplicationWillEnterForegroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:media selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
    });
    return media;
}

+ (NSString *)keyOf:(NSDictionary *)media {
    NSString *url = RGStr(media[@"url"]);
    return [media[@"kind"] isEqual:@"gif"] ? [url stringByAppendingString:@"?as=video"] : url;
}

+ (NSString *)folder {
    return [RGAccounts folder:@"media" caches:YES];   // (1.10.0: the live account's)
}

// 1.10.0: another account: nothing plays or loads for the one before.
- (void)accountChanged {
    [self stopAudio];
    for (RGMediaJob *job in [self.jobs allValues]) {
        job.cancelled = YES;
        [job.connection cancel];
        job.connection = nil;
        [self dropTemp:job];
    }
    [self.jobs removeAllObjects];
    [self.files removeAllObjects];
    [self.absent removeAllObjects];
    [self.stopped removeAllObjects];
    [self.waitingAuto removeAllObjects];
    self.playWhenReady = nil;
    self.upNext = nil;
    [heardKeys removeAllObjects];
}

// /media/-100123/456?as=video -> Caches/media/media_-100123_456_as_video/
+ (NSString *)folderFor:(NSString *)key {
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < key.length; i++) {
        unichar c = [key characterAtIndex:i];
        BOOL ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-';
        if (ok) [safe appendFormat:@"%C", c];
        else if (safe.length) [safe appendString:@"_"];
    }
    return [[self folder] stringByAppendingPathComponent:safe];
}

// (1.8.0) Downloaded media stays until Clear Cache (the user's choice:
// nothing is deleted by age). Before, files older than 3 days went.
- (void)cleanup {
}

- (void)useLocal:(NSString *)file for:(NSDictionary *)media {
    NSString *key = [RGMedia keyOf:media];
    if (!key.length || !file.length || [self fileFor:media]) return;
    NSString *dir = [RGMedia folderFor:key];
    NSString *to = [dir stringByAppendingPathComponent:[@"local." stringByAppendingString:file.pathExtension.length ? file.pathExtension : @"mp4"]];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![fm copyItemAtPath:file toPath:to error:NULL]) return;
    [RGMedia markKind:media in:dir];
    [self noteUid:media key:key];
    self.files[key] = to;
    [self.absent removeObject:key];
    [self changed:key];
}

// What a folder holds, for the Clear Cache page: a ".kind" file beside
// it (1.1.18; older ones: GIFs by their name, the rest "other").
+ (void)markKind:(NSDictionary *)media in:(NSString *)dir {
    NSString *kind = RGStr(media[@"kind"]);
    [[kind dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[dir stringByAppendingPathComponent:@".kind"] atomically:NO];
}

+ (NSString *)categoryOf:(NSString *)dir fm:(NSFileManager *)fm {
    NSString *kind = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@".kind"] encoding:NSUTF8StringEncoding error:NULL];
    if ([kind isEqualToString:@"note"]) return @"note";
    if ([kind isEqualToString:@"gif"] || [dir hasSuffix:@"_as_video"]) return @"gif";
    return @"other";
}

+ (NSDictionary *)usage {
    NSFileManager *fm = [[NSFileManager alloc] init];
    NSString *root = [self folder];
    NSMutableDictionary *sizes = [@{ @"note": @0, @"gif": @0, @"other": @0 } mutableCopy];
    for (NSString *name in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        NSString *dir = [root stringByAppendingPathComponent:name];
        unsigned long long n = 0;
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:NULL])
            n += [[fm attributesOfItemAtPath:[dir stringByAppendingPathComponent:f] error:NULL] fileSize];
        NSString *c = [self categoryOf:dir fm:fm];
        sizes[c] = @([sizes[c] unsignedLongLongValue] + n);
    }
    return sizes;
}

- (void)clearKinds:(NSSet *)kinds {
    if (!kinds.count) return;
    if ([kinds containsObject:@"note"] || [kinds containsObject:@"other"]) [self stopAudio];
    [self.files removeAllObjects];
    [self.absent removeAllObjects];
    NSString *root = [RGMedia folder];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *name in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        NSString *dir = [root stringByAppendingPathComponent:name];
        if (![kinds containsObject:[RGMedia categoryOf:dir fm:fm]]) continue;
        BOOL busy = NO;
        for (NSString *key in self.jobs) if ([[RGMedia folderFor:key] hasSuffix:name]) busy = YES;
        if (!busy) [fm removeItemAtPath:dir error:NULL];
    }
}

- (void)clearFiles {
    [self stopAudio];
    [self.files removeAllObjects];
    [self.absent removeAllObjects];
    NSString *root = [RGMedia folder];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *name in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        // (One loading now keeps its folder: it's written to.)
        BOOL busy = NO;
        for (NSString *key in self.jobs) if ([[RGMedia folderFor:key] hasSuffix:name]) busy = YES;
        if (!busy) [fm removeItemAtPath:[root stringByAppendingPathComponent:name] error:NULL];
    }
}

- (NSString *)fileFor:(NSDictionary *)media {
    NSString *key = [RGMedia keyOf:media];
    if (!key.length) return nil;
    NSString *have = self.files[key];
    if (have) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:have]) return have;
        [self.files removeObjectForKey:key];
    }
    // (Asked again and again while scrolling and playing: a folder is
    // listed once, files only arrive through this class.)
    if ([self.absent containsObject:key]) return nil;
    NSString *dir = [RGMedia folderFor:key];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        if ([name hasPrefix:@"."]) continue;
        NSString *path = [dir stringByAppendingPathComponent:name];
        self.files[key] = path;
        return path;
    }
    // (1.8.0) The same file under another message (a forward): Telegram's
    // unique id says which download holds it.
    NSString *other = [self fileWithUid:media];
    if (other) {
        self.files[key] = other;
        return other;
    }
    [self.absent addObject:key];
    return nil;
}

// Caches/media/_uids/<unique id>: the name of the folder holding that file.
+ (NSString *)uidPath:(NSDictionary *)media {
    NSString *uid = RGStrOrNil(media[@"uid"]);
    if (!uid.length) return nil;
    NSCharacterSet *bad = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    NSString *safe = [[uid componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    NSString *kind = [media[@"kind"] isEqual:@"gif"] ? @"_gif" : @"";   // (GIFs come converted)
    return [[[RGMedia folder] stringByAppendingPathComponent:@"_uids"] stringByAppendingPathComponent:[safe stringByAppendingString:kind]];
}

- (void)noteUid:(NSDictionary *)media key:(NSString *)key {
    NSString *path = [RGMedia uidPath:media];
    if (!path) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    [[[[RGMedia folderFor:key] lastPathComponent] dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES];
    [self.absent removeAllObjects];   // (other messages with this file may have it now)
}

- (NSString *)fileWithUid:(NSDictionary *)media {
    NSString *path = [RGMedia uidPath:media];
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    NSString *name = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (!name.length || [name rangeOfString:@"/"].location != NSNotFound) return nil;
    NSString *dir = [[RGMedia folder] stringByAppendingPathComponent:name];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        if (![f hasPrefix:@"."]) return [dir stringByAppendingPathComponent:f];
    }
    return nil;
}

- (BOOL)isLoading:(NSDictionary *)media {
    return self.jobs[[RGMedia keyOf:media]] != nil;
}

- (float)progressOf:(NSDictionary *)media {
    RGMediaJob *job = self.jobs[[RGMedia keyOf:media]];
    return job ? job.progress : 0;
}

+ (BOOL)autoLoads:(NSDictionary *)media {
    if (![RGTheme autoDownload] || ![media isKindOfClass:[NSDictionary class]]) return NO;
    NSString *kind = media[@"kind"];
    long long size = [media[@"size"] longLongValue];
    BOOL big = [kind isEqual:@"video"] || [kind isEqual:@"gif"] || [kind isEqual:@"note"];
    return size > 0 && size <= (big ? 10 : 1) * 1024 * 1024;
}

- (void)autoLoad:(NSDictionary *)media {
    NSString *key = [RGMedia keyOf:media];
    if (!key.length || [self.stopped containsObject:key] || self.jobs[key] || ![RGMedia autoLoads:media] || [self fileFor:media]) return;
    [self load:media byHand:NO];
}

- (void)changed:(NSString *)key {
    [[NSNotificationCenter defaultCenter] postNotificationName:RGMediaChanged object:key];
}

#pragma mark - loading

- (void)load:(NSDictionary *)media byHand:(BOOL)byHand {
    NSString *key = [RGMedia keyOf:media];
    if (!key.length || [self fileFor:media]) return;
    if (byHand) [self.stopped removeObject:key];
    RGMediaJob *job = self.jobs[key];
    if (job) {
        job.byHand = job.byHand || byHand;
        if (byHand && [self.waitingAuto containsObject:job]) { [self.waitingAuto removeObject:job]; [self download:job]; }
        return;
    }
    job = [[RGMediaJob alloc] init];
    job.owner = self.focus;
    job.key = key;
    job.media = media;
    job.byHand = byHand;
    self.jobs[key] = job;
    [self changed:key];
    [self askServer:job];
}

- (void)cancel:(NSDictionary *)media {
    NSString *key = [RGMedia keyOf:media];
    RGMediaJob *job = self.jobs[key];
    if (!job) return;
    job.cancelled = YES;
    [job.connection cancel];
    job.connection = nil;   // (it holds the job as its delegate)
    [self.stopped addObject:key];
    [self dropTemp:job];
    [self.waitingAuto removeObject:job];
    [self.jobs removeObjectForKey:key];
    [self nextDownload];
    if ([self.playWhenReady isEqualToString:key]) self.playWhenReady = nil;
    [self changed:key];
}

- (NSString *)stateURL:(RGMediaJob *)job {
    NSString *url = job.media[@"url"];
    return [job.media[@"kind"] isEqual:@"gif"] ? [url stringByAppendingString:@"/state?as=video"] : [url stringByAppendingString:@"/state"];
}

// The server's step: downloading (progress) / converting / ready / error.
- (void)askServer:(RGMediaJob *)job {
    if (job.cancelled) return;
    [[RGAPI shared] get:[self stateURL:job] done:^(NSInteger status, id json, NSString *error) {
        if (job.cancelled) return;
        NSString *state = [json isKindOfClass:[NSDictionary class]] ? json[@"state"] : nil;
        if ([state isEqual:@"ready"]) {
            [self startDownload:job];
            return;
        }
        if ([state isEqual:@"downloading"] || [state isEqual:@"converting"]) {
            job.serverWaited = YES;
            float p = [state isEqual:@"converting"] ? 1 : [json[@"progress"] floatValue];
            job.progress = 0.5f * MAX(0, MIN(1, p));
            [self changed:job.key];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self askServer:job];
            });
            return;
        }
        NSString *why = [json isKindOfClass:[NSDictionary class]] && [json[@"error"] isKindOfClass:[NSString class]] ? json[@"error"]
            : status == 404 ? RGL(@"This file isn't available any more.") : error ?: RGL(@"Couldn't load it.");
        [self fail:job message:why];
    }];
}

// (1.4.4) Automatic downloads take turns, 2 at a time, the shown
// screen's first; by hand they go at once.
- (void)startDownload:(RGMediaJob *)job {
    if (job.byHand || [self autoDownloads] < 2) { [self download:job]; return; }
    if (!self.waitingAuto) self.waitingAuto = [NSMutableArray array];
    if (![self.waitingAuto containsObject:job]) [self.waitingAuto addObject:job];
}

- (NSInteger)autoDownloads {
    NSInteger n = 0;
    for (RGMediaJob *j in [self.jobs allValues]) if (j.downloading && !j.byHand) n++;
    return n;
}

- (void)nextDownload {
    while (self.waitingAuto.count && [self autoDownloads] < 2) {
        RGMediaJob *pick = nil;
        for (RGMediaJob *j in self.waitingAuto) if ([j.owner isEqual:self.focus]) { pick = j; break; }
        if (!pick) pick = self.waitingAuto[0];
        [self.waitingAuto removeObject:pick];
        if (pick.cancelled || self.jobs[pick.key] != pick) continue;
        [self download:pick];
    }
}

- (void)setFocus:(NSString *)focus {
    if ([focus isEqual:_focus]) return;
    _focus = [focus copy];
    for (RGMediaJob *job in [[self.jobs allValues] copy]) {
        if (job.byHand || [job.owner isEqual:focus]) continue;
        // (Not "stopped": it loads again when it's shown again.)
        job.cancelled = YES;
        [job.connection cancel];
        job.connection = nil;
        [self dropTemp:job];
        [self.waitingAuto removeObject:job];
        [self.jobs removeObjectForKey:job.key];
        if ([self.playWhenReady isEqualToString:job.key]) self.playWhenReady = nil;
        [self changed:job.key];
    }
    [self nextDownload];
}

// The phone's step, into a temporary file (videos can be big).
- (void)download:(RGMediaJob *)job {
    job.downloading = YES;
    NSURL *url = [NSURL URLWithString:[[[RGAPI shared] server] stringByAppendingString:job.key]];
    if (!url) { [self fail:job message:RGL(@"The server address isn't valid.")]; return; }
    NSString *dir = [RGMedia folderFor:job.key];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    job.temp = [dir stringByAppendingPathComponent:@".loading"];
    [[NSFileManager defaultManager] createFileAtPath:job.temp contents:nil attributes:nil];
    job.out = [NSFileHandle fileHandleForWritingAtPath:job.temp];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 60;
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:@"XMLHttpRequest" forHTTPHeaderField:@"X-Requested-With"];
    job.connection = [[NSURLConnection alloc] initWithRequest:req delegate:job startImmediately:NO];
    [job.connection scheduleInRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [job.connection start];
}

- (void)jobGotResponse:(RGMediaJob *)job response:(NSURLResponse *)response {
    NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
    job.status = http.statusCode;
    job.mime = [response.MIMEType lowercaseString];
    job.expected = response.expectedContentLength;
    job.received = 0;
    [job.out truncateFileAtOffset:0];
}

- (void)job:(RGMediaJob *)job gotData:(NSData *)data {
    if (job.cancelled) return;
    if (job.status >= 300) {   // an error's text
        job.failure = [(job.failure ?: @"") stringByAppendingString:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @""];
        return;
    }
    [job.out writeData:data];
    job.received += data.length;
    if (job.expected > 0) {
        float p = MIN(1, (float)job.received / job.expected);
        job.progress = job.serverWaited ? 0.5f + 0.5f * p : p;
        [self changed:job.key];
    }
}

- (void)job:(RGMediaJob *)job failedWith:(NSError *)error {
    job.connection = nil;
    if (job.cancelled) return;
    [self fail:job message:error.localizedDescription ?: RGL(@"Couldn't load it.")];
}

- (void)jobFinished:(RGMediaJob *)job {
    job.connection = nil;
    if (job.cancelled) return;
    [job.out closeFile];
    job.out = nil;
    if (job.status >= 300 || job.received == 0) {
        NSString *why = job.failure.length && job.failure.length < 300 ? job.failure : RGL(@"Couldn't load it.");
        [self fail:job message:why];
        return;
    }
    NSString *path = [[RGMedia folderFor:job.key] stringByAppendingPathComponent:[self nameFor:job]];
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    if (![[NSFileManager defaultManager] moveItemAtPath:job.temp toPath:path error:NULL]) {
        [self fail:job message:RGL(@"Couldn't keep it on this phone.")];
        return;
    }
    [RGMedia markKind:job.media in:[RGMedia folderFor:job.key]];
    [self noteUid:job.media key:job.key];
    self.files[job.key] = path;
    [self.absent removeObject:job.key];
    [self.jobs removeObjectForKey:job.key];
    [self changed:job.key];
    [self nextDownload];
    if ([self.playWhenReady isEqualToString:job.key]) {
        self.playWhenReady = nil;
        [self startAudio:job.media];
    }
}

// (1.16.1) What the file really is, from its first bytes: "m4a" (an MP4
// box), "mp3" (ID3 or an MPEG frame), else nil. iOS's players go by the
// name's ending, and Telegram's type can be wrong.
+ (NSString *)sniffAudio:(NSString *)path {
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [h readDataOfLength:12];
    [h closeFile];
    if (head.length < 12) return nil;
    const unsigned char *b = head.bytes;
    if (b[4] == 'f' && b[5] == 't' && b[6] == 'y' && b[7] == 'p') return @"m4a";
    if (b[0] == 'I' && b[1] == 'D' && b[2] == '3') return @"mp3";
    if (b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) return @"mp3";
    return nil;
}

// A file kept before 1.16.1 under the wrong ending: renamed to match.
- (NSString *)rightlyNamed:(NSString *)file media:(NSDictionary *)media {
    NSString *real = [RGMedia sniffAudio:file];
    if (!real || [file.pathExtension.lowercaseString isEqualToString:real]) return file;
    NSString *fixed = [[file stringByDeletingPathExtension] stringByAppendingPathExtension:real];
    [[NSFileManager defaultManager] removeItemAtPath:fixed error:NULL];
    if (![[NSFileManager defaultManager] moveItemAtPath:file toPath:fixed error:NULL]) return file;
    self.files[[RGMedia keyOf:media]] = fixed;
    return fixed;
}

// A name iOS can tell the type from (the preview and players go by it).
- (NSString *)nameFor:(RGMediaJob *)job {
    NSString *kind = job.media[@"kind"];
    NSString *mime = job.mime ?: @"";
    if ([kind isEqual:@"video"] || [kind isEqual:@"note"] || [kind isEqual:@"gif"]) return @"video.mp4";
    if ([kind isEqual:@"voice"] || [kind isEqual:@"audio"]) {
        NSString *ext = [RGMedia sniffAudio:job.temp] ?: ([mime isEqualToString:@"audio/mpeg"] || [mime isEqualToString:@"audio/mp3"] ? @"mp3" : @"m4a");
        return [@"audio." stringByAppendingString:ext];
    }
    NSString *name = [job.media[@"name"] isKindOfClass:[NSString class]] ? [job.media[@"name"] lastPathComponent] : @"";
    name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:\r\n"]] componentsJoinedByString:@"_"];
    while ([name hasPrefix:@"."]) name = [name substringFromIndex:1];
    return name.length ? name : @"file";
}

- (void)dropTemp:(RGMediaJob *)job {
    [job.out closeFile];
    job.out = nil;
    if (job.temp) [[NSFileManager defaultManager] removeItemAtPath:job.temp error:NULL];
}

- (void)fail:(RGMediaJob *)job message:(NSString *)message {
    [self dropTemp:job];
    [self.waitingAuto removeObject:job];
    [self.jobs removeObjectForKey:job.key];
    [self nextDownload];
    if ([self.playWhenReady isEqualToString:job.key]) self.playWhenReady = nil;
    [self changed:job.key];
    if (job.byHand) RGAlert(nil, message);
}

#pragma mark - playing (voice and music: AVAudioPlayer; a video message with sound: AVPlayer)

- (BOOL)isCurrent:(NSDictionary *)media {
    return (self.player || self.videoPlayer) && [self.playerKey isEqualToString:[RGMedia keyOf:media]];
}

- (BOOL)isPlaying:(NSDictionary *)media {
    if (![self isCurrent:media]) return NO;
    return self.player ? self.player.playing : self.videoPlayer.rate > 0;
}

- (NSTimeInterval)audioTime {
    if (self.player) return self.player.currentTime;
    CMTime t = self.videoPlayer.currentTime;
    return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : 0;
}

- (NSTimeInterval)audioDuration {
    if (self.player) return self.player.duration;
    CMTime t = self.videoPlayer.currentItem.duration;
    return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : 0;
}

- (float)audioProgress {
    NSTimeInterval d = [self audioDuration];
    return d > 0 ? MAX(0, MIN(1, [self audioTime] / d)) : 0;
}

- (void)releaseVideoLayer {
    if (!self.videoPlayer) self.videoLayer.player = nil;
}

- (AVPlayer *)videoPlayerFor:(NSDictionary *)media {
    return [self isCurrent:media] ? self.videoPlayer : nil;
}

- (void)seekTo:(float)fraction {
    NSTimeInterval d = [self audioDuration];
    if (d <= 0) return;
    NSTimeInterval at = MAX(0, MIN(1, fraction)) * d;
    if (self.player) { self.player.currentTime = at; [self changed:self.playerKey]; [self updateNowPlaying]; return; }
    // A video message (1.1.18): one seek at a time, the latest wanted next
    // (a drag asks for one on every move, and exact seeks queued up and
    // stalled on the 4S).
    self.rgSeekWanted = at;
    if (self.rgSeeking) return;
    [self seekVideo];
}

- (void)seekVideo {
    NSTimeInterval at = self.rgSeekWanted;
    self.rgSeekWanted = -1;
    if (at < 0 || !self.videoPlayer) { self.rgSeeking = NO; return; }
    self.rgSeeking = YES;
    CMTime tol = CMTimeMakeWithSeconds(0.1, 600);
    __weak RGMedia *weakSelf = self;
    [self.videoPlayer seekToTime:CMTimeMakeWithSeconds(at, 600) toleranceBefore:tol toleranceAfter:tol completionHandler:^(BOOL done) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RGMedia *me = weakSelf;
            if (!me) return;
            me.rgSeeking = NO;
            if (me.rgSeekWanted >= 0) [me seekVideo];
            else { [me changed:me.playerKey]; [me updateNowPlaying]; }
        });
    }];
}

#pragma mark - speed (1.10.8)

+ (float)speed {
    float s = [[NSUserDefaults standardUserDefaults] floatForKey:@"RGPlaybackSpeed"];
    return s == 1.5f || s == 2 ? s : 1;
}

+ (NSString *)speedLabel {
    float s = [self speed];
    return s == 1.5f ? @"1.5x" : s == 2 ? @"2x" : @"1x";
}

+ (BOOL)speedApplies:(NSDictionary *)media {
    return [media[@"kind"] isEqual:@"voice"] || [media[@"kind"] isEqual:@"note"];
}

- (float)rateFor:(NSDictionary *)media {
    return [RGMedia speedApplies:media] ? [RGMedia speed] : 1;
}

- (void)nextSpeed {
    float s = [RGMedia speed];
    s = s == 1 ? 1.5f : s == 1.5f ? 2 : 1;
    [[NSUserDefaults standardUserDefaults] setFloat:s forKey:@"RGPlaybackSpeed"];
    float rate = [self rateFor:self.currentMedia];
    if (self.player) self.player.rate = rate;
    if (self.videoPlayer && self.videoPlayer.rate > 0) self.videoPlayer.rate = rate;
    if (self.playerKey) [self changed:self.playerKey];
    else [[NSNotificationCenter defaultCenter] postNotificationName:RGMediaChanged object:@""];
    [self updateNowPlaying];
}

- (void)toggle:(NSDictionary *)media {
    if ([self isCurrent:media]) {
        BOOL playing = [self isPlaying:media];
        self.userPaused = playing;
        if (playing) { [self.player pause]; [self.videoPlayer pause]; }
        else { [self activate]; [self.player play]; if (self.videoPlayer) self.videoPlayer.rate = [self rateFor:self.currentMedia]; }
        [self tick:!playing];
        [self changed:self.playerKey];
        [self updateNowPlaying];
        return;
    }
    [self play:media];
}

// Recording (1.18.3): what plays is paused, not dropped, so it stays on
// the Now playing strip and can go on after our reply.
- (void)pauseForRecording {
    self.playWhenReady = nil;
    if (!self.currentMedia) return;
    if ([self isPlaying:self.currentMedia]) {
        self.userPaused = YES;
        [self.player pause];
        [self.videoPlayer pause];
        [self tick:NO];
        [self changed:self.playerKey];
        [self updateNowPlaying];
    }
}

- (void)play:(NSDictionary *)media {
    if ([self fileFor:media]) { [self startAudio:media]; return; }
    NSString *old = self.playWhenReady;
    self.playWhenReady = [RGMedia keyOf:media];
    if (old) [self changed:old];
    [self load:media byHand:YES];
}

// The quiet session (1.6.3): silent GIFs and video messages playing in a
// chat must not stop the phone's music. iOS's default session (solo
// ambient) took the audio from other apps as soon as any player started;
// ambient mixes with them. Sound we play (voice, music, a video message
// with sound, videos) takes it with `activate`, and gives it back when
// done (other apps told, so music can carry on).
+ (void)quietSession {
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient error:NULL];
}

- (void)quietIfIdle {
    // (1.18.3: a paused one doesn't count: it's kept through a recording,
    // and a tap on it activates the session again.)
    if ((self.player && self.player.playing) || (self.videoPlayer && self.videoPlayer.rate > 0)) return;
    [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:NULL];
    [RGMedia quietSession];
}

- (void)activate {
    [[NSNotificationCenter defaultCenter] postNotificationName:RGMediaSoundStarted object:self];
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:NULL];
    [[AVAudioSession sharedInstance] setActive:YES error:NULL];
}

- (void)startAudio:(NSDictionary *)media {
    NSString *file = [self fileFor:media];
    if (!file) return;
    if (![media[@"kind"] isEqual:@"note"]) file = [self rightlyNamed:file media:media];
    [self stopAudio];
    [self activate];
    NSURL *url = [NSURL fileURLWithPath:file];
    NSError *error = nil;
    AVAudioPlayer *audio = [media[@"kind"] isEqual:@"note"] ? nil : [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&error];
    // (1.16.1) What AVAudioPlayer refuses (music with its cover as a
    // picture track, kept from before the server converted those) plays
    // through AVPlayer, without a picture.
    BOOL viaPlayer = [media[@"kind"] isEqual:@"note"] || !audio;
    if (viaPlayer && ![media[@"kind"] isEqual:@"note"]) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
        if (![asset tracksWithMediaType:AVMediaTypeAudio].count) {
            RGAlert(nil, RGL(@"This phone can't play it."));
            return;
        }
        AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
        self.videoPlayer = [AVPlayer playerWithPlayerItem:item];
        self.videoPlayer.actionAtItemEnd = AVPlayerActionAtItemEndPause;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(videoEnded:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
        self.playerKey = [RGMedia keyOf:media];
        self.currentMedia = media;
        self.videoPlayer.rate = [self rateFor:media];
    } else if ([media[@"kind"] isEqual:@"note"]) {
        // A video message: its own player, so it goes on off screen (the
        // circle shows it while it's in view).
        AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
        self.videoPlayer = [AVPlayer playerWithPlayerItem:item];
        self.videoPlayer.actionAtItemEnd = AVPlayerActionAtItemEndPause;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(videoEnded:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
        if (!self.videoLayer) {
            self.videoLayer = [AVPlayerLayer layer];
            self.videoLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
        }
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(releaseVideoLayer) object:nil];
        // (1.16.1: not in the background: a player shown in a layer is
        // paused there by iOS; `cameBack` hooks it up.)
        if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive)
            self.videoLayer.player = self.videoPlayer;   // (once per video message)
        else self.videoLayer.player = nil;
        self.playerKey = [RGMedia keyOf:media];
        self.currentMedia = media;
        self.videoPlayer.rate = [self rateFor:media];   // (starts it, at the chosen speed)
    } else {
        AVAudioPlayer *player = audio;
        player.delegate = self;
        player.enableRate = YES;   // (before it plays: else rate does nothing)
        player.rate = [self rateFor:media];
        self.player = player;
        self.playerKey = [RGMedia keyOf:media];
        self.currentMedia = media;
        [player prepareToPlay];
        [player play];
    }
    [self tick:YES];
    [self changed:self.playerKey];
    [self markOpened:media];
    // (1.16.1) Started from the background (the next one), iOS can leave
    // a new player paused: started again once it's had a moment.
    self.userPaused = NO;
    NSString *started = self.playerKey;
    for (NSNumber *delay in @[@0.4, @1.2]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)([delay doubleValue] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (![self.playerKey isEqualToString:started] || self.userPaused || [self isPlaying:self.currentMedia]) return;
            [self activate];
            if (self.player) [self.player play];
            else if (self.videoPlayer) self.videoPlayer.rate = [self rateFor:self.currentMedia];
            [self changed:started];
            [self updateNowPlaying];
        });
    }
    // (1.16.0) The lock screen and the headphones; music's playlist.
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
    [self takeRemote:NO];
    if (self.playerKey) [[NSNotificationCenter defaultCenter] postNotificationName:RGMediaStarted object:self.playerKey];
    if ([media[@"kind"] isEqual:@"audio"]) [self takePlaylistFor:media];
    [self updateNowPlaying];
    [self preloadNext];
    [self endGap];
}

#pragma mark - playlist, background, lock screen (1.16.0)

+ (NSString *)chatOf:(NSDictionary *)media {
    NSArray *parts = [[media[@"url"] description] componentsSeparatedByString:@"/"];   // "", media, <chat>, <msg>
    return parts.count >= 4 ? parts[2] : nil;
}

- (NSInteger)indexIn:(NSArray *)list of:(NSDictionary *)media {
    NSString *key = [RGMedia keyOf:media];
    for (NSUInteger i = 0; i < list.count; i++) if ([[RGMedia keyOf:list[i]] isEqualToString:key]) return i;
    return NSNotFound;
}

- (NSInteger)playlistIndex {
    return self.currentMedia && self.playlist ? [self indexIn:self.playlist of:self.currentMedia] : NSNotFound;
}

// Music started: the chat's music becomes the playlist (asked from the
// server: up to 300 songs, newest first there).
- (void)takePlaylistFor:(NSDictionary *)media {
    NSString *chat = [RGMedia chatOf:media];
    if (!chat) return;
    if ([self.playlistChat isEqualToString:chat] && [self indexIn:self.playlist of:media] != NSNotFound) return;
    self.playlist = @[media];
    self.playlistChat = chat;
    NSInteger seq = ++self.playlistSeq;
    [self fetchMusic:chat from:0 into:[NSMutableArray array] seq:seq pages:3];
}

- (void)fetchMusic:(NSString *)chat from:(long long)from into:(NSMutableArray *)found seq:(NSInteger)seq pages:(NSInteger)pages {
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/info/music%@", chat, from ? [NSString stringWithFormat:@"?from=%lld", from] : @""];
    __weak RGMedia *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGMedia *me = weakSelf;
        if (!me || seq != me.playlistSeq) return;
        NSArray *items = [json isKindOfClass:[NSDictionary class]] && [json[@"items"] isKindOfClass:[NSArray class]] ? json[@"items"] : nil;
        for (NSDictionary *m in items) {
            if (![m isKindOfClass:[NSDictionary class]] || ![m[@"media"] isKindOfClass:[NSDictionary class]]) continue;
            if (![m[@"media"][@"kind"] isEqual:@"audio"]) continue;
            [found addObject:m[@"media"]];
        }
        long long next = [json isKindOfClass:[NSDictionary class]] ? [json[@"next"] longLongValue] : 0;
        if (status == 200 && next && pages > 1) { [me fetchMusic:chat from:next into:found seq:seq pages:pages - 1]; return; }
        if (!found.count) return;
        NSArray *list = [[found reverseObjectEnumerator] allObjects];   // (oldest first)
        // (The one playing stays in, even when the search missed it.)
        if (me.currentMedia && [me indexIn:list of:me.currentMedia] == NSNotFound && [me.currentMedia[@"kind"] isEqual:@"audio"])
            list = [list arrayByAddingObject:me.currentMedia];
        me.playlist = list;
        [me preloadNext];
        if (me.playerKey) [me changed:me.playerKey];
        [me updateNowPlaying];
    }];
}

- (BOOL)isMusic { return [self.currentMedia[@"kind"] isEqual:@"audio"]; }

- (BOOL)hasNext {
    if (![self isMusic]) return self.upNext.count > 0 || self.currentMedia != nil;
    NSInteger i = [self playlistIndex];
    return i != NSNotFound && i + 1 < (NSInteger)self.playlist.count;
}

- (BOOL)hasPrevious {
    if (![self isMusic]) return self.currentMedia != nil;
    NSInteger i = [self playlistIndex];
    return (i != NSNotFound && i > 0) || [self audioTime] > 3;
}

- (void)playNext {
    if (!self.currentMedia) return;
    if (![self isMusic]) { [self finished]; return; }   // (voice: the chat's / upNext's next)
    NSInteger i = [self playlistIndex];
    if (i == NSNotFound || i + 1 >= (NSInteger)self.playlist.count) return;
    [self play:self.playlist[i + 1]];
}

// Back to the start, or (within 3 s of it) the one before.
- (void)playPrevious {
    if (!self.currentMedia) return;
    NSInteger i = [self isMusic] ? [self playlistIndex] : NSNotFound;
    if ([self audioTime] > 3 || i == NSNotFound || i == 0) {
        [self seekTo:0];
        if (![self isPlaying:self.currentMedia]) [self toggle:self.currentMedia];
        return;
    }
    [self play:self.playlist[i - 1]];
}

// The next one is fetched while this one plays (in the background there's
// no time between them to download).
- (void)preloadNext {
    NSDictionary *next = nil;
    if ([self isMusic]) {
        NSInteger i = [self playlistIndex];
        if (i != NSNotFound && i + 1 < (NSInteger)self.playlist.count) next = self.playlist[i + 1];
    } else if (self.upNext.count) next = self.upNext[0];
    if (next && ![self fileFor:next] && ![self isLoading:next]) [self load:next byHand:NO];
}

- (void)remoteEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;
    NSDictionary *m = self.currentMedia;
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlTogglePlayPause: if (m) [self toggle:m]; break;
        case UIEventSubtypeRemoteControlPlay: if (m && ![self isPlaying:m]) [self toggle:m]; break;
        case UIEventSubtypeRemoteControlPause: if (m && [self isPlaying:m]) [self toggle:m]; break;
        case UIEventSubtypeRemoteControlStop: [self stopAudio]; [self quietIfIdle]; break;
        case UIEventSubtypeRemoteControlNextTrack: [self playNext]; break;
        case UIEventSubtypeRemoteControlPreviousTrack: [self playPrevious]; break;
        default: break;
    }
}

// The lock screen's and the control center's line.
- (void)updateNowPlaying {
    NSDictionary *m = self.currentMedia;
    MPNowPlayingInfoCenter *center = [MPNowPlayingInfoCenter defaultCenter];
    if (!m) { center.nowPlayingInfo = nil; return; }
    BOOL music = [m[@"kind"] isEqual:@"audio"];
    NSString *song = [m[@"song"] isKindOfClass:[NSString class]] && [m[@"song"] length] ? m[@"song"] : nil;
    NSString *artist = [m[@"artist"] isKindOfClass:[NSString class]] && [m[@"artist"] length] ? m[@"artist"] : nil;
    NSString *who = RGStr(m[@"who"]);
    NSString *chat = RGStr(m[@"chatTitle"]);
    NSString *title = music ? (song ?: ([m[@"title"] isKindOfClass:[NSString class]] ? m[@"title"] : RGL(@"Audio")))
        : [m[@"kind"] isEqual:@"note"] ? RGL(@"Video message") : RGL(@"Voice message");
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[MPMediaItemPropertyTitle] = title;
    info[MPMediaItemPropertyArtist] = music ? (artist ?: who) : who;
    if (chat.length) info[MPMediaItemPropertyAlbumTitle] = chat;
    info[MPMediaItemPropertyPlaybackDuration] = @([self audioDuration] ?: [m[@"duration"] doubleValue]);
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @([self audioTime]);
    info[MPNowPlayingInfoPropertyPlaybackRate] = @([self isPlaying:m] ? [self rateFor:m] : 0);
    NSInteger i = [self playlistIndex];
    if (music && i != NSNotFound) {
        info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = @(i);
        info[MPNowPlayingInfoPropertyPlaybackQueueCount] = @(self.playlist.count);
    }
    NSString *cover = music && [m[@"cover"] isKindOfClass:[NSString class]] ? m[@"cover"] : nil;
    if (cover && [cover isEqualToString:self.coverURL] && self.coverImage)
        info[MPMediaItemPropertyArtwork] = [[MPMediaItemArtwork alloc] initWithImage:self.coverImage];
    else if (cover && ![cover isEqualToString:self.coverURL]) {
        self.coverURL = cover;
        self.coverImage = nil;
        __weak RGMedia *weakSelf = self;
        [RGImages full:cover done:^(UIImage *image) {
            RGMedia *me = weakSelf;
            if (!me || !image || ![me.coverURL isEqualToString:cover]) return;
            me.coverImage = image;
            [me updateNowPlaying];
        }];
    }
    center.nowPlayingInfo = info;
}

// The hidden responder takes the remote's buttons: always in the
// background (no typing there), else only when nothing is first responder.
- (void)takeRemote:(BOOL)always {
    if (!self.currentMedia) return;
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (!window) return;
    static RGRemoteResponder *remote;
    if (!remote) remote = [[RGRemoteResponder alloc] initWithFrame:CGRectZero];
    if (remote.superview != window) [window addSubview:remote];   // (zero-sized: hidden views can't take it)
    if (remote.isFirstResponder) return;
    if (!always) {
        rgFirstResponder = nil;
        [[UIApplication sharedApplication] sendAction:@selector(rgNoteFirst:) to:nil from:nil forEvent:nil];
        id other = rgFirstResponder;
        rgFirstResponder = nil;
        if (other) return;
    }
    [remote becomeFirstResponder];
}

- (void)wentBackground {
    [self takeRemote:YES];
    [self updateNowPlaying];
    if (self.videoPlayer) {
        BOOL playing = self.videoPlayer.rate > 0;
        self.videoLayer.player = nil;
        if (playing) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self.videoPlayer && self.videoPlayer.rate == 0) self.videoPlayer.rate = [self rateFor:self.currentMedia];
            });
        }
    }
}

- (void)interrupted:(NSNotification *)note {
    NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    // (Ended: what was playing goes on, unless paused by hand.)
    if (type == AVAudioSessionInterruptionTypeEnded && self.currentMedia && !self.userPaused && ![self isPlaying:self.currentMedia]) {
        [self activate];
        if (self.player) [self.player play]; else if (self.videoPlayer) self.videoPlayer.rate = [self rateFor:self.currentMedia];
        [self changed:self.playerKey];
    }
}

- (void)cameBack {
    if (self.videoPlayer && self.videoLayer.player != self.videoPlayer) self.videoLayer.player = self.videoPlayer;
}

// Between two items in the background: time to fetch and start the next.
- (void)beginGap {
    if (self.gapTask != UIBackgroundTaskInvalid) return;
    if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) return;
    self.gapTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{ [self endGap]; }];
}

- (void)gapOver {
    [self quietIfIdle];
    [self endGap];
}

- (void)endGap {
    if (self.gapTask == UIBackgroundTaskInvalid) return;
    [[UIApplication sharedApplication] endBackgroundTask:self.gapTask];
    self.gapTask = UIBackgroundTaskInvalid;
}

// 1.10.2: an incoming voice / video message played with its sound: the
// server marks it listened (the sender's dot goes), and here at once.
static NSMutableSet *heardKeys;

- (BOOL)isUnheard:(NSDictionary *)media {
    if (![media[@"unheard"] boolValue]) return NO;
    return !([media[@"open"] boolValue] && [heardKeys containsObject:[RGMedia keyOf:media]]);
}

- (void)markOpened:(NSDictionary *)media {
    if (![media[@"open"] boolValue]) return;
    NSString *key = [RGMedia keyOf:media];
    if (!heardKeys) heardKeys = [NSMutableSet set];
    if ([heardKeys containsObject:key]) return;
    [heardKeys addObject:key];
    NSArray *parts = [[media[@"url"] description] componentsSeparatedByString:@"/"];   // "", media, <chat>, <msg>
    if (parts.count < 4) return;
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%@/opened", parts[2]] fields:@{ @"msg": parts[3] }
                    done:^(NSInteger status, id json, NSString *error) {}];
}

- (void)stopAudio {
    NSString *key = self.playerKey;
    [self.player stop];
    self.player = nil;
    if (self.videoPlayer) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:self.videoPlayer.currentItem];
        [self.videoPlayer pause];
        self.videoPlayer = nil;
        [self.videoLayer removeFromSuperlayer];
        // (Let go of the old player a little later, when nothing came next:
        // unhooking costs as much as hooking.)
        [self performSelector:@selector(releaseVideoLayer) withObject:nil afterDelay:3];
    }
    self.playerKey = nil;
    self.currentMedia = nil;
    [self tick:NO];
    if (key) [self changed:key];
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
}

// Ten times a second while playing (the ring and the waveform move with it).
- (void)tick:(BOOL)on {
    [self.ticker invalidate];
    self.ticker = nil;
    if (!on) return;
    self.ticker = [NSTimer timerWithTimeInterval:0.1 target:self selector:@selector(ticked) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.ticker forMode:NSRunLoopCommonModes];
}

- (void)soundStarted:(NSNotification *)note {
}

- (void)ticked {
    RGPERF("media.tick");
    if (self.playerKey) [self changed:self.playerKey];
}

- (void)finished {
    NSString *key = self.playerKey;
    // (1.16.0) Music: the playlist's next song.
    NSDictionary *nextSong = nil;
    if ([self isMusic]) {
        NSInteger i = [self playlistIndex];
        if (i != NSNotFound && i + 1 < (NSInteger)self.playlist.count) nextSong = self.playlist[i + 1];
    }
    [self beginGap];
    [self stopAudio];
    if (nextSong) {
        [self play:nextSong];
        if (key) [[NSNotificationCenter defaultCenter] postNotificationName:RGMediaFinished object:key];
        return;
    }
    // (The next voice may start right away: it takes the session again.
    // 1.16.0: in the background the session stays ours a while, else iOS
    // won't let the next one start; given back if nothing came.)
    // (1.16.1: any state but active: a locked phone is "inactive", and a
    // session given up there can't be taken back: '!cat'.)
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(gapOver) object:nil];
        [self performSelector:@selector(gapOver) withObject:nil afterDelay:25];
    } else [self quietIfIdle];
    // (1.8.0) Its chat isn't on screen: the next one it handed over.
    NSArray *next = self.upNext;
    if (next.count) {
        self.upNext = [next subarrayWithRange:NSMakeRange(1, next.count - 1)];
        [self play:next[0]];
    }
    if (key) [[NSNotificationCenter defaultCenter] postNotificationName:RGMediaFinished object:key];
}

// (1.16.1: the next one starts after this callback has returned, not
// inside it: a player started from within another's end stayed paused.)
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    dispatch_async(dispatch_get_main_queue(), ^{ [self finished]; });
}
- (void)videoEnded:(NSNotification *)note { dispatch_async(dispatch_get_main_queue(), ^{ [self finished]; }); }

@end
