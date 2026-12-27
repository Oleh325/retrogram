#import <Foundation/Foundation.h>
#include <stdint.h>

// 1.22.2: a performance log (Settings > Experimental). While on, every pass
// of the main run loop that takes longer than kSlow ms is noted with the
// stages that ran in it (RGPERF markers), and each stage keeps its count,
// total and longest time (main thread and background apart). Nothing about
// chats or messages goes in: only stage names and times. Off, a marker
// costs one test.

typedef struct { const char *name; uint64_t start; } RGPerfScope;

RGPerfScope RGPerfScopeBegin(const char *name);
void RGPerfScopeEnd(RGPerfScope *scope);

// Times the rest of the enclosing block as `name` (a string literal).
#define RGPERF_JOIN2(a, b) a##b
#define RGPERF_JOIN(a, b) RGPERF_JOIN2(a, b)
#define RGPERF(name) RGPerfScope RGPERF_JOIN(_rgPerf, __LINE__) __attribute__((cleanup(RGPerfScopeEnd), unused)) = RGPerfScopeBegin(name)

@interface RGPerf : NSObject
+ (BOOL)on;
+ (void)setOn:(BOOL)on;
// At launch: starts watching when on.
+ (void)start;
+ (NSString *)report;
+ (void)clear;
// clear, and the earlier runs kept on disk too.
+ (void)forget;
@end
