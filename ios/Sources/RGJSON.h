// Values from the API's JSON, checked for their type (1.18.2: the same
// `[v isKindOfClass:...] ? v : ...` was written out some 250 times, and
// str() copied into six files). A wrong type gives the fallback: the
// server may leave a key out or send null (NSNull).

#import <Foundation/Foundation.h>

static inline NSString *RGStr(id v) { return [v isKindOfClass:[NSString class]] ? v : @""; }
static inline NSString *RGStrOrNil(id v) { return [v isKindOfClass:[NSString class]] ? v : nil; }
static inline NSArray *RGArr(id v) { return [v isKindOfClass:[NSArray class]] ? v : @[]; }
static inline NSArray *RGArrOrNil(id v) { return [v isKindOfClass:[NSArray class]] ? v : nil; }
static inline NSDictionary *RGDict(id v) { return [v isKindOfClass:[NSDictionary class]] ? v : nil; }
