#import "RGCache.h"
#import "RGPerf.h"
#import "RGJSON.h"
#import "RGAccounts.h"

static const NSUInteger kMaxChats = 100;   // (1.4.3: topics are kept too)

@implementation RGCache

+ (dispatch_queue_t)queue {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("retrogram.cache", DISPATCH_QUEUE_SERIAL); });
    return q;
}

// (1.10.0: the live account's.)
+ (NSString *)folder {
    return [RGAccounts folder:@"data" caches:YES];
}

+ (NSDictionary *)read:(NSString *)name {
    RGPERF("cache.read");
    // (Files are written atomically: a read gets the old or the new one,
    // without waiting behind queued writes.)
    NSData *data = [NSData dataWithContentsOfFile:[[self folder] stringByAppendingPathComponent:name]];
    if (!data) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return RGDict(json);
}

+ (void)write:(NSDictionary *)json name:(NSString *)name prune:(BOOL)prune {
    NSString *folder = [self folder];
    dispatch_async([self queue], ^{
        // (Checked and written here: walking a big answer took the main thread.)
        if (![NSJSONSerialization isValidJSONObject:json]) return;
        NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
        [data writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES];
        // (1.22.2: at most once a minute: listing and dating every kept
        // file after each save kept the disk busy while images loaded.)
        static NSTimeInterval prunedAt;
        if (prune && [NSDate timeIntervalSinceReferenceDate] - prunedAt > 60) {
            prunedAt = [NSDate timeIntervalSinceReferenceDate];
            [self prune:folder];
        }
    });
}

// Only the kMaxChats most recently saved chats stay.
+ (void)prune:(NSString *)folder {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *chats = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL]) {
        if (![name hasPrefix:@"chat-"]) continue;
        NSString *path = [folder stringByAppendingPathComponent:name];
        NSDate *date = [[fm attributesOfItemAtPath:path error:NULL] fileModificationDate] ?: [NSDate distantPast];
        [chats addObject:@{ @"path": path, @"date": date }];
    }
    if (chats.count <= kMaxChats) return;
    [chats sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"date"] compare:b[@"date"]]; }];
    for (NSUInteger i = 0; i < chats.count - kMaxChats; i++) [fm removeItemAtPath:chats[i][@"path"] error:NULL];
}

+ (NSDictionary *)chatList { return [self read:@"chats.json"]; }
+ (void)saveChatList:(NSDictionary *)json { [self write:json name:@"chats.json" prune:NO]; }

+ (NSString *)chatName:(long long)chatId { return [NSString stringWithFormat:@"chat-%lld.json", chatId]; }
+ (NSDictionary *)chat:(long long)chatId { return [self read:[self chatName:chatId]]; }

// "topic=5" -> "5"; anything else (comments) isn't kept.
+ (NSString *)topicOf:(NSString *)thread {
    if (![thread hasPrefix:@"topic="]) return nil;
    long long t = [[thread substringFromIndex:6] longLongValue];
    return t > 0 ? [NSString stringWithFormat:@"%lld", t] : nil;
}

+ (NSString *)chatKey:(long long)chatId thread:(NSString *)thread {
    if (!thread.length) return [NSString stringWithFormat:@"%lld", chatId];
    NSString *t = [self topicOf:thread];
    return t ? [NSString stringWithFormat:@"%lld-t%@", chatId, t] : nil;
}

+ (NSDictionary *)chat:(long long)chatId thread:(NSString *)thread {
    NSString *key = [self chatKey:chatId thread:thread];
    return key ? [self read:[NSString stringWithFormat:@"chat-%@.json", key]] : nil;
}

+ (void)saveChat:(long long)chatId thread:(NSString *)thread answer:(NSDictionary *)json {
    NSString *key = [self chatKey:chatId thread:thread];
    if (!key) return;
    [self write:json name:[NSString stringWithFormat:@"chat-%@.json", key] prune:YES];
    NSArray *ms = RGArrOrNil(json[@"messages"]);
    NSNumber *newest = [ms.lastObject isKindOfClass:[NSDictionary class]] ? ms.lastObject[@"id"] : nil;
    if ([newest isKindOfClass:[NSNumber class]]) {
        [self index][key] = newest;
        [self write:[[self index] copy] name:@"index.json" prune:NO];
    }
}

+ (long long)newestId:(long long)chatId thread:(NSString *)thread {
    NSString *key = [self chatKey:chatId thread:thread];
    return key ? [[self index][key] longLongValue] : 0;
}

+ (NSDictionary *)topics:(long long)chatId { return [self read:[NSString stringWithFormat:@"topics-%lld.json", chatId]]; }
+ (void)saveTopics:(long long)chatId answer:(NSDictionary *)json {
    [self write:json name:[NSString stringWithFormat:@"topics-%lld.json", chatId] prune:NO];
}

// Each kept chat's newest message id (index.json), so the list knows which
// chats have something new to preload without reading their files.
static NSMutableDictionary *keptIndex;

+ (void)accountChanged {
    keptIndex = nil;
}

+ (NSMutableDictionary *)index {
    if (!keptIndex) {
        NSDictionary *have = [self read:@"index.json"];
        keptIndex = have ? [have mutableCopy] : [NSMutableDictionary dictionary];
    }
    return keptIndex;
}

+ (long long)newestId:(long long)chatId {
    return [[self index][[NSString stringWithFormat:@"%lld", chatId]] longLongValue];
}

+ (void)saveChat:(long long)chatId answer:(NSDictionary *)json {
    [self saveChat:chatId thread:nil answer:json];
}

+ (NSArray *)reactions:(long long)chatId {
    NSArray *list = [self read:[NSString stringWithFormat:@"reactions-%lld.json", chatId]][@"list"];
    return [list isKindOfClass:[NSArray class]] && list.count ? list : nil;
}

+ (void)saveReactions:(long long)chatId list:(NSArray *)list {
    if (!list.count) return;
    [self write:@{ @"list": list } name:[NSString stringWithFormat:@"reactions-%lld.json", chatId] prune:NO];
}

+ (NSString *)listsFolder { return [RGAccounts folder:@"lists" caches:NO]; }

+ (NSString *)listFile:(NSString *)list {
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < list.length; i++) {
        unichar c = [list characterAtIndex:i];
        BOOL ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '-';
        [safe appendString:ok ? [NSString stringWithFormat:@"%C", c] : @"_"];
    }
    return [[self listsFolder] stringByAppendingPathComponent:[NSString stringWithFormat:@"list-%@.json", safe]];
}

+ (NSDictionary *)list:(NSString *)list {
    if (!list.length) return [self chatList];
    NSData *data = [NSData dataWithContentsOfFile:[self listFile:list]];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return RGDict(json);
}

+ (void)saveList:(NSString *)list answer:(NSDictionary *)json {
    if (!list.length) return;
    NSString *path = [self listFile:list], *folder = [self listsFolder];
    dispatch_async([self queue], ^{
        if (![NSJSONSerialization isValidJSONObject:json]) return;
        [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
        [[NSJSONSerialization dataWithJSONObject:json options:0 error:NULL] writeToFile:path atomically:YES];
    });
}

+ (void)clear {
    [[self index] removeAllObjects];
    NSString *lists = [self listsFolder];
    dispatch_async([self queue], ^{ [[NSFileManager defaultManager] removeItemAtPath:lists error:NULL]; });
    NSString *folder = [self folder];
    dispatch_async([self queue], ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL])
            [fm removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
    });
}

@end
