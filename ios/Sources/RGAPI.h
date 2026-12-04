#import <Foundation/Foundation.h>

// The Retrogram server's JSON API (/api/v1). The session is the rg_sid
// cookie, kept by iOS's shared cookie storage (it lasts a year), and POSTs
// carry the CSRF token from the last state answer.

extern NSString * const RGServerKey;     // NSUserDefaults: the server's base URL
extern NSString * const RGDefaultServer;

typedef void (^RGAPIDone)(NSInteger status, id json, NSString *error);

@interface RGAPI : NSObject

+ (RGAPI *)shared;
@property (nonatomic, copy) NSString *csrf;

- (NSString *)server;
- (void)setServer:(NSString *)server;

- (void)get:(NSString *)path done:(RGAPIDone)done;
- (void)post:(NSString *)path fields:(NSDictionary *)fields done:(RGAPIDone)done;

@end
