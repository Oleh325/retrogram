#import <UIKit/UIKit.h>

// Saving photos and videos to the Camera Roll (0.8.1, shared since 1.10.6:
// the message menu, a chat's Select and the info's media list). Items are
// { full } (a photo's largest picture) or { media } (a video, loaded onto
// the phone first) or { image } (a picture already shown); saved one at a
// time, with one alert at the end.
@interface RGSaver : NSObject
+ (NSArray *)itemsOf:(NSDictionary *)message;   // a message's (an album's all)
+ (NSString *)titleFor:(NSArray *)items;        // Save Photo / Save 3 Videos / Save 5 Media
+ (void)save:(NSArray *)items;
@end
