#import <UIKit/UIKit.h>
#import "RGTextView.h"

// A row of the chat: a message bubble, a date line or a service message.
// Rows are NSMutableDictionaries made by the chat screen:
//   kind: @"msg" / @"day" / @"service" / @"divider" (0.7.5: a full-width
//   line, "Unread messages" or "Comments"); msg: the API message;
//   first / last: first or last bubble of a group (name on the first, a
//   bigger gap after the last); name: show the sender's name.
// +prepare:width: measures a row once and keeps the frames in it.
@class RGMessageCell;

@protocol RGMessageCellDelegate <NSObject>
// A tap on a loaded photo (open the viewer); image: what the bubble shows.
- (void)messageCell:(RGMessageCell *)cell openPhoto:(NSDictionary *)photo image:(UIImage *)image;
// A tap on a reply's quote: show the original (0.4.1).
- (void)messageCell:(RGMessageCell *)cell jumpTo:(long long)messageId;
// A link or mention in the text (0.5.5): kind and value as RGTextView's.
- (void)messageCell:(RGMessageCell *)cell openLink:(NSString *)kind value:(NSString *)value;
// "N comments" under a channel post (0.7.5): open its comments.
- (void)messageCell:(RGMessageCell *)cell openComments:(long long)postId;
// 0.8.1: a video, GIF, video message or file that's on the phone now (a
// tap): play or open it. (Voice and music play in the bubble.)
- (void)messageCell:(RGMessageCell *)cell play:(NSDictionary *)media file:(NSString *)file;
// 0.9.8: a tap on a reaction pill (on: put ours, else take it back), and
// on a sender's name or picture in a group (their info).
- (void)messageCell:(RGMessageCell *)cell react:(NSString *)emoji message:(long long)messageId on:(BOOL)on;
@optional
// 1.13.0: a quote of another chat's message: that chat, at the message
// (reply's chat / msg / quoteText / quotePos).
- (void)messageCell:(RGMessageCell *)cell openReply:(NSDictionary *)reply;
// 1.11.0: a reaction pill held: who reacted.
- (void)messageCellReactors:(RGMessageCell *)cell;
@required
- (void)messageCell:(RGMessageCell *)cell openSender:(NSDictionary *)message;
@optional
// 1.10.5: a button under a bot's message: { row, col, text, kind }.
- (void)messageCell:(RGMessageCell *)cell button:(NSDictionary *)button;
// 1.10.5: →A on a voice / video message (shows or hides its text).
- (void)messageCell:(RGMessageCell *)cell transcribe:(NSDictionary *)message;
// 1.1.17: a tap on a sticker (its pack; set: its id).
- (void)messageCell:(RGMessageCell *)cell openPack:(NSString *)set;
// 1.9.0: a poll's "vote" (options: indexes), "results" or "add".
- (void)messageCell:(RGMessageCell *)cell poll:(NSString *)action options:(NSArray *)options;
@end

// Photos (app 0.3.0): msg.photo = { w, h, mini, src, full, cached }. Shown
// within 230 x 300 at their aspect ratio, Telegram's minithumbnail until
// loaded; tap to load (the download button), tap again for the viewer.
// Photos loaded once (or downloaded on the server) show right away.
@interface RGMessageCell : UITableViewCell <RGTextViewDelegate>
@property (nonatomic, weak) id<RGMessageCellDelegate> rgDelegate;
@property (nonatomic, strong, readonly) NSDictionary *rgMessage;   // the row's message
+ (CGFloat)prepare:(NSMutableDictionary *)row width:(CGFloat)width;
// 1.10.4: the service row's link ({ o, l, id, chat? }) under a point (the
// cell's coordinates), or nil; a tap beside the names but on the pill of
// a line naming one person gives that one.
+ (NSDictionary *)serviceLinkIn:(NSDictionary *)row at:(CGPoint)point;
- (void)showRow:(NSDictionary *)row;
// Lights the row up and fades (it was jumped to).
- (void)flash;
- (BOOL)flashTile:(long long)messageId;   // 1.15.0: one photo of an album
// 1.13.0: and the quoted piece of its text, if it's there.
// Returns where the piece is (the cell's coordinates), or CGRectNull.
- (CGRect)flashQuote:(NSString *)quote at:(NSInteger)position;
// The reply quote's own piece (what a tap on it would light up), or nil.
- (NSDictionary *)replyQuote;
// Select mode (1.6.0): a check circle at the left (ticked when all the
// row's ids are in `selected`), bubbles on the left moved over for it, a
// circle on each photo of an album; taps go to the list, not the bubble.
- (void)showSelecting:(BOOL)on selected:(NSSet *)selected animated:(BOOL)animated;
// The album photo at a point of the cell (its message id), or 0.
- (long long)tileMessageAt:(CGPoint)point;
// The message ids a row stands for (an album: all), none for other rows.
+ (NSArray *)selectableIds:(NSDictionary *)row;
// The row's place: its bubble, for the swipe and the menu.
@property (nonatomic, readonly) UIView *rgBubbleView;
// 1.11.0: a hold over a reaction pill (cell coordinates): who reacted.
- (BOOL)holdPillAt:(CGPoint)point;
// Select's circle (1.16.1: also the info's photo grid): ticked or empty.
+ (UIImage *)checkImage:(BOOL)on small:(BOOL)small;
@end
