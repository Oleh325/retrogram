'use strict';

// Small inline SVG icons (iOS 6 Safari renders inline SVG). They use
// currentColor, so CSS sets their color. Our own simple shapes.

const { raw } = require('./html');

function svg(viewBox, body, cls) {
  return raw('<svg class="icon ' + cls + '" viewBox="' + viewBox + '" width="16" height="16" aria-hidden="true">' + body + '</svg>');
}

// Paper plane, for the send button.
const send = svg('0 0 24 24', '<path fill="currentColor" d="M2.5 20.6 22 12 2.5 3.4 2.5 10.2 15.5 12 2.5 13.8z"/>', 'icon-send');

// Pin, for pinned chats.
const pin = svg('0 0 16 16', '<path fill="currentColor" d="M10.6 1.4 14.6 5.4 13.2 6.1 10.9 8.4 11.3 11.6 10.3 12.6 7.5 9.8 3.2 14.1 1.9 14.1 1.9 12.8 6.2 8.5 3.4 5.7 4.4 4.7 7.6 5.1 9.9 2.8z"/>', 'icon-pin');

// A pin with a list beside it (1.2.0, Telegram's "pinned messages"):
// the pinned bar's button that opens all of them. The pin leans right, so
// the lines get longer downwards; its corners are rounded by an outline.
const pinList = svg('0 0 24 24', '<path fill="currentColor" stroke="currentColor" stroke-width="1.1" stroke-linejoin="round" d="M9.54 4.26 13.14 7.86 11.88 8.49 9.81 10.56 10.17 13.44 9.27 14.34 6.75 11.82 2.88 15.69 1.71 15.69 1.71 14.52 5.58 10.65 3.06 8.13 3.96 7.23 6.84 7.59 8.91 5.52z"/><path fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" d="M15 7h7M12.5 12h9.5M9 17h13"/>', 'icon-pin-list');

// Crossed-out speaker, for muted chats.
const mute = svg('0 0 16 16', '<path fill="currentColor" d="M2 5.5h2.6L8 2.5v11L4.6 10.5H2z"/><path stroke="currentColor" stroke-width="1.5" stroke-linecap="round" d="M10.5 6l4 4M14.5 6l-4 4"/>', 'icon-mute');

// Download arrow, for photos that aren't loaded yet (in a dark circle).
const download = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" d="M12 4.5v12M6.5 11l5.5 5.5 5.5-5.5M6 20h12"/>', 'icon-download');

// Smiling face with a peeled corner, for the sticker / GIF button (1.1.0).
const sticker = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" d="M21 12.5A8.5 8.5 0 1 1 11.5 3.5c.4 0 .5 0 .5.5 0 4.5 3.5 8 8 8 .5 0 1 0 1 .5z"/><path fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" d="M8.3 14.6c1.8 1.9 5.2 1.9 7 0"/><circle fill="currentColor" cx="9" cy="10.3" r="1.2"/>', 'icon-sticker');

// Bookmark, the avatar of Saved Messages.
const bookmark = svg('0 0 24 24', '<path fill="currentColor" d="M4 21.5V4.5a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v17l-8-6z"/>', 'icon-bookmark');

// Speech bubble, for a channel post's comments.
const comment = svg('0 0 16 16', '<path fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round" d="M2.5 3.5h11v7h-6l-3 2.5v-2.5h-2z"/>', 'icon-comment');

// Padlock, for closed topics.
const lock = svg('0 0 16 16', '<path fill="none" stroke="currentColor" stroke-width="1.6" d="M5 7V5a3 3 0 0 1 6 0v2"/><rect fill="currentColor" x="3.5" y="7" width="9" height="7" rx="1.5"/>', 'icon-lock');

// Paperclip, for attaching photos and videos.
const clip = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" d="M16.5 7.5l-7.8 7.8a2 2 0 0 0 2.8 2.8l8.1-8.1a4 4 0 0 0-5.7-5.7l-8.3 8.3a6 6 0 0 0 8.5 8.5l6.4-6.4"/>', 'icon-clip');

// Camera, for taking a photo or video to send.
const camera = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round" d="M3 8h4l2-3h6l2 3h4v11H3z"/><circle fill="none" stroke="currentColor" stroke-width="2" cx="12" cy="13" r="3.5"/>', 'icon-camera');

// Microphone, for voice messages in shared media.
const mic = svg('0 0 24 24', '<rect fill="currentColor" x="9" y="3" width="6" height="11" rx="3"/><path fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" d="M6 11a6 6 0 0 0 12 0M12 17v4"/>', 'icon-mic');

// Clock, for scheduled messages.
const clock = svg('0 0 16 16', '<circle fill="none" stroke="currentColor" stroke-width="1.6" cx="8" cy="8" r="6"/><path fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" d="M8 4.5V8l2.5 1.5"/>', 'icon-clock');

// Heart, for unread reactions (white in the badge, red on the button).
const heart = svg('0 0 16 16', '<path fill="currentColor" d="M8 14s-5.5-3.4-5.5-7.3C2.5 4.6 4 3 5.8 3 6.9 3 7.6 3.6 8 4.3 8.4 3.6 9.1 3 10.2 3 12 3 13.5 4.6 13.5 6.7 13.5 10.6 8 14 8 14z"/>', 'icon-heart');

// In-chat search (1.4.0): up (older match), down (newer).
const chevronUp = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" d="M5.5 15l6.5-6.5 6.5 6.5"/>', 'icon-chevron');
const chevronDown = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" d="M5.5 9l6.5 6.5 6.5-6.5"/>', 'icon-chevron');

// An eye (1.22.4): a channel post's views, before its time.
const eye = svg('0 0 24 24', '<path fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round" d="M1.8 12C4.3 7.4 7.9 5.2 12 5.2s7.7 2.2 10.2 6.8c-2.5 4.6-6.1 6.8-10.2 6.8S4.3 16.6 1.8 12z"/><circle fill="currentColor" cx="12" cy="12" r="3.3"/>', 'icon-eye');

module.exports = { eye, sticker, send, pin, pinList, mute, bookmark, download, comment, lock, clip, camera, mic, clock, heart, chevronUp, chevronDown };
