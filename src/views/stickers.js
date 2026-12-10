'use strict';

// Stickers and GIFs (1.1.0): a sticker in a chat, and the picker for
// sending stickers and GIFs (a panel opened by app.js, or a plain page
// without JavaScript).
//
// Safari 6 can't show WebP or WebM, so /sticker/<file id> (server.js,
// media.stickerImage) converts: m=still gives a PNG (WebP stickers, the
// first frame of a video sticker), m=anim a looping GIF of a video sticker,
// which app.js shows only while it's on screen. Animated (Lottie) stickers
// show their still thumbnail; without one, their emoji.

const { html, csrfField, layout } = require('./html');
const { fileUrl } = require('./avatar');
const icons = require('./icons');

const CHAT_SIDE = 150;  // a sticker in a chat fits in 150 x 150 (CSS px)
const PICK_SIDE = 64;   // in the picker

function isThumbImage(t) {
  return !!(t && t.file && t.format && /^thumbnailFormat(Webp|Jpeg|Png)$/.test(t.format._));
}

// The URL of a sticker's picture: mode 'still' or 'anim', side in px.
function stickerUrl(file, mode, side) {
  if (!file || !file.id || !file.remote) return '';
  return '/sticker/' + file.id + '?u=' + encodeURIComponent(file.remote.unique_id) + '&m=' + mode + '&s=' + side;
}

// { still, anim } for a TDLib sticker; still is '' if it can't be drawn
// (an animated sticker without a still thumbnail). big: the chat size,
// else the picker's.
function stickerSources(st, big) {
  const side = big ? 300 : 128;
  const format = st.format && st.format._;
  if (format === 'stickerFormatWebp') {
    // (The picker uses the small thumbnail when there is one.)
    const file = !big && isThumbImage(st.thumbnail) ? st.thumbnail.file : st.sticker;
    return { still: stickerUrl(file, 'still', side), anim: '' };
  }
  if (format === 'stickerFormatWebm') {
    return {
      still: !big && isThumbImage(st.thumbnail) ? stickerUrl(st.thumbnail.file, 'still', side) : stickerUrl(st.sticker, 'still', side),
      anim: big ? stickerUrl(st.sticker, 'anim', side) : ''
    };
  }
  // Animated (Lottie, 1.5.0): drawn on the server (lottie.js); the
  // picker keeps the thumbnail when there is one (lighter).
  if (format === 'stickerFormatTgs') {
    return {
      still: !big && isThumbImage(st.thumbnail) ? stickerUrl(st.thumbnail.file, 'still', side) : stickerUrl(st.sticker, 'still', side),
      anim: big ? stickerUrl(st.sticker, 'anim', side) : ''
    };
  }
  return { still: isThumbImage(st.thumbnail) ? stickerUrl(st.thumbnail.file, 'still', side) : '', anim: '' };
}

// A message that is one animated emoji (1.5.0): shown big, playing once
// (Telegram's own animation), or null when it can't be: no animation, or
// a skin tone (Telegram's apps recolor the animation for it themselves).
const EMOJI_SIDE = 120;
function animatedEmoji(content) {
  const ae = content && content._ === 'messageAnimatedEmoji' ? content.animated_emoji : null;
  if (!ae || !ae.sticker || ae.fitzpatrick_type > 0) return null;
  const st = ae.sticker;
  const format = st.format && st.format._;
  const still = stickerUrl(st.sticker, 'still', 300);
  if (!still) return null;
  const size = fit({ width: ae.sticker_width || st.width, height: ae.sticker_height || st.height }, EMOJI_SIDE);
  return {
    w: size.w, h: size.h, still: still,
    anim: format === 'stickerFormatTgs' || format === 'stickerFormatWebm' ? stickerUrl(st.sticker, 'once', 300) : '',
    emoji: content.emoji || ''
  };
}

// The page's big animated emoji: like a sticker (no bubble), playing once
// when it comes into view (data-anim, app.js); a tap plays it again.
function animatedEmojiBlock(m) {
  const a = animatedEmoji(m.content);
  if (!a) return null;
  const markup = html`<span class="sticker animoji" style="width:${a.w}px;height:${a.h}px"><img src="${a.still}" width="${a.w}" height="${a.h}" alt="${a.emoji}"${a.anim ? html` data-anim="${a.anim}"` : ''} onerror="this.parentNode.className+=' broken'"><span class="sticker-alt">${a.emoji}</span></span>`;
  return { markup: markup, width: a.w, sticker: true, visual: true };
}

// The shown size of a sticker within box x box.
function fit(st, box) {
  const w = st.width || 512;
  const h = st.height || 512;
  const k = Math.min(box / w, box / h);
  return { w: Math.max(1, Math.round(w * k)), h: Math.max(1, Math.round(h * k)) };
}

// A sticker message in a chat: the picture without a bubble (bubble() in
// chat.js), its emoji if the picture can't be shown. A video sticker
// carries data-anim (app.js plays it while it's on screen).
function stickerBlock(m) {
  const st = m.content.sticker;
  if (!st) return null;
  const size = fit(st, CHAT_SIDE);
  const src = stickerSources(st, true);
  const markup = src.still
    ? html`<span class="sticker"${st.set_id && String(st.set_id) !== '0' ? html` data-set="${st.set_id}"` : ''} style="width:${size.w}px;height:${size.h}px"><img src="${src.still}" width="${size.w}" height="${size.h}" alt="${st.emoji || ''}"${src.anim ? html` data-anim="${src.anim}"` : ''} onerror="this.parentNode.className+=' broken'"><span class="sticker-alt">${st.emoji || 'Sticker'}</span></span>`
    : html`<span class="sticker broken" style="width:${size.w}px;height:${size.h}px"><span class="sticker-alt">${st.emoji || 'Sticker'}</span></span>`;
  return { markup: markup, width: size.w, sticker: true, visual: true };
}

// ---- the picker ----

// The tabs: Recent, GIFs, then each installed set (its cover).
function pickerTabs(sets, current, hrefOf) {
  const tab = function (key, body, title) {
    return html`<a href="${hrefOf(key)}" class="sp-tab${key === current ? ' on' : ''}" data-tab="${key}" title="${title}">${body}</a>`;
  };
  return html`<div class="sp-tabs" id="sp-tabs">${tab('recent', icons.clock, 'Recent')}${tab('gifs', html`<span class="sp-gif-label">GIF</span>`, 'GIFs')}${sets.map(function (set) {
    const cover = packCover(set);
    return tab(set.id, cover ? html`<img src="${cover}" width="28" height="28" alt="">` : html`<span class="sp-set-letter">${(set.title || '?').slice(0, 1)}</span>`, set.title);
  })}</div>`;
}

// A grid of stickers: buttons with the sticker's file id (data-sticker
// for app.js; name="sticker" in the no-JS form).
// favs (1.1.1): a Set of favorite file ids (data-fav). Each item also
// carries its big picture (data-big, data-big-anim) for the hold preview.
function stickerGrid(stickers, emptyText, favs) {
  if (!stickers.length) return html`<p class="sp-empty">${emptyText}</p>`;
  return html`${stickers.map(function (st) {
    const src = stickerSources(st, false).still;
    const big = stickerSources(st, true);
    const size = fit(st, PICK_SIDE);
    return html`<button type="submit" name="sticker" value="${st.sticker.id}" class="sp-item" data-sticker="${st.sticker.id}"${big.still ? html` data-big="${big.still}"` : ''}${big.anim ? html` data-big-anim="${big.anim}"` : ''} data-emoji="${st.emoji || ''}"${favs && favs.has(st.sticker.id) ? html` data-fav="1"` : ''}>${src
      ? html`<img src="${src}" width="${size.w}" height="${size.h}" alt="${st.emoji || ''}">`
      : html`<span class="sp-emoji">${st.emoji || '?'}</span>`}</button>`;
  })}`;
}

// A GIF's preview in the grid: its JPEG thumbnail, else the tiny inline one.
function gifPreview(a) {
  const t = a.thumbnail;
  if (t && t.file && t.format && t.format._ === 'thumbnailFormatJpeg') return 'background-image:url(' + fileUrl(t.file) + ')';
  if (a.minithumbnail) return 'background-image:url(data:image/jpeg;base64,' + a.minithumbnail.data + ')';
  return '';
}

// GIFs: saved ones (name="gif": file id) or search results (name="inline":
// "<query id>:<result id>").
function gifGrid(items, emptyText) {
  if (!items.length) return html`<p class="sp-empty">${emptyText}</p>`;
  return html`${items.map(function (it) {
    const a = it.animation;
    const field = it.resultId ? 'inline' : 'gif';
    const value = it.resultId ? it.queryId + ':' + it.resultId : String(a.animation.id);
    return html`<button type="submit" name="${field}" value="${value}" class="sp-gif" data-${field}="${value}" data-file="${a.animation.id}"${it.resultId ? '' : html` data-saved="1"`} style="${gifPreview(a)}"><span class="sp-gif-tag">GIF</span></button>`;
  })}`;
}

// Without JavaScript: /chat/:id/stickers, a page with the tabs (links) and
// the grid as one form whose buttons send.
function stickersPage(opts) {
  const chatId = opts.chat.id;
  const q = opts.query ? '&' + opts.query : '';
  const hrefOf = function (key) { return '/chat/' + chatId + '/stickers?tab=' + encodeURIComponent(key) + q; };
  const back = '/chat/' + chatId + (opts.query ? '?' + opts.query : '') + '#bottom';
  const isGifs = opts.tab === 'gifs';
  return layout({
    title: isGifs ? 'GIFs' : 'Stickers',
    platform: opts.platform,
    bodyClass: 'stickers-page',
    back: { href: back, label: 'Back' },
    body: html`
${pickerTabs(opts.sets, opts.tab, hrefOf)}
${isGifs ? html`<form method="get" action="/chat/${chatId}/stickers" class="sp-search-page">
  <input type="hidden" name="tab" value="gifs">
  ${opts.query ? opts.query.split('&').map(function (pair) {
    const kv = pair.split('=');
    return html`<input type="hidden" name="${kv[0]}" value="${decodeURIComponent(kv[1] || '')}">`;
  }) : ''}
  <input type="search" name="q" value="${opts.search || ''}" placeholder="Search GIFs" autocomplete="off">
</form>` : ''}
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
<form method="post" action="/chat/${chatId}/sticker${opts.query ? '?' + opts.query : ''}" class="sp-grid${isGifs ? ' gifs' : ''}">
  ${csrfField(opts.csrf)}
  ${opts.replyTo ? html`<input type="hidden" name="reply_to" value="${opts.replyTo}">` : ''}
  ${isGifs ? gifGrid(opts.items, opts.search ? 'No GIFs found.' : 'No saved GIFs yet. Search for one above.') : stickerGrid(opts.items, opts.tab === 'recent' ? 'No recent stickers yet. Pick a set above.' : 'This set is empty.')}
</form>`
  });
}

// The first tab (1.1.1): Favorites (with Edit: a tap then removes one)
// and Recently used.
function recentGrid(r) {
  if (!r.favorites.length && !r.recent.length) return html`<p class="sp-empty">No recent stickers yet. Pick a set above, or search.</p>`;
  const favs = new Set(r.favorites.map(function (st) { return st.sticker.id; }));
  return html`${r.favorites.length ? html`<p class="sp-section">Favorites <a href="#" class="sp-edit" data-edit="1">Edit</a></p>${stickerGrid(r.favorites, '', favs)}` : ''}${r.recent.length ? html`<p class="sp-section">Recently used</p>${stickerGrid(r.recent, '', favs)}` : ''}`;
}

// A sticker pack (tapping a sticker in a chat, 1.1.1): title, grid, and
// Add / Remove.
function packView(pack, favs) {
  const n = pack.stickers.length;
  return html`<div class="pack-head"><a href="#" class="pack-close" aria-label="Close">&#215;</a><span class="pack-title">${pack.title}</span></div><div class="pack-grid sp-scroll">${stickerGrid(pack.stickers, 'This pack is empty.', favs)}</div><a href="#" class="pack-toggle${pack.installed ? ' remove' : ''}" data-pack="${pack.id}" data-on="${pack.installed ? '0' : '1'}">${pack.installed ? 'Remove ' + n + ' Stickers' : 'Add ' + n + ' Stickers'}</a>`;
}

// A pack's tab picture (1.4.3): its first sticker's, else the pack's own
// thumbnail when it's a picture or a video (WebP, PNG, WebM), else ''
// (a Lottie-only pack: its letter, until tg.setCover finds a sticker).
function packCover(set) {
  const fromSticker = set.cover ? stickerSources(set.cover, false).still : '';
  if (fromSticker) return fromSticker;
  const t = set.thumbnail;
  if (t && t.file && t.format && /^thumbnailFormat(Webp|Png|Webm)$/.test(t.format._)) return stickerUrl(t.file, 'still', 128);
  return '';
}

module.exports = { animatedEmoji, animatedEmojiBlock, packCover, fitSticker: fit, recentGrid, packView, stickerBlock, stickerSources, pickerTabs, stickerGrid, gifGrid, stickersPage };
