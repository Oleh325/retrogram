# Retrogram release checklist (iPhone 4S, iOS 6)

The full pass before a release: go through it on the 4S against the
server that will be released. Tick what works, note what doesn't.

## Setup and login
- [ ] `http://<domain>/` redirects to HTTPS, which opens without warnings
- [ ] Log in with phone, code (and 2FA password if set); wrong code shows an error
- [ ] Log out deletes the session; logging in again works

## Chat list
- [ ] Previews, times, ticks, unread / muted badges, ♥ and @ badges level with each other
- [ ] Online dot; "Draft:" in red; service messages say who
- [ ] Scrolling loads more chats; tapping "Chats" scrolls to the top
- [ ] Folder tabs (scroll sideways), archive (hide / pull down to reveal / unhide)
- [ ] Hold a chat: Pin / Unpin, Move up / down, Archive, Add to folder
- [ ] Search: chats and messages; a result opens the chat at the message
- [ ] Menu sidebar scrolls by itself; Settings, Folders, New group / channel

## Chat
- [ ] Opens at the unread line or the bottom; older messages load scrolling up
- [ ] Opened at an older message: newer load scrolling down, then it goes live
- [ ] Send text (Go key and the send button, also with a reply open; the keyboard stays open); ticks green in the light theme; reply (sheet, swipe left); edit; delete; forward; pin
- [ ] Hold Send (no Copy menu): schedule (quick times; Choose a time, then the send button); scheduled list: send now / delete
- [ ] Draft stays after leaving and coming back
- [ ] @ suggestions in a group; @ and ♥ buttons jump through mentions / reactions
- [ ] ↓ goes back along followed replies, then to the latest
- [ ] Reactions: tap a pill; React... grid; Telegram's emoji pictures; ❤️‍🔥
- [ ] Header: typing / online / last seen; tapping the name opens the info
- [ ] Status bar tap doesn't jump the chat to the top
- [ ] Read-only channel: Mute / Unmute; Join where offered

## Media
- [ ] Photos: tap to load, auto-download setting, viewer (zoom, swipe, "N of total", sender and time); photos swiped to show in the chat after closing
- [ ] Viewer hold: Save image, Go to message, Reply, Delete
- [ ] Albums; video (play, hold menu), GIF (loops, opens bigger), video message
- [ ] Voice messages (next one plays on), music (seek), files (download, open)
- [ ] Send: camera button, paperclip (several = album, caption), big video (compressing %)
- [ ] Stickers in chats: regular, video (moves while on screen), animated (still); with a reply / in a group
- [ ] Smiley: panel opens (keyboard closes), Recent / sets / GIFs tabs, send a sticker (also as a reply), saved GIF, GIF search (more while scrolling), tapping the box closes it
- [ ] Stickers: Favorites / Recently used (Edit removes), search by emoji and word, hold to preview (closes on release, doesn't send), tap a sticker in a chat: pack (add / remove, send, favorite); message menu: Add to Favorites; hold a GIF (picker, chat, viewer): My GIFs add / remove; no blue selection box over the preview

## Topics, comments, info
- [ ] Forum group: topic list, topic chat, closed topic; the list's unread count matches the topics; ♥ on topics with new reactions, ♥ / @ buttons in the topic
- [ ] Channel post comments: opens at the first comment, write a comment, back
- [ ] Chat info for a person, group and channel; shared media lists; edit contact; block; share
- [ ] Sender name / picture in a group opens their info; Back returns to the chat

## Settings
- [ ] Dark theme; auto-download media; edit name, bio, username; profile photo (Choose a new photo opens the picker directly; crop, gallery)

## Server (after deploying)
- [ ] `systemctl status retrogram` is active; `journalctl -u retrogram` has no errors
- [ ] `sudo certbot renew --dry-run` succeeds while Retrogram runs
- [ ] A reboot brings the service back
