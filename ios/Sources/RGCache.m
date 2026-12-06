#import "RGCache.h"

static const NSUInteger kMaxChats = 60;

@implementation RGCache

+ (dispatch_queue_t)queue {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("retrogram.cache", DISPATCH_QUEUE_SERIAL); });
    return q;
}

+ (NSString *)folder {
    static NSString *dir;
    if (!dir) {
        NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
        dir = [caches stringByAppendingPathComponent:@"data"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return dir;
}

+ (NSDictionary *)read:(NSString *)name {
    // (Files are written atomically: a read gets the old or the new one,
    // without waiting behind queued writes.)
    NSData *data = [NSData dataWithContentsOfFile:[[self folder] stringByAppendingPathComponent:name]];
    if (!data) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

+ (void)write:(NSDictionary *)json name:(NSString *)name prune:(BOOL)prune {
    NSString *folder = [self folder];
    dispatch_async([self queue], ^{
        // (Checked and written here: walking a big answer took the main thread.)
        if (![NSJSONSerialization isValidJSONObject:json]) return;
        NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
        [data writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES];
        if (prune) [self prune:folder];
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

// Each kept chat's newest message id (index.json), so the list knows which
// chats have something new to preload without reading their files.
+ (NSMutableDictionary *)index {
    static NSMutableDictionary *index;
    if (!index) {
        NSDictionary *have = [self read:@"index.json"];
        index = have ? [have mutableCopy] : [NSMutableDictionary dictionary];
    }
    return index;
}

+ (long long)newestId:(long long)chatId {
    return [[self index][[NSString stringWithFormat:@"%lld", chatId]] longLongValue];
}

+ (void)saveChat:(long long)chatId answer:(NSDictionary *)json {
    [self write:json name:[self chatName:chatId] prune:YES];
    NSArray *ms = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : nil;
    NSNumber *newest = [ms.lastObject isKindOfClass:[NSDictionary class]] ? ms.lastObject[@"id"] : nil;
    if ([newest isKindOfClass:[NSNumber class]]) {
        [self index][[NSString stringWithFormat:@"%lld", chatId]] = newest;
        [self write:[[self index] copy] name:@"index.json" prune:NO];
    }
}

+ (void)clear {
    [[self index] removeAllObjects];
    NSString *folder = [self folder];
    dispatch_async([self queue], ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:NULL])
            [fm removeItemAtPath:[folder stringByAppendingPathComponent:name] error:NULL];
    });
}

@end
