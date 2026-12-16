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
// 1.16.1, the media list's Save: also voice / video messages, music and
// files ({ file }: voice, music, files copied into the save folder; video
// messages go to Photos). Empty when one has nothing to save.
+ (NSArray *)itemsWithFilesOf:(NSDictionary *)message;
// Where files are saved (Settings > Media > Save Files To): as typed
// (relative to the app's folder, or absolute), the full path, and a
// change (NO when it can't be made there).
+ (NSString *)saveFolderSetting;
+ (NSString *)saveFolderPath;
+ (BOOL)setSaveFolder:(NSString *)typed;
@end
