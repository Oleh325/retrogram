#import "RGLang.h"
#import "RGChatViewController.h"
#import "RGAccounts.h"
#import "RGNowPlaying.h"
#import "RGTheme.h"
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

static BOOL rgPremium;   // the account has Premium (from the chat answers, 1.4.4)

@interface RGChatViewController () <RGNowPlayingHost, UIAlertViewDelegate, UIDocumentInteractionControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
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
@end

// 1.13.2: which of an edited album's photos / videos to replace, as
// pictures (a list of "Replace Photo 7" was no way to tell them apart):
// a panel from the bottom over the dimmed screen, 4 a row, Cancel.
@interface RGSwapChooser : UIView
@property (nonatomic, copy) void (^picked)(long long messageId);
@property (nonatomic, strong) UIView *rgPanel;
@property (nonatomic, strong) NSArray *rgIds;
@end

@implementation RGSwapChooser

+ (void)showIn:(UIView *)host items:(NSArray *)items picked:(void (^)(long long messageId))picked {
    RGSwapChooser *c = [[RGSwapChooser alloc] initWithFrame:host.bounds];
    c.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    c.picked = picked;
    c.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
    CGFloat w = host.bounds.size.width, side = floorf((w - 20 - 3 * 6) / 4);
    NSInteger rows = (items.count + 3) / 4;
    CGFloat h = 40 + rows * (side + 6) + 6 + 54;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, host.bounds.size.height - h, w, h)];
    panel.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleWidth;
    panel.backgroundColor = RGColor(0xf4f4f4, 0x1e252d);
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, w - 20, 20)];
    title.text = RGL(@"Tap the one to replace");
    title.textAlignment = NSTextAlignmentCenter;
    title.font = [UIFont boldSystemFontOfSize:15];
    title.textColor = RGColor(0x4d4d4d, 0xaab3bc);
    title.backgroundColor = [UIColor clearColor];
    [panel addSubview:title];
    NSMutableArray *ids = [NSMutableArray array];
    [items enumerateObjectsUsingBlock:^(NSDictionary *it, NSUInteger i, BOOL *stop) {
        CGRect f = CGRectMake(10 + (i % 4) * (side + 6), 40 + (i / 4) * (side + 6), side, side);
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = f;
        b.tag = i;
        b.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.3];
        b.imageView.contentMode = UIViewContentModeScaleAspectFill;
        b.clipsToBounds = YES;
        NSDictionary *photo = it[@"photo"];
        NSString *mini = [photo[@"mini"] isKindOfClass:[NSString class]] ? photo[@"mini"] : nil;
        if (mini.length) [b setImage:[RGImages mini:mini size:f.size corners:UIEdgeInsetsZero] forState:UIControlStateNormal];
        NSString *src = [photo[@"src"] isKindOfClass:[NSString class]] ? photo[@"src"] : nil;
        if (src.length) {
            __weak UIButton *weakB = b;
            [RGImages photo:src size:f.size corners:UIEdgeInsetsZero done:^(UIImage *image) {
                if (image) [weakB setImage:image forState:UIControlStateNormal];
            }];
        }
        if ([it[@"video"] boolValue]) {
            UILabel *v = [[UILabel alloc] initWithFrame:CGRectMake(4, side - 20, 26, 16)];
            v.text = @"▶";
            v.font = [UIFont systemFontOfSize:11];
            v.textAlignment = NSTextAlignmentCenter;
            v.textColor = [UIColor whiteColor];
            v.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
            v.layer.cornerRadius = 4;
            v.userInteractionEnabled = NO;
            [b addSubview:v];
        }
        [b addTarget:c action:@selector(tilePicked:) forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:b];
        [ids addObject:it[@"id"] ?: @0];
    }];
    c.rgIds = ids;
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    cancel.frame = CGRectMake(10, h - 50, w - 20, 42);
    cancel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [cancel setTitle:RGL(@"Cancel") forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [cancel addTarget:c action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:cancel];
    [c addSubview:panel];
    c.rgPanel = panel;
    [host addSubview:c];
    c.alpha = 0;
    panel.transform = CGAffineTransformMakeTranslation(0, h);
    [UIView animateWithDuration:0.25 animations:^{ c.alpha = 1; panel.transform = CGAffineTransformIdentity; }];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    // (A tap on the dimmed part: Cancel.)
    if (!CGRectContainsPoint(self.rgPanel.frame, [[touches anyObject] locationInView:self])) [self dismiss];
}

- (void)tilePicked:(UIButton *)b {
    long long mid = b.tag < (NSInteger)self.rgIds.count ? [self.rgIds[b.tag] longLongValue] : 0;
    void (^picked)(long long) = self.picked;
    [self dismiss];
    if (mid && picked) picked(mid);
}

- (void)dismiss {
    self.picked = nil;
    [UIView animateWithDuration:0.2 animations:^{
        self.alpha = 0;
        self.rgPanel.transform = CGAffineTransformMakeTranslation(0, self.rgPanel.bounds.size.height);
    } completion:^(BOOL done) { [self removeFromSuperview]; }];
}

@end

// (1.16.1) The header's title and status: always as wide as the box.
// Their autoresizing broke once Select squeezed the box to nothing and
// it came back ("last seen 20 minut..." with room to spare).
@interface RGTitleBox : UIView
@end
@implementation RGTitleBox
// (1.18.0) iOS 6's bar shrinks a title view to what was free at some
// moment (a longer Back title, Select's items) and never widens it again,
// so "last seen 11 minutes ago" ended in "..." with room on both sides:
// the box takes all the room between the bar's left and right items,
// centered.
- (void)setFrame:(CGRect)frame {
    UIView *bar = self.superview;
    CGFloat W = [bar isKindOfClass:[UINavigationBar class]] ? bar.bounds.size.width : 0;
    if (W > 0) {
        CGFloat left = 0, right = 0;
        for (UIView *v in bar.subviews) {
            if (v == self || v.hidden || v.alpha < 0.05 || v.frame.size.width >= W - 1 || v.frame.size.height < 10) continue;
            if (CGRectGetMidX(v.frame) < W / 2) left = MAX(left, CGRectGetMaxX(v.frame));
            else right = MAX(right, W - v.frame.origin.x);
        }
        CGFloat inset = MAX(left, right) + 6;
        if (W - 2 * inset > frame.size.width) {
            frame.origin.x = inset;
            frame.size.width = W - 2 * inset;
        }
    }
    [super setFrame:frame];
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    self.frame = self.frame;   // (once in the bar: the room there)
}

- (void)layoutSubviews {
    [super layoutSubviews];
    for (UIView *v in self.subviews) {
        CGRect f = v.frame;
        f.origin.x = 0;
        f.size.width = self.bounds.size.width;
        v.frame = f;
    }
}
@end

@implementation RGChatViewController


// Chats seen before (0.5.5): their last answer (newest messages) is kept on
// disk (RGCache), so a chat opens on it at once, also offline, and then
// refreshes. The last few chats also keep their measured rows in memory,
// so reopening one needs no measuring at all. Memory goes on a memory
// warning; both go at log out.
static NSMutableDictionary *rowsCache;   // chat id (or "id-topic=5") -> rows
static NSMutableArray *rowsCacheOrder;
static const NSUInteger kMemoryChats = 8, kCachedMessages = 100;

+ (void)clearMemory {
    [rowsCache removeAllObjects];
    [rowsCacheOrder removeAllObjects];
}

// 1.10.0: another account went live.
+ (void)accountChanged {
    [self clearMemory];
    rgPremium = NO;
}

+ (void)clearCache {
    [self clearMemory];
    [RGCache clear];
}

+ (void)initialize {
    if (self != [RGChatViewController class]) return;
    rowsCache = [NSMutableDictionary dictionary];
    rowsCacheOrder = [NSMutableArray array];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clearMemory)
        name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
}

// The answer as it stands now (newest kCachedMessages, nothing unsent).
- (NSDictionary *)answerToKeep {
    if (!self.rgLastAnswer || !self.rgMessages.count) return nil;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *m in self.rgMessages) if (![m[@"state"] isEqual:@"sending"] && !m[@"uid"]) [keep addObject:m];
    BOOL cut = keep.count > kCachedMessages;
    if (cut) [keep removeObjectsInRange:NSMakeRange(0, keep.count - kCachedMessages)];
    NSMutableDictionary *answer = [self.rgLastAnswer mutableCopy];
    answer[@"messages"] = keep;
    if (cut || self.rgOlderLoaded) answer[@"hasOlder"] = @YES;
    [answer removeObjectForKey:@"version"];   // (the next load is a full one)
    return answer;
}

// Kept: whole chats and (1.4.3) topics, not comments.
- (BOOL)keepable {
    return !self.rgThread.length || [self.rgThread hasPrefix:@"topic="];
}

- (id)rowsKey {
    return self.rgThread.length ? [NSString stringWithFormat:@"%lld-%@", self.rgChatId, self.rgThread] : @(self.rgChatId);
}

- (void)saveToCache {
    if (![self keepable] || self.rgAround) return;   // (only newest messages are kept)
    NSDictionary *answer = [self answerToKeep];
    if (!answer) return;
    [RGCache saveChat:self.rgChatId thread:self.rgThread answer:answer];
    self.rgSavedAt = [NSDate timeIntervalSinceReferenceDate];
    id key = [self rowsKey];
    rowsCache[key] = self.rgRows;
    [rowsCacheOrder removeObject:key];
    [rowsCacheOrder addObject:key];
    while (rowsCacheOrder.count > kMemoryChats) {
        [rowsCache removeObjectForKey:rowsCacheOrder[0]];
        [rowsCacheOrder removeObjectAtIndex:0];
    }
}

+ (UIViewController *)screenFor:(NSDictionary *)chat {
    if ([chat[@"forum"] boolValue]) return [[RGTopicsViewController alloc] initWithChat:chat];
    return [[RGChatViewController alloc] initWithChat:chat];
}

- (id)initWithChat:(NSDictionary *)chat thread:(NSString *)thread {
    return [self initWithChat:chat thread:thread lastRead:0];
}

- (id)initWithChat:(NSDictionary *)chat thread:(NSString *)thread lastRead:(long long)lastRead {
    if ((self = [self initWithChat:chat])) {
        _rgThread = [thread copy];
        // (The row's line is the whole chat's; a topic's comes from its
        // own row (1.6.2), else it opened at the bottom, then jumped.)
        _rgUnreadAfter = lastRead;
        if ([self isComments]) _rgTitleText = RGL(@"Comments");
    }
    return self;
}

// A post's comments (not a topic).
- (BOOL)isComments {
    return [self.rgThread hasPrefix:@"thread="];
}

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super init])) {
        _rgChatId = [chat[@"id"] longLongValue];
        _rgMeasured = [NSMutableDictionary dictionary];
        _rgTitleText = [chat[@"title"] copy];
        _rgColor = chat[@"color"] && chat[@"color"] != [NSNull null] ? [chat[@"color"] integerValue] : -1;
        _rgSaved = [chat[@"saved"] boolValue];
        _rgPhotoURL = [chat[@"photo"] isKindOfClass:[NSString class]] ? [chat[@"photo"] copy] : nil;
        _rgChatRow = chat;
        // Where the "Unread messages" line goes, from the list (0.7.5), so
        // the chat opens there at once instead of at the bottom first.
        _rgUnreadAfter = [chat[@"lastRead"] longLongValue];
        _rgUnreadAtOpen = [chat[@"unread"] integerValue];
        _rgNetStale = YES;   // (kept data until the first answer: "Updating...")
        _rgMessages = @[];
        _rgRows = [NSMutableArray array];
        _rgTrail = [NSMutableArray array];
        _rgAttachments = [NSMutableArray array];
        _rgDraftSaved = @"|0";
        self.hidesBottomBarWhenPushed = YES;
        // 1.3.0: sending goes through the outbox.
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(outboxChanged:) name:RGOutboxChanged object:nil];
        [nc addObserver:self selector:@selector(outboxSent:) name:RGOutboxSent object:nil];
        [nc addObserver:self selector:@selector(outboxFailed:) name:RGOutboxFailed object:nil];
        [nc addObserver:self selector:@selector(attachmentChanged:) name:RGAttachmentChanged object:nil];
    }
    return self;
}

// The table and the field don't retain their delegate (iOS 6): an animated
// scroll still running after Back (e.g. the one after sending) called this
// screen after it was gone and crashed the app (0.1.0).
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Picked but not sent: their files go.
    for (NSMutableDictionary *a in _rgAttachments) if (![a[@"queued"] boolValue]) [[RGOutbox shared] drop:a];
    self.rgTable.delegate = nil;
    self.rgTable.dataSource = nil;
    self.rgInput.onChange = nil;
    self.rgInput.onHeight = nil;
}

// (In a thread, every request names it.)
- (NSString *)path:(NSString *)sub {
    NSString *p = [NSString stringWithFormat:@"/api/v1/chat/%lld%@", self.rgChatId, sub];
    if (!self.rgThread.length) return p;
    return [p stringByAppendingFormat:@"%@%@", [p rangeOfString:@"?"].location == NSNotFound ? @"?" : @"&", self.rgThread];
}

#pragma mark - view

// (1.10.0: another account went live: this screen is done.)
- (void)accountGone {
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [self.rgDragTimer invalidate];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)loadView {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountGone) name:RGAccountChanged object:nil];
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    view.backgroundColor = RGChatBackground();
    self.view = view;
    CGRect b = view.bounds;

    UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - kBarHeight) style:UITableViewStylePlain];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.backgroundColor = RGChatBackground();
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.dataSource = self;
    t.delegate = self;
    t.contentInset = UIEdgeInsetsMake(4, 0, 6, 0);
    [view addSubview:t];
    self.rgTable = t;
    // A tap picks a message while selecting (1.6.0; off otherwise).
    UITapGestureRecognizer *selectTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(selectTapped:)];
    selectTap.enabled = NO;
    [t addGestureRecognizer:selectTap];
    self.rgSelectTap = selectTap;
    // 1.10.4: a tap on a name in a service line ("Bob added Alice") opens
    // that person (rows don't say where they were tapped).
    UITapGestureRecognizer *nameTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(serviceTapped:)];
    nameTap.cancelsTouchesInView = NO;
    [t addGestureRecognizer:nameTap];
    // 1.10.5: a double tap reacts with the quick reaction (Settings); the
    // single tap's menu waits a moment for it.
    UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTapped:)];
    twice.numberOfTapsRequired = 2;
    twice.cancelsTouchesInView = NO;
    twice.delaysTouchesEnded = NO;   // (else every tap in the list ended late)
    [t addGestureRecognizer:twice];
    // Holding a message starts selecting with it (1.6.0, like Telegram).
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(messageHeld:)];
    hold.minimumPressDuration = 0.45;
    [t addGestureRecognizer:hold];

    // Seen before: its kept answer (and rows) instead of the loader.
    self.rgCachedAnswer = [self keepable] ? [RGCache chat:self.rgChatId thread:self.rgThread] : nil;
    // Kept messages that end before the unread ones can't show the line:
    // the loader instead, and the chat opens at it with the answer.
    NSArray *keptMessages = self.rgCachedAnswer[@"messages"];
    if (self.rgUnreadAfter && [keptMessages isKindOfClass:[NSArray class]] &&
        [[keptMessages lastObject][@"id"] longLongValue] <= self.rgUnreadAfter) self.rgCachedAnswer = nil;
    // (1.4.4: a kept answer without messages, Telegram's slow moment, isn't
    // something to show: the loader until a real one comes.)
    if (![keptMessages isKindOfClass:[NSArray class]] || !keptMessages.count) self.rgCachedAnswer = nil;
    if (!self.rgCachedAnswer) {
        UIView *skeleton = [self loadingView:t.frame];
        [view addSubview:skeleton];
        self.rgSkeleton = skeleton;
    }

    // The send bar: a field and a Send button, iOS 6 style.
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, b.size.height - kBarHeight, b.size.width, kBarHeight)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    UIImageView *barBack = [[UIImageView alloc] initWithFrame:bar.bounds];
    barBack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    barBack.image = [self barImage];
    [bar addSubview:barBack];

    // The strip over the box (0.4.1): "Reply to Name" / "Edit message" /
    // "Forward message", a line of the message, and an X. The bar grows by
    // its height while it shows; the box and button stay at the bottom.
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kStripHeight)];
    strip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    strip.backgroundColor = [UIColor clearColor];
    strip.hidden = YES;
    UIView *stripBar = [[UIView alloc] initWithFrame:CGRectMake(10, 7, 2, kStripHeight - 10)];
    stripBar.backgroundColor = [RGFormat hex:0x3a84cf];
    [strip addSubview:stripBar];
    UILabel *stripTitle = [[UILabel alloc] initWithFrame:CGRectMake(20, 5, b.size.width - 70, 17)];
    stripTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    stripTitle.font = [UIFont boldSystemFontOfSize:13];
    stripTitle.textColor = [RGFormat hex:0x3a84cf];
    stripTitle.backgroundColor = [UIColor clearColor];
    [strip addSubview:stripTitle];
    UILabel *stripText = [[UILabel alloc] initWithFrame:CGRectMake(20, 21, b.size.width - 70, 17)];
    stripText.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    stripText.font = [UIFont systemFontOfSize:13];
    stripText.textColor = RGColor(0x4d4d4d, 0xaab3bc);
    stripText.backgroundColor = [UIColor clearColor];
    [strip addSubview:stripText];
    UIImageView *stripThumb = [[UIImageView alloc] initWithFrame:CGRectMake(18, 5, 30, 30)];
    stripThumb.hidden = YES;
    [strip addSubview:stripThumb];
    self.rgStripThumb = stripThumb;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(b.size.width - 44, 0, 44, kStripHeight);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close setTitle:@"\u2715" forState:UIControlStateNormal];
    [close setTitleColor:[UIColor colorWithWhite:0.5 alpha:1] forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17];
    close.accessibilityLabel = RGL(@"Cancel");
    [close addTarget:self action:@selector(cancelMode) forControlEvents:UIControlEventTouchUpInside];
    // (1.13.0) A tap on the rest of it: its options.
    UIButton *options = [UIButton buttonWithType:UIButtonTypeCustom];
    options.frame = CGRectMake(0, 0, b.size.width - 44, kStripHeight);
    options.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [options addTarget:self action:@selector(stripTapped) forControlEvents:UIControlEventTouchUpInside];
    [strip addSubview:options];
    [strip addSubview:close];
    [bar addSubview:strip];
    self.rgStrip = strip;
    self.rgStripTitle = stripTitle;
    self.rgStripText = stripText;

    // The paperclip (1.1.17: one button, for room in the box): Take Photo
    // or Video / Choose Existing (several photos and videos at once).
    UIButton *clip = [UIButton buttonWithType:UIButtonTypeCustom];
    clip.frame = CGRectMake(2, 5, 34, 34);
    clip.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    clip.accessibilityLabel = RGL(@"Attach");
    [clip setImage:[self clipImage:RGColor(0x7d8c9b, 0x8b96a2)] forState:UIControlStateNormal];
    [clip setImage:[self clipImage:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateHighlighted];
    [clip addTarget:self action:@selector(attachTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:clip];
    self.rgAttachButton = clip;

    // Picked photos and videos (0.9.8): a row of small pictures over the box.
    UIScrollView *attach = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kAttachHeight)];
    attach.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    attach.showsHorizontalScrollIndicator = NO;
    attach.hidden = YES;
    [bar addSubview:attach];
    self.rgAttach = attach;

    // "N scheduled messages" (0.9.8): opens the list.
    UIButton *sched = [UIButton buttonWithType:UIButtonTypeCustom];
    sched.frame = CGRectMake(0, 0, b.size.width, kSchedHeight);
    sched.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sched.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [sched setTitleColor:RGColor(0x2a74c4, 0x8fc1f2) forState:UIControlStateNormal];
    [sched setTitleColor:RGColor(0x9aa8bd, 0x3a5878) forState:UIControlStateHighlighted];
    [sched addTarget:self action:@selector(openScheduled) forControlEvents:UIControlEventTouchUpInside];
    // The text sits a little low: the box below has its own 7 pt above it,
    // so the gaps over and under the line come out even. A clock before it.
    sched.contentEdgeInsets = UIEdgeInsetsMake(6, 0, 0, 0);
    sched.titleEdgeInsets = UIEdgeInsetsMake(0, 5, 0, -5);
    sched.adjustsImageWhenHighlighted = NO;
    [sched setImage:[self clockImage:RGColor(0x2a74c4, 0x8fc1f2)] forState:UIControlStateNormal];
    [sched setImage:[self clockImage:RGColor(0x9aa8bd, 0x3a5878)] forState:UIControlStateHighlighted];
    sched.hidden = YES;
    [bar addSubview:sched];

    // A bot's keyboard (1.10.5), over the box.
    UIScrollView *keys = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, 0)];
    keys.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    keys.hidden = YES;
    keys.alwaysBounceVertical = NO;
    [bar addSubview:keys];
    self.rgKeys = keys;
    self.rgSchedLink = sched;

    // The box between the paperclip and the smiley (1.1.17). 1.6.0: it
    // grows with the text (Return adds a line, Send sends) and takes
    // formatting (RGCompose).
    RGComposeBox *input = [[RGComposeBox alloc] initWithFrame:CGRectMake(40, 7, b.size.width - 40 - 4 - 32 - 4 - 34 - 6, [RGComposeBox minHeight])];
    input.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    // The smiley between the box and Send (1.1.17): stickers and GIFs.
    UIButton *smiley = [UIButton buttonWithType:UIButtonTypeCustom];
    smiley.frame = CGRectMake(b.size.width - 6 - 34 - 4 - 32, 6, 32, 32);
    smiley.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    smiley.accessibilityLabel = RGL(@"Stickers");
    smiley.adjustsImageWhenHighlighted = NO;
    [smiley setImage:[RGStickerPanel smileyImage:RGColor(0x7d8c9b, 0x8b96a2)] forState:UIControlStateNormal];
    [smiley setImage:[RGStickerPanel smileyImage:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateHighlighted];
    [smiley setImage:[RGStickerPanel smileyImage:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateSelected];
    [smiley addTarget:self action:@selector(smileyTapped) forControlEvents:UIControlEventTouchUpInside];
    self.rgSmiley = smiley;
    input.placeholder = RGL(@"Message");
    [bar addSubview:input];
    self.rgInput = input;
    [bar addSubview:smiley];

    // The round blue button with the paper plane (0.2.0, like the website).
    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(b.size.width - 6 - 34, 5, 34, 34);
    send.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    send.accessibilityLabel = RGL(@"Send");
    [send setImage:[RGFormat sendButtonImage] forState:UIControlStateNormal];
    send.showsTouchWhenHighlighted = NO;
    send.adjustsImageWhenHighlighted = YES;
    [send addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [send addTarget:self action:@selector(sendTouched) forControlEvents:UIControlEventTouchDown];
    // Holding it (0.9.5 on the website): send later.
    UILongPressGestureRecognizer *later = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(sendHeld:)];
    later.delegate = self;
    [send addGestureRecognizer:later];
    self.rgSendHold = later;
    // 1.12.0: in an empty box, holding it records (voice or video).
    UILongPressGestureRecognizer *record = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(recordHeld:)];
    record.minimumPressDuration = 0.2;
    record.allowableMovement = 10000;
    record.delegate = self;
    [send addGestureRecognizer:record];
    self.rgRecordHold = record;
    [bar addSubview:send];
    self.rgSend = send;
    [self updateSendLook];

    UILabel *block = [[UILabel alloc] initWithFrame:CGRectInset(bar.bounds, 10, 0)];
    block.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    block.backgroundColor = [UIColor clearColor];
    block.textAlignment = NSTextAlignmentCenter;
    block.font = [UIFont systemFontOfSize:14];
    block.textColor = RGColor(0x595959, 0x8b96a2);
    block.numberOfLines = 2;
    block.hidden = YES;
    [bar addSubview:block];
    self.rgBlock = block;

    // Join / Mute / Unmute (0.5.5): a full-width button instead of the box.
    UIButton *barButton = [UIButton buttonWithType:UIButtonTypeCustom];
    barButton.frame = CGRectMake(0, 0, b.size.width, kBarHeight);
    barButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    barButton.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [barButton setTitleColor:[RGFormat hex:0x3a84cf] forState:UIControlStateNormal];
    [barButton setTitleColor:[RGFormat hex:0x1d5c99] forState:UIControlStateHighlighted];
    [barButton addTarget:self action:@selector(barButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    barButton.hidden = YES;
    [bar addSubview:barButton];
    self.rgBarButton = barButton;

    [view addSubview:bar];
    self.rgBar = bar;

    // Select mode's bar (1.6.0): Delete, how many, Forward.
    UIView *selectBar = [[UIView alloc] initWithFrame:bar.frame];
    selectBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    UIImageView *selectBack = [[UIImageView alloc] initWithFrame:selectBar.bounds];
    selectBack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    selectBack.image = [self barImage];
    [selectBar addSubview:selectBack];
    // (1.15.0) Reply on the left, Forward on the right, each with its
    // arrow; ✕, the count, Save and Delete went up into the header.
    UIButton *selReply = [self selectBarButton:RGL(@"Reply") icon:@"reply" right:NO];
    selReply.frame = CGRectMake(0, 0, 130, kBarHeight);
    [selReply addTarget:self action:@selector(selectReply) forControlEvents:UIControlEventTouchUpInside];
    [selectBar addSubview:selReply];
    self.rgSelectReply = selReply;
    UIButton *selForward = [self selectBarButton:RGL(@"Forward") icon:@"forward" right:YES];
    selForward.frame = CGRectMake(b.size.width - 130, 0, 130, kBarHeight);
    selForward.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [selForward addTarget:self action:@selector(selectForward) forControlEvents:UIControlEventTouchUpInside];
    [selectBar addSubview:selForward];
    self.rgSelectForward = selForward;

    // The header while selecting: ✕ and the count, Save and Delete.
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 190, 44)];
    UIButton *selClose = [UIButton buttonWithType:UIButtonTypeCustom];
    selClose.frame = CGRectMake(0, 0, 36, 44);
    selClose.accessibilityLabel = RGL(@"Cancel");
    [selClose setImage:[self selectIcon:@"close" color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [selClose addTarget:self action:@selector(endSelecting) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:selClose];
    UILabel *count = [self navLabel:[UIFont boldSystemFontOfSize:17] frame:CGRectMake(40, 11, 150, 22)];
    count.autoresizingMask = UIViewAutoresizingNone;
    count.textAlignment = NSTextAlignmentLeft;
    count.adjustsFontSizeToFitWidth = YES;
    count.minimumScaleFactor = 0.7;
    [head addSubview:count];
    self.rgSelectHead = head;
    self.rgSelectTitle = count;
    UIView *tools = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 80, 44)];
    UIButton *save = [UIButton buttonWithType:UIButtonTypeCustom];
    save.frame = CGRectMake(0, 0, 40, 44);
    save.accessibilityLabel = RGL(@"Save");
    [save setImage:[self selectIcon:@"save" color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [save addTarget:self action:@selector(selectSave) forControlEvents:UIControlEventTouchUpInside];
    [tools addSubview:save];
    UIButton *trash = [UIButton buttonWithType:UIButtonTypeCustom];
    trash.frame = CGRectMake(40, 0, 40, 44);
    trash.accessibilityLabel = RGL(@"Delete");
    [trash setImage:[self selectIcon:@"delete" color:[RGFormat hex:0xff5c5c]] forState:UIControlStateNormal];
    [trash setImage:[self selectIcon:@"delete" color:[UIColor colorWithWhite:1 alpha:0.35]] forState:UIControlStateDisabled];
    [trash addTarget:self action:@selector(selectDelete) forControlEvents:UIControlEventTouchUpInside];
    [tools addSubview:trash];
    self.rgSelectTools = tools;
    self.rgSelectSaveIcon = save;
    self.rgSelectDeleteIcon = trash;
    selectBar.hidden = YES;
    [view addSubview:selectBar];
    self.rgSelectBar = selectBar;

    // The pinned banner (0.4.1): under the header, a tap shows the message.
    UIView *pinned = [[UIView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kPinnedHeight)];
    pinned.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinned.backgroundColor = RGColor(0xfafafa, 0x1b2128);
    pinned.hidden = YES;
    UIView *pinBar = [[UIView alloc] initWithFrame:CGRectMake(10, 6, 2, kPinnedHeight - 12)];
    pinBar.backgroundColor = [RGFormat hex:0x3a84cf];
    [pinned addSubview:pinBar];
    UILabel *pinTitle = [[UILabel alloc] initWithFrame:CGRectMake(20, 4, b.size.width - 30 - 34, 16)];
    pinTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinTitle.font = [UIFont boldSystemFontOfSize:13];
    pinTitle.textColor = [RGFormat hex:0x3a84cf];
    pinTitle.backgroundColor = [UIColor clearColor];
    pinTitle.text = RGL(@"Pinned message");
    [pinned addSubview:pinTitle];
    UILabel *pinText = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, b.size.width - 30 - 34, 16)];
    pinText.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinText.font = [UIFont systemFontOfSize:13];
    pinText.textColor = RGColor(0x333333, 0xe8eaed);
    pinText.backgroundColor = [UIColor clearColor];
    [pinned addSubview:pinText];
    UIView *pinLine = [[UIView alloc] initWithFrame:CGRectMake(0, kPinnedHeight - 1, b.size.width, 1)];
    pinLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinLine.backgroundColor = RGColor(0xc7c7c7, 0x0b0f14);
    [pinned addSubview:pinLine];
    [pinned addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pinnedTapped)]];
    // The pin icon (1.2.0): all the pinned messages. (A UIButton: its tap
    // doesn't also reach the bar's tap.)
    UIButton *pinAll = [UIButton buttonWithType:UIButtonTypeCustom];
    pinAll.frame = CGRectMake(b.size.width - 44, 0, 44, kPinnedHeight - 1);
    pinAll.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [pinAll setImage:[self pinIcon:RGColor(0x7d8c9b, 0x8b96a2)] forState:UIControlStateNormal];
    [pinAll setImage:[self pinIcon:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateHighlighted];
    [pinAll addTarget:self action:@selector(openPinnedList) forControlEvents:UIControlEventTouchUpInside];
    [pinned addSubview:pinAll];
    [view addSubview:pinned];
    self.rgPinned = pinned;
    self.rgPinnedText = pinText;
    self.rgPinTitle = pinTitle;
    [self buildSearchStrip:view];
    // 1.10.3: the floating date, the day line's look a little stronger.
    UIButton *floatDate = [UIButton buttonWithType:UIButtonTypeCustom];
    [floatDate setBackgroundImage:[RGFormat badgeImageWithColor:[RGTheme dark] ? [UIColor colorWithRed:60 / 255.0 green:76 / 255.0 blue:92 / 255.0 alpha:0.9]
        : [UIColor colorWithRed:0.45 green:0.55 blue:0.64 alpha:0.8]] forState:UIControlStateNormal];
    floatDate.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [floatDate setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [floatDate setTitleColor:[UIColor colorWithWhite:1 alpha:0.6] forState:UIControlStateHighlighted];
    floatDate.contentEdgeInsets = UIEdgeInsetsMake(3, 8, 3, 8);
    floatDate.alpha = 0;
    floatDate.hidden = YES;
    [floatDate addTarget:self action:@selector(floatDateTapped) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:floatDate];
    self.rgFloatDate = floatDate;

    // Swipe left to reply (0.4.1): only clearly sideways moves take over;
    // the table's scrolling waits until this one gives up.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    pan.delegate = self;
    [t addGestureRecognizer:pan];
    [t.panGestureRecognizer requireGestureRecognizerToFail:pan];
    self.rgPan = pan;
    // Dragging along a playing video message's ring (1.1.18): the same
    // way, so the table doesn't take the drag for scrolling.
    UIPanGestureRecognizer *ringPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ringDragged:)];
    ringPan.delegate = self;
    [t addGestureRecognizer:ringPan];
    [t.panGestureRecognizer requireGestureRecognizerToFail:ringPan];
    [pan requireGestureRecognizerToFail:ringPan];
    self.rgRingPan = ringPan;
    UIImageView *arrow = [[UIImageView alloc] initWithImage:[self replyArrowImage]];
    arrow.hidden = YES;
    [t addSubview:arrow];
    self.rgSwipeArrow = arrow;

    // The round ↓ button (0.1.1): shown when not at the bottom.
    UIButton *jump = [UIButton buttonWithType:UIButtonTypeCustom];
    jump.frame = CGRectMake(b.size.width - 50, bar.frame.origin.y - 50, 42, 42);
    jump.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [jump setImage:[self jumpImage] forState:UIControlStateNormal];
    [jump addTarget:self action:@selector(jumpTapped) forControlEvents:UIControlEventTouchUpInside];
    jump.hidden = YES;
    // (1.8.0) How many unread messages are below, counting down while
    // reading, like Telegram.
    UIImageView *jumpBadge = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[RGFormat hex:0x3a84cf]]];
    jumpBadge.tag = 8;
    jumpBadge.hidden = YES;
    UILabel *jumpCount = [[UILabel alloc] init];
    jumpCount.tag = 9;
    jumpCount.font = [UIFont boldSystemFontOfSize:12];
    jumpCount.textColor = [UIColor whiteColor];
    jumpCount.backgroundColor = [UIColor clearColor];
    jumpCount.textAlignment = NSTextAlignmentCenter;
    [jumpBadge addSubview:jumpCount];
    [jump addSubview:jumpBadge];
    [view addSubview:jump];
    self.rgJump = jump;
    // @ and ♥ (0.7.5): unread mentions and reactions, above ↓.
    self.rgMentionButton = [self roundButton:@"mention"];
    self.rgReactionButton = [self roundButton:@"reaction"];

    // @ suggestions (0.7.5): a short list over the bar while typing "@..".
    UITableView *suggest = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, 0) style:UITableViewStylePlain];
    suggest.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    suggest.rowHeight = 40;
    suggest.dataSource = self;
    suggest.delegate = self;
    suggest.hidden = YES;
    suggest.backgroundColor = RGColor(0xffffff, 0x1b2128);
    suggest.separatorColor = RGColor(0xe1e6ea, 0x2a323c);
    [view addSubview:suggest];
    self.rgSuggest = suggest;
    __weak RGChatViewController *weakInputSelf = self;
    input.onChange = ^{ [weakInputSelf inputChanged]; };
    input.onHeight = ^{ [weakInputSelf inputResized]; };

    // Title and the status line ("online", "12 members") in the nav bar.
    UIView *titleView = [[RGTitleBox alloc] initWithFrame:CGRectMake(0, 0, 200, 44)];
    titleView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.rgTitleLabel = [self navLabel:[UIFont boldSystemFontOfSize:17] frame:CGRectMake(0, 4, 200, 22)];
    self.rgStatusLabel = [self navLabel:[UIFont systemFontOfSize:13] frame:CGRectMake(0, 24, 200, 16)];
    self.rgStatusLabel.textColor = [UIColor colorWithRed:0.86 green:0.90 blue:0.95 alpha:1];
    self.rgTitleLabel.text = self.rgTitleText;
    [titleView addSubview:self.rgTitleLabel];
    [titleView addSubview:self.rgStatusLabel];
    // The title and the picture open the chat's info (0.9.8).
    [titleView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openInfo)]];
    self.navigationItem.titleView = titleView;
    [self layoutTitle];

    // The chat's circle on the right of the header, like the website's
    // (letters for now; pictures come in a later release).
    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 32, 32)];
    avatar.userInteractionEnabled = YES;
    [avatar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openInfo)]];
    self.rgHeaderAvatar = avatar;
    [self showHeaderAvatar];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:avatar];
}

// 1.10.2, Peek: laid out in the card whatever its size.
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (self.rgPeek) [self layoutForKeyboard];
}

- (void)showHeaderAvatar {
    NSString *url = self.rgPhotoURL;
    UIImage *pic = [RGImages cachedCircle:url side:32];
    self.rgHeaderAvatar.image = pic ?: [RGFormat avatarForTitle:self.rgTitleLabel.text ?: self.rgTitleText colorId:self.rgColor
        chatId:self.rgChatId saved:self.rgSaved side:32];
    if (url.length && !pic) {
        __weak RGChatViewController *weakSelf = self;
        [RGImages circle:url side:32 done:^(UIImage *image) {
            RGChatViewController *me = weakSelf;
            if (image && me && [me.rgPhotoURL isEqualToString:url]) me.rgHeaderAvatar.image = image;
        }];
    }
}

- (UILabel *)navLabel:(UIFont *)font frame:(CGRect)frame {
    UILabel *l = [[RGEmojiLabel alloc] initWithFrame:frame];   // (1.10.4: Telegram's emoji)
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.font = font;
    l.textColor = [UIColor whiteColor];
    l.shadowColor = [UIColor colorWithWhite:0 alpha:0.4];
    l.shadowOffset = CGSizeMake(0, -1);
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

- (void)showStatus {
    self.rgStatusLabel.text = self.rgNetText ?: self.rgServerStatus ?: @"";
    [self layoutTitle];
}

- (void)setNetText:(NSString *)text {
    if (text == self.rgNetText || [text isEqual:self.rgNetText]) return;
    self.rgNetText = text;
    [self showStatus];
}

- (void)showUpdating {
    if (self.rgFetching && self.rgNetStale && !self.rgNetOffline) [self setNetText:RGL(@"Updating...")];
}

// Without a status line (Saved Messages), the title is centered.
- (void)layoutTitle {
    BOOL two = self.rgStatusLabel.text.length > 0;
    self.rgTitleLabel.frame = CGRectMake(0, two ? 3 : 11, self.navigationItem.titleView.bounds.size.width, 22);
    self.rgStatusLabel.hidden = !two;
}

- (UIImage *)barImage {
    return [RGFormat composeBarImage:kBarHeight];
}

// A white circle with a thin edge and a gray ↓ chevron.
- (UIImage *)jumpImage {
    CGFloat side = 42;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    // The lower rim: gray on light, the dark theme's edge color there
    // (0.6.2: it showed as a light line under the button).
    [([RGTheme dark] ? RGColor(0, 0x0b0f14) : [UIColor colorWithRed:0.62 green:0.68 blue:0.74 alpha:1]) setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 2, side - 2, side - 2));
    [RGColor(0xffffff, 0x232c36) setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 1, side - 2, side - 2));
    UIBezierPath *chevron = [UIBezierPath bezierPath];
    [chevron moveToPoint:CGPointMake(13, 17)];
    [chevron addLineToPoint:CGPointMake(21, 25)];
    [chevron addLineToPoint:CGPointMake(29, 17)];
    chevron.lineWidth = 2.5;
    chevron.lineCapStyle = kCGLineCapRound;
    chevron.lineJoinStyle = kCGLineJoinRound;
    [([RGTheme dark] ? RGColor(0, 0x8b96a2) : [UIColor colorWithRed:0.47 green:0.53 blue:0.60 alpha:1]) setStroke];
    [chevron stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)jumpTapped {
    // (1.10.7: the pinned bar follows the screen again, stepping after a
    // pin's tap is over; going to the latest, it shows the latest pin.)
    self.rgPinLocked = NO;
    // Back along the reply trail first (0.9.4 on the website): 3 → 2 → 1.
    if (self.rgTrail.count) {
        long long back = [[self.rgTrail lastObject] longLongValue];
        [self.rgTrail removeLastObject];
        [self jumpTo:back];
        return;
    }
    if (self.rgPins.count > 1 && self.rgPinShown) [self showPin:0];
    if (self.rgAround) { [self goLatest]; return; }
    [self scrollToBottom:YES];
}

// From a page around a message to the newest messages, live again.
- (void)goLatest {
    self.rgAround = NO;
    self.rgWantBottom = YES;
    self.rgFetching = NO;
    [self load:YES];
}

// Shows the ↓ button when the latest messages are out of view.
- (void)updateJump {
    BOOL show = self.rgLoaded && (![self isAtBottom] || self.rgAround || self.rgTrail.count);
    if (show == !self.rgJump.hidden) return;
    self.rgJump.hidden = !show;
    [self placeButtons];
}

#pragma mark - @ and ♥ (0.7.5)

// The ↓ button's circle with "@" or a heart, and a count on its corner.
- (UIButton *)roundButton:(NSString *)kind {
    CGFloat side = 42;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [([RGTheme dark] ? RGColor(0, 0x0b0f14) : [UIColor colorWithRed:0.62 green:0.68 blue:0.74 alpha:1]) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(1, 2, side - 2, side - 2));
    [RGColor(0xffffff, 0x232c36) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(1, 1, side - 2, side - 2));
    if ([kind isEqualToString:@"mention"]) {
        UIFont *font = [UIFont boldSystemFontOfSize:21];
        CGSize s = [@"@" sizeWithFont:font];
        [RGColor(0x3a84cf, 0x6fb0f0) set];
        [@"@" drawAtPoint:CGPointMake(roundf((side - s.width) / 2), roundf((side - s.height) / 2) - 1) withFont:font];
    } else {
        UIBezierPath *heart = [UIBezierPath bezierPath];
        [heart moveToPoint:CGPointMake(21, 29)];
        [heart addCurveToPoint:CGPointMake(12, 17.5) controlPoint1:CGPointMake(16, 25) controlPoint2:CGPointMake(12, 22)];
        [heart addCurveToPoint:CGPointMake(21, 15) controlPoint1:CGPointMake(12, 12.5) controlPoint2:CGPointMake(18.5, 11.5)];
        [heart addCurveToPoint:CGPointMake(30, 17.5) controlPoint1:CGPointMake(23.5, 11.5) controlPoint2:CGPointMake(30, 12.5)];
        [heart addCurveToPoint:CGPointMake(21, 29) controlPoint1:CGPointMake(30, 22) controlPoint2:CGPointMake(26, 25)];
        [[RGFormat hex:0xe64d4d] setFill];
        [heart fill];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, side, side);
    [b setImage:image forState:UIControlStateNormal];
    [b addTarget:self action:@selector(unreadTapped:) forControlEvents:UIControlEventTouchUpInside];
    b.hidden = YES;
    UIImageView *badge = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[kind isEqualToString:@"mention"] ? [RGFormat hex:0x3a84cf] : [RGFormat hex:0xe64d4d]]];
    badge.tag = 8;
    UILabel *count = [[UILabel alloc] init];
    count.tag = 9;
    count.font = [UIFont boldSystemFontOfSize:12];
    count.textColor = [UIColor whiteColor];
    count.backgroundColor = [UIColor clearColor];
    count.textAlignment = NSTextAlignmentCenter;
    [badge addSubview:count];
    [b addSubview:badge];
    [self.view insertSubview:b belowSubview:self.rgJump];
    return b;
}

- (void)setUnread:(NSInteger)n on:(UIButton *)b {
    if (b == self.rgMentionButton) self.rgMentionsLeft = MAX(n, 0);
    if (b == self.rgReactionButton) self.rgReactionsLeft = MAX(n, 0);
    BOOL show = n > 0;
    if (show) {
        UILabel *count = (UILabel *)[b viewWithTag:9];
        count.text = n > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)n];
        CGFloat w = MAX(20, ceilf([count.text sizeWithFont:count.font].width) + 10);
        UIView *badge = [b viewWithTag:8];
        badge.frame = CGRectMake(b.bounds.size.width - w + 4, -5, w, 20);
        count.frame = badge.bounds;
    }
    if (show == !b.hidden) return;
    b.hidden = !show;
    [self placeButtons];
}

// ↓, then @, then ♥, up from the bar with no gaps (like the website).
- (void)placeButtons {
    CGFloat x = self.view.bounds.size.width - 50, y = self.rgBar.frame.origin.y - 50;
    for (UIButton *b in @[self.rgJump, self.rgMentionButton, self.rgReactionButton]) {
        b.frame = CGRectMake(x, y, 42, 42);
        if (!b.hidden) y -= 50;
    }
}

// The next unread mention / reaction, oldest first: jumps there (the
// server marks it read), and the count goes down.
- (void)unreadTapped:(UIButton *)b {
    BOOL reaction = b == self.rgReactionButton;
    long long after = reaction ? self.rgReactionAfter : self.rgMentionAfter;
    NSString *path = [self path:[NSString stringWithFormat:@"/%@?after=%lld", reaction ? @"reaction" : @"mention", after]];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (status == 204) { [self setUnread:0 on:b]; return; }
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] longLongValue]) return;
        long long mid = [json[@"id"] longLongValue];
        if (reaction) self.rgReactionAfter = mid; else self.rgMentionAfter = mid;
        if (!self.rgSeenSent) self.rgSeenSent = [NSMutableSet set];
        [self.rgSeenSent addObject:@(mid)];   // (read by the server; flashed by the jump)
        self.rgCountsHeldUntil = [NSDate timeIntervalSinceReferenceDate] + 8;
        [self setUnread:[json[@"left"] integerValue] on:b];
        [self jumpTo:mid];
    }];
}

// Unread mentions of us and reactions to ours are read once they're on
// screen (like the website's data-mention), not when the chat opens.
- (void)markSeen {
    if (self.rgPeek) return;
    if (!self.rgSeenSent) self.rgSeenSent = [NSMutableSet set];
    if (self.rgSkeleton || !self.view.window) return;
    NSMutableArray *ids = [NSMutableArray array];
    NSInteger mentions = 0, reactions = 0;
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)self.rgRows.count) continue;
        NSDictionary *m = self.rgRows[p.row][@"msg"];
        if (![m[@"unseen"] boolValue]) continue;
        NSArray *all = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
        BOOL fresh = NO;
        for (NSNumber *n in all) {
            if ([n longLongValue] && ![self.rgSeenSent containsObject:n]) { [self.rgSeenSent addObject:n]; [ids addObject:n]; fresh = YES; }
        }
        if (!fresh) continue;
        // 1.10.4: seen here: lit up, and its button counts one less.
        if ([m[@"unseenMention"] boolValue]) mentions++;
        if ([m[@"unseenReaction"] boolValue]) reactions++;
        RGMessageCell *cell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:p];
        if ([cell isKindOfClass:[RGMessageCell class]] && (m[@"unseenMention"] || m[@"unseenReaction"])) [cell flash];
    }
    if (mentions || reactions) self.rgCountsHeldUntil = [NSDate timeIntervalSinceReferenceDate] + 8;
    if (mentions) [self setUnread:self.rgMentionsLeft - mentions on:self.rgMentionButton];
    if (reactions) [self setUnread:self.rgReactionsLeft - reactions on:self.rgReactionButton];
    if (!ids.count) return;
    [[RGAPI shared] post:[self path:@"/seen"] fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {}];
}

#pragma mark - @ suggestions (0.7.5)

// "@" and letters at the end of the box, in a group: members with a
// username whose @name or name starts with them (the server's, up to 10);
// a tap puts "@name " in.
// 1.10.2: "typing..." for the others while we type here (every 4 s at
// most; emptied: cancelled). Not for edits, nor text put in by the app.
- (void)typingAction:(NSString *)text {
    if (![self.rgInput.textView isFirstResponder] || [self.rgMode isEqualToString:@"edit"] || self.rgPeek) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSString *action = nil;
    if ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) {
        if (now - self.rgTypingAt < 4) return;
        self.rgTypingAt = now;
        action = @"typing";
    } else if (self.rgTypingAt) {
        self.rgTypingAt = 0;
        action = @"cancel";
    }
    if (action) [[RGAPI shared] post:[self path:@"/action"] fields:@{ @"action": action } done:^(NSInteger status, id json, NSString *error) {}];
}

- (void)inputChanged {
    [self updateSendLook];   // (1.12.0: mic when empty)
    // The draft is saved 2 s after typing stops (0.9.8).
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveDraft) object:nil];
    [self performSelector:@selector(saveDraft) withObject:nil afterDelay:2];
    NSString *text = self.rgInput.text ?: @"";
    if (!text.length) [self.rgMentionIds removeAllObjects];
    [self typingAction:text];
    // (1.4.0: any letters, so "@Богд" asks too: names match on the server.)
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(?:^|\\s)@([^\\s@]{0,32})$" options:0 error:NULL];
    NSTextCheckingResult *m = self.rgGroup ? [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] : nil;
    NSInteger seq = ++self.rgSuggestSeq;
    if (!m) { [self showSuggestions:nil]; return; }
    NSRange word = [m rangeAtIndex:1];
    self.rgSuggestRange = NSMakeRange(word.location - 1, word.length + 1);
    NSString *q = [[text substringWithRange:word] stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (seq != self.rgSuggestSeq) return;
        [[RGAPI shared] get:[self path:[@"/members?q=" stringByAppendingString:q]] done:^(NSInteger status, id json, NSString *error) {
            if (seq != self.rgSuggestSeq) return;
            [self showSuggestions:[json isKindOfClass:[NSArray class]] ? json : nil];
        }];
    });
}

- (void)showSuggestions:(NSArray *)list {
    self.rgSuggestions = list.count ? list : nil;
    self.rgSuggest.hidden = !self.rgSuggestions;
    [self.rgSuggest reloadData];
    [self layoutSuggestions];
}

- (void)layoutSuggestions {
    if (self.rgSuggest.hidden) return;
    // About 3.5 rows at most: the half row shows there's more.
    CGFloat h = MIN(self.rgSuggestions.count, 3.5f) * 40;
    self.rgSuggest.frame = CGRectMake(0, self.rgBar.frame.origin.y - h, self.view.bounds.size.width, h);
}

- (void)pickSuggestion:(NSDictionary *)member {
    NSString *text = self.rgInput.text ?: @"";
    NSRange r = self.rgSuggestRange;
    if (NSMaxRange(r) > text.length) return;
    NSString *username = [member[@"username"] isKindOfClass:[NSString class]] ? member[@"username"] : @"";
    if (username.length) {
        [self.rgInput replaceRange:r withText:[NSString stringWithFormat:@"@%@ ", username]];
    } else {
        NSString *first = [member[@"first"] isKindOfClass:[NSString class]] && [member[@"first"] length] ? member[@"first"] : [member[@"name"] description];
        if (!first.length || !member[@"id"]) return;
        [self.rgInput replaceRange:r withText:[first stringByAppendingString:@" "]];
        if (!self.rgMentionIds) self.rgMentionIds = [NSMutableArray array];
        [self.rgMentionIds addObject:[member[@"id"] description]];
    }
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // (1.8.0) What plays is from here: this chat goes on with it again.
    NSString *playing = [[RGMedia shared].currentMedia[@"url"] description];
    if ([playing hasPrefix:[NSString stringWithFormat:@"/media/%lld/", self.rgChatId]]) [RGMedia shared].upNext = nil;
    // (1.4.4: this chat's pictures and media go first.)
    NSString *focus = [NSString stringWithFormat:@"chat:%lld|%@", self.rgChatId, self.rgThread ?: @""];
    [RGImages setFocus:focus];
    [[RGMedia shared] setFocus:focus];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillShowNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(refresh) name:UIApplicationWillEnterForegroundNotification object:nil];
    [nc addObserver:self selector:@selector(audioFinished:) name:RGMediaFinished object:nil];
    [nc addObserver:self selector:@selector(audioStarted:) name:RGMediaStarted object:nil];
    // Seen recently: show it as it was at once (no loader); the load
    // below then brings it up to date.
    [nc addObserver:self selector:@selector(saveToCache) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(saveDraft) name:UIApplicationDidEnterBackgroundNotification object:nil];
    if (!self.rgLoaded && self.rgChatRow) [self showBar:self.rgChatRow];
    // The loader in the middle of the list as it really is (loadView's
    // frame is the whole screen's, before the header takes its part).
    if (self.rgSkeleton) {
        [self.view layoutIfNeeded];
        self.rgSkeleton.frame = self.rgTable.frame;
        UIView *loader = self.rgSkeleton.subviews.firstObject;
        loader.center = CGPointMake(roundf(self.rgTable.frame.size.width / 2), roundf(self.rgTable.frame.size.height / 2));
    }
    NSDictionary *cached = self.rgLoaded ? nil : self.rgCachedAnswer;
    self.rgCachedAnswer = nil;
    // Opening at the unread line or a message: no quick bottom first (it
    // jumped up from there); the loader until the kept ones are placed.
    BOOL placing = self.rgUnreadAfter || self.rgOpenAt;
    if (cached && placing && !self.rgSkeleton) {
        [self.view layoutIfNeeded];
        UIView *skeleton = [self loadingView:self.rgTable.frame];
        [self.view insertSubview:skeleton aboveSubview:self.rgTable];
        self.rgSkeleton = skeleton;
    }
    if (cached && !placing) {
        [self.view layoutIfNeeded];
        NSArray *rows = rowsCache[[self rowsKey]];
        NSArray *kept = [cached[@"messages"] isKindOfClass:[NSArray class]] ? cached[@"messages"] : @[];
        if (rows) {
            self.rgRows = [rows mutableCopy];   // (reused: nothing to measure)
            [self.rgTable reloadData];
        } else if (kept.count > 20) {
            // Only on disk: the newest 20 at once (little to measure), the
            // rest in the background right after.
            self.rgGroup = [cached[@"group"] boolValue];
            NSArray *last = [kept subarrayWithRange:NSMakeRange(kept.count - 20, 20)];
            NSMutableArray *quick = [self rowsFor:last];
            for (NSMutableDictionary *r in quick) [RGMessageCell prepare:r width:self.rgTable.bounds.size.width];
            self.rgMessages = last;
            self.rgRows = quick;
            [self.rgTable reloadData];
            [self scrollToBottom:NO];
        }
    }
    if (cached) [self apply:cached];
    [self load:YES];
    // (1.14.1) Back from a post's comments: the post as it is now (its
    // reactions and comment count changed meanwhile, and refreshes only
    // cover the newest messages).
    if (self.rgCommentsPost) { [self recheck:self.rgCommentsPost]; self.rgCommentsPost = 0; }
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:kPoll target:self selector:@selector(poll) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // (1.13.0) Leaving the chat (not a screen over it): its spoilers cover up again.
    if (self.isMovingFromParentViewController || ![self.navigationController.viewControllers containsObject:self]) {
        [RGPhotoTile coverSpoilers];
        // (1.13.2) Text spoilers too (rows are kept for the next visit).
        for (NSDictionary *row in self.rgRows) [(NSMutableSet *)row[@"revealed"] removeAllObjects];
    }
    // Only what viewWillAppear adds (1.4.3): the outbox's notifications
    // (from init) must stay, else after the photo picker (which makes this
    // screen disappear) an attachment's progress and "ready" never came,
    // and it showed 0% until sent.
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[UIKeyboardWillShowNotification, UIKeyboardWillHideNotification, UIApplicationWillEnterForegroundNotification,
                             RGMediaFinished, RGMediaStarted, UIApplicationDidEnterBackgroundNotification])
        [nc removeObserver:self name:name object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [self.rgDragTimer invalidate];   // (1.6.1: it keeps this screen)
    self.rgDragTimer = nil;
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    [self saveToCache];
    [self saveDraft];
    // (1.8.0: what plays goes on after leaving: the Now playing strip
    // stops it. The voice and video messages after it play on.)
    // (1.10.4: only the chat it plays from: any other chat left, or a
    // peek closed, emptied the list and the next voice never started.)
    NSArray *next = [self playablesAfterCurrent];
    if (next) [RGMedia shared].upNext = next;
}

#pragma mark - keyboard

- (void)keyboardMoves:(NSNotification *)note {
    BOOL atBottom = [self isAtBottom];
    // The box got the keyboard: the sticker panel goes (its own search box
    // keeps it, short, over the keyboard).
    BOOL showing = [note.name isEqualToString:UIKeyboardWillShowNotification];
    if (showing && self.rgStickersOpen && !self.rgStickers.searching) {
        self.rgStickersOpen = NO;
        self.rgSmiley.selected = NO;
        [self.rgStickers closed];
        [self.rgStickers removeFromSuperview];
    }
    CGRect end = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat covered = [note.name isEqualToString:UIKeyboardWillHideNotification] ? 0
        : MAX(0, self.view.bounds.size.height - end.origin.y);
    self.rgKeyboard = covered;
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:duration];
    [UIView setAnimationCurve:curve];
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    [UIView commitAnimations];
}

// 1.10.5: a bot's reply keyboard, always open over the box (like
// Telegram's in place of the keyboard): rows of buttons, scrolling past
// 3.5 rows. A tap sends the button's text; a one-time keyboard goes then.
static const CGFloat kKeyRowH = 38, kKeysTop = 8;   // (a row, the room above the first)

static UIImage *keyPressedImage(UIColor *color) {
    UIGraphicsBeginImageContext(CGSizeMake(1, 1));
    [color setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (BOOL)showsKeys {
    NSArray *rows = [self.rgBotKeys[@"rows"] isKindOfClass:[NSArray class]] ? self.rgBotKeys[@"rows"] : nil;
    if (!rows.count || self.rgInput.hidden || self.rgThread.length) return NO;
    return !([self.rgBotKeys[@"oneTime"] boolValue] && [self.rgBotKeys[@"msg"] isEqual:self.rgKeysUsed]);
}

- (CGFloat)keysHeight {
    if (![self showsKeys]) return 0;
    return MIN([self.rgBotKeys[@"rows"] count], 3.5f) * kKeyRowH + kKeysTop;
}

- (void)buildBotKeys {
    for (UIView *v in self.rgKeys.subviews) [v removeFromSuperview];
    NSArray *rows = [self.rgBotKeys[@"rows"] isKindOfClass:[NSArray class]] ? self.rgBotKeys[@"rows"] : @[];
    CGFloat w = self.rgKeys.bounds.size.width - 12;
    NSMutableArray *all = [NSMutableArray array];
    for (NSUInteger r = 0; r < rows.count; r++) {
        NSArray *row = [rows[r] isKindOfClass:[NSArray class]] ? rows[r] : @[];
        if (!row.count) continue;
        CGFloat bw = floorf((w - 4 * (row.count - 1)) / row.count);
        for (NSUInteger c = 0; c < row.count; c++) {
            NSDictionary *k = [row[c] isKindOfClass:[NSDictionary class]] ? row[c] : @{};
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(6 + c * (bw + 4), kKeysTop + r * kKeyRowH, c + 1 == row.count ? w - c * (bw + 4) : bw, kKeyRowH - 4);
            b.backgroundColor = RGColor(0xffffff, 0x2c3a48);
            b.layer.cornerRadius = 5;
            [b setBackgroundImage:keyPressedImage(RGColor(0xd5dde6, 0x3a4c5e)) forState:UIControlStateHighlighted];
            b.clipsToBounds = YES;
            RGEmojiLabel *l = [[RGEmojiLabel alloc] initWithFrame:CGRectInset(b.bounds, 6, 0)];
            l.font = [UIFont boldSystemFontOfSize:row.count > 2 ? 13 : 15];
            l.textColor = RGColor(0x1d2733, 0xe8eaed);
            l.backgroundColor = [UIColor clearColor];
            l.textAlignment = NSTextAlignmentCenter;
            l.lineBreakMode = NSLineBreakByTruncatingTail;
            l.text = [k[@"text"] isKindOfClass:[NSString class]] ? k[@"text"] : @"";
            l.userInteractionEnabled = NO;
            [b addSubview:l];
            b.tag = all.count;
            [all addObject:k];
            [b addTarget:self action:@selector(botKeyTapped:) forControlEvents:UIControlEventTouchUpInside];
            [self.rgKeys addSubview:b];
        }
    }
    self.rgKeyButtons = all;
    self.rgKeys.contentSize = CGSizeMake(self.rgKeys.bounds.size.width, rows.count * kKeyRowH + kKeysTop);
}

- (void)botKeyTapped:(UIButton *)b {
    NSDictionary *k = b.tag < (NSInteger)self.rgKeyButtons.count ? self.rgKeyButtons[b.tag] : nil;
    if (!k) return;
    if (![k[@"kind"] isEqual:@"text"]) { [self tell:RGL(@"Retrogram can't do what this button does yet.")]; return; }
    NSString *text = [k[@"text"] isKindOfClass:[NSString class]] ? k[@"text"] : @"";
    if (!text.length) return;
    // (Sent like typed text, through the outbox; what's in the box stays.)
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
        @"fields": @{ @"text": text }, @"attachments": @[] } mutableCopy];
    if ([self.rgBotKeys[@"oneTime"] boolValue]) {
        self.rgKeysUsed = self.rgBotKeys[@"msg"];
        [self layoutForKeyboard];
    }
    [self queueItem:item];
}

- (BOOL)showsSchedLink {
    return self.rgScheduledCount > 0 && !self.rgInput.hidden && !self.rgThread.length;
}

- (CGFloat)barHeight {
    return kBarHeight + (self.rgInput.preferredHeight - [RGComposeBox minHeight]) + (self.rgMode ? kStripHeight : 0) + (self.rgAttachments.count ? kAttachHeight : 0) +
        ([self showsSchedLink] ? kSchedHeight : 0) + [self keysHeight];
}

// The parts over the box, top down: scheduled, the strip, attachments.
- (void)layoutBarParts {
    CGFloat w = self.rgBar.bounds.size.width, y = 0;
    BOOL sched = [self showsSchedLink];
    self.rgSchedLink.hidden = !sched;
    if (sched) {
        self.rgSchedLink.frame = CGRectMake(0, y, w, kSchedHeight);
        NSString *t = RGPlural(self.rgScheduledCount, @"%ld scheduled message", @"%ld scheduled messages");
        [self.rgSchedLink setTitle:t forState:UIControlStateNormal];
        y += kSchedHeight;
    }
    CGFloat keys = [self keysHeight];
    self.rgKeys.hidden = !keys;
    if (keys) {
        self.rgKeys.frame = CGRectMake(0, y, w, keys);
        if (self.rgKeys.contentSize.width != w) [self buildBotKeys];
        y += keys;
    }
    if (self.rgMode) {
        self.rgStrip.frame = CGRectMake(0, y, w, kStripHeight);
        y += kStripHeight;
    }
    self.rgAttach.hidden = !self.rgAttachments.count;
    if (self.rgAttachments.count) self.rgAttach.frame = CGRectMake(0, y, w, kAttachHeight);
    // The box (1.6.0): as tall as its text, 7 pt over the bar's bottom.
    CGFloat h = self.rgInput.preferredHeight;
    CGRect f = self.rgInput.frame;
    self.rgInput.frame = CGRectMake(f.origin.x, [self barHeight] - 7 - h, f.size.width, h);
}

// The box grew or shrank (1.6.0): the bar with it, the list keeps its end
// in view.
- (void)inputResized {
    if (!self.rgBar) return;
    BOOL atBottom = [self isAtBottom];
    [UIView animateWithDuration:0.15 animations:^{
        [self layoutForKeyboard];
        if (atBottom) [self scrollToBottom:NO];
    }];
}

// RGNowPlayingHost (1.8.0): the strip goes under the pinned bar / search
// strip, and the messages below it.
- (CGFloat)nowPlayingOffset {
    return self.rgPinned.hidden && self.rgSearchStrip.hidden ? 0 : kPinnedHeight;
}

- (void)nowPlayingResized {
    BOOL atBottom = [self isAtBottom];
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    [RGNowPlaying hostMoved];
}

- (void)layoutForKeyboard {
    CGRect b = self.view.bounds;
    CGFloat bar = self.rgSelecting ? kBarHeight : [self barHeight];
    // (1.8.0: the Now playing strip under the pinned bar.)
    CGFloat top = [self nowPlayingOffset] + [RGNowPlaying height];
    if (self.rgPeek) {
        // (1.10.2) A peek: just the messages, no send bar; it scrolls, and
        // a tap (the card's) opens the chat: nothing in it takes touches.
        bar = 0;
        top = [self nowPlayingOffset];
        self.rgBar.hidden = YES;
        self.rgPinned.userInteractionEnabled = NO;
        self.rgTable.allowsSelection = NO;
        for (UIGestureRecognizer *g in self.rgTable.gestureRecognizers)
            if (g != self.rgTable.panGestureRecognizer && ([g isKindOfClass:[UITapGestureRecognizer class]] ||
                [g isKindOfClass:[UILongPressGestureRecognizer class]] || [g isKindOfClass:[UIPanGestureRecognizer class]])) g.enabled = NO;
    }
    // The sticker panel (1.1.17): in the keyboard's place, or short over
    // the keyboard while its search box is typed in.
    CGFloat panel = self.rgStickersOpen ? (self.rgStickers.searching ? [RGStickerPanel searchHeight] : [RGStickerPanel height]) : 0;
    CGFloat bottom = self.rgSelecting ? 0 : self.rgKeyboard + panel;
    if (self.rgStickersOpen) self.rgStickers.frame = CGRectMake(0, b.size.height - bottom, b.size.width, panel);
    self.rgBar.frame = CGRectMake(0, b.size.height - bottom - bar, b.size.width, bar);
    self.rgSelectBar.frame = self.rgBar.frame;
    if (!self.rgSelecting) [self layoutBarParts];
    [self placeButtons];
    [self layoutSuggestions];
    self.rgTable.frame = CGRectMake(0, top, b.size.width, b.size.height - bottom - bar - top);
}

#pragma mark - stickers and GIFs (1.1.17, the website's 1.1.0-1.1.2)

- (void)smileyTapped {
    if (self.rgStickersOpen) {
        // Back to the keyboard.
        [self.rgInput becomeFirstResponder];
        return;
    }
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) {
        [self tell:RGL(@"Stickers can't be sent while editing or forwarding.")];
        return;
    }
    // (One panel for all chats: it opens with what it showed last.)
    RGStickerPanel *panel = [RGStickerPanel shared];
    panel.chatId = self.rgChatId;
    __weak RGChatViewController *weakSelf = self;
    panel.onSend = ^(NSDictionary *fields) { [weakSelf sendPicked:fields]; };
    panel.onSearching = ^(BOOL searching) {
        RGChatViewController *me = weakSelf;
        if (!me || !me.rgStickersOpen) return;
        [UIView animateWithDuration:0.25 animations:^{ [me layoutForKeyboard]; }];
        [me scrollToBottom:NO];
    };
    self.rgStickers = panel;
    BOOL atBottom = [self isAtBottom];
    self.rgStickersOpen = YES;
    self.rgSmiley.selected = YES;
    [self.view addSubview:self.rgStickers];
    [self.rgStickers opened];
    if (self.rgInput.isFirstResponder) {
        // The keyboard goes, the panel takes its place (keyboardMoves:
        // lays it out).
        [self.rgInput resignFirstResponder];
    } else {
        CGRect f = self.rgStickers.frame;
        f.origin.y = self.view.bounds.size.height;
        self.rgStickers.frame = f;
        [UIView animateWithDuration:0.25 animations:^{
            [self layoutForKeyboard];
            if (atBottom) [self scrollToBottom:NO];
        }];
    }
}

- (void)closeStickers:(BOOL)animated {
    if (!self.rgStickersOpen) return;
    [self.rgStickers endSearch];
    self.rgStickersOpen = NO;
    self.rgSmiley.selected = NO;
    RGStickerPanel *panel = self.rgStickers;
    [panel closed];
    void (^moves)(void) = ^{
        CGRect f = panel.frame;
        f.origin.y = self.view.bounds.size.height;
        panel.frame = f;
        [self layoutForKeyboard];
    };
    if (!animated) { moves(); [panel removeFromSuperview]; return; }
    [UIView animateWithDuration:0.25 animations:moves completion:^(BOOL done) {
        if (!self.rgStickersOpen) [panel removeFromSuperview];
    }];
}

// Sends what the panel or a pack picked (fields: sticker / gif / inline),
// answered like /send.
// A sticker or GIF (1.3.0: queued like a message). _item: the panel's
// item, so it shows as itself while it waits.
- (void)sendPicked:(NSDictionary *)picked {
    NSMutableDictionary *fields = [picked mutableCopy];
    NSDictionary *shown = [fields[@"_item"] isKindOfClass:[NSDictionary class]] ? fields[@"_item"] : nil;
    [fields removeObjectForKey:@"_item"];
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/sticker", @"fields": fields } mutableCopy];
    CGFloat w = [shown[@"w"] floatValue], h = [shown[@"h"] floatValue];
    if (w < 1 || h < 1) w = h = 512;
    if ([shown[@"kind"] isEqual:@"gif"] && [shown[@"preview"] length]) {
        CGFloat scale = MIN(1, 230 / w);
        item[@"show"] = @{ @"photo": @{ @"w": @(roundf(w * scale)), @"h": @(roundf(h * scale)), @"src": shown[@"preview"],
            @"full": shown[@"preview"], @"cached": @YES, @"label": @"GIF" } };
    } else if ([shown[@"src"] length]) {
        CGFloat scale = MIN(150 / w, 150 / h);
        item[@"show"] = @{ @"sticker": @{ @"w": @(roundf(w * scale)), @"h": @(roundf(h * scale)), @"still": shown[@"src"],
            @"anim": @"", @"emoji": shown[@"emoji"] ?: @"" } };
    }
    [self queueItem:item];
}

- (void)messageCell:(RGMessageCell *)cell openPack:(NSString *)set {
    __weak RGChatViewController *weakSelf = self;
    BOOL canSend = !self.rgInput.hidden && ![self.rgMode isEqualToString:@"edit"] && ![self.rgMode isEqualToString:@"forward"];
    [self.rgInput resignFirstResponder];
    [RGStickerPack showSet:set in:self.navigationController.view ?: self.view
        send:canSend ? ^(NSDictionary *fields) { [weakSelf sendPicked:fields]; } : nil];
}

#pragma mark - loading

- (void)poll {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    if (self.rgTable.isDragging || self.rgTable.isDecelerating) return; // a reload would stop the scroll
    [self load:NO];
}

- (void)refresh {
    [self load:YES];
}

- (NSString *)sinceQuery {
    // Once older messages are loaded, ask for everything from the oldest
    // shown, so a refresh keeps them.
    // 0.5.6: only the newest kWindow; older ones stay as loaded (merge:).
    static const NSUInteger kWindow = 100;
    NSArray *ms = self.rgMessages;
    if (ms.count <= kWindow) return @"";
    for (NSUInteger i = ms.count - kWindow; i < ms.count; i++) {
        if ([ms[i][@"id"] longLongValue]) return [NSString stringWithFormat:@"since=%@", ms[i][@"id"]];
    }
    return @"";
}

- (void)load:(BOOL)force {
    if (self.rgFetching || self.rgSending || self.rgLoadingOlder) return;
    // (While the outbox sends here, its answer brings the list: a poll
    // meanwhile showed the message twice, sent and still waiting.)
    if (self.rgLoaded && [[RGOutbox shared] isSendingIn:self.rgChatId]) return;
    if (self.rgAround || self.rgLoadingAround) return;   // (not live there)
    self.rgFetching = YES;
    // (Only when it takes a moment: a load failing at once doesn't flash it.)
    if (self.rgNetStale) [self performSelector:@selector(showUpdating) withObject:nil afterDelay:0.4];
    NSMutableArray *query = [NSMutableArray array];
    NSString *since = [self sinceQuery];
    if (since.length) [query addObject:since]; else [query addObject:@"n=100"];
    if (!force && self.rgVersion) [query addObject:[@"v=" stringByAppendingString:self.rgVersion]];
    NSString *path = [self path:query.count ? [@"?" stringByAppendingString:[query componentsJoinedByString:@"&"]] : @""];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgFetching = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showUpdating) object:nil];
        if (status == 0) {
            self.rgNetStale = self.rgNetOffline = YES;
            [self setNetText:RGL(@"Waiting for network...")];
        } else if (status == 204 || [json isKindOfClass:[NSDictionary class]]) {
            self.rgNetStale = self.rgNetOffline = NO;
            [self setNetText:nil];
        } else if (!self.rgNetOffline) {
            [self setNetText:nil];
        }
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate sessionLost];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgLoaded && error) {
                [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            }
            return;
        }
        // (A page around a message came meanwhile: it isn't replaced.)
        if (self.rgAround || self.rgLoadingAround) return;
        // (1.4.4: no messages and no version: Telegram didn't give them
        // this time. Nothing shown yet: the loader stays, asked again.)
        NSArray *got = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
        if (!got.count && ![json[@"version"] isKindOfClass:[NSString class]] && !self.rgMessages.count && self.rgSkeleton) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (self.view.window) [self load:YES];
            });
            return;
        }
        [self apply:json];
    }];
}

// A full answer (chat + messages): replaces the list.
// The send bar, or why there's none: a Join / Mute / Unmute button or a
// line of text. From an answer, or the list's row (0.5.6: so a channel
// opens with its Mute bar, not a box that changes).
- (void)showBar:(NSDictionary *)json {
    NSString *block = [json[@"block"] isKindOfClass:[NSString class]] ? json[@"block"] : nil;
    self.rgJoin = block && [json[@"join"] boolValue];
    self.rgMuteBar = block && [json[@"mute"] boolValue];
    self.rgMuted = [json[@"muted"] boolValue];
    BOOL button = self.rgJoin || self.rgMuteBar;
    self.rgBlock.text = block;
    self.rgBlock.hidden = !block || button;
    self.rgBarButton.hidden = !button;
    if (button) [self.rgBarButton setTitle:self.rgJoin ? RGL(@"Join") : (self.rgMuted ? RGL(@"Unmute") : RGL(@"Mute")) forState:UIControlStateNormal];
    self.rgLimits = [json[@"limits"] isKindOfClass:[NSArray class]] ? json[@"limits"] : @[];
    self.rgInput.hidden = self.rgSend.hidden = self.rgAttachButton.hidden = !!block;
    // (1.18.1: no stickers or GIFs where they can't be sent.)
    self.rgSmiley.hidden = block || ![self may:@"stickers"];
    if (self.rgSmiley.hidden && self.rgStickersOpen) [self closeStickers:YES];
    // (The box takes the smiley's room when it's gone.)
    if (!block) {
        CGRect f = self.rgInput.frame;
        CGFloat right = CGRectGetMinX(self.rgSmiley.hidden ? self.rgSend.frame : self.rgSmiley.frame) - 4;
        if (right - f.origin.x > 40) f.size.width = right - f.origin.x;
        self.rgInput.frame = f;
    }
    if (block) [self.rgInput resignFirstResponder];
    self.rgSendLook = nil;
    [self updateSendLook];
}

// 1.18.1: what a restricted member (or the group's rules) allows: the
// options for the rest are left out, as in Telegram.
- (BOOL)may:(NSString *)kind { return ![self.rgLimits containsObject:kind]; }
- (BOOL)mayRecord { return [self may:@"voice"] || [self may:@"notes"]; }
- (BOOL)recordsVideo {
    if (![self may:@"notes"]) return NO;
    if (![self may:@"voice"]) return YES;
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"RGRecordVideo"];
}
// Telegram's sentence for what can't go, or nil.
- (NSString *)notAllowed:(NSString *)kind {
    if ([self may:kind]) return nil;
    NSDictionary *words = @{ @"photos": RGL(@"Sending photos is not allowed in this group"), @"videos": RGL(@"Sending videos is not allowed in this group"),
        @"files": RGL(@"Sending files is not allowed in this group"), @"voice": RGL(@"Sending voice messages is not allowed in this group"),
        @"notes": RGL(@"Sending video messages is not allowed in this group") };
    return words[kind];
}

// An answer's messages over what's loaded: from the answer's oldest message
// on, the answer is right (new, edited, deleted); older loaded messages
// stay when they reach it (0.5.6: refreshes only cover the newest ones, so
// older batches aren't cut off again, which kept jumps to old messages
// from ever arriving). With a gap between them, only the answer.
- (NSArray *)merge:(NSArray *)answer hasOlder:(BOOL *)hasOlder {
    if (!answer.count || !self.rgMessages.count) return answer;
    long long oldest = [answer[0][@"id"] longLongValue];
    NSMutableArray *keep = [NSMutableArray array];
    BOOL reaches = NO;
    for (NSDictionary *m in self.rgMessages) {
        long long mid = [m[@"id"] longLongValue];
        if (!mid) continue;   // (sending)
        if (mid < oldest) [keep addObject:m]; else { reaches = YES; break; }
    }
    if (!reaches || !keep.count) return answer;
    *hasOlder = self.rgHasOlder;   // (what we knew about the older ones)
    return [keep arrayByAddingObjectsFromArray:answer];
}

- (void)apply:(NSDictionary *)json {
    BOOL first = !self.rgLoaded;
    if (json[@"polls"]) self.rgPolls = [json[@"polls"] boolValue];
    if (json[@"channel"]) self.rgChannel = [json[@"channel"] boolValue];
    // The server's first answer (kept ones have no version) decides where
    // the chat opens: at the "Unread messages" line, the post atop its
    // comments, or the bottom. The line then stays put while it's open.
    // (0.7.5: the list's row already says where the line is, and a search
    // result which message: then the kept answer is placed at once.)
    BOOL fromServer = json[@"version"] != nil;
    BOOL place = !self.rgPlaced && (fromServer || self.rgUnreadAfter || self.rgOpenAt);
    if (place) {
        // (1.8.0: rgPlaced is taken only when these rows show: a kept
        // answer overtaken by the server's before it showed took it, and
        // the chat opened at the bottom instead of the line / message.)
        if (fromServer && !self.rgUnreadAfter) self.rgUnreadAfter = [json[@"lastRead"] longLongValue];
        // (1.8.0) Nothing unread: what's here now is read (only newer
        // messages count on the ↓ button).
        if (fromServer && !self.rgUnreadAfter) {
            NSArray *ms = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
            for (NSDictionary *m in ms) self.rgReadFloor = MAX(self.rgReadFloor, [m[@"id"] longLongValue]);
        }
    }
    NSArray *root = [json[@"root"] isKindOfClass:[NSArray class]] ? json[@"root"] : nil;
    if (root.count) {
        self.rgRoot = root;
        self.rgRootIds = [NSSet setWithArray:[root valueForKey:@"id"]];
    }
    // (1.14.1) The post's reactions (the channel post's) come with every
    // answer, also polls that don't bring the post itself.
    NSArray *rootReactions = [json[@"rootReactions"] isKindOfClass:[NSArray class]] ? json[@"rootReactions"] : nil;
    if (rootReactions && self.rgRoot.count && !root.count) {
        NSMutableArray *r = [self.rgRoot mutableCopy];
        NSMutableDictionary *last = [[r lastObject] mutableCopy];
        last[@"reactions"] = rootReactions;
        r[r.count - 1] = last;
        self.rgRoot = r;
    }
    // (1.14.1) A post with more than a page of comments opens at the post
    // and the first ones (like the website); newer ones load while
    // scrolling down, live once the newest are there.
    if (fromServer && [json[@"hasNewer"] boolValue]) self.rgAround = YES;
    // (1.10.4: for 8 s after we lowered a count here, Telegram's lagging
    // one doesn't bring the button back.)
    BOOL held = [NSDate timeIntervalSinceReferenceDate] < self.rgCountsHeldUntil;
    if (json[@"mentions"]) [self setUnread:held ? MIN([json[@"mentions"] integerValue], self.rgMentionsLeft) : [json[@"mentions"] integerValue] on:self.rgMentionButton];
    if (json[@"reactions"]) [self setUnread:held ? MIN([json[@"reactions"] integerValue], self.rgReactionsLeft) : [json[@"reactions"] integerValue] on:self.rgReactionButton];
    BOOL atBottom = first || [self isAtBottom];
    NSTimeInterval began = [NSDate timeIntervalSinceReferenceDate];
    self.rgLoaded = YES;
    self.rgLastAnswer = json;
    // Kept on disk now and then while open (the app may be closed here).
    if (json[@"version"] && [NSDate timeIntervalSinceReferenceDate] - self.rgSavedAt > 30) {
        self.rgSavedAt = [NSDate timeIntervalSinceReferenceDate];
        [self performSelector:@selector(saveToCache) withObject:nil afterDelay:0];
    }
    self.rgVersion = [json[@"version"] isKindOfClass:[NSString class]] ? json[@"version"] : nil;
    if (json[@"premium"]) rgPremium = [json[@"premium"] boolValue];   // (none: asked in full again, 1.4.4)
    if ([json[@"title"] isKindOfClass:[NSString class]]) self.rgTitleLabel.text = json[@"title"];
    if (json[@"saved"]) self.rgSaved = [json[@"saved"] boolValue];
    if ([json[@"color"] isKindOfClass:[NSNumber class]]) self.rgColor = [json[@"color"] integerValue];
    if ([json[@"photo"] isKindOfClass:[NSString class]]) self.rgPhotoURL = json[@"photo"];
    [self showHeaderAvatar];
    self.rgServerStatus = [json[@"status"] isKindOfClass:[NSString class]] ? json[@"status"] : @"";
    [self showStatus];
    self.rgGroup = [json[@"group"] boolValue];

    [self showBar:json];
    if (json[@"scheduled"] && [json[@"scheduled"] integerValue] != self.rgScheduledCount) {
        BOOL atBottomNow = [self isAtBottom];
        self.rgScheduledCount = [json[@"scheduled"] integerValue];
        [self layoutForKeyboard];
        if (atBottomNow) [self scrollToBottom:NO];
    }
    // 1.10.5: a bot's reply keyboard (its link over the box).
    NSDictionary *keyboard = [json[@"keyboard"] isKindOfClass:[NSDictionary class]] ? json[@"keyboard"] : nil;
    if (json[@"messages"] && !(keyboard == self.rgBotKeys || [keyboard isEqual:self.rgBotKeys])) {
        BOOL atBottomNow = [self isAtBottom];
        self.rgBotKeys = keyboard;
        [self buildBotKeys];
        [self layoutForKeyboard];
        if (atBottomNow) [self scrollToBottom:NO];
    }
    if (fromServer) [self applyDraft:json];

    NSDictionary *pin = [json[@"pinned"] isKindOfClass:[NSDictionary class]] ? json[@"pinned"] : nil;
    BOOL pinChanged = (pin == nil) != self.rgPinned.hidden;
    self.rgPinned.hidden = !pin;
    if (pinChanged && self.navigationController.topViewController == self) [RGNowPlaying hostMoved];
    // 1.2.0: every pin (newest first); the one shown stays shown when
    // it's still pinned.
    NSArray *pins = [json[@"pins"] isKindOfClass:[NSArray class]] && [json[@"pins"] count] ? json[@"pins"] : (pin ? @[pin] : @[]);
    long long shownId = self.rgPinnedId;
    self.rgPins = pins;
    NSInteger keep = 0;
    for (NSUInteger i = 0; i < pins.count; i++) if ([pins[i][@"id"] longLongValue] == shownId) keep = i;
    [self showPin:keep];
    if (pinChanged) {
        // (1.4.2: the banner coming or going changes the list's height; at
        // the bottom it stays there, else the chat opened a little above
        // the last message and snapped down at the next answer.)
        BOOL atBottomNow = [self isAtBottom];
        [self layoutForKeyboard];
        if (atBottomNow) [self scrollToBottom:NO];
    }

    NSArray *answer = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
    BOOL hasOlder = [json[@"hasOlder"] boolValue];
    NSArray *messages = [self merge:answer hasOlder:&hasOlder];
    self.rgHasOlder = hasOlder;
    [self matchSent:messages];
    [[RGOutbox shared] useSentFiles:messages chat:self.rgChatId];   // (1.3.1)
    [self showMessages:messages anchored:NO then:^(BOOL shown) {
        if (!shown) return;
        BOOL placeNow = place && !self.rgPlaced;
        if (placeNow) self.rgPlaced = YES;
        // (What's on screen now counts as read, 1.4.4, also kept offline.)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(readVisible) object:nil];
        [self performSelector:@selector(readVisible) withObject:nil afterDelay:0.5];
        // The middle loader goes only now, with the rows there (0.7.5): it
        // went with the answer, while the rows were still being measured,
        // and the empty list's "older messages" loader at the top looked
        // like it jumping up.
        // (Opening at a message older than these: it stays while older
        // batches load, until jumpTo finds it.)
        BOOL waiting = placeNow && self.rgOpenAt && [self rowOf:self.rgOpenAt] == NSNotFound;
        // 1.1.18: the unread line is older than these (100+ unread): the
        // messages around it, behind the loader, then newer ones while
        // scrolling down.
        long long oldestId = 0;
        for (NSDictionary *m in self.rgMessages) if ([m[@"id"] longLongValue]) { oldestId = [m[@"id"] longLongValue]; break; }
        BOOL farUnread = placeNow && !self.rgOpenAt && self.rgUnreadAfter && self.rgHasOlder && ![self isComments] &&
            oldestId > self.rgUnreadAfter && ![self hasUnreadLine];
        if (farUnread) {
            if (!self.rgSkeleton) {
                UIView *skeleton = [self loadingView:self.rgTable.frame];
                [self.view insertSubview:skeleton aboveSubview:self.rgTable];
                self.rgSkeleton = skeleton;
            }
            self.rgAroundUnread = YES;
            [self loadAround:self.rgUnreadAfter];
            return;
        }
        if (self.rgSkeleton && !waiting) [self dropSkeleton];
        [self showOlderLoader];
        if (placeNow && self.rgOpenAt) {
            // A search result / link: at that message, no scrolling there.
            long long at = self.rgOpenAt;
            self.rgOpenAt = 0;
            self.rgPlacedAt = [NSDate timeIntervalSinceReferenceDate];
            [self jumpTo:at animated:NO];
            [self updateJump];
            return;
        }
        if (placeNow && [self openAtPlace]) {
            self.rgPlacedAt = [NSDate timeIntervalSinceReferenceDate];
            [self updateJump];
            return;
        }
        if (self.rgWantBottom) {   // (↓ from a page around a message)
            self.rgWantBottom = NO;
            [self scrollToBottom:NO];
            [self updateJump];
            return;
        }
        // (Not under a finger: following the bottom would fight it.)
        // (1.8.0: not when the chat was placed since this answer came: it
        // was "at the bottom" from before, and pulled the chat down from
        // the unread line or a message, reading everything.)
        if (atBottom && self.rgPlacedAt < began && !self.rgTable.isDragging && !self.rgTable.isDecelerating) [self scrollToBottom:NO];
        [self updateJump];
    }];
}

- (BOOL)hasUnreadLine {
    for (NSDictionary *r in self.rgRows) if ([r[@"unread"] boolValue]) return YES;
    return NO;
}

// Where a chat opens (0.7.5): the "Unread messages" line near the top,
// or a post's comments from the post. NO: at the bottom as usual.
- (BOOL)openAtPlace {
    NSUInteger row = NSNotFound;
    for (NSUInteger i = 0; i < self.rgRows.count; i++) {
        if ([self.rgRows[i][@"unread"] boolValue]) { row = i; break; }
    }
    if (row == NSNotFound && [self isComments] && self.rgRoot.count && !self.rgHasOlder) row = 0;
    if (row == NSNotFound) return NO;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    return YES;
}

- (void)showMessages:(NSArray *)messages {
    [self showMessages:messages anchored:NO then:nil];
}

// Rows for the messages. Measuring (CoreText) happens in the background
// when there's more than a little of it (0.5.6: it froze the screen while
// a batch loaded); `then` runs once the table shows them (shown YES). A
// newer call meanwhile wins: this one's rows are dropped (shown NO).
// anchored: what's on screen stays put (rows were added above).
- (void)showMessages:(NSArray *)messages anchored:(BOOL)anchored then:(void (^)(BOOL shown))then {
    messages = [self withPendingReactions:messages];
    messages = [RGChatViewController withBigEmoji:messages];
    messages = [self withQueued:messages];
    NSInteger seq = ++self.rgPrepSeq;
    NSMutableArray *rows = [self rowsFor:messages];
    CGFloat width = self.rgTable.bounds.size.width;
    NSUInteger todo = 0;
    for (NSDictionary *r in rows) if (!r[@"height"] || [r[@"width"] floatValue] != width) todo++;
    void (^put)(void) = ^{
        // (Nothing shown yet: these go in anyway, the newer list follows.)
        if (seq != self.rgPrepSeq && self.rgRows.count) {
            if (then) then(NO);
            return;
        }
        UITableView *t = self.rgTable;
        CGFloat heightBefore = t.contentSize.height, offset = t.contentOffset.y;
        self.rgMessages = messages;
        BOOL kept = [self swapRows:rows];
        [self countJump];
        if (anchored && !kept && !self.rgBottomAfterSend && [NSDate timeIntervalSinceReferenceDate] >= self.rgStickUntil) {
            [t layoutIfNeeded];
            t.contentOffset = CGPointMake(0, offset + t.contentSize.height - heightBefore);
        }
        // (Upload progress redraws the list at once, and each redraw kept
        // the rows in place, stopping the scroll midway: for 2 s after
        // sending, every list shown stays at the bottom.)
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.rgBottomAfterSend) {
            self.rgBottomAfterSend = NO;
            self.rgStickUntil = now + 2;
            [self scrollToBottom:YES];
        } else if (now < self.rgStickUntil && !t.isDragging) {
            [self scrollToBottom:NO];
        }
        if (then) then(YES);
        [self performSelector:@selector(markSeen) withObject:nil afterDelay:0.3];
    };
    // The list moving: after it settles (whenSettled), not in between.
    void (^show)(void) = ^{
        if ([self isMoving]) [self whenSettled:put];
        else put();
    };
    if (todo <= 4) {
        for (NSMutableDictionary *r in rows) [RGMessageCell prepare:r width:width];
        show();
        return;
    }
    // (1.4.4) Rows measured by any run go into a pool the next runs take
    // from, and a run that a newer list overtook stops (unless nothing is
    // shown yet): a topic whose list changed every 10 s, with rows slow to
    // measure, threw every finished run away and never showed anything.
    NSMutableDictionary *pool = self.rgMeasured;
    BOOL empty = !self.rgRows.count;
    __weak RGChatViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        for (NSUInteger i = 0; i < rows.count; i++) {
            if (!empty && seq != weakSelf.rgPrepSeq) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (then) then(NO); });
                return;
            }
            NSMutableDictionary *r = rows[i];
            if (r[@"height"] && [r[@"width"] floatValue] == width) continue;
            id key = [RGChatViewController poolKey:r];
            NSMutableDictionary *had = nil;
            if (key) @synchronized (pool) { had = pool[key]; }
            if (had && [RGChatViewController row:had sameAs:r] && [had[@"width"] floatValue] == width) {
                rows[i] = had;
                continue;
            }
            [RGMessageCell prepare:r width:width];
            if (key) @synchronized (pool) {
                pool[key] = r;
                if (pool.count > 600) [pool removeAllObjects];
            }
        }
        dispatch_async(dispatch_get_main_queue(), show);
    });
}

// (1.5.0) A message that is one animated emoji shows like a sticker: big,
// playing once (`once`; a tap plays it again), unless Settings say small.
// Its text stays (quotes and the menu say the emoji).
+ (NSArray *)withBigEmoji:(NSArray *)messages {
    if ([RGTheme smallEmoji]) return messages;
    NSMutableArray *out = nil;
    for (NSUInteger i = 0; i < messages.count; i++) {
        NSDictionary *m = messages[i];
        if (![m isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *a = [m[@"animoji"] isKindOfClass:[NSDictionary class]] ? m[@"animoji"] : nil;
        if (!a || [m[@"sticker"] isKindOfClass:[NSDictionary class]] || ![a[@"still"] isKindOfClass:[NSString class]]) continue;
        if (!out) out = [messages mutableCopy];
        NSMutableDictionary *c = [m mutableCopy];
        NSMutableDictionary *st = [a mutableCopy];
        st[@"once"] = @YES;
        c[@"sticker"] = st;
        out[i] = c;
    }
    return out ?: messages;
}

+ (id)poolKey:(NSDictionary *)r {
    if (![r[@"kind"] isEqualToString:@"msg"]) return nil;
    return r[@"msg"][@"uid"] ?: r[@"msg"][@"id"];
}

// The same message in the same place in its group (reuseRows:' test).
+ (BOOL)row:(NSDictionary *)o sameAs:(NSDictionary *)r {
    if (![o[@"kind"] isEqualToString:r[@"kind"]]) return NO;
    if (![o[@"first"] isEqual:r[@"first"]] || ![o[@"last"] isEqual:r[@"last"]] ||
        ![o[@"name"] isEqual:r[@"name"]] || ![o[@"avatar"] isEqual:r[@"avatar"]]) return NO;
    return o[@"msg"] == r[@"msg"] || [o[@"msg"] isEqual:r[@"msg"]];
}

// Row changes held while the list moves run once it settles: when the
// coasting ends, the finger lets go, or a drag slows down.
- (void)whenSettled:(void (^)(void))block {
    if (!self.rgSettled) self.rgSettled = [NSMutableArray array];
    [self.rgSettled addObject:[block copy]];
}

// Moving: the list moved within the last 150 ms, or is coasting. (iOS 6
// says it stopped coasting while the slow end of it is still on screen,
// so the moves themselves are what counts, 0.5.7.)
- (BOOL)isMoving {
    return self.rgScrolling || self.rgTable.isDecelerating;
}

#pragma mark - floating date (1.10.3)

// While the user scrolls: the day of the topmost message, under the
// header (the table starts below the pinned / Now playing strips), unless
// that day's own line is in view. It goes 1.2 s after the scrolling.
- (void)updateFloatDate {
    UITableView *t = self.rgTable;
    CGFloat top = t.contentOffset.y + t.contentInset.top;
    NSIndexPath *first = nil;
    for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
        if (CGRectGetMaxY([t rectForRowAtIndexPath:p]) > top + 4) { first = p; break; }
    }
    NSInteger dayRow = NSNotFound;
    if (first) {
        for (NSInteger i = MIN(first.row, (NSInteger)self.rgRows.count - 1); i >= 0; i--) {
            if ([self.rgRows[i][@"kind"] isEqual:@"day"]) { dayRow = i; break; }
        }
    }
    BOOL show = dayRow != NSNotFound && [t rectForRowAtIndexPath:[NSIndexPath indexPathForRow:dayRow inSection:0]].origin.y < top - 2;
    if (!show) { [self hideFloatDate:YES]; return; }
    UIButton *b = self.rgFloatDate;
    NSString *text = self.rgRows[dayRow][@"text"];
    if (![[b titleForState:UIControlStateNormal] isEqualToString:text]) {
        [b setTitle:text forState:UIControlStateNormal];
        [b sizeToFit];
    }
    self.rgFloatRow = dayRow;
    CGRect f = b.frame;
    f.origin = CGPointMake(roundf((self.view.bounds.size.width - f.size.width) / 2), t.frame.origin.y + 6);
    b.frame = f;
    b.userInteractionEnabled = !self.rgPeek;
    if (b.hidden || b.alpha < 1) {
        b.hidden = NO;
        [UIView animateWithDuration:0.15 animations:^{ b.alpha = 1; }];
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fadeFloatDate) object:nil];
    [self performSelector:@selector(fadeFloatDate) withObject:nil afterDelay:1.2 inModes:@[NSRunLoopCommonModes]];
}

- (void)fadeFloatDate {
    UITableView *t = self.rgTable;
    if (t.isDragging || t.isDecelerating) {   // (still moving: later)
        [self performSelector:@selector(fadeFloatDate) withObject:nil afterDelay:0.6 inModes:@[NSRunLoopCommonModes]];
        return;
    }
    [self hideFloatDate:NO];
}

- (void)hideFloatDate:(BOOL)now {
    UIButton *b = self.rgFloatDate;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fadeFloatDate) object:nil];
    if (b.hidden) return;
    if (now) { b.alpha = 0; b.hidden = YES; return; }
    [UIView animateWithDuration:0.3 animations:^{ b.alpha = 0; } completion:^(BOOL done) { if (b.alpha == 0) b.hidden = YES; }];
}

// A tap: to the day's first messages. The loaded day line when it really
// starts the day (a day before it is loaded, or nothing older); else the
// server finds the day's first message (the whole chat only), opened
// around it; else (a thread, or the chat's first day) the oldest loaded.
- (void)floatDateTapped {
    NSInteger row = self.rgFloatRow;
    if (row == NSNotFound || row >= (NSInteger)self.rgRows.count) return;
    NSDictionary *day = self.rgRows[row];
    [self hideFloatDate:NO];
    BOOL starts = !self.rgHasOlder;
    for (NSInteger i = 0; i < row && !starts; i++) if (self.rgRows[i][@"msg"]) starts = YES;
    if (starts || self.rgThread.length || !day[@"date"]) {
        [self scrollToDayRow:row];
        return;
    }
    NSDate *start = nil;
    NSTimeInterval length = 0;
    [[NSCalendar currentCalendar] rangeOfUnit:NSDayCalendarUnit startDate:&start interval:&length
        forDate:[NSDate dateWithTimeIntervalSince1970:[day[@"date"] doubleValue]]];
    long long from = (long long)[start timeIntervalSince1970];
    NSString *sub = [NSString stringWithFormat:@"/day?start=%lld&end=%lld", from, from + (long long)length];
    [[RGAPI shared] get:[self path:sub] done:^(NSInteger status, id json, NSString *error) {
        long long first = [json isKindOfClass:[NSDictionary class]] ? [json[@"id"] longLongValue] : 0;
        NSInteger now = [self.rgRows indexOfObject:day];
        if (!first) {
            if (now != NSNotFound) [self scrollToDayRow:now];
            return;
        }
        self.rgDayTarget = first;
        [self jumpTo:first];
    }];
}

// The day line at the top of the list.
- (void)scrollToDayRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.rgRows.count) return;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
}

- (void)scrollQuiet {
    self.rgScrolling = NO;
    [self runSettled];
    [self markSeen];
    [self readVisible];
}

// Read (1.4.4): up to the newest message on screen, once the list is
// still. The chat list shows it at once (RGChatRead), and the server is
// told through the outbox (also later, when it was read offline).
- (void)readVisible {
    if (self.rgPeek) return;   // (1.10.2: a peek reads nothing)
    if (!self.rgRows.count || self.rgSkeleton || !self.view.window) return;
    long long top = 0;
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)self.rgRows.count) continue;
        top = MAX(top, [self.rgRows[p.row][@"readId"] longLongValue]);
        NSDictionary *m = self.rgRows[p.row][@"msg"];
        if (![m isKindOfClass:[NSDictionary class]] || m[@"uid"] || [m[@"state"] isEqual:@"sending"]) continue;
        NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
        for (NSNumber *n in ids) top = MAX(top, [n longLongValue]);
    }
    if (top <= MAX(self.rgUnreadAfter, self.rgReadTop)) { [self countJump]; return; }
    self.rgReadTop = top;
    [self countJump];
    long long newest = 0;
    for (NSDictionary *m in self.rgMessages) if (!m[@"uid"]) newest = MAX(newest, [m[@"id"] longLongValue]);
    NSInteger left = [self unreadBelow];
    [[RGOutbox shared] read:self.rgChatId thread:self.rgThread upTo:top];
    [[NSNotificationCenter defaultCenter] postNotificationName:RGChatRead object:nil userInfo:@{
        @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"upTo": @(top), @"left": @(left), @"newest": @(newest) }];
}

// The ↓ button's count (1.8.0): messages from others after the read point
// (what the chat had read, or the newest one seen here since).
// Messages from others in (after, upTo], or after `after` when upTo is 0.
- (NSInteger)incomingAfter:(long long)after upTo:(long long)upTo {
    NSInteger n = 0;
    for (NSDictionary *m in self.rgMessages) {
        long long mid = [m[@"id"] longLongValue];
        if (m[@"uid"] || !mid || [m[@"out"] boolValue]) continue;   // (service messages count: Telegram's count has them)
        // (An album is one row but several messages, as Telegram counts.)
        NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] && [m[@"ids"] count] ? m[@"ids"] : @[@(mid)];
        for (NSNumber *one in ids) {
            long long i = [one longLongValue];
            if (i > after && (!upTo || i <= upTo)) n++;
        }
    }
    return n;
}

// Unread below the read point. A page that doesn't reach the newest
// messages (around the unread line) can't count them: Telegram's count at
// opening, less what was read here since.
- (NSInteger)unreadBelow {
    long long read = MAX(MAX(self.rgUnreadAfter, self.rgReadFloor), self.rgReadTop);
    if (!self.rgUnreadAfter && !self.rgReadFloor) return 0;   // (not known yet)
    if (self.rgAround && self.rgUnreadAfter)
        return MAX(0, self.rgUnreadAtOpen - [self incomingAfter:self.rgUnreadAfter upTo:read]);
    return [self incomingAfter:read upTo:0];
}

- (void)countJump {
    NSInteger n = [self unreadBelow];
    UIView *badge = [self.rgJump viewWithTag:8];
    badge.hidden = n <= 0;
    if (n <= 0) return;
    UILabel *count = (UILabel *)[badge viewWithTag:9];
    count.text = n > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)n];
    CGFloat w = MAX(20, ceilf([count.text sizeWithFont:count.font].width) + 10);
    badge.frame = CGRectMake(roundf((42 - w) / 2), -9, w, 20);
    count.frame = badge.bounds;
}

- (void)runSettled {
    if (!self.rgSettled.count || [self isMoving]) return;
    NSArray *blocks = self.rgSettled;
    self.rgSettled = nil;
    for (void (^b)(void) in blocks) b();
}


// The table to the new rows without reloading it (0.5.7): rows kept from
// before are the same objects (reuseRows:), so the unchanged ones at the
// top and at the bottom stay, and only the part between is replaced, with
// no animation. A scroll going on carries on (a reloadData interrupted it,
// and waiting for it to stop showed new messages late).
// Returns YES when what's on screen was kept in place (0.7.5): rows
// added or taken away above it move the offset along, so it doesn't slide
// (a chat opened at its unread line from 30 kept messages ended up far
// above it when the answer brought 70 more on top).
- (BOOL)swapRows:(NSMutableArray *)rows {
    UITableView *t = self.rgTable;
    NSArray *old = self.rgRows;
    // (The table must hold exactly the old rows, or an update would throw.)
    if (!old.count || !rows.count || [t numberOfRowsInSection:0] != (NSInteger)old.count) {
        self.rgRows = rows;
        [t reloadData];
        return NO;
    }
    NSUInteger top = 0, bottom = 0;
    NSUInteger n = MIN(old.count, rows.count);
    while (top < n && old[top] == rows[top]) top++;
    while (bottom < n - top && old[old.count - 1 - bottom] == rows[rows.count - 1 - bottom]) bottom++;
    if (top == old.count && top == rows.count) { self.rgRows = rows; return YES; }   // nothing changed
    // A row on screen that's also in the new rows, and where it is on
    // screen. (1.1.18: only the first was tried; when it was the "Unread
    // messages" line or a date line, which are made anew each time, the
    // chat jumped up as rows came above.)
    id match = nil;
    CGFloat anchorY = 0;
    for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)old.count) continue;
        NSDictionary *r = old[p.row];
        id same = [rows indexOfObjectIdenticalTo:r] != NSNotFound ? r : nil;
        if (!same && ([r[@"kind"] isEqual:@"divider"] || [r[@"kind"] isEqual:@"day"])) {
            for (NSDictionary *n in rows)
                if ([n[@"kind"] isEqual:r[@"kind"]] && [n[@"text"] isEqual:r[@"text"]]) { same = n; break; }
        }
        if (!same) continue;
        match = same;
        anchorY = [t rectForRowAtIndexPath:p].origin.y - t.contentOffset.y;
        break;
    }
    NSMutableArray *gone = [NSMutableArray array], *added = [NSMutableArray array];
    for (NSUInteger i = top; i < old.count - bottom; i++) [gone addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    for (NSUInteger i = top; i < rows.count - bottom; i++) [added addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    // 1.10.4: the same messages, changed (a reaction, an edit): redrawn in
    // their own cells, which keep what plays in them (a new cell made a
    // playing video message stand still for a moment).
    BOOL inPlace = gone.count == added.count;
    for (NSUInteger i = top; inPlace && i < old.count - bottom; i++) {
        NSDictionary *o = old[i], *r = rows[i];
        if (![o[@"kind"] isEqual:r[@"kind"]]) inPlace = NO;
        else if ([r[@"kind"] isEqual:@"msg"]) {
            id ok = o[@"msg"][@"uid"] ?: o[@"msg"][@"id"], rk = r[@"msg"][@"uid"] ?: r[@"msg"][@"id"];
            if (!ok || ![ok isEqual:rk]) inPlace = NO;
        } else if (![o[@"text"] isEqual:r[@"text"]]) inPlace = NO;
    }
    [UIView setAnimationsEnabled:NO];
    [t beginUpdates];
    self.rgRows = rows;
    if (inPlace) {
        for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
            if (p.row < (NSInteger)top || p.row >= (NSInteger)(old.count - bottom)) continue;
            RGMessageCell *cell = (RGMessageCell *)[t cellForRowAtIndexPath:p];
            if (![cell isKindOfClass:[RGMessageCell class]]) continue;
            NSMutableDictionary *row = rows[p.row];
            [RGMessageCell prepare:row width:t.bounds.size.width];
            [cell showRow:row];
            [cell showSelecting:self.rgSelecting selected:self.rgSelecting ? [NSSet setWithArray:self.rgSelected.array] : nil animated:NO];
            if (self.rgPeek) cell.contentView.userInteractionEnabled = NO;
        }
    } else {
        if (gone.count) [t deleteRowsAtIndexPaths:gone withRowAnimation:UITableViewRowAnimationNone];
        if (added.count) [t insertRowsAtIndexPaths:added withRowAnimation:UITableViewRowAnimationNone];
    }
    [t endUpdates];
    [UIView setAnimationsEnabled:YES];
    NSUInteger now = match ? [rows indexOfObjectIdenticalTo:match] : NSNotFound;
    if (now == NSNotFound) return NO;
    CGFloat y = [t rectForRowAtIndexPath:[NSIndexPath indexPathForRow:now inSection:0]].origin.y - anchorY;
    y = MAX(-t.contentInset.top, MIN(y, t.contentSize.height + t.contentInset.bottom - t.bounds.size.height));
    if (fabsf(y - t.contentOffset.y) > 0.5f) t.contentOffset = CGPointMake(0, y);
    return YES;
}

// Messages to rows: a date line where the day changes, groups (same sender,
// both normal messages, same day, < 15 min apart), names in groups.
// Albums (0.3.1): consecutive messages with the same `album` become one
// message for the rows: the first's sender, the last's time / ticks /
// state, the caption of whichever item has one, and albumItems = the
// items' photos (each with its message id, for later releases).
+ (NSArray *)mergeAlbums:(NSArray *)messages {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:messages.count];
    NSUInteger i = 0;
    while (i < messages.count) {
        NSDictionary *m = messages[i];
        NSString *album = [m[@"album"] isKindOfClass:[NSString class]] ? m[@"album"] : @"";
        NSUInteger j = i + 1;
        if (album.length) {
            while (j < messages.count && [messages[j][@"album"] isEqual:album]) j++;
        }
        if (j - i < 2) { [out addObject:m]; i = j; continue; }
        NSArray *items = [messages subarrayWithRange:NSMakeRange(i, j - i)];
        NSMutableDictionary *merged = [[items lastObject] mutableCopy];
        merged[@"sender"] = m[@"sender"] ?: @"";
        merged[@"senderId"] = m[@"senderId"] ?: @0;
        if (m[@"senderColor"]) merged[@"senderColor"] = m[@"senderColor"];
        if (m[@"senderPhoto"]) merged[@"senderPhoto"] = m[@"senderPhoto"];
        merged[@"photo"] = m[@"photo"];
        NSString *caption = @"";
        NSMutableArray *photos = [NSMutableArray array];
        for (NSDictionary *item in items) {
            if (!caption.length && [item[@"text"] length]) caption = item[@"text"];
            if ([item[@"photo"] isKindOfClass:[NSDictionary class]]) [photos addObject:item[@"photo"]];
        }
        merged[@"text"] = caption;
        merged[@"albumItems"] = photos;
        if (!photos.count) {
            // (1.12.0) A group of files / music: one bubble of rows.
            NSMutableArray *files = [NSMutableArray array];
            for (NSDictionary *item in items) if ([item[@"media"] isKindOfClass:[NSDictionary class]]) [files addObject:item[@"media"]];
            [merged removeObjectForKey:@"albumItems"];
            if (files.count > 1) merged[@"fileItems"] = files;
            // (Its caption's formatting goes with it.)
            for (NSDictionary *item in items) if ([item[@"text"] length]) {
                if (item[@"entities"]) merged[@"entities"] = item[@"entities"]; else [merged removeObjectForKey:@"entities"];
                if (item[@"emoji"]) merged[@"emoji"] = item[@"emoji"]; else [merged removeObjectForKey:@"emoji"];
                break;
            }
        }
        // "N comments": the album's item that has them (0.7.5).
        for (NSDictionary *item in items) {
            if ([item[@"comments"] integerValue] >= 0 && item[@"comments"]) {
                merged[@"comments"] = item[@"comments"];
                merged[@"commentsId"] = item[@"id"];
                break;
            }
        }
        for (NSDictionary *item in items) if ([item[@"unseen"] boolValue]) merged[@"unseen"] = @YES;
        // Reactions (0.9.8): the album's item that has them (like the website).
        merged[@"reactions"] = @[];
        for (NSDictionary *item in items) {
            if ([item[@"reactions"] isKindOfClass:[NSArray class]] && [item[@"reactions"] count]) {
                merged[@"reactions"] = item[@"reactions"];
                merged[@"reactId"] = item[@"id"];
                break;
            }
        }
        merged[@"ids"] = [items valueForKey:@"id"];
        // (1.15.0) The album as a whole: its item with the caption, else
        // the first. A reply to it is to the album (the whole row lights
        // up); a reply to another item is to that photo.
        merged[@"headId"] = items[0][@"id"];
        for (NSDictionary *item in items) if ([item[@"text"] length]) { merged[@"headId"] = item[@"id"]; break; }
        [out addObject:merged];
        i = j;
    }
    return out;
}

- (NSMutableArray *)rowsFor:(NSArray *)messages {
    NSMutableArray *rows = [NSMutableArray array];
    // Comments (0.7.5): the post on top once the first comment is loaded,
    // then a "Comments" line (or "No comments yet").
    if (self.rgRoot.count && !self.rgHasOlder) {
        [rows addObjectsFromArray:[self rowsOf:[self withPendingReactions:self.rgRoot] unread:0]];
        [rows addObject:[@{ @"kind": @"divider", @"text": messages.count ? RGL(@"Comments") : RGL(@"No comments yet") } mutableCopy]];
    }
    // The "Unread messages" line, when the last read one is loaded.
    long long unread = self.rgUnreadAfter;
    if (unread && (!messages.count || [messages[0][@"id"] longLongValue] > unread)) unread = 0;
    [rows addObjectsFromArray:[self rowsOf:messages unread:unread]];
    return [self reuseRows:rows];
}

// 1.10.5: a voice / video message's media (for its transcription).
static NSDictionary *spokenMedia(NSDictionary *m) {
    NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"]
        : [m[@"photo"] isKindOfClass:[NSDictionary class]] && [m[@"photo"][@"media"] isKindOfClass:[NSDictionary class]] ? m[@"photo"][@"media"] : nil;
    return [media[@"kind"] isEqual:@"voice"] || [media[@"kind"] isEqual:@"note"] ? media : nil;
}

// Moves { o } / [o, ...] ranges along by `by` UTF-16 units.
static NSArray *shiftRanges(id list, NSUInteger by) {
    NSMutableArray *out = [NSMutableArray array];
    for (id r in [list isKindOfClass:[NSArray class]] ? list : @[]) {
        if ([r isKindOfClass:[NSArray class]] && [r count] >= 2) {
            NSMutableArray *c = [r mutableCopy];
            c[0] = @([r[0] longLongValue] + by);
            [out addObject:c];
        } else if ([r isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *c = [r mutableCopy];
            c[@"o"] = @([r[@"o"] longLongValue] + by);
            [out addObject:c];
        }
    }
    return out;
}

// The message as shown: with its transcription opened (menu: Transcribe),
// the text goes in the bubble under the voice row (a video message gets a
// bubble around it), before a caption.
- (NSDictionary *)withTranscript:(NSDictionary *)m {
    if (!self.rgTranscripts.count || ![self.rgTranscripts containsObject:@([m[@"id"] longLongValue])]) return m;
    NSDictionary *media = spokenMedia(m);
    if (!media) return m;
    NSDictionary *t = [media[@"transcript"] isKindOfClass:[NSDictionary class]] ? media[@"transcript"] : nil;
    NSString *said = [t[@"text"] isKindOfClass:[NSString class]] ? t[@"text"] : @"";
    if ([t[@"error"] isKindOfClass:[NSString class]]) said = t[@"error"];
    else if (!t || [t[@"pending"] boolValue]) said = said.length ? [said stringByAppendingString:@"\u2026"] : RGL(@"Recognizing speech\u2026");
    NSMutableDictionary *c = [m mutableCopy];
    // (A video message stays a bare circle: its text goes in a bubble of
    // its own under it.)
    if ([media[@"kind"] isEqual:@"note"]) {
        c[@"noteText"] = said;
        NSMutableDictionary *photo = [m[@"photo"] mutableCopy];
        NSMutableDictionary *shown = [media mutableCopy];
        shown[@"textShown"] = @YES;
        photo[@"media"] = shown;
        c[@"photo"] = photo;
        return c;
    }
    NSString *caption = [m[@"text"] isKindOfClass:[NSString class]] ? m[@"text"] : @"";
    NSUInteger by = said.length + (caption.length ? 2 : 0);
    c[@"text"] = caption.length ? [NSString stringWithFormat:@"%@\n\n%@", said, caption] : said;
    c[@"entities"] = shiftRanges(m[@"entities"], by);
    c[@"emoji"] = [[RGTextView emojiIn:said] arrayByAddingObjectsFromArray:shiftRanges(m[@"emoji"], by)];
    // (→A shows ∧ while the text shows.)
    NSMutableDictionary *shownMedia = [media mutableCopy];
    shownMedia[@"textShown"] = @YES;
    if ([m[@"media"] isKindOfClass:[NSDictionary class]]) c[@"media"] = shownMedia;
    else {
        NSMutableDictionary *photo = [m[@"photo"] mutableCopy];
        photo[@"media"] = shownMedia;
        c[@"photo"] = photo;
    }
    return c;
}

- (void)transcribe:(NSDictionary *)m show:(BOOL)show {
    NSNumber *mid = @([m[@"id"] longLongValue]);
    if (!self.rgTranscripts) self.rgTranscripts = [NSMutableSet set];
    if (!show) {
        [self.rgTranscripts removeObject:mid];
        [self showMessages:self.rgMessages];
        return;
    }
    [self.rgTranscripts addObject:mid];
    [self showMessages:self.rgMessages];
    NSDictionary *t = spokenMedia(m)[@"transcript"];
    if ([t isKindOfClass:[NSDictionary class]] && ![t[@"error"] isKindOfClass:[NSString class]]) return;   // (asked before)
    [[RGAPI shared] post:[self path:@"/transcribe"] fields:@{ @"msg": mid } done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            [self.rgTranscripts removeObject:mid];
            [self showMessages:self.rgMessages];
            [self tell:error ?: RGL(@"Couldn't recognize the speech.")];
            return;
        }
        [self load:YES];
        [self recheck:[mid longLongValue]];
    }];
}

- (NSMutableArray *)rowsOf:(NSArray *)messages unread:(long long)unreadAfter {
    messages = [RGChatViewController mergeAlbums:messages];
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:messages.count + 8];
    BOOL unreadPlaced = !unreadAfter;
    NSDictionary *prev = nil;
    NSMutableDictionary *prevRow = nil;
    // The day of the last row (1.2.1): prev is cleared after service
    // messages and the unread line, and every pin notice got a "Today".
    NSInteger lastDay = NSIntegerMin;
    for (__strong NSDictionary *m in messages) {
        NSTimeInterval date = [m[@"date"] doubleValue];
        NSInteger day = [RGFormat dayNumber:date];
        if (day != lastDay) {
            lastDay = day;
            // The day's last message ends its group (its avatar and tail).
            if (prevRow) prevRow[@"last"] = @YES;
            [rows addObject:[@{ @"kind": @"day", @"text": [RGFormat dayLabel:date], @"date": @(date) } mutableCopy]];
            prev = nil;
            prevRow = nil;
        }
        if (!unreadPlaced && ![m[@"out"] boolValue] && [m[@"id"] longLongValue] > unreadAfter) {
            unreadPlaced = YES;
            if (prevRow) prevRow[@"last"] = @YES;
            [rows addObject:[@{ @"kind": @"divider", @"text": RGL(@"Unread messages"), @"unread": @YES } mutableCopy]];
            prev = nil;
            prevRow = nil;
        }
        // Comments don't quote the post they're under (it's on top).
        NSDictionary *reply = [m[@"reply"] isKindOfClass:[NSDictionary class]] ? m[@"reply"] : nil;
        if (reply && [self.rgRootIds containsObject:reply[@"id"]]) {
            NSMutableDictionary *copy = [m mutableCopy];
            [copy removeObjectForKey:@"reply"];
            m = copy;
        }
        m = [self withTranscript:m];
        BOOL service = [m[@"service"] isKindOfClass:[NSString class]];
        if (service) {
            // (1.9.1: its id, so seeing it marks it read: a service message
            // as the newest stayed unread in the list.)
            NSMutableDictionary *srow = [@{ @"kind": @"service", @"text": m[@"service"], @"readId": m[@"id"] ?: @0 } mutableCopy];
            if ([m[@"serviceLinks"] isKindOfClass:[NSArray class]]) srow[@"links"] = m[@"serviceLinks"];   // (1.10.4)
            if ([m[@"servicePhoto"] isKindOfClass:[NSDictionary class]]) srow[@"photo"] = m[@"servicePhoto"];   // (1.18.0)
            [rows addObject:srow];
            if (prevRow) prevRow[@"last"] = @YES;
            prev = nil;
            prevRow = nil;
            continue;
        }
        BOOL attached = prev && [prev[@"senderId"] isEqual:m[@"senderId"]] && [prev[@"out"] isEqual:m[@"out"]] &&
            date - [prev[@"date"] doubleValue] < kGroupGap;
        if (!attached && prevRow) prevRow[@"last"] = @YES;
        NSMutableDictionary *row = [@{ @"kind": @"msg", @"msg": m, @"first": @(!attached), @"last": @NO,
            @"name": @(!attached && self.rgGroup && ![m[@"out"] boolValue]), @"avatar": @(self.rgGroup) } mutableCopy];
        [rows addObject:row];
        prev = m;
        prevRow = row;
    }
    if (prevRow) prevRow[@"last"] = @YES;
    return rows;
}

// Rows of messages that didn't change (same message, same place in its
// group) are the old ones, with their measured layout: a refresh then only
// measures what's new or edited.
- (NSMutableArray *)reuseRows:(NSMutableArray *)rows {
    if (!self.rgRows.count) return rows;
    NSMutableDictionary *old = [NSMutableDictionary dictionaryWithCapacity:self.rgRows.count];
    for (NSDictionary *r in self.rgRows) {
        id key = [r[@"kind"] isEqualToString:@"msg"] ? (r[@"msg"][@"uid"] ?: r[@"msg"][@"id"]) : r[@"text"];
        if (key) old[key] = r;
    }
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *r = rows[i];
        BOOL msg = [r[@"kind"] isEqualToString:@"msg"];
        id key = msg ? (r[@"msg"][@"uid"] ?: r[@"msg"][@"id"]) : r[@"text"];
        NSDictionary *o = key ? old[key] : nil;
        if (!o || ![o[@"kind"] isEqualToString:r[@"kind"]]) continue;
        if (msg) {
            if (![o[@"first"] isEqual:r[@"first"]] || ![o[@"last"] isEqual:r[@"last"]] ||
                ![o[@"name"] isEqual:r[@"name"]] || ![o[@"avatar"] isEqual:r[@"avatar"]]) continue;
            if (o[@"msg"] != r[@"msg"] && ![o[@"msg"] isEqual:r[@"msg"]]) continue;
        } else if (o[@"links"] != r[@"links"] && ![o[@"links"] isEqual:r[@"links"]]) {
            continue;   // (1.10.4: a service line's names came: a row kept from before had none)
        } else if (o[@"photo"] != r[@"photo"] && ![o[@"photo"] isEqual:r[@"photo"]]) {
            continue;   // (1.18.0: two "changed the group photo" lines with different photos)
        }
        rows[i] = o;
    }
    return rows;
}

// Our sender id, from our last message here (so a pending message joins
// the group of ours before it), else 0.
- (NSNumber *)mySenderId {
    for (NSDictionary *m in [self.rgMessages reverseObjectEnumerator]) {
        if ([m[@"out"] boolValue] && [m[@"senderId"] isKindOfClass:[NSNumber class]]) return m[@"senderId"];
    }
    return @0;
}

- (BOOL)isAtBottom {
    UITableView *t = self.rgTable;
    CGFloat bottom = t.contentOffset.y + t.bounds.size.height - t.contentInset.bottom;
    return bottom >= t.contentSize.height - 40;
}

- (void)scrollToBottom:(BOOL)animated {
    if (!self.rgRows.count) return;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:self.rgRows.count - 1 inSection:0]
                        atScrollPosition:UITableViewScrollPositionBottom animated:animated];
}

#pragma mark - older messages

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.rgTable) return;   // (the @ suggestions)
    // The pinned bar follows where the user scrolls (1.2.0).
    if (scrollView.isDragging) self.rgPinLocked = NO;
    [self updatePin];
    if (scrollView.isDragging || scrollView.isDecelerating) [self updateFloatDate];
    // Scrolled to the latest by hand: the reply trail is done.
    if (self.rgTrail.count && !self.rgAround && (scrollView.isDragging || scrollView.isDecelerating) && [self isAtBottom])
        [self.rgTrail removeAllObjects];
    [self updateJump];
    // Still for 150 ms (also with a finger resting on it): settled.
    self.rgScrolling = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self performSelector:@selector(scrollQuiet) withObject:nil afterDelay:0.15 inModes:@[NSRunLoopCommonModes]];
    // Coasting into the top with older messages waiting: the scroll ends
    // there and they go in now, instead of after the bounce.
    if (self.rgSettled.count && scrollView.isDecelerating && !scrollView.isDragging &&
        scrollView.contentOffset.y <= -scrollView.contentInset.top) {
        [scrollView setContentOffset:CGPointMake(0, -scrollView.contentInset.top) animated:NO];
        self.rgScrolling = NO;
        [self runSettled];
        return;
    }
    // Near the end of a page around a message: newer ones (0.7.5).
    if (self.rgAround && !self.rgLoadingNewer && !self.rgLoadingAround && (scrollView.isDragging || scrollView.isDecelerating) &&
        [NSDate timeIntervalSinceReferenceDate] - self.rgLastNewer > 1) {
        NSIndexPath *bottom = [[self.rgTable indexPathsForVisibleRows] lastObject];
        if (bottom && bottom.row >= (NSInteger)self.rgRows.count - 25) [self loadNewer];
    }
    // Near the top while the user scrolls: the next older batch.
    if (!self.rgLoaded || !self.rgHasOlder || (!scrollView.isDragging && !scrollView.isDecelerating)) return;
    // 25 rows left above the screen (0.5.6, the website's LOAD_WHEN_LEFT).
    NSIndexPath *top = [[self.rgTable indexPathsForVisibleRows] firstObject];
    if (!top || top.row > 25) return;
    // (1.6.1: a batch still being put in, or one a second ago: asked again
    // once that's done. Until then the scroll could stop at the loader
    // with nothing asked for, until the user scrolled away and back.)
    if (self.rgLoadingOlder || [NSDate timeIntervalSinceReferenceDate] - self.rgLastOlder < 1) {
        self.rgOlderWanted = YES;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(olderIfWanted) object:nil];
        [self performSelector:@selector(olderIfWanted) withObject:nil afterDelay:1.05 inModes:@[NSRunLoopCommonModes]];
        return;
    }
    [self loadOlder];
}

// The user reached the top while a batch was busy: once it's done, if
// they're still up there.
- (void)olderIfWanted {
    if (!self.rgOlderWanted || !self.rgLoaded || !self.rgHasOlder) return;
    if (self.rgLoadingOlder || [NSDate timeIntervalSinceReferenceDate] - self.rgLastOlder < 1) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(olderIfWanted) object:nil];
        [self performSelector:@selector(olderIfWanted) withObject:nil afterDelay:0.5 inModes:@[NSRunLoopCommonModes]];
        return;
    }
    self.rgOlderWanted = NO;
    NSIndexPath *top = [[self.rgTable indexPathsForVisibleRows] firstObject];
    if (top && top.row <= 25) [self loadOlder];
}

- (void)loadOlder {
    if (!self.rgMessages.count) return;
    self.rgOlderWanted = NO;
    self.rgLoadingOlder = YES;
    self.rgLastOlder = [NSDate timeIntervalSinceReferenceDate];
    NSString *before = [self.rgMessages[0][@"id"] description];
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/older?n=100&before=%@", before]] done:^(NSInteger status, id json, NSString *error) {
        self.rgLoadingOlder = NO;
        long long jump = self.rgJumpTarget;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            self.rgJumpTarget = 0;
            if (self.rgSkeleton) { [self dropSkeleton]; [self scrollToBottom:NO]; }
            return;
        }
        NSArray *older = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
        self.rgHasOlder = [json[@"hasMore"] boolValue];
        [self showOlderLoader];
        if (!older.count) { if (jump) [self jumpTo:jump]; return; }
        self.rgOlderLoaded = YES;
        // Insert above, keeping what's on screen where it is (measured
        // first, in the background, so it doesn't freeze the scrolling).
        self.rgLoadingOlder = YES;
        [self showMessages:[older arrayByAddingObjectsFromArray:self.rgMessages] anchored:YES then:^(BOOL shown) {
            self.rgLoadingOlder = NO;
            if (self.rgOlderWanted) [self olderIfWanted];
            if (jump) [self jumpTo:jump];   // looking for a replied / pinned message
        }];
    }];
}

#pragma mark - sending

- (void)sendTouched {
    self.rgHeldSend = NO;
}

- (void)sendTapped {
    if (self.rgHeldSend) { self.rgHeldSend = NO; return; }   // (the end of a hold)
    if ([self micMode]) {
        // (1.12.0) A tap switches between voice and video, like Telegram
        // (1.18.1: when both may be sent).
        if (![self may:@"voice"] || ![self may:@"notes"]) { [self tell:[self notAllowed:@"voice"] ?: [self notAllowed:@"notes"]]; return; }
        BOOL video = ![[NSUserDefaults standardUserDefaults] boolForKey:@"RGRecordVideo"];
        [[NSUserDefaults standardUserDefaults] setBool:video forKey:@"RGRecordVideo"];
        [self updateSendLook];
        return;
    }
    [self sendAt:0];
}

- (NSString *)typedText {
    // (An empty box's text is nil: a forward without a comment crashed 0.4.1.)
    return [self.rgInput trimmedText];
}

// A short note that goes by itself (1.13.0), over the chat's middle.
- (void)notice:(NSString *)text {
    UIView *host = self.navigationController.view ?: self.view;
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont systemFontOfSize:15];
    l.textColor = [UIColor whiteColor];
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 2;
    CGFloat maxW = host.bounds.size.width - 60;
    CGSize s = [text sizeWithFont:l.font constrainedToSize:CGSizeMake(maxW - 30, 60) lineBreakMode:NSLineBreakByWordWrapping];
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, ceilf(s.width) + 30, ceilf(s.height) + 20)];
    box.center = CGPointMake(roundf(host.bounds.size.width / 2), roundf(host.bounds.size.height / 2));
    box.frame = CGRectIntegral(box.frame);
    box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    box.layer.cornerRadius = 10;
    box.userInteractionEnabled = NO;
    l.frame = CGRectInset(box.bounds, 15, 10);
    [box addSubview:l];
    box.alpha = 0;
    [host addSubview:box];
    [UIView animateWithDuration:0.2 animations:^{ box.alpha = 1; } completion:^(BOOL done) {
        [UIView animateWithDuration:0.4 delay:1.8 options:0 animations:^{ box.alpha = 0; } completion:^(BOOL d) { [box removeFromSuperview]; }];
    }];
}

- (void)tell:(NSString *)message {
    [[[UIAlertView alloc] initWithTitle:nil message:message delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

// when: unix time to send it at (0.9.8, scheduled), or 0 for now.
- (void)sendAt:(NSTimeInterval)when {
    NSString *text = [self typedText];
    NSArray *format = [self.rgInput trimmedEntities];   // (1.6.0: bold, links...)
    NSString *mode = self.rgMode;
    BOOL forward = [mode isEqualToString:@"forward"], edit = [mode isEqualToString:@"edit"];
    NSDictionary *editMedia = edit ? self.rgEditMedia : nil;
    NSArray *attachments = edit && !editMedia ? @[] : [self.rgAttachments copy];
    if ((!text.length && !forward && !attachments.count && !editMedia) || self.rgSending) return;
    // 1.18.1: the group's rules, before anything goes (else Telegram's error
    // after the upload).
    for (NSDictionary *a in attachments) {
        NSString *kind = self.rgAsFiles ? @"files" : [a[@"kind"] isEqualToString:@"video"] ? @"videos" : @"photos";
        NSString *why = [self notAllowed:kind];
        if (why) { [self tell:why]; return; }
    }
    // 1.3.0: new messages go through the outbox (kept while offline, sent
    // in order); edits, forwards and scheduled ones straight to the
    // server, as before.
    if (!edit && !forward && !when) { [self queueText:text format:format attachments:attachments]; return; }
    NSMutableArray *tokens = [NSMutableArray array];
    for (NSDictionary *a in attachments) {
        if ([a[@"state"] isEqualToString:@"error"]) { [self tell:RGL(@"A photo or video couldn't be uploaded. Remove it (the ✕) and pick it again.")]; return; }
        if (![a[@"state"] isEqualToString:@"ready"]) { [self tell:RGL(@"A photo or video is still being uploaded. Wait until it's ready.")]; return; }
        [tokens addObject:a[@"token"]];
    }
    // (1.13.1) Editing: the picks replace the message's photos / videos.
    NSMutableArray *swaps = [NSMutableArray array];
    if (edit) {
        for (NSDictionary *a in attachments) if (a[@"token"] && a[@"replaces"]) [swaps addObject:[NSString stringWithFormat:@"%@:%@", a[@"replaces"], a[@"token"]]];
        [tokens removeAllObjects];
    }
    if (when && forward) { [self tell:RGL(@"Forwarded messages can't be scheduled.")]; return; }
    if (tokens.count && text.length > 1024) { [self tell:RGL(@"A caption can be at most 1024 characters.")]; return; }
    self.rgSending = YES;
    self.rgAround = NO;   // (the answer is the newest messages)
    self.rgInput.text = @"";
    [self updateSendLook];
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
    NSMutableDictionary *fields = [@{ @"text": text } mutableCopy];
    if (format) fields[@"entities"] = [RGComposeBox json:format];
    if (self.rgMentionIds.count && !edit) fields[@"mentions"] = [self.rgMentionIds componentsJoinedByString:@","];
    [self.rgMentionIds removeAllObjects];
    if (tokens.count) fields[@"media"] = [tokens componentsJoinedByString:@","];
    if (swaps.count) fields[@"swap"] = [swaps componentsJoinedByString:@","];
    NSMutableArray *spoilers = [NSMutableArray array];   // (1.11.0)
    for (NSDictionary *a in attachments) if ([a[@"spoiler"] boolValue] && a[@"token"]) [spoilers addObject:a[@"token"]];
    if (spoilers.count) fields[@"spoilers"] = [spoilers componentsJoinedByString:@","];
    if (self.rgFilesApart && tokens.count > 1) fields[@"apart"] = @"1";   // (1.12.0)
    if (when) fields[@"schedule"] = @((long long)when);
    if (attachments.count) {
        [self.rgAttachments removeAllObjects];
        [self showAttachments];
    }
    NSMutableDictionary *sentLocal = nil;
    if (tokens.count && !when) {
        NSMutableArray *locals = [NSMutableArray array];
        for (NSDictionary *a in attachments) {
            if ([a[@"asFile"] boolValue]) continue;   // (1.11.0: documents, not photos)
            NSMutableDictionary *l = [@{ @"kind": a[@"kind"] ?: @"photo" } mutableCopy];
            if (a[@"local"]) l[@"local"] = a[@"local"];
            if (a[@"preview"]) l[@"preview"] = a[@"preview"];
            [locals addObject:l];
        }
        sentLocal = [@{ @"before": [NSSet setWithArray:[self.rgMessages valueForKey:@"id"] ?: @[]], @"locals": locals,
            @"until": @([NSDate timeIntervalSinceReferenceDate] + 600) } mutableCopy];
    }
    if ([mode isEqualToString:@"reply"]) fields[@"reply_to"] = @(self.rgModeId);
    if ([mode isEqualToString:@"reply"] && self.rgReplyChat) fields[@"reply_chat"] = @(self.rgReplyChat);
    if ([mode isEqualToString:@"reply"] && self.rgQuote) { fields[@"quote"] = self.rgQuote[@"text"]; fields[@"quote_pos"] = self.rgQuote[@"pos"]; }
    if (edit) fields[@"edit"] = @(self.rgModeId);
    if (forward) { fields[@"fwd_from"] = @(self.rgFwdFrom); fields[@"fwd_ids"] = self.rgFwdIds ?: @""; if (self.rgFwdCopy) fields[@"fwd_copy"] = @"1"; }
    NSString *modeBefore = mode;
    long long modeIdBefore = self.rgModeId;
    long long fwdFromBefore = self.rgFwdFrom;
    NSString *fwdIdsBefore = self.rgFwdIds;
    [self setMode:nil];
    // Shown at once with a clock (0.1.1); the answer brings the real one.
    // (Not for edits: the message is already there.)
    NSArray *before = self.rgMessages;
    if (text.length && !edit && !tokens.count && !when) {
        NSDictionary *pending = @{ @"id": @0, @"date": @([[NSDate date] timeIntervalSince1970]), @"out": @YES,
            @"sender": @"", @"senderId": [self mySenderId], @"text": text, @"service": [NSNull null], @"edited": @NO,
            @"state": @"sending", @"read": @NO, @"entities": [RGComposeBox shownEntities:format] };
        [self showMessages:[before arrayByAddingObject:pending]];
        [self scrollToBottom:YES];
    }
    NSString *since = [self sinceQuery];
    if (since.length) fields[@"since"] = [since substringFromIndex:6];
    [[RGAPI shared] post:[self path:@"/send"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        self.rgSending = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            // Take the pending one away again and put the text back
            // (unless something new was typed meanwhile).
            [self showMessages:before];
            if (!self.rgInput.text.length) [self.rgInput setText:text entities:format];
            [self updateSendLook];
            // The photos and videos too.
            if (attachments.count && !self.rgAttachments.count) {
                [self.rgAttachments addObjectsFromArray:attachments];
                [self showAttachments];
            }
            // The reply / edit / forward comes back too.
            if (!self.rgMode && modeBefore) {
                self.rgMode = modeBefore;
                self.rgModeId = modeIdBefore;
                self.rgFwdFrom = fwdFromBefore;
                self.rgFwdIds = fwdIdsBefore;
                self.rgEditMedia = editMedia;
                [self showStrip];
            }
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't send it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        if (sentLocal) {
            if (!self.rgSentLocal) self.rgSentLocal = [NSMutableArray array];
            [self.rgSentLocal addObject:sentLocal];
        } else {
            for (NSMutableDictionary *a in attachments) [[RGOutbox shared] drop:a];
        }
        [self apply:json];
        if (edit) [self recheck:modeIdBefore];
        // The draft saved while typing goes now (Telegram kept it after
        // sending: the chat list said "Draft:" after leaving an empty box).
        [self saveDraft];
        if (!edit && !when) [self scrollToBottom:YES];
    }];
}

#pragma mark - the outbox (1.3.0)

// A message (text, a reply, photos and videos) into the outbox: the box
// empties at once, and the message shows with a clock until it's sent.
- (void)queueText:(NSString *)text format:(NSArray *)format attachments:(NSArray *)attachments {
    for (NSDictionary *a in attachments) {
        if ([a[@"hard"] boolValue]) {
            [self tell:[NSString stringWithFormat:RGL(@"%@ Remove it (the ✕) and pick it again."), a[@"error"] ?: RGL(@"A photo or video couldn't be uploaded.")]];
            return;
        }
    }
    if (attachments.count && text.length > 1024) { [self tell:RGL(@"A caption can be at most 1024 characters.")]; return; }
    NSMutableDictionary *fields = [@{ @"text": text } mutableCopy];
    if (self.rgMentionIds.count) fields[@"mentions"] = [self.rgMentionIds componentsJoinedByString:@","];
    if (self.rgFilesApart && attachments.count > 1) fields[@"apart"] = @"1";   // (1.12.0)
    if (format) fields[@"entities"] = [RGComposeBox json:format];
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
        @"fields": fields, @"attachments": attachments } mutableCopy];
    if (format) item[@"entities"] = [RGComposeBox shownEntities:format];
    [self.rgMentionIds removeAllObjects];
    self.rgInput.text = @"";
    [self updateSendLook];
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
    if (attachments.count) {
        [self.rgAttachments removeAllObjects];
        [self showAttachments];
    }
    [self queueItem:item];
    // (The draft typed before goes: Telegram kept it after sending.)
    [self saveDraft];
}

// With the reply being written, if any; then into the queue and shown.
- (void)queueItem:(NSMutableDictionary *)item {
    if ([self.rgMode isEqualToString:@"reply"]) {
        NSMutableDictionary *fields = [item[@"fields"] mutableCopy];
        fields[@"reply_to"] = @(self.rgModeId);
        if (self.rgReplyChat) fields[@"reply_chat"] = @(self.rgReplyChat);
        if (self.rgQuote) { fields[@"quote"] = self.rgQuote[@"text"]; fields[@"quote_pos"] = self.rgQuote[@"pos"]; }
        item[@"fields"] = fields;
        NSMutableDictionary *quote = self.rgReplyChat ? [self.rgReplyQuoteShown mutableCopy] : [[self quoteOf:self.rgModeId] mutableCopy];
        if (quote && self.rgQuote) quote[@"text"] = [NSString stringWithFormat:@"\u201c%@\u201d", self.rgStripText.text];
        if (quote) item[@"reply"] = quote;
        [self setMode:nil];
    }
    [[RGOutbox shared] add:item];
    // (1.12.0) Sent while scrolled up: down to it, whichever list shows
    // next (a newer one overtaking this one dropped the scroll); a page
    // around an older message goes to the latest.
    if (self.rgAround) { [self goLatest]; return; }
    self.rgBottomAfterSend = YES;
    [self showMessages:self.rgMessages anchored:NO then:nil];
}

// A reply's quote while it waits (the server's own comes once it's sent).
- (NSDictionary *)quoteOf:(long long)mid {
    for (NSDictionary *m in self.rgMessages) {
        if ([m[@"id"] longLongValue] != mid) continue;
        NSString *name = [m[@"out"] boolValue] ? RGL(@"You") : ([m[@"sender"] isKindOfClass:[NSString class]] ? m[@"sender"] : @"");
        return @{ @"id": @(mid), @"name": name, @"text": [self lineOf:m] ?: @"",
            @"senderId": m[@"senderId"] ?: @0, @"color": m[@"senderColor"] ?: @0 };
    }
    return nil;
}

// The messages with this chat's queued ones at the end (each time: they
// come and go as the outbox sends).
- (NSArray *)withQueued:(NSArray *)messages {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:messages.count + 2];
    for (NSDictionary *m in messages) {
        if (m[@"uid"]) continue;
        [out addObject:m];
    }
    NSArray *queued = [[RGOutbox shared] pendingIn:self.rgChatId thread:self.rgThread];
    if (!queued.count) return out;
    // (Ours, so they join the group of our messages before them.)
    NSNumber *me = @0;
    for (NSDictionary *m in [out reverseObjectEnumerator]) {
        if ([m[@"out"] boolValue] && [m[@"senderId"] isKindOfClass:[NSNumber class]]) { me = m[@"senderId"]; break; }
    }
    for (NSDictionary *q in queued) {
        NSMutableDictionary *m = [q mutableCopy];
        m[@"senderId"] = me;
        [out addObject:m];
    }
    return out;
}

- (BOOL)outboxIsMine:(NSNotification *)n {
    return [n.userInfo[@"chat"] longLongValue] == self.rgChatId && [n.userInfo[@"thread"] ?: @"" isEqualToString:self.rgThread ?: @""];
}

- (void)outboxChanged:(NSNotification *)n {
    if ([n.userInfo[@"chat"] longLongValue] != self.rgChatId || !self.isViewLoaded) return;
    BOOL atBottom = [self isAtBottom];
    [self showMessages:self.rgMessages anchored:NO then:^(BOOL shown) { if (shown && atBottom) [self scrollToBottom:NO]; }];
}

// Sent: its answer is the chat's newest messages, with it among them.
- (void)outboxSent:(NSNotification *)n {
    if (![self outboxIsMine:n] || !self.isViewLoaded) return;
    // (Its photos show from the phone: the outbox matched them already.)
    // (On a page around an older message: it stays, without the clock.)
    if (self.rgAround) { [self showMessages:self.rgMessages]; return; }
    [self apply:n.userInfo[@"answer"]];
}

- (void)outboxFailed:(NSNotification *)n {
    if (![self outboxIsMine:n] || !self.view.window) return;
    [self tell:[NSString stringWithFormat:RGL(@"A message couldn't be sent: %@\n\nTap it to try again or delete it."), n.userInfo[@"message"]]];
}

- (void)attachmentChanged:(NSNotification *)n {
    if (![self.rgAttachments containsObject:n.object]) return;
    [self showAttachments];
    NSString *error = n.userInfo[@"error"];
    if (error && self.view.window) [self tell:error];
}

// A tap on a waiting message: Delete, and Try Again when it was refused
// (Try Now while it waits for a connection).
- (void)openQueued:(NSString *)uid {
    NSDictionary *item = [[RGOutbox shared] itemWithId:uid];
    if (!item) return;
    [self.rgInput resignFirstResponder];
    self.rgQueuedUid = uid;
    NSString *failed = item[@"failed"];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:failed ? [RGL(@"Not sent: ") stringByAppendingString:failed] : RGL(@"Waiting to be sent.")
        delegate:self cancelButtonTitle:nil destructiveButtonTitle:RGL(@"Delete") otherButtonTitles:nil];
    [sheet addButtonWithTitle:failed ? RGL(@"Try Again") : RGL(@"Try Now")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kQueuedSheet;
    [sheet showInView:self.view];
}

#pragma mark - send later (0.9.8, the website's 0.9.5)

- (void)sendHeld:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan) return;
    self.rgHeldSend = YES;
    BOOL forward = [self.rgMode isEqualToString:@"forward"], edit = [self.rgMode isEqualToString:@"edit"];
    if (edit || forward || self.rgSending || (![self typedText].length && !self.rgAttachments.count)) return;
    NSDate *now = [NSDate date];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *day = [cal components:NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit | NSHourCalendarUnit fromDate:now];
    NSInteger hour = day.hour;
    day.hour = 20;
    NSDate *tonight = [cal dateFromComponents:day];
    day.hour = 9;
    day.day += 1;
    NSDate *tomorrow = [cal dateFromComponents:day];
    NSMutableArray *times = [NSMutableArray array];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Send later") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    sheet.tag = kScheduleSheet;
    [sheet addButtonWithTitle:RGL(@"In 1 Hour")];
    [times addObject:@([now timeIntervalSince1970] + 3600)];
    if (hour < 19) {
        [sheet addButtonWithTitle:[NSString stringWithFormat:RGL(@"Tonight at %@"), [RGFormat timeOfDay:[tonight timeIntervalSince1970]]]];
        [times addObject:@([tonight timeIntervalSince1970])];
    }
    [sheet addButtonWithTitle:[NSString stringWithFormat:RGL(@"Tomorrow at %@"), [RGFormat timeOfDay:[tomorrow timeIntervalSince1970]]]];
    [times addObject:@([tomorrow timeIntervalSince1970])];
    [sheet addButtonWithTitle:RGL(@"Choose a Time...")];
    [times addObject:@0];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    self.rgScheduleTimes = times;
    [sheet showInView:self.view];
}

- (void)scheduleSheetClicked:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.rgScheduleTimes.count) return;
    NSTimeInterval at = [self.rgScheduleTimes[index] doubleValue];
    if (at) { [self sendAt:at]; return; }
    // The wheels sit where the keyboard was.
    [self.rgInput resignFirstResponder];
    __weak RGChatViewController *weakSelf = self;
    [RGTimePicker showIn:self.view picked:^(NSDate *date) {
        [weakSelf sendAt:[date timeIntervalSince1970]];
    }];
}

- (void)openScheduled {
    RGScheduledViewController *vc = [[RGScheduledViewController alloc] initWithChat:self.rgChatId];
    __weak RGChatViewController *weakSelf = self;
    vc.onChange = ^(NSInteger left) {
        RGChatViewController *me = weakSelf;
        if (!me || me.rgScheduledCount == left) return;
        me.rgScheduledCount = left;
        [me layoutForKeyboard];
    };
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - drafts (0.9.8)

// The server's first answer: the chat's draft goes in the box (unless
// something's typed already), with its reply.
- (void)applyDraft:(NSDictionary *)json {
    if (self.rgDraftDone) return;
    self.rgDraftDone = YES;
    NSDictionary *d = [json[@"draft"] isKindOfClass:[NSDictionary class]] ? json[@"draft"] : nil;
    NSString *text = [d[@"text"] isKindOfClass:[NSString class]] ? d[@"text"] : @"";
    if (!text.length || self.rgInput.text.length || self.rgMode || self.rgThread.length || self.rgInput.hidden) return;
    self.rgInput.text = text;
    [self updateSendLook];
    long long replyTo = [d[@"replyTo"] longLongValue];
    self.rgDraftSaved = [NSString stringWithFormat:@"%@|%lld", text, replyTo];
    if (!replyTo) return;
    for (NSDictionary *m in ([json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[])) {
        if ([m[@"id"] longLongValue] != replyTo) continue;
        // The strip without the keyboard (startReply opens it).
        self.rgModeId = replyTo;
        self.rgReplyMsg = m;
        self.rgReplyWho = [m[@"out"] boolValue] ? nil : [m[@"sender"] length] ? m[@"sender"] : @"";
        self.rgStripTitle.text = [self replyTitle:NO];
        self.rgStripText.text = [self lineOf:m];
        self.rgMode = @"reply";
        [self showStrip];
        break;
    }
}

// Saves the box as the chat's draft when it changed (not while editing or
// forwarding, nor in topics and comments, like the website).
- (void)saveDraft {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveDraft) object:nil];
    if (!self.rgDraftDone || self.rgThread.length || self.rgInput.hidden) return;
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) return;
    NSString *text = self.rgInput.text ?: @"";
    if (![text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) text = @"";
    long long replyTo = [self.rgMode isEqualToString:@"reply"] && !self.rgReplyChat ? self.rgModeId : 0;
    NSString *key = [NSString stringWithFormat:@"%@|%lld", text, text.length ? replyTo : 0];
    if ([key isEqualToString:self.rgDraftSaved ?: @"|0"]) return;
    self.rgDraftSaved = key;
    [[RGAPI shared] post:[self path:@"/draft"] fields:@{ @"text": text, @"reply_to": @(text.length ? replyTo : 0) } done:^(NSInteger status, id json, NSString *error) {}];
}

#pragma mark - attaching photos and videos (0.9.8, the website's 0.9.0)

// The website's clock icon: a circle with two hands, 13 pt.
- (UIImage *)clockImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(13, 13), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 11, 11)];
    [p moveToPoint:CGPointMake(6.5, 3.5)];
    [p addLineToPoint:CGPointMake(6.5, 6.5)];
    [p addLineToPoint:CGPointMake(8.8, 7.8)];
    p.lineWidth = 1.4;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The website's paperclip (icons.js: three half circles joined by lines).
- (UIImage *)clipImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), 22.0f / 24, 22.0f / 24);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(16.5, 7.5)];
    [p addLineToPoint:CGPointMake(8.7, 15.3)];
    [p addArcWithCenter:CGPointMake(10.1, 16.7) radius:1.98 startAngle:-3 * M_PI_4 endAngle:M_PI_4 clockwise:NO];
    [p addLineToPoint:CGPointMake(19.6, 10)];
    [p addArcWithCenter:CGPointMake(16.75, 7.15) radius:4.03 startAngle:M_PI_4 endAngle:-3 * M_PI_4 clockwise:NO];
    [p addLineToPoint:CGPointMake(5.6, 12.6)];
    [p addArcWithCenter:CGPointMake(9.85, 16.85) radius:6.01 startAngle:-3 * M_PI_4 endAngle:M_PI_4 clockwise:NO];
    [p addLineToPoint:CGPointMake(20.5, 14.7)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (BOOL)canAttach {
    if ([self.rgMode isEqualToString:@"edit"] && self.rgSwapTarget) return YES;   // (1.13.1: a replacement)
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) {
        [self tell:self.rgEditMedia ? RGL(@"To change a photo or video, tap the strip above the box.") : RGL(@"Photos can't be added while editing or forwarding.")];
        return NO;
    }
    if (self.rgAttachments.count >= kMaxAttachments) { [self tell:RGL(@"Up to 10 photos and videos at a time.")]; return NO; }
    return YES;
}

// The paperclip (1.1.17): the camera or the library (iOS's own words).
- (void)attachTapped {
    if (![self canAttach]) return;
    BOOL camera = [UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    // (1.18.1: photos and videos only where some kind of them may go;
    // files go as files.)
    BOOL media = [self may:@"photos"] || [self may:@"videos"] || [self may:@"files"];
    if (camera && media) [sheet addButtonWithTitle:RGL(@"Take Photo or Video")];
    if (media) [sheet addButtonWithTitle:RGL(@"Choose Photo or Video")];   // (1.11.0: was Choose Existing)
    if (self.rgPolls && !self.rgSwapTarget && [self may:@"polls"]) [sheet addButtonWithTitle:RGL(@"Poll")];   // (1.9.0)
    if (!self.rgSwapTarget && ![self.rgMode isEqualToString:@"edit"]) [sheet addButtonWithTitle:RGL(@"Location")];   // (1.15.0)
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kAttachSheet;
    [self.rgInput resignFirstResponder];
    [self closeStickers:YES];
    [sheet showInView:self.view];
}

// Several from the library at once.
- (void)chooseExisting {
    if (![self canAttach]) return;
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    __weak RGChatViewController *weakSelf = self;
    NSUInteger max = self.rgSwapTarget ? 1 : kMaxAttachments - self.rgAttachments.count;
    UINavigationController *picker = [RGAssetPicker pickerWithMax:max done:^(NSArray *assets) {
        RGChatViewController *me = weakSelf;
        for (ALAsset *a in assets) [me addAsset:a];
    }];
    [self presentViewController:picker animated:YES completion:nil];
}

// The library item's own bytes, copied into the outbox's folder (a piece
// at a time: a video can be big).
- (void)addAssetAsFile:(ALAsset *)asset {
    if (self.rgAttachments.count >= kMaxAttachments) return;
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    [self copyAsset:asset into:[self newAttachment:video]];
}

- (void)copyAsset:(ALAsset *)asset into:(NSMutableDictionary *)a {
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    a[@"asset"] = asset;
    a[@"asFile"] = @YES;
    a[@"thumb"] = [RGChatViewController square:[UIImage imageWithCGImage:asset.thumbnail] side:112];
    long duration = video ? (long)[[asset valueForProperty:ALAssetPropertyDuration] doubleValue] : 0;
    [self showAttachments];
    dispatch_async([RGChatViewController prepQueue], ^{
        ALAssetRepresentation *rep = asset.defaultRepresentation;
        NSString *name = rep.filename.length ? rep.filename : (video ? @"video.mov" : @"photo.jpg");
        NSString *ext = name.pathExtension.length ? name.pathExtension : (video ? @"mov" : @"jpg");
        NSString *file = [[RGOutbox folder] stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%.0f-%u.%@", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), ext]];
        BOOL ok = [[NSFileManager defaultManager] createFileAtPath:file contents:nil attributes:nil];
        NSFileHandle *out = ok ? [NSFileHandle fileHandleForWritingAtPath:file] : nil;
        long long size = rep.size, done = 0;
        NSMutableData *buffer = [NSMutableData dataWithLength:1 << 20];
        while (out && done < size) {
            @autoreleasepool {
                NSUInteger got = [rep getBytes:buffer.mutableBytes fromOffset:done length:buffer.length error:NULL];
                if (!got) { ok = NO; break; }
                [out writeData:[NSData dataWithBytesNoCopy:buffer.mutableBytes length:got freeWhenDone:NO]];
                done += got;
            }
        }
        [out closeFile];
        if (!out || !ok || done != size) { [[NSFileManager defaultManager] removeItemAtPath:file error:NULL]; file = nil; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (duration > 0) a[@"duration"] = @(duration);
            if (!file) {
                a[@"state"] = @"error";
                a[@"hard"] = @YES;
                a[@"error"] = RGL(@"This photo or video couldn't be read.");
                [self showAttachments];
                return;
            }
            a[@"file"] = file;
            a[@"fileName"] = name;
            a[@"state"] = @"uploading";
            [self showAttachments];
            [[RGOutbox shared] upload:a chat:self.rgChatId];
        });
    });
}

- (void)pickFrom:(UIImagePickerControllerSourceType)source {
    if (![UIImagePickerController isSourceTypeAvailable:source]) return;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = source;
    NSArray *kinds = [UIImagePickerController availableMediaTypesForSourceType:source];
    picker.mediaTypes = [kinds filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", @[@"public.image", @"public.movie"]]];
    // Videos come at 640 x 480 (the server compresses them for Telegram).
    picker.videoQuality = UIImagePickerControllerQualityType640x480;
    picker.delegate = self;
    [self.rgInput resignFirstResponder];
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// Picked ones are prepared one at a time (a full-size photo takes a lot of
// memory on the 4S), in the background.
+ (dispatch_queue_t)prepQueue {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("retrogram.attach", DISPATCH_QUEUE_SERIAL); });
    return q;
}

// An upright JPEG of at most 2048 px, and its little square.
+ (NSData *)jpegOf:(UIImage *)image thumb:(UIImage **)thumb {
    CGSize s = image.size;
    CGFloat scale = MIN(1, 2048 / MAX(s.width, s.height));
    CGSize to = CGSizeMake(roundf(s.width * scale), roundf(s.height * scale));
    UIGraphicsBeginImageContextWithOptions(to, YES, 1);
    [image drawInRect:CGRectMake(0, 0, to.width, to.height)];   // (draws it upright)
    UIImage *upright = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (thumb) *thumb = [RGChatViewController square:upright side:112];
    return UIImageJPEGRepresentation(upright, 0.85f);
}

- (NSMutableDictionary *)newAttachment:(BOOL)video {
    NSMutableDictionary *a = [@{ @"kind": video ? @"video" : @"photo", @"state": @"preparing" } mutableCopy];
    if (self.rgSwapTarget && [self.rgMode isEqualToString:@"edit"]) {
        // (1.13.1) In place of an edited message's photo / video (one each).
        for (NSDictionary *old in [self.rgAttachments copy])
            if ([old[@"replaces"] longLongValue] == self.rgSwapTarget) { [self.rgAttachments removeObject:old]; [[RGOutbox shared] drop:(NSMutableDictionary *)old]; }
        a[@"replaces"] = @(self.rgSwapTarget);
        self.rgSwapTarget = 0;
    }
    [self.rgAttachments addObject:a];
    [self showAttachments];
    return a;
}

// Prepared (on the prep queue). 1.3.0: the file goes into the outbox's
// folder, where the upload and the message shown while it waits read it,
// also after the app was closed; a video gets its first frame there too.
// Once sent, the message shows them instead of a download button
// (1.1.18). temp: a library video's export, moved there.
- (void)prepared:(NSMutableDictionary *)a data:(NSData *)data thumb:(UIImage *)thumb duration:(long)duration video:(BOOL)video temp:(NSString *)temp {
    NSFileManager *fm = [[NSFileManager alloc] init];
    NSString *file = nil, *preview = nil;
    CGSize size = CGSizeZero;
    if (data) {
        NSString *stem = [[RGOutbox folder] stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%.0f-%u", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random()]];
        file = [stem stringByAppendingString:video ? @".mp4" : @".jpg"];
        if (!(temp ? [fm moveItemAtPath:temp toPath:file error:NULL] : [data writeToFile:file atomically:NO])) file = nil;
        if (file && video) {
            AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file] options:nil]];
            gen.appliesPreferredTrackTransform = YES;
            gen.maximumSize = CGSizeMake(640, 640);
            CGImageRef frame = [gen copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
            if (frame) {
                size = CGSizeMake(CGImageGetWidth(frame), CGImageGetHeight(frame));
                preview = [stem stringByAppendingString:@"-preview.jpg"];
                if (![UIImageJPEGRepresentation([UIImage imageWithCGImage:frame], 0.8f) writeToFile:preview atomically:NO]) preview = nil;
                CGImageRelease(frame);
            }
        } else if (file) {
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:file], NULL);
            if (source) {
                NSDictionary *props = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
                size = CGSizeMake([props[(__bridge id)kCGImagePropertyPixelWidth] floatValue], [props[(__bridge id)kCGImagePropertyPixelHeight] floatValue]);
                CFRelease(source);
            }
        }
    }
    if (temp && !file) [fm removeItemAtPath:temp error:NULL];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (thumb) a[@"thumb"] = thumb;
        if (duration > 0) a[@"duration"] = @(duration);
        if (!file) {
            a[@"state"] = @"error";
            a[@"hard"] = @YES;
            a[@"error"] = RGL(@"This photo or video couldn't be read.");
            [self showAttachments];
            [[RGOutbox shared] kick];   // (sent already: it says so)
            return;
        }
        a[@"file"] = file;
        a[@"local"] = file;
        if ([a[@"pendingFile"] boolValue]) {
            // (1.11.0: taken with the camera in the files mode.)
            [a removeObjectForKey:@"pendingFile"];
            a[@"asFile"] = @YES;
            a[@"fileName"] = video ? @"video.mp4" : @"photo.jpg";
        }
        if (preview) a[@"preview"] = preview;
        if (size.width > 0 && size.height > 0) { a[@"w"] = @(size.width); a[@"h"] = @(size.height); }
        a[@"state"] = @"uploading";
        [self showAttachments];
        [[RGOutbox shared] upload:a chat:self.rgChatId];
    });
}

+ (void)dropLocal:(NSDictionary *)a {
    for (NSString *k in @[@"local", @"preview"])
        if ([a[k] isKindOfClass:[NSString class]]) [[NSFileManager defaultManager] removeItemAtPath:a[k] error:NULL];
}

// Our newest photos and videos that weren't there before sending get the
// files from the phone (in order: an album's items as picked). Done on
// every answer while it's sending and once it's sent (the links change);
// dropped when they're all sent, or after 10 minutes.
- (void)matchSent:(NSArray *)messages {
    if (!self.rgSentLocal.count) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    for (NSDictionary *p in [self.rgSentLocal copy]) {
        NSArray *locals = p[@"locals"];
        NSMutableArray *found = [NSMutableArray array];
        for (NSDictionary *m in messages) {
            if (![m[@"out"] boolValue] || m[@"uid"] || ![m[@"photo"] isKindOfClass:[NSDictionary class]] || [p[@"before"] containsObject:m[@"id"] ?: @0]) continue;
            [found addObject:m];
        }
        [found sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [x[@"id"] compare:y[@"id"]]; }];
        BOOL allSent = NO;
        if (found.count >= locals.count) {
            NSArray *mine = [found subarrayWithRange:NSMakeRange(found.count - locals.count, locals.count)];
            allSent = YES;
            for (NSUInteger i = 0; i < locals.count; i++) {
                NSDictionary *l = locals[i], *photo = mine[i][@"photo"];
                BOOL video = [l[@"kind"] isEqual:@"video"];
                if (video != [photo[@"video"] boolValue]) { allSent = NO; continue; }
                NSString *picture = video ? l[@"preview"] : l[@"local"];
                if ([picture isKindOfClass:[NSString class]]) {
                    if ([photo[@"src"] length]) [RGImages useLocal:picture forURL:photo[@"src"]];
                    if ([photo[@"full"] length]) [RGImages useLocal:picture forURL:photo[@"full"]];
                }
                if (video && [l[@"local"] isKindOfClass:[NSString class]] && [photo[@"media"] isKindOfClass:[NSDictionary class]])
                    [[RGMedia shared] useLocal:l[@"local"] for:photo[@"media"]];
                NSString *src = [photo[@"src"] isKindOfClass:[NSString class]] ? photo[@"src"] : @"";
                NSRange u = [src rangeOfString:@"?u="];
                if (![mine[i][@"state"] isEqual:@"sent"] || u.location == NSNotFound || NSMaxRange(u) >= src.length) allSent = NO;
            }
        }
        if (allSent || now > [p[@"until"] doubleValue]) {
            // (What's needed was copied in; the temporary files go.)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                for (NSDictionary *l in locals) [RGChatViewController dropLocal:l];
            });
            [self.rgSentLocal removeObject:p];
        }
    }
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    [self dismissViewControllerAnimated:YES completion:nil];
    BOOL video = [info[UIImagePickerControllerMediaType] isEqualToString:@"public.movie"];
    NSURL *url = info[UIImagePickerControllerMediaURL];
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    if (video ? !url : !image) return;
    if (self.rgAttachments.count >= kMaxAttachments) return;
    NSMutableDictionary *a = [self newAttachment:video];
    if (self.rgAsFiles) a[@"pendingFile"] = @YES;   // (1.11.0: made a file once it's prepared)
    dispatch_async([RGChatViewController prepQueue], ^{
        UIImage *thumb = nil;
        if (video) {
            NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
            [self prepared:a data:data thumb:[RGChatViewController frameOf:asset] duration:(long)CMTimeGetSeconds(asset.duration) video:YES temp:nil];
        } else {
            NSData *data = [RGChatViewController jpegOf:image thumb:&thumb];
            [self prepared:a data:data thumb:thumb duration:0 video:NO temp:nil];
        }
    });
}

// A video's first frame, as the row's square.
+ (UIImage *)frameOf:(AVAsset *)asset {
    AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
    gen.appliesPreferredTrackTransform = YES;
    gen.maximumSize = CGSizeMake(240, 240);
    CGImageRef frame = [gen copyCGImageAtTime:CMTimeMake(0, 1) actualTime:NULL error:NULL];
    if (!frame) return nil;
    UIImage *thumb = [RGChatViewController square:[UIImage imageWithCGImage:frame] side:112];
    CGImageRelease(frame);
    return thumb;
}

// One from the library picker: a photo at full size made upright, or a
// video made into a 640 x 480 MP4 (like the camera's) in a temporary file.
- (void)addAsset:(ALAsset *)asset {
    if (self.rgAttachments.count >= kMaxAttachments) return;
    // (1.11.0: in the files mode, picks go as files.)
    if (self.rgAsFiles) { [self addAssetAsFile:asset]; return; }
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    [self prepareAsset:asset into:[self newAttachment:video]];
}

- (void)prepareAsset:(ALAsset *)asset into:(NSMutableDictionary *)a {
    BOOL video = [[asset valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    a[@"asset"] = asset;   // (1.11.0: to go as a file instead, from the original)
    a[@"thumb"] = [RGChatViewController square:[UIImage imageWithCGImage:asset.thumbnail] side:112];
    [self showAttachments];
    dispatch_async([RGChatViewController prepQueue], ^{
        ALAssetRepresentation *rep = asset.defaultRepresentation;
        if (!video) {
            @autoreleasepool {
                CGImageRef full = rep.fullResolutionImage;
                UIImage *image = full ? [UIImage imageWithCGImage:full scale:1 orientation:(UIImageOrientation)rep.orientation] : nil;
                NSData *data = image ? [RGChatViewController jpegOf:image thumb:NULL] : nil;
                [self prepared:a data:data thumb:nil duration:0 video:NO temp:nil];
            }
            return;
        }
        long duration = (long)[[asset valueForProperty:ALAssetPropertyDuration] doubleValue];
        AVURLAsset *source = [AVURLAsset URLAssetWithURL:rep.url options:nil];
        AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:source presetName:AVAssetExportPreset640x480];
        NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"rg-%.0f-%u.mp4", [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random()]];
        export.outputURL = [NSURL fileURLWithPath:temp];
        export.outputFileType = AVFileTypeMPEG4;
        export.shouldOptimizeForNetworkUse = YES;
        // (One export at a time: the queue waits for it.)
        dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        [export exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(finished); }];
        dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
        NSData *data = export.status == AVAssetExportSessionStatusCompleted
            ? [NSData dataWithContentsOfFile:temp options:NSDataReadingMappedIfSafe error:NULL] : nil;
        [self prepared:a data:data thumb:nil duration:duration video:YES temp:temp];
    });
}

+ (UIImage *)square:(UIImage *)image side:(CGFloat)side {
    CGSize s = image.size;
    CGFloat scale = side / MIN(s.width, s.height);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 1);
    [image drawInRect:CGRectMake((side - s.width * scale) / 2, (side - s.height * scale) / 2, s.width * scale, s.height * scale)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

// The row of picked ones: each with a ✕, and its state over it.
- (void)showAttachments {
    BOOL had = !self.rgAttach.hidden;
    if (!self.rgAttachments.count) self.rgAsFiles = self.rgFilesApart = NO;   // (1.11.0: the next ones start as photos)
    [self updateSendLook];
    for (UIView *v in [self.rgAttach.subviews copy]) if (v.tag == 9) [v removeFromSuperview];
    CGFloat x = 8, side = 54;
    for (NSUInteger i = 0; i < self.rgAttachments.count; i++) {
        NSDictionary *a = self.rgAttachments[i];
        UIView *box = [[UIView alloc] initWithFrame:CGRectMake(x, 8, side + 6, side + 4)];
        box.tag = 9;
        UIImageView *pic = [[UIImageView alloc] initWithFrame:CGRectMake(0, 4, side, side)];
        pic.image = a[@"thumb"];
        pic.backgroundColor = RGColor(0xc7ced6, 0x2a323c);
        [box addSubview:pic];
        NSString *state = a[@"state"];
        NSString *label = [state isEqualToString:@"preparing"] ? @"..." :
            [state isEqualToString:@"waiting"] ? @"◷" :
            [state isEqualToString:@"processing"] || [state isEqualToString:@"uploading"] ? [NSString stringWithFormat:@"%d%%", (int)roundf([a[@"progress"] floatValue] * 100)] :
            [state isEqualToString:@"error"] ? @"!" : nil;
        if (label) {
            UILabel *l = [[UILabel alloc] initWithFrame:pic.frame];
            l.text = label;
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [UIFont boldSystemFontOfSize:15];
            l.textColor = [UIColor whiteColor];
            l.backgroundColor = [UIColor colorWithWhite:0 alpha:[state isEqualToString:@"error"] ? 0.6 : 0.45];
            [box addSubview:l];
        } else if ([a[@"asFile"] boolValue]) {
            // (1.11.0) Sent as a file: says so.
            UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, side - 14, side, 14)];
            l.text = @"FILE";
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [UIFont boldSystemFontOfSize:10];
            l.textColor = [UIColor whiteColor];
            l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
            [box addSubview:l];
        } else if ([a[@"kind"] isEqual:@"video"]) {
            long d = [a[@"duration"] longValue];
            UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, side - 12, side - 3, 14)];
            l.text = [NSString stringWithFormat:@"%ld:%02ld", d / 60, d % 60];
            l.textAlignment = NSTextAlignmentRight;
            l.font = [UIFont boldSystemFontOfSize:11];
            l.textColor = [UIColor whiteColor];
            l.shadowColor = [UIColor colorWithWhite:0 alpha:0.8];
            l.shadowOffset = CGSizeMake(0, 1);
            l.backgroundColor = [UIColor clearColor];
            [box addSubview:l];
        }
        if ([a[@"spoiler"] boolValue]) {
            // (1.11.0) Hidden with a spoiler: dimmed, and says so.
            UILabel *l = [[UILabel alloc] initWithFrame:pic.frame];
            l.text = RGL(@"Spoiler");
            l.textAlignment = NSTextAlignmentCenter;
            l.font = [UIFont boldSystemFontOfSize:11];
            l.textColor = [UIColor whiteColor];
            l.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.75];
            [box addSubview:l];
        }
        // (1.11.0) A tap: Edit Photo, the spoiler.
        UIButton *open = [UIButton buttonWithType:UIButtonTypeCustom];
        open.frame = pic.frame;
        open.tag = i;
        [open addTarget:self action:@selector(attachmentTapped:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:open];
        UIButton *remove = [UIButton buttonWithType:UIButtonTypeCustom];
        remove.frame = CGRectMake(side - 16, -4, 26, 26);
        remove.tag = i;
        [remove setImage:[self removeImage] forState:UIControlStateNormal];
        [remove addTarget:self action:@selector(removeAttachment:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:remove];
        [self.rgAttach addSubview:box];
        x += side + 10;
    }
    if (self.rgAttachments.count) {
        // (1.11.0) "...": all as files or not, all with a spoiler or not.
        UIButton *more = [UIButton buttonWithType:UIButtonTypeCustom];
        more.frame = CGRectMake(x - 2, 12, 44, side);
        more.tag = 9;
        more.accessibilityLabel = RGL(@"More");
        [more setImage:[RGChatViewController moreDots] forState:UIControlStateNormal];
        [more addTarget:self action:@selector(attachMoreTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.rgAttach addSubview:more];
        x += 44;
    }
    self.rgAttach.contentSize = CGSizeMake(x, kAttachHeight);
    if (had != (self.rgAttachments.count > 0)) {
        BOOL atBottom = [self isAtBottom];
        [self layoutForKeyboard];
        if (atBottom) [self scrollToBottom:NO];
    }
}

// A small dark circle with a white ✕.
- (UIImage *)removeImage {
    static UIImage *made;
    if (made) return made;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 26), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor colorWithWhite:0 alpha:0.65] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(5, 5, 16, 16));
    UIBezierPath *x = [UIBezierPath bezierPath];
    [x moveToPoint:CGPointMake(10, 10)]; [x addLineToPoint:CGPointMake(16, 16)];
    [x moveToPoint:CGPointMake(16, 10)]; [x addLineToPoint:CGPointMake(10, 16)];
    x.lineWidth = 1.6;
    x.lineCapStyle = kCGLineCapRound;
    [[UIColor whiteColor] setStroke];
    [x stroke];
    made = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return made;
}

// 1.11.0: three gray dots in a light circle, the row's "...".
+ (UIImage *)moreDots {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(34, 34), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [RGColor(0xdfe4ea, 0x2a323c) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(0, 0, 34, 34));
    [RGColor(0x6d7884, 0x8b96a2) setFill];
    for (int i = 0; i < 3; i++) CGContextFillEllipseInRect(c, CGRectMake(8 + i * 7.5f, 15, 4, 4));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)attachMoreTapped {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    // (1.18.1: only to a kind that may be sent.)
    BOOL asMedia = [self may:@"photos"] || [self may:@"videos"];
    if (self.rgAsFiles ? asMedia : [self may:@"files"])
        [sheet addButtonWithTitle:self.rgAsFiles ? RGL(@"Send as Photos and Videos") : RGL(@"Send as Files")];
    // (1.12.0) Files: a group (one message, like Telegram's), or one by one.
    if (self.rgAsFiles && self.rgAttachments.count > 1) [sheet addButtonWithTitle:self.rgFilesApart ? RGL(@"Send as a Group") : RGL(@"Send Separately")];
    if (!self.rgAsFiles) {
        BOOL all = YES;
        for (NSDictionary *a in self.rgAttachments) if (![a[@"spoiler"] boolValue]) all = NO;
        [sheet addButtonWithTitle:all ? RGL(@"Remove All Spoilers") : RGL(@"Hide All with Spoiler")];
    }
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kAttachMoreSheet;
    [self.rgInput resignFirstResponder];
    [sheet showInView:self.view];
}

- (void)attachmentTapped:(UIButton *)b {
    if (b.tag >= (NSInteger)self.rgAttachments.count) return;
    NSMutableDictionary *a = self.rgAttachments[b.tag];
    if ([a[@"asFile"] boolValue]) { [self attachMoreTapped]; return; }   // (files: only the row's choices)
    self.rgSheetAttachment = a;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    if ([a[@"kind"] isEqual:@"photo"] && [a[@"local"] isKindOfClass:[NSString class]]) [sheet addButtonWithTitle:RGL(@"Edit Photo")];
    [sheet addButtonWithTitle:[a[@"spoiler"] boolValue] ? RGL(@"Remove Spoiler") : RGL(@"Hide with Spoiler")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kAttachItemSheet;
    [self.rgInput resignFirstResponder];
    [sheet showInView:self.view];
}

// All of them as files, or back to photos and videos: each goes up again
// (library ones from the original, the camera's from what was made).
- (void)setAsFiles:(BOOL)on {
    self.rgAsFiles = on;
    for (NSMutableDictionary *a in [self.rgAttachments copy]) {
        if ([a[@"asFile"] boolValue] == on) continue;
        NSUInteger at = [self.rgAttachments indexOfObjectIdenticalTo:a];
        if (at == NSNotFound) continue;
        BOOL video = [a[@"kind"] isEqual:@"video"];
        ALAsset *asset = a[@"asset"];
        NSString *file = [a[@"file"] isKindOfClass:[NSString class]] ? a[@"file"] : nil;
        if (!asset && !file) {   // (the camera's, still being made)
            if (on) a[@"pendingFile"] = @YES; else [a removeObjectForKey:@"pendingFile"];
            continue;
        }
        NSMutableDictionary *n = [@{ @"kind": video ? @"video" : @"photo", @"state": @"preparing" } mutableCopy];
        if (a[@"thumb"]) n[@"thumb"] = a[@"thumb"];
        if (a[@"duration"]) n[@"duration"] = a[@"duration"];
        // (Its file is copied before the old one goes with its upload.)
        NSString *copy = nil;
        if (!asset) {
            copy = [[RGOutbox folder] stringByAppendingPathComponent:[NSString stringWithFormat:@"%.0f-%u.%@",
                [NSDate timeIntervalSinceReferenceDate] * 1000, arc4random(), video ? @"mp4" : @"jpg"]];
            if (![[NSFileManager defaultManager] copyItemAtPath:file toPath:copy error:NULL]) copy = nil;
            if (!copy) continue;
        }
        [[RGOutbox shared] drop:a];
        [self.rgAttachments replaceObjectAtIndex:at withObject:n];
        if (asset) {
            if (on) [self copyAsset:asset into:n]; else [self prepareAsset:asset into:n];
        } else if (on) {
            n[@"asFile"] = @YES;
            n[@"fileName"] = video ? @"video.mp4" : @"photo.jpg";
            n[@"file"] = copy;
            n[@"state"] = @"uploading";
            [[RGOutbox shared] upload:n chat:self.rgChatId];
        } else {
            dispatch_async([RGChatViewController prepQueue], ^{
                NSData *data = [NSData dataWithContentsOfFile:copy];
                [self prepared:n data:data thumb:nil duration:[n[@"duration"] longValue] video:video temp:nil];
                [[NSFileManager defaultManager] removeItemAtPath:copy error:NULL];
            });
        }
    }
    [self showAttachments];
}

// 1.11.0: the photo in the editor; an edited one takes its place (and
// goes up again: the old upload is dropped).
- (void)editAttachment:(NSMutableDictionary *)a {
    if (!a || [self.rgAttachments indexOfObjectIdenticalTo:a] == NSNotFound) return;
    UIImage *image = [a[@"local"] isKindOfClass:[NSString class]] ? [UIImage imageWithContentsOfFile:a[@"local"]] : nil;
    if (!image) return;
    [self.rgInput resignFirstResponder];
    __weak RGChatViewController *weakSelf = self;
    RGPhotoEditor *editor = [[RGPhotoEditor alloc] initWithImage:image done:^(UIImage *edited) {
        RGChatViewController *me = weakSelf;
        NSUInteger at = [me.rgAttachments indexOfObjectIdenticalTo:a];
        if (!me || at == NSNotFound) return;
        NSMutableDictionary *n = [@{ @"kind": @"photo", @"state": @"preparing" } mutableCopy];
        n[@"thumb"] = [RGChatViewController square:edited side:112];
        if (a[@"spoiler"]) n[@"spoiler"] = a[@"spoiler"];
        [[RGOutbox shared] drop:a];
        [me.rgAttachments replaceObjectAtIndex:at withObject:n];
        [me showAttachments];
        dispatch_async([RGChatViewController prepQueue], ^{
            NSData *data = UIImageJPEGRepresentation(edited, 0.85f);
            [me prepared:n data:data thumb:nil duration:0 video:NO temp:nil];
        });
    }];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)removeAttachment:(UIButton *)b {
    if (b.tag < (NSInteger)self.rgAttachments.count) {
        [[RGOutbox shared] drop:self.rgAttachments[b.tag]];
        [self.rgAttachments removeObjectAtIndex:b.tag];
    }
    [self showAttachments];
}

#pragma mark - info, senders, reactions (0.9.8)

- (void)openInfo {
    NSMutableDictionary *chat = [@{ @"id": @(self.rgChatId), @"title": self.rgTitleLabel.text ?: self.rgTitleText ?: @"",
        @"color": @(self.rgColor), @"saved": @(self.rgSaved) } mutableCopy];
    if (self.rgPhotoURL) chat[@"photo"] = self.rgPhotoURL;
    [self.rgInput resignFirstResponder];
    [self.navigationController pushViewController:[[RGInfoViewController alloc] initWithChat:chat] animated:YES];
}

- (void)serviceTapped:(UITapGestureRecognizer *)tap {
    // (1.10.7: this tap won over the select one, so in Select it picks.)
    if (self.rgSelecting) { [self selectTapped:tap]; return; }
    if (self.rgPeek) return;
    CGPoint p = [tap locationInView:self.rgTable];
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:p];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return;
    NSDictionary *row = self.rgRows[path.row];
    if (![row[@"kind"] isEqual:@"service"]) return;
    CGRect cell = [self.rgTable rectForRowAtIndexPath:path];
    // 1.18.0: the new group photo's circle opens the chat's photos.
    if (row[@"photoFrame"] && CGRectContainsPoint(CGRectInset([row[@"photoFrame"] CGRectValue], -6, -6), CGPointMake(p.x - cell.origin.x, p.y - cell.origin.y))) {
        [self.rgInput resignFirstResponder];
        NSString *src = [row[@"photo"][@"src"] isKindOfClass:[NSString class]] ? row[@"photo"][@"src"] : @"";
        [RGPhotoViewer showPhotosOfChat:self.rgChatId fallback:src.length ? @{ @"full": src, @"src": src } : nil from:self];
        return;
    }
    if (!row[@"links"]) return;
    NSDictionary *link = [RGMessageCell serviceLinkIn:row at:CGPointMake(p.x - cell.origin.x, p.y - cell.origin.y)];
    if (!link) return;
    [self.rgInput resignFirstResponder];
    [RGInfoViewController openSender:@{ @"senderId": link[@"id"] ?: @0, @"senderChat": @([link[@"chat"] boolValue]) } from:self];
}

- (void)messageCell:(RGMessageCell *)cell openSender:(NSDictionary *)message {
    [self.rgInput resignFirstResponder];
    [RGInfoViewController openSender:message from:self];
}

- (void)messageCell:(RGMessageCell *)cell react:(NSString *)emoji message:(long long)messageId on:(BOOL)on {
    [self react:@{ @"emoji": emoji } message:messageId on:on];
}

// Shown at once (ours replaces our other one, like Telegram without
// Premium), then sent; the next answer brings Telegram's counts.
// Reactions just set (1.4.4): message id -> { emoji, pic, on, at }. They're
// laid over every answer until the server's shows them (10 s at most): an
// answer that came while the reaction was still on its way took it off
// for a moment, and it came back with the next one.
// (1.14.1) The same emoji with or without U+FE0F (Telegram sends ❤ bare,
// a picker can have ❤️): compared exactly, ours never matched and stayed
// laid over beside Telegram's.
static BOOL sameEmoji(id a, id b) {
    if (![a isKindOfClass:[NSString class]] || ![b isKindOfClass:[NSString class]]) return NO;
    if ([a isEqualToString:b]) return YES;
    NSString *vs = @"️";
    return [[a stringByReplacingOccurrencesOfString:vs withString:@""] isEqualToString:[b stringByReplacingOccurrencesOfString:vs withString:@""]];
}

// Our face on a pill, as the server would give it (1.14.1): { id, name,
// photo, color } from the account's profile, or nil.
static NSDictionary *ourFace(void) {
    NSDictionary *me = [RGAccounts currentMe];
    if (![me[@"id"] longLongValue]) return nil;
    NSNumber *color = [me[@"color"] isKindOfClass:[NSNumber class]] && [me[@"color"] integerValue] >= 0 && [me[@"color"] integerValue] <= 6 ? me[@"color"] : @(-1);
    return @{ @"id": me[@"id"], @"chat": @NO, @"name": [me[@"name"] isKindOfClass:[NSString class]] ? me[@"name"] : @"",
        @"photo": [me[@"photo"] isKindOfClass:[NSString class]] ? me[@"photo"] : @"", @"color": color };
}

// A pill changed by us (count and chosen already set): our face put in or
// taken out of its `who`, so it shows at once with ours, like Telegram's
// apps after their answer. faces: the message shows faces at all (it had
// them, or had no reactions). Faces only while they cover the count.
static void putOurFace(NSMutableDictionary *pill, BOOL on, BOOL faces) {
    NSMutableArray *who = [NSMutableArray array];
    NSDictionary *face = ourFace();
    long long myId = [face[@"id"] longLongValue];
    for (NSDictionary *w in ([pill[@"who"] isKindOfClass:[NSArray class]] ? pill[@"who"] : @[]))
        if (!([w[@"id"] longLongValue] == myId && ![w[@"chat"] boolValue])) [who addObject:w];
    if (on && face) [who insertObject:face atIndex:0];
    if (faces && face && who.count && (long)who.count >= [pill[@"count"] longValue]) pill[@"who"] = who;
    else [pill removeObjectForKey:@"who"];
}

// Does the message show faces on its pills (1.14.1)? Yes when one of them
// has them, or it has no reactions yet, and with the new total under 4
// (the server's rule; private chats always).
- (BOOL)facesFor:(NSDictionary *)message total:(long)total {
    // (Never in channels: they don't say who reacted.)
    if ([message[@"noFaces"] boolValue] || self.rgChannel) return NO;
    NSArray *pills = [message[@"reactions"] isKindOfClass:[NSArray class]] ? message[@"reactions"] : @[];
    BOOL any = !pills.count;
    for (NSDictionary *r in pills) if ([r[@"who"] isKindOfClass:[NSArray class]] && [r[@"who"] count]) any = YES;
    return any && (total < 4 || self.rgChatId > 0);
}

- (NSArray *)withPendingReactions:(NSArray *)messages {
    if (!self.rgPendingReactions.count) return messages;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSMutableDictionary *byMessage = [NSMutableDictionary dictionary];
    for (NSString *key in [self.rgPendingReactions allKeys]) {
        NSDictionary *p = self.rgPendingReactions[key];
        if (now - [p[@"at"] doubleValue] > 30) { [self.rgPendingReactions removeObjectForKey:key]; continue; }
        if (!byMessage[p[@"msg"]]) byMessage[p[@"msg"]] = [NSMutableArray array];
        [byMessage[p[@"msg"]] addObject:key];
    }
    NSMutableArray *out = nil;
    for (NSUInteger i = 0; i < messages.count; i++) {
        NSDictionary *m = messages[i];
        if (![m isKindOfClass:[NSDictionary class]] || ![m[@"id"] isKindOfClass:[NSNumber class]]) continue;
        NSArray *keys = byMessage[m[@"id"]];
        if (!keys) continue;
        NSArray *list = [m[@"reactions"] isKindOfClass:[NSArray class]] ? m[@"reactions"] : @[];
        BOOL changedAny = NO;
        for (NSString *key in keys) {
            NSDictionary *p = self.rgPendingReactions[key];
            BOOL on = [p[@"on"] boolValue];
            BOOL already = NO;
            for (NSDictionary *r in list) if (sameEmoji(r[@"emoji"], p[@"emoji"]) && [r[@"chosen"] boolValue]) already = YES;
            // (Kept for its 30 s even when an answer shows it: a later
            // answer can come without it again, Telegram's own echo of an
            // older state; 1.14.1: 10 s let it go too early.)
            long total = 0;
            for (NSDictionary *r in list) total += [r[@"count"] longValue];
            BOOL faces = [self facesFor:m total:total + (already == on ? 0 : on ? 1 : -1)];
            if (already == on) {
                // (Shown, but its faces may still lack ours: put it in.)
                NSMutableArray *next = [NSMutableArray array];
                BOOL fixed = NO;
                for (NSDictionary *r in list) {
                    NSMutableDictionary *c = [r mutableCopy];
                    if (sameEmoji(c[@"emoji"], p[@"emoji"]) && [c[@"who"] isKindOfClass:[NSArray class]]) {
                        putOurFace(c, on, faces);
                        if (![c isEqual:r]) fixed = YES;
                    }
                    [next addObject:c];
                }
                if (fixed) { list = next; changedAny = YES; }
                continue;
            }
            NSMutableArray *next = [NSMutableArray array];
            BOOL found = NO;
            for (NSDictionary *r in list) {
                NSMutableDictionary *c = [r mutableCopy];
                if (sameEmoji(c[@"emoji"], p[@"emoji"])) {
                    found = YES;
                    c[@"chosen"] = @(on);
                    c[@"count"] = @(MAX(0, [c[@"count"] longValue] + (on ? 1 : -1)));
                    if ([c[@"count"] longValue] <= 0) continue;
                    putOurFace(c, on, faces);   // (1.14.1: ours, not the count)
                }
                [next addObject:c];
            }
            if (!found && on) {
                NSMutableDictionary *c = [@{ @"emoji": p[@"emoji"], @"pic": p[@"pic"] ?: @"", @"count": @1, @"chosen": @YES } mutableCopy];
                putOurFace(c, YES, faces);
                [next addObject:c];
            }
            list = next;
            changedAny = YES;
        }
        if (!changedAny) continue;
        if (!out) out = [messages mutableCopy];
        NSMutableDictionary *changed = [m mutableCopy];
        changed[@"reactions"] = list;
        out[i] = changed;
    }
    return out ?: messages;
}

// A message as it is right after our tap (1.14.1: shared by the list and
// the post atop comments): ours set or taken back, the count moved, our
// face in or out.
- (NSDictionary *)message:(NSDictionary *)m reacting:(NSString *)emoji pic:(NSString *)pic on:(BOOL)on {
    NSMutableArray *list = [NSMutableArray array];
    NSArray *before = [m[@"reactions"] isKindOfClass:[NSArray class]] ? m[@"reactions"] : @[];
    // (1.14.1: the new total decides whether faces show, like the server.)
    long total = 0;
    BOOL found = NO;
    for (NSDictionary *r in before) {
        BOOL same = sameEmoji(r[@"emoji"], emoji);
        if (same) found = YES;
        total += [r[@"count"] longValue];
        if ([r[@"chosen"] boolValue] && (same ? !on : !rgPremium)) total--;
        if (same && on && ![r[@"chosen"] boolValue]) total++;
    }
    if (!found && on) total++;
    BOOL faces = [self facesFor:m total:total];
    for (NSDictionary *r in before) {
        NSMutableDictionary *c = [r mutableCopy];
        BOOL same = sameEmoji(c[@"emoji"], emoji);
        // (Without Premium one reaction each: a new one takes ours back.
        // With it, only this one changes, 1.4.4. 1.14.1: our face goes
        // in or out at once, no count in between.)
        if ([c[@"chosen"] boolValue] && (same ? !on : !rgPremium)) { c[@"chosen"] = @NO; c[@"count"] = @([c[@"count"] longValue] - 1); putOurFace(c, NO, faces); }
        if (same && on && ![r[@"chosen"] boolValue]) { c[@"chosen"] = @YES; c[@"count"] = @([c[@"count"] longValue] + 1); putOurFace(c, YES, faces); }
        if ([c[@"count"] longValue] > 0) [list addObject:c];
    }
    if (!found && on) {
        NSMutableDictionary *c = [@{ @"emoji": emoji, @"pic": pic ?: @"", @"count": @1, @"chosen": @YES } mutableCopy];
        putOurFace(c, YES, faces);
        [list addObject:c];
    }
    NSMutableDictionary *changed = [m mutableCopy];
    changed[@"reactions"] = list;
    return changed;
}

// The post atop comments with one item replaced (1.14.1).
- (void)setRootItem:(long long)messageId reactions:(NSArray *)reactions orMessage:(NSDictionary *)message {
    NSMutableArray *r = [self.rgRoot mutableCopy];
    for (NSUInteger i = 0; i < r.count; i++) {
        if ([r[i][@"id"] longLongValue] != messageId) continue;
        if (message) r[i] = message;
        else { NSMutableDictionary *c = [r[i] mutableCopy]; c[@"reactions"] = reactions; r[i] = c; }
    }
    self.rgRoot = r;
}

- (void)react:(NSDictionary *)reaction message:(long long)messageId on:(BOOL)on {
    NSString *emoji = reaction[@"emoji"];
    if (!self.rgPendingReactions) self.rgPendingReactions = [NSMutableDictionary dictionary];
    // (Premium can have several: each is laid over on its own.)
    NSString *pendingKey = [NSString stringWithFormat:@"%lld|%@", messageId, emoji ?: @""];
    self.rgPendingReactions[pendingKey] = @{ @"msg": @(messageId), @"emoji": emoji ?: @"", @"pic": reaction[@"pic"] ?: @"", @"on": @(on),
        @"at": @([NSDate timeIntervalSinceReferenceDate]) };
    // (1.14.1) The post atop comments: changed there, and the reaction goes
    // to the channel's post (reactChat / reactMsg), not the discussion
    // group's copy of it.
    NSDictionary *rootItem = nil;
    if ([self.rgRootIds containsObject:@(messageId)])
        for (NSDictionary *m in self.rgRoot) if ([m[@"id"] longLongValue] == messageId) rootItem = m;
    NSString *path = [self path:@"/react"];
    long long target = messageId;
    if (rootItem) {
        [self setRootItem:messageId reactions:nil orMessage:[self message:rootItem reacting:emoji pic:reaction[@"pic"] on:on]];
        [self showMessages:self.rgMessages];
        if ([rootItem[@"reactChat"] longLongValue] && [rootItem[@"reactMsg"] longLongValue]) {
            path = [NSString stringWithFormat:@"/api/v1/chat/%lld/react", [rootItem[@"reactChat"] longLongValue]];
            target = [rootItem[@"reactMsg"] longLongValue];
        }
    } else {
        NSMutableArray *messages = [self.rgMessages mutableCopy];
        for (NSUInteger i = 0; i < messages.count; i++) {
            if ([messages[i][@"id"] longLongValue] != messageId) continue;
            messages[i] = [self message:messages[i] reacting:emoji pic:reaction[@"pic"] on:on];
            [self showMessages:messages];
            break;
        }
    }
    [[RGAPI shared] post:path fields:@{ @"msg": @(target), @"emoji": emoji, @"on": on ? @"1" : @"0" }
        done:^(NSInteger status, id json, NSString *error) {
        NSMutableDictionary *p = [self.rgPendingReactions[pendingKey] mutableCopy];
        if (p && [p[@"on"] boolValue] == on) {
            if (status >= 300 || status == 0) [self.rgPendingReactions removeObjectForKey:pendingKey];
            else { p[@"sent"] = @YES; self.rgPendingReactions[pendingKey] = p; }
        }
        if (status >= 300 || status == 0) { [self tell:error ?: RGL(@"Couldn't react.")]; [self load:YES]; return; }
        if (!rootItem) [self recheck:messageId];
        // (1.4.4: the answer has the message's reactions as Telegram's
        // library has them now, ours with Premium included; ours still not
        // in them are laid over until an answer has them, or 30 s pass:
        // in topics Telegram can take a while.)
        NSArray *now = [json isKindOfClass:[NSDictionary class]] && [json[@"reactions"] isKindOfClass:[NSArray class]] ? json[@"reactions"] : nil;
        if (now) {
            // Our earlier ones this answer doesn't show were replaced (one
            // reaction without Premium): not laid over any more.
            for (NSString *key in [self.rgPendingReactions allKeys]) {
                NSDictionary *q = self.rgPendingReactions[key];
                if ([key isEqual:pendingKey] || [q[@"msg"] longLongValue] != messageId || ![q[@"sent"] boolValue]) continue;
                BOOL shown = NO;
                for (NSDictionary *r in now) if (sameEmoji(r[@"emoji"], q[@"emoji"]) && [r[@"chosen"] boolValue]) shown = YES;
                if (shown != [q[@"on"] boolValue]) [self.rgPendingReactions removeObjectForKey:key];
            }
            if (rootItem) {
                [self setRootItem:messageId reactions:now orMessage:nil];
                [self showMessages:self.rgMessages];
            } else {
                NSMutableArray *list = [self.rgMessages mutableCopy];
                for (NSUInteger i = 0; i < list.count; i++) {
                    if (![list[i] isKindOfClass:[NSDictionary class]] || [list[i][@"id"] longLongValue] != messageId) continue;
                    NSMutableDictionary *changed = [list[i] mutableCopy];
                    changed[@"reactions"] = now;
                    list[i] = changed;
                    [self showMessages:list];
                    break;
                }
            }
        }
        [self load:YES];
    }];
}


#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.rgSuggest) return self.rgSuggestions.count;
    return self.rgRows.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.rgSuggest) return 40;
    return [RGMessageCell prepare:self.rgRows[indexPath.row] width:tableView.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.rgSuggest) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"member"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"member"];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
            cell.detailTextLabel.font = [UIFont systemFontOfSize:14];
            cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
            cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
            UIView *back = [[UIView alloc] init];
            back.backgroundColor = RGColor(0xffffff, 0x1b2128);
            cell.backgroundView = back;
            cell.textLabel.backgroundColor = cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        }
        NSDictionary *member = self.rgSuggestions[indexPath.row];
        cell.textLabel.text = [member[@"name"] isKindOfClass:[NSString class]] ? member[@"name"] : @"";
        NSString *username = [member[@"username"] isKindOfClass:[NSString class]] ? member[@"username"] : @"";
        cell.detailTextLabel.text = username.length ? [@"@" stringByAppendingString:username] : @"";
        return cell;
    }
    RGMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"];
    if (!cell) cell = [[RGMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
    cell.rgDelegate = self;
    NSMutableDictionary *row = self.rgRows[indexPath.row];
    [RGMessageCell prepare:row width:tableView.bounds.size.width];
    [cell showRow:row];
    [cell showSelecting:self.rgSelecting selected:self.rgSelecting ? [NSSet setWithArray:self.rgSelected.array] : nil animated:NO];
    if (self.rgPeek) cell.contentView.userInteractionEnabled = NO;   // (1.10.2: a tap opens the chat)
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.rgSuggest) {
        [tableView deselectRowAtIndexPath:indexPath animated:NO];
        [self pickSuggestion:self.rgSuggestions[indexPath.row]];
        return;
    }
    NSDictionary *row = self.rgRows[indexPath.row];
    if (![row[@"kind"] isEqualToString:@"msg"]) return;
    // (1.10.7: in Select a tap only picks; the table's own selection still
    // came through now and then, and the menu opened.)
    if (self.rgSelecting) {
        [tableView deselectRowAtIndexPath:indexPath animated:NO];
        // (No recognizer took the tap: the row itself is picked.)
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - self.rgSelectTapAt >= 0.2) { self.rgSelectTapAt = now; [self selectAt:CGPointMake(NAN, NAN) path:indexPath]; }
        return;
    }
    // (The second tap of a double one selects the row too: no menu then.)
    if ([NSDate timeIntervalSinceReferenceDate] - self.rgDoubleTapAt < 0.5) return;
    if (![RGTheme quickReaction].length || [row[@"msg"][@"uid"] isKindOfClass:[NSString class]]) { [self openMenu:row[@"msg"]]; return; }
    // (1.10.5) A second tap may come: then it's a quick reaction.
    // (Cancelled by name: cancelling openMenu: with a nil object only
    // matches requests made with nil, so the menu still opened.)
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWaitingMenu) object:nil];
    self.rgMenuWaiting = row[@"msg"];
    [self performSelector:@selector(openWaitingMenu) withObject:nil afterDelay:0.3];
}

- (void)openWaitingMenu {
    NSDictionary *m = self.rgMenuWaiting;
    self.rgMenuWaiting = nil;
    if (m && !self.rgSelecting) [self openMenu:m];
}

- (void)doubleTapped:(UITapGestureRecognizer *)g {
    NSString *emoji = [RGTheme quickReaction];
    if (!emoji.length || self.rgSelecting || self.rgPeek) return;
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[g locationInView:self.rgTable]];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return;
    NSDictionary *m = self.rgRows[path.row][@"msg"];
    if (![m isKindOfClass:[NSDictionary class]] || m[@"uid"] || [m[@"service"] isKindOfClass:[NSString class]] || ![m[@"id"] longLongValue]) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWaitingMenu) object:nil];
    self.rgMenuWaiting = nil;
    self.rgDoubleTapAt = [NSDate timeIntervalSinceReferenceDate];
    BOOL mine = NO;
    for (NSDictionary *r in ([m[@"reactions"] isKindOfClass:[NSArray class]] ? m[@"reactions"] : @[]))
        if ([r isKindOfClass:[NSDictionary class]] && [r[@"emoji"] isEqual:emoji] && [r[@"chosen"] boolValue]) mine = YES;
    NSString *pic = @"";
    for (NSDictionary *c in [RGTheme quickReactionChoices]) if ([c[@"emoji"] isEqual:emoji]) pic = c[@"pic"];
    long long target = [m[@"reactId"] longLongValue] ?: [m[@"id"] longLongValue];
    [self react:@{ @"emoji": emoji, @"pic": pic } message:target on:!mine];
}

- (void)messageCell:(RGMessageCell *)cell openPhoto:(NSDictionary *)photo image:(UIImage *)image {
    if ([photo[@"map"] isKindOfClass:[NSDictionary class]]) { [self openMap:photo[@"map"] message:[photo[@"msg"] longLongValue]]; return; }
    [self.rgInput resignFirstResponder];
    NSString *full = [photo[@"full"] length] ? photo[@"full"] : photo[@"src"];
    // Photos swipe through the chat's photos; a video's preview stands alone.
    long long msgId = [photo[@"video"] boolValue] ? 0 : [photo[@"msg"] longLongValue];
    RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithChat:self.rgChatId msg:msgId full:full placeholder:image];
    if (msgId) {
        __weak RGChatViewController *weakSelf = self;
        viewer.onHold = ^(RGPhotoViewer *v, NSDictionary *item, UIImage *held) { [weakSelf viewer:v held:item image:held]; };
    }
    self.rgViewer = viewer;
    [self presentViewController:viewer animated:YES completion:nil];
}

#pragma mark - videos, files, voice (0.8.1)

- (void)messageCell:(RGMessageCell *)cell play:(NSDictionary *)media file:(NSString *)file {
    [self.rgInput resignFirstResponder];
    NSString *kind = media[@"kind"];
    if ([kind isEqual:@"file"]) { [self openDocument:file menu:NO]; return; }
    if ([kind isEqual:@"gif"]) {   // (bigger, still looping: like the website's viewer)
        [self presentViewController:[[RGGifViewer alloc] initWithFile:file] animated:YES completion:nil];
        return;
    }
    [[RGMedia shared] stopAudio];
    MPMoviePlayerViewController *player = [[MPMoviePlayerViewController alloc] initWithContentURL:[NSURL fileURLWithPath:file]];
    if ([kind isEqual:@"gif"]) player.moviePlayer.repeatMode = MPMovieRepeatModeOne;   // (opened bigger, still looping)
    else [[RGMedia shared] activate];   // (a video's sound takes the audio, given back when it closes)
    [self presentMoviePlayerViewControllerAnimated:player];
}

// iOS's preview (PDF, Office, iWork, pictures, text...), else the apps
// that can open it.
- (void)openDocument:(NSString *)file menu:(BOOL)menu {
    UIDocumentInteractionController *doc = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:file]];
    doc.delegate = self;
    self.rgDoc = doc;
    if (!menu && [doc presentPreviewAnimated:YES]) return;
    if ([doc presentOpenInMenuFromRect:self.view.bounds inView:self.view animated:YES]) return;
    self.rgDoc = nil;
    [[[UIAlertView alloc] initWithTitle:nil message:RGL(@"No app on this phone can open this kind of file.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller {
    return self.navigationController ?: self;
}

// A voice or video message that played to its end: the next voice or
// video message in the chat plays (the website's nextVoice; 0.8.2: video
// messages too, both ways).
// The voice and video messages after the one playing, if it's one of ours.
- (NSArray *)playablesAfterCurrent {
    NSString *current = [RGMedia keyOf:[RGMedia shared].currentMedia];
    if (!current.length) return nil;
    NSMutableArray *next = nil;
    for (NSDictionary *m in self.rgMessages) {
        NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"] : nil;
        if (![media[@"kind"] isEqual:@"voice"] && ![media[@"kind"] isEqual:@"note"]) continue;
        if (next) [next addObject:media];
        else if ([[RGMedia keyOf:media] isEqualToString:current]) next = [NSMutableArray array];
    }
    return next;
}

// (1.16.1) One of ours started: the next voice / video message is
// fetched meanwhile, so it starts at once, also in the background (where
// there's no time to download between them).
- (void)audioStarted:(NSNotification *)note {
    NSDictionary *next = [[self playablesAfterCurrent] firstObject];
    if (next && ![[RGMedia shared] fileFor:next] && ![[RGMedia shared] isLoading:next]) [[RGMedia shared] load:next byHand:NO];
}

- (void)audioFinished:(NSNotification *)note {
    BOOL after = NO;
    long long endedId = 0;
    for (NSDictionary *m in self.rgMessages) {
        NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"] : nil;
        if (![media[@"kind"] isEqual:@"voice"] && ![media[@"kind"] isEqual:@"note"]) continue;
        if (after) {
            [[RGMedia shared] play:media];
            // (1.8.0) The list follows video messages: the one that ended
            // was on screen, so the next one comes into view.
            if ([media[@"kind"] isEqual:@"note"] && [self rowOnScreen:endedId]) {
                NSInteger row = [self rowOf:[m[@"id"] longLongValue]];
                if (row != NSNotFound && ![self isMoving])
                    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
            }
            return;
        }
        if ([[RGMedia keyOf:media] isEqualToString:note.object]) { after = YES; endedId = [m[@"id"] longLongValue]; }
    }
}

// Is this message's row (at least partly) on screen?
- (BOOL)rowOnScreen:(long long)messageId {
    NSInteger row = messageId ? [self rowOf:messageId] : NSNotFound;
    if (row == NSNotFound) return NO;
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) if (p.row == row) return YES;
    return NO;
}

#pragma mark - Save to the Camera Roll (0.8.1)

// (1.10.6: the saving itself is RGSaver's, shared with the media list.)
- (NSArray *)saveItems:(NSDictionary *)m { return [RGSaver itemsOf:m]; }
- (NSString *)saveTitle:(NSArray *)items { return [RGSaver titleFor:items]; }
- (void)saveAll:(NSArray *)items { [RGSaver save:items]; }

- (void)saved:(NSError *)error what:(NSString *)what {
    [[[UIAlertView alloc] initWithTitle:nil message:error ? [NSString stringWithFormat:RGL(@"Couldn't save the photo: %@"), error.localizedDescription]
        : RGL(@"The photo is in your Camera Roll.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info { [self saved:error what:@"photo"]; }

// The photo viewer's hold menu (the website's 0.8.1): Save Image, Go to
// Message, and Reply / Delete when Telegram allows them.
- (void)viewer:(RGPhotoViewer *)viewer held:(NSDictionary *)item image:(UIImage *)image {
    long long mid = [item[@"id"] longLongValue];
    if (!mid) return;
    self.rgViewerItem = item;
    self.rgViewerImage = image;
    self.rgViewerProps = nil;
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/msg/%lld", mid]] done:^(NSInteger status, id json, NSString *error) {
        if (self.rgViewerItem != item || !viewer.view.window) return;
        NSDictionary *p = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        self.rgViewerProps = p;
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kViewerSheet;
        if (image) [sheet addButtonWithTitle:RGL(@"Save Image")];
        [sheet addButtonWithTitle:RGL(@"Go to Message")];
        if ([p[@"reply"] boolValue] && !self.rgInput.hidden) [sheet addButtonWithTitle:RGL(@"Reply")];
        if ([p[@"deleteForMe"] boolValue] || [p[@"deleteForAll"] boolValue]) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete")];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:viewer.view];
    }];
}

- (void)viewerSheet:(UIActionSheet *)sheet clicked:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    long long mid = [self.rgViewerItem[@"id"] longLongValue];
    RGPhotoViewer *viewer = self.rgViewer;
    if (sheet.tag == kViewerDeleteSheet) {
        NSDictionary *fields = @{ @"ids": [NSString stringWithFormat:@"%lld", mid], @"revoke": [title isEqualToString:RGL(@"Delete for everyone")] ? @"1" : @"0" };
        [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
            if (status >= 300 || status == 0) {
                [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't delete it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
                return;
            }
            [viewer close];
            [self load:YES];
        }];
        return;
    }
    if ([title isEqualToString:RGL(@"Save Image")] && self.rgViewerImage) {
        [RGSaver save:@[@{ @"image": self.rgViewerImage }]];   // (1.13.1: into the Telegram album too)
    } else if ([title isEqualToString:RGL(@"Go to Message")]) {
        [self dismissViewControllerAnimated:YES completion:^{ [self jumpTo:mid animated:YES]; }];
    } else if ([title isEqualToString:RGL(@"Reply")]) {
        NSDictionary *m = nil;
        for (NSDictionary *one in self.rgMessages) if ([one[@"id"] longLongValue] == mid) m = one;
        if (!m) m = @{ @"id": @(mid), @"photo": @{}, @"sender": @"" };
        [self dismissViewControllerAnimated:YES completion:^{ [self startReply:m]; }];
    } else if ([title isEqualToString:RGL(@"Delete")]) {
        NSDictionary *p = self.rgViewerProps;
        UIActionSheet *next = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        next.tag = kViewerDeleteSheet;
        if ([p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = [next addButtonWithTitle:RGL(@"Delete for everyone")];
        if ([p[@"deleteForMe"] boolValue]) {
            NSInteger i = [next addButtonWithTitle:RGL(@"Delete for me")];
            if (![p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = i;
        }
        next.cancelButtonIndex = [next addButtonWithTitle:RGL(@"Cancel")];
        dispatch_async(dispatch_get_main_queue(), ^{ if (viewer.view.window) [next showInView:viewer.view]; });
    }
}

#pragma mark - reply / edit / forward strip (0.4.1)

- (void)setMode:(NSString *)mode {
    BOOL wasEdit = [self.rgMode isEqualToString:@"edit"];
    if (![mode isEqualToString:@"reply"]) self.rgQuote = nil;
    self.rgMode = mode;
    if (!mode) {
        self.rgModeId = 0;
        self.rgFwdFrom = 0;
        self.rgFwdIds = nil;
        self.rgFwdCopy = NO;
        self.rgReplyMsg = nil;
        self.rgReplyChat = 0;
        self.rgReplyQuoteShown = nil;
        self.rgReplyElsewhere = nil;
        self.rgEditMedia = nil;
        self.rgSwapTarget = 0;
        // (Picks meant to replace an edited message's photos go with it.)
        NSUInteger before = self.rgAttachments.count;
        for (NSDictionary *a in [self.rgAttachments copy]) if (a[@"replaces"]) { [self.rgAttachments removeObject:a]; [[RGOutbox shared] drop:(NSMutableDictionary *)a]; }
        if (self.rgAttachments.count != before) [self showAttachments];
        // Cancelling an edit gives the box back as it was.
        if (wasEdit) { [self.rgInput setText:self.rgTextBeforeEdit ?: @"" entities:self.rgFormatBeforeEdit]; self.rgTextBeforeEdit = nil; self.rgFormatBeforeEdit = nil; }
    }
    [self showStrip];
}

// (1.15.0) The photo a reply is to: one of an album's (the one replied
// to), or the message's own; nil without one.
- (NSDictionary *)replyPhoto {
    if (![self.rgMode isEqualToString:@"reply"] || self.rgReplyChat) return nil;
    NSDictionary *m = self.rgReplyMsg;
    for (NSDictionary *p in ([m[@"albumItems"] isKindOfClass:[NSArray class]] ? m[@"albumItems"] : @[]))
        if ([p[@"msg"] longLongValue] == self.rgModeId) return p;
    NSDictionary *p = [m[@"photo"] isKindOfClass:[NSDictionary class]] ? m[@"photo"] : nil;
    return [p[@"src"] length] || [p[@"mini"] length] ? p : nil;
}

- (void)showStripPhoto {
    NSDictionary *p = [self replyPhoto];
    self.rgStripThumb.hidden = !p;
    self.rgStripThumbURL = nil;
    CGFloat x = p ? 56 : 20, w = self.rgStrip.bounds.size.width - 50 - x;
    self.rgStripTitle.frame = CGRectMake(x, 5, w, 17);
    self.rgStripText.frame = CGRectMake(x, 21, w, 17);
    if (!p) { self.rgStripThumb.image = nil; return; }
    CGFloat r = [p[@"note"] boolValue] ? 15 : 3;
    UIEdgeInsets corners = UIEdgeInsetsMake(r, r, r, r);
    CGSize size = CGSizeMake(30, 30);
    NSString *src = [p[@"src"] isKindOfClass:[NSString class]] && ![p[@"spoiler"] boolValue] ? p[@"src"] : @"";
    NSString *mini = [p[@"mini"] isKindOfClass:[NSString class]] ? p[@"mini"] : @"";
    UIImage *pic = src.length ? [RGImages cachedPhoto:src size:size corners:corners] : nil;
    self.rgStripThumb.image = pic ?: mini.length ? [RGImages mini:mini size:size corners:corners] : nil;
    if (pic || !src.length) return;
    self.rgStripThumbURL = src;
    __weak RGChatViewController *weakSelf = self;
    [RGImages photo:src size:size corners:corners done:^(UIImage *image) {
        RGChatViewController *me = weakSelf;
        if (image && me && [me.rgStripThumbURL isEqualToString:src]) me.rgStripThumb.image = image;
    }];
}

- (void)showStrip {
    BOOL atBottom = [self isAtBottom];
    self.rgStrip.hidden = !self.rgMode;
    [self showStripPhoto];
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    self.rgInput.placeholder = [self.rgMode isEqualToString:@"forward"] ? RGL(@"Add a comment") : RGL(@"Message");
    [self updateSendLook];
}

// 1.12.0: nothing typed or attached (and not editing or forwarding): the
// send button records instead.
- (BOOL)micMode {
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) return NO;
    if (![self mayRecord]) return NO;   // (1.18.1)
    return ![self typedText].length && !self.rgAttachments.count;
}

- (void)updateSendLook {
    // (1.10.7: a checkmark while editing; 1.12.0: a mic or camera.)
    BOOL edit = [self.rgMode isEqualToString:@"edit"];
    BOOL mic = [self micMode], video = [self recordsVideo];
    NSString *look = edit ? @"check" : mic ? (video ? @"camcorder" : @"mic") : @"send";
    if (![look isEqualToString:self.rgSendLook]) {   // (drawn only when it changes: this runs on every key)
        self.rgSendLook = look;
        [self.rgSend setImage:[look isEqualToString:@"send"] ? [RGFormat sendButtonImage] : [RGFormat roundButtonWith:look] forState:UIControlStateNormal];
    }
    self.rgSend.accessibilityLabel = edit ? RGL(@"Save") : mic ? (video ? RGL(@"Record video message") : RGL(@"Record voice message")) : RGL(@"Send");
}

- (void)recordHeld:(UILongPressGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.view];
    if (g.state == UIGestureRecognizerStateBegan) {
        if (self.rgRecorder) return;
        BOOL video = [self recordsVideo];
        // (1.12.1) The keyboard closes: the 4S's screen is too small for
        // both. (The bar moves down at once; measured after.)
        if ([self.rgInput isFirstResponder]) {
            BOOL was = [UIView areAnimationsEnabled];
            [UIView setAnimationsEnabled:NO];   // (performWithoutAnimation is iOS 7)
            [self.rgInput resignFirstResponder];
            [self.view layoutIfNeeded];
            [UIView setAnimationsEnabled:was];
        }
        CGRect bar = self.rgBar.frame;
        CGRect row = CGRectMake(bar.origin.x, CGRectGetMaxY(bar) - 44, bar.size.width, 44);
        __weak RGChatViewController *weakSelf = self;
        NSMutableDictionary *early = [NSMutableDictionary dictionary];   // (a video message queued as it stopped)
        RGRecorder *r = [[RGRecorder alloc] initVideo:video host:self.view bar:row done:^(NSString *file, NSTimeInterval duration, UIImage *preview) {
            RGChatViewController *me = weakSelf;
            NSMutableDictionary *a = early[@"a"];
            if (a && !file) [[RGOutbox shared] cancel:a[@"_uid"]];
            if (a && file) {
                NSString *zoom = me.rgRecorder.zoomSteps;   // (1.12.1: the server zooms)
                if (zoom) a[@"zoom"] = zoom;
                if (me) [me fillRecording:a file:file preview:preview waveform:nil];
                else [[NSFileManager defaultManager] removeItemAtPath:file error:NULL];
            }
            if (!me) return;
            NSArray *wave = me.rgRecorder.waveform;
            me.rgRecorder = nil;
            me.rgRecordActionAt = 0;
            if (a) return;
            if (file) [me sendRecording:file video:video duration:duration preview:preview waveform:wave];
            else [[RGAPI shared] post:[me path:@"/action"] fields:@{ @"action": @"cancel" } done:^(NSInteger status, id json, NSString *error) {}];
        }];
        // ("recording a voice message..." for the others, every 4 s.)
        r.onTick = ^{
            RGChatViewController *me = weakSelf;
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (!me || now - me.rgRecordActionAt < 4) return;
            me.rgRecordActionAt = now;
            [[RGAPI shared] post:[me path:@"/action"] fields:@{ @"action": video ? @"record_note" : @"record_voice" }
                            done:^(NSInteger status, id json, NSString *error) {}];
        };
        r.onStopped = ^(NSTimeInterval duration) {
            RGChatViewController *me = weakSelf;
            if (me) early[@"a"] = [me queueRecording:YES duration:duration];
        };
        r.onPreparing = ^(float progress) {
            NSMutableDictionary *a = early[@"a"];
            int step = (int)(progress * 20);   // (every 5 %)
            if (!a || step == [a[@"_step"] intValue] || a[@"file"]) return;
            a[@"_step"] = @(step);
            a[@"progress"] = @(progress);
            [[RGOutbox shared] upload:a chat:[a[@"chat"] longLongValue]];
        };
        self.rgRecorder = r;
        self.rgRecordStart = p;
        [r start];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [self.rgRecorder fingerMoved:CGPointMake(p.x - self.rgRecordStart.x, p.y - self.rgRecordStart.y)];
    } else if (g.state == UIGestureRecognizerStateEnded) {
        [self.rgRecorder fingerLifted];
    } else if (g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        [self.rgRecorder cancel];
    }
}

// A recording into the outbox, like a photo: it shows at once, and goes
// when it's up. (1.12.0: a video message is queued as soon as it stops,
// "Preparing" until its file is ready: `fillRecording:`.)
- (NSMutableDictionary *)queueRecording:(BOOL)video duration:(NSTimeInterval)duration {
    NSString *kind = video ? @"note" : @"voice";
    NSMutableDictionary *a = [@{ @"kind": kind, @"record": kind, @"state": @"preparing",
        @"duration": @(MAX(1, (long)lround(duration))) } mutableCopy];
    if (video) a[@"w"] = a[@"h"] = @200;
    [[RGOutbox shared] upload:a chat:self.rgChatId];
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
        @"fields": @{ @"text": @"" }, @"attachments": @[a] } mutableCopy];
    [self queueItem:item];
    a[@"_uid"] = item[@"uid"] ?: @"";
    return a;
}

- (void)fillRecording:(NSMutableDictionary *)a file:(NSString *)file preview:(UIImage *)preview waveform:(NSArray *)wave {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dest = [[RGOutbox folder] stringByAppendingPathComponent:[file lastPathComponent]];
    if ([fm moveItemAtPath:file toPath:dest error:NULL]) file = dest;
    if (wave.count && [a[@"kind"] isEqual:@"voice"]) a[@"waveform"] = wave;   // (shown while it's being sent)
    if (preview) {
        NSString *path = [[file stringByDeletingPathExtension] stringByAppendingString:@"-preview.jpg"];
        if ([UIImageJPEGRepresentation(preview, 0.8) writeToFile:path atomically:YES]) a[@"preview"] = path;
    }
    a[@"file"] = file;
    a[@"state"] = @"uploading";
    a[@"progress"] = @0;
    [[RGOutbox shared] upload:a chat:[a[@"chat"] longLongValue] ?: self.rgChatId];
}

- (void)sendRecording:(NSString *)file video:(BOOL)video duration:(NSTimeInterval)duration preview:(UIImage *)preview waveform:(NSArray *)wave {
    NSMutableDictionary *a = [self queueRecording:video duration:duration];
    [self fillRecording:a file:file preview:preview waveform:wave];
}

- (void)cancelMode {
    [self setMode:nil];
}

// A message's text for the strip and the menu: its text, else what it is.
- (NSString *)lineOf:(NSDictionary *)m {
    NSString *text = [m[@"text"] isKindOfClass:[NSString class]] ? m[@"text"] : @"";
    NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"] : nil;
    NSString *kind = media[@"kind"];
    if (!text.length && media && [m[@"albumItems"] count] <= 1) {
        text = [kind isEqual:@"voice"] ? RGL(@"Voice message") : [kind isEqual:@"note"] ? RGL(@"Video message") : [kind isEqual:@"gif"] ? @"GIF"
            : [kind isEqual:@"video"] ? RGL(@"Video") : [media[@"title"] length] ? media[@"title"] : RGL(@"File");
    }
    NSDictionary *st = [m[@"sticker"] isKindOfClass:[NSDictionary class]] ? m[@"sticker"] : nil;
    if (!text.length && st) text = [st[@"emoji"] length] ? [NSString stringWithFormat:@"%@ %@", st[@"emoji"], RGL(@"Sticker")] : RGL(@"Sticker");
    if (!text.length) text = [m[@"albumItems"] count] > 1 ? RGL(@"Album") : [m[@"photo"] isKindOfClass:[NSDictionary class]]
        ? ([m[@"photo"][@"video"] boolValue] ? RGL(@"Video") : RGL(@"Photo")) : RGL(@"Message");
    return [[text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

- (void)startReply:(NSDictionary *)m {
    if ([self.rgMode isEqualToString:@"edit"]) [self setMode:nil];
    self.rgModeId = [m[@"headId"] longLongValue] ?: [m[@"id"] longLongValue];
    self.rgQuote = nil;
    self.rgReplyMsg = m;
    self.rgReplyChat = 0;
    self.rgReplyQuoteShown = nil;
    NSDictionary *props = [m[@"_props"] isKindOfClass:[NSDictionary class]] ? m[@"_props"] : nil;
    self.rgReplyElsewhere = props ? @([props[@"replyElsewhere"] boolValue]) : nil;
    self.rgReplyWho = [m[@"out"] boolValue] ? nil : [m[@"sender"] length] ? m[@"sender"] : @"";
        self.rgStripTitle.text = [self replyTitle:NO];
    self.rgStripText.text = [self lineOf:m];
    self.rgMode = @"reply";
    [self showStrip];
    if (!self.rgInput.hidden) [self.rgInput becomeFirstResponder];
}

#pragma mark - the strip's options (1.13.0)

// The message the reply is to: its full text (for quoting).
- (NSString *)replyText {
    NSDictionary *m = self.rgReplyMsg;
    NSString *t = [m[@"_text"] isKindOfClass:[NSString class]] ? m[@"_text"] : [m[@"text"] isKindOfClass:[NSString class]] ? m[@"text"] : @"";
    return t;
}

- (void)stripTapped {
    if ([self.rgMode isEqualToString:@"reply"]) {
        if (!self.rgReplyElsewhere && !self.rgReplyChat && self.rgModeId) {
            // (Not known yet, after a swipe: asked first.)
            __weak RGChatViewController *weakSelf = self;
            long long mid = self.rgModeId;
            [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/msg/%lld", mid]] done:^(NSInteger status, id json, NSString *error) {
                RGChatViewController *me = weakSelf;
                if (!me || me.rgModeId != mid || ![me.rgMode isEqualToString:@"reply"]) return;
                me.rgReplyElsewhere = @([json isKindOfClass:[NSDictionary class]] && [json[@"replyElsewhere"] boolValue]);
                if ([json isKindOfClass:[NSDictionary class]] && [json[@"text"] length] && ![me replyText].length) {
                    NSMutableDictionary *m = [me.rgReplyMsg mutableCopy] ?: [NSMutableDictionary dictionary];
                    m[@"_text"] = json[@"text"];
                    me.rgReplyMsg = m;
                }
                [me stripTapped];
            }];
            return;
        }
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kStripSheet;
        if ([self replyText].length) [sheet addButtonWithTitle:self.rgQuote ? RGL(@"Change Quote") : RGL(@"Select Quote")];
        if ([self.rgReplyElsewhere boolValue] || self.rgReplyChat) [sheet addButtonWithTitle:RGL(@"Reply in Another Chat")];
        sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel Reply")];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:self.view];
    } else if ([self.rgMode isEqualToString:@"edit"] && self.rgEditMedia) {
        // (1.13.1) Which photo / video to replace.
        NSArray *items = [self.rgEditMedia[@"swappable"] isKindOfClass:[NSArray class]] ? self.rgEditMedia[@"swappable"] : @[];
        if (!items.count) return;
        [self.rgInput resignFirstResponder];
        if (items.count == 1) { self.rgSwapTarget = [items[0][@"id"] longLongValue]; [self attachTapped]; return; }
        // (1.13.2) The pictures to choose from (in the album's order).
        NSMutableArray *shown = [NSMutableArray array];
        for (NSDictionary *it in items) {
            NSDictionary *photo = nil;
            for (NSDictionary *p in self.rgEditPhotos) if ([p[@"msg"] longLongValue] == [it[@"id"] longLongValue]) photo = p;
            [shown addObject:@{ @"id": it[@"id"] ?: @0, @"video": it[@"video"] ?: @NO, @"photo": photo ?: @{} }];
        }
        __weak RGChatViewController *weakSelf = self;
        [RGSwapChooser showIn:(self.navigationController.view ?: self.view) items:shown picked:^(long long mid) {
            RGChatViewController *me = weakSelf;
            if (!me || ![me.rgMode isEqualToString:@"edit"]) return;
            me.rgSwapTarget = mid;
            [me attachTapped];
        }];
    } else if ([self.rgMode isEqualToString:@"forward"]) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kStripSheet;
        [sheet addButtonWithTitle:self.rgFwdCopy ? RGL(@"Show Sender's Name") : RGL(@"Hide Sender's Name")];
        [sheet addButtonWithTitle:RGL(@"Change Recipient")];
        sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel Forward")];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:self.view];
    }
}

// "Reply to Name" / "Quote from Name", whole sentences for translations.
- (NSString *)replyTitle:(BOOL)quote {
    NSString *who = self.rgReplyWho;
    if (!who) return quote ? RGL(@"Quote from yourself") : RGL(@"Reply to yourself");
    if (!who.length) return quote ? RGL(@"Quote") : RGL(@"Reply to message");
    return [NSString stringWithFormat:quote ? RGL(@"Quote from %@") : RGL(@"Reply to %@"), who];
}

- (void)stripOption:(NSString *)title {
    if ([title isEqualToString:RGL(@"Cancel Reply")] || [title isEqualToString:RGL(@"Cancel Forward")] || [title isEqualToString:RGL(@"Cancel Edit")]) { [self setMode:nil]; return; }
    if ([title isEqualToString:RGL(@"Select Quote")] || [title isEqualToString:RGL(@"Change Quote")]) {
        __weak RGChatViewController *weakSelf = self;
        RGQuotePicker *picker = [[RGQuotePicker alloc] initWithText:[self replyText] picked:^(NSString *quote, NSUInteger position) {
            RGChatViewController *me = weakSelf;
            if (!me || ![me.rgMode isEqualToString:@"reply"]) return;
            me.rgQuote = @{ @"text": quote, @"pos": @(position) };
            me.rgStripTitle.text = [me replyTitle:YES];
            me.rgStripText.text = [[quote componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
            if (me.rgReplyQuoteShown) {
                NSMutableDictionary *q = [me.rgReplyQuoteShown mutableCopy];
                q[@"text"] = [NSString stringWithFormat:@"\u201c%@\u201d", me.rgStripText.text];
                me.rgReplyQuoteShown = q;
            }
        }];
        [self.rgInput resignFirstResponder];
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
        return;
    }
    if ([title isEqualToString:RGL(@"Hide Sender's Name")] || [title isEqualToString:RGL(@"Show Sender's Name")]) {
        self.rgFwdCopy = [title isEqualToString:RGL(@"Hide Sender's Name")];
        self.rgStripTitle.text = self.rgFwdCopy ? RGL(@"Forward without the sender's name") : RGL(@"Forward message");
        return;
    }
    if ([title isEqualToString:RGL(@"Reply in Another Chat")] || [title isEqualToString:RGL(@"Change Recipient")]) {
        BOOL reply = [title isEqualToString:RGL(@"Reply in Another Chat")];
        // What goes with it to the picked chat.
        long long from = reply ? (self.rgReplyChat ?: self.rgChatId) : self.rgFwdFrom;
        long long mid = self.rgModeId;
        NSString *ids = self.rgFwdIds, *line = self.rgFwdLine ?: self.rgStripText.text;
        BOOL copy = self.rgFwdCopy;
        NSDictionary *quote = self.rgQuote;
        NSString *stripTitle = self.rgStripTitle.text, *stripText = self.rgStripText.text;
        NSString *text = [self replyText];
        NSDictionary *shown = self.rgReplyQuoteShown;
        if (reply && !shown) {
            NSDictionary *q = [self quoteOf:mid];
            NSMutableDictionary *s = [(q ?: @{ @"name": @"", @"text": stripText ?: @"" }) mutableCopy];
            s[@"id"] = @0;   // (another chat's: no jumping to it)
            if (quote) s[@"text"] = [NSString stringWithFormat:@"\u201c%@\u201d", stripText];
            shown = s;
        }
        NSString *typed = self.rgInput.text;
        NSArray *typedFormat = [self.rgInput entities];
        UINavigationController *nav = self.navigationController;
        __weak UINavigationController *weakNav = nav;
        __weak RGChatViewController *weakSelf = self;
        RGForwardViewController *picker = [[RGForwardViewController alloc] init];
        picker.onPick = ^(NSDictionary *chat) {
            UINavigationController *n = weakNav;
            RGChatViewController *me = weakSelf;
            long long to = [chat[@"id"] longLongValue];
            if (reply && to == from && me && to == me.rgChatId) { [n dismissViewControllerAnimated:YES completion:nil]; return; }
            RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
            if (reply) [target startReplyIn:from message:mid text:text quote:quote shown:shown title:stripTitle line:stripText];
            else { target.rgFwdCopy = copy; [target startForwardFrom:from ids:ids line:line]; }
            // (What was typed goes along; this chat's strip goes.)
            if (typed.length) [target takeText:typed entities:typedFormat];
            if (me) { [me setMode:nil]; [me.rgInput setText:@"" entities:nil]; [me updateSendLook]; }
            [n dismissViewControllerAnimated:YES completion:nil];
            NSArray *stack = n.viewControllers.count ? @[n.viewControllers[0], target] : @[target];
            [n setViewControllers:stack animated:YES];
        };
        [self.rgInput resignFirstResponder];
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
    }
}

// A reply to a message of another chat (Reply in Another Chat).
- (void)startReplyIn:(long long)chatId message:(long long)mid text:(NSString *)text quote:(NSDictionary *)quote
               shown:(NSDictionary *)shown title:(NSString *)title line:(NSString *)line {
    [self view];   // (the strip exists from here on)
    self.rgMode = @"reply";
    self.rgModeId = mid;
    self.rgReplyChat = chatId == self.rgChatId ? 0 : chatId;
    self.rgReplyMsg = @{ @"id": @(mid), @"_text": text ?: @"" };
    self.rgReplyElsewhere = @YES;
    self.rgQuote = quote;
    self.rgReplyQuoteShown = shown;
    self.rgStripTitle.text = title;
    self.rgStripText.text = line;
    [self showStrip];
}

- (void)takeText:(NSString *)text entities:(NSArray *)entities {
    [self view];
    [self.rgInput setText:text entities:entities];
    [self updateSendLook];
}

// 1.13.1: a photo / video message: its caption in the box (an album's on
// the item that has it), and the strip's tap replaces its photos / videos.
- (void)startEditMedia:(NSDictionary *)m info:(NSDictionary *)em {
    NSMutableDictionary *mm = [m mutableCopy];
    mm[@"id"] = em[@"id"] ?: m[@"id"];
    mm[@"_entities"] = [em[@"entities"] isKindOfClass:[NSArray class]] ? em[@"entities"] : @[];
    [self startEdit:mm text:[em[@"text"] isKindOfClass:[NSString class]] ? em[@"text"] : @""];
    self.rgEditMedia = em;
    self.rgEditPhotos = [m[@"albumItems"] isKindOfClass:[NSArray class]] ? m[@"albumItems"]
        : [m[@"photo"] isKindOfClass:[NSDictionary class]] ? @[m[@"photo"]] : @[];
    NSArray *items = [em[@"swappable"] isKindOfClass:[NSArray class]] ? em[@"swappable"] : @[];
    self.rgStripTitle.text = items.count ? RGL(@"Edit \u00b7 tap here to replace media") : RGL(@"Edit caption");
    [self updateSendLook];
}

- (void)startEdit:(NSDictionary *)m text:(NSString *)text {
    self.rgEditMedia = nil;   // (startEditMedia sets it after)
    self.rgSwapTarget = 0;
    if (![self.rgMode isEqualToString:@"edit"]) { self.rgTextBeforeEdit = self.rgInput.text; self.rgFormatBeforeEdit = [self.rgInput entities]; }
    self.rgModeId = [m[@"id"] longLongValue];
    self.rgStripTitle.text = RGL(@"Edit message");
    self.rgStripText.text = [self lineOf:m];
    self.rgMode = @"edit";
    [self.rgInput setText:text ?: @"" entities:[m[@"_entities"] isKindOfClass:[NSArray class]] ? m[@"_entities"] : nil];
    [self showStrip];
    [self.rgInput becomeFirstResponder];
}

- (void)startForwardFrom:(long long)chatId ids:(NSString *)ids line:(NSString *)line {
    [self view];   // the strip exists from here on
    self.rgFwdFrom = chatId;
    self.rgFwdIds = ids;
    self.rgFwdLine = line;
    self.rgStripTitle.text = self.rgFwdCopy ? RGL(@"Forward without the sender's name") : RGL(@"Forward message");
    self.rgStripText.text = line;
    self.rgMode = @"forward";
    [self showStrip];
}

#pragma mark - the message menu (0.4.1)

- (NSString *)idsOf:(NSDictionary *)m {
    NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
    return [ids componentsJoinedByString:@","];
}

// A tap on a message (or beside it): Telegram says what may be done
// (/msg/:id), then an action sheet with just that (and Copy for text,
// which the app can do, unlike Safari 6).
#pragma mark - polls (1.9.0)

// A tap in a poll: a vote, its results, or adding an option.
- (void)messageCell:(RGMessageCell *)cell poll:(NSString *)action options:(NSArray *)options {
    NSDictionary *m = cell.rgMessage;
    long long mid = [m[@"id"] longLongValue];
    if (!mid) return;
    if ([action isEqual:@"vote"]) {
        [self pollRequest:mid action:@"vote" fields:@{ @"options": [options componentsJoinedByString:@","] } failure:RGL(@"Couldn't vote.")];
    } else if ([action isEqual:@"results"]) {
        [self showPollResults:m];
    } else if ([action isEqual:@"add"]) {
        UIAlertView *ask = [[UIAlertView alloc] initWithTitle:RGL(@"Add an option") message:nil delegate:self cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Add"), nil];
        ask.alertViewStyle = UIAlertViewStylePlainTextInput;
        ask.tag = 870;
        objc_setAssociatedObject(ask, "rgPollMessage", @(mid), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [ask show];
    }
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (alert.tag != 870 || index == alert.cancelButtonIndex) return;
    long long mid = [objc_getAssociatedObject(alert, "rgPollMessage") longLongValue];
    NSString *text = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (mid && text.length) [self pollRequest:mid action:@"add" fields:@{ @"text": text } failure:RGL(@"Couldn't add it.")];
}

// 1.10.7: after we changed a message (a vote, an edit, a transcript, a
// bot button...), it and two messages on each side are asked for again
// (`/messages?ids=`) and replaced where they are: refreshes only cover the
// newest 100, so an older one stayed as it was. Again 1.5 s later, for
// what Telegram finishes a moment after answering.
- (void)recheck:(long long)mid {
    if (!mid) return;
    [self recheckNow:@(mid)];
    [self performSelector:@selector(recheckNow:) withObject:@(mid) afterDelay:1.5];
}

- (void)recheckNow:(NSNumber *)target {
    long long mid = [target longLongValue];
    NSArray *ms = self.rgMessages;
    NSUInteger at = NSNotFound;
    for (NSUInteger i = 0; i < ms.count; i++) {
        if ([ms[i] isKindOfClass:[NSDictionary class]] && [ms[i][@"id"] longLongValue] == mid) { at = i; break; }
    }
    NSMutableArray *ids = [NSMutableArray arrayWithObject:@(mid)];
    if (at != NSNotFound) {
        NSUInteger from = at >= 2 ? at - 2 : 0, to = MIN(ms.count, at + 3);
        for (NSUInteger i = from; i < to; i++) {
            long long other = [ms[i] isKindOfClass:[NSDictionary class]] ? [ms[i][@"id"] longLongValue] : 0;
            if (other && other != mid) [ids addObject:@(other)];
        }
    }
    NSString *path = [self path:[@"/messages?ids=" stringByAppendingString:[ids componentsJoinedByString:@","]]];
    __weak RGChatViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGChatViewController *me = weakSelf;
        if (!me || status != 200 || ![json isKindOfClass:[NSDictionary class]]) return;
        NSMutableDictionary *fresh = [NSMutableDictionary dictionary];
        for (NSDictionary *m in [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[])
            if ([m isKindOfClass:[NSDictionary class]] && [m[@"id"] longLongValue]) fresh[@([m[@"id"] longLongValue])] = m;
        NSSet *gone = [NSSet setWithArray:[json[@"gone"] isKindOfClass:[NSArray class]] ? json[@"gone"] : @[]];
        NSMutableArray *list = [NSMutableArray arrayWithCapacity:me.rgMessages.count];
        BOOL changed = NO;
        for (NSDictionary *m in me.rgMessages) {
            NSNumber *key = [m isKindOfClass:[NSDictionary class]] ? @([m[@"id"] longLongValue]) : nil;
            if (key && [gone containsObject:key]) { changed = YES; continue; }
            NSDictionary *now = key ? fresh[key] : nil;
            if (now && ![now isEqual:m]) { [list addObject:now]; changed = YES; }
            else [list addObject:m];
        }
        if (changed) [me showMessages:list];
    }];
}

// POST /api/v1/chat/:id/poll/:mid/<action>; the chat refreshes after it.
- (void)pollRequest:(long long)mid action:(NSString *)action fields:(NSDictionary *)fields failure:(NSString *)failure {
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/poll/%lld/%@", self.rgChatId, mid, action];
    __weak RGChatViewController *weakSelf = self;
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        if (status >= 300 || status == 0 || ![json isKindOfClass:[NSDictionary class]]) {
            [RGPollView voteFailed:mid];
            [me tell:error ?: failure];
        }
        [me load:YES];
        [me recheck:mid];
    }];
}

- (void)showPollResults:(NSDictionary *)m {
    NSDictionary *poll = [m[@"poll"] isKindOfClass:[NSDictionary class]] ? m[@"poll"] : nil;
    if (!poll) return;
    RGPollVotersViewController *vc = [[RGPollVotersViewController alloc] initWithChat:self.rgChatId message:[m[@"id"] longLongValue] poll:poll];
    [self.navigationController pushViewController:vc animated:YES];
}

// 1.15.0: the paperclip's Location: the map, then sent like a message (a
// reply when one is set up); a live one goes on moving (RGLiveLocation).
- (void)newLocation {
    long long chatId = self.rgChatId;
    RGLocationViewController *picker = [[RGLocationViewController alloc] initSharing:[[RGLiveLocation shared] isSharingIn:chatId]];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    __weak RGChatViewController *weakSelf = self;
    __weak RGLocationViewController *weakPicker = picker;
    picker.onSend = ^(double lat, double lon, double accuracy, NSInteger live) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        NSMutableDictionary *fields = [@{ @"lat": [NSString stringWithFormat:@"%.6f", lat], @"lon": [NSString stringWithFormat:@"%.6f", lon],
            @"accuracy": @(lround(MAX(0, accuracy))), @"client_id": [[NSUUID UUID] UUIDString] } mutableCopy];
        if (live) fields[@"live"] = @(live);
        if ([me.rgMode isEqualToString:@"reply"]) fields[@"reply_to"] = @(me.rgModeId);
        weakPicker.view.userInteractionEnabled = NO;
        [[RGAPI shared] post:[me path:@"/location"] fields:fields done:^(NSInteger status, id json, NSString *error) {
            weakPicker.view.userInteractionEnabled = YES;
            if (status >= 300 || status == 0 || ![json isKindOfClass:[NSDictionary class]]) {
                [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't send the location.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
                return;
            }
            NSArray *sent = [json[@"sent"] isKindOfClass:[NSArray class]] ? json[@"sent"] : nil;
            if (live && sent.count) [[RGLiveLocation shared] start:chatId message:[sent[0] longLongValue] until:[[NSDate date] timeIntervalSince1970] + live];
            if ([me.rgMode isEqualToString:@"reply"]) [me cancelMode];
            [me dismissViewControllerAnimated:YES completion:nil];
            [me apply:json];
            [me scrollToBottom:YES];
        }];
    };
    picker.onStop = ^{
        RGChatViewController *me = weakSelf;
        [[RGLiveLocation shared] stopChat:chatId];
        // (Ours that were running show as ended at once.)
        for (NSDictionary *m in [me.rgMessages copy]) {
            NSDictionary *map = [m isKindOfClass:[NSDictionary class]] && [m[@"photo"] isKindOfClass:[NSDictionary class]] ? m[@"photo"][@"map"] : nil;
            if ([map isKindOfClass:[NSDictionary class]] && [map[@"mine"] boolValue]) [me showLiveEnded:[m[@"id"] longLongValue]];
        }
        [me dismissViewControllerAnimated:YES completion:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [me load:YES]; });
    };
    [self.rgInput resignFirstResponder];
    [self presentViewController:nav animated:YES completion:nil];
}

// Our live location stopped (1.15.0): the message as Telegram will
// have it, a plain place (the server's answer follows).
- (void)showLiveEnded:(long long)messageId {
    NSMutableArray *list = [self.rgMessages mutableCopy];
    for (NSUInteger i = 0; i < list.count; i++) {
        NSDictionary *m = list[i];
        if (![m isKindOfClass:[NSDictionary class]] || [m[@"id"] longLongValue] != messageId) continue;
        NSMutableDictionary *photo = [m[@"photo"] mutableCopy];
        NSMutableDictionary *map = [photo[@"map"] mutableCopy];
        if (!map) return;
        for (NSString *k in @[@"live", @"mine", @"until", @"period", @"updated"]) [map removeObjectForKey:k];
        photo[@"map"] = map;
        photo[@"src"] = [photo[@"src"] stringByReplacingOccurrencesOfString:@"&live=1" withString:@""];
        NSMutableDictionary *changed = [m mutableCopy];
        changed[@"photo"] = photo;
        changed[@"text"] = @"";
        changed[@"entities"] = @[];
        changed[@"emoji"] = @[];
        list[i] = changed;
        [self showMessages:list];
        return;
    }
}

// A tap on a location's map (1.15.0): the place on a map (Open in Maps;
// our running live location can be stopped there).
- (void)openMap:(NSDictionary *)map message:(long long)messageId {
    [self.rgInput resignFirstResponder];
    RGMapViewController *viewer = [[RGMapViewController alloc] initWithPlace:map];
    if ([map[@"mine"] boolValue]) {
        long long chatId = self.rgChatId;
        __weak RGChatViewController *weakSelf = self;
        viewer.onStop = ^{
            [[RGLiveLocation shared] stop:chatId message:messageId];
            // (Shown as ended at once: a place with its pin, no live line.)
            [weakSelf showLiveEnded:messageId];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                RGChatViewController *me = weakSelf;
                [me recheck:messageId];
                [me load:YES];
            });
        };
    }
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:viewer] animated:YES completion:nil];
}

// The paperclip's Poll: the form, then sent like a message (a reply when
// one is set up).
- (void)newPoll {
    RGPollComposeViewController *form = [[RGPollComposeViewController alloc] initWithChannel:self.rgChannel];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:form];
    __weak RGChatViewController *weakSelf = self;
    __weak RGPollComposeViewController *weakForm = form;
    form.onSend = ^(NSDictionary *f) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        NSMutableDictionary *fields = [f mutableCopy];
        if ([me.rgMode isEqualToString:@"reply"]) fields[@"reply_to"] = @(me.rgModeId);
        fields[@"client_id"] = [[NSUUID UUID] UUIDString];
        weakForm.navigationItem.rightBarButtonItem.enabled = NO;
        [[RGAPI shared] post:[me path:@"/poll"] fields:fields done:^(NSInteger status, id json, NSString *error) {
            weakForm.navigationItem.rightBarButtonItem.enabled = YES;
            if (status >= 300 || status == 0 || ![json isKindOfClass:[NSDictionary class]]) {
                [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't send the poll.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
                return;
            }
            if ([me.rgMode isEqualToString:@"reply"]) [me cancelMode];
            [me dismissViewControllerAnimated:YES completion:nil];
            [me apply:json];
            [me scrollToBottom:YES];
        }];
    };
    [self.rgInput resignFirstResponder];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)openMenu:(NSDictionary *)m {
    if (self.rgSelecting) return;   // (1.10.7: taps only pick then)
    // (1.15.0: the tap that unpicked the last one, ending Select, comes
    // here too: no menu for it.)
    if ([NSDate timeIntervalSinceReferenceDate] - self.rgSelectEndedAt < 0.8) return;
    if ([m[@"uid"] isKindOfClass:[NSString class]]) { [self openQueued:m[@"uid"]]; return; }
    long long mid = [m[@"id"] longLongValue];
    if (!mid || self.rgMenuLoading) return;   // (still sending)
    // 1.18.1: a message of the group before it became a supergroup: read
    // only (it's in another chat), like Telegram.
    self.rgMenuLoading = YES;
    // What Telegram allows with it, and (0.9.8) the reactions it may get,
    // asked together; the menu opens when both have answered.
    __block NSDictionary *props = nil;
    __block NSArray *reactions = nil;
    __block NSString *propsError = nil;
    __block NSInteger propsStatus = 0;
    __block int left = 2;
    __block BOOL shown = NO;
    long long reactId = [m[@"reactId"] longLongValue] ?: mid;
    BOOL canReact = ![m[@"service"] isKindOfClass:[NSString class]];
    void (^show)(void) = ^{
        if (shown || !props) return;
        shown = YES;
        self.rgMenuLoading = NO;
        if (self.rgSelecting) return;   // (Select started meanwhile)
        // (1.12.0) The chat's list hasn't come in time (a busy forum): the
        // usual ones, rather than none; the answer is kept for next time.
        NSArray *list = reactions;
        if (!list.count && canReact) list = [RGTheme quickReactionChoices];
        [self showMenu:m props:props reactions:list error:propsError status:propsStatus];
    };
    void (^ready)(void) = ^{
        if (--left) return;
        show();
    };
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/msg/%lld", mid]] done:^(NSInteger status, id json, NSString *error) {
        props = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        propsError = error;
        propsStatus = status;
        ready();
        // (1.4.4: the reactions get 0.8 s more at most; the menu doesn't
        // wait on them: in topics they took up to half a minute.)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), show);
    }];
    if (!canReact) { ready(); return; }
    // 1.10.4: the chat's kept list at once; the server's answer replaces it
    // for next time when it differs.
    long long chatId = self.rgChatId;
    NSArray *kept = [RGCache reactions:chatId];
    if (kept) { reactions = kept; ready(); }
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/msg/%lld/reactions", chatId, reactId] done:^(NSInteger status, id json, NSString *error) {
        NSArray *got = [json isKindOfClass:[NSDictionary class]] && [json[@"reactions"] isKindOfClass:[NSArray class]] ? json[@"reactions"] : nil;
        if (got.count && ![got isEqual:kept]) [RGCache saveReactions:chatId list:got];
        if (kept) return;
        reactions = got;
        ready();
    }];
}

- (void)showMenu:(NSDictionary *)m props:(NSDictionary *)p reactions:(NSArray *)reactions error:(NSString *)error status:(NSInteger)status {
    NSMutableArray *actions = [NSMutableArray array];
    NSString *text = [m[@"text"] isKindOfClass:[NSString class]] ? m[@"text"] : @"";
    if ([p[@"reply"] boolValue] && !self.rgInput.hidden) [actions addObject:RGL(@"Reply")];
    if (text.length) [actions addObject:RGL(@"Copy")];
    // 1.11.0: a reply quoting a piece.
    // (1.13.0: quoting is in the reply strip's options.)

    // 0.8.1: what's on the phone can be kept (an album's items: from the viewer)
    NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"] : nil;
    NSString *file = media ? [[RGMedia shared] fileFor:media] : nil;
    NSString *save = [self saveTitle:[self saveItems:m]];
    if (save) [actions addObject:save];
    if (file && ([media[@"kind"] isEqual:@"file"] || [media[@"kind"] isEqual:@"audio"])) [actions addObject:RGL(@"Open In...")];
    if ([p[@"forward"] boolValue]) [actions addObject:RGL(@"Forward")];
    if ([p[@"pin"] boolValue]) [actions addObject:RGL(@"Pin")];
    if ([p[@"unpin"] boolValue]) [actions addObject:RGL(@"Unpin")];
    if ([p[@"edit"] boolValue] || [p[@"editMedia"] isKindOfClass:[NSDictionary class]]) [actions addObject:RGL(@"Edit")];
    // 1.9.0: a poll's results (who voted), taking our vote back, stopping it.
    NSDictionary *pollProps = [p[@"poll"] isKindOfClass:[NSDictionary class]] ? p[@"poll"] : nil;
    NSDictionary *pollData = [m[@"poll"] isKindOfClass:[NSDictionary class]] ? m[@"poll"] : nil;
    if (pollData && [pollData[@"canVoters"] boolValue]) [actions addObject:[pollData[@"quiz"] boolValue] ? RGL(@"Quiz Results") : RGL(@"Poll Results")];
    if ([pollProps[@"retract"] boolValue]) [actions addObject:RGL(@"Retract Vote")];
    if ([pollProps[@"stop"] boolValue]) [actions addObject:[pollProps[@"quiz"] boolValue] ? RGL(@"Stop Quiz") : RGL(@"Stop Poll")];
    if ([p[@"viewers"] boolValue]) [actions addObject:RGL(@"Seen By")];   // (1.10.7)
    // (1.12.0: no Select here: holding a message starts it.)
    // 1.1.17: a sticker's favorite, a GIF's place in My GIFs.
    if ([p[@"sticker"] isKindOfClass:[NSDictionary class]])
        [actions addObject:[p[@"sticker"][@"fav"] boolValue] ? RGL(@"Remove from Favorites") : RGL(@"Add to Favorites")];
    if ([p[@"gif"] isKindOfClass:[NSDictionary class]])
        [actions addObject:[p[@"gif"][@"saved"] boolValue] ? RGL(@"Remove from My GIFs") : RGL(@"Add to My GIFs")];
    BOOL canDelete = [p[@"deleteForMe"] boolValue] || [p[@"deleteForAll"] boolValue];
    if (!actions.count && !canDelete && !reactions.count) {
        if (error && status != 404) [self tell:error];
        return;
    }
    // The message plus what the buttons need: Telegram's answer (for
    // Delete's second step) and the full text (Edit, Copy).
    NSMutableDictionary *keep = [m mutableCopy];
    keep[@"_props"] = p;
    keep[@"_text"] = [p[@"text"] isKindOfClass:[NSString class]] && [p[@"text"] length] ? p[@"text"] : text;
    if ([p[@"entities"] isKindOfClass:[NSArray class]]) keep[@"_entities"] = p[@"entities"];   // (1.6.0: editing keeps them)
    NSMutableSet *chosen = [NSMutableSet set];
    for (NSDictionary *r in ([m[@"reactions"] isKindOfClass:[NSArray class]] ? m[@"reactions"] : @[]))
        if ([r[@"chosen"] boolValue] && r[@"emoji"]) [chosen addObject:r[@"emoji"]];
    long long reactId = [m[@"reactId"] longLongValue] ?: [m[@"id"] longLongValue];
    __weak RGChatViewController *weakSelf = self;
    [self.rgInput resignFirstResponder];
    [RGMessageMenu showIn:(self.navigationController.view ?: self.view) reactions:reactions chosen:chosen actions:actions destructive:canDelete ? RGL(@"Delete") : nil
        picked:^(NSString *action) { [weakSelf runMenu:action message:keep]; }
        reacted:^(NSDictionary *r) {
            if ([r[@"emoji"] isKindOfClass:[NSString class]]) [weakSelf react:r message:reactId on:![chosen containsObject:r[@"emoji"]]];
        }];
}

- (void)runMenu:(NSString *)title message:(NSDictionary *)m {
    if ([title isEqualToString:RGL(@"Delete")]) {
        // The second step, like the website's: for everyone and / or for me.
        NSDictionary *p = m[@"_props"];
        self.rgSheetMsg = m;
        self.rgDeleteSheet = YES;
        UIActionSheet *next = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        if ([p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = [next addButtonWithTitle:RGL(@"Delete for everyone")];
        if ([p[@"deleteForMe"] boolValue]) {
            NSInteger i = [next addButtonWithTitle:RGL(@"Delete for me")];
            if (![p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = i;
        }
        next.cancelButtonIndex = [next addButtonWithTitle:RGL(@"Cancel")];
        [next showInView:self.view];
        return;
    }
    if (([title isEqualToString:RGL(@"Quiz Results")] || [title isEqualToString:RGL(@"Poll Results")])) { [self showPollResults:m]; return; }
    if ([title isEqualToString:RGL(@"Retract Vote")]) {
        [self pollRequest:[m[@"id"] longLongValue] action:@"retract" fields:@{} failure:RGL(@"Couldn't take the vote back.")];
        return;
    }
    if (([title isEqualToString:RGL(@"Stop Quiz")] || [title isEqualToString:RGL(@"Stop Poll")])) {
        self.rgStopPoll = [m[@"id"] longLongValue];
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Nobody can vote after it's stopped.") delegate:self cancelButtonTitle:RGL(@"Cancel")
            destructiveButtonTitle:title otherButtonTitles:nil];
        sheet.tag = kStopPollSheet;
        [sheet showInView:self.view];
        return;
    }
    if ([title isEqualToString:RGL(@"Who Reacted")]) {
        RGViewersViewController *vc = [[RGViewersViewController alloc] initReactorsInChat:self.rgChatId message:[m[@"id"] longLongValue]];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if ([title isEqualToString:RGL(@"Seen By")]) {
        RGViewersViewController *vc = [[RGViewersViewController alloc] initWithChat:self.rgChatId message:[m[@"id"] longLongValue]];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if ([title isEqualToString:RGL(@"Select")]) [self startSelecting:m];
    else if ([title isEqualToString:RGL(@"Reply")]) [self startReply:m];
    else if ([title isEqualToString:RGL(@"Copy")]) [UIPasteboard generalPasteboard].string = m[@"_text"] ?: m[@"text"];
    else if ([title isEqualToString:RGL(@"Edit")]) {
        NSDictionary *em = [m[@"_props"] isKindOfClass:[NSDictionary class]] && [m[@"_props"][@"editMedia"] isKindOfClass:[NSDictionary class]] ? m[@"_props"][@"editMedia"] : nil;
        if (em) [self startEditMedia:m info:em];
        else [self startEdit:m text:m[@"_text"]];
    }
    else if ([title isEqualToString:RGL(@"Pin")] || [title isEqualToString:RGL(@"Unpin")]) [self pin:m on:[title isEqualToString:RGL(@"Pin")]];
    else if ([title isEqualToString:RGL(@"Forward")]) [self forward:m];
    else if ([@[RGL(@"Add to Favorites"), RGL(@"Remove from Favorites"), RGL(@"Add to My GIFs"), RGL(@"Remove from My GIFs")] containsObject:title]) {
        BOOL fav = [title isEqualToString:RGL(@"Add to Favorites")] || [title isEqualToString:RGL(@"Remove from Favorites")];
        BOOL on = [title isEqualToString:RGL(@"Add to Favorites")] || [title isEqualToString:RGL(@"Add to My GIFs")];
        NSDictionary *fields = @{ @"chat": @(self.rgChatId), @"msg": m[@"id"] ?: @0, @"on": on ? @"1" : @"0" };
        [[RGAPI shared] post:fav ? @"/api/v1/stickers/favorite" : @"/api/v1/stickers/gif" fields:fields done:^(NSInteger status, id json, NSString *error) {
            if (error) [self tell:error];
        }];
    }
    else if ([title isEqualToString:[self saveTitle:[self saveItems:m]]]) [self saveAll:[self saveItems:m]];
    else if ([title isEqualToString:RGL(@"Open In...")]) {
        NSString *file = [[RGMedia shared] fileFor:m[@"media"]];
        if (file) [self openDocument:file menu:YES];
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (sheet.tag == kViewerSheet || sheet.tag == kViewerDeleteSheet) { [self viewerSheet:sheet clicked:index]; return; }
    if (sheet.tag == kStripSheet) { if (index >= 0 && index != sheet.cancelButtonIndex) [self stripOption:[sheet buttonTitleAtIndex:index]]; return; }
    if (sheet.tag == kScheduleSheet) { if (index != sheet.cancelButtonIndex) [self scheduleSheetClicked:index]; return; }
    if (sheet.tag == kSelectDeleteSheet) {
        if (index >= 0 && index != sheet.cancelButtonIndex) [self deleteSelected:[[sheet buttonTitleAtIndex:index] isEqualToString:RGL(@"Delete for everyone")]];
        return;
    }
    if (sheet.tag == kQueuedSheet) {
        NSString *uid = self.rgQueuedUid, *title = index >= 0 ? [sheet buttonTitleAtIndex:index] : @"";
        self.rgQueuedUid = nil;
        if (!uid || index == sheet.cancelButtonIndex) return;
        if ([title isEqualToString:RGL(@"Delete")]) [[RGOutbox shared] cancel:uid];
        else if ([title isEqualToString:RGL(@"Try Again")]) [[RGOutbox shared] retry:uid];
        else if ([title isEqualToString:RGL(@"Try Now")]) [[RGOutbox shared] retry:uid];
        return;
    }
    if (sheet.tag == kAttachMoreSheet || sheet.tag == kAttachItemSheet) {
        NSString *title = index >= 0 && index != sheet.cancelButtonIndex ? [sheet buttonTitleAtIndex:index] : @"";
        NSMutableDictionary *a = self.rgSheetAttachment;
        self.rgSheetAttachment = nil;
        if ([title isEqualToString:RGL(@"Send Separately")] || [title isEqualToString:RGL(@"Send as a Group")]) {
            self.rgFilesApart = [title isEqualToString:RGL(@"Send Separately")];
            [self showAttachments];
        }
        else if ([title isEqualToString:RGL(@"Send as Files")]) [self setAsFiles:YES];
        else if ([title isEqualToString:RGL(@"Send as Photos and Videos")]) [self setAsFiles:NO];
        else if ([title isEqualToString:RGL(@"Hide All with Spoiler")] || [title isEqualToString:RGL(@"Remove All Spoilers")]) {
            BOOL on = [title isEqualToString:RGL(@"Hide All with Spoiler")];
            for (NSMutableDictionary *x in self.rgAttachments) { if (on) x[@"spoiler"] = @YES; else [x removeObjectForKey:@"spoiler"]; }
            [self showAttachments];
        } else if ([title isEqualToString:RGL(@"Hide with Spoiler")] || [title isEqualToString:RGL(@"Remove Spoiler")]) {
            if ([title isEqualToString:RGL(@"Hide with Spoiler")]) a[@"spoiler"] = @YES; else [a removeObjectForKey:@"spoiler"];
            [self showAttachments];
        } else if ([title isEqualToString:RGL(@"Edit Photo")]) {
            [self editAttachment:a];
        }
        return;
    }
    if (sheet.tag == kAttachSheet) {
        NSString *title = index >= 0 && index != sheet.cancelButtonIndex ? [sheet buttonTitleAtIndex:index] : @"";
        if ([title isEqualToString:RGL(@"Take Photo or Video")]) [self pickFrom:UIImagePickerControllerSourceTypeCamera];
        else if ([title isEqualToString:RGL(@"Choose Photo or Video")]) [self chooseExisting];
        else if ([title isEqualToString:RGL(@"Poll")]) [self newPoll];
        else if ([title isEqualToString:RGL(@"Location")]) [self newLocation];
        else self.rgSwapTarget = 0;
        return;
    }
    if (sheet.tag == kStopPollSheet) {
        long long mid = self.rgStopPoll;
        self.rgStopPoll = 0;
        if (mid && index == sheet.destructiveButtonIndex) [self pollRequest:mid action:@"stop" fields:@{} failure:RGL(@"Couldn't stop it.")];
        return;
    }
    // Delete's second step.
    NSDictionary *m = self.rgSheetMsg;
    self.rgSheetMsg = nil;
    BOOL deleting = self.rgDeleteSheet;
    self.rgDeleteSheet = NO;
    if (!deleting || !m || index == sheet.cancelButtonIndex || index < 0) return;
    [self deleteMessage:m forAll:[[sheet buttonTitleAtIndex:index] isEqualToString:RGL(@"Delete for everyone")]];
}

- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    if (sheet.tag == kViewerSheet || sheet.tag == kViewerDeleteSheet || sheet.tag == kScheduleSheet || sheet.tag == kAttachSheet || sheet.tag == kQueuedSheet || sheet.tag == kSelectDeleteSheet || sheet.tag == kStopPollSheet ||
        sheet.tag == kAttachMoreSheet || sheet.tag == kAttachItemSheet) return;
    if (index == sheet.cancelButtonIndex || index < 0) { self.rgSheetMsg = nil; self.rgDeleteSheet = NO; }
}

- (void)deleteMessage:(NSDictionary *)m forAll:(BOOL)all {
    self.rgDeleteSheet = NO;
    NSString *ids = [self idsOf:m];
    NSDictionary *fields = @{ @"ids": ids, @"revoke": all ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't delete it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        [self dropDeleted:ids];
        [self load:YES];
    }];
}

- (void)pin:(NSDictionary *)m on:(BOOL)on {
    NSDictionary *fields = @{ @"msg": m[@"id"], @"pin": on ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/pin"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't pin it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        [self load:YES];
        [self recheck:[m[@"id"] longLongValue]];
    }];
}

// Forward: pick a chat (only those we can post in), which then opens with
// the "Forward message" strip; sending (with or without a comment) forwards.
- (void)forward:(NSDictionary *)m {
    [self forwardIds:[self idsOf:m] line:[self lineOf:m]];
}

// ids: comma-separated, oldest first (1.6.0: also the selected ones).
- (void)forwardIds:(NSString *)ids line:(NSString *)line {
    [self.rgInput resignFirstResponder];
    RGForwardViewController *picker = [[RGForwardViewController alloc] init];
    long long from = self.rgChatId;
    UINavigationController *nav = self.navigationController;
    __weak UINavigationController *weakNav = nav;
    picker.onPick = ^(NSDictionary *chat) {
        UINavigationController *n = weakNav;
        RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
        [target startForwardFrom:from ids:ids line:line];
        [n dismissViewControllerAnimated:YES completion:nil];
        // The chat list, then the target chat (Back goes to the list).
        NSArray *stack = n.viewControllers.count ? @[n.viewControllers[0], target] : @[target];
        [n setViewControllers:stack animated:YES];
    };
    UINavigationController *modal = [[UINavigationController alloc] initWithRootViewController:picker];
    [self presentViewController:modal animated:YES completion:nil];
}

// Deleted messages go from the list at once (1.6.0): a refresh only
// brings the newest ones again, so an older one stayed until reopening.
- (void)dropDeleted:(NSString *)ids {
    NSMutableSet *gone = [NSMutableSet set];
    for (NSString *v in [ids componentsSeparatedByString:@","]) if ([v longLongValue]) [gone addObject:@([v longLongValue])];
    NSMutableArray *left = [NSMutableArray array];
    for (NSDictionary *m in self.rgMessages) if (![gone containsObject:@([m[@"id"] longLongValue])]) [left addObject:m];
    if (left.count != self.rgMessages.count) [self showMessages:left];
}

#pragma mark - selecting messages (1.6.0)

// Select (the message menu): circles at the left, this message picked;
// taps pick and unpick (an album's photos one by one too), the bar under
// the list has Delete and Forward. Cancel (the header) ends it.
// Select's buttons (1.15.0): a bottom-bar button with its arrow (Reply's
// before the word, Forward's after it).
- (UIButton *)selectBarButton:(NSString *)title icon:(NSString *)icon right:(BOOL)right {
    return [RGFormat selectBarButton:title icon:icon right:right];
}

- (UIImage *)selectIcon:(NSString *)kind color:(UIColor *)color {
    return [RGFormat selectIcon:kind color:color];
}

- (void)startSelecting:(NSDictionary *)m {
    if (self.rgSelecting) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWaitingMenu) object:nil];
    self.rgMenuWaiting = nil;
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    [self showSuggestions:nil];
    self.rgSelecting = YES;
    self.rgSelected = [NSMutableOrderedSet orderedSet];
    NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : (m[@"id"] ? @[m[@"id"]] : @[]);
    for (id n in ids) [self.rgSelected addObject:@([n longLongValue])];
    self.rgSelectTap.enabled = YES;
    self.rgHeaderItem = self.navigationItem.rightBarButtonItem;
    // (1.15.0) The header: ✕ + "N Selected" on the left, Save / Delete
    // on the right (the chat's title hidden meanwhile).
    [self.navigationItem setHidesBackButton:YES animated:NO];
    self.navigationItem.titleView.hidden = YES;
    [self.navigationItem setLeftBarButtonItem:[[UIBarButtonItem alloc] initWithCustomView:self.rgSelectHead] animated:NO];
    [self.navigationItem setRightBarButtonItem:[[UIBarButtonItem alloc] initWithCustomView:self.rgSelectTools] animated:NO];
    self.rgBar.hidden = YES;
    self.rgSelectBar.hidden = NO;
    [self updateSelection:YES];
    [UIView animateWithDuration:0.2 animations:^{ [self layoutForKeyboard]; }];
}

// Holding a message starts selecting with it; while selecting, holding
// and sliding (1.6.1) selects every message slid over (or unselects, when
// the first one was selected), scrolling slowly near the list's edges.
- (void)messageHeld:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        if (self.rgSwipeCell) return;
        NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[g locationInView:self.rgTable]];
        if (!path || path.row >= (NSInteger)self.rgRows.count) return;
        NSDictionary *row = self.rgRows[path.row];
        // (1.11.0) Over a reaction pill: who reacted, not Select.
        RGMessageCell *held = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
        if (!self.rgSelecting && [held isKindOfClass:[RGMessageCell class]] && [held holdPillAt:[g locationInView:held]]) {
            g.enabled = NO; g.enabled = YES;   // (no drag-selecting after it)
            return;
        }
        NSArray *ids = [RGMessageCell selectableIds:row];
        if (!ids.count) return;
        // (1.15.0) Held on one photo of an album: that photo only (beside
        // it or on the caption: the whole message).
        long long tile = [held isKindOfClass:[RGMessageCell class]] ? [held tileMessageAt:[g locationInView:held]] : 0;
        self.rgDragTile = tile;
        if (tile) ids = @[@(tile)];
        if (!self.rgSelecting) {
            [self startSelecting:row[@"msg"]];
            if (tile) [self.rgSelected removeAllObjects];
            self.rgDragSelects = YES;
        } else {
            BOOL all = YES;
            for (id n in ids) if (![self.rgSelected containsObject:@([n longLongValue])]) all = NO;
            self.rgDragSelects = !all;
        }
        self.rgDragAnchor = path.row;
        self.rgDragBase = [self.rgSelected copy];
        self.rgDragPoint = [g locationInView:self.view];
        [self dragTo:path.row];
        return;
    }
    if (!self.rgSelecting || !self.rgDragBase) return;
    if (g.state == UIGestureRecognizerStateChanged) {
        self.rgDragPoint = [g locationInView:self.view];
        [self dragMoved];
        if (!self.rgDragTimer) {
            self.rgDragTimer = [NSTimer timerWithTimeInterval:1.0 / 30 target:self selector:@selector(dragScroll) userInfo:nil repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.rgDragTimer forMode:NSRunLoopCommonModes];
        }
        return;
    }
    // Lifted: done.
    [self.rgDragTimer invalidate];
    self.rgDragTimer = nil;
    self.rgDragBase = nil;
}

// The row under the finger (above the list: the top one shown, below:
// the bottom one).
- (void)dragMoved {
    CGPoint p = [self.view convertPoint:self.rgDragPoint toView:self.rgTable];
    CGRect shown = self.rgTable.bounds;
    p.y = MIN(MAX(p.y, CGRectGetMinY(shown) + 1), CGRectGetMaxY(shown) - 1);
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:p];
    if (path) [self dragTo:path.row];
}

// Everything between the first row and this one selected (or unselected),
// on top of what was selected before the slide; 100 at most.
- (void)dragTo:(NSInteger)rowIndex {
    NSInteger from = MIN(self.rgDragAnchor, rowIndex), to = MAX(self.rgDragAnchor, rowIndex);
    NSMutableOrderedSet *next = [self.rgDragBase mutableCopy] ?: [NSMutableOrderedSet orderedSet];
    for (NSInteger i = from; i <= to && i < (NSInteger)self.rgRows.count; i++) {
        // (1.15.0: the photo the hold began on, while the slide stays there.)
        NSArray *ids = from == to && i == self.rgDragAnchor && self.rgDragTile ? @[@(self.rgDragTile)] : [RGMessageCell selectableIds:self.rgRows[i]];
        for (id n in ids) {
            NSNumber *num = @([n longLongValue]);
            if (!self.rgDragSelects) { [next removeObject:num]; continue; }
            if ([next containsObject:num]) continue;
            if (next.count >= 100) break;
            [next addObject:num];
        }
    }
    if ([next isEqual:self.rgSelected]) return;
    self.rgSelected = next;
    [self updateSelection:NO];
}

// The finger near the list's top or bottom edge (or past it): the list
// scrolls that way, faster the closer, and the slide goes on selecting.
- (void)dragScroll {
    CGRect list = self.rgTable.frame;
    CGFloat y = self.rgDragPoint.y, edge = 50, speed = 0;
    if (y < CGRectGetMinY(list) + edge) speed = -MIN(edge, CGRectGetMinY(list) + edge - y) / edge * 12;
    else if (y > CGRectGetMaxY(list) - edge) speed = MIN(edge, y - (CGRectGetMaxY(list) - edge)) / edge * 12;
    if (!speed) return;
    CGFloat most = MAX(self.rgTable.contentSize.height - self.rgTable.bounds.size.height, 0);
    CGPoint o = self.rgTable.contentOffset;
    CGFloat ny = MIN(MAX(o.y + speed, 0), most);
    if (ny == o.y) return;
    self.rgTable.contentOffset = CGPointMake(o.x, ny);
    [self dragMoved];
}

- (void)endSelecting {
    if (!self.rgSelecting) return;
    self.rgSelectEndedAt = [NSDate timeIntervalSinceReferenceDate];
    [self.rgDragTimer invalidate];
    self.rgDragTimer = nil;
    self.rgDragBase = nil;
    self.rgSelecting = NO;
    [self.rgSelected removeAllObjects];
    self.rgSelectTap.enabled = NO;
    [self.navigationItem setRightBarButtonItem:self.rgHeaderItem animated:NO];
    self.rgHeaderItem = nil;
    [self.navigationItem setLeftBarButtonItem:nil animated:NO];
    [self.navigationItem setHidesBackButton:NO animated:NO];
    self.navigationItem.titleView.hidden = NO;
    self.rgBar.hidden = NO;
    self.rgSelectBar.hidden = YES;
    [self updateSelection:YES];
    [UIView animateWithDuration:0.2 animations:^{ [self layoutForKeyboard]; }];
}

- (void)updateSelection:(BOOL)animated {
    NSSet *picked = self.rgSelecting ? [NSSet setWithArray:self.rgSelected.array] : nil;
    for (UITableViewCell *cell in self.rgTable.visibleCells) {
        if ([cell isKindOfClass:[RGMessageCell class]]) [(RGMessageCell *)cell showSelecting:self.rgSelecting selected:picked animated:animated];
    }
    // (1.15.0) Each photo of an album counts: they're selected one by one.
    NSUInteger n = self.rgSelected.count;
    self.rgSelectTitle.text = !n ? RGL(@"Select messages") : RGPlural(n, @"%ld Selected", @"%ld Selected");
    self.rgSelectForward.enabled = self.rgSelectDeleteIcon.enabled = n > 0;
    // Save only when everything selected has photos / videos.
    BOOL save = [self selectedSaveItems].count > 0;
    self.rgSelectSaveIcon.hidden = !save;
    self.rgSelectReply.enabled = [self selectedReplyTarget] != nil;
}

// The message Reply would answer (1.15.0): what's selected is all of one
// row (a message, or photos of one album: one photo is replied to by
// itself, several by the album); nil otherwise, or where there's no box.
- (NSDictionary *)selectedReplyTarget {
    if (!self.rgSelecting || !self.rgSelected.count || self.rgInput.hidden) return nil;
    NSInteger row = NSNotFound;
    for (NSNumber *n in self.rgSelected) {
        NSInteger r = [self rowOf:[n longLongValue]];
        if (r == NSNotFound || (row != NSNotFound && r != row)) return nil;
        row = r;
    }
    NSDictionary *m = self.rgRows[row][@"msg"];
    if ([m[@"service"] isKindOfClass:[NSString class]] || [m[@"uid"] isKindOfClass:[NSString class]]) return nil;
    if (self.rgSelected.count == 1 && [m[@"albumItems"] count] > 1) {
        long long one = [self.rgSelected[0] longLongValue];
        for (NSDictionary *item in self.rgMessages) if ([item[@"id"] longLongValue] == one) return item;
    }
    return m;
}

- (void)selectReply {
    NSDictionary *m = [self selectedReplyTarget];
    if (!m) return;
    [self endSelecting];
    [self startReply:m];
}

// What Save would keep: every selected message's photos / videos, or
// nothing when any of them has none.
- (NSArray *)selectedSaveItems {
    if (!self.rgSelecting || !self.rgSelected.count) return nil;
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (NSDictionary *m in self.rgMessages) if ([m isKindOfClass:[NSDictionary class]] && m[@"id"]) byId[@([m[@"id"] longLongValue])] = m;
    NSMutableArray *items = [NSMutableArray array];
    for (NSNumber *n in [self.rgSelected.array sortedArrayUsingSelector:@selector(compare:)]) {
        NSArray *one = byId[n] ? [RGSaver itemsOf:byId[n]] : nil;
        if (!one.count) return nil;
        [items addObjectsFromArray:one];
    }
    return items;
}

- (void)selectSave {
    NSArray *items = [self selectedSaveItems];
    if (!items.count) return;
    [RGSaver save:items];
    [self endSelecting];
}

- (void)selectTapped:(UITapGestureRecognizer *)g {
    if (!self.rgSelecting) return;
    // (Two recognizers may both bring the same tap: once only.)
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.rgSelectTapAt < 0.2) return;
    self.rgSelectTapAt = now;
    CGPoint p = [g locationInView:self.rgTable];
    [self selectAt:p path:[self.rgTable indexPathForRowAtPoint:p]];
}

// A tap's row (and the album photo under p, when p is known) picked or
// unpicked.
- (void)selectAt:(CGPoint)p path:(NSIndexPath *)path {
    if (!path || path.row >= (NSInteger)self.rgRows.count) return;
    NSArray *ids = [RGMessageCell selectableIds:self.rgRows[path.row]];
    if (!ids.count) return;
    // A photo of an album: just that one (the circle at the left: all).
    UITableViewCell *cell = [self.rgTable cellForRowAtIndexPath:path];
    long long tile = !isnan(p.x) && [cell isKindOfClass:[RGMessageCell class]] ? [(RGMessageCell *)cell tileMessageAt:[self.rgTable convertPoint:p toView:cell]] : 0;
    NSMutableArray *picked = [NSMutableArray array];
    if (tile) [picked addObject:@(tile)];
    else for (id n in ids) [picked addObject:@([n longLongValue])];
    BOOL all = YES;
    for (NSNumber *n in picked) if (![self.rgSelected containsObject:n]) all = NO;
    if (all) {
        [self.rgSelected removeObjectsInArray:picked];
        // (1.12.0) The last one unticked: Select ends by itself.
        if (!self.rgSelected.count) { [self endSelecting]; return; }
    } else {
        NSMutableArray *add = [NSMutableArray array];
        for (NSNumber *n in picked) if (![self.rgSelected containsObject:n]) [add addObject:n];
        if (self.rgSelected.count + add.count > 100) { [self tell:RGL(@"You can select up to 100 messages.")]; return; }
        [self.rgSelected addObjectsFromArray:add];
    }
    [self updateSelection:NO];
}

// The picked ids, oldest first (Telegram forwards them in that order).
- (NSString *)selectedIds {
    NSArray *sorted = [self.rgSelected.array sortedArrayUsingSelector:@selector(compare:)];
    return [sorted componentsJoinedByString:@","];
}

// What Telegram allows with all of them (/props), then done.
- (void)selectionProps:(void (^)(NSDictionary *props))done {
    if (self.rgSelectBusy || !self.rgSelected.count) return;
    self.rgSelectBusy = YES;
    [[RGAPI shared] get:[self path:[@"/props?ids=" stringByAppendingString:[self selectedIds]]] done:^(NSInteger status, id json, NSString *error) {
        self.rgSelectBusy = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) { [self tell:error ?: RGL(@"Couldn't reach the server. Try again.")]; return; }
        if (self.rgSelecting) done(json);
    }];
}

- (void)selectForward {
    NSUInteger n = self.rgSelected.count;
    [self selectionProps:^(NSDictionary *p) {
        if (![p[@"forward"] boolValue]) { [self tell:n == 1 ? RGL(@"This message can't be forwarded.") : RGL(@"Some of these messages can't be forwarded.")]; return; }
        [self forwardIds:[self selectedIds] line:RGPlural(n, @"%ld message", @"%ld messages")];
    }];
}

- (void)selectDelete {
    NSUInteger n = self.rgSelected.count;
    [self selectionProps:^(NSDictionary *p) {
        BOOL all = [p[@"deleteForAll"] boolValue], me = [p[@"deleteForMe"] boolValue];
        if (!all && !me) { [self tell:n == 1 ? RGL(@"This message can't be deleted.") : RGL(@"Some of these messages can't be deleted.")]; return; }
        NSString *title = RGPlural(n, @"Delete %ld message?", @"Delete %ld messages?");
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kSelectDeleteSheet;
        if (all) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete for everyone")];
        if (me) {
            NSInteger i = [sheet addButtonWithTitle:RGL(@"Delete for me")];
            if (!all) sheet.destructiveButtonIndex = i;
        }
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:self.view];
    }];
}

- (void)deleteSelected:(BOOL)forAll {
    if (!self.rgSelecting || !self.rgSelected.count) return;
    NSString *ids = [self selectedIds];
    NSDictionary *fields = @{ @"ids": ids, @"revoke": forAll ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) { [self tell:error ?: RGL(@"Couldn't delete them.")]; return; }
        [self endSelecting];
        [self dropDeleted:ids];
        [self load:YES];
    }];
}

#pragma mark - pinned banner and jumping (0.4.1)

// The pin shown on the bar (1.2.0): "Pinned message #N" (N from the
// oldest, like the website), its line, and where a tap goes.
- (void)showPin:(NSInteger)i {
    NSArray *pins = self.rgPins;
    if (i < 0 || i >= (NSInteger)pins.count) { self.rgPinnedId = 0; return; }
    self.rgPinShown = i;
    NSDictionary *p = pins[i];
    self.rgPinnedId = [p[@"id"] longLongValue];
    self.rgPinnedText.text = [p[@"text"] isKindOfClass:[NSString class]] ? p[@"text"] : @"";
    self.rgPinTitle.text = pins.count > 1 ? [NSString stringWithFormat:RGL(@"Pinned message #%lu"), (unsigned long)(pins.count - i)] : RGL(@"Pinned message");
}

// The closest pin above the middle of the screen (where a jump puts a
// message), the latest at the bottom of a live chat; not while stepping
// after a tap.
- (void)updatePin {
    if (self.rgPins.count < 2 || self.rgPinLocked || self.rgPinned.hidden) return;
    if (!self.rgAround && [self isAtBottom]) { if (self.rgPinShown) [self showPin:0]; return; }
    UITableView *t = self.rgTable;
    CGFloat top = t.contentOffset.y + t.contentInset.top;
    CGFloat visible = t.bounds.size.height - t.contentInset.top - t.contentInset.bottom;
    NSIndexPath *path = [t indexPathForRowAtPoint:CGPointMake(10, top + visible / 2)];
    long long at = 0;
    // (A date line or divider there: the next message under it.)
    for (NSInteger r = path ? path.row : (NSInteger)self.rgRows.count; r < (NSInteger)self.rgRows.count && !at; r++)
        at = [self.rgRows[r][@"msg"][@"id"] longLongValue];
    NSInteger shown = 0;
    if (at) {
        for (NSUInteger i = 0; i < self.rgPins.count; i++)
            if ([self.rgPins[i][@"id"] longLongValue] < at) { shown = i; break; }
        // (Above every pin: the latest again.)
        if ([[self.rgPins lastObject][@"id"] longLongValue] >= at) shown = 0;
    }
    if (shown != self.rgPinShown) [self showPin:shown];
}

// A tap goes to the pin shown, and the one before it shows next.
- (void)pinnedTapped {
    if (!self.rgPinnedId) return;
    long long go = self.rgPinnedId;
    if (self.rgPins.count > 1) {
        [self showPin:self.rgPinShown + 1 < (NSInteger)self.rgPins.count ? self.rgPinShown + 1 : 0];
        self.rgPinLocked = YES;
    }
    [self jumpTo:go];
}

- (void)openPinnedList {
    RGScheduledViewController *vc = [[RGScheduledViewController alloc] initPinnedInChat:self.rgChatId thread:self.rgThread];
    __weak RGChatViewController *weakSelf = self;
    vc.onGoTo = ^(long long messageId) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        // (Its pin shows next on the bar's step: the one before it.)
        for (NSUInteger i = 0; i < me.rgPins.count; i++) {
            if ([me.rgPins[i][@"id"] longLongValue] != messageId || me.rgPins.count < 2) continue;
            [me showPin:i + 1 < me.rgPins.count ? i + 1 : 0];
            me.rgPinLocked = YES;
        }
        [me jumpTo:messageId];
    };
    [self.navigationController pushViewController:vc animated:YES];
}

// A pin with a list beside it (1.2.0, Telegram's "pinned messages"),
// in the paperclip's gray: the website's pin (icons.js) full size, its
// corners rounded by a round-joined outline, and three lines to its
// right: it leans right, so the top line is the shortest and the bottom
// one the longest, with a small gap to the pin.
- (UIImage *)pinIcon:(UIColor *)color {
    static const CGFloat pts[][2] = { {10.6, 1.4}, {14.6, 5.4}, {13.2, 6.1}, {10.9, 8.4}, {11.3, 11.6}, {10.3, 12.6},
        {7.5, 9.8}, {3.2, 14.1}, {1.9, 14.1}, {1.9, 12.8}, {6.2, 8.5}, {3.4, 5.7}, {4.4, 4.7}, {7.6, 5.1}, {9.9, 2.8} };
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), 22.0f / 24, 22.0f / 24);
    UIBezierPath *pin = [UIBezierPath bezierPath];
    for (NSUInteger i = 0; i < sizeof(pts) / sizeof(pts[0]); i++) {
        CGPoint q = CGPointMake(pts[i][0] * 0.9f, 3 + pts[i][1] * 0.9f);
        if (i) [pin addLineToPoint:q]; else [pin moveToPoint:q];
    }
    [pin closePath];
    pin.lineWidth = 1.1f;
    pin.lineJoinStyle = kCGLineJoinRound;
    [color setFill];
    [color setStroke];
    [pin fill];
    [pin stroke];
    UIBezierPath *lines = [UIBezierPath bezierPath];
    [lines moveToPoint:CGPointMake(15, 7)];   [lines addLineToPoint:CGPointMake(22, 7)];
    [lines moveToPoint:CGPointMake(12.5, 12)]; [lines addLineToPoint:CGPointMake(22, 12)];
    [lines moveToPoint:CGPointMake(9, 17)];   [lines addLineToPoint:CGPointMake(22, 17)];
    lines.lineWidth = 2;
    lines.lineCapStyle = kCGLineCapRound;
    [lines stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)messageCell:(RGMessageCell *)cell jumpTo:(long long)messageId {
    // The reply is kept on the trail, for ↓ to come back to.
    NSIndexPath *p = [self.rgTable indexPathForCell:cell];
    long long from = p && p.row < (NSInteger)self.rgRows.count ? [self.rgRows[p.row][@"msg"][@"id"] longLongValue] : 0;
    if (from && ![[self.rgTrail lastObject] isEqual:@(from)]) [self.rgTrail addObject:@(from)];
    NSDictionary *q = [cell replyQuote];
    self.rgJumpQuote = q ? @{ @"id": @(messageId), @"text": q[@"text"], @"pos": q[@"pos"] } : nil;
    [self jumpTo:messageId];
}

- (NSInteger)rowOf:(long long)messageId {
    for (NSUInteger i = 0; i < self.rgRows.count; i++) {
        NSDictionary *m = self.rgRows[i][@"msg"];
        if (!m) continue;
        if ([m[@"id"] longLongValue] == messageId) return i;
        for (NSNumber *n in ([m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[])) {
            if ([n longLongValue] == messageId) return i;
        }
    }
    return NSNotFound;
}

// Scrolls to the message and lights it up; if it isn't loaded, older
// batches load until it is (up to 30 of 100: 3,000 messages).
- (void)jumpTo:(long long)messageId {
    [self jumpTo:messageId animated:YES];
}

- (void)dropSkeleton {
    [self.rgSkeleton removeFromSuperview];
    self.rgSkeleton = nil;
}

- (void)jumpTo:(long long)messageId animated:(BOOL)animated {
    NSInteger row = [self rowOf:messageId];
    if (row != NSNotFound && self.rgDayTarget == messageId) {
        // (1.10.3) A day's first message: its day line at the top.
        self.rgDayTarget = 0;
        self.rgJumpTarget = 0;
        if (self.rgSkeleton) [self dropSkeleton];
        NSInteger dayRow = row > 0 && [self.rgRows[row - 1][@"kind"] isEqual:@"day"] ? row - 1 : row;
        [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:dayRow inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:animated];
        return;
    }
    if (row != NSNotFound) {
        self.rgJumpTarget = 0;
        // Found behind the opening loader: shown right there.
        if (self.rgSkeleton) { [self dropSkeleton]; animated = NO; }
        NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:0];
        [self.rgTable scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:animated];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            RGMessageCell *cell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
            NSDictionary *q = [self.rgJumpQuote[@"id"] longLongValue] == messageId ? self.rgJumpQuote : nil;
            if (q) self.rgJumpQuote = nil;
            if (![cell isKindOfClass:[RGMessageCell class]]) return;
            if (!q) { if (![cell flashTile:messageId]) [cell flash]; return; }
            CGRect box = [cell flashQuote:q[@"text"] at:[q[@"pos"] integerValue]];
            if (CGRectIsNull(box)) return;
            // (A message taller than the screen: on to the quoted words.)
            UITableView *t = self.rgTable;
            box = [cell convertRect:box toView:t];
            CGFloat top = t.contentOffset.y + t.contentInset.top, h = t.bounds.size.height - t.contentInset.top - t.contentInset.bottom;
            if (box.origin.y >= top + 10 && CGRectGetMaxY(box) <= top + h - 10) return;
            CGFloat y = CGRectGetMidY(box) - h / 2 - t.contentInset.top;
            y = MAX(-t.contentInset.top, MIN(y, t.contentSize.height + t.contentInset.bottom - t.bounds.size.height));
            [t setContentOffset:CGPointMake(0, y) animated:YES];
        });
        return;
    }
    // Not loaded: the messages around it (0.7.5; paging back to it 100 at
    // a time took long enough to time out).
    [self loadAround:messageId];
}

- (void)loadAround:(long long)messageId {
    if (self.rgLoadingAround) return;
    self.rgLoadingAround = YES;
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/around?at=%lld", messageId]] done:^(NSInteger status, id json, NSString *error) {
        NSArray *page = [json isKindOfClass:[NSDictionary class]] && [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : nil;
        BOOL there = NO;
        for (NSDictionary *m in page) if ([m[@"id"] longLongValue] == messageId) there = YES;
        BOOL unread = self.rgAroundUnread;
        self.rgAroundUnread = NO;
        if (!there && unread) {   // (the last read one is gone: the newest page as it was)
            self.rgLoadingAround = NO;
            if (self.rgSkeleton) { [self dropSkeleton]; [self scrollToBottom:NO]; }
            return;
        }
        if (!there) {
            self.rgLoadingAround = NO;
            if (self.rgSkeleton) { [self dropSkeleton]; [self scrollToBottom:NO]; }
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"That message isn't available any more.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        self.rgAround = [json[@"hasNewer"] boolValue];
        self.rgHasOlder = [json[@"hasOlder"] boolValue];
        self.rgOlderLoaded = YES;
        [self showMessages:page anchored:NO then:^(BOOL shown) {
            self.rgLoadingAround = NO;
            if (!shown) return;
            [self showOlderLoader];
            if (self.rgSkeleton) [self dropSkeleton];
            if (!unread || ![self openAtPlace]) [self jumpTo:messageId animated:NO];
            [self updateJump];
        }];
    }];
}

// Near the end of a page around a message: the next newer batch; at the
// newest the chat is live again.
- (void)loadNewer {
    long long newest = 0;
    for (NSDictionary *m in self.rgMessages) newest = MAX(newest, [m[@"id"] longLongValue]);
    if (!newest) return;
    self.rgLoadingNewer = YES;
    self.rgLastNewer = [NSDate timeIntervalSinceReferenceDate];
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/newer?after=%lld", newest]] done:^(NSInteger status, id json, NSString *error) {
        NSArray *newer = [json isKindOfClass:[NSDictionary class]] && [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : nil;
        if (!newer) { self.rgLoadingNewer = NO; return; }
        BOOL more = [json[@"hasMore"] boolValue];
        [self showMessages:[self.rgMessages arrayByAddingObjectsFromArray:newer] anchored:NO then:^(BOOL shown) {
            self.rgLoadingNewer = NO;
            if (!more && self.rgAround) {
                self.rgAround = NO;   // live from here
                [self load:YES];
            }
            [self updateJump];
        }];
    }];
}

#pragma mark - swipe to reply (0.4.1)

- (UIImage *)replyArrowImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    [[UIColor colorWithWhite:0 alpha:0.25] setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, 30, 30));
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(13, 9)];
    [p addLineToPoint:CGPointMake(8, 14)];
    [p addLineToPoint:CGPointMake(13, 19)];
    [p moveToPoint:CGPointMake(8, 14)];
    [p addCurveToPoint:CGPointMake(22, 21) controlPoint1:CGPointMake(17, 14) controlPoint2:CGPointMake(22, 15)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [[UIColor whiteColor] setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)ringDragged:(UIPanGestureRecognizer *)g {
    RGPhotoTile *tile = self.rgRingTile;
    if (!tile) return;
    [tile ringDrag:g.state at:[g locationInView:tile]];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    // (1.12.0: holding Send schedules; holding the mic records.)
    if (g == self.rgRecordHold) return [self micMode] && !self.rgRecorder && !self.rgSending;
    if (g == self.rgSendHold) return ![self micMode];
    if (self.rgSelecting && (g == self.rgPan || g == self.rgRingPan)) return NO;   // (a tap picks: 1.6.0)
    if (g == self.rgRingPan) {
        // Where the finger went down (the pan starts after some moving).
        CGPoint now = [g locationInView:self.rgTable], moved = [self.rgRingPan translationInView:self.rgTable];
        CGPoint start = CGPointMake(now.x - moved.x, now.y - moved.y);
        for (UIView *hit = [self.rgTable hitTest:start withEvent:nil]; hit; hit = hit.superview) {
            if (![hit isKindOfClass:[RGPhotoTile class]]) continue;
            RGPhotoTile *tile = (RGPhotoTile *)hit;
            if (![tile ringContains:[self.rgTable convertPoint:start toView:tile]]) return NO;
            self.rgRingTile = tile;
            return YES;
        }
        return NO;
    }
    if (g != self.rgPan) return YES;
    CGPoint v = [self.rgPan velocityInView:self.rgTable];
    if (v.x >= 0 || fabsf(v.x) < fabsf(v.y) * 1.5f || self.rgInput.hidden) return NO;
    // A voice message's waveform, a playing video message's ring: they
    // take drags themselves (0.8.2).
    for (UIView *hit = [self.rgTable hitTest:[self.rgPan locationInView:self.rgTable] withEvent:nil]; hit; hit = hit.superview) {
        if ([hit respondsToSelector:@selector(rgTakesDrags)] && [hit rgTakesDrags]) return NO;
    }
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[self.rgPan locationInView:self.rgTable]];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return NO;
    NSDictionary *row = self.rgRows[path.row];
    NSDictionary *m = row[@"msg"];
    if (![row[@"kind"] isEqualToString:@"msg"] || ![m[@"id"] longLongValue]) return NO;
    self.rgSwipeCell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
    self.rgSwipeMsg = m;
    // (1.15.0) Started on one photo of an album: a reply to that photo.
    if ([m[@"albumItems"] count] > 1 && [self.rgSwipeCell isKindOfClass:[RGMessageCell class]]) {
        CGPoint now = [self.rgPan locationInView:self.rgTable], moved = [self.rgPan translationInView:self.rgTable];
        CGPoint start = CGPointMake(now.x - moved.x, now.y - moved.y);
        long long tile = [self.rgSwipeCell tileMessageAt:[self.rgTable convertPoint:start toView:self.rgSwipeCell]];
        if (tile && tile != [m[@"headId"] longLongValue])
            for (NSDictionary *one in self.rgMessages) if ([one[@"id"] longLongValue] == tile) { self.rgSwipeMsg = one; break; }
    }
    return self.rgSwipeCell != nil;
}

- (void)swiped:(UIPanGestureRecognizer *)pan {
    RGMessageCell *cell = self.rgSwipeCell;
    if (!cell) return;
    CGFloat dx = MAX(-kSwipeMax, MIN(0, [pan translationInView:self.rgTable].x));
    CGRect cf = cell.frame;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        // (The bounds' origin, not a transform: the cell sets its content
        // view's frame on every layout, and a transform didn't show.)
        CGRect bounds = cell.contentView.bounds;
        bounds.origin.x = -dx;
        cell.contentView.bounds = bounds;
        UIImageView *arrow = self.rgSwipeArrow;
        arrow.hidden = NO;
        [self.rgTable bringSubviewToFront:arrow];
        CGFloat k = MIN(1, -dx / kSwipeReply);
        arrow.alpha = k;
        arrow.center = CGPointMake(CGRectGetMaxX(cf) - 22 + (1 - k) * 20, CGRectGetMidY(cf));
        return;
    }
    BOOL reply = pan.state == UIGestureRecognizerStateEnded && -dx >= kSwipeReply;
    NSDictionary *m = self.rgSwipeMsg;
    self.rgSwipeCell = nil;
    self.rgSwipeMsg = nil;
    [UIView animateWithDuration:0.2 animations:^{
        CGRect bounds = cell.contentView.bounds;
        bounds.origin.x = 0;
        cell.contentView.bounds = bounds;
        self.rgSwipeArrow.alpha = 0;
    } completion:^(BOOL done) {
        self.rgSwipeArrow.hidden = YES;
    }];
    if (reply) [self startReply:m];
}

#pragma mark - links, join, mute (0.5.5)

#pragma mark - search in the chat (1.4.0)

// The strip over the pinned banner (same place and look): query and
// "N of M" on the left, ▲ ▼ ✕ on the right.
- (UIImage *)chevron:(BOOL)up color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    p.lineWidth = 2.4;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [p moveToPoint:CGPointMake(5.5, up ? 14.5 : 8)];
    [p addLineToPoint:CGPointMake(11, up ? 9 : 13.5)];
    [p addLineToPoint:CGPointMake(16.5, up ? 14.5 : 8)];
    [color setStroke];
    [p stroke];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIButton *)stripButton:(CGFloat)right action:(SEL)action {
    CGFloat w = self.view.bounds.size.width;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(w - right - 44, 0, 44, kPinnedHeight - 1);
    b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.rgSearchStrip addSubview:b];
    return b;
}

- (void)buildSearchStrip:(UIView *)view {
    CGFloat w = view.bounds.size.width;
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, kPinnedHeight)];
    strip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    strip.backgroundColor = RGColor(0xfafafa, 0x1b2128);
    strip.hidden = YES;
    UIView *mark = [[UIView alloc] initWithFrame:CGRectMake(10, 6, 2, kPinnedHeight - 12)];
    mark.backgroundColor = [RGFormat hex:0x3a84cf];
    [strip addSubview:mark];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, 4, w - 20 - 136, 16)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.font = [UIFont boldSystemFontOfSize:13];
    title.textColor = [RGFormat hex:0x3a84cf];
    title.backgroundColor = [UIColor clearColor];
    [strip addSubview:title];
    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, w - 20 - 136, 16)];
    count.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    count.font = [UIFont systemFontOfSize:13];
    count.textColor = RGColor(0x333333, 0xe8eaed);
    count.backgroundColor = [UIColor clearColor];
    [strip addSubview:count];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, kPinnedHeight - 1, w, 1)];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.backgroundColor = RGColor(0xc7c7c7, 0x0b0f14);
    [strip addSubview:line];
    [view addSubview:strip];
    self.rgSearchStrip = strip;
    self.rgSearchTitle = title;
    self.rgSearchCount = count;

    UIColor *blue = RGColor(0x3a84cf, 0x6fb0f0), *off = RGColor(0xc3cbd3, 0x3a4450);
    self.rgSearchOlder = [self stripButton:88 action:@selector(searchOlder)];
    self.rgSearchNewer = [self stripButton:44 action:@selector(searchNewer)];
    [self.rgSearchOlder setImage:[self chevron:YES color:blue] forState:UIControlStateNormal];
    [self.rgSearchOlder setImage:[self chevron:YES color:off] forState:UIControlStateDisabled];
    [self.rgSearchNewer setImage:[self chevron:NO color:blue] forState:UIControlStateNormal];
    [self.rgSearchNewer setImage:[self chevron:NO color:off] forState:UIControlStateDisabled];
    self.rgSearchOlder.showsTouchWhenHighlighted = self.rgSearchNewer.showsTouchWhenHighlighted = YES;
    UIButton *close = [self stripButton:0 action:@selector(searchClose)];
    close.titleLabel.font = [UIFont systemFontOfSize:26];
    [close setTitle:@"\u00d7" forState:UIControlStateNormal];
    [close setTitleColor:RGColor(0x7d8c9b, 0x8b96a2) forState:UIControlStateNormal];
    [close setTitleColor:blue forState:UIControlStateHighlighted];
    [self showSearch];
}

- (void)openAt:(long long)messageId search:(NSString *)query found:(NSDictionary *)found {
    self.rgSearchQ = query;
    self.rgSearchIds = [NSMutableArray array];
    for (id n in [found[@"ids"] isKindOfClass:[NSArray class]] ? found[@"ids"] : @[])
        if ([n isKindOfClass:[NSNumber class]]) [self.rgSearchIds addObject:n];
    self.rgSearchTotal = MAX([found[@"total"] integerValue], (NSInteger)self.rgSearchIds.count);
    self.rgSearchNext = [found[@"next"] longLongValue];
    self.rgSearchAt = messageId;
    self.rgSearchLoading = NO;
    [self showSearch];
    [self openAt:messageId];
}

- (NSInteger)searchIndex {
    return [self.rgSearchIds indexOfObject:@(self.rgSearchAt)];
}

- (void)showSearch {
    if (!self.rgSearchStrip) return;
    BOOL on = self.rgSearchQ.length > 0;
    if (on == self.rgSearchStrip.hidden) {
        self.rgSearchStrip.hidden = !on;
        [self layoutForKeyboard];
        [RGNowPlaying hostMoved];
    }
    if (!on) return;
    [self.rgSearchStrip.superview bringSubviewToFront:self.rgSearchStrip];
    NSInteger i = [self searchIndex];
    self.rgSearchTitle.text = self.rgSearchQ;
    self.rgSearchCount.text = i == NSNotFound
        ? RGPlural(self.rgSearchTotal, @"%ld match", @"%ld matches")
        : [NSString stringWithFormat:RGL(@"%ld of %ld"), (long)i + 1, (long)self.rgSearchTotal];
    self.rgSearchOlder.enabled = i != NSNotFound && (i + 1 < (NSInteger)self.rgSearchIds.count || self.rgSearchNext);
    self.rgSearchNewer.enabled = i != NSNotFound && i > 0;
}

- (void)searchGo:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)self.rgSearchIds.count) return;
    self.rgSearchAt = [self.rgSearchIds[i] longLongValue];
    [self showSearch];
    [self jumpTo:self.rgSearchAt];
}

- (void)searchOlder {
    NSInteger i = [self searchIndex];
    if (i == NSNotFound) return;
    if (i + 1 < (NSInteger)self.rgSearchIds.count) { [self searchGo:i + 1]; return; }
    if (!self.rgSearchNext || self.rgSearchLoading) return;
    // The next 50 matches first.
    self.rgSearchLoading = YES;
    NSString *q = [self.rgSearchQ stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSString *query = self.rgSearchQ;
    __weak RGChatViewController *me = self;
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/search?q=%@&after=%lld", q, self.rgSearchNext]] done:^(NSInteger status, id json, NSString *error) {
        if (!me || ![me.rgSearchQ isEqualToString:query]) return;
        me.rgSearchLoading = NO;
        if (![json isKindOfClass:[NSDictionary class]]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't load more matches.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        for (NSDictionary *r in [json[@"results"] isKindOfClass:[NSArray class]] ? json[@"results"] : @[])
            if ([r isKindOfClass:[NSDictionary class]] && r[@"id"] && ![me.rgSearchIds containsObject:r[@"id"]]) [me.rgSearchIds addObject:r[@"id"]];
        me.rgSearchNext = [json[@"next"] longLongValue];
        me.rgSearchTotal = MAX([json[@"total"] integerValue], (NSInteger)me.rgSearchIds.count);
        NSInteger at = [me searchIndex];
        if (at != NSNotFound && at + 1 < (NSInteger)me.rgSearchIds.count) [me searchGo:at + 1];
        else [me showSearch];
    }];
}

- (void)searchNewer {
    NSInteger i = [self searchIndex];
    if (i != NSNotFound && i > 0) [self searchGo:i - 1];
}

- (void)searchClose {
    self.rgSearchQ = nil;
    self.rgSearchIds = nil;
    [self showSearch];
}

- (void)openAt:(long long)messageId quote:(NSString *)quote position:(NSInteger)position {
    if (quote.length) self.rgJumpQuote = @{ @"id": @(messageId), @"text": quote, @"pos": @(position) };
    [self openAt:messageId];
}

// A reply's quote of another chat's message (1.13.0): that chat, there.
- (void)messageCell:(RGMessageCell *)cell openReply:(NSDictionary *)reply {
    long long chatId = [reply[@"chat"] longLongValue], mid = [reply[@"msg"] longLongValue];
    if (!chatId || !mid) {
        // (Like Telegram: where it's from, since it can't be opened.)
        [self notice:[reply[@"away"] isEqual:@"private"] ? RGL(@"This reply is from a private chat.") : RGL(@"The original message isn't available here.")];
        return;
    }
    NSString *quote = [reply[@"quoteText"] isKindOfClass:[NSString class]] ? reply[@"quoteText"] : nil;
    NSInteger pos = [reply[@"quotePos"] integerValue];
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat-row/%lld", chatId] done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] isKindOfClass:[NSNumber class]]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't open that chat.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:json];
        [vc openAt:mid quote:quote position:pos];
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

- (void)openAt:(long long)messageId {
    // (Already open, from its info's shared media: there now.)
    if (self.rgLoaded) { [self jumpTo:messageId animated:NO]; return; }
    self.rgOpenAt = messageId;
}

// Web links open in Safari, except t.me ones (like the website's /resolve):
// those, @mentions and mentions by id open the chat here.
// 1.10.5: →A: the speech as text, or hidden again.
// 1.11.0: a reaction pill held: who reacted.
- (void)messageCellReactors:(RGMessageCell *)cell {
    long long mid = [cell.rgMessage[@"reactId"] longLongValue] ?: [cell.rgMessage[@"id"] longLongValue];
    if (!mid || self.rgSelecting) return;
    RGViewersViewController *vc = [[RGViewersViewController alloc] initReactorsInChat:self.rgChatId message:mid];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)messageCell:(RGMessageCell *)cell transcribe:(NSDictionary *)message {
    if (![message[@"id"] longLongValue]) return;
    [self transcribe:message show:![self.rgTranscripts containsObject:@([message[@"id"] longLongValue])]];
}

// 1.10.5: a button under a bot's message. The server presses it (looked
// up on the message there): a callback's answer shows as a note or an
// alert, a link opens like one in a message, Copy copies.
- (void)messageCell:(RGMessageCell *)cell button:(NSDictionary *)button {
    long long mid = [cell.rgMessage[@"id"] longLongValue];
    if (!mid) return;
    NSDictionary *fields = @{ @"msg": @(mid), @"row": button[@"row"] ?: @0, @"col": button[@"col"] ?: @0 };
    [[RGAPI shared] post:[self path:@"/button"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        [self recheck:mid];
        if (error || ![json isKindOfClass:[NSDictionary class]]) { [self tell:error ?: RGL(@"The bot didn't answer.")]; return; }
        NSString *url = [json[@"url"] isKindOfClass:[NSString class]] ? json[@"url"] : @"";
        NSString *text = [json[@"text"] isKindOfClass:[NSString class]] ? json[@"text"] : @"";
        if ([button[@"kind"] isEqual:@"copy"] && text.length) {
            [UIPasteboard generalPasteboard].string = text;
            [self tell:RGL(@"Copied.")];
            return;
        }
        if (text.length && [json[@"alert"] boolValue])
            [[[UIAlertView alloc] initWithTitle:nil message:text delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        else if (text.length) [self tell:text];
        if (url.length) [self messageCell:cell openLink:@"url" value:url];
    }];
}

- (void)messageCell:(RGMessageCell *)cell openLink:(NSString *)kind value:(NSString *)value {
    if ([kind isEqualToString:@"url"]) {
        NSString *u = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRegularExpression *tme = [NSRegularExpression regularExpressionWithPattern:
            @"^(?:https?://)?(?:www\\.)?(?:t\\.me|telegram\\.me)/([A-Za-z0-9_]{3,32})(?:/(\\d+))?/?$"
            options:NSRegularExpressionCaseInsensitive error:NULL];
        NSTextCheckingResult *m = [tme firstMatchInString:u options:0 range:NSMakeRange(0, u.length)];
        if (m) {
            NSString *name = [u substringWithRange:[m rangeAtIndex:1]];
            NSString *post = [m rangeAtIndex:2].location != NSNotFound ? [u substringWithRange:[m rangeAtIndex:2]] : nil;
            [self openChatAt:[NSString stringWithFormat:@"/api/v1/resolve/%@%@", name, post ? [@"?post=" stringByAppendingString:post] : @""]];
            return;
        }
        if ([u rangeOfString:@"://"].location == NSNotFound) u = [@"http://" stringByAppendingString:u];
        NSURL *url = [NSURL URLWithString:u];
        if (url && ([url.scheme.lowercaseString isEqualToString:@"http"] || [url.scheme.lowercaseString isEqualToString:@"https"]))
            [[UIApplication sharedApplication] openURL:url];
    } else if ([kind isEqualToString:@"email"]) {
        NSURL *url = [NSURL URLWithString:[@"mailto:" stringByAppendingString:[value stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]]];
        if (url) [[UIApplication sharedApplication] openURL:url];
    } else if ([kind isEqualToString:@"phone"]) {
        NSString *digits = [[value componentsSeparatedByCharactersInSet:[[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"] invertedSet]] componentsJoinedByString:@""];
        NSURL *url = [NSURL URLWithString:[@"tel:" stringByAppendingString:digits]];
        if (url) [[UIApplication sharedApplication] openURL:url];
    } else if ([kind isEqualToString:@"mention"]) {
        [self openChatAt:[@"/api/v1/resolve/" stringByAppendingString:[value stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]]];
    } else if ([kind isEqualToString:@"user"]) {
        [self openChatAt:[@"/api/v1/user/" stringByAppendingString:value]];
    }
}

// "N comments" (0.7.5): the discussion group's thread for the post.
- (void)messageCell:(RGMessageCell *)cell openComments:(long long)postId {
    // (1.17.0) A reply in the Replies chat: its comments, at it.
    for (NSDictionary *m in self.rgMessages) {
        if (![m isKindOfClass:[NSDictionary class]] || [m[@"id"] longLongValue] != postId || ![m[@"viewReply"] boolValue]) continue;
        [self viewReply:postId];
        return;
    }
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/comments/%lld", self.rgChatId, postId] done:^(NSInteger status, id json, NSString *error) {
        NSDictionary *chat = [json isKindOfClass:[NSDictionary class]] ? json[@"chat"] : nil;
        if (![chat isKindOfClass:[NSDictionary class]] || ![json[@"thread"] isKindOfClass:[NSString class]]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Comments aren't available for this post.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat thread:json[@"thread"]];
        self.rgCommentsPost = postId;
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

// (1.17.0) View in Chat: the comments (or the group) the reply was made
// in, opened at it.
- (void)viewReply:(long long)messageId {
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/view/%lld", self.rgChatId, messageId] done:^(NSInteger status, id json, NSString *error) {
        NSDictionary *chat = [json isKindOfClass:[NSDictionary class]] ? json[@"chat"] : nil;
        long long at = [json isKindOfClass:[NSDictionary class]] ? [json[@"at"] longLongValue] : 0;
        if (![chat isKindOfClass:[NSDictionary class]]) {
            [self tell:error ?: RGL(@"Couldn't open it.")];
            return;
        }
        NSString *thread = [json[@"thread"] isKindOfClass:[NSString class]] && [json[@"thread"] length] ? json[@"thread"] : nil;
        RGChatViewController *vc = thread ? [[RGChatViewController alloc] initWithChat:chat thread:thread] : [[RGChatViewController alloc] initWithChat:chat];
        if (at) [vc openAt:at];
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

// Asks the server which chat (a list row, maybe with msg), then opens it.
- (void)openChatAt:(NSString *)path {
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] isKindOfClass:[NSNumber class]]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't open it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        long long msg = [json[@"msg"] longLongValue];
        if ([json[@"id"] longLongValue] == self.rgChatId) {
            if (msg) [self jumpTo:msg];
            return;
        }
        if ([json[@"forum"] boolValue] && !msg) {
            [self.navigationController pushViewController:[RGChatViewController screenFor:json] animated:YES];
            return;
        }
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:json];
        if (msg) [vc openAt:msg];
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

- (void)barButtonTapped {
    self.rgBarButton.enabled = NO;
    if (self.rgJoin) {
        [[RGAPI shared] post:[self path:@"/join"] fields:@{} done:^(NSInteger status, id json, NSString *error) {
            self.rgBarButton.enabled = YES;
            if (error || ![json isKindOfClass:[NSDictionary class]]) {
                [[[UIAlertView alloc] initWithTitle:RGL(@"Couldn't join") message:error ?: RGL(@"Try again.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
                return;
            }
            [self apply:json];
        }];
        return;
    }
    BOOL mute = !self.rgMuted;
    [[RGAPI shared] post:[self path:@"/mute"] fields:@{ @"mute": mute ? @"1" : @"0" } done:^(NSInteger status, id json, NSString *error) {
        self.rgBarButton.enabled = YES;
        if (status >= 300 || status == 0) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Try again.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        self.rgMuted = mute;
        [self.rgBarButton setTitle:mute ? RGL(@"Unmute") : RGL(@"Mute") forState:UIControlStateNormal];
    }];
}

#pragma mark - loading (0.5.7)

// A chat with nothing kept yet: its background with the loader in the
// middle (Telegram's way; 0.5.5's placeholder bubbles are gone).
- (UIView *)loadingView:(CGRect)frame {
    UIView *v = [[UIView alloc] initWithFrame:frame];
    // Its own height, not the table's (0.6.2): the table shrinks when the
    // send bar settles, which carried the loader up before it went.
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    v.userInteractionEnabled = NO;
    v.backgroundColor = [UIColor clearColor];
    RGLoader *loader = [[RGLoader alloc] initWithSide:40];
    loader.rgState = RGLoaderBusy;
    loader.center = CGPointMake(roundf(frame.size.width / 2), roundf(frame.size.height / 2));
    loader.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [v addSubview:loader];
    return v;
}

// Above the first loaded message while there are older ones: the loader,
// which shows when the list is scrolled into the top (they're coming).
- (void)showOlderLoader {
    UITableView *t = self.rgTable;
    if (!self.rgHasOlder) {
        if (t.tableHeaderView) {
            CGFloat h = t.tableHeaderView.frame.size.height, y = t.contentOffset.y;
            t.tableHeaderView = nil;
            t.contentOffset = CGPointMake(0, MAX(-t.contentInset.top, y - h));   // (what's on screen stays put)
        }
        return;
    }
    if (t.tableHeaderView) return;
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, t.bounds.size.width, 56)];
    head.backgroundColor = [UIColor clearColor];
    RGLoader *loader = [[RGLoader alloc] initWithSide:36];
    loader.rgState = RGLoaderBusy;
    loader.center = CGPointMake(roundf(head.bounds.size.width / 2), 28);
    loader.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [head addSubview:loader];
    CGFloat y = t.contentOffset.y;
    t.tableHeaderView = head;
    if (self.rgRows.count) t.contentOffset = CGPointMake(0, y + 56);
}

@end
