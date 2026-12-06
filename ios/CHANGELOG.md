# Retrogram app changelog

Each version's section becomes its GitHub release notes
(`.github/workflows/app-release.yml`). Newest first.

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
