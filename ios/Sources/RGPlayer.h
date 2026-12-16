#import <UIKit/UIKit.h>

// The music player (1.16.0): opened from the Now playing strip while a
// song plays. The cover (or a drawn note), the song and the artist, a
// slider, previous / play / next, and the playlist (the chat's music)
// below; a tap on a song plays it. Show in Chat opens the message.
@interface RGPlayerViewController : UIViewController
// Shows it over this navigation controller's screen.
+ (void)showFrom:(UINavigationController *)nav;
@end
