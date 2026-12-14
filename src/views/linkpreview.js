'use strict';

// 1.12.0: a link preview under a text message (Telegram's link_preview):
// the site, title, description and a picture, for the app (apiMessage's
// `link`) and the website (linkPreviewBlock in chat.js).

const DESCRIPTION_MAX = 400;
const BIG_PX = 460;   // a big picture's wanted width (2x the bubble on Retina)
const SMALL_PX = 100; // the small square's

// The preview's picture: a TDLib photo from any kind that has one.
function previewPhoto(type) {
  if (!type) return null;
  const candidates = [type.photo, type.thumbnail, type.cover];
  for (const p of candidates) {
    if (p && Array.isArray(p.sizes) && p.sizes.length) return p;
  }
  return null;
}

// { url, site, title, text, photo: { file, w, h, mini, big } | null } or
// null when the message has none (or nothing to show).
function linkPreviewData(content) {
  const lp = content && content._ === 'messageText' ? content.link_preview : null;
  if (!lp || !lp.url) return null;
  const site = String(lp.site_name || '');
  const title = String(lp.title || '');
  let text = String((lp.description && lp.description.text) || '');
  if (text.length > DESCRIPTION_MAX) text = text.slice(0, DESCRIPTION_MAX - 1).replace(/\s+\S*$/, '') + '…';
  const p = previewPhoto(lp.type);
  let photo = null;
  if (p) {
    const sizes = p.sizes.filter(function (s) { return s.photo && s.width > 0 && s.height > 0; })
      .sort(function (a, b) { return a.width - b.width; });
    if (sizes.length) {
      const big = !!(lp.has_large_media && lp.show_large_media);
      const want = big ? BIG_PX : SMALL_PX;
      const shown = sizes.find(function (s) { return s.width >= want && s.height >= (big ? 0 : SMALL_PX); }) || sizes[sizes.length - 1];
      photo = { file: shown.photo, w: shown.width, h: shown.height, mini: p.minithumbnail ? p.minithumbnail.data : '', big: big };
    }
  }
  if (!site && !title && !text && !photo) return null;
  return { url: String(lp.url), site: site, title: title, text: text, photo: photo };
}

module.exports = { linkPreviewData };
