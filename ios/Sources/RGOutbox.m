#import "RGLang.h"
#import "RGJSON.h"
#import "RGOutbox.h"
#import "RGAPI.h"
#import "RGAccounts.h"
#import "RGImages.h"
#import "RGMedia.h"
#import <SystemConfiguration/SystemConfiguration.h>

NSString * const RGOutboxChanged = @"RGOutboxChanged";
NSString * const RGOutboxSent = @"RGOutboxSent";
NSString * const RGOutboxFailed = @"RGOutboxFailed";
NSString * const RGAttachmentChanged = @"RGAttachmentChanged";
NSString * const RGChatRead = @"RGChatRead";

// The server keeps an upload for 24 hours: older tokens are uploaded again.
static const NSTimeInterval kTokenLife = 20 * 3600;
// What of an attachment is kept on disk (file names, not paths: the app's
// folder moves when it's updated).
static NSString * const kQueueFile = @"queue.json";

@interface RGOutbox ()
@property (nonatomic, strong) NSMutableArray *items;
@property (nonatomic, strong) NSMutableArray *uploads;   // attachments being (or to be) uploaded
// Sent photos and videos: { chat, id, kind, file, preview, at }.
@property (nonatomic, strong) NSMutableArray *sentFiles;
@property (nonatomic, strong) NSMutableDictionary *reads;   // "chat|thread" -> { chat, thread, upTo }
@property (nonatomic, assign) BOOL readBusy;
@property (nonatomic, strong) NSMutableDictionary *readDone; // "chat|thread" -> newest read (this run)
@property (nonatomic, strong) NSMutableDictionary *readTries;   // "chat|thread" -> refusals so far (1.18.3)
@property (nonatomic, strong) NSMutableDictionary *localReads; // "chat|thread" -> { upTo, left, base } (1.6.2)
@property (nonatomic, strong) NSMutableDictionary *sendingItem;
@property (nonatomic, assign) NSTimeInterval retryDelay;
@property (nonatomic, assign) BOOL retryScheduled;
@property (nonatomic, assign) UIBackgroundTaskIdentifier background;
@property (nonatomic, assign) SCNetworkReachabilityRef reach;
@property (nonatomic, copy) NSString *reachHost;
@end

@implementation RGOutbox

+ (RGOutbox *)shared {
    static RGOutbox *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[RGOutbox alloc] init]; });
    return shared;
}

+ (NSString *)folder {
    return [RGAccounts folder:@"Outbox" caches:NO];   // (1.10.0: the live account's)
}

// 1.10.0: another account's queue. What the one before had waiting stays
// in its folder and goes on when it's live again (a repeat is answered
// without sending twice: client_id).
- (void)accountChanged {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    self.items = [NSMutableArray array];
    self.uploads = [NSMutableArray array];
    self.sentFiles = [NSMutableArray array];
    self.reads = [NSMutableDictionary dictionary];
    self.readDone = [NSMutableDictionary dictionary];
    self.localReads = nil;
    self.sendingItem = nil;
    self.readBusy = NO;
    self.retryScheduled = NO;
    self.retryDelay = 2;
    [self load];
    [self updateBackground];
    [self kick];
}

- (id)init {
    if ((self = [super init])) {
        _items = [NSMutableArray array];
        _uploads = [NSMutableArray array];
        _sentFiles = [NSMutableArray array];
        _reads = [NSMutableDictionary dictionary];
        _readDone = [NSMutableDictionary dictionary];
        _retryDelay = 2;
        _background = UIBackgroundTaskInvalid;
        [self load];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(becameActive)
            name:UIApplicationDidBecomeActiveNotification object:nil];
        // (After launch: the session's state is asked first.)
        [self performSelector:@selector(kick) withObject:nil afterDelay:1.5];
    }
    return self;
}

- (void)becameActive {
    self.retryDelay = 2;
    [self kick];
}

#pragma mark - kept on disk

- (NSString *)queuePath {
    return [[RGOutbox folder] stringByAppendingPathComponent:kQueueFile];
}

- (void)save {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:self.items.count];
    for (NSDictionary *item in self.items) {
        NSMutableDictionary *kept = [NSMutableDictionary dictionary];
        for (NSString *k in @[@"uid", @"chat", @"thread", @"path", @"fields", @"show", @"reply", @"date", @"failed"])
            if (item[k]) kept[k] = item[k];
        NSMutableArray *as = [NSMutableArray array];
        for (NSDictionary *a in item[@"attachments"]) {
            NSMutableDictionary *k = [NSMutableDictionary dictionary];
            for (NSString *key in @[@"kind", @"duration", @"token", @"tokenAt", @"w", @"h", @"asFile", @"fileName", @"spoiler", @"record", @"waveform", @"zoom", @"title", @"artist", @"fixed", @"cover"]) if (a[key]) k[key] = a[key];
            for (NSString *key in @[@"file", @"preview"])
                if ([a[key] isKindOfClass:[NSString class]]) k[key] = [a[key] lastPathComponent];
            [as addObject:k];
        }
        kept[@"attachments"] = as;
        [out addObject:kept];
    }
    NSMutableArray *sent = [NSMutableArray array];
    for (NSDictionary *f in self.sentFiles) {
        NSMutableDictionary *k = [f mutableCopy];
        for (NSString *key in @[@"file", @"preview"])
            if ([k[key] isKindOfClass:[NSString class]]) k[key] = [k[key] lastPathComponent];
        [sent addObject:k];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{ @"items": out, @"sent": sent, @"reads": [self.reads allValues] ?: @[] } options:0 error:NULL];
    [data writeToFile:[self queuePath] atomically:YES];
}

- (void)load {
    NSString *folder = [RGOutbox folder];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSData *data = [NSData dataWithContentsOfFile:[self queuePath]];
    id kept = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL] : nil;
    // (1.3.0 kept just the items.)
    NSArray *list = [kept isKindOfClass:[NSDictionary class]] ? kept[@"items"] : kept;
    NSArray *sent = [kept isKindOfClass:[NSDictionary class]] ? kept[@"sent"] : nil;
    NSArray *reads = [kept isKindOfClass:[NSDictionary class]] ? kept[@"reads"] : nil;
    if ([reads isKindOfClass:[NSArray class]]) for (NSDictionary *r in reads) {
        if (![r isKindOfClass:[NSDictionary class]] || ![r[@"chat"] isKindOfClass:[NSNumber class]]) continue;
        self.reads[[NSString stringWithFormat:@"%@|%@", r[@"chat"], r[@"thread"] ?: @""]] = r;
    }
    NSMutableSet *used = [NSMutableSet setWithObject:kQueueFile];
    if ([sent isKindOfClass:[NSArray class]]) for (NSMutableDictionary *f in sent) {
        if (![f isKindOfClass:[NSMutableDictionary class]]) continue;
        for (NSString *key in @[@"file", @"preview"]) {
            if (![f[key] isKindOfClass:[NSString class]]) continue;
            [used addObject:f[key]];
            f[key] = [folder stringByAppendingPathComponent:f[key]];
        }
        [self.sentFiles addObject:f];
    }
    if ([list isKindOfClass:[NSArray class]]) for (NSMutableDictionary *item in list) {
        if (![item isKindOfClass:[NSMutableDictionary class]] || ![item[@"uid"] isKindOfClass:[NSString class]]) continue;
        NSArray *had = RGArr(item[@"attachments"]);
        NSMutableArray *as = [NSMutableArray array];
        for (NSMutableDictionary *a in had) {
            if (![a isKindOfClass:[NSMutableDictionary class]] || ![a[@"file"] isKindOfClass:[NSString class]]) continue;
            NSString *file = [folder stringByAppendingPathComponent:a[@"file"]];
            if (![fm fileExistsAtPath:file]) continue;
            [used addObject:a[@"file"]];
            a[@"file"] = file;
            if ([a[@"preview"] isKindOfClass:[NSString class]]) {
                [used addObject:a[@"preview"]];
                a[@"preview"] = [folder stringByAppendingPathComponent:a[@"preview"]];
            }
            a[@"chat"] = item[@"chat"];
            a[@"queued"] = @YES;
            // (An upload's state is asked again: a video may have been
            // still being prepared on the server.)
            a[@"state"] = a[@"token"] ? @"processing" : @"waiting";
            [as addObject:a];
            [self.uploads addObject:a];
        }
        NSString *text = [item[@"fields"] isKindOfClass:[NSDictionary class]] ? item[@"fields"][@"text"] : nil;
        if (had.count && !as.count && ![text length]) continue;   // (nothing left to send)
        item[@"attachments"] = as;
        if (!item[@"thread"]) item[@"thread"] = @"";
        [self.items addObject:item];
    }
    // Files nothing needs any more (picked and left, sent a while ago) go
    // after an hour.
    for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL]) {
        if ([used containsObject:name]) continue;
        NSString *path = [folder stringByAppendingPathComponent:name];
        NSDate *changed = [[fm attributesOfItemAtPath:path error:NULL] fileModificationDate];
        if (!changed || -[changed timeIntervalSinceNow] > 3600) [fm removeItemAtPath:path error:NULL];
    }
}

#pragma mark - the queue

- (void)add:(NSMutableDictionary *)item {
    item[@"uid"] = [NSString stringWithFormat:@"%08x%08x-%08x", arc4random(), arc4random(), arc4random()];
    item[@"date"] = @((long long)[[NSDate date] timeIntervalSince1970]);
    if (!item[@"thread"]) item[@"thread"] = @"";
    NSMutableArray *as = [NSMutableArray array];
    for (NSMutableDictionary *a in item[@"attachments"] ?: @[]) {
        a[@"queued"] = @YES;
        [as addObject:a];
        if (![self.uploads containsObject:a]) [self.uploads addObject:a];
    }
    item[@"attachments"] = as;
    [self.items addObject:item];
    [self save];
    [self changedChat:item[@"chat"]];
    [self pump];
}

- (NSDictionary *)itemWithId:(NSString *)uid {
    for (NSDictionary *item in self.items) if ([item[@"uid"] isEqualToString:uid]) return item;
    return nil;
}

- (BOOL)isSendingIn:(long long)chat {
    return self.sendingItem && [self.sendingItem[@"chat"] longLongValue] == chat;
}

static NSString *durationText(long d) {
    return [NSString stringWithFormat:@"%ld:%02ld", d / 60, d % 60];
}

- (NSArray *)pendingIn:(long long)chat thread:(NSString *)thread {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *item in self.items) {
        if ([item[@"chat"] longLongValue] != chat || ![item[@"thread"] isEqualToString:thread ?: @""]) continue;
        NSDictionary *f = [item[@"fields"] isKindOfClass:[NSDictionary class]] ? item[@"fields"] : @{};
        NSString *text = RGStr(f[@"text"]);
        NSArray *format = RGArrOrNil(item[@"entities"]);   // (1.6.0)
        NSMutableDictionary *base = [@{ @"id": @0, @"uid": item[@"uid"], @"date": item[@"date"] ?: @0, @"out": @YES,
            @"sender": @"", @"text": @"", @"service": [NSNull null], @"edited": @NO, @"read": @NO,
            @"state": item[@"failed"] ? @"failed" : @"sending" } mutableCopy];
        if ([item[@"reply"] isKindOfClass:[NSDictionary class]]) base[@"reply"] = item[@"reply"];
        NSArray *as = item[@"attachments"];
        if (as.count) {
            // One message per photo or video (an album when there are
            // more), each showing the file on the phone.
            for (NSUInteger i = 0; i < as.count; i++) {
                NSDictionary *a = as[i];
                NSMutableDictionary *m = [base mutableCopy];
                NSString *state = a[@"state"];
                NSString *label = [state isEqual:@"uploading"] || [state isEqual:@"processing"]
                    ? [NSString stringWithFormat:RGL(@"Sending... %d%%"), (int)roundf([a[@"progress"] floatValue] * 100)] : RGL(@"Sending...");
                if ([a[@"record"] isEqual:@"voice"]) {
                    // (1.12.0) A recorded voice message: its row.
                    m[@"media"] = @{ @"kind": @"voice", @"duration": a[@"duration"] ?: @0, @"src": @"", @"label": label,
                        @"waveform": RGArr(a[@"waveform"]) };
                    [out addObject:m];
                    continue;
                }
                if ([a[@"kind"] isEqual:@"audio"]) {
                    // (1.21.0) A song: its row.
                    NSString *name = RGStr(a[@"fileName"]);
                    m[@"media"] = @{ @"kind": @"music", @"song": RGStr(a[@"title"]), @"artist": RGStr(a[@"artist"]), @"title": RGStr(a[@"title"]).length ? a[@"title"] : name,
                        @"name": name, @"ext": @"m4a", @"duration": a[@"duration"] ?: @0, @"src": @"", @"label": label };
                    if (as.count > 1 && ![f[@"apart"] isEqual:@"1"]) m[@"album"] = item[@"uid"];
                    if (i == as.count - 1 || [f[@"apart"] isEqual:@"1"]) {
                        if (i == 0 || ![f[@"apart"] isEqual:@"1"]) { m[@"text"] = text; if (format) m[@"entities"] = format; }
                    }
                    [out addObject:m];
                    continue;
                }
                if ([a[@"asFile"] boolValue]) {
                    // (1.12.0) A file: its row (a group of them, one bubble).
                    NSString *name = [a[@"fileName"] isKindOfClass:[NSString class]] ? a[@"fileName"] : RGL(@"File");
                    NSDictionary *attrs = [a[@"file"] isKindOfClass:[NSString class]] ? [[NSFileManager defaultManager] attributesOfItemAtPath:a[@"file"] error:NULL] : nil;
                    m[@"media"] = @{ @"kind": @"file", @"name": name, @"title": name, @"ext": [name pathExtension] ?: @"", @"src": @"",
                        @"size": @([attrs fileSize]), @"label": label };
                    if (as.count > 1 && ![f[@"apart"] isEqual:@"1"]) m[@"album"] = item[@"uid"];
                    if (i == as.count - 1 || [f[@"apart"] isEqual:@"1"]) {
                        // (The caption: under the group, or on the first one alone.)
                        if (i == 0 || ![f[@"apart"] isEqual:@"1"]) { m[@"text"] = text; if (format) m[@"entities"] = format; }
                    }
                    [out addObject:m];
                    continue;
                }
                if (i == 0) m[@"text"] = text;
                if (i == 0 && format) m[@"entities"] = format;
                if (as.count > 1) m[@"album"] = item[@"uid"];
                NSString *url = [NSString stringWithFormat:@"rg-local://%@/%u", item[@"uid"], (unsigned)i];
                BOOL video = [a[@"kind"] isEqual:@"video"] || [a[@"kind"] isEqual:@"note"];
                NSString *picture = video ? a[@"preview"] : a[@"file"];
                if ([picture isKindOfClass:[NSString class]]) [RGImages useLocal:picture forURL:url];
                CGFloat w = [a[@"w"] floatValue], h = [a[@"h"] floatValue];
                if (w < 1 || h < 1) w = h = 230;
                // (A video message being made ready: no picture yet.)
                if (![picture isKindOfClass:[NSString class]]) url = @"";
                NSMutableDictionary *photo = [@{ @"w": @(w), @"h": @(h), @"src": url, @"full": url, @"cached": @YES } mutableCopy];
                if ([a[@"record"] isEqual:@"note"]) {
                    // (1.12.0) A recorded video message: its circle.
                    NSDictionary *note = @{ @"kind": @"note", @"duration": a[@"duration"] ?: @0, @"src": @"" };
                    photo[@"media"] = note;
                    photo[@"note"] = @YES;
                    m[@"media"] = note;
                }

                if ([state isEqual:@"uploading"] || [state isEqual:@"processing"])
                    photo[@"label"] = [NSString stringWithFormat:@"%d%%", (int)roundf([a[@"progress"] floatValue] * 100)];
                else if ([state isEqual:@"preparing"] && [a[@"record"] isEqual:@"note"])
                    photo[@"label"] = [a[@"progress"] floatValue] > 0
                        ? [NSString stringWithFormat:RGL(@"Preparing %d%%"), (int)roundf([a[@"progress"] floatValue] * 100)] : RGL(@"Preparing");
                else if (video && [a[@"duration"] longValue] > 0) photo[@"label"] = durationText([a[@"duration"] longValue]);
                m[@"photo"] = photo;
                [out addObject:m];
            }
            continue;
        }
        NSDictionary *show = RGDict(item[@"show"]);
        if (show[@"sticker"]) base[@"sticker"] = show[@"sticker"];
        else if (show[@"photo"]) base[@"photo"] = show[@"photo"];
        else {
            base[@"text"] = text.length ? text : RGL(@"Sticker");
            if (text.length && format) base[@"entities"] = format;
        }
        [out addObject:base];
    }
    return out;
}

- (NSDictionary *)latestByChat {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSDictionary *item in self.items) {
        NSDictionary *f = [item[@"fields"] isKindOfClass:[NSDictionary class]] ? item[@"fields"] : @{};
        NSString *text = RGStr(f[@"text"]);
        NSArray *as = item[@"attachments"];
        if (as.count && !text.length) {
            BOOL video = [[as[0] objectForKey:@"kind"] isEqual:@"video"];
            text = as.count > 1 ? RGL(@"Album") : video ? RGL(@"Video") : RGL(@"Photo");
        } else if (!as.count && [item[@"path"] isEqual:@"/sticker"]) {
            NSDictionary *show = [item[@"show"] isKindOfClass:[NSDictionary class]] ? item[@"show"] : @{};
            NSString *emoji = [show[@"sticker"] isKindOfClass:[NSDictionary class]] ? show[@"sticker"][@"emoji"] : nil;
            text = show[@"photo"] ? @"GIF" : [emoji length] ? [NSString stringWithFormat:@"%@ %@", emoji, RGL(@"Sticker")] : RGL(@"Sticker");
        }
        NSMutableDictionary *entry = [@{ @"text": text, @"date": item[@"date"] ?: @0 } mutableCopy];
        if (item[@"failed"]) entry[@"failed"] = @YES;
        out[item[@"chat"]] = entry;   // (the newest: items are in order)
    }
    return out;
}

- (void)useSentFiles:(NSArray *)messages chat:(long long)chat {
    if (!self.sentFiles.count) return;
    BOOL changed = NO;
    for (NSDictionary *m in messages) {
        if ([m[@"out"] boolValue] && [m[@"media"] isKindOfClass:[NSDictionary class]] && [m[@"media"][@"kind"] isEqual:@"voice"]) {
            // (1.12.0) Our recorded voice message: played from the phone's file.
            NSMutableDictionary *f = nil;
            for (NSMutableDictionary *s in self.sentFiles)
                if ([s[@"chat"] longLongValue] == chat && [s[@"id"] isEqual:m[@"id"]]) { f = s; break; }
            if (!f) continue;
            if ([f[@"file"] isKindOfClass:[NSString class]]) [[RGMedia shared] useLocal:f[@"file"] for:m[@"media"]];
            [self.sentFiles removeObject:f];
            changed = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if ([f[@"file"] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:f[@"file"] error:NULL];
            });
            continue;
        }
        if (![m[@"out"] boolValue] || ![m[@"photo"] isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *f = nil;
        for (NSMutableDictionary *s in self.sentFiles)
            if ([s[@"chat"] longLongValue] == chat && [s[@"id"] isEqual:m[@"id"]]) { f = s; break; }
        if (!f) continue;
        NSDictionary *photo = m[@"photo"];
        BOOL video = [f[@"kind"] isEqual:@"video"];
        NSString *picture = video ? f[@"preview"] : f[@"file"];
        if ([picture isKindOfClass:[NSString class]]) {
            if ([photo[@"src"] length]) [RGImages useLocal:picture forURL:photo[@"src"]];
            if ([photo[@"full"] length]) [RGImages useLocal:picture forURL:photo[@"full"]];
        }
        if (video && [f[@"file"] isKindOfClass:[NSString class]] && [photo[@"media"] isKindOfClass:[NSDictionary class]])
            [[RGMedia shared] useLocal:f[@"file"] for:photo[@"media"]];
        // Done once the links are the lasting ones (?u=: copied to disk).
        NSString *src = RGStr(photo[@"src"]);
        NSRange u = [src rangeOfString:@"?u="];
        if (u.location == NSNotFound || NSMaxRange(u) >= src.length) continue;
        [self.sentFiles removeObject:f];
        changed = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            for (NSString *key in @[@"file", @"preview"])
                if ([f[key] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:f[key] error:NULL];
        });
    }
    if (changed) [self save];
}

- (NSDictionary *)sentFilePaths {
    NSMutableArray *photos = [NSMutableArray array], *videos = [NSMutableArray array];
    for (NSDictionary *f in self.sentFiles)
        for (NSString *key in @[@"file", @"preview"])
            if ([f[key] isKindOfClass:[NSString class]]) [[f[@"kind"] isEqual:@"video"] ? videos : photos addObject:f[key]];
    return @{ @"photo": photos, @"video": videos };
}

- (void)clearSentFiles:(NSString *)kind {
    BOOL changed = NO;
    for (NSDictionary *f in [self.sentFiles copy]) {
        if (![([f[@"kind"] isEqual:@"video"] ? @"video" : @"photo") isEqualToString:kind]) continue;
        for (NSString *key in @[@"file", @"preview"])
            if ([f[key] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:f[key] error:NULL];
        [self.sentFiles removeObject:f];
        changed = YES;
    }
    if (changed) [self save];
}

- (void)retry:(NSString *)uid {
    NSMutableDictionary *item = (NSMutableDictionary *)[self itemWithId:uid];
    if (!item) return;
    [item removeObjectForKey:@"failed"];
    [item removeObjectForKey:@"expiredTries"];
    for (NSMutableDictionary *a in item[@"attachments"]) {
        if (![a[@"hard"] boolValue]) continue;
        [a removeObjectForKey:@"hard"];
        [a removeObjectForKey:@"error"];
        [a removeObjectForKey:@"token"];
        a[@"state"] = @"waiting";
    }
    self.retryDelay = 2;
    [self save];
    [self changedChat:item[@"chat"]];
    [self pump];
}

- (void)cancel:(NSString *)uid {
    NSMutableDictionary *item = (NSMutableDictionary *)[self itemWithId:uid];
    if (!item || item == self.sendingItem) return;   // (on its way: it goes)
    for (NSMutableDictionary *a in item[@"attachments"]) [self drop:a];
    [self.items removeObject:item];
    [self save];
    [self changedChat:item[@"chat"]];
    [self pump];
}

- (void)clear {
    for (NSMutableDictionary *a in [self.uploads copy]) [self drop:a];
    for (NSDictionary *item in self.items) for (NSMutableDictionary *a in item[@"attachments"]) [self drop:a];
    [self.items removeAllObjects];
    for (NSDictionary *f in self.sentFiles)
        for (NSString *key in @[@"file", @"preview"])
            if ([f[key] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:f[key] error:NULL];
    [self.sentFiles removeAllObjects];
    [self.reads removeAllObjects];
    [self.readDone removeAllObjects];
    self.sendingItem = nil;
    [self save];
    [self updateBackground];
}

- (void)changedChat:(NSNumber *)chat {
    [[NSNotificationCenter defaultCenter] postNotificationName:RGOutboxChanged object:nil userInfo:@{ @"chat": chat ?: @0 }];
}

- (void)fail:(NSMutableDictionary *)item message:(NSString *)message {
    item[@"failed"] = message.length ? message : RGL(@"Couldn't send it.");
    [self save];
    [self changedChat:item[@"chat"]];
    [[NSNotificationCenter defaultCenter] postNotificationName:RGOutboxFailed object:nil
        userInfo:@{ @"chat": item[@"chat"] ?: @0, @"thread": item[@"thread"] ?: @"", @"message": item[@"failed"] }];
}

// Connection trouble (or the server busy / restarting / locked): try again
// later. Anything else the server says is a refusal.
static BOOL retryable(NSInteger status) {
    return status == 0 || status >= 500 || status == 401 || status == 403 || status == 408 || status == 409 || status == 429;
}

#pragma mark - sending

// Sends the first item of each chat whose photos and videos are on the
// server (one request at a time; later ones in a chat wait for it).
- (void)pump {
    if (!self.sendingItem) {
        NSMutableSet *busyChats = [NSMutableSet set];
        for (NSMutableDictionary *item in [self.items copy]) {
            if (item[@"failed"] || [busyChats containsObject:item[@"chat"]]) continue;
            [busyChats addObject:item[@"chat"]];
            if (![self ready:item]) continue;
            [self send:item];
            break;
        }
    }
    [self sendRead];
    [self updateBackground];
}

#pragma mark - reads (1.4.4)

- (void)read:(long long)chat thread:(NSString *)thread upTo:(long long)messageId {
    if (!chat || messageId <= 0) return;
    thread = thread ?: @"";
    NSString *key = [NSString stringWithFormat:@"%lld|%@", chat, thread];
    if ([self.reads[key][@"upTo"] longLongValue] >= messageId || [self.readDone[key] longLongValue] >= messageId) return;
    self.readDone[key] = @(messageId);
    self.reads[key] = @{ @"chat": @(chat), @"thread": thread, @"upTo": @(messageId) };
    [self save];
    [self sendRead];
}

- (NSDictionary *)readUpTo {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    // (Also the ones still waiting from before a restart.)
    for (NSDictionary *r in [self.reads allValues])
        if (![r[@"thread"] length]) out[r[@"chat"]] = r[@"upTo"];
    for (NSString *key in self.readDone) {
        if (![key hasSuffix:@"|"]) continue;   // (whole chats)
        if ([self.readDone[key] longLongValue] > [out[@([key longLongValue])] longLongValue]) out[@([key longLongValue])] = self.readDone[key];
    }
    return out;
}

- (void)noteRead:(NSDictionary *)info base:(NSInteger)serverUnread {
    long long chat = [info[@"chat"] longLongValue], upTo = [info[@"upTo"] longLongValue];
    if (!chat || upTo <= 0) return;
    if (!self.localReads) self.localReads = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%lld|%@", chat, [info[@"thread"] length] ? info[@"thread"] : @""];
    NSDictionary *had = self.localReads[key];
    // (A later read of the same stretch keeps the first base: the server's
    // count from before any of it.)
    NSInteger base = had && serverUnread >= [had[@"base"] integerValue] ? [had[@"base"] integerValue] : serverUnread;
    if (had && [had[@"upTo"] longLongValue] > upTo) return;
    self.localReads[key] = @{ @"upTo": @(upTo), @"left": @(MAX(0, [info[@"left"] integerValue])), @"base": @(base),
                              @"newest": info[@"newest"] ?: @0 };
}

- (NSDictionary *)shownRow:(NSDictionary *)row thread:(NSString *)thread {
    if (![row[@"id"] isKindOfClass:[NSNumber class]]) return row;
    NSString *key = [NSString stringWithFormat:@"%@|%@", row[@"id"], thread ?: @""];
    NSInteger unread = [row[@"unread"] integerValue];
    NSDictionary *rec = self.localReads[key];
    if (unread <= 0) {
        if (rec) [self.localReads removeObjectForKey:key];
        return row;
    }
    long long last = [row[@"lastId"] longLongValue], serverLine = [row[@"lastRead"] longLongValue];
    NSInteger shown = unread;
    long long upTo = 0;
    if (rec) {
        upTo = [rec[@"upTo"] longLongValue];
        if ((serverLine && serverLine >= upTo) || unread < [rec[@"base"] integerValue]) {
            [self.localReads removeObjectForKey:key];   // (the server caught up)
            return row;
        }
        // What was left below the screen, plus what came since.
        shown = MIN(unread, [rec[@"left"] integerValue] + MAX(0, unread - [rec[@"base"] integerValue]));
        if (last && upTo >= last) shown = 0;
    } else {
        // (After a restart: only reads still on their way are known.)
        upTo = [self.readDone[key] longLongValue];
        for (NSDictionary *r in [self.reads allValues])
            if ([[NSString stringWithFormat:@"%@|%@", r[@"chat"], r[@"thread"]] isEqual:key]) upTo = MAX(upTo, [r[@"upTo"] longLongValue]);
        if (!(upTo && last && upTo >= last)) return row;
        shown = 0;
    }
    if (shown == unread) return row;
    NSMutableDictionary *m = [row mutableCopy];
    m[@"unread"] = @(shown);
    // (The chat opens at our line, not the server's older one.)
    m[@"lastRead"] = shown ? @(MAX(serverLine, upTo)) : @0;
    m[@"server"] = row;
    return m;
}

// One at a time; a read the server can't take now waits like a message.
- (void)sendRead {
    if (self.readBusy || !self.reads.count) return;
    NSString *key = [[self.reads allKeys] firstObject];
    NSDictionary *r = self.reads[key];
    self.readBusy = YES;
    NSString *thread = r[@"thread"];
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/seen%@%@", r[@"chat"], [thread length] ? @"?" : @"", thread ?: @""];
    [[RGAPI shared] post:path fields:@{ @"ids": [r[@"upTo"] description] } done:^(NSInteger status, id json, NSString *error) {
        self.readBusy = NO;
        // 503: Telegram didn't take it (1.18.3). Tried again later, at most
        // 8 times: then it's dropped, and so is our own count of it, so the
        // list shows what Telegram says instead of a read that never was.
        if (status == 503) {
            if (!self.readTries) self.readTries = [NSMutableDictionary dictionary];
            NSInteger tries = [self.readTries[key] integerValue] + 1;
            self.readTries[key] = @(tries);
            if (tries < 8) { [self later]; return; }
            [self.readTries removeObjectForKey:key];
            [self.readDone removeObjectForKey:key];
            [self.localReads removeObjectForKey:key];
        } else if (retryable(status)) { [self later]; return; }
        else [self.readTries removeObjectForKey:key];
        // Done (or refused for good): unless a newer read came meanwhile.
        if ([self.reads[key][@"upTo"] isEqual:r[@"upTo"]]) {
            [self.reads removeObjectForKey:key];
            [self save];
        }
        [self sendRead];
    }];
}

- (BOOL)ready:(NSMutableDictionary *)item {
    BOOL ok = YES;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSMutableDictionary *a in item[@"attachments"]) {
        if ([a[@"hard"] boolValue]) {
            [self fail:item message:a[@"error"]];
            return NO;
        }
        if (a[@"token"] && now - [a[@"tokenAt"] doubleValue] > kTokenLife) {
            [a removeObjectForKey:@"token"];
            a[@"state"] = @"waiting";
        }
        if (!a[@"token"]) {
            ok = NO;
            if (a[@"file"] && ![a[@"busy"] boolValue]) [self startUpload:a];
            continue;
        }
        if (![a[@"state"] isEqual:@"ready"]) {
            ok = NO;
            if (![a[@"polling"] boolValue]) [self poll:a];
        }
    }
    return ok;
}

- (NSString *)pathFor:(NSDictionary *)item sub:(NSString *)sub {
    NSString *thread = item[@"thread"];
    return [NSString stringWithFormat:@"/api/v1/chat/%@%@%@%@", item[@"chat"], sub, thread.length ? @"?" : @"", thread ?: @""];
}

- (void)send:(NSMutableDictionary *)item {
    self.sendingItem = item;
    NSMutableDictionary *fields = [item[@"fields"] mutableCopy] ?: [NSMutableDictionary dictionary];
    fields[@"client_id"] = item[@"uid"];
    NSMutableArray *tokens = [NSMutableArray array];
    NSMutableArray *spoilers = [NSMutableArray array];   // (1.11.0: hidden with a spoiler)
    for (NSDictionary *a in item[@"attachments"]) {
        [tokens addObject:a[@"token"]];
        if ([a[@"spoiler"] boolValue]) [spoilers addObject:a[@"token"]];
    }
    if (tokens.count) fields[@"media"] = [tokens componentsJoinedByString:@","];
    if (spoilers.count) fields[@"spoilers"] = [spoilers componentsJoinedByString:@","];
    [[RGAPI shared] post:[self pathFor:item sub:item[@"path"] ?: @"/send"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        self.sendingItem = nil;
        if (status < 300 && [json isKindOfClass:[NSDictionary class]]) {
            [self sent:item answer:json];
        } else if ([json isKindOfClass:[NSDictionary class]] && [json[@"error"] isEqual:@"expired"] && [item[@"expiredTries"] integerValue] < 2) {
            // The server no longer has an upload: they go again.
            item[@"expiredTries"] = @([item[@"expiredTries"] integerValue] + 1);
            for (NSMutableDictionary *a in item[@"attachments"]) { [a removeObjectForKey:@"token"]; a[@"state"] = @"waiting"; }
            [self save];
        } else if (retryable(status) || status < 300) {
            if (status == 403) [RGAPI shared].csrf = nil;   // (a new session's token)
            [self later];
        } else {
            [self fail:item message:error];
        }
        [self pump];
    }];
}

- (void)sent:(NSMutableDictionary *)item answer:(NSDictionary *)answer {
    self.retryDelay = 2;
    [self.items removeObject:item];
    // The files stay until a chat shows the sent messages (useSentFiles:),
    // by the ids the server says it sent (1.3.1), or Clear Cache.
    NSArray *ids = RGArr(answer[@"sent"]);
    NSArray *as = item[@"attachments"];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSUInteger i = 0; i < as.count; i++) {
        NSMutableDictionary *a = as[i];
        [self.uploads removeObject:a];
        // (1.11.0: files aren't shown from the phone; 1.12.0: a video
        // message's recording isn't what was sent: the server cut it round.)
        if (i < ids.count && a[@"file"] && ![a[@"asFile"] boolValue] && ![a[@"kind"] isEqual:@"audio"] && ![a[@"record"] isEqual:@"note"]) {
            NSMutableDictionary *f = [@{ @"chat": item[@"chat"], @"id": ids[i], @"kind": a[@"kind"] ?: @"photo", @"file": a[@"file"], @"at": @(now) } mutableCopy];
            if (a[@"preview"]) f[@"preview"] = a[@"preview"];
            [self.sentFiles addObject:f];
        } else {
            for (NSString *key in @[@"file", @"preview"])
                if ([a[key] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:a[key] error:NULL];
        }
    }
    [self save];
    [self useSentFiles:answer[@"messages"] chat:[item[@"chat"] longLongValue]];
    [[NSNotificationCenter defaultCenter] postNotificationName:RGOutboxSent object:nil
        userInfo:@{ @"chat": item[@"chat"] ?: @0, @"thread": item[@"thread"] ?: @"", @"answer": answer, @"item": item }];
}

// Again in 2, 4, 8... up to 30 seconds, or as soon as the network says
// the server can be reached.
- (void)later {
    [self watchNetwork];
    if (self.retryScheduled) return;
    self.retryScheduled = YES;
    NSTimeInterval delay = self.retryDelay;
    self.retryDelay = MIN(30, delay * 2);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.retryScheduled = NO;
        [self kick];
    });
}

- (void)kick {
    for (NSMutableDictionary *a in [self.uploads copy])
        if ([a[@"state"] isEqual:@"waiting"] && a[@"file"] && ![a[@"busy"] boolValue]) [self startUpload:a];
    [self pump];
}

static void reachChanged(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags flags, void *info) {
    if (!(flags & kSCNetworkReachabilityFlagsReachable)) return;
    RGOutbox *outbox = [RGOutbox shared];
    outbox.retryDelay = 2;
    [outbox kick];
}

- (void)watchNetwork {
    NSString *host = [NSURL URLWithString:[[RGAPI shared] server]].host;
    if (!host.length || [host isEqualToString:self.reachHost]) return;
    if (self.reach) {
        SCNetworkReachabilitySetCallback(self.reach, NULL, NULL);
        SCNetworkReachabilitySetDispatchQueue(self.reach, NULL);
        CFRelease(self.reach);
        self.reach = NULL;
    }
    self.reachHost = host;
    self.reach = SCNetworkReachabilityCreateWithName(NULL, host.UTF8String);
    if (!self.reach) return;
    SCNetworkReachabilitySetCallback(self.reach, reachChanged, NULL);
    SCNetworkReachabilitySetDispatchQueue(self.reach, dispatch_get_main_queue());
}

#pragma mark - uploads

- (void)changedAttachment:(NSMutableDictionary *)a error:(NSString *)error {
    [[NSNotificationCenter defaultCenter] postNotificationName:RGAttachmentChanged object:a userInfo:error ? @{ @"error": error } : nil];
    if ([a[@"queued"] boolValue]) [self changedChat:a[@"chat"]];   // (its waiting bubble's percentage)
}

- (void)upload:(NSMutableDictionary *)a chat:(long long)chat {
    a[@"chat"] = @(chat);
    if (![self.uploads containsObject:a]) [self.uploads addObject:a];
    if ([a[@"queued"] boolValue]) {
        // (Its file is known now: kept, and the waiting message shows it.)
        [self save];
        [self changedChat:a[@"chat"]];
    }
    if (a[@"file"] && !a[@"token"] && ![a[@"busy"] boolValue]) [self startUpload:a];
    [self pump];
}

// 1.10.2: "sending a photo / video..." for the others while it uploads
// (every 4 s at most).
- (void)sendingAction:(NSMutableDictionary *)a {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - [a[@"actionAt"] doubleValue] < 4) return;
    a[@"actionAt"] = @(now);
    NSString *kind = [a[@"record"] isKindOfClass:[NSString class]] ? a[@"record"] : [a[@"asFile"] boolValue] || [a[@"kind"] isEqual:@"audio"] ? @"file" : [a[@"kind"] isEqual:@"video"] ? @"video" : @"photo";
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%@/action", a[@"chat"]] fields:@{ @"action": kind }
                    done:^(NSInteger status, id json, NSString *error) {}];
}

// (1.21.0) A song's fields: its title, artist, length, and the cover
// (base64 JPEG: the phone's export leaves the file's artwork out).
- (NSDictionary *)songFields:(NSDictionary *)a {
    NSMutableDictionary *f = [@{ @"as_audio": @"1", @"title": RGStr(a[@"title"]), @"artist": RGStr(a[@"artist"]),
        @"duration": [NSString stringWithFormat:@"%ld", [a[@"duration"] longValue]] } mutableCopy];
    if (RGStr(a[@"cover"]).length) f[@"cover"] = a[@"cover"];
    return f;
}

- (void)startUpload:(NSMutableDictionary *)a {
    if ([a[@"dropped"] boolValue] || [a[@"busy"] boolValue] || [a[@"hard"] boolValue]) return;
    NSData *data = [NSData dataWithContentsOfFile:a[@"file"] options:NSDataReadingMappedIfSafe error:NULL];
    if (!data.length) {
        a[@"state"] = @"error";
        a[@"hard"] = @YES;
        a[@"error"] = RGL(@"A photo or video isn't on the phone any more. Pick it again.");
        [self changedAttachment:a error:a[@"error"]];
        [self pump];
        return;
    }
    a[@"busy"] = @YES;
    a[@"state"] = @"uploading";
    [self changedAttachment:a error:nil];
    [self updateBackground];
    BOOL video = [a[@"kind"] isEqual:@"video"];
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/upload", a[@"chat"]];
    a[@"progress"] = @0;
    [self sendingAction:a];
    // (1.11.0: a file sent as it is: as_file and its own name.)
    BOOL asFile = [a[@"asFile"] boolValue];
    // (1.12.0: a recording: record=voice|note.)
    NSString *record = RGStrOrNil(a[@"record"]);
    // (1.21.0: a song: as_audio, its title, artist and length.)
    BOOL song = [a[@"kind"] isEqual:@"audio"];
    NSString *type = record ? ([record isEqual:@"voice"] ? @"audio/mp4" : @"video/quicktime")
        : song ? @"audio/mp4" : asFile ? @"application/octet-stream" : video ? @"video/mp4" : @"image/jpeg";
    NSDictionary *fields = record ? ([a[@"zoom"] isKindOfClass:[NSString class]] ? @{ @"record": record, @"zoom": a[@"zoom"] } : @{ @"record": record })
        : song ? [self songFields:a]
        : asFile ? @{ @"as_file": @"1" } : nil;
    NSString *filename = record ? ([record isEqual:@"voice"] ? @"voice.m4a" : @"note.mov") : asFile || song ? a[@"fileName"] : nil;
    [[RGAPI shared] upload:path name:@"file" data:data type:type filename:filename
                    fields:fields progress:^(float sent) {
        // (Each 2%: every change redraws the strip and the waiting bubble.)
        if ([a[@"dropped"] boolValue] || (int)(sent * 50) == (int)([a[@"progress"] floatValue] * 50)) return;
        a[@"progress"] = @(sent);
        [self sendingAction:a];
        [self changedAttachment:a error:nil];
    } done:^(NSInteger status, id json, NSString *error) {
        [a removeObjectForKey:@"busy"];
        if ([a[@"dropped"] boolValue]) { [self updateBackground]; return; }
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"token"] isKindOfClass:[NSString class]]) {
            a[@"token"] = json[@"token"];
            a[@"tokenAt"] = @([[NSDate date] timeIntervalSince1970]);
            BOOL processing = [json[@"status"] isEqual:@"processing"];
            a[@"state"] = processing ? @"processing" : @"ready";
            a[@"progress"] = @0;
            if ([a[@"queued"] boolValue]) [self save];
            [self changedAttachment:a error:nil];
            if (processing) [self poll:a];
            [self pump];
            return;
        }
        if (retryable(status) || status < 300) {
            if (status == 403) [RGAPI shared].csrf = nil;
            a[@"state"] = @"waiting";
            [self changedAttachment:a error:nil];
            [self later];
            [self updateBackground];
            return;
        }
        a[@"state"] = @"error";
        a[@"hard"] = @YES;
        a[@"error"] = error ?: RGL(@"The upload failed.");
        [self changedAttachment:a error:a[@"error"]];
        [self pump];
    }];
}

// A video being prepared on the server: its progress until it's ready.
- (void)poll:(NSMutableDictionary *)a {
    a[@"polling"] = @YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([a[@"dropped"] boolValue] || !a[@"token"]) { [a removeObjectForKey:@"polling"]; return; }
        NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/upload/%@/state", a[@"chat"], a[@"token"]];
        [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
            [a removeObjectForKey:@"polling"];
            if ([a[@"dropped"] boolValue]) return;
            NSString *state = [json isKindOfClass:[NSDictionary class]] ? json[@"status"] : nil;
            if ([state isEqual:@"ready"]) {
                a[@"state"] = @"ready";
            } else if (status == 404) {
                // (Gone from the server: it goes up again.)
                [a removeObjectForKey:@"token"];
                a[@"state"] = @"waiting";
                [self startUpload:a];
            } else if ([state isEqual:@"error"]) {
                a[@"state"] = @"error";
                a[@"hard"] = @YES;
                a[@"error"] = [json[@"error"] length] ? json[@"error"] : RGL(@"The video couldn't be prepared for sending.");
                [self changedAttachment:a error:a[@"error"]];
                [self pump];
                return;
            } else {
                if ([json isKindOfClass:[NSDictionary class]] && json[@"progress"]) a[@"progress"] = json[@"progress"];
                [self poll:a];   // (also when the connection dropped)
            }
            [self changedAttachment:a error:nil];
            [self pump];
        }];
    });
}

- (void)drop:(NSMutableDictionary *)a {
    a[@"dropped"] = @YES;
    [self.uploads removeObject:a];
    for (NSString *k in @[@"file", @"preview"])
        if ([a[k] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:a[k] error:NULL];
    [self updateBackground];
}

#pragma mark - background

// While something is on its way, iOS gives the app some minutes after
// leaving it (beginBackgroundTask).
- (BOOL)hasWork {
    if (self.sendingItem) return YES;
    for (NSDictionary *item in self.items) if (!item[@"failed"]) return YES;
    for (NSDictionary *a in self.uploads) if ([a[@"busy"] boolValue] || [a[@"polling"] boolValue]) return YES;
    return NO;
}

- (void)updateBackground {
    if (![self hasWork]) { [self endBackground]; return; }
    if (self.background != UIBackgroundTaskInvalid) return;
    self.background = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{ [self endBackground]; }];
}

- (void)endBackground {
    if (self.background == UIBackgroundTaskInvalid) return;
    [[UIApplication sharedApplication] endBackgroundTask:self.background];
    self.background = UIBackgroundTaskInvalid;
}

@end
