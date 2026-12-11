#import <UIKit/UIKit.h>

// Stickers and GIFs (1.1.17, the website's 1.1.0-1.1.2), from
// /api/v1/stickers/...: only what these lists offered can be sent,
// favorited or saved (the server remembers it).
//
// Fields for sending (POST /api/v1/chat/:id/sticker): { sticker: file id }
// for a sticker, { gif: file id } for a saved GIF, { inline: "<query>:
// <result>" } for a GIF search result.
typedef void (^RGStickerSend)(NSDictionary *fields);

// The panel in the keyboard's place: a search box on top (stickers by
// emoji or word; GIFs on the GIF tab), the grid, the tabs at the bottom
// (Recent: Favorites with Edit, then Recently used; GIF: My GIFs; then each
// installed pack). A tap sends; holding a sticker shows it big until the
// finger lifts; holding a GIF offers Add to / Remove from My GIFs. The last
// tab is remembered on the phone.
@interface RGStickerPanel : UIView <UITextFieldDelegate, UIScrollViewDelegate, UIActionSheetDelegate>
// One panel for all chats (1.1.17): it keeps what it showed, so it opens
// at once (a new one after a theme change).
+ (RGStickerPanel *)shared;
// Clear cache (1.1.18): the kept lists go, and the panel starts afresh.
+ (void)forget;
+ (void)accountChanged;   // (1.10.0)
@property (nonatomic, assign) long long chatId;     // where GIF search runs
@property (nonatomic, copy) RGStickerSend onSend;
// The search box got / lost the keyboard: the chat lays the panel out again
// (a short one over the keyboard while typing).
@property (nonatomic, copy) void (^onSearching)(BOOL searching);
@property (nonatomic, readonly) BOOL searching;
- (void)opened;          // (re)loads the tabs and the shown tab
- (void)endSearch;
- (void)closed;          // stops the GIFs playing
// The panel's height: full, or over the keyboard while searching.
+ (CGFloat)height;
+ (CGFloat)searchHeight;
// The website's smiley for the button that opens it.
+ (UIImage *)smileyImage:(UIColor *)color;
@end

// A sticker pack (a tap on a sticker in a chat): its title, its stickers
// (a tap: Send Sticker / Add to or Remove from Favorites; holding shows it
// big), and Add / Remove N Stickers. send nil: no sending from here.
@interface RGStickerPack : UIView <UIActionSheetDelegate>
+ (void)showSet:(NSString *)set in:(UIView *)view send:(RGStickerSend)send;
@end
