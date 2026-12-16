#import <UIKit/UIKit.h>

// Locations (1.15.0).
//
// RGLocationViewController: a map (iOS 6's Maps, MapKit) showing where
// the phone is; "Send My Current Location", or, once the map is moved, a
// pin in its middle and "Send Selected Location"; "Share My Live
// Location for..." (15 minutes / 1 hour / 8 hours), or "Stop Sharing Live
// Location" when it's already shared in this chat.
@interface RGLocationViewController : UIViewController
- (id)initSharing:(BOOL)sharing;
// live: 0, or the seconds to share it for.
@property (nonatomic, copy) void (^onSend)(double lat, double lon, double accuracy, NSInteger live);
@property (nonatomic, copy) void (^onStop)(void);
@end

// Our live locations (kept in NSUserDefaults, per account): while any
// runs the phone's position goes to each (POST /location/live, at most
// every 30 s each, also in the background: UIBackgroundModes location),
// until it ends, Telegram says it can't move any more, or it's stopped.
@interface RGLiveLocation : NSObject
+ (RGLiveLocation *)shared;
- (void)resume;   // at launch and after an account switch
- (void)start:(long long)chatId message:(long long)messageId until:(NSTimeInterval)until;
- (void)stop:(long long)chatId message:(long long)messageId;   // also one not started on this phone
- (void)stopChat:(long long)chatId;
- (BOOL)isSharingIn:(long long)chatId;
@end

// A place on a map (a tapped location, 1.15.0): its pin with the title /
// address, Open in Maps, and Stop Sharing Location for our running live
// one (onStop).
@interface RGMapViewController : UIViewController
- (id)initWithPlace:(NSDictionary *)place;   // the API's map: lat, lon, title, address, live, mine
@property (nonatomic, copy) void (^onStop)(void);
@end

// Opens a place in the Maps app.
void RGOpenInMaps(double lat, double lon, NSString *title);
