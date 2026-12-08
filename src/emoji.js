'use strict';

// Emoji iOS 6 can't show (0.9.2). iOS 6 has the emoji of Unicode 6.0
// (Emoji 0.6) and a dozen faces from Unicode 6.1; anything newer, skin
// tones and combined (ZWJ) sequences show as empty boxes. Those are swapped
// for small pictures: Telegram's own (a reaction's icon, or the still frame
// of Telegram's animated emoji, fetched through the visitor's session),
// else Twemoji (@twemoji/svg, CC-BY 4.0). Made into PNGs by sharp the
// first time they're needed and cached in data/emoji/ for everyone.
// Reactions always use pictures, so they look like Telegram's.
//
// emojify(html) runs over every page and fragment the server sends
// (send() in server.js): only text between tags, and not inside <title>,
// <textarea>, <script> or <style>.

const fs = require('node:fs');
const path = require('node:path');
const sharp = require('sharp');
const byEmoji = require('unicode-emoji-json/data-by-emoji.json');

const SVG_DIR = path.join(path.dirname(require.resolve('@twemoji/svg/package.json')));
const VS16 = 0xfe0f;
const ZWJ = 0x200d;
const KEYCAP = 0x20e3;
const PNG_SIZE = 44; // shown at about 20 px, sharp on a Retina screen

// The Unicode 6.1 faces iOS 6 has, though the emoji data counts them as
// Emoji 1.0 (with emoji from Unicode 7 and 8 that iOS 6 doesn't have).
const IOS6_EXTRA = [0x1f600, 0x1f617, 0x1f619, 0x1f61b, 0x1f61f, 0x1f626, 0x1f627, 0x1f62c, 0x1f62e, 0x1f62f, 0x1f634, 0x1f636];

function codepoints(s) {
  return Array.from(s).map(function (c) { return c.codePointAt(0); });
}

// A trie of every emoji (without VS16), for the longest match; and each
// emoji's full form by its VS16-less one (Telegram and keyboards often
// leave VS16 out, e.g. the reaction ❤‍🔥, but Twemoji's file names for
// combined emoji have it).
const trie = new Map();
const canonical = new Map(); // codepoints without VS16, joined -> full emoji
const oldOnes = new Set(); // keys (codepoints without VS16, joined) iOS 6 has
Object.keys(byEmoji).forEach(function (e) {
  const cps = codepoints(e).filter(function (c) { return c !== VS16; });
  let node = trie;
  cps.forEach(function (c) {
    if (!node.has(c)) node.set(c, new Map());
    node = node.get(c);
  });
  node.set('end', true);
  canonical.set(cps.join('-'), e);
  const info = byEmoji[e];
  if (info.emoji_version === '0.6' || (cps.length === 1 && IOS6_EXTRA.indexOf(cps[0]) !== -1)) {
    oldOnes.add(cps.join('-'));
  }
});

function isTone(c) {
  return c >= 0x1f3fb && c <= 0x1f3ff;
}

// The longest emoji at `at` in cps (VS16 skipped, a skin tone kept):
// { end, cps } or null.
function matchOne(cps, at) {
  let node = trie;
  let i = at;
  let best = null;
  const got = [];
  while (i < cps.length) {
    if (cps[i] === VS16 && got.length) {
      i++;
      continue;
    }
    const next = node.get(cps[i]);
    if (!next) break;
    got.push(cps[i]);
    node = next;
    i++;
    if (node.get('end')) best = { end: i, cps: got.slice() };
  }
  if (!best) return null;
  if (best.end < cps.length && cps[best.end] === VS16) best.end++;
  if (best.end < cps.length && isTone(cps[best.end])) {
    best.cps.push(cps[best.end]);
    best.end++;
  }
  return best;
}

// The Twemoji name of an emoji given as codepoints (with or without its
// VS16s): as given, then in its full form, then without VS16.
function nameOf(cps) {
  const plain = cps.filter(function (c) { return c !== VS16; });
  const full = canonical.get(plain.join('-'));
  return twemojiName(cps) || (full && twemojiName(codepoints(full))) || twemojiName(plain);
}

// The Twemoji file name for a sequence: codepoints in hex joined by '-',
// without VS16 unless it's a ZWJ sequence (Twemoji's naming), or null if
// there's no picture.
const fileCache = new Map();
function twemojiName(cps) {
  const plain = cps.map(function (c) { return c.toString(16); }).join('-');
  if (fileCache.has(plain)) return fileCache.get(plain);
  let found = null;
  if (fs.existsSync(path.join(SVG_DIR, plain + '.svg'))) found = plain;
  fileCache.set(plain, found);
  return found;
}

// The picture of an emoji. v=tg: Telegram's pictures replaced Twemoji (the
// phone had those cached under the old URL); v=tg2: trimmed (1.1.16). A picture that can't be had
// turns back into the emoji itself.
function imgTag(name, alt) {
  return '<img class="emoji" src="/emoji/' + name + '.png?v=tg2" alt="' + alt +
    '" onerror="this.parentNode.replaceChild(document.createTextNode(this.alt),this)">';
}

// An emoji as a picture whatever iOS 6 has (reactions), as HTML; or the
// emoji itself if it isn't one.
function emojiImage(emoji) {
  const cps = codepoints(String(emoji));
  const plain = cps.filter(function (c) { return c !== VS16; });
  if (!plain.length) return '';
  const name = nameOf(cps) || plain.map(function (c) { return c.toString(16); }).join('-');
  return imgTag(name, String(emoji).replace(/[&<>"']/g, function (c) { return '&#' + c.charCodeAt(0) + ';'; }));
}

// The picture's link for an emoji (app 0.9.8: reactions), or ''.
function emojiUrl(emoji) {
  const cps = codepoints(String(emoji));
  const plain = cps.filter(function (c) { return c !== VS16; });
  if (!plain.length) return '';
  const name = nameOf(cps) || plain.map(function (c) { return c.toString(16); }).join('-');
  return '/emoji/' + name + '.png?v=tg2';
}

// Replaces new emoji in a piece of text (already HTML-escaped: emoji are
// never escaped, so they're untouched by it).
function emojifyText(text) {
  // Quick exit: nothing above the Basic Multilingual Plane's symbols.
  if (!/[ -㌀\ud83c-\ud83e]/.test(text)) return text;
  const cps = codepoints(text);
  let out = '';
  let i = 0;
  let plainFrom = 0;
  const flushTo = function (n) {
    if (n > plainFrom) out += String.fromCodePoint.apply(null, cps.slice(plainFrom, n));
  };
  while (i < cps.length) {
    if (cps[i] < 0x2000) {
      i++;
      continue;
    }
    let m = matchOne(cps, i);
    if (!m) {
      i++;
      continue;
    }
    // Combined sequences: base(+tone) ZWJ base(+tone)...
    const seq = m.cps.slice();
    let end = m.end;
    while (end < cps.length - 1 && cps[end] === ZWJ) {
      const more = matchOne(cps, end + 1);
      if (!more) break;
      seq.push(ZWJ);
      Array.prototype.push.apply(seq, more.cps);
      end = more.end;
    }
    const zwj = seq.indexOf(ZWJ) !== -1;
    const old = !zwj && !seq.some(isTone) && oldOnes.has(seq.join('-'));
    if (old) {
      i = end;
      continue;
    }
    // As typed (VS16s kept), in full form, or without VS16; a skin tone
    // Twemoji doesn't have falls back to the plain emoji.
    const name = nameOf(cps.slice(i, end)) ||
      (seq.length > 1 && isTone(seq[seq.length - 1]) ? twemojiName(seq.slice(0, -1)) : null);
    if (!name) {
      i = end;
      continue;
    }
    flushTo(i);
    out += imgTag(name, String.fromCodePoint.apply(null, cps.slice(i, end)));
    i = end;
    plainFrom = end;
  }
  flushTo(cps.length);
  return out;
}

// Runs over a whole HTML page or fragment: text between tags only, and not
// inside <title>, <textarea>, <script> or <style> (an <img> there would
// show as text or break the page).
function emojify(html) {
  if (!/[\ud83c-\ud83e -㌀]/.test(html)) return html;
  const parts = html.split(/(<[^>]*>)/);
  let skip = null;
  for (let k = 0; k < parts.length; k++) {
    const p = parts[k];
    if (k % 2 === 1) {
      const open = /^<(title|textarea|script|style)\b/i.exec(p);
      if (open) skip = open[1].toLowerCase();
      else if (skip && new RegExp('^</' + skip + '\\b', 'i').test(p)) skip = null;
      continue;
    }
    if (!skip && p) parts[k] = emojifyText(p);
  }
  return parts.join('');
}

// The PNG for /emoji/<name>.png, made once and cached (for everyone):
// Telegram's picture (fetchTelegram(emoji) resolves a downloaded file, or
// null; tried again after a week when Telegram had none), else Twemoji's.
// Resolves its path, or null for an unknown name.
const making = new Map(); // name -> Promise (one at a time per emoji)
const RETRY_MS = 7 * 24 * 3600 * 1000;

// A picture without its empty edges, PNG_SIZE square (centered). True if made.
async function trimmedPng(file, to) {
  const tmp = to + '.' + process.pid + '.tmp';
  try {
    const trimmed = await sharp(file).ensureAlpha().trim().png().toBuffer();
    await sharp(trimmed).resize(PNG_SIZE, PNG_SIZE, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } })
      .png().toFile(tmp);
    fs.renameSync(tmp, to);
    return true;
  } catch (err) {
    fs.rmSync(tmp, { force: true });
    return false;
  }
}

async function emojiPng(dataDir, name, fetchTelegram) {
  if (!/^[0-9a-f]{2,6}(-[0-9a-f]{2,6}){0,10}$/.test(name)) return null;
  // Only real emoji (Twemoji has them all): made-up names mustn't make
  // files or ask Telegram.
  if (!fs.existsSync(path.join(SVG_DIR, name + '.svg'))) return null;
  if (making.has(name)) return making.get(name);
  const job = (async function () {
    const dir = path.join(dataDir, 'emoji');
    fs.mkdirSync(dir, { recursive: true });
    // tg2- (1.1.16): trimmed to what's drawn. Some of Telegram's pictures
    // have wide empty margins (the unicorn filled 24 of 44 px, so it looked
    // half the size of the others).
    const tg = path.join(dir, 'tg2-' + name + '.png');
    const none = path.join(dir, 'tg2-' + name + '.none');
    const old = path.join(dir, 'tg-' + name + '.png');
    if (fs.existsSync(tg)) return tg;
    let tried = false;
    try {
      tried = fs.existsSync(none) && Date.now() - fs.statSync(none).mtimeMs < RETRY_MS;
    } catch (err) { /* ask again */ }
    if (!tried && fetchTelegram) {
      const emoji = String.fromCodePoint.apply(null, name.split('-').map(function (h) { return parseInt(h, 16); }));
      const file = await fetchTelegram(emoji).catch(function () { return null; });
      if (file && await trimmedPng(file, tg)) return tg;
      // (Telegram can't be asked now: the picture made before, trimmed.)
      if (fs.existsSync(old) && await trimmedPng(old, tg)) return tg;
      if (!file) fs.writeFileSync(none, '');
    } else if (fs.existsSync(old) && await trimmedPng(old, tg)) {
      return tg;
    }
    const svg = path.join(SVG_DIR, name + '.svg');
    if (!fs.existsSync(svg)) return null;
    const tw = path.join(dir, 'tw-' + name + '.png');
    if (!fs.existsSync(tw)) {
      const tmp = tw + '.' + process.pid + '.tmp';
      await sharp(svg, { density: 300 }).resize(PNG_SIZE, PNG_SIZE).png().toFile(tmp);
      fs.renameSync(tmp, tw);
    }
    return tw;
  })();
  making.set(name, job);
  try {
    return await job;
  } finally {
    making.delete(name);
  }
}

module.exports = { emojify, emojiPng, emojiImage, emojiUrl };
