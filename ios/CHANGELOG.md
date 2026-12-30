# Retrogram app changelog

Each version's section becomes its GitHub release notes
(`.github/workflows/app-release.yml`). Newest first.

## 1.22.4

- A message or caption that ends with a quote has its time under the
  quote, no longer inside it.
- Channel posts, and posts forwarded from channels, show their views
  (an eye and the count) and the author's name before the time.
- Saved Messages: forwards show when the original was sent ("Dec 14 at
  11:01"), and a round button beside them opens the chat they came from
  at that message (under a video message's →A).
- Selected messages are tinted, like Telegram's.
- A chat opened at a message (from a saved forward, a reply, a pin or a
  search) shows that message right away, then loads older and newer ones
  as you scroll; it no longer can wait behind the loader for good.
- Folder tabs count unread forums by their topics, so read forums no
  longer count, and chats Telegram counts that weren't loaded yet are
  loaded.

## 1.22.3

- Bot menu: in a chat with a bot, and in groups whose bots have
  commands, a round ≡ button at the left of the bar lists the commands
  with what they do. Typing "/" at the start of the box suggests them
  too. A tap sends the command; holding one puts it in the box.
- A bot's own menu button that opens a web app says Retrogram can't show
  it.
- A bot's buttons over the box hide while the keyboard is open.
- Messages deleted on another device no longer stay in the chat: the
  ones on screen are checked again, and one Telegram says is gone is
  dropped at once.
- A message that disappears while on screen fades out, and the messages
  around it slide together.

## 1.22.2

- Smoother: a busy chat no longer stutters while new messages, reactions
  and read marks come in. New rows are measured in the background, the
  date lines are worked out much faster, photo previews are made off the
  main thread, opening a chat reads its saved copy once, and a photo or
  video being sent redraws its progress at most twice a second.
- Photo previews are a smooth blur, like Telegram's.
- Settings > Experimental (7 taps on the version line) has a Performance
  Log: it notes how long the app's steps take (nothing about your chats)
  and sends it to the developer.

## 1.22.1

- Fixed: a chat opened at the "Unread messages" line jumped up when
  scrolled down (the list lost its place when the messages on screen
  changed as they were read).
- After forwarding, Back returns to the chat (and the message) the
  forward came from, instead of the chat list; once the forward is sent,
  that chat isn't selecting any more.
- The reaction menu has all of Telegram's regular reactions (some were
  left out), kept on the phone, so they're all there offline too; each
  chat's list is refreshed whenever the menu opens, and an open menu or
  grid takes it in place, so the next one looks the same.
- Fixed: the gendered shrugs showed as "..." in the reaction list.

## 1.22.0

- Hashtags and cashtags (#tag, $BTC) in messages are tappable: they open
  the chat's search with the tag, and This Chat / All Chats / Public
  Posts choose where to look (Public Posts: posts of public channels
  with the tag).
- Bot commands (/start) in messages are tappable: a tap sends the
  command to the chat.
- Fixed: archived chats could show in All too.

## 1.21.2

- Shared Media: Music and Voice rows are a round play button, on the
  song's cover when it has one; video messages show their preview.
- Files sent as a group can be selected one by one, like an album's
  photos (hold or tap a file; each has its own check).
- The quick reaction's double tap only counts when both taps land in
  the same spot, and never from buttons: quick taps on different files
  don't react any more.
- HEIC pictures (iPhones' photos) sent as files open in the photo viewer.
- Save Image saves the picture as it came instead of drawing it again
  (that lost some quality); a picture sent as a file is saved as the
  original file (HEIC and WebP as a full-size JPEG).
- Select in a chat saves files, music and voice messages too (to the
  save folder; pictures sent as files to the photos), like Shared Media.
- Shared Media's lists show the chat's round checks while selecting.
- Fixed: the app was closed by iOS (out of memory) when zooming a
  picture sent as a file. Full pictures are now kept at their own size
  (at most 2048 px), not doubled for the Retina screen.
- A saved song has its cover, title and artist inside (Telegram keeps
  the cover apart from the file, so saved songs had none).
- Songs (MP3, M4A, AAC) picked with File, or opened in Retrogram from
  another app, are sent as music with their cover and tags, not as
  plain files.
- Fixed: saving a file could fail with a note about photo access; a save
  folder that refuses falls back to Retrogram's own, and a failure says
  why.

## 1.21.1

- Music shows its cover in the play button, cut round, with the download
  arrow or the play button over it.
- Files show their preview (the small picture Telegram makes for
  images, videos and PDFs) instead of the colored square.
- A picture sent as a file (JPEG, PNG, GIF or WebP, up to 10 MB) opens
  in the photo viewer (zoom, Save Image on hold) instead of the
  document viewer. Big ones and WebP are made a JPEG by the server.
- Shared Media's Music and Files lists (a chat's info) show the covers and
  previews too, and pictures there open in the photo viewer.

## 1.21.0

- The paperclip's **Music**: songs from the phone's music library (up
  to 10), sent as music with their title, artist and cover. Songs with
  DRM, or not on the phone (iCloud), can't be sent.
- The paperclip's **File**: files from Retrogram's own folder (put there
  with iTunes File Sharing, or saved from chats) and, where the phone
  lets the app read them (jailbroken phones), its other folders. Tick
  up to 10, then Send. Photos and videos already attached become files.
- **Open in Retrogram**: other apps (Mail, Safari...) can hand a file to
  Retrogram, which asks which chat to send it to.
- **Telegram links** open in Retrogram: invite links (with Join or
  Request to Join), private groups' and channels' posts, sticker and
  emoji packs, also from a bio or a shared link. A page with an "Open
  in Telegram" button (tg:// links) opens Retrogram too.
- The attachment row's "..." shows only when there's something to choose.

## 1.20.3

- The chat list's and topic list's previews show the message's
  formatting, like Telegram's apps: bold, italic, underline,
  strikethrough, monospace, and spoilers as hidden blocks. Drafts too.
- Fix: formatted text in the message box no longer leaves an empty space
  under it (and scrolls into it) after the first new line.

## 1.20.2

- Custom emoji show in the chat list's and topic list's previews.
- Settings > Media > Animated Emoji: custom emoji in messages, the chat
  list and topic previews and folder tabs play, only on screen (still
  again when scrolled away): up to 24 different ones at a time (the same
  emoji elsewhere shares its frames), 60 places. Text-colored ones stay
  still.
- Settings > Media > Emoji Packs: your custom emoji packs; hold one and
  drag it to move it, a tap opens it (Remove is there).
- In the sticker panel's Emoji part, holding a custom pack's tab and
  dragging it moves the pack too.
- Fix: in the message box a custom emoji's stand-in emoji showed under
  its picture (iOS 6 draws emoji in color, ignoring the clear text
  color); a cover in the box's color now hides it. And the pictures sit
  on their emoji: iOS 6's text box counts an emoji as one position, not
  two, so pictures after an emoji drifted right and one at the end of
  the text had no place until something followed it. A picture takes
  exactly its emoji's room (it covered the next emoji or letters), and
  stays inside the rounded box while the text scrolls; every picture is
  an emoji's size (one starting a line came out small, one at the end
  could go missing), and after a line that wraps pictures no longer sit
  one character early (over the letter before). A custom emoji typed
  right after a word no longer turns back into a plain emoji when iOS
  corrects the word. A draft's custom emoji show when the chat opens.
  Putting an emoji in (or a draft, or a message to edit) no longer cuts
  the custom emoji near the end to half (sent as "?" squares) or drops
  them (sent as plain emoji). No more empty space under the text after
  the first new line.
- Drafts keep their formatting and custom emoji (saved with Telegram,
  so other devices see them too).
- A custom emoji that played and scrolled away shows its picture again
  when it comes back, and moves again (its place stayed empty; after a
  short scroll it stayed still). Up to 24 different emoji play at a time.
- Holding a custom emoji in the Emoji part shows it big (playing), like
  holding a sticker.

## 1.20.1

- The sticker panel has three parts, switched at its bottom left: Emoji
  (tabs: Recently Used, every emoji by group, also those iOS 6 lacks, as
  pictures, and with Telegram Premium each of your custom emoji packs),
  Stickers (Recent and your packs) and GIFs. A tap on an emoji puts it in
  the message box. The Emoji part's search finds emoji by Telegram's
  keywords (in the app's language and English) and English names, and
  with Premium your custom emoji for them.
- The message box shows emoji iOS 6 can't draw, and custom emoji, as
  pictures (also at the end of the text); backspace takes a custom emoji
  out whole; custom emoji are sent as Telegram's custom emoji (Premium),
  and editing a message keeps them.
- Custom emoji reactions can be tapped (adding the same one), and with
  Premium the reaction grid offers your custom emoji too.
- The sticker panel opens while editing or forwarding (for emoji).
- A chat opened at the "Unread messages" line stays there while its
  messages load (it sometimes ended up above the line).
- With "unread unmuted chats first" on, a muted chat with an unread
  mention or reaction to you goes up with the unread ones.

## 1.20.0

- Custom emoji show as Telegram's pictures instead of plain emoji: in
  messages and captions, folder names, reactions (instead of ◆) and
  before topic names. Text-colored ones take the text's color.
- A message that is one custom emoji shows it big and moving.
- A tap on a custom emoji opens its pack: Add / Remove N Emoji, six
  smaller emoji to a row.
- Fix: a photo album's caption lost its formatting and emoji pictures
  (iOS 6 drew boxes instead) when the caption wasn't on the album's
  last photo.
- Fix: a crash right after sending an album, when its first message had
  no photo yet.

## 1.19.1

- App Color (Settings > Appearance): the app's blue (bars, buttons,
  badges, links, the send button) in cyan, green, purple, pink, red,
  orange or graphite; in the dark theme the bars, rows and background
  take its tint too.
- Patterns: Telegram's patterns in Chat Background, drawn over a color
  or gradient of your choosing, with a slider for how strongly they show.
- The chosen background has the same tick as selected photos.
- Choose from Library is dark in the dark theme; Reset to Default is
  centered; the preview has room for its last message.
- The @ and ♥ buttons' counts are centered, like ↓'s; the "N messages"
  title of a chat's search is dark in the dark theme.
- Reaction faces show in a chat's preview (holding a chat in the list):
  the server now asks Telegram who reacted when it hasn't said yet.

## 1.19.0

- Appearance has its own page in Settings, like Telegram's: a small chat
  at the top shows how your chats will look, and the settings are under
  it.
- Chat backgrounds: plain colors, gradients, Telegram's own backgrounds
  (wallpapers and patterns), or a photo from your library (blurred if you
  like). Telegram's backgrounds are kept on the phone for good.
- Bubble colors: pick a color for your bubbles and for theirs (or make
  your own); the text, links and times follow it.
- Text size and bubble corners, with sliders.
- Chats' themes: a chat with its own theme or background in Telegram
  shows it (can be turned off).
- Kept separately for the light and the dark theme.

## 1.18.3

- Glossy bubbles: Settings > Appearance > Glossy bubbles gives message
  bubbles the shine of iOS 6's Messages.
- A voice message of yours that the other side hasn't heard yet shows how
  far it has played while you listen (it was green on green).
- The message menu opens at once: messages now come with what can be
  done with them, so the app no longer waits for the server first.
- Reading a chat now sticks: the server checks that Telegram took the
  read, and the app tries again until it has (a channel could stay
  unread on your other devices, and on top of the list).
- A paused voice message stays in Now Playing while you record a voice
  or video message, so you can go on listening afterwards.
- In the dark theme the ✕ that clears a search box is easy to see.

## 1.18.2

- No visible changes: a release of inner work. The chat screen's code is
  split into smaller files, repeated code became shared helpers, and
  code nothing used any more is gone.
- Automatic checks for the app's code (only APIs iOS 6 has) and its
  translations (every text in every language, with the same blanks).
- Editing your profile (name, bio, username, photo) now counts toward
  the server's limit of actions a minute, like other changes.

## 1.18.1

- Managing groups and channels (part 2): Invite Links (new links with a
  name, a time limit, a number of uses or admin approval; copy, edit,
  revoke, see who joined by each; revoked links, delete one or all);
  Recent Actions (the admin log as a chat, like Telegram's: a line for
  each action with tappable names, then the message it's about, edits
  with the original text, or the new details as a bubble); restricting one
  member (what they may send, and for how long) from the members list;
  Transfer Ownership on an admin's rights (asks the 2-step password);
  a channel's discussion group (link, change, unlink) and a group's
  linked channel (unlink); Convert to Supergroup for basic groups.
- A group made a supergroup shows its old messages again (they come
  from the old group, before the new one's), and they can be replied
  to, reacted to, forwarded and so on like any other.
- Admins' titles and member tags on bubbles are a small pill by the
  name: an admin's in their name's color, like Telegram's.
- Where the group (or an admin, for you) doesn't allow photos, videos,
  files, voice or video messages, stickers and GIFs or polls, their
  buttons and options aren't offered (without the smiley, the message
  box takes its room).
- The circle under "changed the group photo" is twice as big.
- Add Members on a group's info shows its words (really, this time).
- Admins' titles show in member lists; restricted members say so.
- Fixed a server error right after a group became a supergroup.

## 1.18.0

- Managing groups and channels (part 1): owners and admins get Manage
  Group / Manage Channel in the info's "..." menu, showing only what
  their rights allow: the picture (new, delete), name and description;
  the public link (t.me/name, empty = private) or the invite link (copy,
  revoke); members' permissions and slow mode; administrators (add,
  edit rights and custom title, dismiss); members and subscribers
  (remove); removed users (unban); join requests (add, dismiss); chat
  history for new members, topics, approving new members, signatures,
  restricting saving content, reactions (all / some / none) and
  auto-delete; and deleting the group or channel.
- The chat header's status line no longer ends in "..." while there's
  room: the title takes all the space between Back and the picture.
- Admins' rights: setting fewer rights in a basic group (Telegram gives
  every admin there all of them) offers to convert it to a supergroup
  first; any admin can open another admin's rights to look at them.
- Custom titles are read and saved again (Telegram made them member
  tags), and chats show them beside senders' names in groups ("owner" /
  "admin" when there's none, like Telegram).
- Some Reactions lets you choose which ones.
- After dismissing an admin (a bot is removed with it) the lists update.
- "Changed the group photo" lines show the new photo in a circle; a tap
  opens the group's photos.
- Add Members on a group's info shows its words again (only the icon
  showed in the light theme).

## 1.17.0

- The Replies chat (replies to your comments): each reply has "View in
  Chat", which opens the comments at it; reactions on a reply go to the
  comment itself (and show its reactions); the bar is Mute / Unmute
  instead of the message box, the header no longer says "bot", and its
  picture is Telegram's: a white reply arrow on blue.
- Saved Messages' bookmark is wider, with rounded top corners.
- Select's Reply and Forward (in chats and Shared media) use the same
  arrow (Forward mirrored).

## 1.16.2

- Photos, GIFs and videos can be watched sideways: the photo viewer
  (also zoomed and swiped), the GIF viewer and the video player turn
  with the phone. The rest of the app stays upright.

## 1.16.1

Shared media and fixes. (Needs server 1.16.1.)

- Voice Messages in the info's Shared media also lists video messages;
  a tap plays one there (the one playing in blue) and the newer ones
  follow.
- Selecting in Shared media looks like the chat's: ✕ and the count at
  the top left, Save, Delete and Show in Chat (one item) at the top
  right, Forward at the bottom; what can't be used is hidden (no Save
  for links); unselecting the last one ends it; the photo grid shows
  the chat's select circles.
- Save also saves voice messages, music and files: into the app's own
  Documents folder by default (it shows in iTunes; another folder in
  Settings > Media > Save Files To).
- "Unread chats first" is now "Unread unmuted chats first" (muted chats
  stay in place), under Settings > Experimental, which shows after 7
  taps on the version line.
- The music player opens at the top, with a new note picture when a
  song has no cover.
- A chat's status line no longer ends in "..." with room to spare
  (after selecting messages).
- Music that showed "This phone can't play it" plays (the file is named
  by what it really is, not by Telegram's type).
- Voice and video messages carry on to the next one in the background
  and with the phone locked (the sound was given up between two
  messages, and a locked phone can't take it back), and the lock screen
  shows them with their buttons.

## 1.16.0

Music and listening in the background. (Needs server 1.16.0.)

- A chat's music plays as a playlist: every song in the chat, one after
  another. Tap the Now playing strip while a song plays for the player:
  the cover, song and artist, a slider, previous / play / next, and the
  chat's songs below (a tap plays one); Show in Chat opens the message.
- Music, voice messages and video messages go on in the background and
  with the phone locked; the next one starts there too.
- The info's Shared media has Music: the chat's songs, a tap plays one.
- The lock screen shows what plays (song, artist, the cover) with its
  buttons, and the headphones' remote plays, pauses and skips.

## 1.15.0

Locations and replies to one photo of an album. (Needs server 1.15.0.)

- Locations: a shared place, a venue (name and address) or a live
  location shows as a map with a pin. A live one says when it was
  updated ("updated just now", "updated 5 minutes ago", Telegram's
  words) and has a ring of the time left (14 = 14 minutes, 8h = up to 8
  hours). A tap shows the place on a map, with Open in Maps (Apple Maps
  or Google Maps, when its app is installed).
- Send a location from the paperclip's Location: your current location,
  a place picked by moving the map, or your live location for 15
  minutes, 1 hour or 8 hours. A live location keeps moving with the
  phone, also in the background, until it ends; stop it from the same
  screen or from its map in the chat; it shows as ended at once.
- Reply to one photo or video of an album: swipe on that photo (or hold
  it in the viewer: Reply). Replying from the menu still replies to the
  whole album.
- Holding a photo of an album selects just that photo (holding beside
  it or on the caption: the whole message).
- Select looks new: ✕ and "N Selected" at the top left (each photo of
  an album counts), Save (only when everything selected has photos or
  videos) and a red Delete at the top right, Reply and Forward with
  their arrows at the bottom. Reply works when what's selected is one
  message or photos of one album.
- A reply's quote shows the replied photo or video, and jumping to a
  reply to one photo of an album lights up that photo.
- The reply strip over the box shows the photo you're replying to.
- iOS's location prompt is in your phone's language.

## 1.14.1

Fixes. (Needs server 1.14.1.)

- A reaction shows at once with your picture on it, and stays: it showed
  a count without your picture first, or vanished for a moment while
  Telegram caught up.
- A post's reactions and comment count update when you come back from
  its comments.
- After peeking a chat (holding its picture), a tap on another chat
  opened the peeked one.
- Search results: the second line sits closer to the name and no longer
  cuts off the bottoms of g, y and p.
- Comments: a reaction on the post at the top goes to the channel's post
  (it went to the discussion group's copy, so it never showed on the
  channel), shows at once, and comes back with you to the channel.
- Comments with more than a page open at the post and the first
  comments, and newer ones load while you scroll down (they opened at the
  newest).
- No faces on reactions in channels (channels don't say who reacted; only
  yours showed).
- After a peek, a tap on another chat lights that row, not the peeked one.
- No connection: the app keeps showing the kept chats ("Waiting for
  network...") instead of the login screen, which also cleared everything
  kept. Only the server saying you're logged out shows the login screen.
- Changing the language keeps the kept chats (they're replaced as each
  screen loads in the new language).

## 1.14.0

Languages, country codes, cache limits. (Needs server 1.14.0.)

- Retrogram in Ukrainian, Polish, German, French, Spanish, Norwegian and
  Japanese (Settings > Appearance > Language; Automatic follows the
  phone), including what comes from the server: last seen and typing,
  previews, service messages, member counts and error messages. Words
  Telegram's apps have use Telegram's official translations.
- Unread chats first (Settings > Chat List): pinned chats stay on top.
- The login screen has a country picker (flags, search by name or code);
  the code is filled in from the phone's region and follows what's typed.
- Clear Cache: Keep Media (forever / a month / a week / 3 days) and a
  Maximum Size; the oldest go first, also in the background.
- Folder and archive lists are kept on the phone, so a folder tab shows
  its chats at once.

## 1.13.2

Login, chat picking and fixes. (Needs server 1.13.2.)

- The code screen says how the code would come next ("Send the code by
  SMS", "Call me with the code") and counts down Telegram's wait.
- Forward to... has the folder tabs.
- Recent searches: chats opened from search (also from a message found)
  show while the search box is empty (hold one: Remove from Recent;
  Clear).
- Search's chats (and Recent) show what Telegram's search does under the
  name: last seen, "bot", the member count, a public group's or
  channel's @name with its count, on one line in a shorter row with a
  smaller picture.
- In Forward to..., the search bar and folder tabs stay at the top.
- A photo or video sent with a spoiler shows only blurred in the chat
  list.
- A topic's @ / heart button no longer comes back after a jump.
- All of a person's profile photos (it stopped at 100); swiping past the
  first goes round to the last (and past the last to the first).
- A tap on a text spoiler reveals all of the message's; they're covered
  again once the chat is left.
- Replacing a photo of an album while editing: the album's pictures to
  tap, not a list of numbers.

## 1.13.1

Saving to an album, editing media messages. (Needs server 1.13.1.)

- Save Photo / Save Video (the menu, Select, the viewer, shared media)
  also puts it in a "Telegram" album in Photos, made the first time.
- Edit on a photo or video message (an album too) edits its caption
  (which may be emptied). A tap on the strip replaces a photo or video
  (Take Photo or Video / Choose Photo or Video); the pick shows in the
  attachment row until the edit is sent. Telegram has no way to add
  photos to an album already sent.

## 1.13.0

Spoilers and replies. (Needs server 1.13.0.)

- Photos and videos sent with a spoiler are covered with specks over a
  blurry preview until a tap (nothing is loaded before it).
- A tap on the reply strip over the box: Select Quote (it left the
  message menu), Reply in Another Chat (pick a chat; the reply, with its
  quote and what was typed, goes there), Cancel Reply.
- A tap on the forward strip: Hide / Show Sender's Name, Change
  Recipient, Cancel Forward.
- Revealed spoilers are covered again once the chat is left.
- A reply quoting a message of another chat shows its quote (it showed
  as a plain message); a tap opens that chat at the message, with the
  quoted words lit up. One that can't be opened says so ("This reply is
  from a private chat.").
- A tap on a reply's quote lights up the quoted words in the message it
  jumps to, scrolling to them in a message taller than the screen.
- Quoting an album's caption works (the quote goes to the photo that
  carries the caption).

## 1.12.1

Pinned, scheduled, zooming. (Needs server 1.12.1.)

- Pinned and scheduled messages are just their bubbles, grouped like in
  the chat, without the buttons under each: a tap opens Go to Message /
  Unpin (pinned) or Send Now / Delete (scheduled).
- Recording a voice or video message closes the keyboard.
- Pinch the circle while recording a video message to zoom in (up to
  3x). iOS 6's camera can't zoom a recording, so the server zooms the
  video the same way when it prepares it.

## 1.12.0

Recording and link previews. (Needs server 1.12.0.)

- Voice and video messages: with nothing typed, the send button is a
  mic (a tap switches it to a camera, for a video message). Hold it to
  record; lift to send, slide left to cancel, slide up to lock (then
  Send or Cancel on the strip). A video message shows the front
  camera in a circle while it records (a minute at most), with a button
  under it to switch to the back camera and back (also mid-recording;
  the choice is kept for the next time). Voice messages being sent show
  their waveform; files being sent show their name and size, a group
  of them as one message. A video message shows as soon as recording
  stops ("Preparing", then the upload's percentage), and sending scrolls
  the chat down reliably.
- The message menu shows the usual reactions when the chat's own list
  is slow to come (it showed none in busy topics).
- Select is no longer in the message menu (holding a message starts
  it), and unticking the last selected message ends it.
- Link previews under messages with a link: the site, title,
  description and a picture (a small one at the right, or a big one
  under them); a tap opens the link.
- Several files sent together go as one group and show as one message
  (a row per file). "..." > Send Separately sends them one by one.
  Files waiting to be sent show as file rows (not photos).
- While recording, a circle behind the big button swells with the voice.
- The video message button is Telegram's (a circle in a rounded square).
- The fire heart showed as a plain heart in the quick reaction list and
  in Settings.

## 1.11.0

Sending, better. (Needs server 1.11.0.)

- The paperclip's "Choose Existing" is "Choose Photo or Video".
- A tap on a picked photo or video in the row over the box: Edit Photo
  (Crop: drag the frame's corners or edges, or move it; Draw: three
  line widths, six colors, Undo; Done puts the edited photo in its
  place) and Hide with Spoiler.
- "..." at the end of that row: Send as Files (all of them go as files,
  uncompressed, under their own names, marked FILE; Send as Photos and
  Videos turns it back) and Hide All with Spoiler.
- Reply with Quote (the message menu): select the piece of the text to
  quote (no Copy menu over the Quote button there); the reply shows it,
  and replies quoting a piece show the piece in quotes.
- Holding a reaction pill shows who reacted (where Telegram tells it):
  the people, their reaction and when.
- Reaction pills show the pictures of who left them instead of the
  count when a message has fewer than 4 reactions, and always in
  private chats.
- A message that wasn't sent shows a red ! in a circle beside it,
  instead of "Not sent".

## 1.10.8

Playback speed. (Works with server 1.10.7.)

- Voice and video messages play at 1x, 1.5x or 2x: a tap on the speed
  button on the Now playing strip (left of ✕) steps through them, also
  while one plays (gray at 1x, blue when faster). The choice is kept;
  music always plays at 1x.

## 1.10.7

Groups, and fixes. (Needs server 1.10.7.)

- Add Members on a group's info (a plus and an outlined person beside it, centered): people and
  bots from your chats, your contacts, and a search by name or
  @username (people already in it left out); shown only where Telegram
  lets you add people. Those who couldn't be added (their privacy
  settings) are counted.
- Seen By in the message menu, for our recent messages in small groups:
  who read it, and when.
- What we change on an older message (a vote, a reaction, an edit, a
  transcript, a bot button, a pin) shows at once: it and the messages
  around it are fetched again.
- ↓ after jumping to a pin puts the pinned bar back on the latest pin.
- A checkmark on the send button while editing.
- In Select a tap selects (an album's photo on its own), and the
  message menu never opens.
- A more compact message menu: two buttons a row where their names
  fit (a long one gets the whole row).

## 1.10.6

Shared media, more. (Works with server 1.10.5.)

- Holding a photo in the viewer opened from a chat's shared media:
  Save Image / Go to Message / Cancel.
- Holding an item in the shared media lists starts selecting there
  (ticks on the tiles, checkmarks on the rows): Delete (for everyone /
  for me), Save (photos and videos) and Forward in a toolbar.
- A chat's Select: Save (with how many) in the middle of the bar when
  only photos and videos are selected.

## 1.10.5

Chat extras. (Needs server 1.10.5.)

- Video messages not played yet get a round white dot after their
  length (it was a small "•").
- Double-tap a message to react with the quick reaction (❤ by default;
  Settings > Chat List > Quick Reaction: pick another or turn it off).
  The menu opens 0.3 s after a single tap, in case a second one comes,
  and not at all after a double tap.
- Bot keyboards: the buttons a bot offers are always open over the box
  (with Telegram's emoji); a tap sends the button's text, and a
  one-time keyboard goes away then.
  Buttons under a bot's messages: callbacks show the bot's answer (a
  note or an alert), links open like links in messages, Copy copies.
- Transcribe voice and video messages (Telegram Premium, or Telegram's
  free weekly tries): the →A button right of the waveform, or beside a
  video message's circle; the text shows under the voice row (a video
  message's in a bubble of its own under the circle), and ∧ hides it.
- Hidden topics (a hidden General): pull the topic list down to show
  them on top.
- The download arrow on files only downloads; opening is a second tap.

## 1.10.4

Fixes after a day of use. (Needs server 1.10.4.)

- Message times sit lower in the bubble (`kTimeUp`), level with the
  reaction pills beside them.
- "Last seen ..." in the phone's time zone: every request carries
  `X-RG-TZ` (the website's `rg_tz` cookie's format, `zoneHeader` in
  RGAPI), which the server's time middleware reads first.
- Pull to refresh (chats, topics) waits for a load already running and
  then loads in full (`rgRefreshWanted`); the loader stays until the new
  list shows.
- Voice messages and music not on the phone yet show the download arrow.
- Topic rows draw Telegram's emoji pictures (`emoji` ranges on topics).
- Names in service lines open the person (`serviceLinks` { o, l, id,
  chat? } from the server, `[RGMessageCell serviceLinkIn:at:]`).
- A channel's video message with comments is a bare circle, with
  "N comments" on a small bubble under it.
- The @ and ♥ buttons in topics: the server keeps the topic when
  Telegram is slow to describe it (`threadOf` with `quick`, a stub
  topic; it fell back to the whole group and found other topics'
  messages).
- The reaction list comes at once (the chat's allowed ones, or after
  1.5 s at most the usual ones; Telegram's answer kept when it comes).
- The message menu shows over the navigation controller's view, so the
  Now playing strip stays under it (the strip goes just over the bar).
- A playing video message's row redrawn (a reaction) takes the picture
  over at once instead of waiting for the list to be still.
- An unread mention / reaction on screen is lit up and its button counts
  one less at once (`unseenMention` / `unseenReaction`); for 8 s a poll's
  lagging count doesn't bring the button back (`rgCountsHeldUntil`).
- Service and date rows are reused only with the same names
  (`reuseRows:` compares `links`: a row kept from before had none).
- The reaction row is kept per chat (`[RGCache reactions:]`), shown at
  once and updated from the server's answer.
- The floating video circle stays just above the Now playing strip, under
  sheets.
- A changed message (a reaction, an edit) is redrawn in its own cell
  (`swapRows:` in place when the same messages changed): a playing video
  message goes on.
- The next voice message after the chat is left: only the chat it plays
  from sets `upNext` (any other chat left, or a peek, emptied it).
- The download arrow only downloads (voice, music, video messages,
  files); playing or opening is a second tap. Previews of videos, GIFs and video messages load by
  themselves also with auto-download off; the arrow meanwhile is the
  media's.
- Telegram's emoji pictures in names: `RGEmojiLabel` (finds them itself,
  `[RGTextView emojiIn:]`, against the pack) for sender names, the
  forward line, the chat header, the Now playing strip, the info's name
  and the sidebar; the chat list uses it when the server gave no ranges,
  and for the topic line.

## 1.10.3

Floating date. (Needs server 1.10.3.)

- While a chat scrolls and the day line of the messages at the top is
  out of view, their date floats under the header (under the pinned and
  Now playing strips; `rgFloatDate`, `updateFloatDate`), fading 1.2 s
  after the scrolling stops. A tap goes to that day's first messages,
  its day line at the top: the loaded line when it really starts the
  day, else the server's `GET /api/v1/chat/:id/day?start=&end=` (the
  day's start and end on the phone; `tg.firstOfDay`:
  `getChatMessageByDate`, whole chats only) and the messages around it
  (`rgDayTarget` in `jumpTo:`).

## 1.10.2

Listened or not, our status, Peek, Mark as read. (Needs server 1.10.2.)

- Voice and video messages nobody played yet carry the dot also when
  they're someone else's (`unheard` + `open` from the server); a voice
  message's waveform is all in its color until played, then pale as
  before (`restColor`). Playing one with sound (`startAudio`) tells the
  server (`POST /api/v1/chat/:id/opened`, `openMessageContent`): the
  sender sees it listened; here at once (`[RGMedia isUnheard:]`).
- Our status: the server keeps us online while the app or a page asks
  (a minute after the last request; not for preloads, other accounts'
  counts or emoji), "typing..." while we type (`typingAction:`, every
  4 s at most, cancelled when the box is emptied; not for edits) and
  "sending a photo / video..." while one uploads (`sendingAction:`):
  `POST /api/v1/chat/:id/action`.
- Peek, like Telegram's: holding a chat's picture in the list shows the
  chat on a card (70% of the screen: its header and messages, no send
  bar, nothing marked read) over the list, blurred (drawn at a tenth of
  its size and stretched) and dimmed. The card scrolls (still reading
  nothing; its messages take no touches); a tap on it opens the chat,
  a tap beside it closes (`RGPeekController`, the chat as its child with
  `rgPeek`).
- The list's hold menu has Mark as Read / Mark as Unread.

## 1.10.1

Sidebar fixes. (Needs server 1.10.1.)

- The sidebar scrolls (`RGSidebarScroll`: a drag that starts on one of
  its buttons scrolls it; before, nothing below the screen could be
  reached).
- The other accounts show their unread chats (notifications on, like
  Telegram's badge): `[RGAccounts refreshUnread:]` asks
  `/api/v1/unread` with each account's own cookies when the sidebar
  opens (at most once a minute each); the last counts show at once.

## 1.10.0

Several accounts. (Works with server 1.10.0; nothing new on the server.)

- Up to 3 Telegram accounts (Telegram's own limit without Premium):
  the sidebar lists the others under your profile (a tap switches) and
  "Add Account" (a new session; the login screen's Cancel goes back).
  Logging out of one goes to another. Logging in to one that's already
  here logs the new session out and shows that one.
- `RGAccounts`: each account is its own session cookie (kept in its
  entry while another is live, swapped in iOS's cookie storage) and its
  own folders (`folder:caches:`): kept chats (`data`), media, sticker
  lists, the outbox. The account from before 1.10 is "main" and keeps
  the old places; others live in `Caches|Library/Accounts/<key>/`.
  Pictures kept by `?u=` stay shared.
- A switch: `[RGAPI accountSwitched]` (answers to earlier requests are
  dropped), `RGAccountChanged` (open screens stop polling), every store's
  `accountChanged` (memory, playing, downloads, the outbox's queue: what
  was waiting goes on when that account is live again), then the
  screens again.
- The server field on the login screen is fixed while there are other
  accounts; changing the server in Settings logs them all out.

## 1.9.2

Chats in common. (Needs server 1.9.2.)

- A person's info has "Groups" (chats in common, as Telegram names it; with the count, `common` on
  `/info`) after Links: `RGCommonChatsViewController`
  (`/api/v1/chat/:id/common?from=`, 50 at a time, rows with `status`);
  a tap opens the chat.

## 1.9.1

Fixes. (Needs server 1.9.1.)

- The chat header's second line says "Updating..." while a load runs on
  stale data (kept, or after a failure; after 0.4 s) and "Waiting for
  network..." without a connection, instead of the status, like
  Telegram and the chat list (`rgNetText`, `showStatus`).
- Pinned messages in topics: the bar and the pinned list are the topic's
  own (`tg.pinnedMessages(chat, topic)`; `initPinnedInChat:thread:`).
- Polls: "100%" fits (a wider percentage column, `kPct`), and more room
  under the footer.
- A service message as the newest one ("X added an option", "X joined")
  gets marked read once seen: its row carries `readId` for `readVisible`
  (it stayed "1 unread" in the list).

## 1.9.0

Polls and quizzes. (Needs server 1.9.0.)

- Messages carry `poll` (the server's `pollData` in views/poll.js:
  question, description, kind, options with votes / percent / chosen /
  correct, and what may be done). `RGPollView` (RGPoll.m) draws it in the
  bubble, measured with CoreText (`layoutPoll`, also on the background
  measuring thread): a tap on an option votes (several answers: ticks,
  then Vote), results show bars, ✓ / ✗ and the quiz's explanation, the
  footer opens who voted (`RGPollVotersViewController`,
  `/api/v1/chat/:id/poll/:mid/voters`), "+ Add an option" asks for one. A vote shows
  faded until the poll changes.
- The message menu adds Poll / Quiz Results, Retract Vote and Stop Poll
  (asked first). The paperclip's sheet has Poll where one may be sent
  (`polls` on chat answers: groups, channels, bots, Saved Messages):
  `RGPollComposeViewController` (question, description, up to 10
  options, show who voted, multiple answers, adding options, changing
  the vote, shuffling, quiz with its right answer and explanation, a
  duration), sent as a reply when one is set up.
- Folder tabs keep their scroll position when they're rebuilt (after a
  reorder they snapped back to the left).

## 1.8.1

Autoplay settings. (Works with server 1.8.0 and later.)

- Settings > Media has **Autoplay GIFs** and **Autoplay video messages**
  (`[RGTheme autoplayGifs]` / `autoplayNotes`, on by default, kept on the
  phone as `RGNoAutoGifs` / `RGNoAutoNotes`). Off, a chat shows the
  GIF's picture (with its GIF label) or the video message's picture (with
  the play mark) instead of looping it silently; a tap plays it as before.
- A video message scrolled away while another one was on screen flickered
  between its video and a black circle (with the floating one): its
  bubble took the shared video layer back on every refresh. The floating
  circle keeps it while it shows (`[RGNowPlaying circleShown]`).
- A video message starting to play flashed a white square for a moment:
  its circle switched to the video before the first frame. The silent loop
  (or the picture) now stays until the video layer is `readyForDisplay`
  (`revealVideo`).

## 1.8.0

Listening: a Now playing strip, a floating video message circle, and
reading that works like Telegram's. (Needs server 1.8.0.)

- **Now playing** (`RGNowPlaying`): while a voice message, a video
  message with sound or music plays or is paused, a strip under the
  navigation bar on every screen (under the pinned bar in a chat): play /
  pause, who sent it and what it is, ✕, and a blue line of how far it
  has played. A tap opens the chat at the message. Screens with a table
  get room as their top inset; the chat (`RGNowPlayingHost`) lays itself
  out. The navigation bar no longer takes touches below its edge while it
  shows (iOS 6 gave it taps a few points under it).
- A playing video message has one video layer (`[RGMedia videoLayer]`),
  hooked to its player once when it starts; the chat's circle and the
  floating one only move that layer between them. Hooking a player to a
  layer (or letting go of one) stalled the 4S for 200-500 ms each time a
  video message came into view, went out of it or moved to the circle.
- Playing goes on after leaving the chat, and the chat's next voice and
  video messages play after it (`[RGMedia upNext]`, handed over when the
  chat is left).
- A video message playing off screen (scrolled away, or another screen)
  shows in a small **floating circle** under the strip, on the right (a
  tap goes to it). When one ends on screen, the list scrolls to the next.
- The **"not listened" dot** on our voice and video messages until the
  other person plays them (`unheard` on media; `updateMessageContentOpened`
  bumps the chat).
- An **unread count on the ↓ button**, counting down while reading (a
  page around the unread line takes Telegram's count at opening, less
  what was read; a chat with nothing unread counts only newer messages).
- Reading like Telegram's: the app's chat answers (and `/newer`) no
  longer mark the newest messages read (a chat left halfway was all
  read); only what comes on screen is (`/seen`). A chat opens at the
  unread line / the message asked for even when the server's answer
  overtakes the kept one (the placing is taken only by rows that show).
- A small play mark on video messages' round pictures in the chat list.
- Media files are found again under a forward of the same file (the
  file's Telegram `uid`), and downloaded media is kept until Clear Cache
  (no more 3-day deletion).
- The highlight after a jump colors the corners around a playing video
  message too.

## 1.7.2

Log in with a QR code. (Needs server 1.7.2.)

- "Log in with QR Code" under the phone number's Server field shows
  Telegram's login code, drawn by the app (iOS 6 can't make QR codes:
  the server sends its squares as rows of 0 / 1, `qr` in
  `/api/v1/state`, made with npm's `qrcode`). Scan it from Telegram on
  another device (Settings > Devices > Link Desktop Device). Telegram
  renews it as it expires; the screen asks the state every 2 s and goes
  on to the password, or the chats, once it's scanned. Start Over goes
  back to the phone number. (`POST /api/v1/login/qr`:
  `requestQrCodeAuthentication`.)
- Video messages show a small round picture in the chat list, like
  photos and videos (`round` on `thumb`; the website too).
- The phone number screen opens without the keyboard (it covered the QR
  row); the code is a rounded light card, also in the dark theme.
- Server: logging out no longer crashes it. A forum's unread refresh,
  6 s after a change, called the closed TDLib client, and tdl throws
  there instead of rejecting; `invoke` on a closed client now rejects.

## 1.7.1

Swipe gestures in the chat list, unread counts on the folder tabs.
(Needs server 1.7.1.)

- Swiping in the chat list (Settings > Chat List > Swipe Gesture, like
  Telegram's): Change Folders, the default (swipe the list left / right
  for the next / previous folder, sliding in), or swiping a chat to the
  left for Pin, Read, Archive, Mute or Delete (its colored action shows
  under the row; past 70 pt it's done). Read toggles: read all, or mark
  unread (a blue badge without a count). Delete asks first; a group or
  channel is left (`/api/v1/chat/:id/read-state`, `/delete-chat`).
- Videos and video messages that aren't on the phone yet show the
  download arrow instead of the play button (like GIFs since 1.4.4): a
  tap downloads (the ring and ✕ meanwhile), then the play button shows
  and the next tap plays; a video message plays once it's loaded.
- A pinned file (and a reply to one) shows just its name, without
  "[File]", in the pinned bar and in quotes (server).
- Folder tabs (and All) show how many of their chats are unread, counting
  only chats with notifications on (TDLib's `updateUnreadChatCount`;
  `unread` on the API's folders, `allUnread`).

## 1.7.0

Reordering by holding and dragging. (Needs server 1.7.0.)

- Pinned chats: hold one and drag it among the pins of the list shown
  (All, the archive, a folder); let go without moving and the chat's
  sheet opens as before, without Move Up / Move Down now (`RGRowDrag`,
  POST `/api/v1/pins/order`).
- Folder tabs: hold one and drag it sideways (All stays first); let go
  without moving for Edit Folder / New Folder (POST
  `/api/v1/folders/order`).
- Sticker packs: Settings > Sticker Packs lists them in the panel's order
  (cover, name, count); hold one and drag it; a tap opens the pack (POST
  `/api/v1/stickers/order`; the panel's tabs follow). In the sticker
  panel, hold a pack's tab and drag it sideways (Recent and GIFs stay
  first; the strip scrolls near its edges).
- The server only takes a new order that holds exactly what's there now.

## 1.6.3

Winter holidays, fixes. (Needs server 1.6.2 or later: the server didn't change.)

- Snow falls in the chat list's bar, with a 🎄 before "Chats", in
  December and January (`RGSnow`: a CAEmitterLayer under the bar's
  title; Settings > Appearance > Winter snow turns it off).
- GIFs and silent video messages no longer stop the phone's music: the
  app's audio session mixes with other apps' (ambient) until we play
  sound (voice, music, a video message with sound, a video), and gives it
  back afterwards (`[RGMedia quietSession]` / `activate` / `quietIfIdle`).
- A channel's "..." says View Channel, not Send Message.
- A one-line preview in the chat list sits 4 pt lower (not centered).
  The snow setting shows only in December and January.

## 1.6.2

Chat list rows like Telegram's, read counts on the phone first, profile
pictures, "Forwarded from". (Needs server 1.6.2.)

- Chat list rows: "You:" / a name only in groups (just the message in
  private chats and channels), the name white (dark) / light blue
  (light), the text gray, "Photo" / "Sticker" / "Album" / a file's name
  (no "[File]") in blue. Names and previews draw emoji with the pack's
  pictures like messages (`RGRichLabel`, CoreText; the API's `label`
  and `emoji` on chat rows).
- Read counts on the phone first: reading lowers a chat's or topic's
  count at once and keeps it (what's left, plus what came since) until
  the server has caught up (`[RGOutbox shownRow:thread:]`); a chat read
  on the phone opens at our line, not the server's older one.
- Topics open at their unread line at once (`lastRead` on topic rows);
  before, they opened at the bottom, then jumped there.
- "Forwarded from <name>" over forwarded messages (text, photos, video
  messages, stickers), your own forwards included (`fwd` in the API).
- Profile pictures: the picture on a chat's info opens all of them,
  newest first, to swipe through (a person's profile photos; a group's
  or channel's photo changes; `/api/v1/chat/:id/photos`). The header's
  picture still opens the info.
- The name in "Forwarded from" opens that person's (or chat's) info
  (`fwdId` / `fwdChat`).
- In groups a photo's thumbnail in the chat list comes after "Name:".
- No sender's name over a sticker or a bare video message (it floated in
  a small bubble above it); a reply's quote or a forward still goes
  there.

## 1.6.1

Fixes, search in Forward, selecting by sliding. (Needs server 1.6.1.)

- "Forward to..." and Search messages have the chat list's search bar
  (`RGStyleSearchBar`; dark: the drawn bar and field).
- "Forward to..." has a search box: the list filtered at once, then
  Telegram's search (archived chats and ones not loaded yet too).
- In Select, hold and slide: every message slid over is selected (or
  unselected, when the first one was), up to 100; with the finger near
  the list's top or bottom it scrolls slowly that way and goes on.
  Holding a message outside Select starts it and slides the same way.
- Deleting (for everyone) the album photo that carries the caption moves
  the caption to a photo that stays (the server edits it); only deleting
  the whole album removes it.
- Emoji are all the pack's pictures, also those iOS 6 has (with a server
  that has Apple's: their current look, e.g. 🔥; the pack downloads
  again once, bigger).
- A video message with the sender's name or a reply over it (groups,
  topics) is a bare circle with the name / quote on a small bubble above,
  like a sticker's.
- Older messages always load at the top: reaching it while the previous
  batch was still being put in (or within a second of it) asked for
  nothing, and the loader stayed until scrolling away and back.
- The sticker panel's pictures load from the top of the grid down, then
  the pack covers (they came in no order: most were first looked for on
  disk and queued after the order was set).

## 1.6.0

Selecting messages, a box of several lines, formatting. (Needs server 1.6.0.)

- Select (in the message menu, or holding a message) turns on check circles at the left of the
  messages (bubbles on the left move over for them); taps pick and
  unpick, up to 100, and each photo of an album has its own circle. The
  bar under the list says how many and has Delete (for everyone and / or
  for me, when Telegram allows it for all of them: `/props`) and Forward
  (all at once, oldest first, through the usual chat picker, with an
  optional comment). Cancel in the header ends it.
- The message box has several lines (`RGComposeBox`, a UITextView): it
  grows with the text up to about 5 lines, then scrolls; Return adds a
  line and the Send button sends.
- Formatting before sending: select text, then Format in its menu: Bold,
  Italic, Underline, Strikethrough, Spoiler, Monospace, Create Link...
  (asks for the address), Regular (takes it off). The box shows it, and
  it's sent as Telegram's formatting (`entities`), also for captions,
  edits (editing a message keeps its formatting) and messages waiting
  in the outbox.
- A deleted message goes from the list at once (an older one stayed until
  the chat was opened again).

## 1.5.0

Service messages and animated emoji. (Needs server 1.5.0.)

- Every kind of service message has its own line: gifts, Premium and
  Stars gifts, giveaways and their winners, video chats (started,
  scheduled, ended with their length, invitations), group calls, boosts,
  payments and refunds, checklists, poll options, topics (renamed,
  closed, reopened), auto-delete timers, themes and backgrounds, content
  protection, owner changes, bots, expired photos and videos... with the
  people in them by name ("Alice added Bob and Carol", "Bob removed
  you"), and channel wording where it differs ("Channel name changed
  to..."). Calls say missed, declined or cancelled, or their length.
- A message that is just one emoji shows it big and animated, like
  Telegram (`animoji` on the message: a still and a GIF that plays once;
  shown like a sticker by `withBigEmoji:`, `once` in `showSticker`). A
  tap plays it again; beside it opens the menu. Settings > Appearance >
  Big animated emoji turns it off (`RGTheme smallEmoji`): a normal emoji
  then. Emoji with a skin tone stay normal emoji (Telegram's apps recolor
  those animations themselves).
- Animated (Lottie) stickers move like video stickers (the server draws
  them).

## 1.4.4

Fixes. (Needs server 1.4.4.)

- The message menu opens as soon as the message's options arrive; the
  reactions row waits 0.8 s at most (in topics it held the menu up to
  half a minute). The server keeps each chat's reaction list for 10
  minutes.
- Sticker packs that showed their first letter get a picture: the pack's
  own thumbnail, else one of its stickers (the server asks for the pack
  once).
- Reading is local first: the newest message on screen, once the list is
  still, counts as read; the chat list's count drops at once, and the
  server is told through the outbox (`/seen`, kept in queue.json), also
  later when it was read offline.
- Reactions: the POST answers within half a second with the message's
  reactions (all of ours with Premium), which the app shows; reactions
  still on their way are laid over polls (`withPendingReactions:`), so
  one no longer shows, goes and comes back.
- Preloads don't pile up: the forum preload is noted when it's sent and
  only one runs at a time (several 30 s ones ran at once); the server
  runs one preload per session (`busy` answers retry later), at most 3
  topics; the app preloads 3 topics a forum, not 5.
- The open chat's pictures and media go first (`setFocus:` on RGImages
  and RGMedia): another screen's picture download is put back in the
  queue when the shown one needs its slot, other screens' automatic
  media downloads stop (they start again when shown), and at most 2
  automatic ones download at once.
- Emoji pictures come as one pack from the server (`GET
  /api/v1/emoji/pack`, `?info=1` for its version, no login needed;
  `[RGImages updateEmojiPack]` on the first launch, before login too,
  after login and on coming back; asked again a minute later while the
  server is still making it), kept for good in Application
  Support/RGEmoji (Clear Cache leaves it). It holds the ~3,050 emoji
  iOS 6 lacks (and its people, 👍 🙏 💪...: iOS 6 drew them with pale
  skin, Telegram's are yellow) (about 6 MB): Apple's with the server's `EMOJI_SET=apple`,
  else Telegram's pictures the server made (`/emoji/prepare`). Not in
  the app itself: they're Apple's / Telegram's artwork. Whenever the chats show without it or while one downloads (its version
  is a fingerprint of its contents, so that's rare), a "Preparing emoji" screen
  (`RGPrepareView` in RGAppDelegate) shows the download (MB, a bar;
  waiting for the server / unpacking / can't reach the server) and goes
  when it's done; Later hides it and the download goes on. Emoji iOS 6 has are drawn with the phone's
  Apple Color Emoji (`nativeEmoji` in RGTextView, once per emoji).
- A GIF that isn't on the phone shows the download arrow (a tap loads
  the GIF, and its preview if needed).
- A topic no longer opens empty without its loader: a kept answer
  without messages isn't shown, and an empty answer without a version
  (Telegram didn't give the messages) keeps the loader and asks again.
- Reactions are laid over answers for 10 s (in topics Telegram's answers
  lagged behind); an earlier one a newer tap replaced is dropped.
- Topics preload in rounds: unread ones first, 3 per request, up to 12 a
  forum, 50 messages each (data only, no media); the server takes each
  topic's details from the topic list and waits while the open chat
  asks for something.
- Emoji in message text are drawn as pictures (`RGTextView text:
  entities:emoji:font:color:`, a run delegate's room per emoji, drawn in
  `drawEmoji`): the ones iOS 6 lacks always, all of them in texts with
  more than 8. iOS 6's text engine took ~30 ms to measure each emoji, so
  a topic with a 140-emoji message never showed (every refresh started
  measuring again). Messages carry `emoji` ([offset, length, picture,
  old], `emojiRanges` in emoji.js).
- Rows measured in the background go into a pool later runs take from;
  a run overtaken by a newer list stops, unless nothing is shown yet.
- With Premium, tapping someone else's reaction no longer takes ours
  back for a moment (chat answers carry `premium`).
- No default server: a fresh install opens on the login screen, which
  asks for the address. Phones that logged in before keep theirs.

## 1.4.3

Topics, faster. (Needs server 1.4.3.)

- Topics in big groups open in a moment: they no longer take up to a
  minute
- Topics and topic lists are kept and preloaded like chats, so they open
  at once
- The chat list shows which topic a group's last message is in
- Fixed: photos and videos showed 0% until sent when picked from the
  photo library; they show their upload again
- The sticker panel loads Favorites and Recent first, then the pack
  covers from the newest pack; archived packs aren't listed
- Fixed: a chat with a message that has 8 or more different reactions
  crashed the app when it showed that message
- Emoji pictures load on their own, so a chat full of new emoji no longer
  holds up photos and other pictures 
- A chat whose pinned banner shows up after it opened stays at the last
  message instead of ending up a little above it

## 1.4.1

Mentions without a @username. (Needs server 1.4.1.)

- The @ suggestions in groups also offer people who have no @username;
  picking one puts their first name in, and it's sent as a mention of
  them (it links to them and notifies them, like in Telegram)

## 1.4.0

Search in a chat. (Needs server 1.4.0.)

- Search Messages in a chat info's "..." menu: results as you type, with the match in
  bold; a result opens the chat there
- A strip under the header says which match it is ("3 of 12") and steps
  to the older (▲) or newer (▼) one; ✕ closes it
- @ suggestions in groups also match names ("@Богд" offers Bogdan's
  @username), in any alphabet
- A new app icon

## 1.3.1

Offline sending, better. (Needs server 1.3.1.)

- The chat list shows a chat's waiting message as its last one, with a
  clock (a red "!" when it wasn't sent), and moves the chat up by when it
  was written, until it's sent
- Photos and videos sent from the queue show from the phone, without a
  download button, also when the app was closed before they went; they
  stay in the cache like other pictures until Clear Cache
- Photos and videos show how much is uploaded, in the row over the box
  and on the waiting message
- The chat list's title says "Updating..." while it catches up (after
  opening the app or getting a connection back) and "Waiting for
  network..." without one; "Chats" again once it's live

## 1.3.0

Offline sending. (Needs server 1.3.0.)

- Messages, replies, photos and videos, stickers and GIFs sent without a
  connection wait on the phone with a clock and go in their order once
  the server can be reached, also after the app was closed
- Photos and videos keep uploading after leaving the chat, and for a few
  minutes after leaving the app
- A message the server refuses says "Not sent"; a tap offers Try Again
  or Delete (a waiting one: Try Now or Delete)
- A message whose answer got lost isn't sent twice when it's tried again

## 1.2.1

- A date line no longer comes again after every service message ("You
  pinned a message") or the "Unread messages" line on the same day

## 1.2.0

Pinned messages. (Needs server 1.2.0.)

- The pinned bar steps through all of a chat's pins: "Pinned message #N"
  shows the pin closest above where you are (the latest at the bottom), a
  tap goes there and then shows the one before it, and scrolling brings
  the right one back
- The pin icon on the bar (a pin with a list beside it) opens **Pinned**:
  the chat's pinned messages as bubbles, each with Go to Message
- The menu scrolls when it's taller than the screen (the version line
  went under Log out)
- A tall GIF or video playing in its tile no longer spills over the rows
  above and below (it's clipped to the tile again)
- Fixed a crash while a chat's messages were measured (it happened
  opening a topic): text widths are measured with CoreText now

## 1.1.18

Fixes and housekeeping. (Server 1.1.18 for the photo viewer's paging; the rest works with 1.1.17.)

- GIFs in chats play by themselves once they're on the phone and in view
  (they waited for a tap when auto-download was off, and one coming into
  view while 3 played never started)
- Photos and videos you just sent show from the phone, without a download
  button (and a sent video plays without downloading it again)
- Video messages: dragging along the ring moves in them (the chat took the
  drag for scrolling, and the ring jumped back), and playing ones no longer
  make scrolling lag (their round shape is a still cover now, not a mask
  redrawn on every frame)
- Less lag while scrolling past videos, GIFs and video messages: players
  start once the list stops, the file is read in the background, and the
  phone isn't asked again and again whether a file is there
- A video message with only reactions on it has no bubble (the reactions
  sit under the circle, like a sticker's)
- Clear Cache in the menu: a ring of what the phone keeps (Images,
  Stickers, Video Messages, GIFs, Other Media), each with its size and a
  checkmark, and Clear Selected. The chats kept for opening at once stay
- Opening a chat with 100+ unread messages opens at the "Unread messages"
  line (the messages around it; newer ones load while scrolling down), and
  the chat no longer jumps up after opening at the line
- One version number in the menu and Settings (the app's and the server's
  are the same)
- The photo viewer goes on past the first photos: more load at either end
  while swiping (it stopped when Telegram answered with only one side)
- Video messages' time sits lower, at the circle's edge; the menu's profile
  is centered under the status bar
- Emoji pictures are never cleared (they're the same for good)
- The login screen follows the dark theme
- Photo posts (with a caption, comments or reactions) are at least 230 pt
  wide, others 220 pt
- Settings > Advanced > Server: change the server address (it logs out of
  the old one and deletes what's kept from it)

## 1.1.17

Includes the website's 1.0.x (already the app's way: forum counts from
their topics, its own previews, times in the phone's time zone) and
1.1.0-1.1.2. From now on the app and the website share one version
number. (Needs server 1.1.17.)

- Stickers in chats, without a bubble: video stickers move, animated
  (Lottie) ones show their still picture. A tap opens the sticker's pack:
  Add / Remove N Stickers, and a tap on one there sends it or adds it to
  (removes it from) Favorites; holding shows it big
- The smiley between the box and Send opens stickers and GIFs in the
  keyboard's place: Recent (Favorites with Edit, then Recently used), My
  GIFs, and each of your packs as tabs at the bottom; search stickers by
  emoji or word, or GIFs on the GIF tab (more load as you scroll). A tap
  sends (as a reply when one is set up); holding a sticker shows it big,
  holding a GIF offers Add to / Remove from My GIFs. The last tab is
  remembered, the lists show at once next time (kept on the phone, then
  refreshed), pack covers load first, My GIFs come 30 at a time, and GIFs
  play while in view
- One paperclip instead of the camera and the paperclip, for more room in
  the box: Take Photo or Video / Choose Existing
- The message menu adds Add to / Remove from Favorites for a sticker and
  Add to / Remove from My GIFs for a GIF

## 0.9.8

Includes the website's 0.9.0-0.9.8 (0.9.8: a security check of the app
and its server API). (Needs server 1.1.16.)

- Send photos and videos, like the website: the camera button takes a
  photo or video, the paperclip picks up to 10 from your albums at once.
  Picked ones wait in a row over the box (a ✕ takes one away; videos show
  their progress while the server prepares them). What you type becomes
  the caption; several go as an album
- Info: tap the chat's name or picture. A person: phone (Call or Copy),
  @username, bio, Notifications; under "..." Send Message, Add to / Edit /
  Delete Contact, Share Contact, Block / Unblock. A group or channel: its
  description, link (Copy / Share Link), members; under "..." Send Message,
  Share Link, Join / Leave. Both: shared photos and videos, voice messages,
  files and links
- In groups, a sender's name or picture opens their info
- Reactions: pills under the message (a tap puts or takes back yours), and
  a row of them on top of the message menu, with Telegram's pictures (kept
  on the phone)
- The message menu is the app's own now, in iOS 6's glossy, half
  see-through look: iOS 6's own turned into a list where taps hit the wrong
  button when it had many options. Its top row has your most used
  reactions, and > opens all of them
- Typed text no longer runs into the right end of the message box
- Holding Send sends later: In 1 Hour, Tonight, Tomorrow at 9:00, or a time
  you choose. "N scheduled messages" over the box opens them as bubbles
  (photos and videos too), each with Send Now and Delete
- Drafts: what you typed stays when you leave the chat (Telegram keeps it,
  so other devices see it), and comes back with its reply. In the list only
  "Draft:" is red, the text is gray
- The reply trail: after jumping to a replied message, ↓ goes back to where
  you were (step by step), then to the latest

## 0.8.2

(Needs server 1.1.15.)

- Video messages play with sound (in 0.8.1 they stayed silent)
- Voice and video messages play one after another: when one ends, the
  next voice or video message in the chat plays
- A video message goes on playing (its sound) when it scrolls out of view
- Voice messages show their waveform, filling in as they play; drag along
  it (or tap) to move in it. Music gets a line to move in while it plays

## 0.8.1

Includes 0.8.0. (Needs server 1.1.15.)

- Videos: a tap loads them (the percentage on the picture, ✕ to stop),
  then they play in iOS's player
- GIFs loop in the bubble; a tap opens them bigger, still looping
- Video messages are circles that loop silently once they're on the phone;
  a tap plays one with sound right there, a ring around it showing how far
  it has played (a tap pauses)
- Voice messages and music play in the bubble (play / pause and the time
  played); a voice message goes on to the next one
- Files open in iOS's preview (PDF, Office, pictures, text...), or Open
  In... another app
- Auto-download (Settings) takes media too, within the website's limits
  (10 MB for videos and GIFs, 1 MB for the rest)
- Save in the message menu: a photo, a video, or all of an album's
  ("Save 4 Photos", "Save 3 Media"); videos are loaded first if needed
- Holding a photo in the viewer: Save Image, Go to Message, Reply, Delete
- The digits in the list's unread badges back half a point to the left

## 0.7.5

Includes 0.7.0 to 0.7.4. (Needs server 1.1.14.)

- Folders: tabs above the chat list (All and your folders), Folders in the
  menu to make, edit (name and chats in a short box with a search line,
  so Delete is near) and delete them; holding a folder's tab edits it
- The search bar and folder tabs hide while you scroll down and come back
  as soon as you scroll up
- Archived Chats: a row on top of the list opens them; hold it to Hide it
  (it's then in the menu, and Unhide is on its screen)
- Holding a chat: Pin / Unpin (each list has its own pins), Move Up /
  Move Down among the pins, Archive / Unarchive, Add to Folder (✓ where
  it is already, or a New Folder with it)
- Mentions and reactions: a round @ and ♥ above ↓ with their count; each
  tap goes to the next one. Chat rows show a red ♥ badge too. They're marked read once they're on screen,
  not when the chat opens
- "Unread messages": a chat opens right at the line before what's new
  (no stop at the bottom first), and it stays there while the chat is open
- Going to a message that isn't loaded (a search result, the pinned
  banner, a reply far up) loads the messages around it at once, instead
  of paging back until it timed out; newer ones load as you scroll down,
  and ↓ goes back to the latest
- The online dot no longer blinks out when a chat is tapped
- Search: a message result opens the chat right at that message, and the
  words found are bold in the results; the folder tabs step aside while
  searching, and the results' titles follow the dark theme
- The @ badge in the chat list shows its "@" again, beside the new ♥
- @ suggestions while typing in a group: members with a username, a tap
  puts the name in
- Topics in groups: the topic list (unread counts, @, ♥, pins, closed
  topics locked; no pictures, like Telegram's), each topic a chat of its
  own, with "Topics" to go back
- Comments under channel posts: "N comments" (with the website's icon
  and arrow) at the bottom of the post opens them, with the post on top
- Tall photos and videos keep a sensible width (at least 200 pt), cropped
  to fit in the chat; the viewer shows them whole
- A chat opening with nothing kept: the loader stays in the middle until
  the messages show (the empty list's top loader looked like it jumping)
- Pull to refresh in the chat list is iOS 6's own again

## 0.6.2

Includes 0.6.0 and 0.6.1. (Needs server 1.1.13.)

- Settings (in the menu, or a tap on your profile there): Dark theme, the
  website's dark look across the app; Auto-download photos (they load by
  themselves as they come into view, with the ✕ to stop one); Log Out
- Edit profile: name, bio and @username; Choose a New Photo (take one or
  pick one, then iOS's Move and Scale crops it); a tap on your photo shows
  all of them ("1 of 4", swipe), and holding one offers Save Image and
  Delete
- The menu has icons, and a smaller profile at its top; your profile is
  kept on the phone, so it shows offline too
- New Group (a name and members ticked from your contacts, with a search
  line) and New Channel (a name and a description) from the menu; Create
  opens the new chat
- A chat opening with nothing kept: its loader stays in the middle and
  goes at once when the messages come, instead of sliding up
- Pull to refresh in the chat list uses the app's loader
- Quotes are one block, like Telegram's: a tinted background and one bar
  down the side (it broke between lines), and their last letters are no
  longer cut off
- Fixed: messages (often a bot's) could show someone's profile photo
  instead of their own picture; pictures kept on the phone start over once
- The search bar's magnifier matches the website's

## 0.5.7

Includes 0.5.0 to 0.5.6.

- Search at the top of the chat list: chats by name, then messages in all
  your chats (more load as you scroll); a message opens its chat there
- The menu (☰, top left) slides in from the left like the website's: your
  profile photo, name, @username and phone, Log out, and the versions
- A chat with nothing kept yet opens on its background with a loader in
  the middle, and a loader shows above the first message while older
  ones exist (scrolling into the top shows it while they come)
- The chat list and the chats you open are kept on the phone: the app
  opens on them at once, also without internet, then brings them up to
  date (the newest 100 messages of the last 60 chats)
- The newest messages of the chats on screen, the top 15 and the pinned
  ones load before you open them, so they open at once; a channel opens
  with its Mute bar
- Chats load 100 messages at a time, the next 100 when 25 are left above
- Smooth scrolling: answers are read and messages measured in the
  background, only the rows that changed are replaced, once the list has
  really stopped; scrolling into the top with older messages ready stops
  there and shows them at once
- Jumping to an old message (the pinned one, a reply) works however far
  back it is (up to 3,000 messages)
- One loader for media: the website's dark circle with an arrow, then a
  turning ring with a ✕ that stops the download; in chats and in the
  photo viewer, which shows a blurry preview while the photo loads.
  Offline, the loader keeps turning and the download starts once the
  phone is back online
- Fixes: the sender's picture on the last message of each day, photos
  without a caption have no tail and round corners, the time goes at the
  end of a long message's last line when it fits,
  no white boxes on a tapped chat row, a dark bar behind the photo
  viewer's counter
- Formatted text: bold, italic, underline, strikethrough, code, quotes and
  spoilers (tap to reveal)
- Links open in Safari; t.me links, @mentions and mentions open the chat in
  the app (a t.me post link opens it at that post)
- Groups and channels you're not in show a Join button; channels you only
  read show Mute / Unmute instead of the message box

(Needs server 1.1.12.)

## 0.4.1

Includes 0.4.0.

- Replies show the message they answer; tap the quote to jump to it
  (older messages load until it's there)
- Tap a message (or beside it) for its menu: Reply, Copy, Forward, Pin or
  Unpin, Edit and Delete (for everyone or for me), only what Telegram
  allows for it
- Swipe a message left to reply
- Reply, Edit and Forward show a strip above the message box; the X
  cancels
- Forward: pick a chat (only ones you can post in), add a comment if you
  like, and send
- The pinned message shows under the header; tap it to jump there

(Needs server 1.1.10.)

## 0.3.3

Includes 0.3.2.

- The photo viewer zooms like the website's: pinch up to 4x, double tap
  for 2.5x and back, moving around within the photo's edges
- "N of total" at the top, with who sent the photo and when
- Swipe left and right through all of the chat's photos (more load as you
  go; only the ones next to the shown photo stay in memory)
- Photos and videos show a small picture before their preview in the chat
  list

(Needs server 1.1.9.)

## 0.3.1

- Albums show as one message with a photo grid, like Telegram's, with the
  caption under it
- Videos show their preview picture with a play mark (in albums too);
  playing them comes later
- Each photo of an album loads on its own (tap its download button)

(Needs server 1.1.8.)

## 0.3.0

- Profile photos in the chat list, beside group messages and in the chat
  header (letters until they arrive)
- Photos in chats, with their caption: a blurry preview first, tap to load
  (the download button), tap again to open it full screen
- The full-screen viewer: pinch or double tap to zoom, tap to close
- Photos and profile photos are kept on the phone, so they show at once
  next time

(Needs server 1.1.7.)

## 0.2.1

- Letter circles beside others' messages in groups, in each sender's color
- The chat's circle on the right of the chat header
- Saved Messages shows a bookmark instead of a star

(Needs server 1.1.6 for the senders' own colors.)

## 0.2.0

- The iOS 6 look of the website: glossy blue bars, bubbles with
  Telegram's corners and tails, the chat background
- A round blue send button with a paper plane
- Mute and pin icons in the chat list

## 0.1.1

- A sent message shows at once, with a clock until Telegram confirms it
- A round ↓ button above the message box goes back to the latest messages
- Read ticks look like Telegram's
- The message box's text is centered
- Fixed crashes after sending a message and while loading older messages
- If the app crashes, it offers to send a crash report to the server on the
  next launch (only where the app stopped, no messages)

## 0.1.0

- Chats: messages in bubbles, grouped like Telegram, with date lines,
  sender names in groups and service messages
- The chat's status under its name (online, last seen, members)
- Live updates while a chat is open; older messages load while scrolling up
- Sending messages (the keyboard stays open); the reason shown where you
  can't post

## 0.0.1

- Log in with your Telegram account (phone, code, two-step password) through
  a Retrogram server
- The chat list: live, with unread counts, ticks, drafts and online dots
- Its own iOS 6 style icon
