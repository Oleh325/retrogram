#import <UIKit/UIKit.h>

// Settings kept on the phone (app 0.6.2): the dark theme and auto-download,
// like the website's per-device cookies.
@interface RGTheme : NSObject
+ (BOOL)dark;
+ (void)setDark:(BOOL)on;           // the caller rebuilds the screens (RGAppDelegate restyle)
+ (BOOL)autoDownload;               // photos load by themselves as they come into view
+ (void)setAutoDownload:(BOOL)on;
// A message that is one animated emoji shows as a normal emoji, not big
// and animated (1.5.0; off by default: big, like Telegram).
+ (BOOL)smallEmoji;
+ (void)setSmallEmoji:(BOOL)on;
// (1.18.3) Bubbles with iOS 6's gloss (Settings > Appearance; off by default).
+ (BOOL)glossyBubbles;
+ (void)setGlossyBubbles:(BOOL)on;
// (1.8.1) GIFs and video messages loop silently in chats by themselves
// (on by default); off, they show their picture and play when tapped.
// 1.14.0: the chat list puts unread chats first (after the pinned ones).
+ (BOOL)unreadFirst;
+ (void)setUnreadFirst:(BOOL)on;
+ (BOOL)autoplayGifs;
+ (void)setAutoplayGifs:(BOOL)on;
+ (BOOL)autoplayNotes;
// 1.20.2: custom emoji in message text play (a few on screen at a time);
// off by default.
+ (BOOL)animatedEmoji;
+ (void)setAnimatedEmoji:(BOOL)on;
+ (void)setAutoplayNotes:(BOOL)on;
// Winter holidays (1.6.3): snow in the chat list's bar and a snowman
// before "Chats", in December and January, unless turned off.
+ (BOOL)snowOn;           // the setting (on by default)
+ (void)setSnowOn:(BOOL)on;
+ (BOOL)snowNow;          // the setting, and it's the season
+ (BOOL)snowSeason;
// 1.19.1: the app's color (Settings > Appearance > App Color): 0 is
// Telegram's blue, others turn the app's blues (bars, buttons, badges,
// links) to another hue (RGTinted). The caller restyles.
+ (NSInteger)appColor;
+ (void)setAppColor:(NSInteger)index;
+ (NSArray *)appColors;   // [[name, 0xRRGGBB sample]] for the picker
// Swiping in the chat list (1.7.1): @"folders" (the default: left / right
// go to the next / previous folder), or swiping a chat to the left does
// @"pin", @"read", @"archive", @"mute" or @"delete".
// 1.10.5: a double tap on a message reacts with this emoji ("" = off;
// ❤ by default, like Telegram's).
+ (NSString *)quickReaction;
+ (void)setQuickReaction:(NSString *)emoji;
+ (NSArray *)quickReactionChoices;   // [{ emoji, pic }] for its picker (1.22.1: all of Telegram's, kept)
+ (void)updateDefaultReactions;      // 1.22.1: asks the server for them (at most every 10 min)
+ (NSString *)swipeAction;
+ (void)setSwipeAction:(NSString *)action;
+ (NSArray *)swipeActions;            // [[key, title]] for Settings       // December or January (the setting shows only then)
@end

// The color for the current theme (0xRRGGBB each). The same object comes
// back for the same color, so "set only when it changes" checks work, and
// it's safe off the main thread (rows are measured in the background).
UIColor *RGColor(unsigned light, unsigned dark);
// Index for static caches of drawn pictures: one per theme and app color
// (arrays of RGThemeSlots).
#define RGThemeSlots 32
#define RGThemeIndex (([RGTheme dark] ? 1 : 0) + 2 * (int)[RGTheme appColor])
// A color of the app's blue family turned to the app color (1.19.1);
// anything else (grays, Telegram's sender colors) as it is.
unsigned RGTinted(unsigned rgb);

// Grouped tables (Settings, Edit profile, new group / channel): iOS 6's
// own look in the light theme, the website's dark groups in the dark one.
void RGStyleGroupedTable(UITableView *table);
void RGStyleGroupedCell(UITableViewCell *cell);     // from tableView:willDisplayCell:
void RGStyleGroupedTitle(UIView *headerOrFooter);   // from willDisplayHeaderView: / FooterView:
// A text field in a grouped cell: the theme's text color and keyboard.
void RGStyleField(UITextField *field);
// The dark theme's text box: #12171d, a #3a444f edge, round ends (iOS 6
// draws a rounded field white whatever its color). Stretchable.
UIImage *RGDarkFieldImage(CGFloat height);
// The chat list's search bar look (1.6.1: shared with Forward to... and
// Search messages): its tint and magnifier; in the dark theme the drawn
// bar and field, light text and the dark keyboard.
void RGStyleSearchBar(UISearchBar *bar);
// (1.18.3) The dark theme's ✕ in a text field (iOS 6's is a pale circle
// that vanished on the dark field): call it after setting clearButtonMode.
void RGDarkClear(UITextField *field);
// A plain circle while there's no picture or name yet (no "?").
UIImage *RGBlankCircle(CGFloat side, UIColor *color);
// Section titles drawn by the app (0.6.2), for grouped tables: iOS 6's
// look in light (#4c566c, a white shadow), the website's in dark (no
// shadow). iOS's own title views ignored restyling in places, and
// resizing their label made it wrap over the next row. nil text: no view.
UIView *RGGroupTitleView(NSString *text, BOOL header, UILabel **label);
CGFloat RGGroupTitleHeight(NSString *text, BOOL header);
