# Retrogram

A public Telegram web client for old iPhones. Telegram's own apps and
libraries need 64-bit devices, and every iPhone up to the iPhone 5 is 32-bit,
so the phone gets a thin web client instead and the server does the Telegram
work. Anyone can sign in with their own Telegram account; each visitor gets
their own session.

## Architecture (thin client)

- **Server:** Node + Express + [tdl](https://github.com/eilvelia/tdl) with
  `prebuilt-tdlib`. It holds one TDLib client per visitor session and
  renders HTML.
- **Browser:** gets server-rendered HTML. Telegram logic and data handling
  never run in the browser.
- **Updates:** the page polls the server with `XMLHttpRequest` (no WebSockets).
  Poll endpoints answer `204` when nothing changed, otherwise an **HTML
  fragment** to swap in with `innerHTML` (not JSON). `public/app.js` keeps
  the element with `id="live"` updated (`data-poll`, `data-version`;
  `data-stick="1"` keeps a chat scrolled to the bottom). Rows with
  `data-key` and `data-sig` (a fingerprint) are patched one by one
  (`patchList`): unchanged rows keep their elements, so only what changed is
  redrawn. Chat list rows (key: chat id) and chat items (`keyed()` in
  `views/chat.js`: m<id>, d<day>, s<id>) both have them. Before 0.5.3 every
  chat refresh rebuilt every message and reloaded its photos. Lists without
  keys are replaced. Poll results and older batches are
  applied only when no finger is on the screen (`whenNotTouching`).
  Changing the page mid-swipe interrupts scrolling on iOS 6.
  - A chat header with no second line (Saved Messages) gets `no-sub` on
    its `h1` (title centered); polls update it with `X-Chat-Status`.
  - Versions come from `nextVersion()` in `src/telegram.js`: a per-process
    prefix plus a counter shared by all clients, so they never repeat.
  - The chat list has one version; each chat has its own messages version,
    bumped by new, edited, deleted and sent messages.
- **Chat page** (`/chat/:id`): the newest 75 messages (`CHAT_PAGE`), oldest first. The
  page is live, calls `openChat` (the previous chat gets `closeChat`) and
  marks the newest messages as read.
  - **With JavaScript:** "Older messages", or scrolling up until only 25
    loaded messages are left above the screen (the 25th message from the top
    comes into view, `LOAD_WHEN_LEFT`), fetches
    `/chat/:id/messages?before=<oldest>`: 50 messages (`OLDER_BATCH`), one
    batch at a time, at most one per second. Rules that keep it from running
    away (it did, twice):
    - load only when the user scrolled **up** to the trigger point; the
      script's own scrolling goes through `scrollToQuietly()` and never
      counts (`scrollTo` fires scroll events too)
    - measure positions with `offsetTop`, not `getBoundingClientRect()`
      (iOS 6 can report it in page coordinates, so it always looks visible)
    - don't trigger on a fraction of the page height or chain loads after an
      insert: every insert makes the page longer
    - iOS 6 flickers once per batch (it redraws the screen for the scroll
      correction). Reserving empty room above the list (0.9.1) didn't help,
      so it was dropped: it's an iOS 6 quirk. It inserts only the new batch at the
    top of the same list (no rebuild of the whole list),
    keeping the scroll position, and never while a finger is on the screen
    (that interrupts scrolling on iOS 6). The server renders the join
    correctly (it passes the top message as `next` to `messageItems`).
    Headers: `X-Oldest`, `X-Has-More`, `X-Last-Day` (drops a duplicate date
    line), `X-Attach` (the top message continues the batch's last group, so
    it loses its `first` class and sender name). After that, polls send
    `since=<oldest>` and get the whole list from there (at most `LIVE_MAX`,
    500), so a refresh keeps older messages.
  - **Sending with JavaScript:** an XHR POST to `/chat/:id/send` (with `since`).
    The answer is 200 with the updated live list, or 400 with a plain-text error.
    `sendText` waits up to 3 s for Telegram's confirmation, so the reply
    already shows the message as sent.
  - **The send button** (1.0.0) acts on touchend and stops touchstart's
    default: the box keeps its focus, so sending never closes the
    keyboard, and a hold doesn't make iOS select the bar ("Copy / Copy
    All"). A tap that took the focus unfixed the bar (`.typing` went)
    under the finger, so the tap missed, mostly with a reply strip open.
    A finger that slides off doesn't send; a hold schedules.
    The box is emptied in `onsubmit` itself (what's typed while sending
    isn't wiped; the text comes back only if sending fails). The next
    message starts lowercase: iOS re-checks Shift only when the box gets
    the focus. Blurring and focusing it again fixed that, but the page
    twitched, and from the Go key the keyboard closed (scripts may focus
    only during a touch), so it was dropped at the user's choice (1.0.0).
  - **Message box:** a single-line `<input type="text">` in the form, so the
    keyboard's return key shows "Go" and submits. iOS 3–6 can't label it
    "Send" (that's `enterkeyhint`, iOS 13+), so no textarea.
  - **Scrolling:** older messages start loading when only 25 loaded
    messages are left above the screen, so they're usually there before the
    user arrives. On iOS 6 the address bar only shows at scroll position 0
    and can't be made to appear anywhere else (that came with iOS 7).
    (Autocorrect joining words, "woed" + Space -> "woedword", was the
    "WebPort" jailbreak tweak by lululab, not Retrogram: it happened on
    Google too, and disabling the tweak for Safari fixed it. Scrolling while
    typing is fine.)
  - **Keyboard open on iOS 6:** `app.js` adds `typing` to `<html>` while the
    message box has focus. iOS 6 places fixed elements unpredictably with the
    keyboard up (after a swipe the send bar went to the page bottom, after a
    tap on a sheet button somewhere else), so under `.typing` nothing is
    fixed:
    - the header scrolls with the page, and the jump button hides;
    - the send bar becomes a normal block at the end of the page, replacing
      its spacer. Being at the bottom of the page therefore always means the
      bar sits just above the keyboard, and new messages keep the page at
      the bottom while typing.
    - a short chat would leave the bar where the messages end, near the top
      of the screen (iOS can't scroll a page shorter than the screen), so
      `fitTyping()` puts a filler (`#typing-fill`) above the messages to
      make the page a screen tall (`screenHeight`, measured while not
      typing; measured to the `#bottom` anchor, since `scrollHeight` is
      never less than the window).
    - when the bar changes height while typing (reply strip, @ suggestions),
      `barResized()` scrolls back to the bottom.
  - **Without JavaScript:** `?before=<id>` pages (not live) and a normal form
    POST with a 303 redirect to `#bottom`.
  - **Layout:** the send bar is `position: fixed` at the bottom, with a round ↓
    jump button (`#jump`) shown when not at the bottom.
  - **Limits:** message length (4096) and send rate (20/min per session) are
    checked on the server.
- **Time zone** (1.0.2): dates and times are rendered on the server in
  the phone's time zone, daylight saving included. Safari 6 has no `Intl`
  zone names, but `getTimezoneOffset()` is right for any moment, so an
  inline script in `layout()` (`TZ_SCRIPT`, html.js) finds the phone's
  offset at the start of 2013 (no Telegram message is older) and every
  change up to a year ahead (week by week, then to the second), and
  writes the `rg_tz` cookie: `<unix>.<minutes east>` entries joined by
  `_` (a plain number = a fixed offset). Once a day (`localStorage`
  `rgTzDay`), about 1,500 lookups. `time.middleware` (views/time.js)
  parses it (`parseZone`, validated) and keeps it for the request with
  `AsyncLocalStorage`; `offsetAt` picks the offset for each time, so
  `shortLabel` / `timeOfDay` / `dayLabel` / `dayKey` / `lastSeenLabel`
  are right without being passed anything. No cookie: the server's zone.
  Format dates only through time.js, never with `getHours()` etc.
- **Online dot** (0.9.3): a blue dot on the bottom-right of a private
  chat's picture in the list while the person is online (`tg.isOnline`;
  `updateUserStatus` bumps the list only when being online changes).
- **Sender links** (0.9.3): in groups and comments a sender's name and
  picture, and the name in a service message ("Bob joined the group"),
  link to `/user/<id>/info` (the service one styled like the rest of the
  line) (or `/chat/<id>/info` for a chat posting as itself; `senderInfo` in views/chat.js). They're links, so the bubble's
  tap handler leaves them alone. They carry `?back=<this page>` (with its
  topic / thread query; `opts.back` of `messageItems`), so the info page's
  Back returns there, not to the person's own chat; its subpages keep it.
  `infoBack` only accepts this server's `/chat/<id>[/info][?...]` paths.
  Group members link back to the group's info the same way.
- Service messages in the chat list name who did it (`previewText(msg,
  who)`; "You" for us).
- **Chat list rows:** a letter avatar (`views/avatar.js`: initials on one of
  Telegram's 7 accent colors, from `accent_color_id` 0–6, else derived from
  the id), "Saved Messages" for the chat with yourself (`my_id` option), "You:"
  or the sender's first name in previews, read ticks from
  `last_read_outbox_message_id`, and a pin for chats pinned in the list shown.
  Previews are clamped to 2 lines with `word-wrap: break-word`, so a long
  link breaks and ends with "..." instead of running under the badges
  (1.0.1). The unread badge
  is gray when muted: the chat's own `mute_for`, or its scope default from
  `updateScopeNotificationSettings` (`tg.isMuted`).
- **Message grouping** (`views/chat.js`) follows Telegram Desktop
  (`kAttachMessageToPreviousSecondsDelta`): a message attaches to the
  previous one when both are normal messages from the same sender, on the
  same day, less than 900 s apart. Groups get a bigger gap; the sender name
  goes on the first bubble, and the tail and (in groups) the avatar on the last.
- **Read-only chats:** `tg.postBlock(chat)` gives the reason you can't post
  (`{ text, join }`) or null: deleted users, channels you don't run, groups
  that don't let members write, restricted/left/banned. Unknown membership
  means null, so the box shows rather than wrongly hiding. The chat page
  then shows the reason (and a Join button: `POST /chat/:id/join`) instead
  of the message box, and `/send` refuses. In channels you only read
  (`mute: true`) the bar is a Mute/Unmute button instead (`POST
  /chat/:id/mute`, XHR without a reload). `tg.setMuted` copies the chat's
  other notification settings, because `setChatNotificationSettings`
  replaces all of them. `tg.canPostTo` is the strict
  version, for the forward picker.
- **Formatted text** (`views/entities.js`, `formatText`): Telegram entities
  become bold/italic/underline/strike/code/pre/spoiler/quote and links.
  Offsets are UTF-16, like JS strings. Everything is escaped, and only
  http(s), mailto and tel links are made.
  - `@mentions` link to `/resolve/<username>`, mentions by id to `/user/<id>`.
  - `t.me/<name>[/<post>]` links stay inside Retrogram (`/resolve`, with
    `?post=` opening the chat at that post: TDLib message id = post × 2^20).
  - Other links open with `target="_blank"`.
  - A tap on a spoiler reveals it (`app.js`).
- **Message time:** `.meta` is absolutely positioned in the bubble's
  bottom-right corner, and the text ends with an invisible `.meta-space` as
  wide as the time (`metaWidth()` estimates it: time, "edited", ticks). It
  used to float, which put it against the bubble's edge whenever it wrapped.
- **Icons** are small inline SVGs (`views/icons.js`, our own shapes, colored
  with `currentColor`); ticks and the sending clock are drawn with CSS.
  Tick colors are set per place (`border-color` on `.ticks:before` /
  `.ticks.read:after`): Safari 6 drew `currentColor` ticks white in the
  light theme (1.0.0).
  Bubble tails are SVG data URIs in the bubble color (`.last .bubble:after`).
  Don't shape them with a piece in the page background color: it covers
  whatever is next to the bubble (it covered group avatars in 0.2.1).
- **Files** (`/file/:id?u=<unique id>` in `server.js`): photos and avatars
  are downloaded through the session's own TDLib client (`tg.downloadFile`,
  synchronous, 30 s timeout) and served from its folder.
  - File ids only exist inside one TDLib client, and the path is checked to
    be inside the session folder, so no session can reach another's files.
    Only images (jpg/png/gif) are served.
  - The phone may cache a file for a year only when `u` matches the file's
    `remote.unique_id`; otherwise it's `no-store`.
  - TDLib keeps downloads on disk, trimmed by `optimizeStorage` on login and
    every 6 h (`FILES_MAX_MB`, 500 by default, 7-day TTL).
  - Build links with `fileUrl()` from `views/avatar.js`.
- **Avatars:** the profile photo (`chat.photo.small`, a user's
  `profile_photo.small` via `tg.senderPhoto`) is an `<img>` over the
  initials, removed on error, so the letters stay as the fallback.
- **Photos in chats** (`photoBlock` in `views/chat.js`): shown at their aspect
  ratio within 230×300 with the size reserved up front, plus Telegram's
  minithumbnail as an inline preview. **Tap to load** (the user's choice for
  now; it will become a setting), with a Telegram-style download button (a
  dark circle with an arrow, a spinner while loading) on every photo and
  every album tile, each loading on its own: `app.js` loads `data-src` (≥460 px wide, for
  Retina), and a second tap opens `data-full` (the largest size) in a
  full-screen viewer. Loaded photos are remembered (`loadedPhotos`) and
  restored after list refreshes and older batches. Photos Telegram already
  downloaded (`local.is_downloading_completed`) carry `data-cached` and
  show right away, also with auto-download off. Without JS, the photo
  links to the largest file. Stickers stay a label: WebP doesn't display on iOS 6.
  The viewer zooms with its own touch handling (`zoomable` in `app.js`),
  because the page has `user-scalable=no`: pinch around the fingers' midpoint
  (1–4×), one-finger pan within the edges, double tap to 2.5×/back, single
  tap closes (after 300 ms, in case of a double tap). It uses a
  `translate3d` + `scale` transform on the image so iOS 6 draws it on the GPU.
  The bubble is exactly as wide as the photo (`width`, not `max-width`:
  its 3 px padding comes on top, so the gap is even). Photo, album and
  video corners are round only where they meet the bubble's edge: small
  (5 px) under a sender name / "Forwarded from" / reply (`media-below`) and
  above a caption / comments bar (`media-above`), like Telegram.
  Holding a video or video message in a chat (0.9.3) opens Save video
  (opens the file: iOS 6 can't save videos), Reply, Delete
  (`mediaSheet` in app.js, shared with the photo viewer's menu); a video
  tile on the info page's grid adds Go to message (`mediaMenu` in info.js).
  The tap that ends a hold doesn't play it.
  A photo shown in the viewer (also one swiped to) shows in its chat tile
  too (`onShow` of `Retro.viewer`, 1.0.0), so no download button stays on
  a photo already seen.
  The viewer shows who sent the photo and when under "N of total" (0.9.4:
  `info` in /chat/:id/media items).
  Holding a photo in the viewer (0.8.1, `photoHold` in app.js) opens a
  sheet: Save image (opens the photo, for Safari's Save Image), Go to
  message (closes the viewer and scrolls there, or opens the chat at it),
  and Reply / Delete when `/chat/:id/msg/:mid` allows them (Delete has the
  same second step as the bubble's sheet).
  The viewer also shows "N of total" and swipes between the chat's photos
  (not zoomed in): photos carry `data-msg`, and `/chat/:id/media?at=<msg>`
  returns up to 10 photos on each side (Telegram's photo filter, oldest
  first) with positions. TDLib's `getChatMessagePosition` counts from the
  **newest**, so N = total − position + 1. More are fetched near the ends,
  and neighbours are preloaded.
  Loaded photos are set as a cropped background image, not an `<img>`
  (iOS 6 has no `object-fit`, so an `<img>` would stretch in grid tiles).
- **Albums** (messages sharing a `media_album_id`, photos/videos) render as one
  unit (`toUnits` in `views/chat.js`): one bubble with a grid (`albumBlock`,
  rows of 1–3 tiles sized from the aspect ratios, all 230 px wide), header
  from the first item, time/ticks from the last, the caption from whichever
  item has one. Grouping treats the album as one message. `getHistory`
  completes an album at the oldest end of a page (`completeAlbum`), so
  pages and older batches never split one. Each tile loads on its own.
  Video tiles show the video's JPEG preview and play like videos (0.8.0).
- **Media** (0.8.0, `views/media.js`, `src/media.js`): videos, GIFs, video
  messages, voice messages, music and files. Items carry `data-media`
  (`/media/<chat>/<msg>`: the server takes the file and its kind from the
  message, never from the page), `data-kind` and `data-ready` (already
  downloaded on the server).
  - `/media/<chat>/<msg>/state` starts the TDLib download in the background
    (`tg.startDownload`, progress from `getFile`) and then the conversion,
    answering downloading (progress) / converting / ready / error. The file
    itself is served with Range support (Safari needs it for video/audio);
    `?wait=1` waits up to 60 s for it, `?page=1` is the no-JS fallback
    ("Preparing...", reloading itself).
  - ffmpeg (`FFMPEG`/`FFPROBE`): Opus voice -> AAC .m4a, music that isn't
    MP3/AAC -> .m4a, GIFs (silent MP4s) -> real looping GIFs (320 px, see below),
    videos that ffprobe says aren't plain H.264 -> H.264 Baseline MP4.
    Cached in `<session>/converted/` (3 days), at most 2 ffmpeg jobs at a
    time, never the same one twice. Missing ffmpeg gives a clear error and
    is checked again after a minute.
  - Buttons show a download arrow until the file is on the server
    (`data-ready`), then play / "GIF" / the file's extension, and the
    percentage while it downloads (`.preparing`).
  - A voice message that plays to its end goes on to the next one on the
    page (`nextVoice`; the same audio element, so iOS needs no new tap),
    which is fetched meanwhile.
  - GIFs: real GIFs are sent as they are; others get at most 150 frames
    (`GIF_FRAMES`: 15 a second, fewer for long ones, at least 6, cut at
    25 s), because iOS 6 keeps every frame in memory and fails on long
    ones. Failed conversions log ffmpeg's last error lines.
  - iOS only starts playback from a tap: voice and music use `?wait=1` on
    the first tap (the request waits on the server); a video that isn't on
    the server yet downloads with its progress on the button, then plays
    with a second tap (like Telegram). GIFs (images) play when ready.
  - Files: only safe types are served inline (`INLINE_TYPES`: PDF, Office,
    iWork, text as text/plain, images, audio, video); anything else is an
    `application/octet-stream` attachment with `nosniff`, so a file from
    Telegram can never run as a page on our site.
  - `refreshMedia` (in `afterView`) loads video/GIF previews and puts the
    playing / downloading state back after list refreshes replace rows.
  - `MEDIA_MAX_MB` (200) caps what may be downloaded; `FILES_MAX_MB` is 500.
- **Emoji pictures** (0.9.2, `src/emoji.js`): iOS 6 has the emoji of
  Unicode 6.0 (Emoji 0.6 in `unicode-emoji-json`) plus 12 faces of 6.1;
  anything newer, skin tones and ZWJ sequences become
  `<img class="emoji" src="/emoji/<codepoints>.png?v=tg">`. The picture is
  Telegram's own when it has one (`tg.emojiPicture`: the reaction's
  static icon, else the still frame of the animated emoji, fetched through
  the visitor's session), else Twemoji's (`@twemoji/svg`, CC-BY 4.0,
  credited in the README); made into 44 px PNGs by sharp once and cached
  for everyone in `data/emoji/` (`tg-*.png`, `tg-*.none` = Telegram had
  none, asked again after a week, `tw-*.png`). Only names Twemoji knows are
  served (no files for made-up names). Telegram's picture can take long the
  first time: after 5 s `/emoji/` answers Twemoji's (`twemojiPng`) with
  `no-store` and Telegram's is made meanwhile (1.4.3); the app's RGImages
  gives `/emoji/` its own download slot (`kMaxEmoji`). A picture that fails to load turns
  back into the emoji (`onerror`). `emojify()` runs in
  `send()` over every page and fragment: text between tags only, never
  inside `<title>`, `<textarea>`, `<script>`, `<style>` or attributes
  (escaping never touches emoji, so it's safe on escaped HTML). A trie
  over the emoji list finds the longest match. Text set by scripts
  (`textContent`) isn't converted.
- **Stickers and GIFs** (1.1.0, `views/stickers.js`):
  - In a chat a sticker is a picture without a bubble (`stickerBlock`,
    `.sticker-bubble`, fit in 150 x 150; sender / forward / reply on small
    bubbles of their own; the time on a dark pill like a photo's).
  - `/sticker/<file id>?u=&m=still|anim&s=128|300` (server.js) downloads
    through the session's TDLib like `/file` and converts
    (`media.stickerImage`, cached in `converted/`): WebP -> PNG (sharp), a
    video sticker (WebM VP9 with transparency, decoded with `libvpx-vp9`)
    -> its first frame as PNG (`still`) or a looping GIF (`anim`: 200 px,
    15 fps, at most 3 s, transparency kept with `reserve_transparent` /
    `-gifflags -offsetting`, no trails). Formats are sniffed from the
    file's first bytes. Animated (Lottie, .tgs) stickers (1.5.0) are
    drawn by `src/lottie.js`: ThorVG from `@lottiefiles/dotlottie-web`
    (WebAssembly, loaded from the package as a data: URL, software
    rendering into a pixel buffer, one animation at a time), the still
    with sharp, the GIF by ffmpeg from raw RGBA frames on stdin
    (`execFrames`, only `rawvideo` whitelisted; sharp's GIF encoder took
    2-5 s). `m=once`: a GIF that plays once (animated emoji).
  - Video stickers carry `data-anim`; `playStickers()` (in `afterView`)
    swaps in the GIF once loaded while the sticker is within half a screen
    of view, at most 6 at a time, and back to the still far away (iOS 6
    keeps every GIF frame in memory).
  - Sending: the smiley (`#sticker-open`, an `<a>` to `/chat/:id/stickers`
    without JS) opens `#sticker-panel` inside the send bar (the keyboard
    closes; focusing the box closes the panel). Tabs from `/stickers/tabs`
    (Recent = favorites then recent, GIFs, installed sets), grids from
    `/stickers/list?tab=&q=&offset=` (fragments; `X-Next` for more GIF
    search results, loaded near the grid's end). The grid scrolls by
    itself (`Retro.contain`). The GIF search box gets the `.typing` layout
    while focused. A tap POSTs `/chat/:id/sticker` (`sticker` / `gif` =
    file id, `inline` = `<query id>:<result id>`, plus reply_to / since /
    unread / thread), answered like `/send`.
  - `tg.sendPicked` only sends what the picker offered this session
    (`offered`: file id -> sticker / animation; `inlineQueries` for GIF
    search results), so a page can't send other session files as
    stickers. GIF search is Telegram's GIF bot (`animation_search_bot_username`,
    `getInlineQueryResults`, sent with `sendInlineQueryResultMessage`
    `hide_via_bot`); it counts as an action. Sent stickers go to recent
    (`addRecentSticker`), sent GIFs to saved (`addSavedAnimation`).
  - The last tab is remembered per device (`localStorage.rgStickerTab`).
  - 1.1.1: the Recent tab is `recentGrid` (Favorites with an Edit link:
    `.editing`, a tap on a `data-fav` item removes it; Recently used). The
    search box is always there: GIF search on the GIF tab, else
    `tab=search` (`tg.searchStickers`: `getStickers` for an emoji,
    `searchStickers` for words). Holding (`holdable` in app.js, 450 ms)
    a sticker shows `#sticker-peek` (its `data-big` / `data-big-anim`,
    as big as the screen, page grayed) until the finger lifts; holding a
    GIF opens Add to / Remove from My GIFs. A click within 500 ms of a
    hold is ignored (`held()`), so a hold never sends.
    Picker and pack items have `-webkit-touch-callout: none` and
    `-webkit-user-select: none`: otherwise iOS's "Save Image / Copy" menu
    takes the long press and cancels the hold. Favorite changes reload the
    Recent tab (now if it's showing, else on the next open:
    `stickersStale`).
    Holding a GIF in a chat (or in the viewer it opens) opens its menu
    (`mediaSheet` without Save): Add to / Remove from My GIFs (`gif.saved`
    in `/chat/:id/msg/:mid`; POST `/stickers/gif` with `chat` + `msg`),
    Reply, Delete. `#sticker-peek` has no selection or callout either.
    My GIFs changes reload the GIF tab (now if it's showing, else on the
    next open: `gifsStale`, 1.1.2).
  - Tapping a sticker in a chat (`.sticker[data-set]`) opens its pack
    (`openPack`: `/stickers/pack?set=`, `packView`): Add / Remove N
    Stickers (`changeStickerSet`), and a tap on a sticker offers Send
    Sticker / Add to (Remove from) Favorites. Beside the sticker the
    message menu opens, with the favorite toggle (`sticker.fav` in
    `/chat/:id/msg/:mid`). POST `/stickers/pack|favorite|gif` (`on=1|0`,
    204) take only offered items; a favorite from a chat names the
    message (`chat`, `msg`), and the server takes its sticker.
- **Reactions** (0.9.2): pills at the bottom of the bubble
  (`reactionsRow`; pills wrap only when they don't fit, and a
  `.meta-space` after the last one makes room for the time, as after text;
  the text then has none). Emoji names are matched in their full form
  (`canonical` in emoji.js): Telegram sends e.g. ❤‍🔥 without VS16, but
  Twemoji's file (and so the URL) has it. A tap toggles ours
  (`POST /chat/:id/react`, add/removeMessageReaction, shown at once);
  "React..." in the message sheet opens a grid (`Retro.sheet(buttons,
  { grid: true })`, buttons with server-made `html`) of
  `getMessageAvailableReactions` (regular emoji, no Premium-only).
  Reaction pills and the grid always use pictures (`emojiImage`), also
  for emoji iOS 6 has, so reactions look like Telegram's.
  Custom-emoji reactions show as ◆, paid ones as ⭐ (not tappable).
  `updateMessageInteractionInfo` bumps the chat so polls bring new counts.
- **Chat info** (0.9.1, `views/profile.js`, `tg.profile`): the chat
  header's title and picture link to `/chat/:id/info` (`titleHref` in
  `layout`; a topic links to its group's). Users: picture, name, status,
  phone (tel: link), @username, bio (`getUserFullInfo`), Send message,
  Notifications switch, Add to / Edit contact (`addContact` with
  `importedContact`), Delete contact (`removeContacts`), Share contact
  (`inputMessageContact` to a chat picked like Forward), Block / Unblock
  (`setMessageSenderBlockList`, `blockListMain`). Groups and channels:
  description, t.me link or invite link, Share link (sends the link),
  members (groups: up to 50, `/user/:id/info` opens a member's info).
  Shared media (`/chat/:id/info/photos|voice|files|links`,
  `searchChatMessages` with a filter): one page that grows: `public/info.js`
  loads the next batch near the end (`#shared-list` `data-next`; an XHR
  gets just the items, `X-Next` where the next starts; without JS, "More"
  links ?from=). Photos and videos share a 4-across grid
  (`searchMessagesFilterPhotoAndVideo`; smallest size >= 160 px with the
  minithumbnail behind it): a photo opens the viewer like in the chat
  (`fetchAround` /chat/:id/media, so "N of total" counts all the chat's
  photos and swiping goes on; hold: Go to message), a video plays
  (`?wait=1`). Voice messages open the chat there, files open via /media
  (the icon is `.shared-icon.file-ext`: `.doc` is the chat's file row),
  links come from text entities (only http(s); other schemes are left out).
  Rows show the sender. Holding a link: Open link / Go to message. The
  viewer's hold menu has Save image, Go to message, and Reply / Delete when
  `/chat/:id/msg/:mid` allows them; Reply opens `/chat/:id?reply=<id>`,
  which renders the chat with that reply set up in the send bar. All plain
  forms with 303 redirects (`?done=` shows a note).
- **Sending photos and videos** (0.9.0): a camera button and a paperclip
  left of the message box, each with a transparent file field over it
  (`filePicker` in app.js: a tap on it opens iOS's picker; a script can't).
  The camera one is single-file, so iOS 6 shows its own "Take Photo or
  Video / Choose Existing" (it can't go straight to the camera: it ignores
  `capture`, which only works from iOS 10); the paperclip has `multiple`,
  which goes straight to the library (iOS 6 then leaves out the camera).
  There's no Retrogram menu in between (the user's choice: one pop-up, not
  two). A tap on a file field makes iOS 6 scroll the page oddly, so the
  place is kept on touchstart and put back on focus / blur / change (and
  older-loading is paused meanwhile). Each file uploads on its
  own (`POST /chat/:id/upload`, XHR + FormData with progress; multipart,
  so the global CSRF check skips it and it checks the token itself, which
  must come first). `media.processUpload` makes an upright JPEG (sharp, at
  most 2560 px) at once; videos are prepared in the background (status
  `processing`, `GET /chat/:id/upload/<token>/state` with ffmpeg's
  `-progress`): like Telegram's apps, a video over 1280 px, over 3 Mbit/s
  or not plain H.264 is compressed (H.264 High, at most 1280 px, CRF 26,
  2.5 Mbit/s cap: a 30 MB 1080p clip became 1.3 MB); others are only
  repackaged (`-c copy`; size read with the rotation, so portrait stays
  portrait). Then a 320 px thumbnail, plus a 200 px preview,
  in `<session>/outbox/<token>.*` (kept 24 h: TDLib reads them while it
  uploads). The page shows previews in `#attach-strip`; sending names the
  tokens (`media`), the text becomes the caption (1024 at most), and
  `tg.sendMedia` sends one message or an album (2-10, `sendMessageAlbum`,
  `inputPhoto` / `inputVideo` with `inputThumbnail`); it refuses videos
  still being prepared. Photos up to 10 MB, videos up to
  `SEND_VIDEO_MAX_MB` (2000, Telegram's limit). The servers'
  `requestTimeout` is an hour, so a big upload isn't cut off (Node's
  default is 5 minutes). Without JavaScript the paperclip opens
  `/chat/:id/attach`, a plain multipart form doing both steps.
- **Chat list previews** for photos and videos (`mediaPreview` in
  `views/content.js`): a small thumbnail (minithumbnail inline, smallest real
  size on top) and the caption, or "Photo", "Video" or "Album".
- **Replies:** quotes come from `tg.replyTargets(chatId, messages)`: messages
  on the page first, then a per-session cache, then one `getMessages` for the
  rest; kept current on edits and deletions. Pass the result as
  `opts.replies` to `messageItems` (page, polls, older batches). A deleted
  original shows "Deleted message"; replies to other chats don't link.
- **Message actions:** tapping a bubble fetches `GET /chat/:id/msg/:mid`
  (TDLib `getMessageProperties` and the text, as JSON) and opens an iOS 6
  style action sheet with only the allowed actions: Reply, Forward,
  Pin/Unpin, Edit (text messages), and Delete (a second sheet: for everyone
  and/or for me). An album acts as one message (`data-ids`).
  - Reply and Edit use the strip in the send bar (hidden `reply_to` / `edit`
    fields of the send form).
  - Delete and pin are XHR POSTs (`/chat/:id/delete`, `/chat/:id/pin`).
  - Forward goes to `/forward`, a chat picker of plain forms, listing only
    chats `tg.canPostTo(chat)` (private chats with existing users; groups
    by our membership status and the chat's/our permissions; channels only
    as owner or admin with `can_post_messages`; memberships come from
    `updateSupergroup` / `updateBasicGroup`). Picking a chat opens it with
    `?fwd_from=&fwd_ids=`: a "Forward message" strip in the send bar, where
    a comment can be typed. Sending sends the comment first, then forwards.
  - **Swipe left to reply:** the row follows the finger (up to 80 px) with
    a reply arrow coming in, and past 55 px it starts a reply. Only clearly
    sideways moves take over (`preventDefault`); vertical ones stay scrolls.
    The input is focused in the touchend handler (so the keyboard opens),
    and the "Reply to" details arrive afterwards.
  - Focusing the message box from a script (swipe, the sheet's Reply/Edit)
    must go through `focusInput()`: iOS 6 opens the keyboard but doesn't
    scroll the send bar into view as it does for a tap. While typing, the
    bar is at the end of the page (`.typing`), so `focusInput` scrolls to the
    very bottom once the keyboard is up. Don't scroll by the keyboard's height
    from the current position: that only works when the chat is already at
    the bottom (0.4.1–0.5.1 did that, and the box stayed hidden when
    replying to older messages).
  - The whole row (`li.msg`, `cursor: pointer`) opens the sheet, not just the
    bubble, so a reply can be opened without hitting its quote.
  - **No Copy action** (iOS 6 can't write the clipboard): text must stay
    selectable with a long press, so never put `-webkit-user-select: none` or
    `-webkit-touch-callout: none` on bubbles. A tap while text is selected
    doesn't open the sheet.
  - Bubbles have `cursor: pointer`: iOS only sends `click` to elements that
    look clickable.
- **Newer messages** (0.9.4): a page that doesn't reach the newest
  message (`data-newest`: around pages, and a post's comments, which now
  start from the first) loads `/chat/:id/messages?after=<newest>`
  (`tg.getHistoryAfter`, 50 a batch, oldest first; an album at the end is
  left for the next batch) when the user scrolls down near the end, at
  most one a second. Batches go at the end of the list (`opts.prev`: no
  repeated date line, X-Attach: the page's last bubble loses its tail).
  At the end (X-Has-Newer 0) the page goes live (`goLive`: polls with
  X-List-Version, "Latest messages" goes). Comments' "latest" is
  `?latest=1`.
- **Status-bar scroll-to-top** (0.9.4): iOS scrolls to the top on a tap
  on the status bar, and iOS 6 also takes taps on the header just below
  it (taps meant for the chat's name scrolled up). A page can't turn it
  off, so chat pages undo it: a jump to the top with no finger on the
  page for 3 s puts the page back (`lastTouchAt`), and doesn't load older
  messages. The chat list keeps it, and its title scrolls to the top when
  tapped (its own handler, tap only, not a swipe starting there; without
  one, iOS 6 sometimes passed the tap through the fixed header to the chat
  row under it).
- **Reply trail** (0.9.4): jumping to a replied message (a quote) pushes
  the message it was jumped from; the ↓ button goes back along it
  (3 → 2 → 1) before the latest, also across pages (`?trail=1,2`); it's
  cleared at the bottom of a live chat.
- **Opening a chat at a message** (`/chat/:id?at=<id>`, `getHistoryAround`):
  about 50 messages around it, highlighted and scrolled to, with no live
  updates (no `data-version`). The ↓ button links to the latest page, and
  sending from there goes to the latest page. Reply quotes and the pinned
  banner jump within the page when the message is loaded, and use this
  otherwise. An unknown id opens the chat normally.
- **Pinned banner:** `getChatPinnedMessage` when the page renders, fixed
  under the header. Pinning/unpinning reloads the page.
  1.2.0: `tg.pinnedMessages` (`searchMessagesFilterPinned`, newest first,
  at most 300, cached per chat until `updateMessageIsPinned` or a
  deletion, which also bump the chat) goes into the bar's `data-pins`
  ([id, line] pairs) and the app's `pins`. The bar shows the closest pin
  older than the message a third down the screen (the app: the middle,
  where `jumpTo` puts it), the latest at the bottom of a live chat; a tap
  jumps and shows the pin before it, locked until the user scrolls by
  hand (`pinLocked` / `rgPinLocked`; a page opened `?at=<pin>` starts
  locked on the one before). "Pinned message #N" counts from the oldest.
  The pin icon (`.pinned-all`, the app's `openPinnedList`) opens
  `/chat/:id/pinned` (`pinnedPage`, scheduled-page styling, Go to message
  under each; `/api/v1/chat/:id/pinned` = { messages }, the app's
  `RGScheduledViewController initPinnedInChat:`).
- **Drafts** (0.9.7): the chat's draft (`chat.draft_message`, kept from
  `updateChatDraftMessage`; `tg.draftOf`) fills the message box, with its
  reply strip, when the chat opens (not in topics or comments). `app.js`
  saves the box (`POST /chat/:id/draft`, `setChatDraftMessage` with
  `draftMessageContentText`; empty clears it) two seconds after typing
  stops, when the reply changes, and on `pagehide` / `beforeunload` with a
  synchronous XHR (iOS drops others as the page goes); not while editing
  or forwarding. The chat list shows a red "Draft: …" instead of the
  preview.
- **Back to the list at the chat** (0.9.6): "Chats" in a chat (and in a
  forum's topic list) links to `/chats?<last list>&at=<chat>`. The last
  list (All, archive or a folder) is a cookie (`rg_list`, set by /chats).
  The server shows enough rows to include the chat (up to `CHATS_MAX`,
  loading more from Telegram), and `app.js` opens the list with it a third
  of the way down the screen (`data-at`).
- **Chat list paging:** the page shows `CHATS_FIRST` (50) chats
  (`data-count`). Near the bottom, `app.js` fetches `/chats/list?from=<shown>`.
  That returns only the next `CHATS_MORE` (20) rows, which are appended, with
  a "Loading chats..." row meanwhile. Don't re-send the whole list for this:
  it was slow on the 4S.
  - The server calls `tg.ensureChats()` (TDLib `loadChats` until there are
    enough, or 404 = all loaded), sends `X-Has-More`, and preloads the next
    `CHATS_PRELOAD` (40) chats in the background.
  - Live updates still send the whole shown list (`n=listCount`). Rows carry
    `data-sig` (an md5 fingerprint of the row), so `patchList` compares
    fingerprints instead of serializing rows. A refresh asked for before
    rows were appended is discarded and asked again.
- **Search** (`/search?q=`, `views/search.js`): chats by name
  (`searchChats`, then `searchChatsOnServer`) and messages in all chats
  (`searchMessages` on the main list, 30 per page, `?offset=` for "More
  results"). Message rows open `/chat/:id?at=<msg>`, with the match in bold
  in an escaped snippet. As you type (350 ms pause) the XHR fragment replaces
  the chat list; without JavaScript, `/search` is a page.
  - **In a chat** (1.4.0): "Search messages" on the chat's info (under
    Send message; the app: in its "..." menu) opens
    `/chat/:id/search?q=` (`chatSearchPage` / `chatResultRows`,
    `public/chatsearch.js`: as you type, the next batch near the end with
    `&after=<next>`: `from` is taken by comments' channel). `tg.searchChat`
    = `searchChatMessages` (50, newest first, `topic_id` from the thread).
    A result opens `/chat/:id?at=<id>&q=<query>`: `searchStrip` takes the
    pinned bar's place ("N of M", ▲ older, ▼ newer, ✕), app.js gets the ids
    from `?json=1` ({ ids, total, next }) and scrolls to a loaded match,
    else opens the chat there. A forum's `?at=` redirect keeps `q`. The
    app: `/api/v1/chat/:id/search` ({ results: [{ id, date, who, text,
    out }], total, next }), `RGChatSearchViewController` (in
    RGInfoViewController.m) and the chat's `openAt:search:found:` strip.
- **Settings** (`views/settings.js`, iOS 6 grouped tables): `/settings`
  (profile row, switches, log out, version) and `/settings/profile` (name,
  bio, @username, photo).
  - **Preferences** (`src/prefs.js`): dark theme and auto-download media,
    kept per device in cookies (`rg_theme`, `rg_photos`; `rg_archive` hides
    Archived chats). The middleware adds
    `dark` / `autoload` to the `<html>` classes (`res.locals.platform` is
    only used as that class list), so pages render in the right theme. The
    dark theme is CSS under `.dark`, including dark bubble-tail SVGs.
  - **Auto-download** (`autoLoadPhotos` and `autoLoadMedia` in `app.js`,
    from `afterView`): loads photos within about a screen of view, on open,
    scroll, refresh and older batches. Media too (0.8.0), up to Telegram's
    limits (`tg.autoDownloadLimits`: TDLib's "medium" preset, falling back
    to 10 MB for videos / GIFs / video messages and 1 MB for voice, music
    and files), passed as `data-auto="<video>,<other>"` on the list and
    compared with each item's `data-size`; two at a time, quietly. GIFs
    then play while in view and stop when far away. A tap on a playing GIF
    opens it bigger in the viewer (`Retro.viewer` with just `src`: no
    counter, no swiping). The cookie is still `rg_photos` (label: "Auto-download media").
  - **Profile:** `tg.saveProfile` only calls `setName` / `setBio` /
    `setUsername` for fields that changed; Telegram's errors are shown in
    plain words (`FRIENDLY_ERRORS`).
  - **Photo upload** (`POST /settings/photo`, multipart, **busboy**): one
    JPEG/PNG of at most 10 MB, streamed into the session's `uploads/` folder
    (old ones deleted after an hour). Then **sharp** turns it upright (EXIF;
    not on the phone: iOS 6's canvas squashes big JPEGs and ignores EXIF)
    and makes a preview (≤900 px). The crop page ("Move and Scale",
    `public/profile.js`) sends the square in preview pixels; the server
    scales it to the full photo, crops, resizes to 640×640 and calls
    `setProfilePhoto`. Upload names are server-made (`photo-<time>`, checked
    by `UPLOAD_NAME`). The file field is a transparent layer over "Choose
    a new photo" (`.photo-pick input`), so Safari's own "Choose File"
    control never shows (1.0.0).
  - **Profile photo gallery:** tapping your photo on Edit profile opens all
    of them (`tg.myProfilePhotos`, newest first) in the shared viewer;
    holding one offers Download (opens it, for Safari's Save Image) and
    Delete (`POST /settings/photo/delete`). The global CSRF check skips this route; it checks the token itself,
    and the token must come before the file in the form.
  - **Keep-alive:** the servers keep idle connections for 120 s
    (`keepAliveTimeout`). With Node's default of 5 s, Safari reuses
    connections the server already closed; page loads retry silently, but
    uploads fail ("request body stream exhausted" / "could not establish a
    secure connection"). Keep it above Safari's idle time.
  - **Bio length** comes from the account's `bio_length_max` option (70, more
    with Premium), in `tg.me().bioMax`.
- **New group / New channel** (`views/create.js`, from the menu): plain
  forms. Groups use `createNewBasicGroupChat` with members picked from
  `getContacts` (checkboxes shown as iOS checkmarks, filtered by
  `public/filter.js`). People whose privacy settings block being added are
  counted and reported. Channels use `createNewSupergroupChat` with
  `is_channel`. Both redirect into the new chat.
- **Chat lists** are keyed like TDLib positions (`listKey`): 'chatListMain',
  'chatListArchive', 'folder:<id>'. `tg.getChats(limit, key)` /
  `ensureChats(count, key)` work on any list. Pages use `?list=archive` /
  `?folder=<id>` (`chatListOf` in server.js), and polls carry the same query
  (`withQuery` in app.js). The main list starts with an "Archived chats" row
  (`archiveSummary`). Folder tabs come from `updateChatFolders`.
- **Folders** (`views/folders.js`, menu → Folders): name (12 characters at
  most, Telegram's limit) and chats picked by hand. `tg.saveFolder` copies a
  folder's other settings from `getChatFolder`. Holding a chat in the list
  opens a sheet: Pin/Unpin, Archive/Unarchive (`addChatToList`) and Add to folder,
  which opens a second sheet of folders (✓ = in it; a tap toggles) plus
  New folder (`/folders/new?chat=<id>`). Chat rows have
  `-webkit-touch-callout: none`, so iOS's link menu doesn't open instead.
  - When the finger that held lifts, iOS still sends a click to whatever is
    under it, which by then is the sheet (it closed the sheet on release
    in 0.7.0, even with the touchend `preventDefault`ed). So on touch
    screens `Retro.sheet` ignores clicks on its backdrop and buttons until
    a new touch has started. Its buttons scroll in `.sheet-list` (max height
    from the window, Cancel stays below), and its transform is dropped once
    it's open (`.settled`). `Retro.contain(box)` is the shared edge trick
    for boxes that scroll by themselves.
  - Pages with a list of chats or contacts to tick (folder edit, New group)
    put their Save / Create / Delete buttons above it, and ticked chats
    first. The list is a **picker**: a search box over a box of about five
    rows that scrolls by itself (`.picker` > `#contacts.picker-scroll`,
    `public/filter.js`: search, "N selected", and the same edge trick as
    the sidebar so the page doesn't scroll along). This and the sidebar are
    the exceptions to "the page itself scrolls", on request. Delete folder
    without JS: `GET /folders/:id/delete` asks first.
  - **Pins belong to a list:** All, the archive and every folder have their
    own (TDLib `positions[].is_pinned` per list). Rows show the pin of the
    list shown (`chatRow(chat, peers, key)`), and Pin/Unpin
    (`POST /chat/:id/pin-chat` with `list=archive` / `folder=<id>`, from
    the page's `data-list`) calls `toggleChatIsPinned` for that list only.
    Pinned chats also get Move up / Move down (`POST /chat/:id/pin-move`,
    `setPinnedChats` with the list's pins reordered; `/lists` says which
    moves are possible).
  - A folder's pinned chats are kept by Telegram apart from its other chats
    (`pinned_chat_ids` vs `included_chat_ids`): `tg.getFolder` returns both
    as chosen, and `saveFolder` keeps chosen pinned ones pinned. Chat
    positions alone didn't show a folder's existing pins on the 4S, so a
    folder's pins come from the folder itself (`folderPins`, read by
    `ensureChats`, cleared on `updateChatFolders`); `getChats` puts the
    pins first in their order (`pinnedIds`), and `tg.isPinnedIn` /
    `pinPlace` use the same list.
  - **Hidden Archived chats:** holding its row offers Hide / Unhide, a
    per-device cookie (`rg_archive=hidden`, via `/settings/pref`, 204 for
    XHR). Hidden, the row stays first in the live list but `collapsed`
    (`max-height: 0` under `.archive-hiding`, which only `app.js` adds, so
    without JS it shows). Pulling down more than 50 px while the page is
    already at the very top opens it (`.archive-open` on the list, set on
    touchend: iOS 6 sends scroll events only when scrolling stops, and
    changing the page mid-swipe interrupts it); the next scroll down closes
    it and moves the scroll position up by its height, so the chats stay
    put. The class is on the list, so refreshes keep the state.
  - Folder tabs scroll sideways (`overflow-x: auto`); `app.js` starts them
    with the open folder in view.
- **Chat header line** (`tg.chatSubtitle`): "typing..." / "X is sending a
  photo..." (`updateChatAction`, kept 6 s, cancelled by
  `chatActionCancel`), else online / last seen (`updateUserStatus`), bot, or
  member / subscriber counts. Polls and sends refresh it via `X-Chat-Status`
  (URL-encoded: names aren't ASCII). Typing and status changes bump the
  chat's message version, so the page polls them in.
- **Mentions:** `unread_mention_count` shows an "@" badge in the list and an
  "@" button in the chat (`X-Mentions` keeps it current). Each tap jumps to
  the next unread mention, oldest first (`tg.unreadMentions`,
  `searchMessagesFilterUnreadMention`; `?after=` the last one shown, since
  Telegram's count lags), marking it read. If the search finds none while
  the chat still counts some, the count is stale and `readAllChatMentions`
  clears it. Loading a chat marks everything read **except** unread mentions
  (`readableIds` in server.js): they carry `data-mention` and `app.js`
  (`seenMentions`) posts them to `/chat/:id/seen` once they're on screen.
  Before 0.7.1 opening a chat read them all, so the @ button vanished.
  Typing "@" + letters in a group suggests members with a username
  (`searchChatMembers`, up to 30) in a short box (`.suggest-scroll`, about
  3.5 rows) that scrolls by itself; a tap picks on touchend (default
  stopped, so the keyboard stays) only if the finger didn't move. Members without one aren't offered, because a plain
  text message can't mention them.
  1.4.0: also by name: anything but a space after "@" asks (`[^\s@]`,
  not `\w`: ES5's is Latin-only), and `tg.mentionSuggestions` matches the
  @username's start or any word of the name on the chat's members
  (`memberIds`: a basic group's all, a supergroup's 200 recent, kept 10
  min), then adds `searchChatMembers`' results; 10 at most.
  1.4.1: people without a @username too (`{ id, username: '', name,
  first }`): a pick puts their first name in and remembers the id
  (app.js `mentionIds`, the app's `rgMentionIds`, dropped when the box is
  emptied); sends carry `mentions` (ids, in order) and `withMentions` in
  telegram.js makes the first whole-word match of each first name, after
  the previous one, a `textEntityTypeMentionName` (a name deleted from the
  text is skipped). Not for edits.
- **Topics** (forum groups, `tg.isForum`: `is_forum` from
  `updateSupergroup`): `/chat/:id` shows the topic list (`views/topics.js`,
  `getForumTopics`, live via `/chat/:id/topics` on the chat's messages
  version, which `updateForumTopic(Info)` bump). A topic opens as a normal
  chat page with `?topic=<forum_topic_id>`. `?at=` in a forum redirects to
  the message's topic.
  - A forum's unread count, @ and ♥ in the list are the sums of its
    topics' (`tg.listCounts(chat)`, 1.0.0): Telegram doesn't lower the
    chat's own counts when topics are read. The sum is cached per chat
    (`forumUnread`), first fetched in the background (the chat's count
    meanwhile), and refreshed (`getForumTopics`, at most every 2 s) on
    `updateForumTopic` / `updateChatReadInbox` / the mention and reaction
    count updates, and whenever the topic list loads. Use `tg.listCounts`,
    not the chat's own fields, for list badges.
- **Channel posts** are all on the left, also our own, without read ticks
  (`pos.channel` in `bubble`), with the author's signature
  (`author_signature`) before the time.
- **Comments** (channel posts with `interaction_info.reply_info`): "N
  comments" is the bottom part of the post's bubble (`.comments-bar`, the
  time moves up above it: `.has-comments .meta`), linking to
  `/chat/<channel>/comments/<post>`, which redirects (`getMessageThread`)
  to the discussion group's page with
  `?thread=<root>&from=<channel>&post=<post>`. The post is shown on top
  (`.thread-root`, `tg.threadRoot`: all of an album), and reply quotes to
  it are hidden (`hideReplyTo`). Comments open at the top (the post, then
  the first comment; app.js, `data-thread` starting with `thread=`), like
  Telegram, from the first comment (0.9.4; more load while scrolling down). The "Comments" divider shows only once
  there's a comment (`#thread-start`, toggled by `applyList`); before that
  the list just says "No comments yet." Back opens the channel at the post: when
  that page reaches the newest message it's a normal live page scrolled
  there (`gotoId` / `data-goto`), not an "around" page with "Latest
  messages". Commenting doesn't need joining unless the group
  has `join_to_send_messages` (`tg.commentBlock`).
- **Topic versions** (1.4.3): a topic's polls compare
  `tg.getMessagesVersion(chat, thread)` = the chat's `topicsAll` (read
  ticks) + the topic's own version, bumped only by its own messages
  (`msgTopics`: every history call goes through `historyInvoke`, which
  notes the messages' `topic_id`) and `updateForumTopic(Info)`. With the
  chat's version, any change in a big forum made every poll fetch the
  topic's history and `getForumTopic` from Telegram again, which Telegram
  slowed down (topics took a minute to open). `tg.forumTopic` is kept
  until the topic changes (a minute at most), `tg.forumTopics` 4 s, and
  the forum unread refresh waits 6 s. Never poll Telegram's servers per
  request in a thread: keep what can be kept. The chat list's topic line
  is `tg.lastTopicName` (`topic` in `apiChat`). The app keeps topics in
  RGCache (`chat:thread:`, `topics:`) and preloads them
  (`/api/v1/preload?forums=&topics=`, `RGTopicsViewController
  preloadForums:`, each forum at most every 30 s).
- **1.4.4:** the message menu doesn't wait on reactions
  (`tg.availableReactions`: kept per chat 10 min, 4 s at most; the app
  shows the menu 0.8 s after `/msg/:mid` at the latest). Pack covers:
  `packCover` (views/stickers.js) falls back to the pack's thumbnail
  (WebP/PNG/WebM); packs with neither get one `getStickerSet` in the
  background (`setCovers`, then a bump). Reads in the app are local
  first: `readVisible` (RGChatViewController, when the list settles)
  hands the newest visible id to `RGOutbox read:thread:upTo:` (queued in
  queue.json's `reads`, POST `/seen` with retries like a send) and posts
  `RGChatRead` (left / newest), which the list applies in `withRead:`.
  Telegram's emoji pictures are fetched one at a time (`oneAtATime` in
  emoji.js: dozens at once held up the session's TDLib); one
  `/api/v1/preload` per session at a time (`preloading`, else `{ busy }`),
  at most 3 topics. `/react` waits 0.5 s for Telegram at most and answers
  the app with the message's reactions; the app lays reactions still on
  their way over polls (`rgPendingReactions`).
  Downloads follow the shown screen (`[RGImages setFocus:]`,
  `[[RGMedia shared] setFocus:]`, set in viewWillAppear: `chat:<id>|<thread>`
  or `list`): RGImages' `makeRoom` puts another screen's running fetch
  back in the queue; RGMedia drops other screens' automatic jobs and runs
  2 automatic downloads at a time (`waitingAuto`). Emoji pictures
  are never put in the app (Apple's and Telegram's artwork can't be
  published with it): the server's pack (`/api/v1/emoji/pack`, no login,
  built at start: every emoji iOS 6 lacks, `isNewEmoji`, which counts
  iOS 6's people as lacking: it drew them with pale skin, Telegram's are
  yellow (`skin_tone_support`, `PALE_PEOPLE`; the website shows them as
  pictures too); Apple's with
  `EMOJI_SET=apple` (`prepareApple`: npm's emoji-datasource-apple 16.0.0,
  SHA-512 checked, its 64 px pictures into `data/emoji-apple/`, `ap-*`
  at 44 px for `/emoji/`, palette `app-*` for the pack; 503 until ready),
  else `data/emoji/tg2-*` (palette `tgp-*`; `/emoji/prepare` makes
  Telegram's for all through the visitor's session)) is downloaded by
  `[RGImages updateEmojiPack]` (launch, login, foreground; retried every
  minute) into Application Support/RGEmoji, kept for good
  (`bundledEmoji`; progress: `emojiPackState` / `RGEmojiPackChanged`,
  shown by `RGPrepareView` the first time the chats show without a pack;
  the server answers 503 `making` at once while it builds); emoji iOS 6 has are drawn with its Apple Color Emoji
  (`nativeEmoji` in RGTextView). A chat
  answer with no messages for a chat / topic that has some carries no
  version (polls ask again; the app keeps its loader). `forumTopics`
  fills `topicCache`, so topics need no `getForumTopic` each. Preloads
  wait while the session's `/api/v1/chat/` requests run (`foreground`,
  `whenQuiet`).
  Message text emoji are pictures in the app (`emoji` on apiMessage from
  `emojiRanges`; RGTextView run delegates + `drawEmoji`): iOS 6's
  CoreText needs ~30 ms per emoji. Measured rows are pooled per chat
  (`rgMeasured`). `forumTopic` keeps a topic's details when it changes
  (stale, refreshed in the background at most every 30 s): asking
  `getForumTopic` on each change got flood-waited up to 30 s.
  The server logs requests over 3 s as `[slow] METHOD <route pattern>`
  (no ids). The app has no default server (`RGDefaultServer` is empty):
  launch without one goes to login, which asks for it.
- **1.5.0 (service messages, animated emoji):** `serviceText(content,
  who, peers, opts)` in views/content.js has a line for every TDLib
  service message kind (check the `MessageContent` union in
  `@prebuilt-tdlib/types` for new ones); `peers` (tg: `senderName`,
  `me`) names the people in it ("You" for us, `obj()` makes it "you"
  mid-sentence), `opts` = `serviceOpts(msg, { channel })` (the sender's
  id: added / removed themselves = joined / left). Callers pass tg and
  the channel flag (`isChannelChat` in server.js). `contentText` covers
  the content kinds too (calls with their outcome, checklists,
  giveaways, paid media, widgets, live locations), and
  `messageAnimatedEmoji` is its emoji (it showed as "Service message").
  `animatedEmoji(content)` (views/stickers.js) = { w, h (fit in 120),
  still, anim (`m=once`), emoji } or null (no sticker, or a skin tone:
  Telegram's apps recolor those Lottie files themselves); the page shows
  `animatedEmojiBlock` (a `.sticker.animoji`, the GIF swapped in by
  `playStickers`, a tap restarts it), the API gives `animoji`, and the
  app turns it into a sticker (`withBigEmoji:`, `once`: UIImageView
  `animationImages` with `animationRepeatCount` 1, the last frame left
  on, a tap replays) unless `RGTheme smallEmoji` (Settings > Appearance
  > Big animated emoji; changing it clears the kept rows).
- **1.6.0 (selecting, several lines, formatting; app only):** the box is
  `RGComposeBox` (RGCompose.m): a UITextView in a drawn rounded box,
  growing with the text (`preferredHeight` 30-106, from the text view's
  `contentSize` (`sizeWithFont:` was a few points off every other line);
  scrolling only at the biggest, else kept at the top: iOS 6 scrolls a
  line up as a new line starts; `onHeight` -> `inputResized`,
  `barHeight` adds the extra), Return adds a line. Formatting is kept as
  API entities ({ t, o, l, u? }: bold / italic / underline / strike /
  spoiler / code / link) next to the text, moved along on every change
  (the range iOS announced in `shouldChangeTextInRange`, else a diff of
  the text before and after; typed at a format's edge stays outside it)
  and shown by setting `attributedText` again (iOS 6's UITextView is web
  content inside: attributes of our own don't survive typing). The text's
  menu gets Format (`UIMenuController` items, set while the box has the
  keyboard), which shows the menu again with the formats
  (`rgFormatting`). Sent as `entities` (JSON, offsets into the trimmed
  text: `trimmedEntities`) with send / edit / outbox items; the server's
  `parseFormat` takes only those kinds and http(s) links; `/msg/:mid`
  gives a message's own (`formatOf`) for editing. Select (message menu,
  or holding a message: `messageHeld:`):
  `rgSelecting`, `rgSelected` (ids; an album's photos one by one:
  `tileMessageAt:`), a table tap gesture that picks (the cells'
  `contentView` takes no touches meanwhile), `showSelecting:` in
  RGMessageCell (circles in the cell, bubbles on the left moved by the
  contentView's bounds), `rgSelectBar` in the send bar's place;
  `GET /api/v1/chat/:id/props?ids=` says what all of them allow.
  `idList` takes up to 100 ids.
- **1.6.1:** `/api/v1/forward-targets?q=` (`tg.searchChats`), the
  picker's search bar filters at once, then asks. Sliding in Select:
  `messageHeld:` (the table's long press) keeps `rgDragAnchor` /
  `rgDragBase` and selects the rows between (`dragTo:`), `dragScroll`
  (a 30 / s timer in the common modes) scrolls near the edges. The
  server's `/delete` with revoke calls `tg.keepAlbumCaption` first
  (`editMessageCaption` on the first photo that stays). With Apple's
  emoji the pack holds every emoji, and RGTextView uses a pack picture
  also for emoji iOS 6 has (`[RGImages packHas:]`, any thread). A video
  message with a name / quote is laid out like a sticker (`looseNote`).
  `[RGImages prioritize:]` is a ranking (`ranks`, `rankedNext`) that
  outlives the call, cleared when the sticker panel closes.
- **1.6.2 (app):** chat rows (`apiChat`) carry `group`, `label` (how
  many characters at the preview's start name the kind: "Photo", a
  file's name; `listPreview` in server.js), `emoji` ({ title, who,
  preview, draft } ranges) and `who` only in groups; `RGChatCell` draws
  name and preview with `RGRichLabel` (CoreText lines, "..." at the end,
  emoji through `[RGTextView drawEmojiIn:origin:view:]`, text built by
  `[RGTextView plain:emoji:font:size:color:spans:]`). Local read counts:
  `[RGOutbox noteRead:base:]` / `shownRow:thread:` (the list and
  RGTopicsViewController, also the row's `lastRead`); topic rows carry
  `lastRead` (`initWithChat:thread:lastRead:`). `fwd` on messages ->
  `rgFwd` ("Forwarded from", `headLines` / `headWidth` in
  RGMessageCell). No sender name over stickers and bare video messages.
  `/api/v1/chat/:id/photos` (`tg.chatPhotos`) -> `[RGPhotoViewer
  showPhotosOfChat:fallback:from:]` (the info's picture only; the
  header's opens the info). `fwdId` / `fwdChat` make the forward's name
  tappable (`rgFwdTap`). Rows stay 72 pt with two top-aligned
  lines (shorter one-line rows were tried and looked worse, the user's
  call); the thumbnail sits in a gap (`[RGRichLabel gap:]`, placed
  by `gapRect`) after "Name: ".
- **1.6.3 (app):** the audio session is ambient (`[RGMedia
  quietSession]` at launch: mixes with other apps' music, so silent GIF
  players don't stop it); `activate` (Playback) before any sound of ours,
  including MPMoviePlayerViewController videos, and `quietIfIdle` (deactivate
  with NotifyOthers, ambient again) when it ends or a movie player
  finishes. Winter: `RGSnow` (CAEmitterLayer in the navigation bar, at
  index 1, only while the list shows) and "🎄 Chats" as the title view
  (`plainTitle`), when `[RGTheme snowNow]` (setting `RGNoSnow`, months 12
  and 1).
- **1.7.0 (app):** reordering by holding and dragging. `RGRowDrag`
  (RGDrag.m) is driven by the owner's long press (begin / move / end: a
  hold without a move can still open a sheet), lifts a picture of the
  row, moves rows with `moveRowAtIndexPath:` (the owner's `moved` updates
  its array first), scrolls near the edges (a 30 / s timer); the owner
  turns `scrollEnabled` off meanwhile, and the chat list counts a drag as
  moving (`isMoving`: no row changes). Pinned chats (`pinnedRow:`, POST
  `/api/v1/pins/order` with the list's `list=` / `folder=`), folder tabs
  (`tabHeld:`, `rgTabOrder`, `takeLists` waits; POST
  `/api/v1/folders/order`, `reorderChatFolders` keeping
  `main_chat_list_position`), sticker packs (`RGStickerSetsViewController`,
  Settings > Media > Sticker Packs; and the panel's pack tabs,
  `packTabHeld:`, slots of `kTabStep`; POST `/api/v1/stickers/order`).
  Tabs in a scroll view pause its `panGestureRecognizer` (and the list's)
  while dragged: turning `scrollEnabled` off cancelled the hold, and the
  chat list's own hold doesn't start over its floating header
  (`gestureRecognizerShouldBegin:`: once it had started, the tab's hold
  couldn't, and it fired first, 0.45 s against 0.5). The
  server's `setPinOrder` / `setFolderOrder` / `setStickerSetOrder` take
  only the same items in a new order (`sameItems`), and count as actions.
- **1.7.1 (app):** `[RGTheme swipeAction]` (`RGSwipeAction`: folders,
  the default, or pin / read / archive / mute / delete; Settings > Chat
  List). The chat list's `rgSwipe` pan (the table's pan waits for it to
  fail; `swipeShouldBegin` takes only sideways moves outside the header)
  steps folders (`stepFolder:`: only the rows slide, a picture of the old ones out (`rowsPicture`), the new ones in when they come (`slideRowsIn`); the bar and tabs stay) or slides a row's
  `contentView` over its action (`swipeLook:`, done past 70 pt,
  `swipeAct:`). Server: `tg.setChatRead` (viewMessages + read mentions /
  reactions, `toggleChatIsMarkedAsUnread`), `tg.deleteChat` (private:
  `deleteChatHistory` removing it; groups and channels left),
  `tg.unreadChatCount(key)` (`updateUnreadChatCount`'s
  unread_unmuted_count, else counted from loaded chats) on the API's
  folders / `allUnread`; rows carry `marked` (`is_marked_as_unread`).
- **1.7.2 (QR login, app):** `POST /api/v1/login/qr` (`tg.requestQr`:
  `requestQrCodeAuthentication`) moves to `authorizationStateWaitOtherDeviceConfirmation`,
  API state `qr` with `qr` = the code's rows of 0 / 1 (`qrRows`, npm
  `qrcode`, no quiet zone): iOS 6 has no QR generator, so
  `RGLoginViewController showQr` draws them (whole pixels, quiet zone 4)
  and `pollQr` asks `/api/v1/state` every 2 s while it shows (TDLib
  renews the link). The website shows its "finish in another app" note
  in that state.
- **1.8.0 (listening, app):** `RGNowPlaying` (a strip in the
  navigation controller's view under the bar, `+attach:` per root nav,
  its delegate): screens with a scroll view get its height as top inset,
  `RGNowPlayingHost` (the chat: `nowPlayingOffset` = under the pinned /
  search strip, `nowPlayingResized`) lays out itself; the bar is
  `RGNavBar` (`object_setClass`) refusing touches below its edge while it
  shows. `[RGMedia currentMedia]`, `upNext` (the chat's next voice / video
  messages, set when it's left, cleared when it shows again); media carry
  `who`, `chatTitle`, `uid` (files found under another message:
  `Caches/media/_uids/`), `unheard`. Tiles showing the playing note
  register (`tile:showsVideo:`); with none on screen (checked 4 times a
  second, after 1 s), a floating 96 pt circle (a tap plays / pauses).
  The playing note has one `[RGMedia videoLayer]`, hooked to its player
  once (`setPlayer:` blocks the 4S ~200 ms, letting go too: released 3 s
  after stopping); tiles (`takeVideo`) and the circle only move it.
  Reading: the API's chat answers mark nothing read (only `/seen` from
  `readVisible`); `rgPlaced` is taken in the shown block (`placeNow`),
  and following the bottom waits for `rgPlacedAt`. The ↓ count is
  `unreadBelow` (around pages: `rgUnreadAtOpen` less what was read; no
  unread at opening: `rgReadFloor`). Downloaded media isn't deleted by age.
- **1.8.1 (app):** `[RGTheme autoplayGifs]` / `autoplayNotes`
  (Settings > Media, on by default; `RGNoAutoGifs` / `RGNoAutoNotes`):
  off, `refreshMedia` doesn't start a tile's silent loop; a tap plays.
- **1.9.0 (polls):** `views/poll.js`: `pollData(msg)` (shared by the
  page and the API's `poll` on messages), `pollBlock` in the bubble
  (`.with-poll`; app.js: `data-vote` taps vote, `data-multi` ticks then
  `data-submit`; without JS the links open `/chat/:id/poll/:mid`, a page
  of plain forms with results and voters), `newPollPage` /
  `readNewPoll` (`/chat/:id/poll`, on the info page and the attach
  page; the app sends `options` as JSON). Routes (page + `/api/v1`):
  `/poll/:mid/vote|retract|stop|add`, `/api/v1/chat/:id/poll/:mid/voters`,
  POST `/chat/:id/poll` (answered like send). `tg.votePoll` /
  `stopPoll` / `addPollOption` count as actions, `sendPoll` as a send;
  `tg.canSendPoll` (not to people: bots and Saved Messages only);
  `updatePoll` bumps the chat through `pollPlaces` (poll id -> message,
  noted wherever messages pass). `/msg/:mid` has `poll` { retract, stop,
  quiz }. App: `RGPollView` / `RGPollVotersViewController` /
  `RGPollComposeViewController` (RGPoll.m), `pollFrame` in RGMessageCell.
- **1.9.1:** topics have their own pins (`tg.pinnedMessages(chat,
  topic)`, cached as `chat:topic`, `dropPins`; `/pinned?topic=`). The
  app's chat header says "Updating..." / "Waiting for network..." (like
  the list's title). Service rows carry `readId` (readVisible reads them).
- **1.9.2:** chats in common: `tg.profile` gives `common`
  (`group_in_common_count`), `tg.commonChats(user, from)`
  (`getGroupsInCommon`, 50, `next` = the last id); the info page's row
  after Links opens `/chat/:id/info/common` (`commonChatsPage`, "More"
  `?from=`); the app: `/api/v1/chat/:id/common` (apiChat rows +
  `status`), `RGCommonChatsViewController`.
- **1.10.0 (several accounts, app only):** `RGAccounts` (NSUserDefaults
  `RGAccountList` / `RGAccountKey`): each account = its own `rg_sid`
  session (cookies kept in its entry while another is live) and its own
  folders, `[RGAccounts folder:caches:]` ("main" = the old root folders,
  others `Caches|Library/Accounts/<key>/`); never build a per-account
  path from NSSearchPath directly (images2 and the emoji pack are
  shared). A switch: `[RGAPI accountSwitched]` (generation: older
  answers are dropped), `RGAccountChanged` (old screens stop polling:
  `accountGone`), then `[RGAppDelegate accountSwitched]` calls each
  store's `accountChanged` and rebuilds. Logout goes through
  `loggedOut:` (another account if any); `noteState:` keeps the profile
  and logs out a second login of the same account. At most 3.
- **1.10.1:** `GET /api/v1/unread` ({ unread }: `tg.unreadChatCount`
  of All, loading chats first when Telegram hasn't said it,
  `unreadKnown`), asked by `[RGAccounts refreshUnread:]` with another
  account's cookies (`requestAs`: the live session isn't touched).
  The sidebar's scroll view cancels button touches (`RGSidebarScroll`).
- **1.10.2:** `readyClient` calls `tg.touchOnline()` (option `online`
  true, false a minute after the last request) except for
  `QUIET_PATHS` (preloads, /unread, emoji: what the app asks by
  itself). `POST /chat/:id/action` (`tg.chatAction`: typing / photo /
  video / file / sticker / cancel, 4 s per chat and kind) and
  `/opened` (`openMessageContent`); `apiMessage`'s `unheard` covers
  incoming too, `open` = ours to report. App: `[RGMedia isUnheard:]`,
  `markOpened:` in `startAudio:`; Peek = `RGPeekController` (in
  RGChatListViewController.m: a card with the chat VC as its child,
  `rgPeek`: no send bar, no `readVisible` / `markSeen`); `/read-state` also for the website (204), `/lists` has
  `unread`.
- **1.10.3 (app):** the floating date (`rgFloatDate`, `updateFloatDate`
  while dragging / coasting: the day row above the topmost visible row,
  shown when that row is above the screen, faded 1.2 s after). A tap:
  the loaded day row if it starts the day (a message loaded before it,
  or no older), else `GET /api/v1/chat/:id/day?start=&end=`
  (`tg.firstOfDay`, `getChatMessageByDate` then the next message;
  whole chats only) and `jumpTo:` with `rgDayTarget` (the day row at the
  top, no flash). Day rows carry `date`.
- **1.10.4:** the app sends the time zone as `X-RG-TZ` (the `rg_tz`
  format; time.js reads it before the cookie). `threadOf(fields, tg,
  chat, quick)`: a topic id stays a topic (`TOPIC_STUB` when
  `getForumTopic` fails, or after 1.5 s with `quick`: mention /
  reaction / older / around / newer / seen / action); never fall back to
  the whole group. `tg.availableReactions`: the chat's
  `chatAvailableReactionsSome` at once, else 1.5 s, else
  `USUAL_REACTIONS`; `fetchReactions` keeps a late answer. API messages:
  `serviceLinks` ({ o, l, id, chat? }), `unseenMention` /
  `unseenReaction`; topics carry `emoji`. App: `kTimeUp`, the message
  menu in the navigation controller's view (RGNowPlaying goes just over
  the bar, not to the front; its circle just over the strip),
  `rgRefreshWanted`, `swapRows:` redrawing changed messages in place
  (cells keep their players), `RGEmojiLabel` / `[RGTextView emojiIn:]`
  for emoji pictures in plain labels (one line), `[RGCache reactions:]`,
  `upNext` set only by the chat playing. Media arrows only download.
  Server: preloads wait up to 20 s for the session's chat requests
  (`whenQuiet`); the ffmpeg check runs once at a time and only ENOENT
  means missing. `[slow]` is timed with `process.hrtime` (the
  dev machine's WSL wall clock jumped by ~3 s, faking stalls).
- **1.10.5 (chat extras, app):** a double tap reacts with `[RGTheme
  quickReaction]` (`RGQuickReaction`, "" = off; Settings > Chat List;
  the picker is `RGReactionGrid` with `quickReactionChoices`, now public
  in RGPickers.h); the menu waits 0.3 s for the second tap
  (`openWaitingMenu` performed, `rgMenuWaiting`, `rgDoubleTapAt`;
  cancel performs by a selector without an argument: `object:nil` only
  cancels those made with nil; the recognizer has `delaysTouchesEnded`
  off). Bot keyboards: the chat answer's `keyboard` (`tg.replyKeyboard`:
  `updateChatReplyMarkup` / the chat's `reply_markup_message_id`) ->
  `rgKeys`, always open over the box (`keysHeight`, 3.5 rows, then it
  scrolls; `RGEmojiLabel` titles), text buttons sent through the outbox
  (`rgKeysUsed` hides a one-time one);
  messages' `buttons` (`inlineButtons`, rows of { text, kind }) drawn
  under the message (`buttonFrames`, `+prepare:` wraps `prepareBody:`),
  a tap POSTs `/api/v1/chat/:id/button` (msg, row, col: `tg.pressButton`
  looks the button up on the message; callbacks count as actions).
  Transcription: media carry `transcript` ({ text, pending, error }) and
  `transcribe` (`tg.canTranscribe`: Premium or
  `updateSpeechRecognitionTrial`'s tries); POST `/transcribe`
  (`recognizeSpeech`); →A (`[RGMediaRow transcribeButton:...]`: in the
  voice row, `onTranscribe`; beside a note's circle, `rgNoteText`) ->
  `messageCell:transcribe:`; the app's `rgTranscripts` ids show it as
  the message's text (`withTranscript:`, media `textShown` = ∧); a
  note's goes in `noteText`, laid out by `+prepare:` as its own bubble
  under the circle (`noteBubble`, `rgNoteBubble`). The arrow and ∧
  are drawn strokes (`transcribeIcon`; the A is the bold font's). The topics API has `hidden`
  (shown on pull, `rgShowHidden`). A video message's unplayed dot is a
  round white view in its badge (`rgNoteDot`).
- **1.10.6 (shared media, app):** saving is `RGSaver` (`itemsOf:` a
  message's { full } / { media }, `titleFor:`, `save:` one at a time,
  also { image }), used by the message menu, the chat's Select (`Save
  ...` in the count's place, `selectedSaveItems`: only when every
  selected message has photos / videos) and `RGSharedViewController`:
  its viewer's hold sheet (Save Image / Go to Message) and Select (a
  hold starts it; the navigation controller's toolbar: Delete via
  `/props` + `/delete`, Save, Forward like the chat's; ticks on tiles,
  checkmarks on rows; the toolbar hides when the screen goes).
- **1.10.7 (groups, fixes):** `GET /api/v1/chat/:id/messages?ids=`
  (`tg.messagesById`: { messages, gone }) -> the app's `recheck:`
  (the message and two on each side, now and 1.5 s later, replaced in
  place) after votes, reactions, edits, transcripts, bot buttons and
  pins: refreshes only cover the newest 100. `canAdd` on the info
  (`tg.canAddMembers`: owner, admins with `can_invite_users`, members
  when the group's permissions allow; not channels' members), GET
  `/members/candidates?q=` (`tg.memberCandidates`: private chats of
  the list, most recent first, contacts, with a query `searchChats` +
  `searchPublicChats`; known members left out; bots too), POST
  `/members/add` (`tg.addMembers`: only ids the candidates offered this
  session, `offeredMembers`; at most 50, one action; `addChatMembers`
  in supergroups, `addChatMember` each in basic groups) ->
  `RGCreateViewController initAddingTo:except:` (search asks the
  server after 0.4 s; the info row: `addPersonImage:`, a plus then an outlined person,
  centered with the words).
  `/msg/:mid` has `viewers` (`can_get_viewers`), GET
  `/msg/:mid/viewers` (`getMessageViewers`) -> `RGViewersViewController`
  (Seen By). ↓ unlocks the pinned bar (`rgPinLocked`) and shows the
  latest pin; the send button shows a checkmark while editing
  (`updateSendLook`); in Select `openMenu:` and the waiting menu
  do nothing, and a tap picks through whichever recognizer gets it
  (`selectTap`, the service-name tap, else `didSelectRow`; once,
  `rgSelectTapAt`, `selectAt:path:`). `RGMessageMenu` lays buttons two
  a row where both titles fit half the width.
- **1.10.8 (playback speed, app):** `[RGMedia speed]` (NSUserDefaults
  `RGPlaybackSpeed`: 1 / 1.5 / 2), `nextSpeed` (applies at once),
  `speedApplies:` (voice and video messages; music stays 1x). Voice:
  AVAudioPlayer `enableRate` before playing, then `rate`; video
  messages: AVPlayer `rate` instead of `play` (`play` resets it to 1).
  The button is only on the Now playing strip (`rgSpeed`,
  `speedImage:color:`), not on the messages: the user's choice.
- **1.11.0 (sending, better):** uploads take `as_file=1` (a field
  before the file; `receiveUploads` reads names as UTF-8): kind `file`,
  kept byte for byte in `outbox/<token>.d/<name>` (`fileName` makes the
  name safe; TDLib names the document after the path), sent as
  `inputMessageDocument` with an `inputDocument` (holding the file and
  `disable_content_type_detection`); an album is all files or none.
  Send takes `spoilers` (tokens: `has_spoiler`). Replies take `quote` + `quote_pos` (`replyOf`
  checks them against the message's text; `replyInput` in telegram.js
  makes `inputTextQuote`); `apiReply` shows a quoted piece in curly
  quotes (`quote: true`). Messages carry `whoReacted`
  (`can_get_added_reactions`), GET `/msg/:mid/reactors?offset=`
  (`tg.addedReactions`, 50 a time); `apiReactions(m, tg, chat)` gives
  pills `who` (recent senders, at most 3) when the message has fewer
  than 4 reactions or the chat is private (there filled in when
  Telegram lists none: ours if chosen, the rest theirs). App:
  `RGPhotoEditor` (crop / draw with 3 widths, pixels of the picture),
  the attachment row's taps (`attachmentTapped:`: Edit Photo,
  `spoiler`) and "..." (`attachMoreTapped`: `setAsFiles:` = `rgAsFiles`,
  every item made again from its `asset` (`prepareAsset:into:` /
  `copyAsset:into:`, `ALAssetRepresentation getBytes`, 1 MB at a time)
  or its file; the camera's while being made: `pendingFile`); `asFile` /
  `fileName` / `spoiler` kept in queue.json; `RGAPI
  upload:...filename:fields:`, `RGQuotePicker` (a non-editable
  UITextView's selection, no edit menu; `rgQuote`). Holding a pill
  (the table's hold asks `holdPillAt:` first) opens
  `RGViewersViewController initReactorsInChat:`; pills with `who` show
  faces instead of the count (cleared when we toggle, until the
  answer). A failed message: `showFailed:` (a red ! left of it).
- **1.12.0 (recording, link previews):** uploads take `record=voice|note`
  (a field before the file): `media.prepareVoice` (Ogg Opus 32k, length
  and waveform from 8 kHz PCM: 100 values packed 5 bits each,
  `waveformOf`) / `prepareNote` (the middle square, 384 px H.264 + AAC,
  a minute at most, a thumbnail), in the background like videos; sent
  alone as `inputMessageVoiceNote` / `inputMessageVideoNote` (each in its
  `inputVoiceNote` / `inputVideoNote`). Chat actions `record_voice` /
  `record_note` / `voice` / `note`. Send's `apart=1` sends files one
  message each (`sendMedia`'s `apart`). `album` is set for groups of
  documents / music too; the app merges them into `fileItems` (rows
  stacked in one bubble: `rowMediaList`, `mediaFrames`, `moreRow:`).
  `views/linkpreview.js` `linkPreviewData` (site, title, description at
  most 400, a picture: small square or big with `has_large_media` &&
  `show_large_media`) -> the API's `link` (`apiLinkPreview`) and the
  website's `linkPreviewBlock` (`.link-preview`, `.has-preview`). App:
  `RGRecorder` (AVAudioRecorder AAC 22 kHz / AVCaptureSession front
  camera 640x480 + AVCaptureMovieFileOutput, mirrored, a circle with a
  minute ring; its strip over the send bar's last 44 pt, a big round
  button, the lock; `fingerMoved:` cancels past 110 pt left, locks past
  70 pt up), driven by `rgRecordHold` on the send button (`micMode`:
  nothing typed or attached, not editing / forwarding; `rgSendHold`
  schedules otherwise); a tap toggles `RGRecordVideo`; `updateSendLook`
  (`rgSendLook`: mic / camcorder / check / send). `sendRecording:` puts
  it in the outbox as an attachment with `record` (shown as a voice row /
  a note circle while waiting; a sent voice's file goes into RGMedia).
  `linkFrame` in RGMessageCell (`linkTextLayout`, `showLink:`, a tap
  opens the URL). The quick reaction list looks up ❤‍🔥 with VS16
  (Settings shows its picture). RGRecorder's `rgPulse` follows the
  level (`power`: metering / the capture connection's audio channels);
  the video's preview frame is made off the main thread. Outbox files
  wait as file rows (`label` on media: RGMediaRow shows it, a tap does
  nothing while `src` is empty; RGPhotoTile shows no arrow then).
  RGRecorder keeps the voice's levels (`waveform`: 100 values 0-31,
  the pending row's `waveform`), and `flip` switches the camera
  (`RGRecordBackCamera`): a movie file output can't change cameras
  mid-file, so each switch ends a piece (`rgSegments`) and `join:into:`
  puts them together (AVMutableComposition, passthrough export; pieces
  whose transforms differ (the front camera's mirroring) get a video
  composition and a 640x480 export). The chat's silent loops pause while
  recording (`RGRecordingStarted` / `RGRecordingEnded`, `inlinePaused`
  in RGPhotoTile). A video message is queued when recording stops
  (`onStopped` -> `queueRecording:`, "Preparing" with `onPreparing`),
  its file added later (`fillRecording:`). Sending keeps the list at the
  bottom for 2 s (`rgStickUntil`: upload progress redraws stopped the
  scroll). The menu falls back to `quickReactionChoices` when the
  chat's reactions haven't come in time.
- **1.12.1 (app):** `RGScheduledViewController` shows the pinned /
  scheduled messages as grouped bubbles; a row tap opens a sheet (Go to
  Message / Unpin via `/pin` with `pin=0`; Send Now / Delete). Recording
  closes the keyboard first (`setAnimationsEnabled:NO`:
  `performWithoutAnimation` is iOS 7). Zoom while recording a video
  message: a pinch on RGRecorder's dim view scales the preview (in its
  own round clip, `rgPreviewClip`) up to 3x; iOS 6 can't zoom a movie
  (`videoZoomFactor` is iOS 7, scale-and-crop is for stills, used only
  if a connection allows >= 2x), so the steps (`zoomSteps`,
  "<s>:<k>,...", at most 10 a second and 150) go with the upload as
  `zoom` (outbox key), and media.js `zoomSteps` / `zoomFilter` (ffmpeg
  `zoompan`, a flat sum of `gte(it,t)` changes: nested if()s a hundred
  deep broke ffmpeg's parser) zooms the note.
- **1.13.0 (spoilers, strip options):** apiMessage's `photo.spoiler`
  (`has_spoiler`); the app's RGPhotoTile `covered` (until a tap, kept in
  `revealedSpoilers`: the minithumbnail under `[RGImages spoilerCover:
  corners:]`, nothing loaded, no loops); the website's `.spoiler` +
  `.sp-cover` (photoBlock / albumBlock / visualBlock), app.js reveals on a
  capture-phase click (`revealedSpoilers`, `restoreSpoilers` in
  `afterView`; showPhoto / refreshMedia / autoLoadMedia skip covered
  ones). The strip's tap (`stripTapped`, sheet `kStripSheet`,
  `stripOption:`): Select / Change Quote (RGQuotePicker; Reply with Quote
  left the menu), Reply in Another Chat (`/msg/:mid`'s `replyElsewhere` =
  `can_be_replied_in_another_chat`, asked on the tap after a swipe;
  RGForwardViewController, then the picked chat's `startReplyIn:...`
  carries the quote and the typed text, `takeText:`), Hide Sender's Name
  (`rgFwdCopy` -> `fwd_copy=1` -> `forwardMessages` `send_copy`), Change
  Recipient. Sends take `reply_chat` (`replyOf` -> `{ id, chat }`,
  `replyInput` -> `inputMessageReplyToExternalMessage`); drafts never
  keep another chat's reply. `apiReply` names another chat's message by
  its origin (else the chat) with its quote (`chat` / `msg` when known:
  `messageCell:openReply:` -> `/api/v1/chat-row/:id`, `openAt:quote:position:`),
  and gives `quoteText` /
  `quotePos`: a quote tap sets `rgJumpQuote`, and the jump's
  `flashQuote:at:` lights the words (`[RGTextView mark:]`). Revealed
  spoilers go when the chat is popped (`[RGPhotoTile coverSpoilers]`).
- **1.13.1 (album, editing media; app):** `RGSaver` writes through
  `[RGAssetPicker library]` (`writeImageToSavedPhotosAlbum` /
  `writeVideoAtPath...`) and adds each to the "Telegram" album
  (`findAlbum:` per batch: an editable album of that name, else
  `addAssetsGroupAlbumWithName`; none = Camera Roll only); the viewer's
  Save Image goes through it. `/msg/:mid`'s `editMedia` ({ id: the
  caption's holder (an album's item with it, else the first), text,
  entities, swappable: [{ id, video }] with `can_edit_media` }; `edit`
  stays text-only for the website) -> `startEditMedia:info:`; the strip's
  tap lists Replace Photo / Video N (`rgSwapTitles`), `rgSwapTarget` makes
  the next pick (`newAttachment:`, picker max 1) carry `replaces`; send's
  `swap` = "msg:token,..." (only the edited message's album:
  `tg.albumMessages`) -> `tg.editMedia` (`editMessageMedia`, the caption
  and spoiler kept; `inputContent` is shared with `sendMedia`), then
  `editText`, which edits a caption (`editMessageCaption`, empty allowed)
  for non-text messages; "not modified" after a swap is fine. TDLib can't
  add items to a sent album.
- **1.13.2:** `updateForumTopic`'s counts and reads are copied into the
  kept topic (`topicCache`), and `/mention` / `/reaction` set what's left
  (`tg.setTopicUnread`). `allProfilePhotos` (500 at most) and paged
  `searchMessagesFilterChatPhoto`; `RGPhotoViewer` `rgWraps` (set lists:
  past an end, `scrollViewWillEndDragging` slides round). RGTextView's tap
  reveals every `RGSpoiler` of the text; leaving a chat empties its rows'
  `revealed`; the website reveals all `span.spoiler` of the `li.msg`.
  `RGSwapChooser` (the edited album's tiles by `photo.msg`). Login state
  `nextVia` / `resendIn` (`tg.resendIn`, `codeAt`; `codeVia()` in
  server.js; the app's `rgResendAt` countdown, `resendLabel` on the
  website). `/api/v1/forward-targets?folder=|list=` + `folders`
  (RGForwardViewController tabs, `rgLists`). `RGRecentSearches` (in
  RGChatListViewController.m: `Search/recent.json` per account, 20,
  `note:` from a found chat; its own table over the dimmed area while the
  box is empty: iOS 6's search controller shows no table then; message
  results' chats too, by their `sub`; refreshed by `/api/v1/search/recent?ids=`).
  Search chat rows are `apiSearchChat` (`tg.searchSubtitle`: @name +
  count, bot, last seen; no date / badges; `compact`: RGChatCell's
  `rgCompact` row, `kRGSearchRowHeight` 56, a 42 pt picture, one line). The forward picker's header
  floats over a spacer (`placeHead`). `mediaPreview` gives a spoiler's
  minithumbnail only. The list's tabs stay while the search box is empty.
- **1.14.0 (languages, app):** the app's own text goes through
  `RGL(@"English")` (RGLang.h: the English is the key into
  `Resources/lang-<code>.json`, missing = English) and
  `RGPlural(n, one, other)` (CLDR forms: uk / pl one / few / many, ja
  other, fr 0 and 1 are one; an entry is a string or { one, few, many,
  other }, each with `%ld`). `[RGLang choose:]` (NSUserDefaults
  `RGLanguage`, "" = the phone's), Settings > Appearance > Language
  (`RGLanguageViewController`, restyles); dates use `[RGLang locale]`.
  Sheets dispatch on exact `RGL()` titles, never prefixes. The json files
  are made from Telegram's iOS language packs (`getLanguagePackStrings`,
  `localization_target` ios: words Telegram has use its translation)
  plus hand translations in Telegram's terms; a format's specifiers must
  match the English (positional `%1$@` when the order changes). Server
  text the app gets is translated too: the app sends `X-RG-Lang`
  (`[RGLang current]`), `src/lang.js` keeps it per request
  (AsyncLocalStorage, `middleware`; no header = English, so the website
  stays English) and `t(en, ...args)` / `tp(n, one, other, ...)` look
  the English up in `src/lang/<code>.json` (same formats and plural
  forms as the app's). telegram.js / server.js import it as `tr` (`t`
  is the chat type there); content.js passes the `YOU` sentinel
  through and words "You ..." sentences with `by()`, and "you" as the
  only member added / removed / invited has its own sentence. New
  user-facing server text goes through `tr()` with an entry in every
  table. Ukrainian says "емоджі" (not Telegram's "емодзі") and
  writes Japanese words by Kovalenko 2012 (ji джі, chi чі, shi ші), the
  user's choice over Telegram's spelling. media.js's own errors are `ownError()` (marked `ours`, not
  matched by their words). A language change keeps RGCache (1.14.1: clearing it left nothing offline); the rebuilt screens' first loads replace it. Also:
  `/api/v1/chats?unread=1` (`listChats`: pinned, then unread, then the
  rest; `[RGTheme unreadFirst]`), `/api/v1/countries` (`tg.countries`,
  `getCountries`, kept in `data/countries.json`, a week; the app's
  `RGCountryPicker`, `Library/RGCountries.json`), cache limits
  (`[RGStorageViewController applyLimits]`, `RGCacheDays` /
  `RGCacheMaxMB`, at launch and on becoming active; emoji files and
  media written in the last 10 minutes stay), `[RGCache list:]` /
  `saveList:answer:` (folders and the archive, `Library/.../lists`).
- **1.14.1 (reactions, fixes):** the server's `apiReactions` puts us
  in a pill's faces as soon as TDLib says `is_chosen` (Telegram's
  `recent_sender_ids` lags seconds) and takes us out when not chosen;
  the app's instant change and `withPendingReactions` (30 s now, emoji
  compared with `sameEmoji`: U+FE0F ignored) put our face in
  (`putOurFace`, `ourFace` from `[RGAccounts currentMe]`, faces kept
  only while they cover the count, `facesFor:total:`) instead of
  dropping `who`; never in channels (`isChannelChat`, messages'
  `noFaces`, `facesFor:total:` takes the message). Back from comments,
  the post is rechecked (`rgCommentsPost`). The post atop comments
  (`root`) carries the channel post's reactions on its last item, and
  `reactChat` / `reactMsg`: the app's `react:` changes `rgRoot` (through
  `message:reacting:pic:on:`) and posts to the channel's `/react`; polls
  bring `rootReactions`, and a thread's version includes the channel's
  (`getMessagesVersion`). Comments with more than a page start from the
  first (`apiChatData`: `getHistoryAfter` the root, `CHAT_PAGE`: the
  app's n=100 + 1 was over TDLib's limit of 100, `hasNewer` ->
  `rgAround`, then `/newer` downward, live at the end). The chat list
  notes where each touch began (`shouldReceiveTouch:` on `rgHold`,
  `rgTouchAt`); `shouldHighlightRowAtIndexPath` / `willSelectRow...`
  light (`rgLitRow`) and select the row under it: after a peek iOS 6
  took the held row on the next tap. Logged out means only a login step
  from `/api/v1/state` (`isLoginState`): no answer or "wait" shows the
  kept chats and asks again (`retryStateLater`), and a 401 asks first
  (`sessionLost`). Search's compact rows have no
  `singleLineOffset` (it pushed g / y out of the 18 pt frame; now 22).
  Any position in translated text comes from the translated string's
  length (`Draft: `, `Forwarded from `), never a fixed number.
- **1.15.0 (locations, album photo replies; app):** `locationOf`
  (messageLocation / messageLiveLocation / messageVenue) and
  `apiLocation` in server.js: a location is a `photo` with `map` ({ lat,
  lon, title, address, live, until, mine }), `cached` so it always
  loads, and lines as its text (venue: bold title + address; a running
  live one: the bold "Live location" only, and `updated` / `until` /
  `period` on `map`: RGMessageCell draws the "updated ..." line
  (`rgLiveLine`, Telegram's LiveLocationUpdated words, `tickLive` every
  10 s while on screen) and `RGLiveRing` (minutes, or hours rounded up
  as "%ldh") beside it (`liveFrame` / `ringFrame`); moves aren't
  `edited`). `/map/:chat/:msg?ll=` takes the place from the
  message (`tg.mapFile`: `getMapThumbnailFile` 230 x 150 at scale 2,
  zoom 15) and `media.mapPicture` draws our pin (or a blue dot for a
  live one) with sharp; kept a year only when `ll` is current. POST
  `/api/v1/chat/:id/location` (lat, lon, accuracy, live 900 / 3600 /
  28800, reply_to, schedule: `tg.sendLocation`, a send, answers `sent`)
  and `/location/live` (msg + place, or stop=1: `tg.moveLiveLocation` =
  `editMessageLiveLocation`, an action; `done` when it can't move any
  more; our own limit -> 429). App: `RGLocation.m`
  (`RGLocationViewController`: MKMapView, a drawn pin once the user
  moves the map, `MKUserTrackingBarButtonItem`; `RGLiveLocation`:
  NSUserDefaults `RGLiveLocations` per account, CLLocationManager while
  any runs, a post per message at most every 30 s, in the background
  through `UIBackgroundModes` location; `resume` at launch and on an
  account switch; `RGOpenInMaps` = maps.apple.com); the paperclip's
  Location (`newLocation`), a map tap (`openMap:message:` ->
  `RGMapViewController`: the place's pin, rows Open in Maps (a sheet of
  Open in Maps / Open in Google Maps when `comgooglemaps://` opens,
  0.5 s after the tap; Apple's through `MKMapItem
  openInMapsWithLaunchOptions:`, then maps.apple.com, then `maps://`;
  `RGOpenChecked` counts an open as done only when the app resigns
  active within 1.5 s, else tries the next; all refused: `RGOpenFailed`'s
  alert with the link; when every open "succeeded" and nothing switched,
  it was the BrowserChooser jailbreak tweak, not Retrogram) and Stop Sharing Location for our running one;
  `showLiveEnded:` shows it ended at once). A live location is running
  only while `expires_in` > 0 (0 after a stop). The live line and ring
  are added to the cell after the bubble picture (else it hides them). `NSLocationUsageDescription`
  is localized in `Resources/<lang>.lproj/InfoPlist.strings` (UTF-16,
  Telegram's words). Albums: `mergeAlbums` sets `headId` (the caption's
  item, else the first) = the album itself: Reply from the menu goes to
  it, a swipe starting on another tile (`tileMessageAt:`) replies to
  that photo; `apiReply` gives `thumb` ({ mini, src, round, spoiler },
  from `mediaPreview`) and "Photo" / "Video" for an album item without
  a caption; RGMessageCell's quote shows it (`showQuoteThumb:`,
  `kQuoteThumb`), the strip too (`replyPhoto` / `showStripPhoto`), and
  `jumpTo:` lights one tile (`flashTile:`) unless it's the head.
  Holding a tile starts Select with that photo only (`rgDragTile`, kept
  while the slide stays on its row); Select's Reply (`rgSelectReply`,
  `selectedReplyTarget`: everything selected in one row; one photo of
  an album = that photo). Select's header: `rgSelectHead` (✕ +
  "%ld Selected", the left item; back button and title view hidden) and
  `rgSelectTools` (Save if `selectedSaveItems`, red Delete), the bottom
  bar Reply / Forward (`selectBarButton:icon:right:`, drawn
  `selectIcon:color:`).
- **1.16.0 (music, background; app):** music items carry `song`,
  `artist`, `cover` (`album_cover_thumbnail`, a /file link);
  `/api/v1/chat/:id/info/music` (`searchMessagesFilterAudio`, 100 a
  page; not on the website's info page; the app's Shared > Music rows,
  a tap plays). `RGMedia`: a song starting
  makes the chat's music the `playlist` (`takePlaylistFor:`, up to 3
  pages, oldest first, `playlistSeq` drops stale answers); `playNext` /
  `playPrevious` (music: the list, back to the start after 3 s; voice /
  notes: `finished` = the chat's chain, previous = the start);
  `preloadNext` fetches the next one while this plays; `remoteEvent:`
  from the app delegate's `remoteControlReceivedWithEvent:`;
  `updateNowPlaying` (MPNowPlayingInfoCenter: title, artist, the chat as
  album, time, rate, queue, the cover through `RGImages full:`).
  Background: `UIBackgroundModes` audio; a video message's layer lets go
  of its player in the background (`wentBackground`, else iOS pauses
  it) and takes it back (`cameBack`); between items in the background
  the session stays active and a background task (`beginGap`, `gapOver`
  after 25 s) covers fetching the next. `RGPlayerViewController`
  (RGPlayer.m) from the strip's tap on music (voice / notes still open
  the chat: `[RGNowPlaying showMessageOf:in:]`), keeping the last song
  (`rgLast`) while nothing plays.
- **1.16.1:** the info's `voice` list is
  `searchMessagesFilterVoiceAndVideoNote`; music marked MP3 / AAC is
  converted when ffprobe finds anything but one aac / mp3 stream
  (`audioNeedsConverting`), and the app plays what AVAudioPlayer refuses
  through AVPlayer (`viaPlayer`, no layer). The real cause of "This
  phone can't play it": the phone named the file by Telegram's type (an
  .m4a labelled audio/mpeg became audio.mp3; iOS's players go by the
  ending): `sniffAudio:` names it by its first bytes (`ftyp` = m4a,
  ID3 / an MPEG frame = mp3), `rightlyNamed:media:` renames kept ones,
  and the server's `headersFor` types audio by the file's ending. In the
  background a video message isn't hooked to `videoLayer` (iOS pauses a
  shown player there), and `startAudio:` starts the player again after
  0.4 / 1.2 s unless paused by hand (`userPaused`): iOS left the next
  one paused. Lock screen and headphones
  on iOS 6 need a first responder: `RGRemoteResponder` (a zero-sized
  view in the key window) becomes it in the background, or when nothing
  else is (`rgNoteFirst:` sent to nil finds the current one).
  `RGMediaStarted` -> the chat's `audioStarted:` fetches the next voice /
  video message while one plays. `RGSharedViewController`: voice / note
  rows play (`upNext` = the newer rows), `mediaChanged` keeps the blue;
  Select uses `[RGFormat selectIcon:color:]` / `selectBarButton:...` /
  `composeBarImage:` (moved there from the chat, + `eye` and `arrow`),
  ✕ + count left, Save / Delete / Show in Chat right (hidden when not
  usable, laid out from the right), Forward in the toolbar (its
  background the compose bar's while selecting). `RGSaver
  itemsWithFilesOf:` adds { file } (voice / music / files) copied by
  `copyFile:item:` into `saveFolderPath` (`RGSaveFolder`, as typed:
  relative to the app's home or absolute; default the app's Documents
  (a sideloaded app can't write /var/mobile/Documents), falling back to
  it when the folder set can't be written; Settings > Media > Save
  Files To, two buttons and no message (with three and a text, iOS 6
  put the box over the title), empty = default; `setSaveFolder:`
  checks it's writable); `UIFileSharingEnabled` for iTunes.
  Between two items the session is kept unless the app is active (a
  locked phone is *inactive*, not background: giving the session up
  there made the next `setActive:YES` fail with '!cat'). "Unread unmuted
  chats first" (`listChats`: unread and not `tg.isMuted`) is in
  Settings > Experimental (`RGExperimental`, 7 taps on the version line
  within 1.5 s of each other; `[RGTheme unreadFirst]` needs both).
  `RGTitleBox` (the chat's title view) lays its labels out at its own
  width: autoresizing lost their width once Select squeezed the box.
  The player opens at the top (no scrolling to the song) and draws two
  beamed notes when there's no cover. No title
  while selecting (an empty titleView); unselecting the last ends it.
- **1.16.2 (landscape, app):** Info.plist allows landscape; the app
  delegate's `application:supportedInterfaceOrientationsForWindow:`
  gives portrait unless the topmost presented screen (not being
  dismissed) is `RGPhotoViewer`, `RGGifViewer` or an
  `MPMoviePlayerViewController`. The photo viewer re-lays its strip and
  pages (`fitToView`: the scroll view's width + gap, labels, `fit` per
  page; `rgRotating` keeps `scrollViewDidScroll` from changing the
  photo; also from `viewDidLayoutSubviews` when opened sideways).
- **1.17.0 (the Replies chat):** `tg.isRepliesChat` (option
  `replies_bot_chat_id`, else 1271266957). Its messages are forwards
  whose `forward_info.source` is the comment (`tg.replySource`).
  `replyTargets` adds `'src:<id>'` -> { chatId, message } there
  (`addSources`, cached in `sourceCache`; `updateMessageInteractionInfo`
  on a cached comment updates it and bumps the Replies chat), and
  `apiMessage` takes reactions / `whoReacted` / `noFaces` from the
  comment and sets `viewReply`. `/react`, `/msg/:mid/reactions` and
  `/reactors` go through `tg.reactTarget` (the comment). `GET
  /api/v1/chat/:id/view/:mid` (`tg.replyPlace`: `getMessageThread` on
  the comment; the post from the thread's first message's
  `messageOriginChannel`) = { chat, thread, at }; the website's
  `/chat/:id/view/:mid` redirects there (`viewReplyBar`). `postBlock`
  gives it Mute / Unmute, `chatSubtitle` / `searchSubtitle` nothing
  ("bot" before); rows, the chat answer and the info carry `replies`
  and no photo. App: `[RGFormat avatarForTitle:...]` draws the
  `replies` icon (a stroked reply arrow on the Saved blue) for
  `sRepliesId` (@replies' id, or what `noteRepliesChat:` got from a
  row); the bookmark is wider with rounded top corners (also icons.js).
  `viewReply` shows the comments bar as "View in Chat"
  (`commentsOf` = 0), `viewReply:` pushes the thread with `openAt:`.
- **1.18.0 (managing groups and channels, part 1; app):** telegram.js
  `manageRights(chat)` (our admin status' rights; an owner has all;
  `delete` = `can_be_deleted_for_all_users`), `manageInfo` (fresh
  `getChat` / `getSupergroup(FullInfo)` / `getBasicGroupFullInfo`), and
  `saveChatInfo`, `setChatPicture`, `manageToggle` (history / protect /
  signatures / forum / joinRequests), `setReactionsAllowed` (all, some =
  `USUAL_REACTIONS`, none), `setAutoDelete` / `setSlowMode` (only
  Telegram's steps), `setPermissions` (only `chatPermissions` keys),
  `setPublicName` (`checkChatUsername` first), `revokeInviteLink`,
  `manageMembers` (admins / banned / recent / search; `canEdit`,
  `canRemove`), `manageMember` (remove = `banChatMember`, unban, admin,
  dismiss), `joinRequests` / `answerJoinRequest`, `deleteForAll`; each
  checks our rights and counts as an action. Routes
  `/api/v1/chat/:id/manage[/...]` (`manageChatFor`: groups and channels
  where we're an admin; `manageAction` answers the screen anew,
  `apiManage`); the picture's upload shares `receiveSquarePhoto` with the
  profile photo (CSRF checked in the form). The info has `canManage`.
  App: `RGManage.m` (`RGManageViewController` from the info's "...",
  `RGPermissionsViewController`, `RGManageMembersViewController` (admins,
  members with search, removed; Add Admin picks from members),
  `RGAdminRightsViewController`, `RGJoinRequestsViewController`,
  `RGManageTextViewController`, `RGReactionChoiceViewController`). The
  chat's `RGTitleBox` widens itself in `setFrame:` to the room between
  the bar's left and right items. This TDLib has no `custom_title` on
  admin statuses: titles are the member's `tag` (`setChatMemberTag`,
  `setMemberTag`), messages carry `sender_tag`; apiMessage's `senderTag`
  (`senderTag()`: an admin's title from `tg.adminTitles(chat)`
  (`getChatAdministrators`, kept 10 min, `updateChatMember` asks again),
  else "owner" / "admin", else `sender_tag`; RGMessageCell's `rgTag`).
  Basic groups give every admin all rights: `manageMember` with
  `upgrade` makes the supergroup first (`upgradeBasicGroupChatToSupergroupChat`,
  answers `{ chat }`; the app's `movedTo` opens it). Members carry
  `view` (admins: anyone may look, `rgReadOnly`). Some Reactions takes
  `chosen` out of `tg.reactionChoices()` (`updateActiveEmojiReactions`,
  else `USUAL_REACTIONS`). `servicePhoto` ({ src, mini }) on "changed the
  group photo" lines -> the service row's `photo` / `photoFrame`, a tap
  (`serviceTapped:`) opens `showPhotosOfChat:`.
- **1.18.1 (managing, part 2; app):** telegram.js `inviteLinks` /
  `saveInviteLink` / `inviteLinkAction` (revoke / delete / deleteAll) /
  `inviteLinkMembers`, `restrictMember` (`chatMemberStatusRestricted`,
  only keys of the group's permissions), `canTransfer` (ok / set / wait
  + retry) / `transferOwnership` (2-step password), `discussionChoices`
  / `setDiscussion` (a group unlinks through its channel),
  `upgradeGroup`, `adminLog` (`getChatEventLog`, 50 a page, `next` =
  the last event id; `eventLine` words every `chatEvent*` kind with
  Telegram's English Channel.AdminLog strings, so the tables take
  Telegram's translations). Routes `/api/v1/chat/:id/manage/links|link|
  link/action|link/members|restrict|transfer|discussion|upgrade|log`.
  `manageInfo` has `linked` and `log`; members carry `canRestrict`,
  `permissions` / `until` (role `restricted`) and `canTransfer`.
  A converted group's history: `upgradedFrom` (the supergroup's
  `upgraded_from_basic_group_id` -> the old chat) and `getHistory` /
  `getHistorySince` add the old chat's messages under the new one's
  (`isOldMessage`); apiMessage's `fromChat` marks them. Actions on them
  work: `chatForAction` swaps to the old chat when the route's message
  (`:mid`, `msg`, `ids`) is old (`tg.chatOfMessage`), `reactTarget` too,
  `replyOf` replies to the old chat's message (external reply),
  `replyTargets` / `apiReply` count the old chat as this one
  (`oldChatOf`), and `bumpMessages` on the old chat bumps the
  supergroup (`upgradedTo`). Tags on bubbles: `senderAdmin` -> a pill
  (`kTagPad`) in the name's color, others gray. `tg.sendLimits(chat)`
  (the group's permissions AND ours when restricted; none for admins)
  -> `limits` on chat answers and rows -> the app's `may:` (attach
  sheet, Send as Files, smiley, mic / camcorder: `recordsVideo`,
  `mayRecord`; `notAllowed:` = Telegram's Chat.SendNotAllowed*).
  The admin log route answers `messages` (oldest first: a service line
  with `serviceLinks` per event, then `apiMessage` of the event's message,
  an edit's `reply` = "Original message", or `detail` as a bubble from
  the actor); `RGAdminLogViewController` draws them with RGMessageCell. `senderTag` copes with titles not
  fetched yet (it threw, and the supergroup showed nothing). App
  (RGManage.m): `RGInviteLinksViewController`,
  `RGInviteLinkEditViewController`, `RGLinkMembersViewController`,
  `RGAdminLogViewController`, `RGRestrictViewController`,
  `RGDiscussionViewController`, `permissionKeys()`, `whenText()`;
  Transfer in `RGAdminRightsViewController` (a secure alert);
  RGInfoViewController's `RGAddCell` lays out the Add Members icon with
  the real text label (the font is nil before layout); the service
  photo is 128 pt.
- **1.18.2 (refactoring and checks; nothing changes for users):**
  `npm run check` (see "Checks"). server.js is split into
  `src/routes/*.js` (registered by server.js in the old order: Express
  matches routes in the order they were added), `src/routes/common.js`
  and `src/api.js`; a route file reaches what another defines only
  through common.js (the countries list is one object, `countries`, so
  no file assigns another's `let`). telegram.js's helpers that need no
  session went to `src/tgutil.js`. The app's chat screen is
  `RGChatViewController.m` (UIKit's and the protocols' methods, the
  public header's, loading and the table) plus categories, all declared
  in `RGChatViewController+Private.h`: a new method goes in its
  category's `@interface` there (or the class extension, for the main
  file), and a method of an adopted protocol or of the public header
  must stay in the main file (a category implementing one is an error).
  `RGJSON.h` (`RGStr`, `RGStrOrNil`, `RGArr`, `RGArrOrNil`, `RGDict`)
  replaces the written-out type checks and the six copies of `str()`;
  `RGAlert(title, message)` the plain OK alerts. Gone: the `ios3` class
  (every page is `ios6`), the header's `action` button and `footer`,
  the unused magnifier icon, `isTgs`, and app methods nothing called
  (Move Up / Down, three RGFormat pictures, `coverFor:`). Fixes the
  checks found: profile edits (name, bio, username, photo) now count as
  actions; two pairs of app.js variables shared a name across sections
  (`held` / `holdable` of the chat list's hold, `searchTimer` of the
  GIF search) and are now separate.
- **1.18.3 (fixes, glossy bubbles):** `tg.markRead` returns whether
  Telegram took the read (the read line reached the newest id within
  1.5 s, else the chat is opened, viewed again, 2.5 s; `readLineReaches`),
  and `/seen` answers 503 when not (404 was taken as done: a channel
  stayed unread on other devices); `tg.loadChat` (getChat when not
  loaded). The app's outbox retries a refused read 8 times
  (`readTries`), then drops it with its local count. `[RGMedia
  pauseForRecording]` (the recorder pauses instead of `stopAudio`;
  `quietIfIdle` also gives the session back while paused). API messages
  carry `can` (`canFlags` in api.js from `tg.loadProps` /
  `tg.propsOf`: getMessageProperties kept 30 s per message, dropped on
  its updates; letters r x f p e d D v s, `M` = ask `/msg/:mid`) and
  `isPinned`; the app's `quickProps:` makes the menu from them at once
  (stickers, GIFs and captions to edit still ask). `[RGTheme
  glossyBubbles]` (`RGGlossyBubbles`, Settings > Appearance): `glossBand`
  in RGFormat draws a highlight in the bubble's top cap and a shade in
  the bottom one (the stretched row stays plain), the tail continues the
  shade; texts over them are clear, not opaque (`+[RGMessageCell
  setBack:of:]`). An unheard voice row draws its unplayed part pale while
  it's the one playing (`restColor`: ours showed no progress). `RGDarkClear(field)` after `clearButtonMode` (a drawn ✕ as the
  `rightView` in the dark theme; search bars get it through
  `RGStyleSearchBar`).
- **1.19.0 (chat appearance, app):** `RGAppearance` (RGAppearance.m,
  NSUserDefaults `RGLook`: `light` / `dark` each { out, in, bg }, and
  `radius`, `text`, `noChatThemes` for both) is one immutable snapshot
  (`current()`, rebuilt on a change or a theme switch; `ident` names it:
  dark | bubble colors | accent | radius | text size). `RGSide(out, role,
  outLight, outDark, inLight, inDark)` gives a bubble color: the old
  `RGColor` defaults unless a color is set for that side, then made from
  it (`derived`: text black / light by lightness, accent from its hue,
  meta / pale / pill / edge blends). Use it for anything colored by
  the bubble (RGMessageCell, RGFormat's bubble and tail, RGMediaRow,
  RGPoll); RGTextView's links follow the text color. Rows hold their
  look: the chat's `rgRowsLook` (`reuseRows:` makes new rows in a new
  look), rowsCache keeps { rows, look }, and the pool is emptied when
  the chat's `look` changes. `textFont()` is per size; bubble pictures
  are `2 * radius + 8` x `2 * radius + 1`, stretched at the middle.
  Backgrounds: `RGBackdrop` (behind the chat's list in its root view,
  the scheduled / admin log tables' `backgroundView`; colors, a
  CAGradientLayer, or a picture, aspect fill; `dim` for a chat's own in
  dark), cells are clear unless `flatBackground` (then opaque in
  `RGChatBackground()`, which is now the average of a picture), and
  playing videos are masked (`maskCorners:`) instead of covered.
  Telegram's backgrounds: `src/backgrounds.js` draws any (`specOf`:
  wallpaper / pattern: TGV = gzipped SVG, sharp, the fill darkened under
  it, a negative intensity = black with the fill through it / fill:
  solid, linear, freeform = blurred SVG blobs) into a 640 x 1136 JPEG
  (`-t`: 200 x 300) named by the spec's hash, made once for everyone in
  `data/backgrounds/`; `tg.installedBackgrounds(dark)`, `tg.chatLook(chat)`
  ({ light, dark } of { bg, out, accent, dim } from `chat.theme` (emoji
  themes from `updateEmojiChatThemes`, gift themes) and `chat.background`
  (`updateChatBackground` / `updateChatTheme` bump the chat)),
  `tg.backgroundPicture` (keys seen this session, `bgSeen`); routes
  `/api/v1/backgrounds?dark=` and `/api/v1/background/:key[?thumb=1]`
  (api-look.js, a year's cache). Chat answers carry `look`; the chat
  VC's `rgLook` (from the kept answer in loadView, then answers) goes to
  `[RGAppearance useChatLook:]` in viewWillAppear, nil when it goes.
  The phone keeps pictures for good in Application Support/RGBackgrounds
  (shared by accounts, never cleared; also `list-light|dark.json`, and
  `photo-*.jpg` for photos, `-b` blurred with CIGaussianBlur; unused
  ones go: `dropUnusedPhotos`). Screens (RGAppearanceViewController.m):
  `RGAppearanceViewController` (Settings' Appearance row; `RGLookPreview`
  on top: made-up rows through RGMessageCell), `RGBubbleColorViewController`
  (presets + hue / saturation / brightness), `RGBackgroundViewController`
  (grid), `RGBackgroundPreviewController` (Set / Cancel, Blur). A theme
  switch restyles onto Appearance (`restyleShowing:`).
- **1.19.1:** the app color: `[RGTheme appColor]` (NSUserDefaults
  `RGAppColor`, `appColors`: Blue, Cyan, Green, Purple, Pink, Red,
  Orange, Graphite) and `RGTinted(rgb)`, which turns the app's blues
  (hue 192-230, saturation >= 0.45; in the dark theme also its
  blue-grays: 185-235, >= 0.15, so bars, rows and backgrounds take it)
  to the color's hue (graphite: gray);
  `RGColor`, `[RGFormat hex:]` and RGMessageCell's `rgb()` go through it,
  so Telegram's sender colors (`accentColor:`) don't. `RGThemeIndex` is
  theme + 2 x app color: static picture caches are `[RGThemeSlots]`
  arrays, and cache keys use RGThemeIndex, not `[RGTheme dark]`; the
  look's `ident` includes it. A change restyles (`restyleShowing:`).
  Patterns: `/api/v1/backgrounds` items carry `pattern` (the shape's
  unique id) and `intensity`; `GET /api/v1/background/:key/with?colors=
  rrggbb,...&intensity=` (`tg.patternKey`: the seen pattern over other
  colors, -100..100) answers { key }; the app's grid lists each shape
  once (Patterns) and `RGBackgroundPreviewController`'s `rgPattern` panel
  (swatches + an intensity slider, negative in the dark theme) asks for
  it; the chosen background keeps `pattern`. Reaction faces:
  `tg.fillReactors` (apiChatData) asks `getMessageAddedReactions` for the
  newest 6 messages whose small pills (under 4) list fewer recent senders
  than reactions (Telegram fills them in only once messages are viewed,
  and a peek views nothing), kept by the reactions' signature
  (`reactorsOf`), then bumps the chat; apiReactions uses them.
- **1.20.0 (custom emoji, shown; app):** `GET
  /api/v1/custom-emoji/:id?s=64|128|300[&m=anim]` (api-custom-emoji.js:
  the emoji's sticker from `tg.loadCustomEmoji` / `customEmojiSticker`
  (`getCustomEmojiStickers`, 200 a call, kept per session), drawn by
  `media.stickerImage` and copied into `data/custom-emoji/` once for
  everyone, a year's public cache; QUIET) and `/:id/set` ({ set }).
  `tg.replyTargets` preloads the messages' custom emoji (1.5 s at most:
  every page and batch goes through it). api.js: `customEmojiUrl`,
  `withCustomEmoji` (emoji ranges get [o, l, picture, 0, id, repaint],
  replacing plain ones under them; `needs_repainting` = drawn in the
  text's color), `customAnimoji` (a message of one custom emoji: the
  `animoji` with `loop` and `set`, also from a `messageAnimatedEmoji`
  whose sticker is a custom emoji (it played once as a plain one); the app's `withBigEmoji` doesn't make
  it `once`, so a tap opens the pack), reaction pills { custom, pic,
  count, chosen } (not tappable until 1.20.1), topics' `iconPic` (the
  app puts a stand-in "● " and its range before the name), folders'
  `emoji` (from the name's entities, kept by `updateChatFolders`;
  `RGEmojiLabel ranges` in the tab). App: RGTextView's range with an id
  is a link of kind `emoji` (-> `/set` -> `RGStickerPack`), `RGEmojiTint`
  fills a text-colored one (a transparency layer, source-in); RGImages
  gives custom emoji the emoji slots (`isEmojiURL`) and keeps them for
  good (`emoji-c` disk names); the pack's `emoji` (`stickerTypeCustomEmoji`)
  lays 6 a row (`layItemsIn`, smaller, with room), says Add / Remove N
  Emoji, and sends nothing. Fix: `mergeAlbums` gives a photo album its
  caption's `entities` and `emoji` (only file groups got them, so a
  caption on another item than the last lost its formatting and emoji),
  and sets `photo` / `headId` only when the item has one (nil crashed
  after sending an album).
- **1.20.1 (emoji picker, custom emoji sent; app):** `GET
  /api/v1/emoji/picker` (api-custom-emoji.js: `categories` from
  emoji.js `pickerGroups()` (unicode-emoji-json's groups, smileys and
  people together, only emoji with a picture name; titles through
  `tr()`), `premium`, `packs` = `tg.customEmojiPacks()`
  (`getInstalledStickerSets` stickerTypeCustomEmoji, each set's stickers
  kept 10 min in `customPacks`, their emoji noted in `customEmoji`),
  items { id, pic, emoji, repaint }). The panel has three parts
  (`rgParts`, buttons left of the tabs; `partOf(tab)`): Emoji (tabs
  `emoji-recent`, `emoji`, `emoji:<pack id>`), Stickers (`recent` + the
  packs; `kFixedTabs` before the draggable ones) and GIFs (no tabs); the
  shown part's tabs are `rgTabKeys` (tag - 100), `chooseTab:` keeps the
  tab per part (`RGStickerTab-<part>`) and clears a search across parts.
  An Emoji tab without a search is `RGEmojiPicker` (RGStickers.m:
  `showPart:` recent / regular / a pack id; a UITableView of title rows
  and rows of 8, `RGEmojiRowCell`: RGEmojiLabel for regular emoji,
  pictures for custom ones; Recently Used on the phone, `RGEmojiRecent`,
  24; kept as `emoji-picker` like the panel's lists, `keptPacks` makes
  the tabs, `onLoaded` redraws them; `search:` shows `GET
  /api/v1/emoji/search?q=` = { emoji, custom }: `tg.searchEmojis`
  (`searchEmojis`, the app's language + en) and emoji.js
  `searchEmojiNames` (English name words), mapped onto the picker's
  emoji; with Premium the packs' custom emoji whose `emoji` is among
  them); a pick goes to `onEmoji` -> `[RGComposeBox insertEmoji:custom:]`. The
  box keeps custom emoji as entities { t: emoji, o, l, id, pic } (never
  merged, dropped when changed inside, kept by Regular) and shows them and
  emoji iOS 6 can't draw (`picturesIn`: the same rule as messages) as
  image views over clear characters (`placePictures`: the carets on both
  sides (iOS 6 gave no `firstRectForRange` at the text's end), else
  `firstRectForRange`; after each `measureNow` and 0.15 s later);
  deleting part of a custom emoji deletes all of it
  (`shouldChangeTextInRange`). `parseFormat` takes `emoji` (an id) ->
  `textEntityTypeCustomEmoji`; `formatOf` gives them back (id, pic), and
  the menu's `quickProps` takes them from the message's emoji ranges.
  Messages still being sent get emoji ranges in the cell (`shownEmoji`).
  Reactions: custom pills are keyed `emoji: 'custom:<id>'` (`reactionKey`
  in telegram.js; faces and `fillReactors` too), `/react` and
  `setReaction` take that key, `reactionPic`; `/msg/:mid/reactions`
  adds the chat's custom ones and `anyCustom` (Premium, a chat allowing
  any: `availableCustom`), and the app's grid then adds the picker's packs
  (`withAnyCustom`, 150 at most). The panel opens while editing or
  forwarding (stickers then refuse). `listChats`' unread-first puts a muted
  chat with an unread mention or reaction among the unread. Fix: a chat
  opened at the unread line holds it at the top (`rgHoldLine`,
  `holdLine`: the row's y less the top inset, after every shown list,
  the older loader, `layoutForKeyboard` and 0.3 / 1 s after placing)
  until the user drags, `jumpTo:` or `scrollToBottom:`.
- **1.20.2 (animated emoji, Emoji Packs; app):** `[RGTheme
  animatedEmoji]` (`RGAnimatedEmoji`, off by default, Settings > Media;
  posts `RGAnimatedEmojiChanged`). `withEmoji` marks custom emoji that
  aren't text-colored `RGEmojiAnim` (their id); `drawEmojiIn` (messages'
  RGTextView, RGRichLabel rows, RGEmojiLabel) notes their boxes per view
  (`RGEmojiPlay`, an associated object) and `commitEmoji` (right after
  the draw) lays an animated UIImageView over each (`[RGImages
  emojiAnimation:]`: `/api/v1/custom-emoji/<id>?s=64&m=anim` at the
  screen's scale, 28 kept), at most `kMaxKinds` (24) different emoji and
  `kMaxPlaces` (60) in all (`playingKinds`, a counted set: the same
  emoji shares its frames); one playing isn't drawn still. Hosts call
  `+emojiHostMoved:` (didMoveToWindow: off screen they stop) and
  `+emojiTextChanged:`; freed room redraws hosts that wanted more, and
  stopping one that played redraws its host (its still was left out).
  Drafts carry formatting: POST `/draft` takes `entities` (parseFormat,
  offsets into the untrimmed text) -> `tg.setDraft(..., entities)`;
  `draftOf` gives `ft`, the app's chat answer `apiDraft` (+ `entities`,
  formatOf), the list's draft ranges custom emoji; the app's `saveDraft`
  key includes the entities' JSON, `applyDraft` uses `setText:entities:`.
  The box's emoji room is from the carets around it (at most one emoji
  glyph wide, `emojiGlyphWidth`), else by one caret, else
  `firstRectForRange`; `positionsByOffset` gives `first` / `last`
  positions per offset (a wrapped line has two at one offset, with no
  text between: counted as a character, every picture after a wrap sat
  one early); `placeLater` on showing, focusing and resizing. A change
  iOS announces counts only where it differs (autocorrect replaces a
  whole word, a glued custom emoji included, often by the same text).
  Emoji players use `animationImages` (frame 0 as `image`): an animated
  UIImage as `image` came back blank after leaving the screen; a still
  is left out only while its player `isAnimating`; `RGEmojiTick` (0.5 s,
  common modes, while any play) restarts stopped players of shown hosts
  (`isShown`: iOS 6's table hides rows that scrolled away). RGComposeBox:
  `normalize` clips to the box's current text, so the text goes in first
  (`setText:entities:`, `replaceRange:`), else emoji past the old end
  were cut to half or dropped; ranges snap to composed characters (`wholeCharacters`: a caret stays a caret; the composed range of an empty one is the next character, and an emoji put in before a line break replaced it); the
  text is attributed only with formatting (`hasFormat`: pictures are
  covers; attributed lines got a block's space under them; `baseAttributes` has a paragraph style without spacing). List
  previews get custom emoji ranges (`previewEmoji` in api.js: the
  message's custom emoji found in the folded preview by their stand-ins,
  `loadCustomEmoji` in the background; chat rows and topic rows). Emoji Packs =
  `RGStickerSetsViewController initEmoji:YES` (`/api/v1/stickers/tabs?type=emoji`
  and `/stickers/order?type=emoji`: `tg.stickerSets(emoji)` /
  `setStickerSetOrder(ids, emoji)`, covers as custom emoji pictures).
  The panel's Emoji part drags custom pack tabs too (`kFixedTabs` is 2
  there; `saveEmojiPackOrder`, `[RGEmojiPicker orderPacks:]` keeps the
  new order at once); `loadTabs` reloads the picker. Fix: the compose
  box's pictures sit on a cover in the field's color (`placePictures`):
  iOS 6 draws emoji in color, so the clear text color didn't hide a
  custom emoji's stand-in (Telegram's app hides it with a clear color
  too, which works with TextKit only). iOS 6's UITextView steps over
  whole characters (`positionFromPosition:offset:1` = an emoji) while
  its offsets don't match UTF-16, so `positionsByOffset` walks the text
  one position at a time (each step's `textInRange:` length) and maps
  UTF-16 offsets to positions; a picture's box is from the carets at
  both ends. Holding a custom emoji in the picker shows it big
  (`showPeek`, like stickers; the tap waits for the hold to fail).
- **1.20.3 (formatting in the lists; app):** api.js `previewFormat(ft,
  preview)` (bold / italic / underline / strike / code / spoiler moved
  onto the folded preview by `foldIndex`, the text found in the preview
  by its folded start; `previewSource(msg)` = the text or caption) ->
  rows' `format` { preview, draft } (chat rows, topic rows). The app's
  `formatSpans` (RGChatCell: fonts per character, then `rg:underline` /
  `rg:strike` / `rg:spoiler` spans, which `[RGTextView plain:...spans:]`
  takes) and `[RGTextView drawDecorIn:origin:]` (strike lines, spoilers
  always covered) in RGRichLabel; queued rows and search notes drop it.
  RGComposeBox `contentHeight`: with formatting, the caret at the text's
  end (iOS 6 gave attributed text a content size taller than the text
  after the first new line), used for the box's height and
  `clampOffset` / `settleOffset`.
- **1.21.0 (sending music and files, app):** uploads take `as_audio=1`
  (+ `title`, `artist`, `duration`, fields before the file): kind
  `audio`, kept byte for byte like a file (`outbox/<token>.d/<name>`),
  `processUpload` fills in the length / tags from ffprobe and the cover
  (the file's picture stream -> `-thumb.jpg`, at most 320 px; else the
  app's `cover` field, a base64 JPEG: iOS's M4A export leaves the tags
  and artwork out); sent as `inputMessageAudio` with an `inputAudio`
  (this TDLib wraps it like `inputDocument`; `inputContent`); songs
  group only with songs (`sendMedia`; `apart` works for them too). App:
  `RGFiles.m`: `RGMusicPicker` (MPMediaPickerController, `export:to:`
  = AVAssetExportSession AppleM4A with the asset's `commonMetadata`;
  no `MPMediaItemPropertyAssetURL` or protected = can't send),
  `RGFileBrowser` (the app's Documents, plus /var/mobile/Media and / when
  listable; ticks shared through the pushed screens, `RGFilePick`),
  `RGFiles` (`fileTile:` / `musicTile:` / `thumbOfImageFile:`, and
  `openFile:` from the app delegate's `application:openURL:...`, kept
  until `chatsShown:` (from `showChats`): RGForwardViewController titled
  "Send to...", then the chat's `addFiles:moving:`). Info.plist's
  `CFBundleDocumentTypes` (public.data / public.content, Alternate).
  Attachments: songs are `kind: audio` (`title`, `artist`, `fileName`;
  the strip says ♫ and the length; queued as a music row), browser files
  `kind: file` with `asFile` and `fixed` (never turned into photos;
  adding them turns attached photos into files); the outbox keeps
  `title` / `artist` / `fixed`; `may:` checks `music` for songs.
  The "..." shows only with a choice (`attachMoreChoices`). Telegram
  links: `tg.linkTarget(url)` (TDLib's `getInternalLinkType`: public
  chat, message (`getMessageLinkInfo`), invite (`checkChatInviteLink`,
  noted in `offeredInvites`), sticker set (`searchStickerSet`), else a
  web page) -> `GET /api/v1/link?url=` (a chat row + `msg`, `invite`,
  `set` or `url`), `POST /api/v1/link/join` (`tg.joinByInvite`: only
  offered links, an action; `requested` when it takes requests). App:
  `RGLinks` (RGFiles.m: `isTelegramLink:`, `open:in:`), used by message,
  info, scheduled and admin-log links; the `tg:` / `retrogram:` schemes
  (`CFBundleURLTypes`) come in through `[RGFiles openURL:]`, kept until
  the chats show. iOS 6 can't send other apps' http(s) t.me links here
  (Universal Links are iOS 9), nor put the app in Photos' share sheet
  (share extensions are iOS 8).
- **1.21.1 (previews on files):** `mediaFile` gives music `mini`
  (`album_cover_minithumbnail`) and documents `thumb` (a JPEG
  `document.thumbnail`) / `mini`; apiMessage media's `pic` ({ src, mini,
  cached }: `rowPicture`, the cover or the thumbnail) and `image` for a
  picture sent as a file (`isImageFile`: JPEG / PNG / GIF / WebP by type
  or name, at most 10 MB; `imageFileUrl` = `/media/<chat>/<msg>/image?u=`,
  files.js: `tg.downloadFile`, then `media.imagePicture`: sniffed, GIFs and
  JPEG / PNG up to 2560 px as they are, else an upright JPEG in
  `converted/<id>.image.jpg`; a year's cache with a matching `u`). App:
  RGMediaRow `rgPicture` under the icon (`showPicture`: a circle for
  songs, 7 pt corners for files, the mini first), the icons drawn on a
  dark veil (`iconImage:` key `veil`), a file that's here shows only its
  picture; a picture file's tap calls `onOpen` with no file at once, and
  `[RGPhotoViewer imageFileViewer:]` shows it (the chat's hold menu
  through `viewer:held:` with the message's id). Website: `.has-art` on
  `.player-btn` / `.doc-icon` (inline background, `:before` veil),
  `data-image` -> `Retro.viewer`. Shared Media's Music and Files rows
  have the same pictures (RGSharedViewController `pictureOf:round:cell:`,
  `roundNotes`, `[RGFiles fileTile:]` without one; picture files open in
  the viewer), the website's Files list too (`.shared-icon.has-art`,
  info.js's `data-image`).
- **1.21.2:** HEIC / HEIF pictures sent as files: `isImageFile` takes
  them, `media.imagePicture` sniffs the ftyp brand and `heifPicture`
  decodes in a worker (`src/heic-worker.js`, npm heic-decode = libheif as
  WebAssembly, LGPL; ~2 s for 12 MP, one at a time, 60 s cap: never on
  the main thread), then sharp. `/media/<chat>/<msg>/image?full=1`: the
  full size (JPEG / PNG as they are, others a JPEG at quality 92).
  App: `RGSaver` writes `full` items' bytes as they came (`[RGImages
  bytes:]`, `writeImageDataToSavedPhotosAlbum`; drawing them again
  re-encoded JPEGs) and `imageFile` items (the chat's viewer of a picture
  file: its held item carries the media) from the original file
  (`saveImageFile:media:`; HEIC / WebP through `?full=1`). The double tap
  (`rgDoubleTap`) gets no touches on UIControls and needs both taps
  within 12 pt (`_rgTapPoints`, `shouldReceiveTouch:`). Select picks a
  group's files one by one: RGMessageCell `pickableParts` (album tiles,
  or `mediaFrames` with `fileItems`, each's message from its `/media`
  url) behind `tileMessageAt:` and the small checks. Shared Media:
  `pictureOf:pic:round:cell:` + `playOn:` (a round play button on the
  cover / a note's preview, else plain); its rows' ticks are the chat's
  `checkImage:` as the `accessoryView`. The chat's Select saves through
  `itemsWithFilesOf:` (files into the save folder), which gives a
  picture file `{ imageFile }` (into the photos). `[RGImages full:]`
  decodes at the picture's own pixels (`fullPicture`: ImageIO's
  thumbnail for anything over 2048 px, then drawn at scale 1); with
  `render()` at the screen's scale a 2560 px picture file took ~80 MB and
  iOS killed the app (no crash report: a memory kill can't be caught).
  RGZoomPage zooms nothing without a picture. RGSaver: media waits match
  `RGMediaChanged` by key (the object is a new string each time) and
  load `byHand`; a refused copy retries in Documents; file failures say
  "Couldn't save it." (+ the reason), not the photos' hint. Saving a
  song with a cover asks `GET /media/<chat>/<msg>/song` (files.js:
  `media.songWithCover`, ffmpeg with streams copied, the cover read
  with `jpeg_pipe` added to the whitelist for that run only (`exec`'s
  `formats`): MP3 = ID3v2.3 APIC, M4A = `ipod` + `attached_pic`; in
  `converted/<id>.song.*`; else the file as it is), `copyOrSong:item:`.
  `addFiles:moving:` sends songs picked on their own (mp3 / m4a / aac,
  nothing else attached) as music: `addSongFile:moving:` (tags, length
  and artwork from AVURLAsset's `commonMetadata`; ID3 artwork is a
  dictionary with `data` on iOS 6); the server reads them from the file
  when missing (`processUpload`'s ffprobe, the picture stream).
- **1.22.0 (hashtags):** api.js gives hashtags and cashtags as `hashtag`
  entities (bot commands stay `tag`); `isTag` (tgutil.js: # or $ and
  1-64 characters without spaces / # / $ / @) and `tg.searchPublicTag`
  (`searchPublicMessagesByTag`, searchMessages' answer); `/api/v1/search`
  and the website's `/search` take `scope=public` with a tag (no chats).
  The website's hashtags link to `/chat/<id>/search?q=` (`formatText(ft,
  { tagBase })`, else `/search?q=`), and a tag's first page of results
  starts with `tagScopes` (This chat · All chats · Public posts). App:
  RGTextView's link kind `hashtag` -> `RGChatSearchViewController
  initWithChat:query:` (`rgScopes`, shown while the query `isTag`;
  `loadEverywhere:seq:` maps `/api/v1/search` rows to results with
  `chat`, opened with `openAt:`). Bot commands are `command` entities: the
  app's link kind `command` queues the text like a bot key (not without
  the box or while selecting); the website's `a.command[data-command]`
  is sent by app.js through the form's `onsubmit`, what's typed kept.
  Chat places go through `placeIn(c, key)` (telegram.js): a chat with
  an archive place is never in the main list (seen 2026-12-25: archived
  chats also had a main place and showed in All, while Telegram's apps
  kept them archived); `noteBoth` logs the first 5 such cases with the
  update that made them.
- **1.22.1:** `swapRows:` anchors on a visible message by its id
  (`uid` / `id`) when its row was made anew: only identical rows
  counted, and a chat opened at the unread line (everything on screen
  just seen, so changed) kept its offset while rows above changed and
  jumped. A forward's target goes over the source chat (`+[RGChatViewController
  stack:upTo:keep:then:]`; Change Recipient replaces the old target,
  Reply in Another Chat keeps the source). Reactions: no 40 cap
  (`fetchReactions`, 150), a chat allowing all falls back to
  `tg.reactionChoices()` (`updateActiveEmojiReactions`); `GET
  /api/v1/reactions/default` ({ emoji }, quiet) -> `[RGTheme
  updateDefaultReactions]` (on showing the chats and coming to the
  foreground, 10 min apart) into Library/RGReactions.json, kept for good:
  `quickReactionChoices` uses it, else the built-in 40; the menu asks a
  chat's list every time (a kept one was never asked again), and
  `[RGMessageMenu updateReactions:]` (also the open `RGReactionGrid`'s)
  lays it in place when it comes while the menu shows. The default list
  is { emoji, pic } (the server's `emojiUrl`: Telegram's 🤷‍♂ has no VS16,
  a picture name built from its codepoints didn't exist: "..."); the pack
  is also asked with VS16 after ♂ / ♀. A sent forward ends Select in the
  source chat under it (Sending's success path).
- **1.22.2 (smoother, app):** `RGPerf` (RGPerf.m, Settings >
  Experimental > Performance Log, `RGPerfLog`, kept across launches): a
  main run loop observer notes passes over 50 ms with the `RGPERF("name")`
  stages that ran in them (a scoped timer: `__attribute__((cleanup))`),
  and each stage's count / total / longest, main thread and background
  apart; each run is saved in Caches/perf when the app goes to the
  background, and Send posts them all to `POST /api/v1/perf` (api-account.js:
  60 KB, ASCII, kept in `data/perf/`, the newest 20; one a minute per
  session). Only stage names and times go in. Settings' switch adds / removes
  only the send row, after its action (reloading the section from the
  switch's own action froze iOS 6). Found with it: server refreshes call
  `showMessages:anchored:quiet:then:` (quiet: measured in the background
  even for a few rows); `[RGFormat dayNumber:]` is arithmetic on the local
  time (NSCalendar took most of `rowsOf`) and `dayLabel:` keeps each day's
  label per thread; photo tiles' minithumbnails come from `[RGImages
  mini:size:corners:done:]` (a serial queue; `cachedMini:`), blurred with
  vImage (Accelerate: a bitmap a sixth of the tile, three box passes,
  stretched at 1x; at the screen's scale on the main thread an album's row
  took 400 ms); `outboxChanged:` redraws at most every 0.5 s (upload
  progress rebuilt the list many times a second); `loadView` reads the
  kept answer once; RGCache prunes at most once a minute. iOS killed the
  app once for not resuming in time (`8badf00d`, 10 s of layout): rows
  then took up to 0.4 s each.
- **1.22.3 (bot menu, deleted messages):** `tg.mayHaveBots(chat)` ->
  chat answers' `bots`; `GET /api/v1/chat/:id/commands` (`tg.botCommands`:
  a bot's `bot_info` commands + `menu_button`, a group's `bot_commands`,
  `/cmd@bot` when several bots; kept 10 min in `botCommandCache`, dropped
  on full info updates). App (RGChatViewController+Mentions.m):
  `loadCommands`, `rgMenuButton` (`[RGFormat roundButtonWith:@"menu"]`,
  `layoutMenuButton` shifts the paperclip and box by `rgMenuShift`),
  `menuTapped` (a web app menu: an alert), "/" in `inputChanged` filters
  `rgCommands` into `rgSuggest`; `pickSuggestion:` sends a command through
  the outbox, `suggestHeld:` puts it in the box. `showsKeys` is NO while
  `rgKeyboard` > 0. Deleted messages: telegram.js's `client.invoke`
  wrapper notes `MESSAGE_ID_INVALID` on a request with `chat_id` +
  `message_id` (`noteGone`, `gone.json` in the session folder, 2000);
  `historyInvoke`, `messagesById` and `getMessage` leave them out;
  `failAction` answers the API `error: 'gone'`, and RGAPI posts
  `RGMessageGone` (the chat: `checkShown:YES` + a load). `checkShown:`
  (from `scrollQuiet`, 20 s apart) asks `/messages?ids=` for the rows on
  screen (`refreshIds:`). `swapRows:` pictures visible messages missing
  from the new rows and `vanish:wasAt:` fades them while the remaining
  cells slide from their old places (transforms reset after; only when
  the anchor survived and at most 12 go).
- **1.22.4 (message details):** RGTextView `layout:` gives `quoteEnd`
  (the block's bottom when the last line with something to see is
  quoted; `blankSet` = white space + invisible fillers, also trimmed from
  text ends) -> the time on its own line under it, in the text path and
  in `preparePhoto`'s caption path (captions are laid out there: that's
  where the bug was). apiMessage: `views` (channels and forwards from
  them), `sign` (`postSignature`), in Saved Messages `fwdDate` and `goTo`
  (`forwardSource`: the saved source, else the origin channel post). App
  `timeText`: `[RGFormat mediumDate:]` (MMMd(y) + "%@ at %@"), `kEyeRoom`
  spaces with `rgEye` laid where UIKit draws them; `rgGoTo` (`showGoTo:`,
  `messageCell:openReply:`), `rgSelectTint`. The website shows views
  (`viewCount`, `icons.eye`). `GET /api/v1/chat/:id?at=` (`apiChatData`'s
  `around`: `tg.historyAroundLoaded`, which fetches the message first;
  `/around` too) answers `around` + `hasNewer`; the app's first `load:`
  asks it when `rgOpenAt` isn't loaded; empty first answers are asked
  again at most 8 times (`rgEmptyTries`). `tg.unreadChatCount` counts
  forums by `listCounts` and loads a list's chats when Telegram's count
  (less read forums) is higher.
- An observer added in `init` must not be removed in `viewWillDisappear`
  (remove only the names `viewWillAppear` adds): the photo picker makes
  the chat disappear, and 1.4.3's upload percentages never came back.
- **Threads in general** (`threadOf` in server.js): `{ topic }` or
  `{ root }`, passed to every history call (`historyRequest` in
  telegram.js picks `getChatHistory` / `getForumTopicHistory` /
  `getMessageThreadHistory`), to `markRead` (the matching message source)
  and `sendText` (`topic_id`: `messageTopicForum` / `messageTopicThread`).
  The page carries it in `data-thread` and its form actions; `app.js` adds
  it to polls and older batches. Topics use their own read state for the
  unread line; closed topics are read-only (`tg.topicBlock`, unless you
  manage topics). No pinned banner in comments (topics have their own pins, 1.9.1); no @ button in comments.
- **Unread reactions** (0.9.5): like mentions. `unread_reaction_count`
  (`updateChatUnreadReactionCount` / `updateMessageUnreadReactions`) shows a
  red ♥ badge in the list (also when nothing else is unread) and a ♥ button
  in the chat (above @ when both show; `X-Reactions`), which steps through
  them (`/chat/:id/reaction`, `searchMessagesFilterUnreadReaction`,
  `readAllChatReactions` clears a stale count; `unreadOf` in telegram.js is
  shared with mentions). In a topic (1.0.0) both buttons show the topic's
  own counts (`unreadCounts` in server.js, from `getForumTopic`), search
  with `topic_id` and clear stale counts with `readAllForumTopic...`;
  `/seen` and the jumps carry `?topic=`; topic rows show the ♥ too.
  Comments have neither button. Messages with `unread_reactions` aren't marked
  read on load (`readableIds`) but once on screen (`data-mention`).
- **Scheduled messages** (0.9.5): holding Send (with something to send)
  opens In 1 hour / Tonight at 20:00 (before 19:00) / Tomorrow at 9:00 /
  Choose a time... (a "Send at" `datetime-local` row: iOS's picker; while
  it's open the send button / Go key schedules for it, there's no separate
  Schedule button, since 1.0.0); the time goes in
  the form's `schedule` field (unix seconds, a minute to a year ahead) and
  `sendText` / `sendMedia` send with `messageSchedulingStateSendAtDate`.
  Forwards can't be scheduled. "N scheduled messages" above the box
  (`X-Scheduled`, `tg.scheduledMessages` = `getChatScheduledMessages`)
  opens `/chat/:id/scheduled`: each message drawn as its bubble (dated by
  its send time: scheduled messages have date 0; albums kept together;
  `public/scheduled.js` shows the photos), with Send now
  (`editMessageSchedulingState` with null) and Delete under it; plain
  forms (`ids`: all of an album).
- **Send bar room and round buttons** (0.9.5): the space under the last
  message is measured from the send bar (`fitSpacer`: reply strip,
  attachments, scheduled link, time picker), and the round buttons stack
  up from the bar with no gaps (`placeButtons`: ↓, then @, then ♥).
  The list's @ and ♥ badges are 20 px circles. The ♥ badge holds a space
  like the text badges, with the heart as an SVG background (the ♥
  character could show as a red emoji on the red badge).
- **Chat row badges** (0.9.5, `badgeGroup` in views/chats.js, also topics):
  ♥, @ and the count (or the pin) are one group, absolutely placed at the
  row's right (`.chats .badges`, top 38 px), inline-blocks on one 20 px
  line, so they're always level and don't move with the preview; the
  preview gets `padding-right` as wide as the group. As separate floats
  beside the (-webkit-box) preview, iOS 6 put them at different heights.
- **Unread line:** on opening, if the first unread message is among the
  loaded ones, an "Unread messages" item goes before it and the page opens
  there. `data-unread` carries its position through polls and sends, so it
  stays put while the page is open.
- **Menu** (`views/menu.js`): the ☰ button in the chat list header opens a
  sidebar with your profile (`tg.me()`: photo, name, @username, phone), the
  version and Log out (and Lock with an instance password). Without
  JavaScript, ☰ links to the `/menu` page. The sidebar scrolls by itself
  (`overflow-y: auto`, `-webkit-overflow-scrolling: touch`); `app.js` keeps
  its scroll off the exact top/bottom on touchstart and cancels moves when
  there's nothing to scroll, so iOS 6 never passes the scroll on to the
  page. The version line is the last item in its flow (`.sidebar-inner`, an
  old-syntax flexbox with `min-height: 100%`), not fixed. Settings and profile editing go
  here in 0.6.0. There's no version footer any more.
- **Sessions** (`src/sessions.js`): a random `rg_sid` cookie per visitor.
  TDLib data lives in `data/sessions/<key>/`, where key = HMAC(server secret,
  sid), so folder names can't be turned back into cookies. The secret is
  created on first start in `data/secret.key`.
  - A TDLib client starts only when a visitor submits a phone number.
  - Idle clients close after `IDLE_MINUTES` and reopen from disk on the next
    request, with no new login.
  - At most `MAX_ACTIVE` clients run at once. Logged-in idle ones are evicted
    first, mid-login ones never; when all slots are busy, visitors get 503.
  - Unfinished logins are deleted after 1 hour. Sessions unused for
    `SESSION_TTL_DAYS` are logged out and deleted.
  - "Log out" and "Start over" end the Telegram session, delete the folder
    and issue a new sid. A session terminated from another device is deleted too.
- **Routes** get the visitor's client with `sessions.getClient(req.rgSession)`
  and must never reach another session's data.
- **CSRF:** every POST except `/unlock` needs the per-session `_csrf` field
  (`req.rgSession.csrf`, rendered with `csrfField()` from `src/views/html.js`).
- **Optional instance password:** if `APP_PASSWORD` is set, the whole instance
  is invite-only (`src/appAuth.js`); if it's empty, it's open to everyone.

## Native app (`ios/`)

A native UIKit app for iOS 6 (armv7, Objective-C with ARC, Theos on
Linux/WSL; setup in `ios/README.md`). It goes through the website's
releases again, in order (app 0.0.1 = login and the chat list), up to
1.1.x; after that the website only gets fixes. From 1.1.17 the app and
the website share one version number (`package.json`,
`ios/Resources/Info.plist` and `ios/control` all the same; before that the
app had its own, up to 0.9.8); a tag `app-vX.Y.Z` makes GitHub build and
publish the IPA (`.github/workflows/app-release.yml`).

- **API** (`/api/v1/...` in server.js): JSON for the app, on the same
  visitor sessions (the `rg_sid` cookie, kept by iOS's cookie storage) and
  CSRF token (`_csrf` in each POST's form body; `/api/v1/state` gives it)
  as the website. Errors are `{ error, message }` with a 4xx status
  (a bad token: 403 JSON, not the HTML page). Dates are unix seconds: the
  app formats them in the phone's own time zone.
  - `GET /api/v1/state`: `state` (phone / code / password / ready / wait),
    `csrf`, code details (`codeVia`, `canResend`), `hint`, `me`.
  - `POST /api/v1/login/phone|code|password|resend` (`value`), and
    `/api/v1/logout` (answers the new session's state).
  - `GET /api/v1/chats?n=&v=`: the main list (`apiChat`), 204 when the
    version didn't change.
  - `GET /api/v1/chat/:id?since=&v=` (`apiChatAnswer`): title, status,
    `block`, `hasOlder` and the newest `CHAT_PAGE` messages (`apiMessage`,
    oldest first), or all from `since` on (`LIVE_MAX`); marks them read
    like the page. `/older?before=` gives `OLDER_BATCH` more; `POST /send`
    (`text`, `since`) sends and answers like GET.
  - 1.1.13 (app 0.6.2): `GET /api/v1/settings` (`apiSettings`: names,
    editable username, bio, `bioMax`, `photos` [{ id, full }]); `POST
    /settings/profile` (checked like the page's form), `/settings/photo`
    (multipart, `_csrf` first like the page's upload, skipped by the
    global CSRF check; the app sends the square it cropped, the server
    makes it upright 640 x 640), `/settings/photo/delete`; `GET
    /api/v1/contacts`; `POST /api/v1/new/group` (`members` = comma-
    separated ids) and `/new/channel`, answering `{ chat, failed }`.
  - 1.1.14 (app 0.7.5): `/api/v1/chats?list=archive|folder=<id>`
    (rows' `pinned` is the list's; the answer has `folders` and, in All,
    `archive` = { count, unread, names }); `forum` on chat rows; the
    website's `/lists`, `/pin-chat`, `/pin-move`, `/archive`, `/folder`,
    `/seen`, `/members`, `/mention`, `/reaction` also under
    `/api/v1/chat/:id/` (action errors JSON there: `failAction`); GET /
    older / send take `?topic=` or `?thread=&from=&post=` (`threadOf`),
    answering `thread`, `root` (the post atop comments), `mentions`,
    `reactions`, `lastRead` (the unread line); messages carry `comments`
    (-1: none) and `unseen` (marked read once on screen, POST `/seen`);
    `/api/v1/chat/:id/topics?v=`, `/api/v1/chat/:id/comments/:post`
    (`{ chat, thread }`), `/api/v1/folders/:id|new?chat=` (name,
    chatIds, every chat), `POST /api/v1/folders/save` and
    `/folders/:id/delete`.
  - 1.1.16 (app 0.9.8): `POST /api/v1/chat/:id/upload` (multipart,
    `_csrf` first, skipped by the global check like the page's) answers
    `{ token, kind, status }`, `/upload/<token>/state` as the page's;
    send takes `media` (tokens; the text is the caption) and `schedule`;
    messages carry `reactions` ([{ emoji, pic, count, chosen }] or
    { other }) and `senderChat`; chat answers carry `draft` ({ text,
    replyTo }, not in threads) and `scheduled` (a count); `/react`,
    `/draft`, `/msg/:mid/reactions` ({ emoji, pic }), `/scheduled`
    (messages dated by their send time) and `/scheduled/:mid/send|delete`
    (`ids` limited to scheduled ones, answers `{ left }`), `/info` (a
    person's or a group's details, `memberList`), `/info/:type` (`items`,
    `next`; links carry `links`), `/info/contact`, `/contact/delete`,
    `/block`, `/share` (`{ chat }`), `canJoin` / `canLeave` (`tg.membership`)
    and `POST /api/v1/chat/:id/leave` (`tg.leaveGroup`: `tg.leaveChat`
    closes the open chat).
  - Emoji pictures from Telegram are trimmed of empty margins
    (`trimmedPng`, files `tg2-*`, URLs `?v=tg2`; old `tg-*` files are
    trimmed when Telegram can't be asked).
- **1.1.17 (stickers and GIFs):** `apiMessage` gives a drawable
  sticker as `sticker` { w, h (fit in 150), still, anim, emoji, set } and
  no text; the bar is paperclip | box | smiley | Send. `RGMessageCell`
  draws it without a bubble (`prepareSticker`:
  name / quote on a small bubble above, the time on a dark pill), a tap
  opens `RGStickerPack` (else the menu). `RGImages sticker:` keeps the
  transparency, `animation:` decodes a video sticker's GIF with ImageIO
  into an animated UIImage at 1x (3 kept: iOS 6 holds every frame). The
  smiley is the box's `rightView`; `RGStickerPanel` (RGStickers.m) sits
  in the keyboard's place (`rgStickersOpen` in `layoutForKeyboard`; the
  box's keyboard closes it; its own search box makes it short, over the
  keyboard: `searching`, set in `textFieldShouldBeginEditing`). API:
  `/api/v1/stickers/tabs`, `/list?tab=&q=&offset=&chat=` ({ sections:
  [{ title, edit, items }], next, empty }; items `apiSticker` / `apiGif`),
  `/pack?set=`, POST `/stickers/favorite|gif|pack` ({ ok }), and `POST
  /api/v1/chat/:id/sticker` answering like send; all through the
  session's `offered` like the website's. The tab is `RGStickerTab` in
  NSUserDefaults; a pack change posts `RGStickerSetsChanged`. One panel
  for all chats (`+shared`, new after a theme change); lists without a
  search are kept in memory and `Library/Caches/stickers/` and shown at
  once, then refreshed (redrawn only when the answer changed); pack
  covers, then the grid top-down, go first in RGImages' queue
  (`prioritize:`; it takes the newest first). My GIFs come 30 at a time
  (`offset`). GIF items carry `media` (`/api/v1/gif/<file id>/<unique
  id>`, served like `/media` from `offeredGif`), loaded by RGMedia and
  looped in view (`RGLoopView`, at most 4).
- **1.3.0 (offline sending):** new messages, replies, photos / videos
  and stickers / GIFs go through `RGOutbox` (a queue in
  `Library/Outbox/queue.json`, file names relative: the app's folder
  moves on updates), not straight from the chat. One request at a time,
  the first waiting item of each chat (later ones in a chat wait for it).
  A status 0 / 5xx / 401 / 403 / 409 / 429 (or a non-JSON 2xx) means
  "try again" (2 s doubling to 30 s, sooner when SCNetworkReachability
  says the server's host is reachable, and on becoming active); other
  4xx mark the item `failed` ("Not sent !", tap: Try Again / Delete).
  Each POST carries `client_id` (the item's uid): the server's
  `sendOnce` (per session, 300 kept) answers a repeat without sending
  again. A missing upload token answers `{ error: 'expired' }` and the
  outbox uploads again (at most twice; tokens older than 20 h too).
  Uploads moved into the outbox as well (`upload:chat:`, state
  preparing / uploading / waiting / processing / ready / error + `hard`),
  posting `RGAttachmentChanged`; picked files are written straight into
  `Library/Outbox` (`prepared:`), unreferenced ones there go after an
  hour. While there's work the outbox holds a background task. The chat
  shows `pendingIn:thread:` at the end of every list (`withQueued:`,
  rows keyed by `uid`; photos through `RGImages useLocal:` on
  `rg-local://<uid>/<i>` URLs, stickers from the panel's `_item`), skips
  polls while the outbox sends there (`isSendingIn:`), and applies the
  send's answer on `RGOutboxSent`. Edits, forwards and scheduled
  messages still go straight to `/send`. `showLogin:` clears the queue,
  except when it's shown only because the server couldn't be reached.
  1.3.1: the API's send answers `sent` (the photos' / videos' message
  ids: `waitForSent` resolves with the real id, `sendMedia` returns them
  in order); the outbox keeps their files (`sentFiles`, in queue.json)
  until `useSentFiles:chat:` (every chat answer) finds the messages with
  `?u=` links and copies them into the image / media cache, where they
  stay until the user clears it (never deleted by age: the user's
  choice). Clear Cache counts and clears the waiting ones too (photos
  with Images, videos with Other media: `sentFilePaths` /
  `clearSentFiles:`). Uploads report progress (`RGAPI
  upload:...progress:`, a delegate NSURLConnection in the common modes),
  shown as the waiting bubble's `label` (RGPhotoTile shows a label
  without `media` too). The chat list lays each chat's newest waiting
  message over its row (`withQueued:` in `withArchiveRow:`, the server's
  row kept in `server`, a clock / red ! instead of ticks) and places it by
  its time among the unpinned. Its title is "Updating..." (after 0.4 s)
  while a load runs on stale data (launch, foreground, after a failure),
  "Waiting for network..." after a status 0, as a titleView (the title
  stays "Chats": it's the chat's Back button).
- **1.1.18 (app fixes):** a downloaded GIF in a chat plays whenever it's
  in view (not only with auto-download), and a stopped inline player posts
  `RGInlineFreed` so a waiting one starts (3 at a time). Media just sent
  from the phone: each attachment keeps its file (`local`, a video's
  `preview` frame, in tmp); `sendAt:` records them (`rgSentLocal`) and
  `matchSent:` (every answer, 10 minutes at most) gives our newest photo
  messages that weren't there before the files in order, through
  `RGImages useLocal:forURL:` (memory, and a disk copy once the link has
  `?u=`) and `RGMedia useLocal:for:`. A video message's ring is dragged
  with the chat's `rgRingPan` (the table's scrolling waits on it, like the
  swipe; the tile's own touches were taken for scrolling); the ring
  follows the finger and RGMedia seeks one at a time (`rgSeekWanted`, 0.1 s
  tolerance). Playing videos (GIFs, video messages) aren't masked any
  more: `cornerCover` lays a still picture in `aroundColor` (the bubble's,
  or the chat's for a bare circle) over their corners; the player sits in
  a plain `masksToBounds` layer (`clippedPlayerLayer`, 1.2.0), and the
  cover paints the chat's background (`backColor`) beyond the bubble's
  wider curve (the tile's shape grown by the 3 pt rim), else the tile's
  square tip showed in the bubble's color; else a tall
  GIF cropped to 300 pt played over the rows around it. Tiles start
  players only while the list is still (`startWhenStill`: a perform in
  `NSDefaultRunLoopMode`, which doesn't run while scrolling) and load a
  GIF's tracks asynchronously (`rgStarting`); `RGMedia fileFor:` caches
  misses (`absent`). A video message with only reactions is bare too
  (pills under the circle). Clear Cache is `RGStorageViewController`
  (a ring per kind, ticks, Clear Selected; RGCache's chats stay):
  `RGImages usage` / `clearImages:stickers:` (sticker files by their
  `_m_still_s_` / `_m_anim_s_` names), `RGMedia usage` / `clearKinds:`
  (a `.kind` file in each media folder; without one, `_as_video` = GIF,
  else other). `clearKept` (everything, also RGCache) is for a server
  change: Settings > Advanced > Server (logs out, clears,
  `showLogin:nil`). A chat whose unread line is older than the first
  answer's messages loads `/around?at=<lastRead>` (`rgAroundUnread`) and
  opens at the line. `swapRows:` anchors on the first visible row that's
  also in the new rows (dividers and date lines match by kind and text:
  they're made anew). The menu and Settings show one version (the app's).
  Emoji pictures (`-emoji-` files) are never cleared. The viewer extends
  an end with `/media?at=<end>&dir=older|newer` (`searchChatPhotos`'s
  `dir`), and an end is done only when that brings nothing new.
- **App 0.9.8:** the camera button (1.1.17: merged into the paperclip's
  Take Photo or Video / Choose Existing sheet, `kAttachSheet`;
  UIImagePickerController, videos at 640 x 480) and the paperclip
  (`chooseExisting`: `RGAssetPicker`, AssetsLibrary:
  iOS 6's picker takes one item; it opens on the Camera Roll, ticks up to
  10, the library is one shared `ALAssetsLibrary` so assets stay valid)
  put picks in `rgAttachments` (a row over the box, `layoutBarParts`
  stacks scheduled link / strip / attachments). They're prepared one at a
  time on a serial queue (photos redrawn upright, at most 2048 px; library
  videos exported to 640 x 480 MP4 in tmp, deleted after the upload) and
  uploaded; videos polled until ready. The message menu is
  `RGMessageMenu` (RGPickers.m: iOS 6's sheet look redrawn, `glossImage`;
  the first 6 reactions, > opens `RGReactionGrid`; actions, Cancel): iOS 6's
  UIActionSheet with many buttons becomes a scrolling list that hits the
  wrong button. Only Delete's second step is still a UIActionSheet.
  `RGInfoViewController` keeps actions under "..." (`menuActions`, a
  plain picture like the list's ☰); Join / Leave come from
  `tg.membership` (asks `getSupergroup` / `getBasicGroup` when no update
  said; an owner gets neither). Holding Send
  (`sendHeld:`) schedules (`RGTimePicker` for a chosen time; `rgHeldSend`
  keeps the end of the hold from sending); `RGScheduledViewController`.
  Drafts: `applyDraft:` once from the server's first answer, `saveDraft`
  2 s after typing, on leaving and in the background (`rgDraftSaved`
  avoids repeats; after sending it saves again, so the draft typed before
  goes: Telegram kept it). `RGInfoViewController` (title / picture tap,
  `openSender:from:` for a sender) and `RGSharedViewController`.
  Reactions: pills in `RGMessageCell` (`pillFrames`, the time goes with
  the pills), shown at once on a tap (`react:message:on:`). `RGImages`
  keeps `/emoji/...?v=` pictures on disk too. `RGScheduledViewController`
  draws `RGMessageCell` bubbles (`mergeAlbums:` is a class method now). The reply trail is `rgTrail` (cleared when the user
  scrolls to the bottom). `openAt:` on an open chat jumps there.
- **App 0.7.5:** `RGChatListViewController` has the folder tabs (under
  the search bar, `rgList` = the API's query), the Archived Chats row
  (`withArchiveRow`, not kept in RGCache; hidden per phone,
  `RGArchiveHidden`, then in the sidebar) and the hold sheet
  (`/lists`). `initArchive:` is the archive's screen. Forums open
  `RGTopicsViewController` (`[RGChatViewController screenFor:]`); a
  topic or comments is `initWithChat:thread:` (every request names the
  thread, nothing kept on disk). Chat rows: `divider` (Unread messages /
  Comments), `commentsFrame` ("N comments", `commentsId` in albums).
  The @ / ♥ buttons stack over ↓ (`placeButtons`); `markSeen` posts
  visible `unseen` ids. Pull to refresh is UIRefreshControl again.
  The search bar and tabs are `rgHeaderBox`, floating over the list
  (an empty `tableHeaderView` of its height under it; `placeHeader`
  hides it while scrolling down, shows it on any move up). The folder
  editor's chats are a short inner table (`rgPicker`, the website's
  picker). `lastRead` is read before the answer marks anything read
  (afterwards the count was 0). `RGAPI` accepts JSON arrays too
  (`/members`). The opening loader goes only once the rows show.
  Chat rows carry `lastRead` (1.1.14): the chat is placed from its kept
  answer before it shows (kept messages that end before the line: the
  loader instead), and `openAt` likewise, behind the loader until
  `jumpTo:animated:` finds the message. Search rows carry `match`
  (bold in RGChatCell's preview).
  A message that isn't loaded is reached with `/api/v1/chat/:id/around?at=`
  (`loadAround`; paging older batches timed out): `rgAround` while the
  page doesn't reach the newest (no polls; `/newer?after=` while
  scrolling down, then live; ↓ = `goLatest`).
  `swapRows:` keeps the first row on screen where it is when rows come
  or go above it (a 30-message preload placed at the unread line, then
  the answer's 70 older ones on top, left the chat far above the line);
  older batches rely on it too.
- **App 0.6.2:** `RGTheme` keeps the per-phone settings (dark theme,
  auto-download) and `RGColor(light, dark)` gives a theme's color (the
  same object each time, thread-safe: text is measured in the
  background). Static caches of drawn pictures are kept per theme
  (`RGThemeIndex`). A theme change rebuilds the screens
  (`RGAppDelegate restyle`, back on Settings) and drops the rows kept in
  memory (their text holds the old colors). Grouped tables use
  `RGStyleGrouped...` (iOS 6's own look in light). The dark message box
  is a drawn picture (iOS 6 draws a rounded field white) with the dark
  keyboard. Screens: `RGSettingsViewController`,
  `RGProfileViewController` (UIImagePickerController with
  `allowsEditing` = iOS's Move and Scale; `RGAPI upload:` multipart;
  the gallery is `RGPhotoViewer initWithItems:` with `onHold`),
  `RGCreateViewController` (group or channel). The sidebar has New
  Group / New Channel / Settings, and its profile opens Settings.
  Grouped tables draw their own section titles (`RGGroupTitleView`):
  iOS's title views ignored restyling in places, and resizing their
  label made it wrap over the next row. Quotes in RGTextView are one
  block per run of quoted lines (tinted background, 3 pt bar,
  `quoteColor` = the message's accent), and a text's width comes from
  its lines with their indents (the suggested size left a quote's indent
  out and cut letters). `RGImages` keeps a file on disk only when the
  answer has a `max-age` (`keepable`): the server sends `no-store` (and
  since 1.1.13 a 404) when `?u=` doesn't match the file, and a stale
  link once saved another person's photo under a message picture's
  name (the folder is now `images2`; the old one is deleted). (0.6.2's
  own pull-to-refresh loader was dropped in 0.7.5 at the user's choice.)
- App screens: `RGChatListViewController`, `RGChatViewController`
  (bubbles in `RGMessageCell`, rows measured once and cached; polls every
  2 s, not while scrolling; older messages near the top, keeping the
  offset; the send bar follows the keyboard, which stays open after
  sending; 0.1.1: a sent message shows at once with a clock, and a round
  ↓ button shows when not at the bottom; 0.2.0: the website's iOS 6 look,
  drawn in code in `RGFormat`; 0.2.1: letter circles for senders in groups
  and in the header, from `senderColor` / `color` / `saved` in the API;
  0.3.0: profile photos and photos via `/file` links in the API (`photo`,
  `senderPhoto`, a message's `photo` = { w, h, mini, src, full, cached }),
  fetched by `RGImages`: at most 3 at a time, drawn off the main thread at
  their shown size and already clipped (no `masksToBounds` on rows), kept
  in memory and on disk (`Library/Caches/images`, only `?u=` links);
  `RGPhotoViewer` is the full-screen viewer; 0.3.1: albums, `album` in
  the API, merged into one row by `mergeAlbums`, laid out by `albumGrid`
  (the website's `albumBlock`), each tile an `RGPhotoTile`; 0.3.3:
  `RGPhotoViewer` pages (`RGZoomPage`) through `/api/v1/chat/:id/media`,
  the website's JSON, keeping only the shown photo's neighbours, and full
  pictures in their own small cache; list rows get `thumb`; 0.4.1:
  `reply` quotes and `pinned` in the API, `/api/v1/chat/:id/msg/:mid`,
  `/delete`, `/pin` (the website's routes under a second path), send
  with `reply_to` / `edit` / `fwd_from` + `fwd_ids`, and
  `/api/v1/forward-targets`; in the app the strip over the box
  (`rgMode`), `UIActionSheet` menus (plus Copy), swipe to reply (a pan
  the table's scrolling waits on), `jumpTo:` loading older batches until
  the message is there, and `RGForwardViewController`; 0.5.5:
  `/api/v1/search`, `/api/v1/resolve/:name`, `/api/v1/user/:id`,
  `/join`, `/mute`, `entities` on messages (`apiEntities`: { t, o, l,
  u?, user? }) and `join` / `mute` / `muted` on chats; in the app the
  text is `RGTextView` (CoreText: iOS 6 labels can't hit-test a tap, so
  links and spoilers need it, and measuring uses it too), search is a
  `UISearchDisplayController` (a status row: Searching... / No results /
  an error to retry), the menu `RGSidebar` (the website's sidebar, sliding
  in from the left); a chat with nothing kept shows the background with
  an `RGLoader` in `RGLoaderBusy` (ring, no ✕) until its first answer
  (0.5.5's placeholder bubbles were dropped), and the same loader is the
  table header while there are older messages (`showOlderLoader`); a photo without a caption has no tail; `RGCache` keeps the chat
  list and each chat's last answer (newest 75, last 60 chats) on disk in
  `Library/Caches/data`: the app opens on them at once, also offline
  (launch shows the kept list and asks the state in the background), and
  the last 8 chats keep their measured rows in memory (`rowsCache`).
  Measuring text is CoreText (`[RGTextView layout:width:]`, the frame
  kept in the row and drawn as is): refreshes reuse rows of unchanged
  messages (`reuseRows:`), else every poll re-measured every message and
  scrolling lagged. RGTextView's `gestureRecognizerShouldBegin:` only
  judges its own tap (UIKit asks the touched view about its parents'
  gestures too, which blocked scrolling over text). List badges are
  as in 0.4.1 (a picture version was tried in 0.5.5 and dropped). 0.5.6:
  `/api/v1/preload?ids=` (newest 30 of up to 15 chats, `apiChatData`
  with peek: nothing marked read), which the list calls for the top 15
  and pinned chats whose `lastId` isn't the kept one (`RGCache
  newestId:`); list rows carry `block` / `join` / `mute`, so the bar is
  right before the first answer; `?n=` (100) on the chat and its older
  batches, the next batch when 25 rows are left above; answers are
  parsed off the main thread (RGAPI) and rows measured in the background
  (`showMessages:anchored:then:`; fonts and the time formatter are
  thread-safe for it); refreshes ask `since` the 100th newest only and
  `merge:` keeps the older loaded ones (the server's LIVE_MAX cut them,
  so jumps to old messages never arrived). 0.5.7: new rows go in without
  `reloadData` (`swapRows:` / `swapChats:`: unchanged rows at the top
  and bottom stay, the part between is deleted and inserted with no
  animation, changed visible chat rows are redrawn in place). Row
  changes wait until the list hasn't moved for 150 ms (`isMoving`:
  `rgScrolling`, set in `scrollViewDidScroll` and cleared by a 150 ms
  `scrollQuiet` in the common run loop modes, or `isDecelerating`;
  `whenSettled:` / `rgPendingList`): iOS 6 clears `isDecelerating` while
  the slow end of the coasting is still on screen, and changing rows
  then jittered. Coasting into the top with rows waiting stops the
  scroll there and puts them in (no wait for the bounce). The text's
  background color is set only when it changes (setting it redraws the
  text), and RGTextView draws with `drawsAsynchronously`. In groups a
  message's text is measured for the narrower bubble beside the sender's
  picture (its opaque white box stuck out otherwise). An image download that fails for want of a
  connection keeps its waiters and is retried every 3 s (`offline` in
  `RGImageFetch`), so the loader turns until the phone is online. `RGLoader` is
  the shared media loader (arrow; ring + ✕ while loading; a UIButton, so
  on iOS 6 its tap doesn't also fire the tap gesture under it):
  `onStart` / `onCancel`, `RGImages cancel:` stops a download (queued or
  running), and a cancelled photo doesn't start again by itself
  (`cancelledPhotos`). Viewer items carry `mini` / `src` for a blurry,
  then sharper, preview. API JSON strings never hold a lone UTF-16
  surrogate (`json replacer` -> U+FFFD): NSJSONSerialization rejects the
  whole answer, which broke search on a snippet cut inside an emoji. Properties use an `rg` prefix: UIKit's view controllers have
  private methods with plain names (`state`...), and overriding one broke
  the login screen in 0.0.1.
- **App 0.8.1** (server 1.1.15): messages carry `media` (`playable` in
  apiMessage: kind, `/media/<chat>/<msg>`, ready, size, duration, name,
  title, ext); a video / GIF / video message's `photo` is its preview tile
  with `media` and `label` (GIF / 0:15). `RGMedia` loads one onto the
  phone (`/state` polled, then the file into `Library/Caches/media/`,
  3 days; progress covers both; GIFs with `?as=video`, an MP4 the server
  makes like a video), plays voice / music (AVAudioPlayer, one at a
  time; `RGMediaFinished` -> the chat plays the next voice), and
  `autoLoad:` follows Settings within the website's limits (a ✕ stops it
  for good). `RGMediaRow` is voice / music / file in the bubble (a
  UIButton); `RGPhotoTile` plays: videos and notes open
  MPMoviePlayerViewController, GIFs and video messages loop in place
  (AVPlayerLayer, at most 3, silent via an audio mix: no `muted` on iOS
  6); a tap on a playing GIF opens `RGGifViewer`. 0.8.2: a video message
  with sound plays in RGMedia's own AVPlayer (`videoPlayer`, so it goes
  on off screen and chains with voice: `RGMediaFinished` -> the next
  voice or video message); the circle shows it while in view
  (`soundOn:` with `videoPlayerFor:`, a `CAShapeLayer` ring from the top,
  clockwise, `RGRingControl` to drag along it). Dropping the silencing
  audio mix mid-playback doesn't bring the sound back on iOS 6 (0.8.1's
  silent notes). Voice rows draw `waveform` (server: 5-bit values
  decoded, `voiceWaveform`) in `RGSeekView`; music gets a line while
  playing. Drag areas are UIControls (a table doesn't take their touches
  for scrolling) and answer `rgTakesDrags`, which the swipe to reply
  respects. Files open with
  UIDocumentInteractionController. A lone video message is a bare circle
  (`bare`). The viewer's hold menu: `viewer:held:image:` (sheet tags 81 /
  82). Message menu: Save Photo / Video / N Media
  (`saveItems:` / `saveAll:`, one at a time, videos loaded first) and
  Open In.... `RGMediaRow` must stay above the bubble picture (added
  before it, the bubble hid it).
- **No `sizeWithFont:` in row measuring** (`RGMessageCell prepare:`,
  anything it calls): rows are measured in the background, and on iOS 6
  UIKit's string measuring goes through WebKit's fonts, which crashed
  there (`WebCore::Font`, opening a topic in 1.2.0). Use CoreText
  (`widthOf` / `sizeOf` in RGMessageCell.m, `RGTextView layout:`).
  CoreText doesn't know the system font's private name
  (`.HelveticaNeueUI-Bold`): `ctFontFor` maps it to Helvetica Neue, else
  it measured a narrower font and labels ended in "...".
- **Stretchable images: `stretchableImageWithLeftCapWidth:topCapHeight:`
  only, never `resizableImageWithCapInsets:`** (it tiles, and iOS 6
  over-releases its pre-tiled cache, `_UIImageViewPretiledImageCacheKey`,
  when image views are resized: that crashed the chat after sending and
  while loading older messages in app 0.1.0/0.1.1).
- The app icon is the user's design, `ios/tools/icon.png`; `node
  ios/tools/make-icons.js` makes `ios/Resources/Icon*.png` from it (1.4.0).
- Crash reports (`RGCrash`, app 0.1.1): a crash writes the call stack to
  `Library/Caches/crash.txt`; the next launch offers to send it
  (`POST /api/v1/crash`, printed in the server log). Decode the
  `Retrogram + <offset>` frames with `llvm-symbolizer` on the build's
  dSYM at `0x4000 + offset`. Building with `-DRG_ZOMBIES` (test builds
  only) turns on zombies and puts their message in the report.
- The SDK's stubs lack 32-bit-only functions (`objc_msgSend_stret`,
  compiler-rt's 64-bit math): `ios/tools/patch-sdk.py` adds them back.
  Only use APIs iOS 6 has (no NSURLSession, UIAlertController,
  `containsString:`...).

## Target devices

**iOS 6 (iPhone 4S, Safari 6) is the target.** Make everything work and look
good there. iOS 3 support is paused (2026-12-01) and its code is gone
(1.18.2: the `ios3` class, its styles and its "Latest" header button), so
don't spend effort on iOS 3 workarounds unless that decision changes.

- `src/platform.js` puts `ios6` on every page's `<html>` (it used to pick
  `ios3` for iPhone OS 2–4).
- New styles can go straight under `.ios6`, or into the base styles if they
  work on Safari 6.

## Hard rules for the browser side (`public/`, view markup)

**JavaScript is ES5** (Safari 6):
- allowed: `forEach/map/filter/indexOf`, `Object.keys`, `bind`, `trim`,
  `JSON`, `classList` (but not `toggle`'s second argument), `dataset`,
  `addEventListener`
- not available, so don't use: `let`/`const`, arrow functions, classes,
  template literals, destructuring, default parameters, spread, Promises,
  `fetch` (use `XMLHttpRequest`)
- no build step and no frameworks: what is in `public/` is what ships
- `public/app.js` mixes ES3-style code and ES5 (`forEach`, `classList`,
  `addEventListener`); both are fine

**Shared scripts:** `public/viewer.js` is the full-screen photo viewer
(`Retro.viewer`: zoom, swipe, "N of total", hold menu) and the action sheet
(`Retro.sheet`), used by the chat page (`app.js`) and the profile photo
pages (`profile.js`). Load it before them.

**CSS for Safari 6:**
- flexbox only in the old syntax (`display: -webkit-box`, `-webkit-box-flex`);
  no `display: flex`
- gradients, transforms, transitions and animations with the `-webkit-` prefix
- `position: fixed` works, but is unpredictable while the keyboard is open:
  `app.js` adds `typing` to `<html>` while the message box has focus, and
  fixed bars must be unfixed under `.typing`
- the page itself scrolls: on iOS 6 the address bar only shows at the top
  of the page. An inner scrolling box is fine only where nothing follows it
  that the user would have to reach: otherwise they "stumble" onto it while
  scrolling the page and can't get further down. Where it saves scrolling
  a mile down and back (pickers with the buttons above them, the sidebar,
  long action sheets), it's the better choice. Inner boxes use
  `-webkit-overflow-scrolling: touch` and the edge trick (never exactly at
  the top/bottom on touchstart) so the page doesn't scroll along.

**Performance (iPhone 4S):**
- Pages and fragments are gzipped by `send()` in `src/routes/common.js`.
- Avoid paint-heavy styles on things that repeat (bubbles, avatars, list
  rows): no blurred `box-shadow` or gradients there (bubbles use a 1 px
  bottom border). One-off bars and buttons may have them.
- Don't serialize big DOM parts in timers (`live.innerHTML` in a poll);
  look elements up instead.
- Drop transforms after animations: each one keeps a GPU layer.

**Pages:**
- keep pages light: no avatars or other images yet, and no web fonts
- keep the no-JavaScript fallbacks working where they exist (plain forms
  with a 303 redirect after POST)

**Server-side rendering:**
- views are plain functions returning strings, written with the `html`
  tagged template in `src/views/html.js`, which escapes every interpolated
  value; use `raw()` only for markup you built yourself
- send `Cache-Control: no-store` on dynamic pages; old Safari caches
  aggressively
- link files from `public/` only through `asset()` in `src/views/html.js`. It
  adds the file's modification time (`?v=`), so a changed file gets a new URL;
  `/static` is cached for 30 days. A plain `/static/...` link would leave
  phones on an old copy (that hid the 0.2.2 CSS fix)

## HTTPS

Users are expected to run **TLSFix** (a jailbreak tweak that gives iOS 3–9
modern TLS via OpenSSL 1.1.1), so the server requires TLS 1.2 or later by
default. TLSFix still uses the system trust store.

Two certificate modes:
- **Public certificate** (`TLS_CERT` / `TLS_KEY`, Let's Encrypt): the
  normal mode, also for local use. Phones need updated root certificates
  (ISRG Root X1) from tlsroot.litten.ca. The server reloads the certificate
  when the file changes.
  - Let's Encrypt needs a domain (no certificates for LAN IPs). Locally, a
    DNS name pointing at the LAN IP works, with a DNS-01 challenge (acme.sh
    `--dns dns_duckdns --keylength 2048 --server letsencrypt`).
- **Private CA** (fallback for development): `npm run certs` creates
  `data/certs/` (gitignored), and `/ca.crt` serves the CA but nothing links
  to it. Never ask users to install a private root: it could impersonate
  any site for them.
- `TLS_HOST` is the name the certificate is for. HTTP redirects always use
  it, never the Host header, so phones end up on the name that matches the
  certificate.
- There's no HTTP landing page any more (removed in 1.0.0: iOS 5/6 open the
  HTTPS site directly). The README tells people about tlsroot.litten.ca
  (root certificates, if Safari can't verify the site) and TLSFix (iOS 3/4).

Rules for both:
- Use **RSA 2048 keys only, never ECDSA** (for Let's Encrypt:
  `certbot --key-type rsa`, chaining to ISRG Root X1, not X2): stock iOS 3/4
  can't verify ECDSA.
- Put the host in both the CN and the subjectAltName.
- The CA is reused when the server certificate is reissued, so phones don't
  need to reinstall it.
- Plain HTTP (`HTTP_PORT`) only redirects to HTTPS, apart from Let's
  Encrypt's check (`/.well-known/acme-challenge/` from `data/acme/`) and the
  unlinked `/ca.crt` in private-CA mode.
- `TLS_LEGACY=1` also accepts TLS 1.0 with `AES128-SHA` and `@SECLEVEL=0`, for
  a stock phone without TLSFix. It's weak, so keep it off by default and
  never remove the option.

## Layout

```
src/server.js        the middleware, then the route files in order, errors, HTTPS + HTTP servers
src/routes/common.js the Express app, config, sessions, media and what several route files share
                     (send(), readyClient, threadOf, the API's chat answers...)
src/routes/*.js      the routes, by area: login, api-* (the app's /api/v1), chats, chat, settings,
                     stickers, uploads, info, actions, polls, messages, files, emoji, location...
                     (1.18.2: split from server.js; names these notes put "in server.js" are in
                     one of these or src/api.js: grep for them)
src/api.js           the JSON builders for the app (apiMessage, apiChat, apiReactions, ...)
src/config.js        env loading/validation
src/appAuth.js       optional APP_PASSWORD gate, cookie, lockout
src/sessions.js      visitor sessions: cookie, per-session TDLib clients, limits, cleanup
src/telegram.js      one tdl client: auth state machine, chat cache + version counter
src/tgutil.js        telegram.js's helpers that need no session: limits, list keys, status words,
                     TDLib inputs and requests; UserError
src/platform.js      the <html> class (always ios6)
src/version.js       app version from package.json
src/lang.js          the app's language for server text (X-RG-Lang): t() / tp(), tables in src/lang/<code>.json
src/media.js         ffmpeg conversions for iOS 6 (voice, music, GIFs, videos), cache, job limit
src/views/*.js       HTML rendering (content.js: message labels, time.js: date labels, topics.js: topic list,
                     media.js: video/GIF/voice/music/file blocks,
                     avatar.js: letter avatars, icons.js: inline SVG icons)
public/app.js        polling, older messages, sending (ES5 allowed)
public/style.css     styles; iOS 6 under .ios6
scripts/make-certs.js  private CA + server cert via system openssl
scripts/check-*.js   `npm run check`'s own checks (web, lang, server, app; see "Checks")
eslint.config.js     ESLint: ES5 for public/, Node for src/ and scripts/
ios/Sources/RGChatViewController.m  the chat screen; its parts in RGChatViewController+<Part>.m
                     (categories: Sending, Attach, Menu, Select, Strip, Pins, Search, Media,
                     Mentions, Stickers, Bubbles, Swipe), shared in RGChatViewController+Private.h
ios/Sources/RGJSON.h, RGAlert.h  RGStr / RGArr / RGDict... (typed JSON values), RGAlert (an OK alert)
deploy/              install.sh (Ubuntu VPS), retrogram.service (systemd, own user,
                     ports 80/443 via CAP_NET_BIND_SERVICE, writes only data/),
                     certbot-deploy-hook.sh (copies renewed certs to data/le/)
data/                sessions/, secret.key, certs/ (gitignored)
```

## Checks

Run `npm run check` before committing; it must pass. It runs:
- ESLint (`eslint.config.js`): `public/` is ES5 for Safari 6 (no
  `fetch`, `Promise`, `Map`, `closest`, `includes`, `Object.assign`,
  `classList.toggle(x, on)`...), with undefined and unused names as
  errors; `src/` and `scripts/` are Node.
- `scripts/check-web.js`: style.css for Safari 6 (old flexbox only,
  `-webkit-` on transforms / transitions / animations / gradients, no
  `object-fit` or `var()`, a `-webkit-calc()` before `calc()`), and
  `/static/` links in views only through `asset()`.
- `scripts/check-lang.js`: every `RGL()` / `RGPlural()` of the app and
  `tr()` / `tp()` of the server has an entry in every language table,
  with the same placeholders (`--unused` lists entries nothing uses).
- `scripts/check-server.js`: telegram.js methods that call a changing
  TDLib method count it (`countSend` / `countAction` / `countCreate`;
  exceptions are listed with their reason in `UNCOUNTED`), and no
  `console` line logs phones, codes, passwords, text or session ids
  (a reviewed line says `check-server: ok`); `--raw` lists views' raw().
- `scripts/check-app.js`: no APIs newer than iOS 6 (a denylist; the
  build's `-Wunguarded-availability` catches the rest) and no
  `sizeWithFont:` in RGMessageCell's measuring.

## Deploying

`deploy/install.sh` sets up an Ubuntu/Debian VPS (see the README): Node,
ffmpeg, certbot, the `retrogram` user, `/opt/retrogram`, a Let's Encrypt
RSA certificate (first with `--standalone`, then switched to `--webroot`
on `data/acme/`, which the plain-HTTP app serves at
`/.well-known/acme-challenge/`, so renewals don't stop the server) and the
systemd service. Node serves 443/80 itself, no reverse proxy. The HTTPS
server's `requestTimeout` is an hour (big uploads); plain HTTP keeps
Node's default.

## Running

```
cp .env.example .env   # fill in TG_API_ID, TG_API_HASH, TLS_HOST, TLS_CERT/TLS_KEY (APP_PASSWORD optional)
npm install
npm start               # without TLS_CERT/TLS_KEY: run `npm run certs` first (private CA)
```

Then open `https://<TLS_HOST>:<PORT>/` on the phone (root certificates from
tlsroot.litten.ca if Safari can't verify it).

## Versioning

`X.Y.Z` in `package.json` (shown in the page footer and sent to Telegram as
the app version, via `src/version.js`):
- **X**: major release
- **Y**: new feature release (reset Z)
- **Z**: bugfixes and improvements

Bump the version with every change that ships. Commits that bump it say so,
e.g. "Release 0.1.0: chat view".

## Roadmap

`ROADMAP.md` holds the agreed plan until 1.0.0 and after, and the iOS 6
limits behind it. Update it in the same commit when a release ships (tick
it off) or the plan changes.

## README

`README.md` is the user-facing recap and local setup guide. Keep it current
in the same commit as the change: features, setup steps, configuration
table, the version line and the version history table.

## Security rules

- Never commit `.env` or `data/`; they hold users' Telegram sessions, the
  server secret and TLS keys.
- Never log phone numbers, codes, passwords, message text or session ids.
- Escape every value that comes from a user or from Telegram.
- Every new route goes after `sessions.attach` and the CSRF check, so it sits
  behind the gate when there is one. Poll endpoints return 401/409/503 instead
  of redirecting, so XHR never injects a full page.
- Everyone shares one `TG_API_ID`, and abuse can get it banned. Keep the
  per-IP login limit, and don't add bulk or automated sending features.
  Per session: 20 sends a minute (`countSend`), 60 other actions a minute
  (`countAction`: reactions, drafts, pins, archive/folders, contacts,
  block, join, edit, delete, forward, notifications) and 5 new groups or
  channels an hour (`countCreate`). New methods that change something on
  Telegram call one of them.
- Responses carry `X-Frame-Options: DENY`, `X-Content-Type-Options:
  nosniff` and `Referrer-Policy: no-referrer` (plus `<meta name="referrer"
  content="never">` for Safari 6); no `X-Powered-By`. Cookies are
  `HttpOnly; Secure; SameSite=Lax`.
- ffmpeg and ffprobe only read real media formats (`FORMAT_WHITELIST` in
  media.js): files come from other people, and playlist formats (HLS,
  concat) can make ffmpeg read server files into its output. Big video
  compression uses at most 2 threads.
- Each session's outbox (uploads waiting to be sent) is capped at 4 GB
  (`OUTBOX_MAX_BYTES`).
