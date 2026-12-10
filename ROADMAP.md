# Retrogram roadmap

What's planned until 1.0.0, and what comes after. Versions are `X.Y.Z`:
**Y** is a new feature release, **Z** fixes and improvements (see README).
Each release is tested on the iPhone 4S before it's committed. Keep this
file current: tick off what ships and adjust what's next.

## What iOS 6 can't do (and how that shapes the plan)

- **No microphone** in Safari 6: voice messages can't be recorded in the page.
- **The file picker only offers photos and videos** (camera roll or camera):
  documents and music can't be picked for sending.
- **Videos play fullscreen only** (iOS's own player), no inline or autoplay.
  GIFs (MP4 on Telegram) can't loop in the chat unless the server converts them.
- **Formats Safari 6 can't use**: Opus audio (voice messages), WebP, animated
  and video stickers, custom emoji. The server has to convert them, which
  needs **ffmpeg** on the server (from 0.8.0).
- **Newer emoji** (roughly 2013 and later) show as empty boxes.

## Until 1.0.0

| Version | What | Notes |
|---|---|---|
| ✅ 0.1.0–0.5.3 | Login, chat list, chats, sending, photos, albums, viewer, replies, message actions, forwarding, search, menu, performance | See the version history in the README |
| ✅ 0.5.5 | **Mute / Unmute** button at the bottom of channels you only read | Added on request after 0.5.4 |
| ✅ 0.5.4 | **Read-only chats**: no message box where you can't post (channels you don't run, restricted groups, chats you left), with the reason and a Join button where it applies. **Clickable links and mentions** in messages: formatting (bold, italic, code...), links, and `@username` mentions that open that user or chat | Uses the post-permission check from forwarding; links and mentions are Telegram "text entities" |
| ✅ 0.6.0 | **Settings**: edit profile (name, bio, @username, profile photo), light/dark theme, the photo auto-download setting (promised in 0.3.0), log out | iOS 6 can pick and upload a photo; the menu sidebar is its home |
| ✅ 0.6.1 | **Create a group / channel** | Also: Premium bio length, upload connection fix |
| ✅ 0.6.2 | **Your profile photos**: crop the photo before uploading, browse all your profile photos ("1 of 4", swipe like the media viewer), hold a photo for Download / Delete; no separate Upload button | Requested after 0.6.1 |
| ✅ 0.7.0 | **Organising chats**: archived chats, folders (switch, create, add/remove chats). **Mentions**: "@" badge for unread mentions in the chat list, jump to them in a chat, `@` suggestions while typing in groups. **"Online / last seen" and "typing..."** in the chat header. **"Unread messages" line** when opening a chat | |
| ✅ 0.7.1 | **Fixes after 0.7.0**: holding a chat keeps its sheet open after letting go; the sheet shows Archive and **Add to folder** (then a list of folders); the @ button stays until you've seen the mention (opening a chat no longer marks mentions read) and steps through several; Save / Delete at the top of folder and New group pages, with the chats or contacts in a short scrolling box with search; folder tabs scroll sideways; the menu sidebar scrolls on its own (not the chat list behind it) and its version line sits at its end; the Archived chats icon and badge centred | Reported on the 4S after 0.7.0 |
| ✅ 0.7.2 | **Typing fixes**: action sheets with many buttons (Add to folder with lots of folders) scroll instead of running off the top of the screen; @ suggestions in a fixed-height, scrollable box that keeps the message box above the keyboard (also with a reply strip); the message box no longer floats near the top of the screen in a new (short) chat | |
| ✅ 0.7.3 | **Archive and pins**: hold Archived chats to **Hide / Unhide** it (hidden, it's revealed by pulling the list down); **Pin / Unpin** a chat from the hold sheet, and move pins up / down; each folder has its own pinned chats, and pinning in one doesn't affect the others | |
| ✅ 0.7.4 | **Topics in groups** (topic list, chat per topic, posting; closed topics read-only) and **comments in channels** (read, reply, join the discussion) | Postponed from 0.7.1 until the fixes above are done. Both are message threads in TDLib: one shared piece of work |
| ✅ 0.7.5 | Fixes: photos already downloaded show right away (also with auto-download off); auto-download also loads the photos of the post atop its comments | Reported after 0.7.4 |
| ✅ 0.8.0 | **Watching and listening**: video playback, GIFs (tap to play), music, voice and video messages (listening), files (download, open in iOS's preview) | Adds ffmpeg (Opus to AAC/MP3, WebM to MP4) |
| ✅ 0.8.1 | **Photo viewer options**: hold for Save image, Go to message, Reply, Delete | |
| ✅ 0.9.0 | **Sending media**: photos and videos from the camera roll or camera, with captions and albums | |
| ✅ 0.9.1 | **Profiles**: user/group/channel info, shared media (photos, voice, files, links), edit contact, block, share | |
| ✅ 0.9.2 | **Reactions** with regular emoji (show and add), plus an **emoji fallback**: newer emoji shown as small images so they don't appear as boxes | |
| ✅ 0.9.3 | **Online dot**: a blue dot on the bottom-right of a user's picture in the chat list while they're online. **Download videos** like photos: hold a video for Save / Download, Go to message, Reply, Delete. **User info from messages**: tapping a sender's picture or name in a group or in comments opens their info page | Requested after 0.9.0. iOS 6's Safari can't save videos to the camera roll: "Save" opens the video file, which an app or tweak can take from there |
| ✅ 0.9.4 | **Getting around a chat**: the photo viewer shows the sender and time under "N of total". A chat opened at an older message (a reply, the pinned message, Go to message) also loads newer messages when scrolling down, not just older ones above. Following replies back (1 → 2 → 3) remembers the way: the ↓ button goes back 3 → 2 → 1, then to the latest | Requested after 0.9.1 |
| ✅ 0.9.5 | **Reaction badge**: like mentions, a badge on chats with unread reactions to your messages, and a button in the chat that jumps to them. **Scheduled messages**: send later (pick a date and time), and see / send now / delete the scheduled ones | Requested after 0.9.2 |
| ✅ 0.9.6 | **Back to the chat list keeps your place**: "Chats" from a chat opens the list scrolled to that chat, not to the top | Requested after 0.9.4 |
| ✅ 0.9.7 | **Message drafts**: what you typed but didn't send stays in the box when you leave a chat and come back (kept by Telegram, so other devices see it too), with "Draft:" in the chat list | Requested after 0.9.5 |
| ✅ 0.9.8 | **Release preparation**: security review and fixes, VPS deployment kit, the HTTP landing page removed | Toward 1.0.0 |
| ✅ 1.0.0 | **Stabilisation**: full pass on the 4S, security review (the server holds other people's Telegram sessions), deployment to a server, setup docs. Fixes from the pass: the send button schedules while "Choose a time" is open (no separate Schedule button); forum groups' unread count comes from their topics; holding Send no longer selects the bar; Send always sends and never closes the keyboard; photos seen in the viewer show in the chat; the profile photo picker has no Safari file control; ticks are green in the light theme; topics show their unread reactions and mentions, and a forum's badges in the list come from its topics | No new features |
| ✅ 1.0.1 | Long links in chat list previews end with "..." instead of running under the badges | Found after 1.0.0 |
| ✅ 1.0.2 | Times and dates in the phone's time zone, daylight saving included (the server runs on UTC) | Found after 1.0.1 |

## Next

| Version | What | Notes |
|---|---|---|
| ✅ 1.1.0 | **Stickers** (show and send) and **sending GIFs**: WebP stickers as PNG, video stickers as GIFs that play while on screen, animated (Lottie) stickers as their still thumbnail; a panel with recent / favorite stickers, your sets, saved GIFs and GIF search | The last web-only feature release for now |
| ✅ 1.1.1 | **Sticker packs and favorites**: tap a sticker for its pack (add / remove, send, favorite), hold to preview it big, Favorites and Recently used apart with Edit, sticker search by emoji or word, hold a GIF to add to / remove from My GIFs | Requested after 1.1.0 |
| ✅ 1.1.2 | GIF list updates after My GIFs changes | Bug fix |
| ✅ 1.1.3 | App API (`/api/v1`): login and the chat list, for app 0.0.1 | The app repeats the website's releases in order |
| ✅ 1.1.4 | App API: chats (messages, live updates, older messages, sending), for app 0.1.0 | |
| ✅ 1.1.5 | App crash reports (`POST /api/v1/crash`), for app 0.1.1 | |
| ✅ app 0.2.0 | The website's iOS 6 look in the app: glossy bars, bubble corners and tails, paper-plane send button, mute and pin icons | No server change |
| ✅ 1.1.6 / app 0.2.1 | Letter circles in the app: senders in groups, the chat header, a bookmark for Saved Messages. The website's 0.2.1 / 0.2.2 (list scrolling, paging, style fixes) are already in the app's 0.1.x | Pictures come with the website's photo releases |
| ✅ 1.1.7 / app 0.3.0 | Photos in the app: profile photos (list, groups, header), photos in chats (tap to load, cached on the phone), full-screen viewer with zoom | |
| ✅ 1.1.8 / app 0.3.1 | Albums in the app: one bubble with the website's photo grid, video preview tiles, each tile loading on its own | |
| ✅ 1.1.9 / app 0.3.3 | The app's viewer like the website's 0.3.2 / 0.3.3: zoom 1-4x, double tap 2.5x, "N of total" with who / when, swiping through the chat's photos; photo and video thumbnails in the chat list | 0.3.2 and 0.3.3 ship as one app release |
| ✅ 1.1.10 / app 0.4.1 | The website's 0.4.x in the app: reply quotes (tap to jump), the message menu (Reply, Copy, Forward, Pin, Edit, Delete), the pinned banner, swipe left to reply, forwarding with a comment to chats you can post in | App releases now take a whole website series at once |
| ✅ 1.1.12 / app 0.5.7 | The website's 0.5.x in the app: search (chats, then messages in all chats, opening the chat at the message), the menu (profile, versions, Log Out), Join / Mute / Unmute in read-only chats, formatted text with tappable links, @mentions and spoilers; kept and preloaded chats, smooth updates, the shared media loader | 0.5.1-0.5.3 (list paging, the box over the keyboard, partial redraws) were already the app's way |
| ✅ 1.1.13 / app 0.6.2 | The website's 0.6.x in the app: Settings (dark theme, auto-download photos, log out), Edit profile (name, bio, @username; a new photo cropped with iOS's own Move and Scale; your photos in the viewer, hold for Save Image / Delete), New Group (contacts with ticks and search) and New Channel from the menu. Fix: the chat's opening loader slid up as the messages came in; it now goes at once | requested 2026-12-07 |
| ✅ 1.1.14 / app 0.7.5 | The website's 0.7.x in the app: folder tabs and folder editing, Archived Chats (a row on top, hide it to the menu), holding a chat (Pin / Unpin, Move Up / Down, Archive, Add to Folder), the @ and ♥ buttons (marked read once on screen), the "Unread messages" line, @ suggestions in groups, topics, comments under channel posts. Pull to refresh in the chat list back to iOS 6's own (the user prefers it to 0.6.2's loader) | |
| ✅ 1.1.15 / app 0.8.1 | The website's 0.8.x in the app: videos (load with progress, then iOS's player), GIFs (silent MP4s looping in the bubble, at most 3 at a time; a tap opens them bigger), video messages (circles), voice messages and music (play in the bubble; a voice message goes on to the next one), files (iOS's preview, Open In...); auto-download within the website's limits; Save Video / Save Photo in the message menu; the photo viewer's hold menu (Save Image, Go to Message, Reply, Delete) | |
| ✅ app 0.8.2 | Video messages with sound, playing on off screen; voice and video messages play one after another; voice waveforms to move in (music: a line); drag a playing video message's ring to move in it | requested 2026-12-07 |
| ✅ 1.1.16 / app 0.9.8 | The website's 0.9.x in the app: sending photos and videos (a camera button, and the paperclip picking up to 10 at once; a row of picked ones, the text as their caption, an album for several), the info screen (actions under "...", Join / Leave for groups; a person's phone, @username, bio, Send Message, Notifications, Add / Edit / Delete Contact, Share Contact, Block; a group's or channel's description, link, members; shared photos and videos, voice messages, files and links), reactions (pills, a tap toggles ours, a row of the most used ones atop the app's own message menu in iOS 6's glossy look, > for all of them), a sender's name or picture opens their info, the reply trail on ↓, holding Send to send later (and the scheduled list: Send Now / Delete), drafts. A security check of the app and its API before release (like the website's 0.9.8) | |
| ✅ 1.1.17 | The website's 1.0.x (already the app's way) and 1.1.0-1.1.2 in the app: stickers in chats (no bubble; video stickers move), a tap opens the pack (add / remove, send, favorite), the smiley opens a panel in the keyboard's place (Recent with Favorites and Edit, My GIFs, your packs; search by emoji or word, GIF search), hold to see a sticker big, Add to / Remove from My GIFs and Favorites. From here the app and the website share one version number | requested 2026-12-08 |
| ✅ app 0.8.1 | The unread count's digits in chat list badges about 1/4 pt to the left (if a quarter point can't be drawn crisply, 1/2 pt: back to where they were before 0.7.5's nudge) | requested 2026-12-07 |
| after 1.1.0 | **Native iOS 6 app** (sideloaded IPA for jailbroken phones), built from 1.1.0's features. The website then stays at 1.1.x with bug fixes only | Native lists scroll smoothly, and an app can record voice and video messages, compress photos and videos on the phone, and keep uploading in the background |

## Planned releases

Agreed 2026-12-08, from everything requested so far. The website only gets
fixes now; a feature marked "website too" gets the website version as well.
Each release is still tested on the 4S before it's committed, and the order
can change.

| Version | What | Notes |
|---|---|---|
| ✅ 1.1.18 | **Fixes and housekeeping**: GIFs in chats play by themselves once they're on the phone and in view (in 1.1.17 they waited for a tap); no download button on photos and videos just sent from this phone (show them from the phone); moving in a video message by its ring (0.8.2's drag doesn't work); video messages that don't lag while scrolling; **Clear cache** in the menu (kept chats and pictures); **Server address** in Settings under Advanced (changing it logs out of the old server and clears what's kept) | Requested 2026-12-06 to 2026-12-08 |
| ✅ 1.2.0 | **Pinned messages**: the pinned bar steps through all of a chat's pins: each tap shows the pin closest above where you are in the chat (the first tap the latest, the next the one before it...), and scrolling down brings the latest back. The pin icon on the bar opens **Pinned**: only the pinned messages, drawn as normal bubbles. Website too | Requested 2026-12-08. `searchChatMessages` with the pinned filter |
| ✅ 1.3.0 | **Offline sending**: messages written without a connection are kept on the phone in their order (text, replies, photos and videos, stickers) with a clock, and sent one by one once the phone is online again, also after the app was closed. **Sending in the background**: leaving the chat (or the app, for a while) doesn't stop photos and videos uploading | Requested 2026-12-08 (offline, "definitely") and after 1.0.0 (background) |
| ✅ 1.3.1 | **Offline sending, better**: the chat list shows a chat's waiting message (with its clock) as the last one and places the chat by its time, until it's sent; photos and videos sent from the queue show from the phone also after the app was closed (no download button); upload percentages on attachments and waiting bubbles. **"Updating..."** in the chat list's title instead of "Chats" while the phone, just back online, loads what changed (back to "Chats" once it's live) | Requested 2026-12-09 |
| ✅ 1.4.0 | **Search in a chat**: find text in one chat's messages, results with the match in bold, a tap opens the chat there, step up and down through the matches. **@ suggestions by name**: "@Богд" also offers members whose name starts with it, picking one puts their @username in. Website too | Requested 2026-12-06 / 2026-12-07 |
| ✅ 1.4.1 | **Mentions of people without a @username**: the @ suggestions also offer them; picking one puts their first name in, which is sent as a mention by id (`textEntityTypeMentionName`: a link to the person that notifies them, like Telegram). Website too | Requested 2026-12-09 |
| ✅ 1.4.4 | **Fixes**: message options in topics took up to 30 s; sticker pack covers stuck on letters; unread counts update in the app at once (also offline, synced later); no default server in the app | Requested 2026-12-09 |
| ✅ 1.4.3 | **Topics, faster** (fixes): topics in big groups opened after up to a minute; topics and topic lists kept and preloaded like chats; the chat list says which topic a forum's last message is in; uploads stuck at 0% after the photo picker; a crash on messages with 8+ reactions; sticker panel: Favorites / Recent before the pack covers, archived packs hidden | Requested 2026-12-09 |
| 1.5.0 | **Service messages shown right**: every kind Telegram has (a lone animated emoji, games, payments, calls, topics, boosts, gifts...) gets its own text or look instead of a generic service line. **Animated emoji**: a message that is just one animated emoji plays it big (like Telegram), with a setting to show it as a small regular emoji instead | Requested 2026-12-09: a lone animated emoji showed as a service message |
| 1.6.0 | **Selecting messages**: a Select mode with check circles (up to 100), then Forward (all at once, with an optional comment) or Delete (for everyone and / or me where allowed); single photos of an album too. **Multi-line messages**: the box grows with the text, return adds a line (the Send button sends). **Text formatting before sending**: options on the selected text (bold, italic, underline, strikethrough, spoiler, monospace, Create link...) sent as Telegram's formatting | Requested with app 0.1.0, 2026-12-06, after 1.0.0 and 2026-12-09 (formatting) |
| 1.7.0 | **Reordering by holding and dragging**: sticker packs (in a list of your packs, `reorderInstalledStickerSets`), folder tabs (`reorderChatFolders`), pinned chats in the list (instead of Move Up / Move Down) | Requested 2026-12-07 / 2026-12-08 ("definitely" for packs) |
| 1.8.0 | **Listening**: a **Now playing** strip under the header while a voice or video message plays (pause / resume, ✕, a tap goes to the message from anywhere); in the chat the list follows a playing video message (scrolls down to the next one when it's on screen), and one that's off screen plays as a **small floating circle** under the strip, on the right; the **"not listened yet" dot** on our voice and video messages until the other person plays them; an **unread counter on the ↓ button** counting down while reading | Requested 2026-12-07 / 2026-12-08 and after 1.0.0 |
| 1.9.0 | **Polls** (very important, the user says): vote, take a vote back, see the results with percentages and who voted (where the poll shows voters); quizzes with the correct answer and its explanation. **Create polls**: question, description, options, and the settings: show who voted, allow multiple answers, allow adding options, allow re-voting, shuffle options, set a correct answer (quiz), limit the duration. Website too | Requested 2026-12-08. `setPollAnswer`, `getPollVoters`, `inputMessagePoll` |
| 1.10.0 | **Several accounts in one app**: log in to more than one Telegram account and switch between them, each with its own server session, kept chats and pictures | Requested 2026-12-07 ("a very useful one") |
| 1.11.0 | **Sending, better**: preview a photo before sending (tap it in the row over the box), crop and draw on it, send photos and videos as files (uncompressed), **quote replies** (show a quoted piece, reply with a quote), **who reacted** where Telegram shows it | Requested after 1.0.0 |
| 1.12.0 | **Recording voice and video messages** in the app (the phone's microphone and camera; Safari 6 can't). **Link previews** under messages with a link (website too) | Requested 2026-12-06 and after 1.0.0 |
| 1.13.0 | **Unread chats first** (Telegram Desktop's experimental sort) as a setting. **Languages** for Retrogram's own text, picked in Settings. **Country code picker** on the login screen: a list of countries with their flag and number prefix, so only the rest of the number is typed. **Cache limits**: a maximum cache size (the oldest media go first once it's reached) and / or deleting media older than X days, in Clear Cache. **Folders kept on the phone**: which chats are in which folder, so a folder tab shows its chats at once instead of "Loading chats..." (text, so kept for good, not cleared with media) | Requested after 1.0.0 (cache limits, folders kept, country codes: 2026-12-09) |

## After that

| Feature | Why later |
|---|---|
| Animated (Lottie) stickers that move: rendering them needs a Lottie renderer on the server (e.g. rlottie); 1.1.0 shows their still thumbnail | Easier in the app, which can render them on the phone |
| Custom emoji (show, then send) | Each is an animated/WebP sticker that needs converting; sending needs Telegram Premium. Builds on 0.9.2's emoji images |
| Reactions with custom emoji | Needs custom emoji |
| Sending music and files | The iOS 6 file picker can't open them (only with a jailbreak tweak) |
