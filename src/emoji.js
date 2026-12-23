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
const PNG_SIZE = 44; // shown at about 20 px, sharp on a Retina screen

// The Unicode 6.1 faces iOS 6 has, though the emoji data counts them as
// Emoji 1.0 (with emoji from Unicode 7 and 8 that iOS 6 doesn't have).
const IOS6_EXTRA = [0x1f600, 0x1f617, 0x1f619, 0x1f61b, 0x1f61f, 0x1f626, 0x1f627, 0x1f62c, 0x1f62e, 0x1f62f, 0x1f634, 0x1f636];

// People iOS 6 has but drew with pale skin (Apple's yellow came with skin
// tones in iOS 8.3): those with skin-tone variants, and these families /
// couples. Treated as missing, so they're Apple's / Telegram's pictures
// (1.4.4: Telegram shows them yellow).
const PALE_PEOPLE = [0x1f46a, 0x1f46c, 0x1f46d];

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
  const pale = info.skin_tone_support || (cps.length === 1 && PALE_PEOPLE.indexOf(cps[0]) !== -1);
  if (!pale && (info.emoji_version === '0.6' || (cps.length === 1 && IOS6_EXTRA.indexOf(cps[0]) !== -1))) {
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

// The app's text (1.4.4): every emoji in a text as [offset, length, picture,
// old], offsets in UTF-16 like entities; old = iOS 6 has it. The app draws
// the new ones as pictures (they'd be boxes), and in emoji-heavy texts the
// old ones too: iOS 6's text engine took 30 ms per emoji to measure, and a
// message of 140 of them held a topic up for minutes.
function emojiRanges(text) {
  const out = [];
  if (!text || !/[\u2000-\u3300\ud83c-\ud83e]/.test(text)) return out;
  const cps = codepoints(text);
  const units = [];   // UTF-16 offset of each code point
  let u = 0;
  for (const c of cps) { units.push(u); u += c > 0xffff ? 2 : 1; }
  units.push(u);
  let i = 0;
  while (i < cps.length && out.length < 300) {
    if (cps[i] < 0x2000) { i++; continue; }
    const m = matchOne(cps, i);
    if (!m) { i++; continue; }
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
    const name = nameOf(cps.slice(i, end)) ||
      (seq.length > 1 && isTone(seq[seq.length - 1]) ? twemojiName(seq.slice(0, -1)) : null);
    if (name) out.push([units[i], units[end] - units[i], '/emoji/' + name + '.png?v=tg2', old ? 1 : 0]);
    i = end;
  }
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

// Twemoji's picture as a PNG (made once). Also the stand-in while
// Telegram's is slow to come (1.4.2).
async function twemojiPng(dataDir, name) {
  if (!/^[0-9a-f]{2,6}(-[0-9a-f]{2,6}){0,10}$/.test(name)) return null;
  const svg = path.join(SVG_DIR, name + '.svg');
  if (!fs.existsSync(svg)) return null;
  const dir = path.join(dataDir, 'emoji');
  fs.mkdirSync(dir, { recursive: true });
  const tw = path.join(dir, 'tw-' + name + '.png');
  if (!fs.existsSync(tw)) {
    const tmp = tw + '.' + process.pid + '.' + Math.random().toString(36).slice(2) + '.tmp';
    await sharp(svg, { density: 300 }).resize(PNG_SIZE, PNG_SIZE).png().toFile(tmp);
    fs.renameSync(tmp, tw);
  }
  return tw;
}

// Telegram's emoji pictures are asked for one at a time (1.4.4): each is a
// few TDLib requests and a download on the visitor's session, and a topic
// full of new emoji started dozens at once, which held up everything else
// that session asked (reactions took 3 s, older messages much longer).
let telegramChain = Promise.resolve();
function oneAtATime(fn) {
  const run = telegramChain.then(fn, fn);
  telegramChain = run.catch(function () {});
  return run;
}

async function emojiPng(dataDir, name, fetchTelegram) {
  if (!/^[0-9a-f]{2,6}(-[0-9a-f]{2,6}){0,10}$/.test(name)) return null;
  // Only real emoji (Twemoji has them all): made-up names mustn't make
  // files or ask Telegram.
  if (!fs.existsSync(path.join(SVG_DIR, name + '.svg'))) return null;
  if (making.has(name)) return making.get(name);
  const job = (async function () {
    // (EMOJI_SET=apple: Apple's, when it has this one.)
    const apple = await applePng(dataDir, name).catch(function () { return null; });
    if (apple) return apple;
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
      const file = await oneAtATime(function () { return fetchTelegram(emoji); }).catch(function () { return null; });
      if (file && await trimmedPng(file, tg)) return tg;
      // (Telegram can't be asked now: the picture made before, trimmed.)
      if (fs.existsSync(old) && await trimmedPng(old, tg)) return tg;
      if (!file) fs.writeFileSync(none, '');
    } else if (fs.existsSync(old) && await trimmedPng(old, tg)) {
      return tg;
    }
    return twemojiPng(dataDir, name);
  })();
  making.set(name, job);
  try {
    return await job;
  } finally {
    making.delete(name);
  }
}

// ---- Apple's pictures (1.4.4, EMOJI_SET=apple) ----
// npm's emoji-datasource-apple, downloaded by the server itself the first
// time it starts with the setting (never part of Retrogram: Apple's
// artwork, and serving it is the operator's choice). The tarball is
// checked against npm's published SHA-512 before anything is unpacked;
// only its 64 px pictures are kept (data/emoji-apple/).
const https = require('node:https');
const crypto = require('node:crypto');
const { spawn } = require('node:child_process');
const APPLE_URL = 'https://registry.npmjs.org/emoji-datasource-apple/-/emoji-datasource-apple-16.0.0.tgz';
const APPLE_SHA512 = 'dVYjsK0FnCry9F+PBtnivhG2K0xdwlmqYaSgiUtztUdAGPYiHYhZcVKvNBqC791g2qyEcFNTBO6utg4eQ3uLTw==';
let appleDir = null;              // set once the pictures are there
let appleByKey = null;            // codepoints without fe0f -> file name

function stripVs(name) {
  return name.split('-').filter(function (c) { return c !== 'fe0f'; }).join('-');
}

function loadApple(dir) {
  appleByKey = new Map();
  for (const f of fs.readdirSync(dir)) {
    if (/^[0-9a-f-]+\.png$/.test(f)) appleByKey.set(stripVs(f.slice(0, -4)), f);
  }
  appleDir = dir;
}

function download(url, file, redirects) {
  return new Promise(function (resolve, reject) {
    https.get(url, function (res) {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location && (redirects || 0) < 3) {
        res.resume();
        return download(new URL(res.headers.location, url).toString(), file, (redirects || 0) + 1).then(resolve, reject);
      }
      if (res.statusCode !== 200) { res.resume(); return reject(new Error('HTTP ' + res.statusCode)); }
      const hash = crypto.createHash('sha512');
      const out = fs.createWriteStream(file);
      res.on('data', function (chunk) { hash.update(chunk); });
      res.pipe(out);
      out.on('finish', function () { resolve(hash.digest('base64')); });
      out.on('error', reject);
      res.on('error', reject);
    }).on('error', reject);
  });
}

// At start: the pictures when they're there, else downloaded (once).
async function prepareApple(dataDir) {
  const dir = path.join(dataDir, 'emoji-apple');
  if (fs.existsSync(path.join(dir, '.done'))) { loadApple(dir); return true; }
  fs.mkdirSync(dir, { recursive: true });
  const tgz = path.join(dataDir, 'emoji-apple.tgz');
  console.log('[emoji] downloading Apple\'s emoji (EMOJI_SET=apple, ~100 MB, once)...');
  const sum = await download(APPLE_URL, tgz);
  if (sum !== APPLE_SHA512) {
    fs.rmSync(tgz, { force: true });
    throw new Error('the download doesn\'t match npm\'s checksum');
  }
  await new Promise(function (resolve, reject) {
    const tar = spawn('tar', ['-xzf', tgz, '-C', dir, '--strip-components=4', '--wildcards', 'package/img/apple/64/*.png']);
    tar.on('error', reject);
    tar.on('close', function (code) { code === 0 ? resolve() : reject(new Error('tar exited with ' + code)); });
  });
  fs.rmSync(tgz, { force: true });
  fs.writeFileSync(path.join(dir, '.done'), '');
  loadApple(dir);
  console.log('[emoji] Apple\'s emoji ready: ' + appleByKey.size);
  return true;
}

// Apple's 64 px picture for a name, or null.
function appleSource(name) {
  if (!appleDir) return null;
  const f = appleByKey.get(stripVs(name));
  return f ? path.join(appleDir, f) : null;
}

// Apple's picture at the size the others have (44 px), made once.
async function applePng(dataDir, name) {
  const src = appleSource(name);
  if (!src) return null;
  const out = path.join(dataDir, 'emoji', 'ap-' + name + '.png');
  if (fs.existsSync(out)) return out;
  fs.mkdirSync(path.dirname(out), { recursive: true });
  await sharp(src).resize(PNG_SIZE, PNG_SIZE, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } }).png().toFile(out + '.tmp');
  fs.renameSync(out + '.tmp', out);
  return out;
}

// Whether iOS 6 lacks an emoji (by its picture name): the app's pack
// holds only those (it draws the others with its own font).
function isNewEmoji(name) {
  const cps = name.split('-').map(function (h) { return parseInt(h, 16); });
  if (cps.indexOf(0x200d) !== -1 || cps.some(isTone)) return true;
  return !oldOnes.has(cps.filter(function (c) { return c !== VS16; }).join('-'));
}

// Every emoji's picture name (Twemoji's files: 3,720, tones, combined
// emoji and flags included), for the app's bundle (1.4.4).
function allEmojiNames() {
  return fs.readdirSync(SVG_DIR).filter(function (f) { return /^[0-9a-f-]+\.svg$/.test(f); })
    .map(function (f) { return f.slice(0, -4); }).sort();
}

// 1.20.1: the emoji picker's groups, Telegram's (Unicode's, with smileys
// and people together, without the skin tone pieces): [{ key, emoji }],
// only emoji we have a picture name for.
let pickerCache = null;
function pickerGroups() {
  if (pickerCache) return pickerCache;
  const groups = require('unicode-emoji-json/data-by-group.json');
  const keys = { smileys_emotion: 'people', people_body: 'people', animals_nature: 'nature', food_drink: 'food',
    travel_places: 'travel', activities: 'activity', objects: 'objects', symbols: 'symbols', flags: 'flags' };
  const order = ['people', 'nature', 'food', 'activity', 'travel', 'objects', 'symbols', 'flags'];
  const by = new Map(order.map(function (k) { return [k, []]; }));
  groups.forEach(function (g) {
    const key = keys[g.slug];
    if (!key) return;
    g.emojis.forEach(function (e) {
      if (nameOf(codepoints(e.emoji))) by.get(key).push(e.emoji);
    });
  });
  pickerCache = order.map(function (k) { return { key: k, emoji: by.get(k) }; });
  return pickerCache;
}

// 1.20.1: the picker's emoji whose English name has words starting with
// each word of the query (in the picker's order).
function searchEmojiNames(q) {
  const words = String(q || '').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
  if (!words.length) return [];
  const out = [];
  pickerGroups().forEach(function (g) {
    g.emoji.forEach(function (e) {
      const info = byEmoji[e];
      if (!info || !info.name) return;
      const name = info.name.toLowerCase().split(/[^a-z0-9]+/);
      if (words.every(function (w) { return name.some(function (n) { return n.indexOf(w) === 0; }); })) out.push(e);
    });
  });
  return out;
}

module.exports = { pickerGroups, searchEmojiNames, emojify, emojiPng, emojiImage, emojiUrl, twemojiPng, emojiRanges, allEmojiNames, prepareApple, appleSource, applePng, isNewEmoji };
