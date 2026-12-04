#import "RGCrash.h"
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>
#include <string.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>

static int crashFd = -1;
static NSString *previous = nil;

static NSString *reportPath(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
    return [caches stringByAppendingPathComponent:@"crash.txt"];
}

static void writeString(const char *s) {
    if (crashFd >= 0 && s) write(crashFd, s, strlen(s));
}

// (Only async-signal-safe calls in here.)
static void onSignal(int sig) {
    char line[64];
    const char *names[] = { "", "SIGHUP", "SIGINT", "SIGQUIT", "SIGILL", "SIGTRAP", "SIGABRT", "SIGEMT", "SIGFPE", "SIGKILL", "SIGBUS", "SIGSEGV" };
    writeString("\nSignal: ");
    writeString(sig > 0 && sig < 12 ? names[sig] : "?");
    writeString("\n");
    void *frames[64];
    int n = backtrace(frames, 64);
    backtrace_symbols_fd(frames, n, crashFd);
    snprintf(line, sizeof line, "(signal %d)\n", sig);
    writeString(line);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void onException(NSException *e) {
    NSString *text = [NSString stringWithFormat:@"\nException: %@: %@\n%@\n", e.name, e.reason,
        [[e callStackSymbols] componentsJoinedByString:@"\n"]];
    writeString([text UTF8String]);
}

@implementation RGCrash

+ (void)install {
    NSString *path = reportPath();
    NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    // A report has more than the header written at launch.
    if ([old rangeOfString:@"Signal:"].location != NSNotFound || [old rangeOfString:@"Exception:"].location != NSNotFound ||
        [old rangeOfString:@"deallocated instance"].location != NSNotFound) previous = old;
    crashFd = open([path fileSystemRepresentation], O_WRONLY | O_CREAT | O_TRUNC, 0600);
    // The header: app version and where the app's code was loaded (to turn
    // addresses into lines of code).
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    const struct mach_header *header = _dyld_get_image_header(0);
    NSString *head = [NSString stringWithFormat:@"Retrogram %@ (iOS %@)\nLoaded at %p, slide 0x%lx\n",
        info[@"CFBundleShortVersionString"], [[NSProcessInfo processInfo] operatingSystemVersionString],
        header, (unsigned long)_dyld_get_image_vmaddr_slide(0)];
    writeString([head UTF8String]);
    NSSetUncaughtExceptionHandler(onException);
#ifdef RG_ZOMBIES
    // Test builds: freed objects become "zombies" that report the class of
    // a later message (an over-release) instead of crashing somewhere
    // random; their log line goes into the report (stderr -> the file).
    BOOL *zombies = (BOOL *)dlsym(RTLD_DEFAULT, "NSZombieEnabled");
    if (zombies) *zombies = YES;
    void (*cfZombies)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "_CFEnableZombies");
    if (cfZombies) cfZombies();
    dup2(crashFd, STDERR_FILENO);
    writeString(zombies ? "Zombies on\n" : "Zombies unavailable\n");
#endif
    int sigs[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP };
    for (unsigned i = 0; i < sizeof sigs / sizeof sigs[0]; i++) signal(sigs[i], onSignal);
}

+ (NSString *)lastReport {
    return previous;
}

+ (void)forgetReport {
    previous = nil;
}

@end
