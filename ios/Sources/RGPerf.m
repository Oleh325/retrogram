#import "RGPerf.h"
#import <UIKit/UIKit.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <string.h>
#include <sys/sysctl.h>

static const double kSlow = 50;          // ms: a pass this long is noted
static const NSUInteger kMaxStalls = 300;
static const int kMaxStages = 160, kMaxInPass = 12;

static BOOL perfOn;
static double msPerTick;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

typedef struct { const char *name; unsigned count[2]; double total[2], longest[2]; } Stage;
static Stage stages[kMaxStages];
static int stageCount;

// The pass of the main run loop going on: when it began, and the main
// thread's stages in it (2 ms or more).
static uint64_t passStart;
static struct { const char *name; double ms; } inPass[kMaxInPass];
static int inPassCount;
static unsigned long passes, slow[4];
static double busyMs;
static NSMutableArray *stalls;
static NSTimeInterval watchingSince;
static CFRunLoopObserverRef observer;
static NSString *runName;   // this run's file in Caches/perf

static double msSince(uint64_t start) {
    return (mach_absolute_time() - start) * msPerTick;
}

RGPerfScope RGPerfScopeBegin(const char *name) {
    RGPerfScope s = { name, perfOn ? mach_absolute_time() : 0 };
    return s;
}

void RGPerfScopeEnd(RGPerfScope *scope) {
    if (!scope->start || !perfOn) return;
    double ms = msSince(scope->start);
    int main = pthread_main_np() ? 0 : 1;
    pthread_mutex_lock(&lock);
    Stage *st = NULL;
    for (int i = 0; i < stageCount; i++) {
        if (stages[i].name == scope->name || strcmp(stages[i].name, scope->name) == 0) { st = &stages[i]; break; }
    }
    if (!st && stageCount < kMaxStages) {
        st = &stages[stageCount++];
        memset(st, 0, sizeof(*st));
        st->name = scope->name;
    }
    if (st) {
        st->count[main]++;
        st->total[main] += ms;
        if (ms > st->longest[main]) st->longest[main] = ms;
    }
    pthread_mutex_unlock(&lock);
    if (main == 0 && ms >= 2 && inPassCount < kMaxInPass) {
        inPass[inPassCount].name = scope->name;
        inPass[inPassCount].ms = ms;
        inPassCount++;
    }
}

// What shows: the topmost screen's class.
static NSString *shownScreen(void) {
    UIViewController *vc = [UIApplication sharedApplication].keyWindow.rootViewController;
    for (int i = 0; vc && i < 12; i++) {
        if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
        else if ([vc isKindOfClass:[UINavigationController class]] && [(UINavigationController *)vc topViewController]) vc = [(UINavigationController *)vc topViewController];
        else if (vc.childViewControllers.count) vc = vc.childViewControllers.lastObject;
        else break;
    }
    return vc ? NSStringFromClass([vc class]) : @"?";
}

static void observe(CFRunLoopObserverRef o, CFRunLoopActivity activity, void *info) {
    if (!perfOn) return;
    if (activity == kCFRunLoopAfterWaiting) {
        passStart = mach_absolute_time();
        inPassCount = 0;
        return;
    }
    if (activity != kCFRunLoopBeforeWaiting || !passStart) return;
    double ms = msSince(passStart);
    passStart = 0;
    passes++;
    busyMs += ms;
    if (ms < kSlow) { inPassCount = 0; return; }
    if (ms >= 500) slow[3]++; else if (ms >= 250) slow[2]++; else if (ms >= 100) slow[1]++; else slow[0]++;
    NSMutableString *line = [NSMutableString stringWithFormat:@"%7.1fs %4.0fms %@ %@:",
        [NSDate timeIntervalSinceReferenceDate] - watchingSince, ms, shownScreen(),
        [UIApplication sharedApplication].applicationState == UIApplicationStateActive ? @"" : @" (inactive)"];
    if (!inPassCount) [line appendString:@" (no marked stage: UIKit layout / drawing?)"];
    for (int i = 0; i < inPassCount; i++) [line appendFormat:@" %s %.0f", inPass[i].name, inPass[i].ms];
    inPassCount = 0;
    [stalls addObject:line];
    if (stalls.count > kMaxStalls) [stalls removeObjectAtIndex:0];
}

@implementation RGPerf

+ (BOOL)on { return perfOn; }

+ (void)setOn:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"RGPerfLog"];
    if (on && !perfOn) { [self forget]; perfOn = YES; [self watch]; }
    else if (!on) perfOn = NO;
}

+ (void)start {
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    msPerTick = (double)tb.numer / tb.denom / 1e6;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saveRun) name:UIApplicationDidEnterBackgroundNotification object:nil];
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"RGPerfLog"]) return;
    [self clear];
    perfOn = YES;
    [self watch];
}

// Each run's numbers are kept on disk when the app goes to the background
// (iOS may end it there, and a day of use is many runs), sent with the
// next send.
+ (NSString *)runsFolder {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    return [caches stringByAppendingPathComponent:@"perf"];
}

+ (void)saveRun {
    if (!perfOn || !runName) return;
    NSString *folder = [self runsFolder];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    [[self runReport:12000] writeToFile:[folder stringByAppendingPathComponent:runName] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

// The memory and the runs kept (after a send, or when turned on).
+ (void)forget {
    [self clear];
    [[NSFileManager defaultManager] removeItemAtPath:[self runsFolder] error:NULL];
}

+ (void)watch {
    if (observer) return;
    observer = CFRunLoopObserverCreate(NULL, kCFRunLoopAfterWaiting | kCFRunLoopBeforeWaiting, true, 0, observe, NULL);
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
}

+ (void)clear {
    pthread_mutex_lock(&lock);
    stageCount = 0;
    pthread_mutex_unlock(&lock);
    stalls = [NSMutableArray array];
    passes = 0;
    busyMs = 0;
    memset(slow, 0, sizeof(slow));
    watchingSince = [NSDate timeIntervalSinceReferenceDate];
    runName = [NSString stringWithFormat:@"run-%.0f.txt", watchingSince];
}

static NSString *machine(void) {
    char buf[64] = { 0 };
    size_t size = sizeof(buf) - 1;
    if (sysctlbyname("hw.machine", buf, &size, NULL, 0) != 0) return @"?";
    return [NSString stringWithUTF8String:buf] ?: @"?";
}

+ (NSString *)stagesOf:(int)which {
    Stage copy[kMaxStages];
    pthread_mutex_lock(&lock);
    int n = stageCount;
    memcpy(copy, stages, sizeof(Stage) * n);
    pthread_mutex_unlock(&lock);
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        if (!copy[i].count[which]) continue;
        [rows addObject:@{ @"t": @(copy[i].total[which]), @"line": [NSString stringWithFormat:@"  %-28s %6u %9.0f %7.1f %6.1f",
            copy[i].name, copy[i].count[which], copy[i].total[which], copy[i].longest[which], copy[i].total[which] / copy[i].count[which]] }];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"t"] compare:a[@"t"]]; }];
    NSMutableString *out = [NSMutableString stringWithFormat:@"  %-28s %6s %9s %7s %6s\n", "stage", "count", "total ms", "max", "avg"];
    for (NSDictionary *r in rows) [out appendFormat:@"%@\n", r[@"line"]];
    return out;
}

// Earlier runs (oldest first, each cut to 8 KB: the stage tables come
// first), then this one.
+ (NSString *)report {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *folder = [self runsFolder];
    NSMutableArray *earlier = [NSMutableArray array];
    for (NSString *name in [[fm contentsOfDirectoryAtPath:folder error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([name isEqualToString:runName] || ![name hasSuffix:@".txt"]) continue;
        NSString *text = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:NULL];
        if (text.length) [earlier addObject:text.length > 8000 ? [[text substringToIndex:8000] stringByAppendingString:@"\n(cut)\n"] : text];
    }
    NSUInteger used = 0;
    for (NSString *t in earlier) used += t.length;
    while (earlier.count && used > 28000) { used -= [earlier[0] length]; [earlier removeObjectAtIndex:0]; }
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < earlier.count; i++) [out appendFormat:@"===== earlier run %lu of %lu =====\n%@\n", (unsigned long)i + 1, (unsigned long)earlier.count, earlier[i]];
    if (earlier.count) [out appendString:@"===== this run =====\n"];
    [out appendString:[self runReport:used < 30000 ? 40000 - used : 10000]];
    return out;
}

+ (NSString *)runReport:(NSUInteger)limit {
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSMutableString *out = [NSMutableString stringWithFormat:@"Retrogram %@ performance log\n%@, iOS %@, watched %.0f s\n",
        version, machine(), [UIDevice currentDevice].systemVersion, [NSDate timeIntervalSinceReferenceDate] - watchingSince];
    [out appendFormat:@"main run loop: %lu passes, %.0f ms busy; slow: %lu 50-99 ms, %lu 100-249, %lu 250-499, %lu 500+\n\n",
        passes, busyMs, slow[0], slow[1], slow[2], slow[3]];
    [out appendFormat:@"main thread stages:\n%@\nbackground stages:\n%@\nslow passes (newest last):\n", [self stagesOf:0], [self stagesOf:1]];
    // (The server takes 60 KB: the oldest slow passes go first.)
    NSUInteger room = out.length < limit ? limit - out.length : 0, from = stalls.count, used = 0;
    while (from > 0 && used + [stalls[from - 1] length] + 1 <= room) used += [stalls[--from] length] + 1;
    if (from) [out appendFormat:@"(%lu older ones left out)\n", (unsigned long)from];
    for (NSUInteger i = from; i < stalls.count; i++) [out appendFormat:@"%@\n", stalls[i]];
    return out;
}

@end
