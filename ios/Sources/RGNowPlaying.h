#import <UIKit/UIKit.h>

// The Now playing strip (1.8.0): while a voice message, a video message
// with sound or music plays (or is paused), a strip under the navigation
// bar on every screen: play / pause, who sent it and what it is, ✕ to
// stop. A tap on it opens the chat at the message.
//
// It lies over the top screen, in the navigation controller's view. A
// screen with a table gets room through its top inset; a host (the chat)
// says where the strip goes (under its pinned bar) and makes room itself.
@protocol RGNowPlayingHost <NSObject>
- (CGFloat)nowPlayingOffset;     // below the bar: where the strip goes
- (void)nowPlayingResized;       // the strip came or went: lay out again
@end

@interface RGNowPlaying : UIView
// Follows this navigation controller (its delegate). Called for each new
// root navigation controller.
+ (void)attach:(UINavigationController *)nav;
// The strip's height while it shows, else 0.
+ (CGFloat)height;
// A host's offset changed (its pinned bar came or went).
+ (void)hostMoved;
// A video message playing with sound shows in a chat's tile (or no longer):
// while none shows it, it plays in a small floating circle under the strip.
+ (void)tile:(UIView *)tile showsVideo:(BOOL)shows;
// The floating circle shows (it keeps the video layer meanwhile: tiles
// taking it back on every refresh made both flicker black).
+ (BOOL)circleShown;
// The chat at the playing message (1.16.0: also the player's Show in Chat).
+ (void)showCurrentMessage:(UINavigationController *)nav;
+ (void)showMessageOf:(NSDictionary *)media in:(UINavigationController *)nav;
@end
