// What RGChatViewController's files share (1.18.2: the chat screen in
// RGChatViewController.m and its categories, RGChatViewController+*.m):
// its properties, constants and each category's methods.

#import "RGLang.h"
#import "RGChatViewController.h"
#import "RGAccounts.h"
#import "RGNowPlaying.h"
#import "RGTheme.h"
#import "RGAppearance.h"
#import "RGCache.h"
#import "RGLoader.h"
#import <QuartzCore/QuartzCore.h>
#import "RGMessageCell.h"
#import "RGEmojiLabel.h"
#import "RGPhotoEditor.h"
#import "RGQuotePicker.h"
#import "RGRecorder.h"
#import "RGViewers.h"
#import "RGSaver.h"
#import "RGOutbox.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGPhotoViewer.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGForwardViewController.h"
#import "RGTopicsViewController.h"
#import "RGMedia.h"
#import "RGGifViewer.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import "RGInfoViewController.h"
#import "RGPickers.h"
#import "RGScheduledViewController.h"
#import "RGAssetPicker.h"
#import "RGStickers.h"
#import "RGPhotoTile.h"
#import "RGCompose.h"
#import "RGPoll.h"
#import "RGLocation.h"
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>

// Views that take drags themselves (0.8.2: a waveform, a playing circle's ring).
@interface UIView (RGTakesDrags)
- (BOOL)rgTakesDrags;
@end

// Action sheets of the photo viewer's hold menu (0.8.1); others have tag 0.
enum { kViewerSheet = 81, kViewerDeleteSheet = 82, kScheduleSheet = 83, kAttachSheet = 84, kQueuedSheet = 85, kSelectDeleteSheet = 86, kStopPollSheet = 87,
    kAttachMoreSheet = 88, kAttachItemSheet = 89, kStripSheet = 90 };

extern UIColor *RGChatBackground(void);

static const NSTimeInterval kPoll = 2;      // seconds between refreshes
static const CGFloat kBarHeight = 44;
static const CGFloat kStripHeight = 40;      // reply / edit / forward strip over the box (0.4.1)
static const CGFloat kPinnedHeight = 40;     // the pinned banner under the header (0.4.1)
static const CGFloat kSwipeMax = 80, kSwipeReply = 55;   // swipe left to reply, like the website
static const NSTimeInterval kGroupGap = 900; // like Telegram: same group within 15 min
static const CGFloat kAttachHeight = 66;     // picked photos and videos over the box (0.9.8)
static const CGFloat kSchedHeight = 26;      // "N scheduled messages" (0.9.8)
static const NSUInteger kMaxAttachments = 10;

extern BOOL rgPremium;   // the account has Premium (from the chat answers, 1.4.4)

@interface RGChatViewController () <RGNowPlayingHost, UIAlertViewDelegate, UIDocumentInteractionControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
+ (NSArray *)stack:(UINavigationController *)n upTo:(UIViewController *)me keep:(BOOL)keep then:(UIViewController *)next;   // 1.22.1
- (void)showMessages:(NSArray *)messages anchored:(BOOL)anchored quiet:(BOOL)quiet then:(void (^)(BOOL shown))then;   // 1.22.2
@property (nonatomic) BOOL rgOutboxShowWaiting;   // 1.22.2: outbox changes, at most every 0.5 s
@property (nonatomic) NSTimeInterval rgOutboxShownAt;
// 1.22.3: the chat's bot commands ({ command, description, bot }), a bot's
// web app menu button ({ text }), the Menu button left of the paperclip and
// how far it moves the paperclip and the box
@property (nonatomic, strong) NSArray *rgCommands;
@property (nonatomic, strong) NSDictionary *rgBotMenu;
@property (nonatomic, strong) UIButton *rgMenuButton;
@property (nonatomic) CGFloat rgMenuShift;
@property (nonatomic) BOOL rgCommandsAsked;
@property (nonatomic) NSTimeInterval rgShownCheckedAt;   // 1.22.3: checkShown:
@property (nonatomic) NSInteger rgEmptyTries;   // 1.22.4: empty first answers asked again
// 0.9.8: the reply trail (messages jumped from: ↓ goes back along it)
@property (nonatomic, strong) NSMutableArray *rgTrail;
// 0.9.8: photos and videos to send: { thumb, kind, state (uploading /
// processing / ready / error), token, progress, duration }
@property (nonatomic, strong) NSMutableArray *rgAttachments;
@property (nonatomic, strong) UIScrollView *rgAttach;
@property (nonatomic, strong) UIButton *rgAttachButton;
@property (nonatomic, strong) UIButton *rgSmiley;              // opens the stickers (1.1.17)
@property (nonatomic, strong) RGStickerPanel *rgStickers;
@property (nonatomic, assign) BOOL rgStickersOpen;
// Photos and videos just sent from here (1.1.18), until their messages
// are found: [{ before (ids), locals: [{ kind, file, preview }], until }].
@property (nonatomic, strong) NSMutableArray *rgSentLocal;
@property (nonatomic, copy) NSString *rgQueuedUid;   // the queued message whose sheet is open (1.3.0)
// 0.9.8: scheduled messages
@property (nonatomic, strong) UIButton *rgSchedLink;
@property (nonatomic, assign) NSInteger rgScheduledCount;
@property (nonatomic, assign) BOOL rgHeldSend;
@property (nonatomic, strong) NSArray *rgScheduleTimes;
// 0.9.8: the chat's draft: put in the box once; what was saved last
@property (nonatomic, assign) BOOL rgDraftDone;
@property (nonatomic, copy) NSString *rgDraftSaved;
@property (nonatomic, assign) long long rgChatId;
// 0.8.1: a file being previewed; the photo viewer and what its hold menu is about
@property (nonatomic, strong) UIDocumentInteractionController *rgDoc;
@property (nonatomic, weak) RGPhotoViewer *rgViewer;
@property (nonatomic, strong) NSDictionary *rgViewerItem, *rgViewerProps;
@property (nonatomic, strong) UIImage *rgViewerImage;
// Save N: what's still to save to the Camera Roll, and how it went
// 0.7.5: a topic or comments (the API's query), the post atop comments
@property (nonatomic, copy) NSString *rgThread;
@property (nonatomic, strong) NSArray *rgRoot;
@property (nonatomic, strong) NSSet *rgRootIds;
// the "Unread messages" line: after this message (decided by the first answer)
@property (nonatomic, assign) long long rgUnreadAfter;
@property (nonatomic, assign) long long rgReadTop;
@property (nonatomic, strong) NSMutableSet *rgTranscripts;
@property (nonatomic, strong) NSDictionary *rgBotKeys;   // 1.10.5: { msg, rows, placeholder }
@property (nonatomic, strong) UIScrollView *rgKeys;     // its buttons over the box
@property (nonatomic, strong) NSArray *rgKeyButtons;     // what each button is
@property (nonatomic, strong) id rgKeysUsed;             // a one-time keyboard pressed (its msg)
@property (nonatomic, assign) NSTimeInterval rgDoubleTapAt;   // 1.10.5
@property (nonatomic, weak) UITapGestureRecognizer *rgDoubleTap;   // 1.21.2
@property (nonatomic, strong) NSDictionary *rgMenuWaiting;     // a tap's menu, waiting for a second tap   // 1.10.5: ids whose text shows
@property (nonatomic, assign) long long rgCommentsPost;   // 1.14.1: whose comments were opened
@property (nonatomic, strong) NSMutableDictionary *rgPendingReactions;   // 1.4.4   // the newest read here (1.4.4)
@property (nonatomic, assign) BOOL rgPlaced;
@property (nonatomic, assign) BOOL rgAroundUnread;   // loading the page around the unread line (1.1.18)
// a page around a message that doesn't reach the newest (0.7.5): not
// live; newer batches load while scrolling down, then it goes live
@property (nonatomic, assign) BOOL rgAround, rgLoadingAround, rgLoadingNewer, rgWantBottom;
@property (nonatomic, assign) BOOL rgBottomAfterSend;   // (1.12.0: the next list shown goes to the bottom)
@property (nonatomic, assign) NSTimeInterval rgStickUntil;   // (and the ones after it for a moment)
@property (nonatomic, assign) NSTimeInterval rgLastNewer;
// the @ and ♥ buttons: unread mentions / reactions, stepped through
@property (nonatomic, strong) UIButton *rgMentionButton, *rgReactionButton;
@property (nonatomic, assign) long long rgMentionAfter, rgReactionAfter;
@property (nonatomic, strong) NSMutableSet *rgSeenSent;   // unseen ids already reported
// @ suggestions while typing in groups
@property (nonatomic, strong) UITableView *rgSuggest;
@property (nonatomic, strong) NSArray *rgSuggestions;
@property (nonatomic, assign) NSRange rgSuggestRange;
// People picked without a @username (1.4.1): their first name is in the
// box, their ids go with the message (`mentions`): the server makes the
// names mentions of them.
@property (nonatomic, strong) NSMutableArray *rgMentionIds;
@property (nonatomic, assign) NSInteger rgSuggestSeq;
@property (nonatomic, copy) NSString *rgTitleText;
@property (nonatomic, assign) NSInteger rgColor;           // the chat's accent (its circle)
@property (nonatomic, assign) BOOL rgSaved;
@property (nonatomic, copy) NSString *rgPhotoURL;           // the chat's photo (0.3.0)
@property (nonatomic, strong) UIImageView *rgHeaderAvatar; // right of the header (0.2.1)
@property (nonatomic, strong) UITableView *rgTable;
@property (nonatomic, strong) UIView *rgBar;
@property (nonatomic, strong) RGComposeBox *rgInput;     // (1.6.0: several lines, formatting)
@property (nonatomic, strong) UIButton *rgSend;
@property (nonatomic, strong) UILabel *rgBlock;          // why you can't post here
@property (nonatomic, strong) NSArray *rgLimits;         // 1.18.1: kinds we may not send here (the API's `limits`)
@property (nonatomic, strong) UILabel *rgTitleLabel;
@property (nonatomic, strong) UILabel *rgStatusLabel;
// (1.9.1) The header's second line says "Updating..." while a load runs on
// stale data (kept, or after a failure) and "Waiting for network..."
// without a connection, like Telegram and the chat list; else the status.
@property (nonatomic, strong) NSString *rgServerStatus;
@property (nonatomic, assign) BOOL rgNetStale, rgNetOffline;
@property (nonatomic, strong) NSString *rgNetText;
@property (nonatomic, strong) NSArray *rgMessages;      // the API's, oldest first
@property (nonatomic, strong) NSMutableArray *rgRows;
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) BOOL rgGroup;
@property (nonatomic, assign) BOOL rgHasOlder;
@property (nonatomic, assign) BOOL rgLoaded;
@property (nonatomic, assign) BOOL rgFetching;
@property (nonatomic, assign) BOOL rgLoadingOlder;
@property (nonatomic, assign) BOOL rgSending;
@property (nonatomic, assign) BOOL rgOlderLoaded;      // since= from now on
@property (nonatomic, assign) NSTimeInterval rgLastOlder;
@property (nonatomic, assign) BOOL rgOlderWanted;      // asked while busy (1.6.1)
@property (nonatomic, assign) CGFloat rgKeyboard;       // keyboard height over the view
@property (nonatomic, strong) NSTimer *rgTimer;
@property (nonatomic, strong) UIButton *rgJump;         // round ↓: back to the latest
// 0.4.1: the strip over the box (reply / edit / forward)
@property (nonatomic, strong) UIView *rgStrip;
@property (nonatomic, strong) UILabel *rgStripTitle, *rgStripText;
@property (nonatomic, strong) UIImageView *rgStripThumb;   // 1.15.0: the replied photo
@property (nonatomic, copy) NSString *rgStripThumbURL;
@property (nonatomic, copy) NSString *rgMode;           // nil, @"reply", @"edit", @"forward"
@property (nonatomic, assign) long long rgModeId;       // the replied / edited message
@property (nonatomic, assign) long long rgFwdFrom;
@property (nonatomic, copy) NSString *rgFwdIds;         // comma-separated
// 1.13.0: the reply / forward strip's options.
@property (nonatomic, strong) NSDictionary *rgEditMedia;    // 1.13.1: editing a media message: { id, text, entities, swappable }
@property (nonatomic, assign) long long rgSwapTarget;       // the photo / video the next pick replaces
@property (nonatomic, strong) NSArray *rgEditPhotos;        // the edited message's photos (album items, with msg)
@property (nonatomic, strong) NSDictionary *rgJumpQuote;    // 1.13.0: { id, text, pos }: lit up when the jump gets there
@property (nonatomic, strong) NSDictionary *rgReplyMsg;     // what the reply is to (its text for Select Quote)
@property (nonatomic, strong) NSNumber *rgReplyElsewhere;   // may be replied to in another chat (nil: not asked yet)
@property (nonatomic, assign) long long rgReplyChat;        // a reply to a message of that chat (Reply in Another Chat)
@property (nonatomic, copy) NSString *rgReplyWho;   // (1.14.0) the replied sender: nil = us, "" = unknown
@property (nonatomic, strong) NSDictionary *rgReplyQuoteShown;   // its quote while it waits to be sent
@property (nonatomic, assign) BOOL rgFwdCopy;               // Hide Sender's Name
@property (nonatomic, copy) NSString *rgFwdLine;
@property (nonatomic, copy) NSString *rgTextBeforeEdit;
@property (nonatomic, strong) NSArray *rgFormatBeforeEdit;   // (1.6.0)
// Select mode (1.6.0): the picked message ids (an album's photos one by
// one), the bar with Delete / Forward in the send bar's place, the tap
// that picks, the header's picture while Cancel is there.
@property (nonatomic, assign) BOOL rgSelecting;
@property (nonatomic, strong) NSMutableOrderedSet *rgSelected;
@property (nonatomic, strong) UIView *rgSelectBar;
@property (nonatomic, strong) UIButton *rgSelectReply;  // 1.15.0: when one message is selected
@property (nonatomic, assign) NSTimeInterval rgSelectEndedAt;   // 1.15.0: the tap that ended Select opens nothing
@property (nonatomic, strong) UIView *rgSelectHead;     // 1.15.0: ✕ and "N Selected" (the header's left)
@property (nonatomic, strong) UILabel *rgSelectTitle;
@property (nonatomic, strong) UIView *rgSelectTools;    // Save and Delete (the header's right)
@property (nonatomic, strong) UIButton *rgSelectSaveIcon, *rgSelectDeleteIcon;
@property (nonatomic, assign) long long rgDragTile;     // 1.15.0: the album photo a hold began on
@property (nonatomic, strong) UIButton *rgSelectForward;
@property (nonatomic, strong) UITapGestureRecognizer *rgSelectTap;
@property (nonatomic, assign) NSTimeInterval rgSelectTapAt;   // 1.10.7
@property (nonatomic, strong) NSDictionary *rgQuote;
@property (nonatomic, assign) BOOL rgAsFiles;   // 1.11.0: the picked ones go as files
@property (nonatomic, assign) BOOL rgFilesApart;
// 1.12.0: recording (the send button is a mic / camera in an empty box)
@property (nonatomic, strong) UILongPressGestureRecognizer *rgSendHold, *rgRecordHold;
@property (nonatomic, strong) RGRecorder *rgRecorder;
@property (nonatomic, assign) CGPoint rgRecordStart;
@property (nonatomic, assign) NSTimeInterval rgRecordActionAt;
@property (nonatomic, copy) NSString *rgSendLook;   // which picture the send button has   // 1.12.0: files one message each, not a group
@property (nonatomic, weak) NSMutableDictionary *rgSheetAttachment;   // the item sheet's   // 1.11.0: the reply's quoted piece { text, pos }
@property (nonatomic, strong) UIBarButtonItem *rgHeaderItem;
@property (nonatomic, assign) BOOL rgSelectBusy;
// Selecting by sliding (1.6.1): the row the hold started on, whether the
// slide selects or unselects, the selection before it, the finger (in
// the view) and the timer scrolling the list near its edges.
@property (nonatomic, assign) NSInteger rgDragAnchor;
@property (nonatomic, assign) BOOL rgDragSelects;
@property (nonatomic, strong) NSOrderedSet *rgDragBase;
@property (nonatomic, assign) CGPoint rgDragPoint;
@property (nonatomic, strong) NSTimer *rgDragTimer;
// the pinned banner
@property (nonatomic, strong) UIView *rgPinned;
@property (nonatomic, strong) UILabel *rgPinnedText;
@property (nonatomic, assign) long long rgPinnedId;
// 1.2.0: all the pins (newest first), the one shown, and "the user
// tapped: keep stepping" (until a drag).
@property (nonatomic, strong) NSArray *rgPins;
// In-chat search (1.4.0): the strip, its query, the matches' ids (newest
// first), how many there are, where the next batch starts, the one shown.
@property (nonatomic, strong) UIView *rgSearchStrip;
@property (nonatomic, strong) UILabel *rgSearchTitle, *rgSearchCount;
@property (nonatomic, strong) UIButton *rgSearchOlder, *rgSearchNewer;
@property (nonatomic, copy) NSString *rgSearchQ;
@property (nonatomic, strong) NSMutableArray *rgSearchIds;
@property (nonatomic, assign) NSInteger rgSearchTotal;
@property (nonatomic, assign) long long rgSearchNext, rgSearchAt;
@property (nonatomic, assign) BOOL rgSearchLoading;
@property (nonatomic, assign) NSInteger rgPinShown;
@property (nonatomic, assign) BOOL rgPinLocked;
@property (nonatomic, assign) BOOL rgHoldLine;   // (1.20.1) the unread line kept at the top until the user scrolls
@property (nonatomic, strong) UILabel *rgPinTitle;
// the message menu
@property (nonatomic, strong) NSDictionary *rgSheetMsg;
@property (nonatomic, assign) BOOL rgDeleteSheet;
@property (nonatomic, assign) BOOL rgMenuLoading;   // the menu's answers are on the way
// swipe to reply
@property (nonatomic, strong) UIPanGestureRecognizer *rgPan;
@property (nonatomic, strong) UIPanGestureRecognizer *rgRingPan;   // along a video message's ring (1.1.18)
@property (nonatomic, weak) RGPhotoTile *rgRingTile;
@property (nonatomic, strong) RGMessageCell *rgSwipeCell;
@property (nonatomic, strong) NSDictionary *rgSwipeMsg;
@property (nonatomic, strong) UIImageView *rgSwipeArrow;
// read-only chats (0.5.5): Join, or Mute / Unmute in a channel you read
@property (nonatomic, strong) UIButton *rgBarButton;
@property (nonatomic, assign) BOOL rgJoin, rgMuteBar, rgMuted;
@property (nonatomic, assign) BOOL rgPolls, rgChannel;   // (1.9.0) a poll may be sent here; a channel
@property (nonatomic, assign) long long rgStopPoll;      // the poll Stop's sheet asks about
@property (nonatomic, assign) NSTimeInterval rgTypingAt; // (1.10.2) "typing..." last sent
// 1.10.3: the floating date (the day of the messages at the top while
// scrolling), its day row, and the message a tap on it went for.
@property (nonatomic, strong) UIButton *rgFloatDate;
@property (nonatomic, assign) NSInteger rgFloatRow;
@property (nonatomic, assign) long long rgDayTarget;
// 1.10.4: the @ / ♥ buttons' counts, lowered by what's seen on screen.
@property (nonatomic, assign) NSInteger rgMentionsLeft, rgReactionsLeft;
@property (nonatomic, assign) NSTimeInterval rgCountsHeldUntil;
@property (nonatomic, strong) NSDictionary *rgLastAnswer;   // for the cache
@property (nonatomic, strong) NSDictionary *rgCachedAnswer; // from disk, shown on opening
// 1.19.0: the chat's own theme / background (the answer's `look`), the
// look its rows were made in, and the background behind the list.
@property (nonatomic, strong) NSDictionary *rgLook;
@property (nonatomic, copy) NSString *rgRowsLook;
@property (nonatomic, strong) RGBackdrop *rgBackdrop;
@property (nonatomic, assign) NSTimeInterval rgSavedAt;
@property (nonatomic, strong) NSDictionary *rgChatRow;      // the list's row: the bar before the first answer
@property (nonatomic, assign) NSInteger rgPrepSeq;          // newest rows being measured
@property (nonatomic, strong) NSMutableDictionary *rgMeasured;   // message key -> a measured row (1.4.4)
@property (nonatomic, strong) NSMutableArray *rgSettled;    // row changes waiting for the list to settle
@property (nonatomic, assign) BOOL rgScrolling;             // moved within the last 150 ms
// placeholder bubbles until the first answer (0.5.5)
@property (nonatomic, strong) UIView *rgSkeleton;
// open at this message once loaded (search results, t.me post links)
@property (nonatomic, assign) long long rgOpenAt;
@property (nonatomic, assign) NSTimeInterval rgPlacedAt;
@property (nonatomic, assign) long long rgReadFloor;     // 1.8.0: a chat opened with nothing unread: its newest then
@property (nonatomic, assign) NSInteger rgUnreadAtOpen;  // Telegram's count when it opened   // 1.8.0: when it was opened at a line / message
// jumping to a message that isn't loaded yet: older batches until it is
@property (nonatomic, assign) long long rgJumpTarget;
@property (nonatomic, assign) NSInteger rgJumpTries;

// RGChatViewController.m's own methods
- (NSDictionary *)answerToKeep;
- (BOOL)keepable;
- (id)rowsKey;
- (void)saveToCache;
- (BOOL)isComments;
- (NSString *)path:(NSString *)sub;
- (void)accountGone;
- (void)showHeaderAvatar;
- (UILabel *)navLabel:(UIFont *)font frame:(CGRect)frame;
- (void)showStatus;
- (void)setNetText:(NSString *)text;
- (void)showUpdating;
- (void)layoutTitle;
- (UIImage *)barImage;
- (UIImage *)jumpImage;
- (void)jumpTapped;
- (void)goLatest;
- (void)updateJump;
- (void)keyboardMoves:(NSNotification *)note;
- (BOOL)showsKeys;
- (CGFloat)keysHeight;
- (void)buildBotKeys;
- (void)botKeyTapped:(UIButton *)b;
- (BOOL)showsSchedLink;
- (CGFloat)barHeight;
- (void)layoutBarParts;
- (void)inputResized;
- (void)layoutForKeyboard;
- (void)poll;
- (void)refresh;
- (NSString *)sinceQuery;
- (void)load:(BOOL)force;
- (void)showBar:(NSDictionary *)json;
- (BOOL)may:(NSString *)kind;
- (BOOL)mayRecord;
- (BOOL)recordsVideo;
- (NSString *)notAllowed:(NSString *)kind;
- (NSArray *)merge:(NSArray *)answer hasOlder:(BOOL *)hasOlder;
- (void)apply:(NSDictionary *)json;
- (BOOL)hasUnreadLine;
- (BOOL)openAtPlace;
- (void)showMessages:(NSArray *)messages;
- (void)showMessages:(NSArray *)messages anchored:(BOOL)anchored then:(void (^)(BOOL shown))then;
+ (NSArray *)withBigEmoji:(NSArray *)messages;
+ (id)poolKey:(NSDictionary *)r;
+ (BOOL)row:(NSDictionary *)o sameAs:(NSDictionary *)r;
- (void)whenSettled:(void (^)(void))block;
- (BOOL)isMoving;
- (void)updateFloatDate;
- (void)fadeFloatDate;
- (void)hideFloatDate:(BOOL)now;
- (void)floatDateTapped;
- (void)scrollToDayRow:(NSInteger)row;
- (void)scrollQuiet;
- (void)readVisible;
- (NSInteger)incomingAfter:(long long)after upTo:(long long)upTo;
- (NSInteger)unreadBelow;
- (void)countJump;
- (void)runSettled;
- (BOOL)swapRows:(NSMutableArray *)rows;
- (void)vanish:(NSArray *)pictures wasAt:(NSDictionary *)wasAt;
- (NSMutableArray *)rowsFor:(NSArray *)messages;
- (NSDictionary *)withTranscript:(NSDictionary *)m;
- (void)transcribe:(NSDictionary *)m show:(BOOL)show;
- (NSMutableArray *)rowsOf:(NSArray *)messages unread:(long long)unreadAfter;
- (NSMutableArray *)reuseRows:(NSMutableArray *)rows;
- (NSNumber *)mySenderId;
- (BOOL)isAtBottom;
- (void)scrollToBottom:(BOOL)animated;
- (void)holdLine;
- (void)olderIfWanted;
- (void)loadOlder;
- (void)openWaitingMenu;
- (void)doubleTapped:(UITapGestureRecognizer *)g;
- (UIView *)loadingView:(CGRect)frame;
- (void)showOlderLoader;
@end

// 1.13.2: which of an edited album's photos / videos to replace, as
// pictures (a list of "Replace Photo 7" was no way to tell them apart):
// a panel from the bottom over the dimmed screen, 4 a row, Cancel.
@interface RGSwapChooser : UIView
@property (nonatomic, copy) void (^picked)(long long messageId);
+ (void)showIn:(UIView *)host items:(NSArray *)items picked:(void (^)(long long messageId))picked;
@property (nonatomic, strong) UIView *rgPanel;
@property (nonatomic, strong) NSArray *rgIds;
@end

// (1.16.1) The header's title and status: always as wide as the box.
// Their autoresizing broke once Select squeezed the box to nothing and
// it came back ("last seen 20 minut..." with room to spare).
@interface RGTitleBox : UIView
@end

// the @ and ♥ buttons and @ suggestions (0.7.5) (RGChatViewController+Mentions.m)
@interface RGChatViewController (Mentions)
- (UIButton *)roundButton:(NSString *)kind;
- (void)setUnread:(NSInteger)n on:(UIButton *)b;
- (void)placeButtons;
- (void)unreadTapped:(UIButton *)b;
- (void)markSeen;
- (void)typingAction:(NSString *)text;
- (void)inputChanged;
- (void)showSuggestions:(NSArray *)list;
- (void)layoutSuggestions;
- (void)pickSuggestion:(NSDictionary *)member;
- (void)loadCommands;   // 1.22.3: the bot menu
- (void)layoutMenuButton;
- (void)menuTapped;
- (void)suggestHeld:(UILongPressGestureRecognizer *)g;
@end

// the sticker panel (1.1.17) (RGChatViewController+Stickers.m)
@interface RGChatViewController (Stickers)
- (void)smileyTapped;
- (void)closeStickers:(BOOL)animated;
- (void)sendPicked:(NSDictionary *)picked;
@end

// sending, the outbox, sending later and drafts (RGChatViewController+Sending.m)
@interface RGChatViewController (Sending)
- (void)showOutboxChange;   // 1.22.2
- (void)sendTouched;
- (void)sendTapped;
- (NSString *)typedText;
- (void)notice:(NSString *)text;
- (void)tell:(NSString *)message;
- (void)sendAt:(NSTimeInterval)when;
- (void)queueText:(NSString *)text format:(NSArray *)format attachments:(NSArray *)attachments;
- (void)queueItem:(NSMutableDictionary *)item;
- (NSDictionary *)quoteOf:(long long)mid;
- (NSArray *)withQueued:(NSArray *)messages;
- (BOOL)outboxIsMine:(NSNotification *)n;
- (void)outboxChanged:(NSNotification *)n;
- (void)outboxSent:(NSNotification *)n;
- (void)outboxFailed:(NSNotification *)n;
- (void)attachmentChanged:(NSNotification *)n;
- (void)openQueued:(NSString *)uid;
- (void)sendHeld:(UILongPressGestureRecognizer *)hold;
- (void)scheduleSheetClicked:(NSInteger)index;
- (void)openScheduled;
- (void)applyDraft:(NSDictionary *)json;
- (void)saveDraft;
@end

// attaching photos, videos and files (0.9.8) (RGChatViewController+Attach.m)
@interface RGChatViewController (Attach)
- (UIImage *)clockImage:(UIColor *)color;
- (UIImage *)clipImage:(UIColor *)color;
- (BOOL)canAttach;
- (void)attachTapped;
- (void)chooseExisting;
- (void)addAssetAsFile:(ALAsset *)asset;
- (void)copyAsset:(ALAsset *)asset into:(NSMutableDictionary *)a;
- (void)pickFrom:(UIImagePickerControllerSourceType)source;
+ (dispatch_queue_t)prepQueue;
+ (NSData *)jpegOf:(UIImage *)image thumb:(UIImage **)thumb;
- (NSMutableDictionary *)newAttachment:(BOOL)video;
- (void)prepared:(NSMutableDictionary *)a data:(NSData *)data thumb:(UIImage *)thumb duration:(long)duration video:(BOOL)video temp:(NSString *)temp;
+ (void)dropLocal:(NSDictionary *)a;
- (void)matchSent:(NSArray *)messages;
+ (UIImage *)frameOf:(AVAsset *)asset;
- (void)addAsset:(ALAsset *)asset;
- (void)prepareAsset:(ALAsset *)asset into:(NSMutableDictionary *)a;
+ (UIImage *)square:(UIImage *)image side:(CGFloat)side;
- (void)showAttachments;
- (UIImage *)removeImage;
+ (UIImage *)moreDots;
- (void)attachMoreTapped;
- (NSArray *)attachMoreChoices;
- (void)attachmentTapped:(UIButton *)b;
- (void)setAsFiles:(BOOL)on;
- (void)editAttachment:(NSMutableDictionary *)a;
- (void)removeAttachment:(UIButton *)b;
- (void)chooseMusic;
- (void)addSong:(id)song;
- (void)chooseFiles;
- (void)addFiles:(NSArray *)paths moving:(BOOL)move;
- (void)addSongFile:(NSString *)path moving:(BOOL)move;
@end

// info, senders and reactions from the bubbles (0.9.8) (RGChatViewController+Bubbles.m)
@interface RGChatViewController (Bubbles)
- (void)openInfo;
- (void)serviceTapped:(UITapGestureRecognizer *)tap;
- (BOOL)facesFor:(NSDictionary *)message total:(long)total;
- (NSArray *)withPendingReactions:(NSArray *)messages;
- (NSDictionary *)message:(NSDictionary *)m reacting:(NSString *)emoji pic:(NSString *)pic on:(BOOL)on;
- (void)setRootItem:(long long)messageId reactions:(NSArray *)reactions orMessage:(NSDictionary *)message;
- (void)react:(NSDictionary *)reaction message:(long long)messageId on:(BOOL)on;
@end

// videos, files, voice, saving (0.8.1) (RGChatViewController+Media.m)
@interface RGChatViewController (Media)
- (void)openDocument:(NSString *)file menu:(BOOL)menu;
- (NSArray *)playablesAfterCurrent;
- (void)audioStarted:(NSNotification *)note;
- (void)audioFinished:(NSNotification *)note;
- (BOOL)rowOnScreen:(long long)messageId;
- (NSArray *)saveItems:(NSDictionary *)m;
- (NSString *)saveTitle:(NSArray *)items;
- (void)saveAll:(NSArray *)items;
- (void)saved:(NSError *)error what:(NSString *)what;
- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info;
- (void)viewer:(RGPhotoViewer *)viewer held:(NSDictionary *)item image:(UIImage *)image;
- (void)viewerSheet:(UIActionSheet *)sheet clicked:(NSInteger)index;
@end

// the reply / edit / forward strip and its options (0.4.1, 1.13.0) (RGChatViewController+Strip.m)
@interface RGChatViewController (Strip)
- (void)setMode:(NSString *)mode;
- (NSDictionary *)replyPhoto;
- (void)showStripPhoto;
- (void)showStrip;
- (BOOL)micMode;
- (void)updateSendLook;
- (void)recordHeld:(UILongPressGestureRecognizer *)g;
- (NSMutableDictionary *)queueRecording:(BOOL)video duration:(NSTimeInterval)duration;
- (void)fillRecording:(NSMutableDictionary *)a file:(NSString *)file preview:(UIImage *)preview waveform:(NSArray *)wave;
- (void)sendRecording:(NSString *)file video:(BOOL)video duration:(NSTimeInterval)duration preview:(UIImage *)preview waveform:(NSArray *)wave;
- (void)cancelMode;
- (NSString *)lineOf:(NSDictionary *)m;
- (void)startReply:(NSDictionary *)m;
- (NSString *)replyText;
- (void)stripTapped;
- (NSString *)replyTitle:(BOOL)quote;
- (void)stripOption:(NSString *)title;
- (void)startReplyIn:(long long)chatId message:(long long)mid text:(NSString *)text quote:(NSDictionary *)quote shown:(NSDictionary *)shown title:(NSString *)title line:(NSString *)line;
- (void)takeText:(NSString *)text entities:(NSArray *)entities;
- (void)startEditMedia:(NSDictionary *)m info:(NSDictionary *)em;
- (void)startEdit:(NSDictionary *)m text:(NSString *)text;
@end

// the message menu and polls (0.4.1, 1.9.0) (RGChatViewController+Menu.m)
@interface RGChatViewController (Menu)
- (NSString *)idsOf:(NSDictionary *)m;
- (void)recheck:(long long)mid;
- (void)checkShown:(BOOL)now;
- (void)messageGone:(NSNotification *)note;
- (void)refreshIds:(NSArray *)ids;
- (void)recheckNow:(NSNumber *)target;
- (void)pollRequest:(long long)mid action:(NSString *)action fields:(NSDictionary *)fields failure:(NSString *)failure;
- (void)showPollResults:(NSDictionary *)m;
- (void)newLocation;
- (void)showLiveEnded:(long long)messageId;
- (void)openMap:(NSDictionary *)map message:(long long)messageId;
- (void)newPoll;
- (void)openMenu:(NSDictionary *)m;
- (NSDictionary *)quickProps:(NSDictionary *)m;
- (void)showMenu:(NSDictionary *)m props:(NSDictionary *)p reactions:(NSArray *)reactions error:(NSString *)error status:(NSInteger)status;
- (void)runMenu:(NSString *)title message:(NSDictionary *)m;
- (void)deleteMessage:(NSDictionary *)m forAll:(BOOL)all;
- (void)pin:(NSDictionary *)m on:(BOOL)on;
- (void)forward:(NSDictionary *)m;
- (void)forwardIds:(NSString *)ids line:(NSString *)line;
- (void)dropDeleted:(NSString *)ids;
@end

// selecting messages (1.6.0) (RGChatViewController+Select.m)
@interface RGChatViewController (Select)
- (UIButton *)selectBarButton:(NSString *)title icon:(NSString *)icon right:(BOOL)right;
- (UIImage *)selectIcon:(NSString *)kind color:(UIColor *)color;
- (void)startSelecting:(NSDictionary *)m;
- (void)messageHeld:(UILongPressGestureRecognizer *)g;
- (void)dragMoved;
- (void)dragTo:(NSInteger)rowIndex;
- (void)dragScroll;
- (void)endSelecting;
- (void)updateSelection:(BOOL)animated;
- (NSDictionary *)selectedReplyTarget;
- (void)selectReply;
- (NSArray *)selectedSaveItems;
- (void)selectSave;
- (void)selectTapped:(UITapGestureRecognizer *)g;
- (void)selectAt:(CGPoint)p path:(NSIndexPath *)path;
- (NSString *)selectedIds;
- (void)selectionProps:(void (^)(NSDictionary *props))done;
- (void)selectForward;
- (void)selectDelete;
- (void)deleteSelected:(BOOL)forAll;
@end

// the pinned bar and jumping to messages (0.4.1) (RGChatViewController+Pins.m)
@interface RGChatViewController (Pins)
- (void)showPin:(NSInteger)i;
- (void)updatePin;
- (void)pinnedTapped;
- (void)openPinnedList;
- (UIImage *)pinIcon:(UIColor *)color;
- (NSInteger)rowOf:(long long)messageId;
- (void)jumpTo:(long long)messageId;
- (void)dropSkeleton;
- (void)jumpTo:(long long)messageId animated:(BOOL)animated;
- (void)loadAround:(long long)messageId;
- (void)loadNewer;
@end

// swipe to reply (0.4.1) (RGChatViewController+Swipe.m)
@interface RGChatViewController (Swipe)
- (UIImage *)replyArrowImage;
- (void)ringDragged:(UIPanGestureRecognizer *)g;
- (void)swiped:(UIPanGestureRecognizer *)pan;
@end

// links, join, mute and search in the chat (0.5.5, 1.4.0) (RGChatViewController+Search.m)
@interface RGChatViewController (Search)
- (UIImage *)chevron:(BOOL)up color:(UIColor *)color;
- (UIButton *)stripButton:(CGFloat)right action:(SEL)action;
- (void)buildSearchStrip:(UIView *)view;
- (NSInteger)searchIndex;
- (void)showSearch;
- (void)searchGo:(NSInteger)i;
- (void)searchOlder;
- (void)searchNewer;
- (void)searchClose;
- (void)viewReply:(long long)messageId;
- (void)openChatAt:(NSString *)path;
- (void)barButtonTapped;
@end
