#import <UIKit/UIKit.h>

// Panels over the screen (app 0.9.8): a dimmed backdrop with a panel
// sliding up from the bottom.
//
// RGTimePicker: "Choose a Time..." for a scheduled message (iOS's date and
// time wheels, a minute to a year ahead), with Cancel and Schedule.
@interface RGTimePicker : UIView
+ (void)showIn:(UIView *)view picked:(void (^)(NSDate *date))picked;
@end

// The message menu (0.9.8), in iOS 6's action sheet look (glossy buttons on
// a dark, half see-through panel): a row of the most used reactions on top
// (Telegram lists them first; a tap reacts, ours are marked, > opens a grid
// of all), then the actions, then Cancel. Replaces UIActionSheet there:
// with many buttons iOS 6 turns it into a scrolling list whose taps hit
// the wrong button.
// The grid of reactions (the menu's ">"; 1.10.5: also Settings' Quick
// Reaction): reactions are { emoji, pic }, chosen marks emoji.
@interface RGReactionGrid : UIView
+ (void)showIn:(UIView *)view reactions:(NSArray *)reactions chosen:(NSSet *)chosen reacted:(void (^)(NSDictionary *reaction))reacted;
+ (void)updateReactions:(NSArray *)reactions;
@end

@interface RGMessageMenu : UIView
+ (void)showIn:(UIView *)view reactions:(NSArray *)reactions chosen:(NSSet *)chosen actions:(NSArray *)actions
    destructive:(NSString *)destructive picked:(void (^)(NSString *action))picked reacted:(void (^)(NSDictionary *reaction))reacted;
// 1.22.1: the chat's reactions, come while the menu or its grid is open.
+ (void)updateReactions:(NSArray *)reactions;
@end
