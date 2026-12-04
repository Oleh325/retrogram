#import <Foundation/Foundation.h>

// Crash reports (app 0.1.1): an uncaught exception or a fatal signal writes
// where the app stopped (the call stack: code addresses, no content) to
// Library/Caches/crash.txt. On the next launch the app offers to send it
// to the server (POST /api/v1/crash), which prints it in its log.
@interface RGCrash : NSObject
+ (void)install;              // first thing at launch
+ (NSString *)lastReport;     // from the previous run, or nil
+ (void)forgetReport;
@end
