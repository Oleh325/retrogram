#import <Foundation/Foundation.h>

// The Retrogram server's JSON API (/api/v1). The session is the rg_sid
// cookie, kept by iOS's shared cookie storage (it lasts a year), and POSTs
// carry the CSRF token from the last state answer.

extern NSString * const RGMessageGone;    // 1.22.3: an answer said a message is gone (userInfo: path)
extern NSString * const RGServerKey;     // NSUserDefaults: the server's base URL
extern NSString * const RGDefaultServer;

typedef void (^RGAPIDone)(NSInteger status, id json, NSString *error);

@interface RGAPI : NSObject

+ (RGAPI *)shared;
@property (nonatomic, copy) NSString *csrf;

// (1.10.0) Another account went live: the token goes, and answers to
// requests made before it are dropped (their `done` is never called).
- (void)accountSwitched;

- (NSString *)server;
- (void)setServer:(NSString *)server;

- (void)get:(NSString *)path done:(RGAPIDone)done;
- (void)post:(NSString *)path fields:(NSDictionary *)fields done:(RGAPIDone)done;
// A file as multipart/form-data (0.6.2), the CSRF token as the first field
// (the server checks it before taking the file).
- (void)upload:(NSString *)path name:(NSString *)name data:(NSData *)data type:(NSString *)type done:(RGAPIDone)done;
// 1.11.0: with form fields before the file (after _csrf) and the file's
// own name (nil: photo.jpg).
- (void)upload:(NSString *)path name:(NSString *)name data:(NSData *)data type:(NSString *)type
      filename:(NSString *)filename fields:(NSDictionary *)fields progress:(void (^)(float sent))progress done:(RGAPIDone)done;
// The same with the share sent so far (0-1, on the main thread; 1.3.1).
- (void)upload:(NSString *)path name:(NSString *)name data:(NSData *)data type:(NSString *)type
      progress:(void (^)(float sent))progress done:(RGAPIDone)done;

@end
