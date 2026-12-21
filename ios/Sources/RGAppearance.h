#import <UIKit/UIKit.h>

// Chat appearance (1.19.0): the chat's background, the bubbles' colors,
// their corners and the text size. Colors and the background are kept per
// theme (light / dark), sizes for both, all in NSUserDefaults (RGLook).
// A chat's own theme / background (its `look` from the server) goes over
// them while that chat shows, unless turned off (chatThemes).
//
// Everything reads one immutable snapshot, so rows measured in the
// background see a whole look; `ident` names it (caches of drawn pictures
// and measured rows compare it).

extern NSString * const RGLookChanged;   // posted on the main thread

typedef enum {
    RGRoleFill,     // the bubble
    RGRoleText,     // its text
    RGRoleAccent,   // links, names in quotes, quote bars, chosen pills
    RGRoleMeta,     // the time, second lines
    RGRoleQuote,    // a quote's text
    RGRolePale,     // what's not played yet (waveforms)
    RGRolePill,     // a reaction pill not ours
    RGRoleEdge,     // lines inside the bubble (polls)
    RGRoleBorder    // the bubble's bottom edge
} RGRole;

@interface RGAppearance : NSObject
+ (NSString *)ident;               // the look now (for caches)
// Ours (out) or theirs: a color of ours (0xRRGGBB) or nil = the theme's.
+ (NSNumber *)bubbleColor:(BOOL)out;
+ (void)setBubbleColor:(NSNumber *)rgb out:(BOOL)out;
// { kind: color (colors: [c]) | gradient (colors: [top, bottom]) |
//   telegram (key, colors: a guess while it loads) | photo (file) } or nil
// (the theme's plain color).
+ (NSDictionary *)background;
+ (void)setBackground:(NSDictionary *)background;
+ (CGFloat)radius;                 // the bubbles' big corners, 6-18 (16)
+ (void)setRadius:(CGFloat)radius;
+ (CGFloat)nearRadius;             // the corners beside a group's other bubbles
+ (CGFloat)textSize;               // messages' text, 13-22 (16)
+ (void)setTextSize:(CGFloat)size;
+ (BOOL)chatThemes;                // chats' own themes and backgrounds (on)
+ (void)setChatThemes:(BOOL)on;
+ (BOOL)isDefault;                 // nothing changed (Reset is useless)
+ (void)reset;                     // this theme's colors and background, and the sizes
// The shown chat's own look ({ light, dark }, as the server's chatLook) or nil.
+ (void)useChatLook:(NSDictionary *)look;
// The background now, and whether it's one color (no picture behind the
// rows: cells can be opaque, playing videos' corners can be covers).
+ (NSDictionary *)currentBackground;
+ (BOOL)flatBackground;
// Presets for the pickers.
+ (NSArray *)bubblePresets:(BOOL)out;      // NSNumbers, this theme's
+ (NSArray *)colorPresets;                 // backgrounds: one color
+ (NSArray *)gradientPresets;              // backgrounds: [top, bottom]
// Telegram's backgrounds and photos are kept for good (Application
// Support/RGBackgrounds, shared by the accounts, never cleared).
+ (NSString *)folder;
+ (NSString *)backgroundPath:(NSString *)key thumb:(BOOL)thumb;   // nil until it's on the phone
+ (void)fetchBackground:(NSString *)key thumb:(BOOL)thumb done:(void (^)(NSString *path))done;
+ (UIImage *)pictureAt:(NSString *)path;   // kept in memory (one big at a time)
@end

// A bubble's color for a role: the given defaults (0xRRGGBB, light and
// dark theme, ours and theirs) unless a color of the user's or the chat's
// is set for that side, then made from it. Safe off the main thread.
UIColor *RGSide(BOOL out, RGRole role, unsigned outLight, unsigned outDark, unsigned inLight, unsigned inDark);
// The chat's background color: its own, or a picture's average.
UIColor *RGChatBackground(void);

// The chat's background, fixed behind the rows (it follows RGLookChanged).
@interface RGBackdrop : UIView
- (void)update;
// For the pickers' previews: this background instead of the current one.
@property (nonatomic, strong) NSDictionary *showing;
@end
