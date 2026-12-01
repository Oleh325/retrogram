'use strict';

// Avatars: the profile photo if there is one, on top of initials on a colored
// circle (shown while the photo loads, or if there's none or it fails).
// Colors follow Telegram's 7 built-in accent colors (accent_color_id 0-6:
// red, orange, violet, green, cyan, blue, pink); other ids (custom palettes)
// fall back to a color derived from the id. CSS classes .c0 to .c6.

const { html } = require('./html');
const icons = require('./icons');

function colorIndex(accentId, fallbackId) {
  if (Number.isInteger(accentId) && accentId >= 0 && accentId <= 6) return accentId;
  return Math.abs(Number(fallbackId) || 0) % 7;
}

// First letter of the first two words ("Alice Brown" -> "AB"). Array.from
// keeps emoji and other characters outside the BMP in one piece.
function initials(name) {
  const words = String(name || '').trim().split(/\s+/).filter(function (w) {
    return /[\p{L}\p{N}\p{Extended_Pictographic}]/u.test(w);
  });
  const first = function (w) {
    const ch = Array.from(w).find(function (c) { return /[\p{L}\p{N}\p{Extended_Pictographic}]/u.test(c); });
    return ch ? ch.toUpperCase() : '';
  };
  return (words[0] ? first(words[0]) : '') + (words[1] ? first(words[1]) : '') || '?';
}

// Link to a TDLib file through /file (see server.js), or '' if there's none.
function fileUrl(file) {
  if (!file || !file.id || !file.remote) return '';
  return '/file/' + file.id + '?u=' + encodeURIComponent(file.remote.unique_id);
}

// size: '' (chat list) or 'small' (next to messages in groups, header)
// photo: a TDLib file (e.g. chat.photo.small), or null
function avatar(name, accentId, fallbackId, size, photo) {
  const url = fileUrl(photo);
  return html`<span class="avatar c${colorIndex(accentId, fallbackId)}${size ? ' ' + size : ''}">${initials(name)}${url
    ? html`<img src="${url}" alt="" onerror="this.parentNode.removeChild(this)">`
    : ''}</span>`;
}

function chatPhoto(chat) {
  return chat.photo ? chat.photo.small : null;
}

// size: as for avatar()
function savedMessagesAvatar(size) {
  return html`<span class="avatar c5 saved${size ? ' ' + size : ''}">${icons.bookmark}</span>`;
}

module.exports = { avatar, savedMessagesAvatar, colorIndex, initials, fileUrl, chatPhoto };
