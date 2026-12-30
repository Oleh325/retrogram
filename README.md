# Retrogram

A Telegram web client for old iPhones, built for iOS 6 (iPhone 4S) and other
32-bit iPhones that can run it. iOS 3 support is paused for now.

Telegram's apps and libraries need 64-bit devices, and every iPhone up to the
iPhone 5 is 32-bit. Retrogram is a **thin client**: a Node server runs
Telegram's own library (TDLib) for each user, and the phone only receives
light server-rendered HTML that works in Safari 6.

**Current version: 1.22.4**

## Features

- Sign in to Telegram: phone number → login code → two-step verification password
- Profile photos for chats and group members (letter avatars as fallback)
- Photos in chats: a blurred preview right away, a download button for the
  real photo, and tap again for full screen (pinch or double-tap to zoom,
  swipe for the previous/next photo, with an "N of total" counter; hold a
  photo for Save image, Go to message, Reply or Delete). Albums (several photos or videos
  sent together) show as one bubble with a grid.
- Search: chats by name and messages in all chats, as you type; a message
  result opens its chat at that message
- Search in a chat (Search messages on its info, under Send message): results with the match
  in bold; a result opens the chat there, with ▲ / ▼ to step through the
  matches
- Chats in common ("Groups" on a person's info page, after Links): the groups and channels you share with them
- The chat list loads more chats as you scroll down
- Folders (tabs above the chat list; create and edit them from the menu) and
  archived chats; hold a chat to pin it, archive it or add it to a folder
  ("Add to folder" lists your folders). Each folder has its own pinned
  chats; pinned chats can be moved up and down. Hold Archived chats to hide
  it (pull down at the top of the list to see it)
- Send photos and videos: the camera button takes one (or picks one), the
  paperclip picks several from the library (an album); the text becomes
  the caption, and big videos are compressed on the server first
- Reactions under messages (tap to add or take back yours, "React..." in the
  message menu), with Telegram's own emoji pictures; emoji newer than iOS 6
  show as Telegram's pictures too (Twemoji where Telegram has none)
  instead of empty boxes
- In the app: double-tap a message to react with your quick reaction
  (Settings > Chat List), bot keyboards and the buttons under bot
  messages, and Transcribe for voice and video messages (Telegram
  Premium, or Telegram's free weekly tries)
- A blue dot on the picture of people who are online (chat list)
- Unread reactions to your messages: a ♥ badge and a button that jumps to them
- Scheduled messages: hold Send to send later; see, send now or delete them
- Locations (app): a map of a shared place, venue or live location (tap: open it in Maps); send your location, a place picked on the map, or your live location for 15 minutes, 1 hour or 8 hours (it keeps moving with the phone, also in the background, until it ends or you stop it)
- Music plays as a playlist of the chat's songs, with a player (cover, slider, previous / next, the list) from the Now playing strip; music, voice and video messages go on in the background and when locked, with the lock screen's and headphones' controls; Music in the info's Shared media; Voice Messages there also lists video messages and plays them in a row; Save puts voice messages, music and files in the app's Documents folder (or another: Settings > Media > Save Files To) (app)
- Replies to one photo or video of an album (app: swipe on that photo, hold it in the viewer, or select it and tap Reply); Select has ✕ and the count at the top, Save and Delete beside them, Reply and Forward at the bottom; a reply's quote shows the photo, and jumping to it lights that photo up
- Polls and quizzes: vote (one or several answers), take a vote back, see the results and who voted, the right answer and its explanation, add an option, stop a poll; create one with all of Telegram's settings (website: Create a poll on the chat's info or the attach page; app: the paperclip)
- Drafts: unsent text stays in the box (and syncs with your other devices)
- Stickers: shown in chats (video and animated stickers move while
  they're on screen; animated ones are drawn on the server), and sent from the smiley next to the
  message box: favorites, recently used and your sticker sets, or search
  by emoji or word. Hold a sticker to see it big; tap one in a chat to see
  its pack (add or remove it, send from it, add to favorites)
- GIFs: send your saved GIFs, or search for one (Telegram's GIF search);
  hold one (in the picker, in a chat or opened big) to add it to or remove
  it from My GIFs
- Chat info: tap a chat's name or picture (or a sender's in a group) for its profile (phone, username,
  bio or description, link, members), notifications, contact editing,
  sharing, blocking, and its shared photos, voice messages, files and links
- Videos and video messages play (iOS's player), GIFs loop in the chat, voice
  messages and music play in the bubble with a progress bar, and files
  (PDF, Office, iWork, text...) open in iOS's preview. A tap downloads
  the file to the server first, with the progress on its button
- Topics: groups with topics open at their topic list (unread counts, closed
  topics locked), and each topic works like a chat
- Channel comments: "N comments" under a post opens its discussion, with the
  post on top; you can comment without joining (unless the group requires it)
- Mentions: "@" badge on chats that mention you, an "@" button that jumps to
  the mention, and @username suggestions while typing in groups (by @username or by
  name: "@Bog" also offers Bogdan); people without a @username are offered
  too, and picking one puts their first name in as a mention of them
- The chat header shows "online" / "last seen", "typing...", or the number
  of members; an "Unread messages" line marks where you stopped reading
- Menu (☰) with your profile photo, name, @username and phone, the version,
  Settings and Log out
- Settings: edit your profile (name, bio, @username, profile photo from the
  camera roll), dark theme, and auto-download of media (photos, and videos,
  GIFs, voice messages and files up to Telegram's size limits; otherwise
  they load when tapped); theme and media settings are per device
- Create groups (pick members from your contacts) and channels, from the menu
- Your profile photos: crop a new one before it's set ("Move and Scale"),
  browse all of them ("1 of 4", swipe), hold one to download or delete it
- In the app, several Telegram accounts (up to 3): the menu lists the others under your profile (a tap switches) and Add Account; each keeps its own session and chats
- Others see you online while the app or a chat page is open, "typing..." while you type and "sending a photo..." while one uploads; voice and video messages you haven't played are marked (a dot, a blue waveform) and playing them tells the sender
- In the app, holding a chat's picture in the list peeks at it on a card over the blurred list, without marking anything read (a tap opens it); the hold menu has Mark as read / unread
- In the app, the date floats at the top while a chat scrolls; a tap on it goes to that day's first messages
- In the app, a chat's picture on its info opens all of a person's,
  group's or channel's pictures to swipe through
- Chat list photo/video messages show a small thumbnail with the caption
- Chat list with last message ("You:" / sender name; in the app only in
  groups, with kinds of messages and file names in blue), time,
  read ticks, pinned chats, and an unread badge (blue, or gray for muted
  chats), refreshed every few seconds
- Chats: message bubbles grouped like Telegram (same sender, under 15 minutes
  apart), sender names and avatars in groups, read ticks, "Forwarded from",
  date separators, and labels for media and service messages. Older messages load into the top
  of the same list as you scroll up (or tap "Older messages").
- Send text messages without reloading the page; the keyboard's Go key
  sends. New messages appear live while a chat is open.
- The message bar stays at the bottom of the screen, and a ↓ button jumps to
  the latest message
- Replies show a quote of the original; tapping it jumps there
- Tap a message (or the space beside it) for Reply, Forward, Pin/Unpin, Edit
  and Delete (only what Telegram allows for it); swipe left to reply; hold to
  select and copy text
- Forward to chats you can post in, with an optional comment
- In the app, voice and video messages can be recorded (hold the mic in an empty box; a tap switches between voice and video), and files can go as one group or one by one
- Link previews (site, title, description, picture) under messages with a link
- In the app, a picked photo can be cropped and drawn on before sending (tap it over the box), photos and videos can be hidden with a spoiler or go as files (uncompressed: "..." > Send as Files), a reply can quote a piece of the message (Reply with Quote), and holding a reaction lists who reacted (pills show the pictures of who left them when there are few)
- In the app, voice and video messages play at 1x, 1.5x or 2x (the button on the Now playing strip; the choice is kept)
- In the app, groups' info has Add Members (people and bots from your chats, contacts, or anyone found by name or @username, where Telegram lets you add people), and the message menu has Seen By for our recent messages in small groups (who read it, and when)
- In the app, Select (in the message menu, or holding a message) picks up to 100 messages (an album's photos one by one too) to forward together or delete (for everyone and / or for you, where Telegram allows); the message box grows to several lines (Return adds a line, the Send button sends), and selected text can be formatted before sending (Format: bold, italic, underline, strikethrough, spoiler, monospace, links), also when editing
- In the app, messages sent without a connection wait on the phone with a clock and go once it's back (also after the app was closed), and photos and videos keep uploading after you leave the chat
- Pinned messages: the bar at the top of a chat steps through all the pins (the one closest above where you are; a tap goes there, then shows the one before), and its pin icon opens a page with all of them as bubbles
- Formatted messages (bold, italic, code, spoilers...), clickable links, and
  @mentions that open the user or chat (t.me links open inside Retrogram)
- Chats where you can't post show why instead of the message box (with
  Join for groups and channels you're not in); channels you only read have
  a Mute / Unmute button there, like Telegram
- Opening a chat marks it as read, also on your other devices
- Multi-user: anyone can sign in with their own account, and each visitor gets their own session
- Optional instance password to make an instance invite-only
- Works with JavaScript off; JavaScript only refreshes the chat list

## How it works

- **Server:** Node, Express and [tdl](https://github.com/eilvelia/tdl) with
  `prebuilt-tdlib`.
  - Each visitor gets a random session cookie and their own TDLib client and
    data folder.
  - Idle clients are closed and reopened from disk when needed, so they don't
    use memory while nobody is looking.
- **Phone:** plain HTML pages with forms. A small script polls the server
  for changes and sends messages without page reloads. There are no
  WebSockets, no frameworks and no build step.
- **HTTPS:** Retrogram uses a normal Let's Encrypt certificate. Old phones
  trust it once they have:
  - [TLSFix](https://github.com/ObscureMosquito/TLSFix), a jailbreak tweak
    that gives iOS 3–9 modern TLS
  - updated root certificates from [tlsroot.litten.ca](http://tlsroot.litten.ca/)

## What you need

- **Server:** Linux, or WSL2 on Windows, with **Node.js 26** (18 or later works),
  `openssl` and **ffmpeg** (`sudo apt install ffmpeg`: it converts voice
  messages, GIFs and some videos so iOS 6 can play them; without it those
  show an error, everything else works).
- **Telegram API credentials** (`api_id` and `api_hash`) from
  [my.telegram.org](https://my.telegram.org) → API development tools.
- **A domain name** for the HTTPS certificate. Let's Encrypt doesn't issue
  certificates for LAN IPs, but a free [DuckDNS](https://www.duckdns.org)
  name pointing at your LAN IP works, and you don't have to open any ports.
- **On each iPhone:**
  1. A jailbreak with TLSFix installed from Cydia.
  2. The updated root certificates from tlsroot.litten.ca: open it in
     Safari and install the "Unsigned iOS Bundle", which works on any iOS
     version.

## Local setup

### 1. Install

```bash
git clone https://github.com/Oleh325/retrogram.git
cd retrogram
npm install
cp .env.example .env
```

Fill in `TG_API_ID` and `TG_API_HASH` in `.env`. Leave `APP_PASSWORD` empty
for an open instance, or set one to make it invite-only.

### 2. Get a certificate

1. **DuckDNS:** create a name (e.g. `NAME.duckdns.org`), set its IP to your
   computer's LAN IP (e.g. `192.168.1.20`), and copy your token.
2. **Issue the certificate** with [acme.sh](https://github.com/acmesh-official/acme.sh)
   using the DNS challenge.
   - `--keylength 2048` gives an RSA key; old iOS can't verify ECDSA.
   - `--server letsencrypt` is needed because acme.sh uses ZeroSSL by default.

   ```bash
   curl https://get.acme.sh | sh -s email=you@example.com
   export DuckDNS_Token="your-token"        # keep this on one line
   ~/.acme.sh/acme.sh --issue --dns dns_duckdns -d NAME.duckdns.org --keylength 2048 --server letsencrypt
   mkdir -p data/le
   ~/.acme.sh/acme.sh --install-cert -d NAME.duckdns.org \
     --key-file "$PWD/data/le/privkey.pem" \
     --fullchain-file "$PWD/data/le/fullchain.pem"
   ```

3. **Point Retrogram at it** in `.env`:

   ```
   TLS_HOST=NAME.duckdns.org
   TLS_CERT=data/le/fullchain.pem
   TLS_KEY=data/le/privkey.pem
   ```

Let's Encrypt certificates last 90 days. acme.sh renews them through cron;
in WSL, cron usually isn't running, so run `~/.acme.sh/acme.sh --cron` every
couple of months. Retrogram picks up the renewed certificate without a restart.

> **No domain?** `npm run certs` creates a private CA and a certificate for
> `TLS_HOST` (which can then be a LAN IP). Each phone has to install the CA
> from `http://<TLS_HOST>:8080/ca.crt`. Use this for development only: never
> ask other people to install your CA.

### 3. Start

```bash
npm start
```

It should report `[public certificate]`. The app listens on HTTPS port 8443;
HTTP port 8080 only redirects to it.

### 4. Open it on the phone

Go to `https://NAME.duckdns.org:8443/`. iOS 5 and 6 open it as it is (they
support TLS 1.2). If Safari says **"Cannot Verify Server Identity"**, the
phone doesn't know Let's Encrypt's root certificate yet (iOS only trusts it
from about iOS 10): install the updated root certificates from
[tlsroot.litten.ca](http://tlsroot.litten.ca/) (the "Unsigned iOS Bundle"
works on any iOS version), or tap Continue for this session. iOS 3 and 4
also need the **TLSFix** tweak (Cydia) for modern HTTPS.

### Running on Windows with WSL2

Phones can't reach WSL2 directly. On Windows 11 you can turn on
`networkingMode=mirrored` in `%UserProfile%\.wslconfig`. On **Windows 10**,
forward the ports from Windows instead, in PowerShell as Administrator:

```powershell
$ip = (wsl hostname -I).Trim().Split(' ')[0]
netsh interface portproxy add v4tov4 listenaddress=0.0.0.0 listenport=8080 connectaddress=$ip connectport=8080
netsh interface portproxy add v4tov4 listenaddress=0.0.0.0 listenport=8443 connectaddress=$ip connectport=8443
New-NetFirewallRule -DisplayName "Retrogram" -Direction Inbound -Protocol TCP -LocalPort 8080,8443 -Action Allow -Profile Private
```

- Your Wi-Fi network must be set to **Private** in Windows for the firewall
  rule to apply.
- Use the **Windows** LAN IP (from `ipconfig`) as the IP of your DuckDNS name.
- WSL's own IP can change after a reboot. When the phone stops connecting,
  run `netsh interface portproxy reset` and the lines above again.

### Troubleshooting

- **Phone can't resolve the domain:** your router may block public names that
  point to private IPs ("DNS rebind protection"). Allow your DuckDNS name.
- **Certificate warning on the phone:** check that the address you opened
  matches `TLS_HOST`, and that the root certificates from tlsroot.litten.ca
  are installed.
- **"Invalid TLS certificate or key" at startup:** the certificate request
  failed and left empty files behind. Run the acme.sh commands again.

## Deploying on a VPS

For a public instance on an Ubuntu/Debian server (Ubuntu 22.04 or 24.04), with Retrogram serving HTTPS itself on 443 (port 80 redirects to
it and answers Let's Encrypt's renewal check), no reverse proxy:

1. Get a domain (or a free DuckDNS name) and point its **A record** at the
   server's IP. Open ports **80** and **443** in the provider's firewall
   (on Oracle Cloud: the subnet's security list; `install.sh` opens them in
   the server's own firewall too).

   A free server that fits: Oracle Cloud's Always Free Ampere A1 (ARM:
   everything Retrogram uses has ARM builds), with Ubuntu 24.04. When A1
   is out of capacity, the free VM.Standard.E2.1.Micro (x86, 1 GB RAM, with
   Ubuntu 22.04: Oracle doesn't offer 24.04 for it) works for a few people: `install.sh` then adds 2 GB of swap and sets
   `MAX_ACTIVE=8` and `SEND_VIDEO_MAX_MB=300`. Moving to a bigger server
   later is copying `/opt/retrogram/data/` and changing the DNS.
2. On the server, as root:

   ```bash
   git clone https://github.com/Oleh325/retrogram.git /opt/retrogram
   cd /opt/retrogram
   DOMAIN=retrogram.example.org EMAIL=you@example.org bash deploy/install.sh
   ```

   The first run installs Node.js, ffmpeg and certbot, creates the
   `retrogram` user and `/opt/retrogram/.env`, and stops. Put your
   `TG_API_ID` and `TG_API_HASH` into `.env`, then run the same command
   again: it gets a Let's Encrypt **RSA** certificate, installs the
   `retrogram` systemd service (`deploy/retrogram.service`) and starts it.
3. Phones open `https://retrogram.example.org/` (see "Open it on the
   phone" above for the root certificates if Safari shows a warning).

What it sets up:

- The service runs as the unprivileged `retrogram` user (allowed to bind
  ports 80/443), can only write to `data/`, and restarts on failure.
- Certificates renew automatically (certbot's timer). Renewals use
  Retrogram's own port 80 (`data/acme/`), so it never stops for them, and
  `deploy/certbot-deploy-hook.sh` copies the new certificate to `data/le/`,
  where Retrogram picks it up without a restart.
- **Updating:** run `deploy/install.sh` again (same `DOMAIN`/`EMAIL`): it
  pulls the code, reinstalls packages and restarts the service.
- **Logs:** `journalctl -u retrogram -f`.
- **Backups:** `data/` holds the users' sessions and the server secret.
  Keep it private; backing it up means backing up other people's
  Telegram logins.

## Configuration

All settings go in `.env` (see `.env.example`):

| Variable | Default | Meaning |
|---|---|---|
| `TG_API_ID`, `TG_API_HASH` | required | Telegram API credentials, shared by all users of the instance |
| `APP_PASSWORD` | empty | If set (8+ characters), the instance is invite-only |
| `PORT` | `8443` | HTTPS port |
| `HTTP_PORT` | `8080` | Landing page and redirect to HTTPS |
| `TLS_HOST` | | The name the certificate is for; links and redirects use it |
| `TLS_CERT`, `TLS_KEY` | | Let's Encrypt full chain and key (RSA). Without them, the private CA from `npm run certs` is used |
| `TLS_LEGACY` | `0` | `1` also accepts TLS 1.0, for stock iOS 3/4 without TLSFix (weak) |
| `MAX_ACTIVE` | `20` | TDLib clients running at once (~30–50 MB RAM each) |
| `IDLE_MINUTES` | `10` | Close a client after this long without requests |
| `SESSION_TTL_DAYS` | `30` | Log out and delete sessions unused for this long |
| `LOGINS_PER_IP_HOUR` | `10` | New sign-ins per IP per hour |
| `FILES_MAX_MB` | `500` | Downloaded files kept per session; files unused for 7 days are deleted |
| `MEDIA_MAX_MB` | `200` | Largest video, audio or file that can be played or opened |
| `EMOJI_SET` | (empty) | `apple`: emoji pictures are Apple's, downloaded by the server once at start (npm's `emoji-datasource-apple`, ~100 MB; Apple's artwork, not part of Retrogram: serving it is your choice). Empty: Telegram's where it has them, else Twemoji's |
| `SEND_VIDEO_MAX_MB` | `2000` | Largest video that can be sent from the phone (big ones are compressed on the server first) |
| `FFMPEG` / `FFPROBE` | `ffmpeg` / `ffprobe` | The programs that convert media for iOS 6, if they aren't on the PATH |

## Privacy and security

- The server keeps each user's Telegram session in `data/sessions/`. Whoever
  runs the server could access those accounts, so only sign in on instances
  you trust.
- "Log out" ends the Telegram session and deletes its data from the server.
  Sessions unused for `SESSION_TTL_DAYS` are logged out and deleted.
- Each visitor's session and files are kept apart: folders are named by a
  keyed hash of the cookie, and every file and media request is checked to
  stay inside the visitor's own folder.
- Everyone on an instance shares its `api_id`. If someone abuses it, Telegram
  can ban the `api_id` for everyone, so the server limits logins per IP,
  sending (20 messages a minute), other actions (60 a minute: reactions,
  pins, drafts...) and new groups/channels (5 an hour) per session.
- Pages can't be framed by other sites, don't send their address to the
  sites links open, and every form needs a per-session token. Files from
  Telegram are only shown in the browser when they're a safe type (never
  as HTML), and ffmpeg only reads real audio/video formats.
- Each session's waiting uploads are capped (4 GB), and big media is
  limited by `MEDIA_MAX_MB` / `SEND_VIDEO_MAX_MB`.
- Never commit `.env` or `data/`.

## Credits

Emoji pictures: Apple's when the server's operator sets `EMOJI_SET=apple`
(the server downloads [emoji-datasource-apple](https://github.com/iamcal/emoji-data)
itself; Apple's artwork is not part of Retrogram), else Telegram's own
where Telegram has them (fetched through your session); otherwise
[Twemoji](https://github.com/jdecked/twemoji) (graphics licensed under
[CC-BY 4.0](https://creativecommons.org/licenses/by/4.0/)). The app
downloads the pictures from your server once as one pack (never in the
published app) and keeps them, and draws emoji iOS 6 has with the
phone's own font.

Animated stickers and emoji are drawn on the server with
[dotlottie-web](https://github.com/LottieFiles/dotlottie-web) (ThorVG,
MIT).

## Roadmap

What's planned until 1.0.0 and after is in [ROADMAP.md](ROADMAP.md).

## Versioning

`X.Y.Z`: **X** is a major release, **Y** a new feature release, and **Z**
bugfixes and improvements. The version is shown in the menu (☰).

| Version | Changes |
|---|---|
| 1.18.2 | Refactoring and checks: `npm run check` (ES5 and Safari 6 rules for the website, language tables, iOS 6 APIs in the app, the server's limits and logging); the server's routes and the app's chat screen split into smaller files; shared helpers instead of copies; the leftover iOS 3 code and unused code removed; profile edits now count toward the per-minute action limit |
| 1.18.3 | Fixes: a chat read in the app now stays read on Telegram (the server confirms the read, the app retries until it does); a paused voice message stays in Now Playing while you record; progress shows on your own unheard voice messages; the message menu opens at once; a visible ✕ in search boxes in the dark theme. New: glossy bubbles (Settings > Appearance) |
| 1.19.0 | Chat appearance (app): Settings > Appearance is its own page with a chat preview; chat backgrounds (colors, gradients, Telegram's wallpapers and patterns, a photo of yours, blurred or not), your and their bubbles' colors, text size, bubble corners, glossy bubbles; chats' own themes and backgrounds from Telegram |
| 1.19.1 | App color (the app's blues in another hue: bars, buttons, badges, links), Telegram's patterns over colors of your choosing with an intensity slider, reaction faces in a chat's preview (peek), Appearance fixes |
| 1.20.0 | Custom emoji, shown (app): Telegram's custom emoji as pictures in messages, folder names, reactions and topic icons (text-colored ones in the text's color), a message of one custom emoji big and moving, a tap opens its pack (Add / Remove) |
| 1.20.1 | Emoji picker and custom emoji, sent (app): the sticker panel in three parts, Emoji (recently used, every emoji by group, and with Premium a tab per custom emoji pack; a search by keywords), Stickers and GIFs, emoji iOS 6 lacks and custom ones shown as pictures in the message box and sent as Telegram's custom emoji; custom emoji reactions tappable, and with Premium any custom emoji in the reaction grid; with "unread unmuted chats first", muted chats with an unread mention or reaction go up too; a chat opened at the unread line stays there while it loads |
| 1.20.2 | Animated emoji and Emoji Packs (app): custom emoji in the chat and topic lists; a setting (Settings > Media) to play custom emoji in messages and the lists, a few different ones on screen at a time; Emoji Packs in Settings (reorder by holding and dragging, a tap opens the pack), and custom emoji pack tabs in the panel move the same way; drafts keep formatting and custom emoji; fix: custom emoji in the message box shown right (no stand-in under them, the right place and size) |
| 1.20.3 | Formatting in the chat list (app): previews in the chat and topic lists show bold, italic, underline, strikethrough, monospace and (hidden) spoilers, also in drafts; fix: no empty space under formatted text in the message box after a new line |
| 1.21.0 | Sending music and files (app): the paperclip's Music sends songs from the iPod library (title, artist, cover), File sends files from the app's Documents folder (iTunes File Sharing, saved files) and, where the phone allows it, its other folders; "Open in Retrogram" from other apps sends a file to a chat you pick; Telegram links (invites, posts, sticker packs, tg:// links from other apps) open in the app |
| 1.21.1 | Previews on files: file rows show the file's thumbnail, songs their cover in the play button (with the download / play icon over it), and a picture sent as a file (JPEG, PNG, GIF, WebP, up to 10 MB) opens in the photo viewer, also in Shared Media's lists; app and website |
| 1.21.2 | Shared Media's music and voice rows are round play buttons (on the cover / the video message's preview); files of a group can be selected one by one; the double tap reacts only when both taps land together, never from buttons; HEIC pictures sent as files open in the viewer; Save Image keeps the picture as it came (the original file for pictures sent as files); Select saves files, music and voice messages too; saved songs carry their cover, title and artist |
| 1.22.0 | Hashtags and cashtags are tappable: they search the chat for the tag, with All Chats and Public Posts (public channels' posts with it) as other scopes; on the website the chat's search page has the same three; bot commands (/start) are sent with a tap |
| 1.22.1 | Fixes: a chat opened at the unread line no longer jumps up when scrolled; after forwarding, Back returns to the chat the forward came from; the reaction menu has all of Telegram's regular reactions, also offline |
| 1.22.2 | Smoother app: a busy chat no longer stutters while it updates (new rows measured in the background, dates worked out quickly, photo previews made off the main thread with a smooth blur, upload progress redrawn at most twice a second); a performance log in Settings > Experimental to send to the developer |
| 1.22.3 | Bot menu: a ≡ button and "/" suggestions list a bot's commands; a bot's buttons hide while typing; messages deleted on another device disappear (and fade out when on screen) |
| 1.22.4 | Message details: room under a closing quote, channel post views and signatures, the original date and a go-to button on forwards in Saved Messages, tinted selection; chats open at a message right away; correct unread counts on folder tabs |
| 1.18.1 | App: managing groups and channels, part 2 (invite links with limits, expiry and approval, who joined by each; recent actions; restricting one member; transferring ownership; discussion groups; converting to a supergroup); a supergroup shows its old basic group's messages (with replies and reactions); admin titles as colored pills on bubbles; restricted members don't get options they can't use; a bigger group photo circle; Add Members has its words; titles in member lists |
| 1.18.0 | App: managing groups and channels, part 1 (picture, name, description, public or invite link, permissions and slow mode, admins and their rights (also viewing them; custom titles, shown in chats), removing members, removed users, join requests, history for new members, topics, signatures, saving content, reactions (all, none or chosen), auto-delete, deleting); new group photos under their service lines; the chat header's status line uses all the room |
| 1.17.0 | The Replies chat: "View in chat" under each reply opens the comments at it; reactions go to the comment itself; Mute / Unmute instead of the message box; no "bot" in the header; its picture is a reply arrow on blue, like Telegram's; Saved Messages' bookmark is wider |
| 1.16.2 | App: photos, GIFs and videos turn sideways with the phone (the viewers and the video player; the rest stays upright) |
| 1.16.1 | App: video messages in the info's Voice Messages, played there one after another; Select in Shared media like the chat's (Save, Delete, Show in Chat, Forward); saving voice, music and files to a folder (Settings > Media > Save Files To); music with a cover inside plays; voice / video messages go on and show on the lock screen in the background |
| 1.16.0 | App: music as a playlist with a bigger player (cover, slider, previous / next, the chat's songs); music, voice and video messages play on in the background and when locked; lock screen and headphone controls |
| 1.15.0 | App: locations (maps of places, venues and live locations; send your location, a picked place, or a live location for 15 min / 1 h / 8 h); replies to one photo of an album, with the photo in the quote and lit up when jumped to; photos in reply quotes; holding an album's photo selects just that photo; Reply in Select |
| 1.14.1 | Reactions show at once with your picture on them and don't vanish for a moment; a post's reactions update when you come back from its comments; after peeking a chat, a tap on another chat opens that one, not the peeked one; search results' second line closer to the name, no longer cutting off g and y; in comments, reacting to the post reaches the channel post and shows at once; long comment threads open at the first comment; no faces on channel reactions; no connection keeps the kept chats instead of logging out |
| 1.14.0 | The app in Ukrainian, Polish, German, French, Spanish, Norwegian and Japanese (Settings > Appearance > Language; also the server's statuses, previews, service messages and errors; Telegram's own translations where Telegram has the words); unread chats first (Settings, pinned chats stay on top); a country picker with flags on the login screen; cache limits (Keep Media, Maximum Size); folder and archive lists kept on the phone |
| 1.13.2 | The code screen names the next way ("Send the code by SMS", "Call me with the code") with Telegram's wait; folder tabs in Forward to...; recent searches (hold: Remove from Recent); fixes: a topic's @ button coming back, more than 100 profile photos (and round from the first to the last), one tap reveals all of a message's text spoilers (covered again on leaving), choosing the photo to replace by its picture |
| 1.13.1 | Saving to a "Telegram" album in Photos; editing a photo or video message: its caption, and replacing its photos / videos (Telegram can't add photos to a sent album) (app) |
| 1.13.0 | Spoilers and replies: photos and videos sent with a spoiler stay covered until a tap (app and website); a tap on the reply strip offers Select Quote and Reply in Another Chat, on the forward strip Hide Sender's Name and Change Recipient; a tap on a reply's quote lights up the quoted words; replies to another chat's message show their quote (app) |
| 1.12.1 | Simpler pinned and scheduled lists (just the bubbles; a tap opens Go to Message / Unpin or Send Now / Delete), recording closes the keyboard, pinch to zoom while recording a video message (app; the server applies the zoom) |
| 1.12.0 | Recording and link previews: voice and video messages recorded in the app (hold the mic; a tap switches to video; slide left to cancel, up to lock); link previews under messages (app and website); several files sent as one group, shown as one message, or one by one ("..." > Send Separately); the fire heart in the quick reaction list |
| 1.11.0 | Sending, better: a picked photo can be cropped and drawn on before sending, photos and videos hidden with a spoiler or sent as files (uncompressed, under their own names); Reply with Quote (select the piece; replies quoting a piece show it in quotes); holding a reaction shows who reacted, and small counts show their pictures; unsent messages get a red ! |
| 1.10.8 | Playback speed: voice and video messages at 1x / 1.5x / 2x from a button on the Now playing strip (kept; music stays at 1x) |
| 1.10.7 | Groups: Add Members on a group's info (people and bots from your chats, contacts, and a search by name or @username; where you may add people), Seen By in the message menu (who read our message in a small group, and when); fixes: what we change on older messages (votes, reactions, edits, transcripts, bot buttons) shows at once, ↓ puts the pinned bar back on the latest pin, a checkmark instead of Send while editing, in Select a tap selects (never the message menu); a more compact message menu (two buttons a row) |
| 1.10.6 | Shared media: Save Image / Go to Message when holding a photo in its viewer, selecting in the media lists (Delete / Save / Forward), Save in a chat's Select for photos and videos |
| 1.10.5 | Chat extras: double-tap quick reaction, bot keyboards and buttons, transcribing voice and video messages (Premium), hidden topics on pull, unplayed dot on video messages |
| 1.10.4 | Fixes: message times lower, "last seen" in the phone's time zone in the app, pull to refresh really reloads, download arrows on voice and music, emoji pictures in topics, tappable names in service lines, bare video messages in channels, @ / ♥ in topics, quicker reaction list, menu over Now playing, reacting doesn't stop a video message, mentions on screen lit and counted |
| 1.10.3 | In the app, the date floats at the top while a chat scrolls; a tap goes to that day's first messages |
| 1.10.2 | Unplayed voice and video messages marked (blue waveform), played ones reported; online / typing / sending a photo shown to others; Peek (hold a chat's picture in the app's list); Mark as read / unread in the hold menu |
| 1.10.1 | The app's sidebar scrolls; other accounts show their unread count |
| 1.10.0 | Several accounts in the app (up to 3): switch in the sidebar, Add Account, each with its own session and kept chats |
| 1.9.2 | Chats in common on a person's info page (app and website) |
| 1.9.1 | "Updating..." / "Waiting for network..." under a chat's name; pinned messages in topics; poll fixes (100%, room under the footer); service messages get marked read in the app |
| 1.9.0 | Polls and quizzes, in the app and on the website: vote, retract, results with who voted, the quiz's answer and explanation, adding options, stopping; creating a poll with every setting. Folder tabs keep their scroll after a reorder |
| 1.8.1 | In the app: separate Settings switches to turn off GIFs and video messages playing by themselves in chats (a tap still plays them) |
| 1.8.0 | In the app: a Now playing strip on every screen (play / pause, progress, a tap opens the message), playing goes on after leaving a chat (and on to the next voice / video message), a floating circle for a video message playing off screen, the "not listened" dot, an unread count on the ↓ button, messages read only once on screen; forwards of downloaded media aren't downloaded again |
| 1.7.2 | In the app: log in with a QR code (scanned from Telegram on another device); video messages show a small round picture in the chat list; logging out no longer crashes the server |
| 1.7.1 | In the app: swipe gestures in the chat list (Change Folders by default, or Pin / Read / Archive / Mute / Delete on a chat), unread counts on the folder tabs, chats marked unread, a download arrow on videos not on the phone yet |
| 1.7.0 | Reordering in the app by holding and dragging: pinned chats, folder tabs, sticker packs (Settings > Sticker Packs, or their tabs in the sticker panel) |
| 1.6.3 | Winter snow in the app's chat list bar (December and January, with a setting); GIFs no longer stop the phone's music; "View Channel" in a channel's menu |
| 1.6.2 | Chat list rows like Telegram's (no "You:" in private chats, kinds of messages and file names in blue, emoji as pictures); read counts on the phone first; topics open at their unread line; "Forwarded from" in the app (the name opens their info); profile picture galleries (on the info); no name bubble over stickers |
| 1.6.1 | Search in "Forward to..." (the list filtered at once, then Telegram's search, archived chats too); in Select, holding and sliding selects every message slid over, scrolling slowly near the list's edges; deleting the album photo that has the caption moves the caption to a photo that stays; app: emoji are all Apple's current pictures from the pack (with `EMOJI_SET=apple` the pack has every emoji, also those iOS 6 has, e.g. its old 🔥), video messages with a name or reply over them have no bubble (groups, topics), the sticker panel's pictures load top-down, older messages no longer stay on the loader at the top |
| 1.6.0 | App: Select in the message menu or by holding a message (check circles, up to 100 messages, an album's photos one by one) to forward them together, with a comment, or delete them (for everyone / for me where allowed); a message box of several lines that grows with the text (Return adds a line, Send sends); formatting before sending (select text, Format: Bold, Italic, Underline, Strikethrough, Spoiler, Monospace, Create Link..., Regular), kept when editing a message. Server: `entities` on the API's send and edit (`parseFormat`: only those kinds, http(s) links), a message's own formatting in `/msg/:mid`, `/api/v1/chat/:id/props?ids=` for a selection, id lists up to 100 |
| 1.5.0 | Every kind of service message reads right (gifts, giveaways, video chats, boosts, payments, checklists, topics, auto-delete...) and names the people in it ("Alice added Bob and Carol"); calls say missed / declined / their length; a message that is one emoji shows it big and animated (Telegram's animation, playing once; a tap plays it again; the app has a setting for a normal emoji instead); animated (Lottie) stickers move, drawn on the server |
| 1.4.4 | The app downloads the server's emoji pictures once as one pack on its first launch and keeps them (Apple's with `EMOJI_SET=apple`, else Telegram's: `/emoji/prepare` makes them for all) and draws emoji iOS 6 has with the phone's own Apple emoji, so nothing waits for one; topics full of emoji open (the app draws emoji as pictures; iOS 6 took 30 ms per emoji to measure text); the open chat's pictures and media load first; the standard reactions' pictures come with the app; GIFs not loaded yet show the download arrow; a topic no longer opens empty; topics preload in rounds (unread first, data only); reactions show at once and stay (no more on-off-on while Telegram answers); preloads no longer pile up and Telegram's emoji pictures are fetched one at a time, so a topic full of new emoji doesn't hold up everything else; message options open at once in topics (the reaction list is kept per chat and no longer holds up the menu); sticker packs whose covers stayed letters show a picture (the pack's own thumbnail, else one of its stickers, asked for once); app: reading updates the chat list's unread count at once, also offline, and the server is told when it can be reached; no default server any more (the login screen asks for one: run your own); the server logs requests slower than 3 s by route |
| 1.4.3 | Topics open fast: each topic has its own version, so a busy forum no longer makes every poll fetch the topic from Telegram again (which got slowed down to a minute); the app keeps and preloads topics and topic lists like chats; the chat list shows which topic a forum's last message is in; app: upload percentages after the photo picker (they stayed at 0%), a message with 8 or more reactions no longer crashes the chat, emoji pictures don't hold up photos (the server sends Twemoji's after 5 s while Telegram's is coming), the sticker panel loads Favorites / Recent before the pack covers, archived packs are left out |
| 1.4.1 | Mentions of people without a @username: the @ suggestions offer them, and their first name is sent as a mention by id (a link to them that notifies them); app too |
| 1.4.0 | Search in a chat (`/chat/:id/search`, from the chat's info; a result opens the chat there with a strip that steps ▲ / ▼ through the matches); @ suggestions also by name (any word of it, any alphabet); app too, with a new app icon |
| 1.3.1 | App: the chat list shows a chat's waiting message (clock / "Not sent") and places the chat by its time; sent photos and videos show from the phone also after a restart (the API's send answers `sent` ids); upload percentages; "Updating..." / "Waiting for network..." in the list's title |
| 1.3.0 | App: offline sending (messages, replies, photos and videos, stickers wait on the phone with a clock and go in order once online, also after a restart; "Not sent" with Try Again / Delete when refused) and uploads that go on after leaving the chat or the app; the server doesn't send a repeat twice (`client_id`) |
| 1.2.1 | App: no "Today" line repeated after each service message (pin notices) or the unread line on the same day |
| 1.2.0 | Pinned messages: the pinned bar steps through all of a chat's pins (closest above where you are, a tap goes there and then shows the one before it), and its pin icon opens a Pinned page of bubbles (`/chat/:id/pinned`); app too |
| 1.1.18 | App fixes (server: `dir=older` / `newer` for the photo viewer): GIFs in chats play by themselves once downloaded, photos and videos just sent show from the phone, video messages can be dragged along their ring, less lag while scrolling past videos, a Clear Cache page with a ring of what's kept by kind, opening at the unread line in chats with 100+ unread, a themed login screen, the server address in Settings > Advanced |
| 1.1.17 | App API for app 1.1.17 (the app and the website share one version number from now on): stickers in messages (`sticker`: still / anim pictures, set), the sticker and GIF picker (`/api/v1/stickers/tabs`, `/list`, `/pack`), favorites, My GIFs and packs (`POST /api/v1/stickers/favorite|gif|pack`) and sending them (`/api/v1/chat/:id/sticker`); My GIFs 30 at a time, and a picked GIF's file for the app to play (`/api/v1/gif/<file>/<unique id>`, only GIFs the picker offered) |
| 1.1.16 | App API for app 0.9.8: sending photos and videos (`/api/v1/chat/:id/upload`, then `media` tokens on send) and scheduled sends (`schedule`), reactions on messages and `/react`, drafts (`draft` in the chat answer, `/draft`), leaving a group (`/leave`; `canJoin` / `canLeave` in the info), the scheduled list (`/scheduled`, Send now / Delete), chat info (`/api/v1/chat/:id/info`, contact, block, share) and shared media (`/info/photos|voice|files|links`). Security: sending a scheduled message now and deleting a contact count as actions; crash reports are also capped at 30 an hour in all. Emoji pictures from Telegram are trimmed to what's drawn (`?v=tg2`: the unicorn reaction was half the size of the others) |
| 1.1.15 | App API for app 0.8.1: messages carry `media` (kind, `/media` link, ready, size, duration, name), GIFs and video messages are preview tiles too, `/media?as=video` gives a GIF as an MP4 for the app to loop; voice messages carry their `waveform` (0-31 values) for app 0.8.2 |
| 1.1.14 | App API for app 0.7.5: chat lists by folder and the archive (with the folder tabs and the Archived chats row), the hold sheet's actions, topics, comments, folders (edit, save, delete), unread mentions and reactions, the unread line, @ suggestions; action errors as JSON for the app |
| 1.1.13 | App API: settings and profile (`/api/v1/settings`, profile, photo upload already cropped by the app, photo delete), contacts, new group / channel; `/file` answers 404 to a link whose `?u=` names another file (a stale id), instead of sending that other picture |
| 1.1.12 | App API: search, @usernames / t.me links and mentions to chats, Join and Mute, formatted text (entities), your photo in the state, preloading chats (`/api/v1/preload`), bigger batches (`?n=`); for app 0.5.6 |
| 1.1.10 | App API: reply quotes, the pinned message, message actions (`/api/v1/chat/:id/msg/:mid`, delete, pin), replying, editing and forwarding when sending, forward targets; for app 0.4.1 |
| 1.1.9 | App API: the chat's photos for the app's viewer (`/api/v1/chat/:id/media`), photo message ids, chat list thumbnails, for app 0.3.3 |
| 1.1.8 | App API: album ids and video preview tiles, for app 0.3.1; video messages: no bubble around our own in the dark theme, no longer pushed off the right edge or with extra room below |
| 1.1.7 | App API: profile photos and photo messages (sizes, inline preview, file links) for app 0.3.0 |
| 1.1.6 | App API: sender and chat colors, Saved Messages flag in chats (for app 0.2.1's circles) |
| 1.1.5 | App crash reports: the app can send where it stopped (only with the user's OK), printed in the server log |
| 1.1.4 | App API: a chat's messages (live), older messages and sending, for app 0.1.0 |
| 1.1.3 | A JSON API (`/api/v1`) for the native iOS 6 app (`ios/`): login and the chat list |
| 1.1.2 | Removing or adding a GIF in My GIFs updates the GIF list right away |
| 1.1.1 | Sticker packs (tap a sticker in a chat: add / remove the pack, send from it), hold a sticker to see it big, Favorites and Recently used apart (Edit removes favorites; the message menu adds them), sticker search by emoji or word, hold a GIF to add to / remove from My GIFs; the smiley is centered; chat search no longer fails on chats without messages |
| 1.1.0 | Stickers and GIFs: stickers show in chats (WebP as pictures, video stickers animated while on screen, animated stickers as a still), and the smiley next to the message box opens a panel to send stickers (recent, favorites, your sets) and GIFs (saved ones, or search) |
| 1.0.2 | Times and dates in your phone's time zone (daylight saving included), not the server's |
| 1.0.1 | Long links in chat list previews end with "..." instead of running under the unread badge |
| 1.0.0 | First public release (https://retrogram.duckdns.org/). Fixes from the full pass on the 4S: the send button schedules while "Choose a time" is open (no separate Schedule button); forum groups' unread count comes from their topics (Telegram's own count stayed up after the topics were read); holding Send no longer selects the bar for Copy; Send always sends (also with a reply open) and never closes the keyboard; a photo seen in the viewer shows in the chat without its download button; Choose a new photo opens the picker without Safari's file control; read ticks are green again in the light theme; topics show their own unread reactions and mentions (♥ in the topic list, ♥ and @ buttons in the topic), and a forum's ♥ and @ in the chat list come from its topics |
| 0.9.8 | Release preparation: security review (security headers, action limits, upload quota, safer ffmpeg input), VPS deployment kit (`deploy/`: install script, systemd service, certificate renewal while running), no more HTTP landing page (plain HTTP redirects to HTTPS) |
| 0.9.7 | Message drafts: what you typed but didn't send stays in the box (with its reply) when you come back, also on your other devices, and the chat list shows "Draft:" |
| 0.9.6 | "Chats" from a chat goes back to the list you came from (All, a folder or the archive), scrolled to that chat |
| 0.9.5 | Unread reactions to your messages: a ♥ badge in the chat list and a ♥ button in the chat that jumps to them; scheduled messages: hold Send to send later (quick times or iOS's date and time picker), and a list of scheduled messages (shown like the chat) with Send now and Delete |
| 0.9.4 | Photo viewer shows who sent the photo and when; a chat opened at an older message loads newer ones as you scroll down (then goes live); comments start from the first one; the ↓ button goes back along the replies you followed before going to the latest; in chats, iOS's tap-the-status-bar scroll to the top is undone (it took taps on the chat's name); tapping "Chats" scrolls the chat list to the top |
| 0.9.3 | Online dot on people's pictures in the chat list; hold a video for Save video, Reply, Delete (and Go to message on the info page); tap a sender's name or picture (or the name in "… joined the group") in groups and comments for their info, and Back returns to the chat; service messages in the chat list say who; comments open at the top |
| 0.9.2 | Reactions: shown under messages (tap one to add or take back yours) and "React..." in the message menu; reactions and emoji newer than iOS 6 (and skin tones, combined emoji) shown with Telegram's own pictures (Twemoji where Telegram has none) instead of boxes |
| 0.9.1 | Chat info (tap the chat's name or picture): profile, phone, username, bio or description and link, notifications, add / edit / delete contact, share contact or link, block, members, and shared photos and videos, voice messages, files and links (loading more as you scroll; hold a photo or link for more) |
| 0.9.0 | Sending photos and videos: a camera button and a paperclip that picks several from the library (an album), with a caption, upload progress and previews; big videos compressed on the server like Telegram does (up to 2 GB), iPhone videos sent with the right orientation; Saved Messages title centered |
| 0.8.1 | Photo viewer: hold a photo for Save image, Go to message, Reply and Delete; photo bubbles exactly as wide as the photo (even margins), and photo corners only round where they meet the bubble's edge, like Telegram |
| 0.8.0 | Watching and listening: videos and video messages play in iOS's player, GIFs loop in the chat (a tap opens a playing one bigger), voice messages and music play in the bubble (with a progress bar to seek, and the next voice message plays after one ends), files download and open in iOS's preview; download / play icons like Telegram; "Auto-download media" with Telegram's size limits; ffmpeg converts what iOS 6 can't play |
| 0.7.5 | Photos already downloaded show right away, also with auto-download off; auto-download also loads the photos of the post at the top of its comments |
| 0.7.4 | Topics in groups (topic list, each topic a live chat, closed topics read-only) and comments under channel posts (read, comment, with the post on top); channel posts all on the left with the author's signature and "N comments" in the bubble; captions under photos evenly padded |
| 0.7.3 | Pin / Unpin chats from the hold sheet, and Move up / Move down among the pins, with separate pins in All, the archive and each folder (a folder's existing pins now show); hold Archived chats to Hide it (pull down at the top of All to reveal it, scroll down to hide it again) or Unhide it; folders keep their pinned chats when edited (before, editing a folder or adding/removing a chat dropped its pinned chats) |
| 0.7.2 | Typing fixes: long action sheets (many folders) scroll; @ suggestions in a short scrolling box that keeps the message box above the keyboard (also with a reply strip); in a short chat the message box sits just above the keyboard, not near the top |
| 0.7.1 | Fixes: the hold sheet stays open after letting go and has "Add to folder" (then a list of folders); the @ button stays until you've seen the mention and steps through several; folder tabs scroll sideways; chat and contact pickers are a short scrolling box with search; Save / Delete / Create above long lists; the menu scrolls by itself, with the version at its end; Archived chats icon centred |
| 0.7.0 | Folders and archived chats; mentions (badge, jump, suggestions); online / last seen / typing in the header; unread messages line |
| 0.6.2 | Crop a new profile photo before setting it; browse, download and delete your profile photos |
| 0.6.1 | Create groups and channels; longer bio for Premium (and a wrapping bio box); photo uploads no longer fail on reused connections |
| 0.6.0 | Settings: edit profile (name, bio, username, photo), dark theme, auto-download photos |
| 0.5.5 | Mute / Unmute button at the bottom of channels you only read |
| 0.5.4 | Read-only chats show why (and Join) instead of the message box; formatted text, clickable links and @mentions |
| 0.5.3 | Performance: chats update only the messages that changed, pages are gzipped (about 7× smaller), lighter drawing for smoother scrolling |
| 0.5.2 | The message box always stays above the keyboard (swipe to reply, Reply/Edit from the menu, replying to older messages) |
| 0.5.1 | Faster, smoother loading of more chats (20 at a time, appended, with a loading row; the next batch is preloaded) |
| 0.5.0 | Search (chats and messages), chat list loads more as you scroll, menu sidebar with profile, version and log out |
| 0.4.1 | Swipe left to reply; forward with a comment, only to chats you can post in; tap beside a message for its options; message time no longer touches the bubble edge |
| 0.4.0 | Replies (quotes, jump to the original), message actions (reply, forward, pin, edit, delete), pinned message banner |
| 0.3.3 | Photo viewer counter and swiping between the chat's photos; thumbnails for photo/video messages in the chat list |
| 0.3.2 | Pinch to zoom, double-tap zoom and panning in the photo viewer |
| 0.3.1 | Albums show as one message with a photo grid (videos as preview tiles); Telegram-style download button on each photo |
| 0.3.0 | Profile photos; photos in chats (tap to load, full-screen viewer), cached on the server and the phone |
| 0.2.2 | Fix the oversized Saved Messages icon in the chat header and the bubble tail covering group avatars; phones now always get the newest styles and script after an update |
| 0.2.1 | Smoother chat list scrolling (only changed rows update, never mid-swipe); chats open with the latest 75 messages, and older ones load 50 at a time when 25 are left above the screen |
| 0.2.0 | iOS 6 look: glossy bars, letter avatars, mute-aware badges, pins, grouped bubbles with tails, read ticks, paper-plane send button, smooth jump to latest |
| 0.1.1 | Older messages load into the same list, sending without a page reload (the keyboard's Go key sends), sent status shows right away, fixed message bar and jump-to-latest button on iOS 5+, address bar reachable again at the top of a chat, version footer only on the chat list |
| 0.1.0 | Chat view: read messages with paging, send text, live updates, mark as read |
| 0.0.2 | Readable error for invalid certificate files |
| 0.0.1 | First version: login, chat list, multi-user sessions, Let's Encrypt HTTPS |

## Project layout

```
src/server.js         middleware, error pages, HTTPS + HTTP servers
src/routes/           the routes by area (common.js: what they share)
src/api.js            the app's JSON
src/sessions.js       visitor sessions, per-session TDLib clients, limits, cleanup
src/telegram.js       one TDLib client: login state machine, chat cache
src/tgutil.js         its helpers that need no session
src/appAuth.js        optional instance password
src/views/            server-rendered HTML (chat list, chat page, media, login, avatars, icons)
src/media.js          ffmpeg conversions for iOS 6 (voice, GIFs, videos)
public/app.js         polling, older messages and sending, for the chat list and the open chat
public/style.css      styles (iOS 6 under .ios6)
scripts/make-certs.js private CA fallback
scripts/check-*.js    the checks `npm run check` runs (with ESLint)
deploy/               VPS install script, systemd service, certbot hook
TESTING.md            the release checklist for the iPhone 4S
```

Rules for contributors (iOS 6 target, ES5, security) are in
[CLAUDE.md](CLAUDE.md). Run `npm run check` before committing (after
`npm install`, which brings ESLint).
