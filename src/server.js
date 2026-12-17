'use strict';

const fs = require('node:fs');
const QRCode = require('qrcode');
const crypto = require('node:crypto');
const path = require('node:path');
const http = require('node:http');
const https = require('node:https');
const tls = require('node:tls');
const zlib = require('node:zlib');
const express = require('express');

const config = require('./config');
const appAuthLib = require('./appAuth');
const timeZone = require('./views/time');
const lang = require('./lang');
const tr = lang.t, tp = lang.tp;
const { pickerTabs, stickerGrid, gifGrid, stickersPage, recentGrid, packView, stickerSources, fitSticker, packCover, animatedEmoji } = require('./views/stickers');
const platform = require('./platform');
const sessionsLib = require('./sessions');
const { esc } = require('./views/html');
const { unlockPage } = require('./views/unlock');
const { loginPage } = require('./views/login');
const { chatsPage, chatListItems, chatRows, previewAuthor } = require('./views/chats');
const { foldersPage, folderEditPage, folderDeletePage } = require('./views/folders');
const { topicsPage, topicRows } = require('./views/topics');
const profileViews = require('./views/profile');
const { chatPage, attachPage, scheduledPage, pinnedPage, messageItems, attached, mediaInfo } = require('./views/chat');
const { pollData, pollPage, newPollPage, readNewPoll } = require('./views/poll');
const apiFileUrl = require('./views/avatar').fileUrl;
const { linkPreviewData } = require('./views/linkpreview');
const { UserError } = require('./telegram');
const { dayKey, dayLabel, timeOfDay } = require('./views/time');
const { messagePage } = require('./views/message');
const { parseCookies } = require('./cookies');
const { mediaFile, fileSize } = require('./views/media');
const { createMedia } = require('./media');
const { emojify, emojiPng, emojiImage, emojiUrl, twemojiPng, emojiRanges, allEmojiNames, prepareApple, appleSource, isNewEmoji } = require('./emoji');
const { forwardPage } = require('./views/forward');
const { searchResults, messageRows, searchPage, chatResultRows, chatSearchPage, messageLine } = require('./views/search');
const { menuPage } = require('./views/menu');
const { settingsPage, profilePage, cropPage } = require('./views/settings');
const sharp = require('sharp');
const { newGroupPage, newChannelPage } = require('./views/create');
const prefs = require('./prefs');
const Busboy = require('busboy');
const { previewText, mediaPreview, contentText, serviceText, serviceOpts } = require('./views/content');
const APP_VERSION = require('./version').VERSION;

const cfg = config.load();
const media = createMedia(cfg);
const gate = cfg.appPassword ? appAuthLib.create(cfg.appPassword) : null;
const sessions = sessionsLib.create(cfg);

const CHAT_LIMIT = 100;
const CHAT_PAGE = 75; // messages when a chat opens (and per no-JS page)
const OLDER_BATCH = 50; // messages per "older messages" batch (fewer round trips)
const PRELOAD_TOPIC = 50; // messages kept ahead for a topic (1.4.4: text, previews and reactions only)
const NEWER_BATCH = 50; // newer messages per batch when scrolling down (0.9.4)
const LIVE_MAX = 500; // most messages a live chat page keeps after loading older ones
const WAIT_PHONE = { _: 'authorizationStateWaitPhoneNumber' };

if (fs.existsSync(cfg.legacyTdlibDir)) {
  console.warn('Note: data/tdlib/ is from the single-user version and is no longer used. ' +
    'End that session in Telegram (Settings > Devices), then delete the folder.');
}

// ---- TLS ------------------------------------------------------------------

// A public certificate (TLS_CERT/TLS_KEY, e.g. Let's Encrypt) if configured,
// otherwise the private CA's server certificate from `npm run certs`.
const publicCert = !!cfg.tlsCert;
const certPath = publicCert ? cfg.tlsCert : path.join(cfg.certDir, 'server.crt');
const keyPath = publicCert ? cfg.tlsKey : path.join(cfg.certDir, 'server.key');

function loadTls() {
  if (!fs.existsSync(keyPath) || !fs.existsSync(certPath)) {
    throw new Error(publicCert
      ? 'TLS_CERT or TLS_KEY not found: ' + certPath + ', ' + keyPath
      : 'No TLS certificate in ' + cfg.certDir + '. Run: npm run certs');
  }
  const opts = { key: fs.readFileSync(keyPath), cert: fs.readFileSync(certPath) };
  if (cfg.tlsLegacy) {
    // Stock iOS 3/4 Safari (no TLSFix) only speaks TLS 1.0 with RSA key
    // exchange. Modern suites stay first so newer clients pick them.
    opts.minVersion = 'TLSv1';
    opts.ciphers = [
      'ECDHE-RSA-AES128-GCM-SHA256', 'ECDHE-RSA-AES256-GCM-SHA384',
      'ECDHE-RSA-AES128-SHA256', 'ECDHE-RSA-AES128-SHA', 'ECDHE-RSA-AES256-SHA',
      'AES128-SHA', 'AES256-SHA', 'DES-CBC3-SHA', '@SECLEVEL=0'
    ].join(':');
    opts.honorCipherOrder = true;
  } else {
    opts.minVersion = 'TLSv1.2';
  }
  // Fail with a readable message instead of an OpenSSL stack trace,
  // e.g. when a certificate request failed and left empty files behind.
  try {
    tls.createSecureContext(opts);
  } catch (err) {
    throw new Error('Invalid TLS certificate or key (' + certPath + ', ' + keyPath + '): ' +
      err.message + '. Check that both files are complete PEM files.');
  }
  return opts;
}

// ---- App ------------------------------------------------------------------

const app = express();
app.disable('x-powered-by');
// Requests that took over 3 s are logged (1.4.4) by their route's pattern
// (/api/v1/chat/:id/msg/:mid): no ids, queries or contents.
app.use(function (req, res, next) {
  const started = process.hrtime.bigint();   // (1.10.4: the steady clock: WSL's wall clock jumps)
  res.on('finish', function () {
    const ms = Math.round(Number(process.hrtime.bigint() - started) / 1e6);
    if (ms < 3000 || !req.route) return;
    console.log('[slow] ' + req.method + ' ' + (req.baseUrl || '') + (Array.isArray(req.route.path) ? req.route.path[0] : req.route.path) + ' ' + ms + ' ms');
  });
  next();
});
// Page links carry each file's modification time (?v=), so a changed file
// has a new URL and each version can be cached for long.
app.use('/static', express.static(path.join(cfg.rootDir, 'public'), { maxAge: '30d' }));
app.get('/ca.crt', sendCaCert);
app.use(express.urlencoded({ extended: false, limit: '64kb' }));
app.use(platform.middleware);
// The visitor's time zone for dates and times (rg_tz cookie, 1.0.2).
app.use(timeZone.middleware);
// 1.14.0: the app's language (X-RG-Lang) for the text made here.
app.use(lang.middleware);
app.use(prefs.middleware);
app.use(function (req, res, next) {
  res.set('Cache-Control', 'no-store');
  // 1.0.0 security review: no framing by other sites (clickjacking), no
  // content-type guessing, and no page addresses (chat ids) sent to the
  // sites that links open.
  res.set('X-Frame-Options', 'DENY');
  res.set('X-Content-Type-Options', 'nosniff');
  res.set('Referrer-Policy', 'no-referrer');
  next();
});

// Sends HTML, gzipped when the browser accepts it (Safari 6 does): chat
// pages and refreshes are mostly repetitive markup and shrink a lot, which
// matters on slow connections.
// Sends a page or fragment (HTML): newer emoji become pictures (emoji.js),
// gzipped when the phone asks for it.
function send(res, body, status) {
  res.status(status || 200).type('html');
  const text = emojify(String(body));
  if (text.length > 1024 && /\bgzip\b/.test(res.req.get('accept-encoding') || '')) {
    res.set('Content-Encoding', 'gzip');
    res.vary('Accept-Encoding');
    return res.send(zlib.gzipSync(text));
  }
  res.send(text);
}

// Optional instance password.
if (gate) {
  app.get('/unlock', function (req, res) {
    if (gate.isUnlocked(req)) return res.redirect(303, '/');
    send(res, unlockPage(res.locals.platform));
  });

  app.post('/unlock', function (req, res) {
    const result = gate.tryUnlock(req, res, req.body.password);
    if (result === 'ok') return res.redirect(303, '/');
    const msg = result === 'locked' ? 'Too many attempts. Try again in 15 minutes.' : 'Wrong password.';
    send(res, unlockPage(res.locals.platform, msg), result === 'locked' ? 429 : 401);
  });

  app.use(gate.requireUnlocked);
}

// Everything below has a visitor session (req.rgSession) and checks CSRF on POST.
app.use(sessions.attach);
// The app's chat requests in flight, per session (1.4.4): a preload waits
// while any run, so what's on screen goes first.
const foreground = new Map();   // session key -> chat requests running
app.use(function (req, res, next) {
  const key = req.rgSession && req.rgSession.key;
  if (!key || req.path.indexOf('/api/v1/chat/') !== 0) return next();
  foreground.set(key, (foreground.get(key) || 0) + 1);
  let done = false;
  const end = function () {
    if (done) return;
    done = true;
    const n = (foreground.get(key) || 1) - 1;
    if (n > 0) foreground.set(key, n); else foreground.delete(key);
  };
  res.on('finish', end);
  res.on('close', end);
  next();
});

// Waits (20 s at most; 1.10.4, was 3 s: a chat opened at start waited
// behind preloads) until none of the session's chat requests run.
async function whenQuiet(session) {
  const key = session && session.key;
  for (let i = 0; i < 100 && key && foreground.get(key) > 0; i++) {
    await new Promise(function (resolve) { setTimeout(resolve, 200); });
  }
}
app.use(function (req, res, next) {
  if (req.method !== 'POST') return next();
  // Uploads (multipart) aren't parsed here; their route checks the token
  // itself, from the form's first field, before accepting the file.
  if ((req.path === '/settings/photo' || req.path === '/api/v1/settings/photo') && req.is('multipart/form-data')) return next();
  if (/^\/api\/v1\/chat\/-?\d+\/manage\/photo$/.test(req.path) && req.is('multipart/form-data')) return next();   // (1.18.0)
  // Sending photos and videos: these check the token themselves (it's the
  // form's first field, before any file).
  if (/^(\/api\/v1)?\/chat\/-?\d+\/(upload|attach)$/.test(req.path) && req.is('multipart/form-data')) return next();
  const t = req.body && req.body._csrf;
  if (typeof t === 'string' && t === req.rgSession.csrf) return next();
  if (req.path.indexOf('/api/') === 0) return res.status(403).json({ error: 'expired', message: tr('The session changed. Try again.') });
  send(res, messagePage(res.locals.platform, 'Expired form',
    'This form has expired. Go back, reload the page and try again.'), 403);
});


if (gate) {
  app.post('/lock', function (req, res) {
    gate.lock(res);
    res.redirect(303, '/unlock');
  });
}

// The visitor's TDLib client, or null if they haven't started logging in.
function currentClient(req) {
  return sessions.getClient(req.rgSession);
}

app.get('/', async function (req, res) {
  const tg = await currentClient(req);
  res.redirect(303, tg && tg.isReady() ? '/chats' : '/tg');
});

// ---- Telegram login -------------------------------------------------------

function renderLogin(res, req, state, opts, status) {
  opts = Object.assign({ gate: !!gate }, opts);
  send(res, loginPage(res.locals.platform, req.rgSession.csrf, state, opts), status);
}

app.get('/tg', async function (req, res) {
  const tg = await currentClient(req);
  if (tg && tg.isReady()) return res.redirect(303, '/chats');
  renderLogin(res, req, tg ? tg.getAuthState() : WAIT_PHONE);
});

// Runs one login step. On a TDLib error, shows the same form with the message.
// Only the phone step may start a new TDLib client.
function loginStep(expectedState, field, method) {
  const isPhone = expectedState === WAIT_PHONE._;
  return async function (req, res) {
    const value = String(req.body[field] || '').trim();
    let tg = await currentClient(req);
    if (!tg && !isPhone) return res.redirect(303, '/tg');
    const state = tg ? tg.getAuthState() : WAIT_PHONE;
    if (state._ !== expectedState) return res.redirect(303, '/tg');
    if (!value) return renderLogin(res, req, state, { error: 'This field is required.' }, 400);
    if (!tg) tg = await sessions.getClient(req.rgSession, { create: true, ip: req.ip });
    try {
      await tg[method](value);
    } catch (err) {
      return renderLogin(res, req, tg.getAuthState(),
        { error: describeError(err), phone: isPhone ? value : '' }, 400);
    }
    res.redirect(303, '/tg');
  };
}

app.post('/tg/phone', loginStep(WAIT_PHONE._, 'phone', 'submitPhone'));
app.post('/tg/code', loginStep('authorizationStateWaitCode', 'code', 'submitCode'));
app.post('/tg/password', loginStep('authorizationStateWaitPassword', 'password', 'submitPassword'));

app.post('/tg/resend', async function (req, res) {
  const tg = await currentClient(req);
  if (!tg) return res.redirect(303, '/tg');
  try {
    await tg.resendCode();
  } catch (err) {
    return renderLogin(res, req, tg.getAuthState(), { error: describeError(err) }, 400);
  }
  res.redirect(303, '/tg');
});

// "Log out" and "Start over": end the Telegram session, delete its data,
// and give the visitor a fresh session id.
async function endSession(req, res) {
  await sessions.end(req.rgSession);
  sessions.newSession(req, res);
  res.redirect(303, '/tg');
}
app.post('/tg/logout', endSession);
app.post('/tg/reset', endSession);

const FRIENDLY_ERRORS = {
  PHONE_NUMBER_INVALID: 'That phone number is not valid.',
  PHONE_NUMBER_BANNED: 'This phone number is banned from Telegram.',
  PHONE_CODE_INVALID: 'Wrong code. Try again.',
  PHONE_CODE_EXPIRED: 'The code has expired. Tap "Start over".',
  PASSWORD_HASH_INVALID: 'Wrong password.',
  FLOOD_WAIT: 'Too many attempts. Wait a while and try again.',
  USERNAME_OCCUPIED: 'That username is taken. Try another one.',
  USERNAME_INVALID: 'That username isn\'t valid: 5–32 characters, a–z, 0–9 and underscores, starting with a letter.',
  USERNAME_NOT_MODIFIED: 'That\'s already your username.',
  FIRSTNAME_INVALID: 'Enter a first name.',
  ABOUT_TOO_LONG: 'The bio is too long.',
  PHOTO_CROP_SIZE_SMALL: 'That photo is too small. Choose a bigger one.',
  IMAGE_PROCESS_FAILED: 'Telegram couldn\'t use that image. Try another photo.',
  CHAT_TITLE_EMPTY: 'Enter a name.',
  CHANNELS_TOO_MUCH: 'You\'re in too many channels and groups to create a new one. Leave some first.',
  USER_RESTRICTED: 'Telegram doesn\'t let this account create groups or channels right now.',
  'maximum number of pinned chats': 'You can\'t pin more chats here. Unpin one first (Telegram allows 5 in All, more with Premium).',
  PINNED_DIALOGS_TOO_MUCH: 'You can\'t pin more chats here. Unpin one first.',
  // 1.18.0: managing groups and channels
  CHAT_ADMIN_REQUIRED: 'You need admin rights for this.',
  RIGHT_FORBIDDEN: 'You can\'t give rights you don\'t have yourself.',
  ADMINS_TOO_MUCH: 'This group has too many admins.',
  USER_NOT_MUTUAL_CONTACT: 'Only mutual contacts can be made admins of a basic group.',
  ADMIN_RANK_INVALID: 'The title can be at most 16 characters, without emoji.',
  CHAT_NOT_MODIFIED: 'Nothing changed.',
  CHAT_ABOUT_NOT_MODIFIED: 'Nothing changed.',
  USER_CHANNELS_TOO_MUCH: 'This person is in too many groups and channels.'
};

function describeError(err) {
  // Our own messages (limits, checks) are already in plain words.
  if (err instanceof UserError) return err.message;
  const msg = (err && err.message) || String(err);
  for (const key of Object.keys(FRIENDLY_ERRORS)) {
    if (msg.indexOf(key) !== -1) return tr(FRIENDLY_ERRORS[key]);
  }
  return tr('Telegram error: %@', msg);
}

// ---- JSON API for the native app (app 0.0.1) -----------------------------
// The app uses the same visitor session (the rg_sid cookie) and CSRF token
// (_csrf in each POST's form body, from /api/v1/state) as the website.
// Answers are JSON; errors are { error, message } with a 4xx status.

const API_STATES = {
  authorizationStateWaitPhoneNumber: 'phone',
  authorizationStateWaitCode: 'code',
  authorizationStateWaitPassword: 'password',
  authorizationStateWaitOtherDeviceConfirmation: 'qr',
  authorizationStateReady: 'ready'
};

function apiState(req, tg) {
  const state = tg ? tg.getAuthState() : WAIT_PHONE;
  const out = {
    state: API_STATES[state._] || 'wait',
    csrf: req.rgSession.csrf,
    server: APP_VERSION
  };
  if (state._ === 'authorizationStateWaitCode' && state.code_info) {
    out.phone = state.code_info.phone_number || '';
    const t = state.code_info.type ? state.code_info.type._ : '';
    out.codeVia = codeVia(state.code_info.type);
    out.codeLength = (state.code_info.type && state.code_info.type.length) || 0;
    out.canResend = !!state.code_info.next_type;
    // 1.13.2: how it would come next (the button says "by SMS" / "call
    // me"), and how many seconds until Telegram allows it.
    out.nextVia = codeVia(state.code_info.next_type);
    out.resendIn = tg.resendIn();
  }
  if (state._ === 'authorizationStateWaitPassword') out.hint = state.password_hint || '';
  // 1.7.2: the QR code as rows of 0 / 1 (the app draws it: iOS 6 can't
  // make one), and the link it holds (tg://login?token=...).
  if (state._ === 'authorizationStateWaitOtherDeviceConfirmation' && state.link) out.qr = qrRows(state.link);
  if (out.state === 'ready') {
    const me = tg.me();
    out.me = me ? { id: me.id, name: me.name, username: me.username || '', phone: me.phone || '',
      photo: apiFileUrl(me.photo), color: me.accent } : null;
  }
  return out;
}

// 1.10.1: the app's other accounts in its sidebar: how many chats with
// notifications on are unread in All (Telegram's unread_unmuted_count).
// Asked with that account's own cookie, at most once a minute.
app.get('/api/v1/unread', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  if (!tg.unreadKnown('chatListMain')) await tg.ensureChats(20, 'chatListMain').catch(function () {});
  res.set('Cache-Control', 'no-store');
  res.json({ unread: tg.unreadChatCount('chatListMain') });
});

app.get('/api/v1/state', async function (req, res) {
  res.set('Cache-Control', 'no-store');
  res.json(apiState(req, await currentClient(req)));
});

// Login steps: like the form ones (loginStep), answering the new state.
function apiLoginStep(expectedState, method) {
  const isPhone = expectedState === WAIT_PHONE._;
  return async function (req, res) {
    res.set('Cache-Control', 'no-store');
    const value = String(req.body.value || '').trim();
    let tg = await currentClient(req);
    const state = tg ? tg.getAuthState() : WAIT_PHONE;
    if ((!tg && !isPhone) || state._ !== expectedState) {
      return res.status(409).json(Object.assign(apiState(req, tg), { error: 'state', message: tr('The login moved on. Try again.') }));
    }
    if (method !== 'resendCode' && method !== 'requestQr' && !value) return res.status(400).json(Object.assign(apiState(req, tg), { error: 'empty', message: tr('This field is required.') }));
    try {
      if (!tg) tg = await sessions.getClient(req.rgSession, { create: true, ip: req.ip });
      const before = tg.getAuthState();
      await tg[method](value);
      // The new state (e.g. waiting for the code) arrives as an update just
      // after the step itself: wait for it, so the answer has it.
      await tg.waitForAuthChange(before, 5000);
    } catch (err) {
      const status = err && err.status === 503 ? 503 : 400;
      return res.status(status).json(Object.assign(apiState(req, tg), { error: 'telegram', message: describeError(err) }));
    }
    res.json(apiState(req, tg));
  };
}

// The QR code's squares, one string of 0 / 1 per row (no quiet zone).
function qrRows(link) {
  const m = QRCode.create(link, { errorCorrectionLevel: 'M' }).modules;
  const rows = [];
  for (let y = 0; y < m.size; y++) {
    let row = '';
    for (let x = 0; x < m.size; x++) row += m.get(x, y) ? '1' : '0';
    rows.push(row);
  }
  return rows;
}

app.post('/api/v1/login/phone', apiLoginStep(WAIT_PHONE._, 'submitPhone'));
app.post('/api/v1/login/qr', apiLoginStep(WAIT_PHONE._, 'requestQr'));
app.post('/api/v1/login/code', apiLoginStep('authorizationStateWaitCode', 'submitCode'));
app.post('/api/v1/login/password', apiLoginStep('authorizationStateWaitPassword', 'submitPassword'));
app.post('/api/v1/login/resend', apiLoginStep('authorizationStateWaitCode', 'resendCode'));

// Log out / start over: the new, empty session's state (new csrf).
app.post('/api/v1/logout', async function (req, res) {
  await sessions.end(req.rgSession);
  sessions.newSession(req, res);
  res.set('Cache-Control', 'no-store');
  res.json(apiState(req, null));
});

// The chat list: ?n=<how many> (50 at first, more while scrolling),
// ?v=<version> answers 204 when nothing changed. Dates are unix seconds:
// the app formats them in the phone's own time zone.
app.get('/api/v1/chats', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const n = Math.min(Math.max(parseInt(req.query.n, 10) || CHATS_FIRST, 1), CHATS_MAX);
  // app 0.7.5: ?list=archive / ?folder=<id> as for /chats; the answer
  // also has the folders (tabs) and, in All, the Archived chats row.
  const list = chatListOf(req.query, tg);
  const hasMore = await tg.ensureChats(n, list.key);
  const v = String(tg.getVersion());
  if (String(req.query.v) === v) return res.status(204).end();
  tg.ensureChats(n + CHATS_PRELOAD, list.key).catch(function () {});
  const archive = list.key === 'chatListMain' ? tg.archiveSummary() : null;
  res.json({
    version: v,
    hasMore: !!hasMore,
    // 1.7.1: unread = the tab's badge (unread chats with notifications on);
    // allUnread for All's.
    folders: tg.getFolders().map(function (f) { return { id: f.id, name: f.name, unread: tg.unreadChatCount('folder:' + f.id) }; }),
    allUnread: tg.unreadChatCount('chatListMain'),
    archive: archive && archive.count ? { count: archive.count, unread: archive.unread, names: archive.names.filter(Boolean).join(', ') } : null,
    chats: listChats(tg, n, list.key, req.query.unread === '1').map(function (chat) { return apiChat(tg, chat, list.key); })
  });
});

// The list's first n chats; unreadFirst (1.14.0, the app's setting, like
// Telegram Desktop's): of the loaded ones, pinned first as always, then
// the unread (or marked unread) ones, then the rest, each newest first.
function listChats(tg, n, key, unreadFirst) {
  if (!unreadFirst) return tg.getChats(n, key);
  const all = tg.getChats(CHATS_MAX, key);
  const pinned = [], unread = [], rest = [];
  all.forEach(function (c) {
    if (tg.isPinnedIn(c, key)) pinned.push(c);
    // (1.16.1: unread and unmuted, like Telegram's experimental option)
    else if (((tg.listCounts(c).unread || 0) > 0 || c.is_marked_as_unread) && !tg.isMuted(c)) unread.push(c);
    else rest.push(c);
  });
  return pinned.concat(unread, rest).slice(0, n);
}

// A crash report from the app (app 0.1.1), sent when the user agrees:
// the app version and the call stack (code addresses), printed to the log
// to debug the app. One a minute per session, 8 KB at most.
const crashReports = new Map(); // session key -> last time
// ---- app 0.5.5: search, links, join, mute ----
// GET /api/v1/search?q=[&offset=]: chats by name (first page only) and
// JSON answers never carry half an emoji (a lone UTF-16 surrogate, left by
// cutting text at a length): JSON.stringify writes it as \udXXX, which is
// valid for browsers but iOS's NSJSONSerialization refuses the whole answer
// (app 0.5.5's search failed on it). It becomes U+FFFD, the same length,
// so entity offsets stay right.
function wellFormed(text) {
  // Whole pairs stay; any surrogate left alone is replaced.
  return text.replace(/[\ud800-\udbff][\udc00-\udfff]|[\ud800-\udfff]/g, function (c) {
    return c.length === 2 ? c : '\ufffd';
  });
}
app.set('json replacer', function (key, value) {
  return typeof value === 'string' ? wellFormed(value) : value;
});

// messages in all chats (30 a page; next = the offset of more).
app.get('/api/v1/search', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const query = String(req.query.q || '').replace(/^\s+|\s+$/g, '').slice(0, 100);
  const offset = String(req.query.offset || '');
  if (!query) return res.json({ chats: [], messages: [], next: '' });
  // Both at once (searchChatsOnServer and searchMessages can each take a
  // while). A failed message search is an error, not "no results".
  let failed = false;
  const both = await Promise.all([
    tg.searchMessages(query, offset, SEARCH_MESSAGES).catch(function (err) {
      console.error('[search] searchMessages failed:', err.message || err);
      failed = true;
      return { messages: [], nextOffset: '' };
    }),
    offset ? Promise.resolve([]) : tg.searchChats(query, SEARCH_CHATS)
  ]);
  const found = both[0], chats = both[1];
  if (failed && !chats.length) return res.status(502).json({ error: 'search', message: tr('Search failed. Try again.') });
  const messages = found.messages.map(function (m) {
    const chat = tg.getChat(m.chat_id);
    if (!chat) return null;
    const row = apiChat(tg, chat);
    const showWho = m.is_outgoing || (chat.type && chat.type._ !== 'chatTypePrivate');
    // A chat row showing this message (the list's look), plus msg: its id.
    row.msg = m.id;
    row.date = m.date;
    row.who = showWho ? (m.is_outgoing ? tr('You') : tg.senderName(m).split(' ')[0]) : '';
    row.preview = searchSnippet(m, query);
    row.thumb = null;
    row.draft = null;
    row.unread = row.mentions = row.reactions = 0;
    row.lastRead = 0;
    // app 0.7.5: the words found, in bold in the snippet.
    row.match = query;
    row.out = false;
    row.pinned = false;
    // 1.13.2: the chat's search line, for the recent searches.
    row.sub = tg.searchSubtitle(chat);
    return row;
  }).filter(Boolean);
  res.json({ chats: chats.map(function (c) { return apiSearchChat(tg, c); }), messages: messages, next: found.nextOffset || '' });
});

// 1.13.2: a chat as search shows it (Telegram's look): the name and its
// search line (last seen, members, @name), no date, ticks or badges.
function apiSearchChat(tg, chat) {
  const row = apiChat(tg, chat);
  const sub = tg.searchSubtitle(chat);
  Object.assign(row, {
    preview: sub, sub: sub, who: '', label: 0, topic: '', thumb: null, draft: null, date: 0, out: false, read: false,
    marked: false, unread: 0, mentions: 0, reactions: 0, pinned: false, lastRead: 0,
    compact: true   // (the app's short search row)
  });
  row.emoji = { title: row.emoji ? row.emoji.title : [], who: [], preview: [], draft: [] };
  return row;
}

// The recent searches' chats as search shows them now (?ids=, at most
// 20; chats this session doesn't know are left out).
app.get('/api/v1/search/recent', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const ids = idList(req.query.ids).slice(0, 20);
  res.json({ chats: ids.map(function (id) { return tg.getChat(id); }).filter(Boolean).map(function (c) { return apiSearchChat(tg, c); }) });
});

// The message's text around the first match (like the website's snippet),
// on one line, with "..." where it's cut.
function searchSnippet(m, query) {
  const media = mediaPreview(m);
  const text = String(media ? media.text : previewText(m)).replace(/\s+/g, ' ').trim();
  const at = text.toLowerCase().indexOf(query.toLowerCase());
  let start = at > 30 ? at - 30 : 0;
  let end = Math.min(text.length, start + 120);
  // Not inside an emoji (a surrogate pair).
  if (/[\udc00-\udfff]/.test(text.charAt(start))) start++;
  if (/[\ud800-\udbff]/.test(text.charAt(end - 1))) end--;
  const part = text.slice(start, end);
  return (start > 0 ? '...' : '') + part + (end < text.length ? '...' : '');
}

// A @username or t.me link (/api/v1/resolve/<name>[?post=]): the chat as a
// list row, plus msg (TDLib's id for the post: post x 2^20).
app.get('/api/v1/resolve/:username', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const username = String(req.params.username || '');
  if (!/^[A-Za-z0-9_]{3,32}$/.test(username)) return res.status(404).json({ error: 'name', message: tr('That isn\'t a username.') });
  const chat = await tg.resolveUsername(username);
  if (!chat) return res.status(404).json({ error: 'missing', message: tr('%@ doesn\'t exist.', '@' + username) });
  const post = parseInt(req.query.post, 10);
  const row = apiChat(tg, chat);
  if (post > 0) row.msg = post * 1048576;
  res.json(row);
});

// 1.13.0: a chat we know, as a list row (a reply's quote of a message
// there opens it).
app.get('/api/v1/chat-row/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = parseId(req.params.id);
  const chat = id ? tg.getChat(id) : null;
  if (!chat) return res.status(404).json({ error: 'missing', message: tr('That chat isn\'t available.') });
  res.json(apiChat(tg, chat));
});

// A mention by id (/api/v1/user/<id>): the private chat with them.
app.get('/api/v1/user/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = parseId(req.params.id);
  const chat = id ? await tg.privateChat(id) : null;
  if (!chat) return res.status(404).json({ error: 'missing', message: tr('This person isn\'t available.') });
  res.json(apiChat(tg, chat));
});

// Join a group or channel, then the chat as GET /api/v1/chat/:id answers.
app.post('/api/v1/chat/:id/join', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  try {
    await c.tg.joinChat(c.chat.id);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  await apiChatAnswer(res, c.tg, c.chat, null, '');
});

// ---- Settings, new groups and channels for the app (0.6.2) ----

// The profile as Edit profile shows it, with all our photos (newest first).
async function apiSettings(tg) {
  const me = tg.me() || {};
  const photos = await tg.myProfilePhotos();
  return {
    id: me.id, name: me.name || '', first: me.first || '', last: me.last || '',
    username: me.editableUsername || '', phone: me.phone || '', color: me.accent,
    photo: apiFileUrl(me.photo), bio: await tg.myBio(), bioMax: me.bioMax || 70,
    photos: photos.map(function (p) { return { id: String(p.id), full: apiFileUrl(p.full) }; })
  };
}

app.get('/api/v1/settings', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  res.json(await apiSettings(tg));
});

// Name, bio and @username, checked like the page's form.
app.post('/api/v1/settings/profile', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const clean = function (v, max) { return String(v || '').replace(/^\s+|\s+$/g, '').slice(0, max); };
  const values = {
    first: clean(req.body.first, 64),
    last: clean(req.body.last, 64),
    bio: clean(String(req.body.bio || '').replace(/\s*[\r\n]+\s*/g, ' '), (tg.me() || {}).bioMax || 70),
    username: clean(req.body.username, 32).replace(/^@/, '')
  };
  if (!values.first) return res.status(400).json({ error: 'first', message: tr('Enter a first name.') });
  if (values.username && !/^[A-Za-z][A-Za-z0-9_]{4,31}$/.test(values.username)) {
    return res.status(400).json({ error: 'username', message: tr(FRIENDLY_ERRORS.USERNAME_INVALID) });
  }
  try {
    await tg.saveProfile(values);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json(await apiSettings(tg));
});

// A new profile photo: one JPEG the app already cropped (iOS's own Move
// and Scale), multipart with _csrf first. Made upright and 640 x 640.
app.post('/api/v1/settings/photo', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  receiveSquarePhoto(req, res, async function (square) {
    await tg.setProfilePhoto(square);
    return apiSettings(tg);
  });
});

// One uploaded photo (multipart: _csrf first, then `photo`), made upright
// and a 640 px square JPEG, then given to apply(path), whose result is the
// JSON answer (1.18.0: shared by profile and group pictures).
function receiveSquarePhoto(req, res, apply) {
  const dir = path.join(req.rgSession.dir, 'uploads');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.readdirSync(dir).forEach(function (name) {
    const f = path.join(dir, name);
    try {
      if (Date.now() - fs.statSync(f).mtimeMs > UPLOAD_KEEP_MS) fs.unlinkSync(f);
    } catch (e) { /* gone already */ }
  });
  let csrfOk = false, problem = tr(''), saving = null, target = '';
  let bb;
  try {
    bb = Busboy({ headers: req.headers, limits: { files: 1, fields: 5, fileSize: PHOTO_UPLOAD_MAX } });
  } catch (err) {
    return res.status(400).json({ error: 'upload', message: tr('The upload failed. Try again.') });
  }
  bb.on('field', function (name, value) {
    if (name === '_csrf' && value === req.rgSession.csrf) csrfOk = true;
  });
  bb.on('file', function (name, file, info) {
    if (!csrfOk || name !== 'photo' || !/^image\/(jpeg|png)$/.test(info.mimeType)) {
      if (csrfOk) problem = tr('Choose a JPEG or PNG photo.');
      file.resume();
      return;
    }
    target = path.join(dir, 'photo-' + Date.now() + '.img');
    const out = fs.createWriteStream(target, { mode: 0o600 });
    file.on('limit', function () { problem = tr('That photo is too big (at most 10 MB).'); });
    saving = new Promise(function (resolve, reject) { out.on('finish', resolve); out.on('error', reject); });
    file.pipe(out);
  });
  bb.on('close', async function () {
    if (!csrfOk) return res.status(403).json({ error: 'expired', message: tr('The session changed. Try again.') });
    if (saving) await saving.catch(function () { problem = problem || tr('The upload failed. Try again.'); });
    if (problem || !saving) {
      if (target) fs.unlink(target, function () {});
      return res.status(400).json({ error: 'upload', message: problem || tr('Choose a photo first.') });
    }
    const square = target.replace(/\.img$/, '-square.jpg');
    try {
      await sharp(target).rotate().flatten({ background: '#ffffff' })
        .resize(PROFILE_PHOTO, PROFILE_PHOTO, { fit: 'cover' }).jpeg({ quality: 90 }).toFile(square);
    } catch (err) {
      return res.status(400).json({ error: 'upload', message: tr('That file isn\'t a photo Retrogram can read. Try another one.') });
    } finally {
      fs.unlink(target, function () {});
    }
    let answer;
    try {
      answer = await apply(square);
    } catch (err) {
      return res.status(400).json({ error: 'telegram', message: describeError(err) });
    }
    res.json(answer);
  });
  bb.on('error', function () {
    if (!res.headersSent) res.status(400).json({ error: 'upload', message: tr('The upload failed. Try again.') });
  });
  req.pipe(bb);
}

app.post('/api/v1/settings/photo/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = String(req.body.id || '');
  if (!/^\d{1,20}$/.test(id)) return res.status(400).json({ error: 'id', message: tr('That photo doesn\'t exist.') });
  try {
    await tg.deleteProfilePhoto(id);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json(await apiSettings(tg));
});

// Contacts, to pick a new group's members.
app.get('/api/v1/contacts', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const contacts = await tg.contacts();
  res.json({ contacts: contacts.map(function (c) {
    return { id: c.id, name: c.name, photo: apiFileUrl(c.photo), color: c.accent };
  }) });
});

// New group (title, members = comma-separated user ids) or channel (title,
// description): { chat: the chat's row, failed: people who couldn't be added }.
app.post('/api/v1/new/group', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const title = String(req.body.title || '').replace(/^\s+|\s+$/g, '').slice(0, 128);
  const picked = String(req.body.members || '').split(',').map(function (v) { return parseId(v); })
    .filter(function (v) { return v && v > 0; }).slice(0, 200);
  if (!title) return res.status(400).json({ error: 'title', message: tr('Enter a group name.') });
  let created;
  try {
    created = await tg.createGroup(title, picked);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  const chat = tg.getChat(created.chatId);
  res.json({ chat: chat ? apiChat(tg, chat) : { id: created.chatId, title: title }, failed: created.failed });
});

app.post('/api/v1/new/channel', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const title = String(req.body.title || '').replace(/^\s+|\s+$/g, '').slice(0, 128);
  const description = String(req.body.description || '').replace(/^\s+|\s+$/g, '').slice(0, 255);
  if (!title) return res.status(400).json({ error: 'title', message: tr('Enter a channel name.') });
  let chatId;
  try {
    chatId = await tg.createChannel(title, description);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  const chat = tg.getChat(chatId);
  res.json({ chat: chat ? apiChat(tg, chat) : { id: chatId, title: title }, failed: 0 });
});

// Chats a forward can go to (app 0.4.1): the main list's, only those we
// can post in (tg.canPostTo), as /api/v1/chats rows.
app.get('/api/v1/forward-targets', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  // ?q= (1.6.1): chats by name (Telegram's search: also archived ones and
  // chats not loaded yet).
  // 1.13.2: ?folder=<id> / ?list=archive as for the chat list, whose
  // folders come along (the picker's tabs).
  const q = String(req.query.q || '').trim().slice(0, 64);
  const which = chatListOf(req.query, tg);
  let list;
  if (q) list = await tg.searchChats(q, 50).catch(function () { return []; });
  else if (which.key === 'chatListMain') list = tg.getMainChats(CHAT_LIMIT);
  else {
    await tg.ensureChats(CHAT_LIMIT, which.key).catch(function () {});
    list = tg.getChats(CHAT_LIMIT, which.key);
  }
  const targets = list.filter(function (c) { return tg.canPostTo(c); });
  res.json({
    chats: targets.map(function (c) { return apiChat(tg, c); }),
    folders: tg.getFolders().map(function (f) { return { id: f.id, name: f.name }; })
  });
});

// (1.1.16) Also at most 30 an hour in all: each request without a cookie
// is a new session, so the per-session minute alone didn't stop a flood
// of reports into the log.
const crashTimes = [];
app.post('/api/v1/crash', function (req, res) {
  const last = crashReports.get(req.rgSession.key) || 0;
  while (crashTimes.length && Date.now() - crashTimes[0] > 3600 * 1000) crashTimes.shift();
  if (Date.now() - last < 60000 || crashTimes.length >= 30) return res.status(429).json({ error: 'later', message: tr('Try again in a minute.') });
  crashTimes.push(Date.now());
  crashReports.set(req.rgSession.key, Date.now());
  // (Only the last minute matters: the map doesn't grow with every session.)
  if (crashReports.size > 500) crashReports.forEach(function (t, k) { if (Date.now() - t > 60000) crashReports.delete(k); });
  const text = String(req.body.report || '').slice(0, 8192).replace(/[^\x20-\x7e\n]/g, '?');
  console.log('[app crash report]\n' + text + '\n[end of report]');
  res.json({ ok: true });
});

// ---- a chat (app 0.1.0) ----
// GET /api/v1/chat/:id?since=<oldest shown>&v=<version>: the chat's newest
// CHAT_PAGE messages, or with since all from there on (LIVE_MAX at most,
// so older batches the app loaded stay). 204 when v is current. Opening it
// marks the messages read, like the page. Messages are oldest first.
// GET /api/v1/chat/:id/older?before=<id>: the OLDER_BATCH before it.
// POST /api/v1/chat/:id/send (text, since): sends, then answers as GET.

async function apiChatFor(req, res) {
  const tg = await readyClient(req);
  if (!tg) { res.status(401).json({ error: 'login', message: tr('Log in first.') }); return null; }
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) { res.status(404).json({ error: 'chat', message: tr('This chat isn\'t available.') }); return null; }
  res.set('Cache-Control', 'no-store');
  return { tg: tg, chat: chat };
}

// The visitor's ready client for an API route without a chat, else a 401
// answer and null (app 1.1.17).
async function apiClient(req, res) {
  const tg = await readyClient(req);
  if (!tg) { res.status(401).json({ error: 'login', message: tr('Log in first.') }); return null; }
  res.set('Cache-Control', 'no-store');
  return tg;
}

// 1.11.0: the reply of a send (reply_to), with quote (+ quote_pos) a
// piece of the message quoted: { id, quote, pos }, checked against the
// message's text (found again if the place is off; left out if it isn't
// there), else the id.
// 1.13.0: reply_chat = the message is in another chat (Reply in Another
// Chat): { id, chat[, quote, pos] }; Telegram checks it may be replied to.
// A code's way: telegram / sms / call / other ('' = none).
function codeVia(type) {
  const t = type ? type._ : '';
  if (!t) return '';
  return /TelegramMessage/.test(t) ? 'telegram' : /Sms/.test(t) ? 'sms' : /Call/.test(t) ? 'call' : 'other';
}

async function replyOf(tg, chat, body) {
  const id = parseId(String(body.reply_to || '')) || 0;
  const quote = String(body.quote || '').slice(0, 1024);
  let other = parseId(String(body.reply_chat || '')) || 0;
  // (1.18.1) A converted group's old message: a reply to the old group's.
  if (!other && id && tg.oldChatOf(chat.id)) {
    const where = await tg.chatOfMessage(chat.id, id);
    if (where !== chat.id) other = where;
  }
  const from = other && other !== chat.id && tg.getChat(other) ? other : 0;
  if (!id || (!quote.trim() && !from)) return id;
  if (!quote.trim()) return { id: id, chat: from };
  const textOf = function (m) {
    const c = m && m.content;
    return c ? (c.text ? c.text.text : c.caption ? c.caption.text : '') : '';
  };
  let target = id;
  let text = textOf(await tg.getMessage(from || chat.id, id));
  // (1.13.0) An album's caption is on one of its photos, not always the
  // one replied to: the quote goes to the photo that has it.
  if (text.indexOf(quote) < 0) {
    const holder = (await tg.albumMessages(from || chat.id, id)).filter(function (m) { return textOf(m).indexOf(quote) >= 0; })[0];
    if (holder) { target = holder.id; text = textOf(holder); }
  }
  let pos = parseInt(body.quote_pos, 10) || 0;
  if (text.substr(pos, quote.length) !== quote) pos = text.indexOf(quote);
  if (from) return pos < 0 ? { id: id, chat: from } : { id: target, chat: from, quote: quote, pos: pos };
  return pos < 0 ? id : { id: target, quote: quote, pos: pos };
}

// A reply's quote (app 0.4.1): the original's sender and a line of it,
// from tg.replyTargets (null = deleted). Replies to other chats don't jump.
function apiReply(tg, chat, m, replies) {
  const r = m.reply_to;
  if (r && r._ !== 'messageReplyToMessage') return null;
  if (!r) return null;
  const quoted = r.quote && r.quote.text && r.quote.text.text ? r.quote.text.text.replace(/\s+/g, ' ').trim().slice(0, 100) : '';
  // Another chat's message (or one Telegram gives no place for: chat and
  // message 0), unless it's one of this chat's we have.
  // (1.18.1: the old basic group of a converted one counts as this chat.)
  const old = tg.oldChatOf(chat.id);
  const same = !r.chat_id || r.chat_id === chat.id || (old && r.chat_id === old);
  const here = r.message_id && same && replies && replies.get(r.message_id);
  if (!here && ((!same) || (!r.message_id && (r.origin || r.content || quoted)))) {
    // (1.13.0) Another chat's message: who wrote it (its origin) or the
    // chat, and the quote or a line of it; no jumping there. (Telegram may
    // not give its id: it was dropped before.)
    const other = tg.getChat(r.chat_id);
    const who = r.origin ? tg.forwardedFrom({ forward_info: { origin: r.origin } }) : '';
    // (A tap opens that chat at it when we know where it is: chat / msg.)
    return { id: 0, name: who || (other ? other.title : '') || tr('Reply'),
      text: quoted ? '\u201c' + quoted + '\u201d' : (r.content ? contentText(r.content) || '' : '') || tr('Message'),
      quote: !!quoted, color: -1,
      // (Can't be opened: a person's message is from a private chat.)
      away: other && r.message_id ? undefined
        : (r.origin && (r.origin._ === 'messageOriginUser' || r.origin._ === 'messageOriginHiddenUser') ? 'private' : 'chat'),
      chat: other && r.message_id ? r.chat_id : undefined, msg: other && r.message_id ? r.message_id : undefined,
      quoteText: r.quote && r.quote.text ? r.quote.text.text.slice(0, 1024) : undefined,
      quotePos: r.quote ? r.quote.position || 0 : undefined };
  }
  if (!r.message_id) return null;
  const target = replies ? replies.get(r.message_id) : undefined;
  if (target === undefined) return null;
  if (!target) return { id: r.message_id, name: '', text: tr('Deleted message'), deleted: true, color: -1 };
  const a = tg.senderAccent(target);
  // (1.15.0) A photo / video's small picture in the quote, like
  // Telegram's; one photo of an album is "Photo", not "Album" (a reply to
  // it is to that photo: the app lights that one up).
  const pv = mediaPreview(target);
  const thumb = pv && (pv.mini || pv.file)
    ? { mini: pv.mini && pv.mini.data ? pv.mini.data : '', src: apiFileUrl(pv.file), round: !!pv.round, spoiler: !!pv.spoiler }
    : undefined;
  const inAlbum = !!(target.media_album_id && target.media_album_id !== '0');
  const c = target.content;
  const caption = c && c.caption && c.caption.text ? c.caption.text.replace(/\s+/g, ' ').trim().slice(0, 100) : '';
  const itemLine = inAlbum && pv && !caption ? (c._ === 'messageVideo' ? tr('Video') : c._ === 'messagePhoto' ? tr('Photo') : '') : '';
  // (1.11.0: a reply quoting a piece shows the piece; 1.13.0: the whole
  // piece and where it starts, highlighted when the quote is tapped.)
  return {
    thumb: thumb,
    quoteText: r.quote && r.quote.text ? r.quote.text.text.slice(0, 1024) : undefined,
    quotePos: r.quote ? r.quote.position || 0 : undefined,
    id: target.id,
    name: tg.senderName(target),
    text: quoted ? '\u201c' + quoted + '\u201d' : itemLine || quoteLine(target),
    quote: !!quoted,
    color: Number.isInteger(a) && a >= 0 && a <= 6 ? a : -1,
    senderId: target.sender_id ? (target.sender_id.user_id || target.sender_id.chat_id || 0) : 0
  };
}

// Formatted text for the app (0.5.5): the website's entities (views/
// entities.js) as { t, o, l } (UTF-16 offsets, like NSString), plus u (a
// link's URL) or user (a mention by id). Unknown kinds are left out.
const ENTITY_KINDS = {
  textEntityTypeBold: 'bold', textEntityTypeItalic: 'italic', textEntityTypeUnderline: 'underline',
  textEntityTypeStrikethrough: 'strike', textEntityTypeCode: 'code', textEntityTypePre: 'pre',
  textEntityTypePreCode: 'pre', textEntityTypeSpoiler: 'spoiler', textEntityTypeBlockQuote: 'quote',
  textEntityTypeExpandableBlockQuote: 'quote', textEntityTypeUrl: 'url', textEntityTypeTextUrl: 'url',
  textEntityTypeEmailAddress: 'email', textEntityTypePhoneNumber: 'phone', textEntityTypeMention: 'mention',
  textEntityTypeMentionName: 'mentionName', textEntityTypeHashtag: 'tag', textEntityTypeCashtag: 'tag',
  textEntityTypeBotCommand: 'tag'
};

function apiEntities(ft) {
  if (!ft || !ft.entities || !ft.entities.length) return [];
  const len = (ft.text || '').length;
  return ft.entities.filter(function (e) {
    return ENTITY_KINDS[e.type._] && e.length > 0 && e.offset >= 0 && e.offset + e.length <= len;
  }).map(function (e) {
    const out = { t: ENTITY_KINDS[e.type._], o: e.offset, l: e.length };
    if (e.type._ === 'textEntityTypeUrl') out.u = ft.text.substr(e.offset, e.length);
    if (e.type._ === 'textEntityTypeTextUrl') out.u = String(e.type.url || '');
    if (e.type._ === 'textEntityTypeMentionName') out.user = e.type.user_id;
    return out;
  });
}

// Formatting chosen in the app before sending (1.6.0): `entities` = JSON
// [{ t, o, l, u? }] (UTF-16 offsets into the text as typed, before the
// server trims it: lead = what the trim took off the start). Only these
// kinds, checked and clipped to the text; a link only to http(s) (a bare
// name gets http://, like Telegram's apps). Returns TDLib textEntity objects.
const FORMAT_KINDS = {
  bold: 'textEntityTypeBold', italic: 'textEntityTypeItalic', underline: 'textEntityTypeUnderline',
  strike: 'textEntityTypeStrikethrough', spoiler: 'textEntityTypeSpoiler', code: 'textEntityTypeCode',
  link: 'textEntityTypeTextUrl'
};
function parseFormat(raw, text, lead) {
  if (typeof raw !== 'string' || !raw || raw.length > 20000) return [];
  let list;
  try { list = JSON.parse(raw); } catch (err) { return []; }
  if (!Array.isArray(list)) return [];
  const out = [];
  list.slice(0, 100).forEach(function (e) {
    if (!e || typeof e !== 'object' || !Object.prototype.hasOwnProperty.call(FORMAT_KINDS, e.t)) return;
    let o = Number(e.o) - (lead || 0), l = Number(e.l);
    if (!Number.isInteger(o) || !Number.isInteger(l)) return;
    if (o < 0) { l += o; o = 0; }
    l = Math.min(l, text.length - o);
    if (l <= 0) return;
    const type = { _: FORMAT_KINDS[e.t] };
    if (e.t === 'link') {
      let url = String(e.u || '').trim();
      if (!url || url.length > 2048 || /\s/.test(url)) return;
      if (!/^[a-z][a-z0-9+.-]*:/i.test(url)) url = 'http://' + url;
      if (!/^https?:\/\/[^\/]/i.test(url)) return;
      type.url = url;
    }
    out.push({ _: 'textEntity', offset: o, length: l, type: type });
  });
  return out;
}

// A message's own formatting, for editing it in the app (1.6.0): the
// kinds parseFormat takes (a pre block counts as monospace; links typed
// as text aren't formatting: Telegram finds them again).
function formatOf(ft) {
  const kinds = {
    textEntityTypeBold: 'bold', textEntityTypeItalic: 'italic', textEntityTypeUnderline: 'underline',
    textEntityTypeStrikethrough: 'strike', textEntityTypeSpoiler: 'spoiler', textEntityTypeCode: 'code',
    textEntityTypePre: 'code', textEntityTypePreCode: 'code', textEntityTypeTextUrl: 'link'
  };
  if (!ft || !ft.entities) return [];
  const len = (ft.text || '').length;
  return ft.entities.filter(function (e) {
    return kinds[e.type._] && e.length > 0 && e.offset >= 0 && e.offset + e.length <= len;
  }).map(function (e) {
    const out = { t: kinds[e.type._], o: e.offset, l: e.length };
    if (e.type._ === 'textEntityTypeTextUrl') out.u = String(e.type.url || '');
    return out;
  });
}

function apiLinkPreview(content) {
  const d = linkPreviewData(content);
  if (!d) return undefined;
  const out = { url: d.url, site: d.site, title: d.title, text: d.text };
  if (d.photo) out.photo = { src: apiFileUrl(d.photo.file), w: d.photo.w, h: d.photo.h, mini: d.photo.mini, big: d.photo.big };
  return out;
}

// 1.11.0: with tg and the chat, a pill also names who left it (`who`:
// [{ id, chat, photo, name, color }], Telegram's recent senders) when
// there are fewer than 4 reactions in all, and always in private chats.
function apiReactions(m, tg, chat) {
  const list = m.interaction_info && m.interaction_info.reactions && m.interaction_info.reactions.reactions;
  if (!list || !list.length) return [];
  const total = list.reduce(function (n, r) { return n + (r.total_count || 0); }, 0);
  // (1.14.1: never in channels, which don't say who reacted: ours alone
  // showed there.)
  const faces = !!tg && !isChannelChat(chat) && (total < 4 || (chat && chat.type && chat.type._ === 'chatTypePrivate'));
  return list.map(function (r) {
    if (r.type._ === 'reactionTypeEmoji') {
      const out = { emoji: r.type.emoji, pic: emojiUrl(r.type.emoji), count: r.total_count, chosen: !!r.is_chosen };
      let senders = r.recent_sender_ids || [];
      // (A private chat may not list them: ours if chosen, the rest theirs.)
      if (faces && !senders.length && chat && chat.type && chat.type._ === 'chatTypePrivate' && tg.myUserId()) {
        const user = function (id) { return { _: 'messageSenderUser', user_id: id }; };
        senders = [];
        if (r.is_chosen) senders.push(user(tg.myUserId()));
        if (r.total_count > senders.length && chat.type.user_id !== tg.myUserId()) senders.push(user(chat.type.user_id));
      }
      // (1.14.1) Ours as TDLib has it at once (is_chosen), not as
      // Telegram's list of senders has it, which comes seconds later: a
      // pill we just chose showed a count, not our face, and one we took
      // back kept it.
      const myId = tg && tg.myUserId();
      if (faces && myId) {
        const mine = function (sid) { return sid._ === 'messageSenderUser' && sid.user_id === myId; };
        const has = senders.some(mine);
        if (r.is_chosen && !has) senders = [{ _: 'messageSenderUser', user_id: myId }].concat(senders);
        else if (!r.is_chosen && has) senders = senders.filter(function (sid) { return !mine(sid); });
      }
      if (faces && senders.length && senders.length >= r.total_count) {
        out.who = senders.slice(0, 3).map(function (sid) {
          const x = { sender_id: sid };
          const a = tg.senderAccent(x);
          return { id: sid.user_id || sid.chat_id || 0, chat: sid._ === 'messageSenderChat', name: tg.senderName(x),
            photo: apiFileUrl(tg.senderPhoto(x)), color: Number.isInteger(a) && a >= 0 && a <= 6 ? a : -1 };
        });
      }
      return out;
    }
    return { other: r.type._ === 'reactionTypePaid' ? '⭐' : '◆', count: r.total_count };
  });
}

function voiceWaveform(b64) {
  if (!b64 || typeof b64 !== 'string') return [];
  const buf = Buffer.from(b64, 'base64');
  const n = Math.min(Math.floor(buf.length * 8 / 5), 200);
  const out = [];
  for (let i = 0; i < n; i++) {
    const at = Math.floor(i * 5 / 8);
    const two = buf[at] | ((buf[at + 1] || 0) << 8);
    out.push((two >> ((i * 5) % 8)) & 31);
  }
  return out;
}

// (1.5.0) Is it a channel (service messages are worded for one)?
function isChannelChat(chat) {
  return !!(chat && chat.type && chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel);
}

// Who a forwarded message came from, for the app's tap on the name.
function fwdOrigin(o) {
  if (!o) return { id: 0, chat: false };
  if (o._ === 'messageOriginUser') return { id: o.sender_user_id, chat: false };
  if (o._ === 'messageOriginChat') return { id: o.sender_chat_id, chat: true };
  if (o._ === 'messageOriginChannel') return { id: o.chat_id, chat: true };
  return { id: 0, chat: false };
}

// 1.10.4: where a service line names people: [{ o, l, id, chat? }]
// (UTF-16 offsets): the sender (not us) and the users the message is
// about (added, removed, ...), each at its first place after the last.
function serviceLinks(tg, m, text) {
  const me = tg.me && tg.me();
  const people = [];
  if (!m.is_outgoing && m.sender_id) {
    people.push({ sender: m.sender_id });
  }
  const c = m.content || {};
  const ids = (c.member_user_ids || []).concat(c.user_id ? [c.user_id] : []);
  ids.forEach(function (id) { people.push({ sender: { _: 'messageSenderUser', user_id: id } }); });
  const out = [];
  let from = 0;
  people.forEach(function (p) {
    const s = p.sender;
    if (s._ === 'messageSenderUser' && me && s.user_id === me.id) return;
    const name = tg.senderName({ sender_id: s }) || '';
    if (!name) return;
    const at = text.indexOf(name, from);
    if (at < 0) return;
    const link = { o: at, l: name.length, id: s.user_id || s.chat_id };
    if (s._ === 'messageSenderChat') link.chat = true;
    out.push(link);
    from = at + name.length;
  });
  return out.length ? out : undefined;
}

// 1.15.0: a message's place: { lat, lon, live (a live location),
// period, heading, title / address (a venue) }, or null.
function locationOf(c) {
  if (!c) return null;
  if (c._ === 'messageLocation' && c.location) return { lat: c.location.latitude, lon: c.location.longitude };
  if (c._ === 'messageLiveLocation' && c.location && c.location.location) {
    return { lat: c.location.location.latitude, lon: c.location.location.longitude, live: true,
      period: c.location.live_period || 0, heading: c.location.heading || 0, left: c.expires_in || 0 };
  }
  if (c._ === 'messageVenue' && c.venue && c.venue.location) {
    return { lat: c.venue.location.latitude, lon: c.venue.location.longitude, title: c.venue.title || '', address: c.venue.address || '' };
  }
  return null;
}

const FOREVER = 0x7FFFFFFF;
const MAP_W = 230, MAP_H = 150;   // (points; the picture is twice that)

// The app's view of a location (1.15.0): a map tile (photo with `map`),
// and the lines under it (venue: title + address; a running live
// location: "Live location" + updated / until).
function apiLocation(chat, m) {
  const loc = locationOf(m.content);
  if (!loc) return null;
  const ll = loc.lat.toFixed(5) + ',' + loc.lon.toFixed(5);
  const until = loc.live ? (loc.period >= FOREVER ? 0 : m.date + loc.period) : -1;
  // (Stopped: Telegram says no time is left, expires_in 0.)
  const running = loc.live && loc.left > 0 && (until === 0 || until > Date.now() / 1000);
  const map = {
    lat: loc.lat, lon: loc.lon, title: loc.title || '', address: loc.address || '',
    live: running || undefined,
    until: running ? until : undefined,   // (0: until it's stopped)
    period: running ? loc.period : undefined,
    updated: running ? m.edit_date || m.date : undefined,
    // (ours and still running: the app can stop it)
    mine: (running && m.is_outgoing) || undefined
  };
  const photo = {
    w: MAP_W * 2, h: MAP_H * 2, mini: '',
    src: '/map/' + chat.id + '/' + m.id + '?ll=' + ll + (running ? '&live=1' : ''),
    full: '', cached: true, msg: m.id, map: map
  };
  let text = '', entities = [];
  if (loc.title) {
    text = loc.title + (loc.address ? '\n' + loc.address : '');
    entities = [{ t: 'bold', o: 0, l: loc.title.length }];
  } else if (running) {
    // (The app draws "updated ..." under it and the time left: updated,
    // until, period.)
    text = tr('Live location');
    entities = [{ t: 'bold', o: 0, l: text.length }];
  }
  return { photo: photo, text: text, entities: entities };
}

// 1.18.0: what goes beside a sender's name in a group (see apiMessage).
function senderTag(tg, chat, m, isChannel) {
  const user = !isChannel && m.sender_id && m.sender_id.user_id;
  if (!user) return undefined;
  const titles = tg.adminTitles(chat);
  const kept = titles ? titles.get(user) : null;   // (null until Telegram answered)
  const tag = !kept ? m.sender_tag || '' : kept.title || (kept.owner ? tr('owner') : tr('admin'));
  return tag || undefined;
}
// 1.18.1: an admin's tag is drawn in their name's color (Telegram's rule).
function senderIsAdmin(tg, chat, m, isChannel) {
  const user = !isChannel && m.sender_id && m.sender_id.user_id;
  const titles = user ? tg.adminTitles(chat) : null;
  return titles && titles.get(user) ? true : undefined;
}

// 1.18.0: a "changed the group photo" line's picture.
function servicePhoto(m) {
  const p = m.content && m.content._ === 'messageChatChangePhoto' ? m.content.photo : null;
  const sizes = p && p.sizes ? p.sizes.slice().sort(function (a, b) { return a.width - b.width; }) : [];
  if (!sizes.length) return undefined;
  const size = sizes.filter(function (z) { return z.width >= 160; })[0] || sizes[sizes.length - 1];
  return { src: apiFileUrl(size.photo), mini: p.minithumbnail ? p.minithumbnail.data : undefined };
}

function apiMessage(tg, chat, m, replies) {
  const isChannel = chat.type && chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel;
  // (1.17.0) A reply in the Replies chat: the comment it copies, whose
  // reactions show here (and a reaction here goes there: /react).
  const source = replies && tg.isRepliesChat(chat) ? replies.get('src:' + m.id) : null;
  const reactFrom = source ? source.message : m;
  const reactChat = source ? tg.getChat(source.chatId) || chat : chat;
  const text = contentText(m.content);
  const sending = m.sending_state ? m.sending_state._ : '';
  // Photos (app 0.3.0): their size, Telegram's tiny inline preview (base64
  // JPEG), the shown size (>= 460 px wide) and the largest, as /file links.
  // Albums (app 0.3.1): items share `album`. Videos (in albums or not) are
  // preview tiles (the video's JPEG thumbnail) until the app plays them.
  const album = m.media_album_id && m.media_album_id !== '0' ? String(m.media_album_id) : '';
  const isPhoto = m.content._ === 'messagePhoto';
  const isVideoTile = m.content._ === 'messageVideo';
  let info = isPhoto || isVideoTile ? mediaInfo(m.content) : null;
  // app 0.8.1: GIFs and video messages are tiles too (their preview).
  const played = mediaFile(m.content);
  if (!info && played && (played.kind === 'gif' || played.kind === 'note') && (played.thumb || played.mini)) {
    info = {
      ratio: played.kind === 'note' ? 1 : (played.width || 16) / (played.height || 9),
      mini: played.mini,
      src: played.thumb ? apiFileUrl(played.thumb) : '',
      full: played.thumb ? apiFileUrl(played.thumb) : '',
      video: true,
      cached: !!(played.thumb && played.thumb.local && played.thumb.local.is_downloading_completed)
    };
  }
  let w = 0, h = 0;
  if (info && isPhoto) {
    const big = m.content.photo.sizes.filter(function (z) { return z.photo && z.width > 0 && z.height > 0; })
      .reduce(function (a, z) { return !a || z.width > a.width ? z : a; }, null);
    if (big) { w = big.width; h = big.height; }
  } else if (info) {
    w = Math.round(1000 * info.ratio); h = 1000;
  }
  const place = apiLocation(chat, m);
  const photo = place ? place.photo : info && w && h ? {
    w: w,
    h: h,
    mini: info.mini && info.mini.data ? info.mini.data : '',
    src: info.src,
    full: info.full,
    cached: !!info.cached,
    video: !!info.video,
    gif: !!(played && played.kind === 'gif'),
    note: !!(played && played.kind === 'note'),
    spoiler: !!m.content.has_spoiler,   // (1.13.0: covered until a tap)
    msg: m.id
  } : null;
  // app 0.8.1: what plays or opens (videos, GIFs, video and voice
  // messages, music, files): /media/<chat>/<msg> like the website's.
  // ready: already downloaded on the server.
  const fileName = played ? String(played.name || '') : '';
  const playable = played ? {
    kind: played.kind,
    url: '/media/' + chat.id + '/' + m.id,
    ready: !!(played.file.local && played.file.local.is_downloading_completed),
    size: played.file.size || played.file.expected_size || 0,
    duration: played.duration || 0,
    name: fileName,
    title: played.title || fileName,
    // 1.16.0, music on the lock screen: song, artist, the cover's picture
    song: played.kind === 'audio' ? played.song : undefined,
    artist: played.kind === 'audio' ? played.artist : undefined,
    cover: played.kind === 'audio' && played.cover ? apiFileUrl(played.cover) || undefined : undefined,
    ext: ((/\.([A-Za-z0-9]{1,5})$/.exec(fileName) || [])[1] || '').toLowerCase(),
    // app 0.8.2: a voice message's waveform, 0-31 each (Telegram packs
    // them as 5-bit values)
    waveform: played.kind === 'voice' ? voiceWaveform(m.content.voice_note && m.content.voice_note.waveform) : undefined,
    // 1.10.5: the speech as text (Premium's transcription): { text,
    // pending, error }, and whether it can be asked for.
    transcript: transcriptOf(m.content),
    transcribe: (played.kind === 'voice' || played.kind === 'note') && (!!transcriptOf(m.content) || tg.canTranscribe(played.duration)) || undefined,
    // 1.8.0: our voice / video message the other side hasn't played yet
    // (the "not listened" dot; not in channels or Saved Messages).
    // 1.8.0: the file's Telegram id, so the app finds a forward's file
    // it already has.
    uid: (played.file.remote && played.file.remote.unique_id) || undefined,
    // 1.8.0, the Now playing strip: who sent it, in which chat.
    who: played.kind === 'voice' || played.kind === 'note' || played.kind === 'audio' ? (m.is_outgoing ? tr('You') : tg.senderName(m)) : undefined,
    chatTitle: played.kind === 'voice' || played.kind === 'note' || played.kind === 'audio' ? (tg.isSavedMessages(chat) ? tr('Saved Messages') : chat.title || '') : undefined,
    // 1.10.2: also an incoming one we haven't played (`open`: playing it
    // tells the server, POST /opened).
    unheard: (!tg.isSavedMessages(chat) && (!m.is_outgoing || !isChannelChat(chat)) && notOpened(m)) || undefined,
    open: (!m.is_outgoing && !tg.isSavedMessages(chat) && notOpened(m)) || undefined
  } : null;
  // A tile that plays: what it plays, and its corner label (GIF / 0:15).
  if (photo && playable) {
    photo.media = playable;
    const d = Math.round(played.duration || 0);
    photo.label = played.kind === 'gif' ? 'GIF' : d ? Math.floor(d / 60) + ':' + String(d % 60).padStart(2, '0') : '';
  }
  // app 1.1.17: a sticker, drawn without a bubble (fit in 150 x 150):
  // still (PNG), anim (a looping GIF of a video sticker), set (its pack).
  // One that can't be drawn (Lottie without a thumbnail) stays text.
  const st = m.content._ === 'messageSticker' ? m.content.sticker : null;
  const stSrc = st ? stickerSources(st, true) : null;
  const sticker = stSrc && stSrc.still ? Object.assign(fitSticker(st, 150), {
    still: stSrc.still, anim: stSrc.anim, emoji: st.emoji || '',
    set: st.set_id && String(st.set_id) !== '0' ? String(st.set_id) : ''
  }) : null;
  const service = text === null ? serviceText(m.content, m.is_outgoing ? 'You' : tg.senderName(m), tg, serviceOpts(m, { channel: isChannel })).trim() : null;
  return {
    id: m.id,
    date: m.date,
    out: !!m.is_outgoing && !isChannel,
    sticker: sticker,
    sender: tg.senderName(m),
    senderId: m.sender_id ? (m.sender_id.user_id || m.sender_id.chat_id || 0) : 0,
    // app 0.9.8: a chat posting as itself (its info is the chat's)
    senderChat: !!(m.sender_id && m.sender_id.chat_id),
    // 1.6.2: "Forwarded from <fwd>" (ours too: "You" isn't Telegram's way,
    // it names us), 'a hidden user' when Telegram doesn't say.
    fwd: m.forward_info ? (tg.forwardedFrom(m) || 'a hidden user') : undefined,
    // (its info: a person's id, or a chat's with fwdChat; 0 = hidden)
    fwdId: m.forward_info ? fwdOrigin(m.forward_info.origin).id : undefined,
    fwdChat: m.forward_info ? fwdOrigin(m.forward_info.origin).chat : undefined,
    senderColor: (function (a) { return Number.isInteger(a) && a >= 0 && a <= 6 ? a : -1; })(tg.senderAccent(m)),
    // 1.18.0: beside the name in groups: an admin's custom title (or
    // "owner" / "admin"), else the member's tag.
    senderTag: senderTag(tg, chat, m, isChannel), senderAdmin: senderIsAdmin(tg, chat, m, isChannel),
    // 1.18.1: a message of the basic group this supergroup was before
    // (merged into its history; read only).
    fromChat: m.chat_id && m.chat_id !== chat.id && !isChannel ? m.chat_id : undefined,
    text: place ? place.text : sticker || m.content._ === 'messagePoll' ? '' : photo || playable ? (m.content.caption && m.content.caption.text) || '' : (text !== null ? text : ''),
    // 1.9.0: a poll or quiz (views/poll.js pollData)
    poll: m.content._ === 'messagePoll' && m.content.poll ? pollData(m) : undefined,
    // 1.12.0: a link preview { url, site, title, text, photo: { src, w, h,
    // mini, big } }
    link: apiLinkPreview(m.content),
    media: playable,
    senderPhoto: apiFileUrl(tg.senderPhoto(m)),
    photo: photo,
    // (1.12.0: groups of files / music too; the app shows them as one
    // bubble of rows.)
    album: photo || (playable && (m.content._ === 'messageDocument' || m.content._ === 'messageAudio')) ? album : '',
    // 1.5.0: a lone animated emoji, { w, h, still, anim (plays once),
    // emoji }; the app shows it big unless its setting says small (the
    // text is the emoji).
    animoji: animatedEmoji(m.content) || undefined,
    service: service,
    // 1.18.0: a new group / channel photo, as a circle under the line
    // ({ src, mini }; a tap opens the chat's photos).
    servicePhoto: servicePhoto(m),
    // 1.10.4: the people named in it, tappable in the app.
    serviceLinks: service ? serviceLinks(tg, m, service) : undefined,
    edited: !!m.edit_date && !place,   // (1.15.0: a live location's moves aren't edits)
    state: sending === 'messageSendingStatePending' ? 'sending' : sending === 'messageSendingStateFailed' ? 'failed' : 'sent',
    read: !!m.is_outgoing && chat.last_read_outbox_message_id >= m.id,
    reply: apiReply(tg, chat, m, replies),
    // app 0.7.5: a channel post's "N comments" (-1: none), and messages
    // marked read only once on screen (unread mentions / reactions: /seen).
    comments: isChannel && m.interaction_info && m.interaction_info.reply_info ? m.interaction_info.reply_info.reply_count || 0 : -1,
    unseen: !!(m.contains_unread_mention || hasUnreadReactions(m)),
    // 1.10.4: which (the app lowers that button's count once it's seen).
    unseenMention: m.contains_unread_mention || undefined,
    unseenReaction: hasUnreadReactions(m) || undefined,
    // app 0.9.8: reaction pills { emoji, pic (/emoji link), count, chosen },
    // or { other: ⭐ / ◆, count } for paid and custom-emoji ones
    reactions: apiReactions(reactFrom, tg, reactChat),
    // 1.14.1: pills never show faces here (a channel): the app's instant
    // change doesn't put ours on them either.
    noFaces: isChannelChat(reactChat) || undefined,
    // 1.11.0: Telegram says who reacted (holding a pill lists them).
    whoReacted: !!(reactFrom.interaction_info && reactFrom.interaction_info.reactions && reactFrom.interaction_info.reactions.can_get_added_reactions),
    // 1.17.0: a reply in the Replies chat: "View in Chat" under it opens
    // the comments there (/api/v1/chat/:id/view/:mid).
    viewReply: tg && tg.isRepliesChat(chat) && tg.replySource(m) ? true : undefined,
    entities: place ? place.entities : apiEntities(m.content._ === 'messageText' ? m.content.text : m.content.caption),
    // 1.10.5: the buttons under a bot's message: rows of { text, kind:
    // callback | url | copy | other }.
    buttons: inlineButtons(m),
    // 1.4.4: the text's emoji, [offset, length, picture, old] (UTF-16, like
    // entities); the app draws them as pictures (emojiRanges in emoji.js).
    emoji: sticker ? [] : place ? emojiRanges(place.text) : emojiRanges(photo || playable ? (m.content.caption && m.content.caption.text) || '' : (text !== null ? text : ''))
  };
}

async function apiChatAnswer(res, tg, chat, since, v, limit, thread, extra) {
  // Version first, so changes made while fetching bring another refresh.
  const version = String(tg.getMessagesVersion(chat.id, thread));
  if (v && v === version) return res.status(204).end();
  res.json(Object.assign(await apiChatData(tg, chat, since, limit || CHAT_PAGE, false, version, thread), extra || {}));
}

// The chat's answer: header, bar, pinned and messages (newest `limit`, or
// all from `since`). peek (app 0.5.6's preload): nothing is marked read and
// the chat isn't opened.
// thread (app 0.7.5): a topic or a post's comments (threadOf), or null.
async function apiChatData(tg, chat, since, limit, peek, version, thread) {
  thread = thread || null;
  // The unread line's place, before this answer marks the messages read
  // (read afterwards, the count was already 0: the line never showed).
  // In a topic its own read state; comments have none.
  const readState = thread && thread.topic ? thread.info : thread ? null : chat;
  const lastRead = readState && readState.unread_count > 0 ? readState.last_read_inbox_message_id : 0;
  // (1.14.1) A post's comments start from the first one when there are
  // more than a page, like the website's (0.9.4).
  let fromStart = null;
  if (!since && !peek && thread && thread.root) {
    // (A page like the website's: the app asks for 100, and TDLib takes
    // at most 100, one more than that is asked to see if there are more.)
    const got = await tg.getHistoryAfter(chat.id, thread.root, Math.min(limit, CHAT_PAGE), thread).catch(function () { return null; });
    if (got && got.hasMore) fromStart = got.messages;
  }
  const messages = fromStart ? fromStart : since
    ? await tg.getHistorySince(chat.id, since, LIVE_MAX, thread)
    : await tg.getHistory(chat.id, 0, limit, thread).catch(function () { return []; });
  // (1.4.4) Nothing came for a chat or topic that has messages (Telegram
  // slow or failing): no version, so the next poll asks again, instead of
  // "unchanged" for good (a topic stayed empty, without its loader).
  const hasLast = thread && thread.topic ? !!(thread.info && thread.info.last_message) : thread ? false : !!chat.last_message;
  if (!messages.length && hasLast) version = null;
  // (1.8.0) The app's answers mark nothing read: the app reads what comes
  // on screen (readVisible -> /seen), like Telegram. They read the newest
  // messages, so a chat left halfway was all read.
  if (!peek) await tg.viewChat(chat.id);
  const block = postBlockIn(tg, chat, thread);
  const replies = await tg.replyTargets(chat.id, messages);
  // (1.9.1: a topic's own pins, newest first; none in comments.)
  const topicPins = thread && thread.topic && !peek ? await tg.pinnedMessages(chat.id, thread.topic).catch(function () { return []; }) : null;
  const pinned = topicPins ? topicPins[0] || null : thread ? null : await tg.pinnedMessage(chat.id);
  const pins = topicPins || (pinned && !peek ? await tg.pinnedMessages(chat.id).catch(function () { return []; }) : []);
  const counts = unreadCounts(chat, thread);
  let root = null, title = null, status = null, rootReactions = null;
  if (thread && thread.topic) {
    title = thread.info.info.name;
    status = chat.title || '';
  } else if (thread) {
    // The post atop its comments (all of an album), without its own bar.
    const channel = thread.from ? tg.getChat(thread.from) : null;
    const rootMsgs = since ? [] : await tg.threadRoot(chat.id, thread.root);
    // (1.14.1) The post's reactions are the channel post's, and a reaction
    // here goes there (reactChat / reactMsg): the discussion group's copy
    // has reactions of its own, so ours never reached the channel. On the
    // last item, where the app's merged album takes them from. Polls
    // (since) bring them as rootReactions.
    const post = channel && thread.post ? await tg.getMessage(channel.id, thread.post).catch(function () { return null; }) : null;
    rootReactions = post ? apiReactions(post, tg, channel) : null;
    root = rootMsgs.map(function (m, i) {
      const out = apiMessage(tg, channel || chat, m, replies);
      out.comments = -1;
      out.noFaces = true;
      if (post) {
        out.reactions = i === rootMsgs.length - 1 ? rootReactions : [];
        out.reactChat = channel.id;
        out.reactMsg = post.id;
      }
      return out;
    });
    title = tr('Comments');
    status = channel ? channel.title : (chat.title || '');
  }
  return {
    thread: thread ? thread.query : null,
    // 1.4.4: Premium can have several reactions on a message (the app's
    // instant update then doesn't take back our others).
    premium: !!(tg.me() && tg.me().premium),
    root: root,
    rootReactions: rootReactions,
    // 1.14.1: comments start from the first one when there are more than
    // a page (like the website): newer ones load while scrolling down.
    hasNewer: !!fromStart,
    mentions: counts.mentions,
    reactions: counts.reactions,
    // Where the "Unread messages" line goes: after this message (0: none).
    lastRead: lastRead,
    version: version,
    // The pinned banner (app 0.4.1): the newest pinned message.
    pinned: pinned ? { id: pinned.id, name: tg.senderName(pinned), text: quoteLine(pinned) } : null,
    // 1.2.0: all of them, newest first (the bar steps through them).
    pins: pins.map(function (m) { return { id: m.id, text: quoteLine(m) }; }),
    title: title || (tg.isSavedMessages(chat) ? tr('Saved Messages') : (chat.title || tr('Deleted account'))),
    saved: tg.isSavedMessages(chat),
    replies: tg.isRepliesChat(chat) || undefined,   // (1.17.0: its own drawn picture)
    color: chat.accent_color_id,
    photo: tg.isSavedMessages(chat) || tg.isRepliesChat(chat) ? '' : apiFileUrl(chat.photo ? chat.photo.small : null),
    status: status !== null ? status : tg.chatSubtitle(chat) || '',
    group: !!(chat.type && (chat.type._ === 'chatTypeBasicGroup' || (chat.type._ === 'chatTypeSupergroup' && !chat.type.is_channel))),
    block: block ? block.text : null,
    limits: tg.sendLimits(chat),   // (1.18.1: what we may not send: the app leaves those out)
    // app 0.5.5: a Join button, or Mute / Unmute in a channel you only read.
    join: !!(block && block.join),
    mute: !!(block && block.mute),
    muted: !!tg.isMuted(chat),
    // 1.9.0: a poll may be sent here (the paperclip's Poll)
    polls: tg.canSendPoll(chat),
    channel: isChannelChat(chat),
    hasOlder: !since && !fromStart && messages.length >= limit,
    // app 0.9.8: the chat's draft (not in topics or comments) and how many
    // messages wait to be sent later
    draft: thread ? null : tg.draftOf(chat),
    scheduled: thread || peek ? 0 : (await tg.scheduledMessages(chat.id)).length,
    // 1.10.5: a bot's reply keyboard (tg.replyKeyboard)
    keyboard: thread ? null : await tg.replyKeyboard(chat),
    messages: messages.map(function (m) { return apiMessage(tg, chat, m, replies); })
  };
}

// How many messages the app asks for (?n=), within 1..max.
function apiCount(req, def, max) {
  const n = parseInt(req.query.n, 10);
  return n > 0 ? Math.min(n, max) : def;
}

app.get('/api/v1/chat/:id', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const since = req.query.since ? parseId(String(req.query.since)) : null;
  const thread = await threadOf(req.query, c.tg, c.chat);
  await apiChatAnswer(res, c.tg, c.chat, since, req.query.v ? String(req.query.v) : '', apiCount(req, CHAT_PAGE, 150), thread);
});

// app 0.5.6: a few newest messages of several chats (?ids=1,2,3, at most
// 15, 30 messages each), so they open at once. Nothing is marked read.
app.get('/api/v1/preload', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  // One preload at a time per session (1.4.4): it's only a head start, and
  // several at once (the app asked again while a slow one ran) kept the
  // session's TDLib busy, so reactions and older messages waited.
  if (preloading.has(tg)) return res.json({ chats: {}, forums: {}, topics: {}, busy: true });
  preloading.add(tg);
  try {
    await preloadInto(req, res, tg);
  } finally {
    preloading.delete(tg);
  }
});

const preloading = new WeakSet();

async function preloadInto(req, res, tg) {
  const ids = String(req.query.ids || '').split(',').map(function (x) { return parseId(x); }).filter(Boolean).slice(0, 15);
  const out = {};
  // 1.4.3: forums' topics too. ?forums=<chat ids> (at most 3): their topic
  // lists ({ <chat id>: /topics' answer }); ?topics=<chat>:<topic>,... (at
  // most 3 since 1.4.4): those topics' newest 30 ({ "<chat>:<topic>": answer }).
  const lists = {};
  for (const id of String(req.query.forums || '').split(',').map(function (x) { return parseId(x); }).filter(Boolean).slice(0, 3)) {
    const chat = tg.getChat(id);
    if (!chat || !tg.isForum(chat)) continue;
    await whenQuiet(req.rgSession);
    try {
      lists[id] = await apiTopics(tg, chat, String(tg.getMessagesVersion(id)));
    } catch (err) {
      console.error('[preload] topics failed:', err.message || err);
    }
  }
  const topics = {};
  for (const pair of String(req.query.topics || '').split(',').filter(Boolean).slice(0, 3)) {
    await whenQuiet(req.rgSession);
    const parts = pair.split(':');
    const chat = tg.getChat(parseId(parts[0]));
    if (!chat || !tg.isForum(chat)) continue;
    const thread = await threadOf({ topic: parts[1] }, tg, chat);
    if (!thread) continue;
    try {
      const answer = await apiChatData(tg, chat, null, PRELOAD_TOPIC, true, String(tg.getMessagesVersion(chat.id, thread)), thread);
      if (answer.messages.length) topics[chat.id + ':' + thread.topic] = answer;
    } catch (err) {
      console.error('[preload] topic failed:', err.message || err);
    }
  }
  for (const id of ids) {
    const chat = tg.getChat(id);
    if (!chat) continue;
    await whenQuiet(req.rgSession);
    try {
      const answer = await apiChatData(tg, chat, null, 30, true, String(tg.getMessagesVersion(id)));
      if (answer.messages.length) out[id] = answer;
    } catch (err) {
      console.error('[preload] failed:', err.message || err);
    }
  }
  res.json({ chats: out, forums: lists, topics: topics });
}

app.get('/api/v1/chat/:id/older', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const before = parseId(String(req.query.before || ''));
  if (!before) return res.status(400).json({ error: 'before', message: tr('Which messages?') });
  const count = apiCount(req, OLDER_BATCH, 100);
  const thread = await threadOf(req.query, c.tg, c.chat, true);
  const older = await c.tg.getHistory(c.chat.id, before, count, thread).catch(function () { return []; });
  const replies = await c.tg.replyTargets(c.chat.id, older);
  res.json({ hasMore: older.length >= count, messages: older.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); }) });
});

// app 0.7.5: a chat opened at a message (search, the pinned banner, a
// reply far up): the messages around it, then newer ones while scrolling
// down. hasNewer: the page doesn't reach the newest message yet.
app.get('/api/v1/chat/:id/around', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const at = parseId(String(req.query.at || ''));
  if (!at) return res.status(400).json({ error: 'at', message: tr('Which message?') });
  const thread = await threadOf(req.query, c.tg, c.chat, true);
  const page = await c.tg.getHistoryAround(c.chat.id, at, thread).catch(function () { return []; });
  const replies = await c.tg.replyTargets(c.chat.id, page);
  const last = c.chat.last_message;
  res.json({
    hasOlder: page.length > 0,
    // (In a thread, newer ones are asked for until a batch comes back short.)
    hasNewer: thread ? page.length > 0 : !!(page.length && last && page[page.length - 1].id < last.id),
    messages: page.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); })
  });
});

// 1.10.3: the first message of a day (start / end: unix seconds, the day
// on the phone), for the floating date's tap. { id } (0: none found, or
// the chat's first day: the app goes to the top of what it has).
app.get('/api/v1/chat/:id/day', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const start = parseInt(req.query.start, 10), end = parseInt(req.query.end, 10);
  if (!(start > 0 && end > start && end - start <= 90000)) return res.status(400).json({ error: 'day', message: tr('Which day?') });
  const id = await c.tg.firstOfDay(c.chat.id, start, end).catch(function () { return 0; });
  res.json({ id: id });
});

app.get('/api/v1/chat/:id/newer', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const after = parseId(String(req.query.after || ''));
  if (!after) return res.status(400).json({ error: 'after', message: tr('Which messages?') });
  const thread = await threadOf(req.query, c.tg, c.chat, true);
  const got = await c.tg.getHistoryAfter(c.chat.id, after, 50, thread).catch(function () { return { messages: [], hasMore: false }; });
  const replies = await c.tg.replyTargets(c.chat.id, got.messages);
  // (1.8.0: not marked read here: the app reads what it shows, /seen.)
  res.json({ hasMore: !!got.hasMore, messages: got.messages.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); }) });
});

// A message from the app's outbox (1.3.0) carries client_id: when its
// answer got lost and it comes again, it isn't sent a second time (a
// repeat waits for the first and answers the same). Failures are
// forgotten, so a retry tries again.
function sendOnce(req, fn) {
  const id = String(req.body.client_id || '');
  if (!/^[A-Za-z0-9-]{8,64}$/.test(id)) return fn();
  const s = req.rgSession;
  if (!s.clientSends) s.clientSends = new Map();
  let p = s.clientSends.get(id);
  if (!p) {
    p = fn().catch(function (err) { s.clientSends.delete(id); throw err; });
    s.clientSends.set(id, p);
    while (s.clientSends.size > 300) s.clientSends.delete(s.clientSends.keys().next().value);
  }
  return p;
}

app.post('/api/v1/chat/:id/send', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  // app 0.4.1: reply_to, edit (a message of ours, new text), and
  // fwd_from + fwd_ids (forward those, after the comment if there's one).
  const rawText = String(req.body.text || '');
  const text = rawText.replace(/^\s+|\s+$/g, '');
  // 1.6.0: formatting chosen in the app (offsets into the text as sent).
  const format = parseFormat(req.body.entities, text, rawText.length - rawText.replace(/^\s+/, '').length);
  const replyTo = await replyOf(c.tg, c.chat, req.body);
  const editId = parseId(String(req.body.edit || '')) || 0;
  const fwdFrom = parseId(String(req.body.fwd_from || '')) || 0;
  const fwdIds = fwdFrom ? idList(req.body.fwd_ids) : [];
  // app 0.9.8: photos / videos from /upload (the text is their caption),
  // and schedule (unix time) for later
  const tokens = String(req.body.media || '').split(',').filter(Boolean).slice(0, 10);
  const sendAt = parseInt(req.body.schedule, 10) || 0;
  if (!text && !fwdIds.length && !tokens.length && !editId) return res.status(400).json({ error: 'empty', message: tr('Type a message first.') });
  if (sendAt && (sendAt < Date.now() / 1000 + 50 || sendAt > Date.now() / 1000 + 365 * 86400)) {
    return res.status(400).json({ error: 'schedule', message: tr('Choose a time at least a minute from now (and within a year).') });
  }
  // (In a topic or comments: ?topic= / ?thread= as for GET.)
  const thread = await threadOf(req.query, c.tg, c.chat);
  const block = postBlockIn(c.tg, c.chat, thread);
  if (block) return res.status(400).json({ error: 'blocked', message: block.text });
  // (1.3.0: an upload the server no longer has says so, and the app's
  // outbox uploads it again.)
  const uploads = tokens.map(function (t) { return media.upload(req.rgSession.dir, t); });
  if (tokens.length && !editId && uploads.some(function (u) { return !u; }) && !(req.rgSession.clientSends && req.rgSession.clientSends.has(String(req.body.client_id || '')))) {
    return res.status(400).json({ error: 'expired', message: tr('An attached photo or video has expired. Attach it again.') });
  }
  let sent = null;   // (1.3.1: the photos' and videos' message ids)
  try {
    if (tokens.length && !editId) {
      if (text.length > 1024) throw new UserError(tr('A caption can be at most 1024 characters.'));
      // (1.11.0: spoilers = the tokens of those hidden with a spoiler.)
      const spoilers = String(req.body.spoilers || '').split(',');
      const items = readyUploads(uploads).map(function (u) { return Object.assign({}, u, { spoiler: spoilers.indexOf(u.token) !== -1 }); });
      sent = await sendOnce(req, function () { return c.tg.sendMedia(c.chat.id, items, text, replyTo, thread, sendAt, idList(req.body.mentions), format, req.body.apart === '1'); });
    } else if (editId) {
      // 1.13.1: swap = "<message>:<upload token>,...": the edited message's
      // (or its album's) photos / videos swapped for new ones.
      const swaps = String(req.body.swap || '').split(',').map(function (p) { return p.split(':'); })
        .filter(function (p) { return p.length === 2 && parseId(p[0]) && p[1]; }).slice(0, 10);
      if (swaps.length) {
        const album = await c.tg.albumMessages(c.chat.id, editId);
        const allowed = new Set([editId].concat(album.map(function (m) { return m.id; })));
        const spoilers = String(req.body.spoilers || '').split(',');
        for (const p of swaps) {
          const mid = parseId(p[0]);
          if (!allowed.has(mid)) throw new UserError(tr('That photo isn\'t part of this message.'));
          const u = readyUploads([media.upload(req.rgSession.dir, p[1])])[0];
          await c.tg.editMedia(c.chat.id, mid, Object.assign({}, u, { spoiler: spoilers.indexOf(p[1]) !== -1 }));
        }
      }
      // (The caption as it was gives "not modified": fine after a swap.)
      await c.tg.editText(c.chat.id, editId, text, format).catch(function (err) {
        if (swaps.length && /not modified/i.test(String(err && err.message))) return;
        throw err;
      });
    } else {
      if (sendAt && fwdIds.length) throw new UserError(tr('Forwarded messages can\'t be scheduled.'));
      if (text) await sendOnce(req, function () { return c.tg.sendText(c.chat.id, text, replyTo, thread, sendAt, idList(req.body.mentions), format); });
      if (fwdIds.length) {
        if (!c.tg.getChat(fwdFrom) || !c.tg.canPostTo(c.chat)) throw new UserError(tr('These messages can\'t be forwarded here.'));
        await c.tg.forwardMessages(c.chat.id, fwdFrom, fwdIds, req.body.fwd_copy === '1');
      }
    }
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await apiChatAnswer(res, c.tg, c.chat, since, '', 0, thread, Array.isArray(sent) ? { sent: sent } : null);
});

// ---- app 0.9.8: sending media, reactions, scheduled, info ----

// One photo or video from the app (multipart, _csrf first, like the
// page's upload): { token, kind, status (ready / processing), duration }.
app.post('/api/v1/chat/:id/upload', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const got = await receiveUploads(req, 1);
  if (!got.csrfOk) return res.status(403).json({ error: 'expired', message: tr('The session changed. Try again.') });
  if (!got.files.length) return res.status(400).json({ error: 'empty', message: tr('Choose a photo or video.') });
  try {
    const meta = (await processUploads(req, got.files))[0];
    res.json({ token: meta.token, kind: meta.kind, status: meta.status || 'ready', duration: meta.duration || 0 });
  } catch (err) {
    res.status(400).json({ error: 'upload', message: err instanceof UserError ? err.message : tr('The upload failed. Try again.') });
  }
});

// ---- app 1.1.17: stickers and GIFs (the website's 1.1.0-1.1.2) ----
// The picker's JSON: the same Telegram calls as /stickers/tabs|list|pack,
// and every item listed is remembered as offered (only those can be sent,
// favorited or saved).

// A sticker for the app: file (its id, to send), src (the grid's picture),
// big / bigAnim (the hold preview), emoji, fav, w / h (its shape).
function apiSticker(st, favs) {
  const small = stickerSources(st, false);
  const big = stickerSources(st, true);
  return {
    kind: 'sticker', file: st.sticker.id, src: small.still, big: big.still, bigAnim: big.anim,
    emoji: st.emoji || '', fav: !!(favs && favs.has(st.sticker.id)), w: st.width || 512, h: st.height || 512
  };
}

// A GIF: file (a saved one, sent by id) or inline ("<query>:<result>", a
// search result), its JPEG preview (or Telegram's tiny one), saved.
function apiGif(a, inline, saved) {
  const t = a.thumbnail;
  const jpeg = t && t.file && t.format && t.format._ === 'thumbnailFormatJpeg';
  return {
    kind: 'gif', file: a.animation.id, inline: inline || '', saved: !!saved,
    preview: jpeg ? apiFileUrl(t.file) : '', mini: a.minithumbnail ? a.minithumbnail.data : '',
    w: a.width || 0, h: a.height || 0,
    // What the panel plays (as the chat's GIFs: RGMedia, ?as=video).
    media: { kind: 'gif', url: '/api/v1/gif/' + a.animation.id + '/' + encodeURIComponent(a.animation.remote.unique_id),
      ready: !!(a.animation.local && a.animation.local.is_downloading_completed), size: a.animation.size || a.animation.expected_size || 0,
      duration: a.duration || 0 }
  };
}

app.get('/api/v1/stickers/tabs', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const sets = await tg.stickerSets().catch(function () { return []; });
  res.json({ sets: sets.map(function (set) {
    return { id: set.id, title: set.title, count: set.size || 0, cover: packCover(set) };
  }) });
});

// 1.7.0: new orders, dragged in the app. ids: comma-separated, the whole
// list in its new order. { ok }.
app.post('/api/v1/stickers/order', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const ids = String(req.body.ids || '').split(',').filter(function (s) { return /^-?\d{1,20}$/.test(s); }).slice(0, 500);
  try {
    await tg.setStickerSetOrder(ids);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

app.post('/api/v1/folders/order', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const ids = String(req.body.ids || '').split(',').map(Number).filter(function (n) { return Number.isInteger(n) && n > 0; }).slice(0, 100);
  try {
    await tg.setFolderOrder(ids);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// The pins of a list (list=archive / folder=<id>, else All).
app.post('/api/v1/pins/order', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const ids = idList(req.body.ids);
  try {
    await tg.setPinOrder(chatListOf(req.body, tg).key, ids);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// ?tab=recent|gifs|search|<set id>, q (search), offset (more GIF results),
// chat (where GIF search runs): { sections: [{ title, edit, items }],
// next, empty (what to say when there's nothing) }.
app.get('/api/v1/stickers/list', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const tab = stickerTabOf(req.query.tab);
  const q = String(req.query.q || '').trim().slice(0, 64);
  const offset = String(req.query.offset || '').slice(0, 64);
  const chatId = parseId(String(req.query.chat || '')) || 0;
  try {
    if (tab === 'gifs') {
      if (q) {
        const r = await tg.searchGifs(q, offset, chatId && tg.getChat(chatId) ? chatId : 0);
        const saved = await tg.savedGifIds();
        return res.json({ sections: [{ title: '', items: r.items.map(function (it) {
          return apiGif(it.animation, r.queryId + ':' + it.resultId, saved.has(it.animation.animation.id));
        }) }], next: r.next, empty: offset ? '' : tr('No GIFs found.') });
      }
      // 30 at a time (the panel asks for more near the end): all at once
      // took long with many saved.
      const gifs = await tg.savedGifs();
      const from = Math.max(0, parseInt(offset, 10) || 0);
      const page = gifs.slice(from, from + 30);
      return res.json({ sections: [{ title: '', items: page.map(function (a) { return apiGif(a, '', true); }) }],
        next: from + 30 < gifs.length ? String(from + 30) : '', empty: from ? '' : tr('No saved GIFs yet. Search for one above.') });
    }
    const favs = await tg.favoriteStickerIds();
    if (tab === 'search') {
      const found = await tg.searchStickers(q);
      return res.json({ sections: [{ title: '', items: found.map(function (st) { return apiSticker(st, favs); }) }], next: '', empty: tr('No stickers found.') });
    }
    if (tab === 'recent') {
      const r = await tg.recentStickers();
      const sections = [];
      if (r.favorites.length) sections.push({ title: tr('Favorites'), edit: true, items: r.favorites.map(function (st) { return apiSticker(st, favs); }) });
      if (r.recent.length) sections.push({ title: tr('Recently used'), items: r.recent.map(function (st) { return apiSticker(st, favs); }) });
      return res.json({ sections: sections, next: '', empty: tr('No recent stickers yet. Pick a set above, or search.') });
    }
    const list = await tg.stickers(tab);
    res.json({ sections: [{ title: '', items: list.map(function (st) { return apiSticker(st, favs); }) }], next: '', empty: tr('This set is empty.') });
  } catch (err) {
    res.status(400).json({ error: 'stickers', message: err instanceof UserError ? err.message : describeError(err) });
  }
});

// A pack (a tap on a sticker in a chat): { id, title, installed, items }.
app.get('/api/v1/stickers/pack', async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const pack = await tg.stickerPack(String(req.query.set || ''));
  if (!pack) return res.status(404).json({ error: 'missing', message: tr('This sticker pack isn\'t available.') });
  const favs = await tg.favoriteStickerIds();
  res.json({ id: pack.id, title: pack.title, installed: pack.installed, items: pack.stickers.map(function (st) { return apiSticker(st, favs); }) });
});

// Add / remove a pack, a favorite, a saved GIF: as the website's (file,
// or chat + msg for one in a chat; set; on=1|0), answering { ok }.
app.post(['/api/v1/stickers/pack', '/api/v1/stickers/favorite', '/api/v1/stickers/gif'], async function (req, res) {
  const tg = await apiClient(req, res);
  if (!tg) return;
  const on = req.body.on === '1';
  try {
    if (/pack$/.test(req.path)) {
      await tg.setPackInstalled(String(req.body.set || ''), on);
    } else {
      const fav = /favorite$/.test(req.path);
      let file = parseId(String(req.body.file || '')) || 0;
      const chatId = parseId(String(req.body.chat || ''));
      const msgId = parseId(String(req.body.msg || ''));
      if (!file && chatId !== null && msgId && tg.getChat(chatId)) {
        const it = fav ? await tg.messageSticker(chatId, msgId) : await tg.messageAnimation(chatId, msgId);
        file = it ? (fav ? it.sticker.id : it.animation.id) : 0;
      }
      if (fav) await tg.setFavorite(file, on);
      else await tg.setGifSaved(file, on);
    }
  } catch (err) {
    return res.status(400).json({ error: 'stickers', message: err instanceof UserError ? err.message : describeError(err) });
  }
  res.json({ ok: true });
});

// Sends a sticker or GIF the picker offered (sticker | gif = file id,
// inline = "<query>:<result>", reply_to, since; ?topic= / ?thread=),
// answering like /send.
app.post('/api/v1/chat/:id/sticker', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const thread = await threadOf(req.query, c.tg, c.chat);
  const pick = {
    file: parseId(String(req.body.sticker || req.body.gif || '')) || 0,
    gif: !!req.body.gif,
    inline: req.body.inline ? String(req.body.inline) : ''
  };
  try {
    const block = postBlockIn(c.tg, c.chat, thread);
    if (block) throw new UserError(block.text);
    if (!pick.file && !pick.inline) throw new UserError(tr('Pick a sticker or GIF.'));
    await sendOnce(req, function () { return c.tg.sendPicked(c.chat.id, pick, parseId(String(req.body.reply_to || '')) || 0, thread); });
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await apiChatAnswer(res, c.tg, c.chat, since, '', 0, thread);
});

// The emoji a message may get as a reaction: { reactions: [{ emoji, pic }] }.
app.get('/api/v1/chat/:id/msg/:mid/reactions', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  if (!mid) return res.status(404).json({ error: 'missing', message: tr('No such message.') });
  const to = await c.tg.reactTarget(c.chat.id, mid);   // (1.17.0)
  const list = await c.tg.availableReactions(to.chatId, to.msgId).catch(function () { return []; });
  res.json({ reactions: list.map(function (e) { return { emoji: e, pic: emojiUrl(e) }; }) });
});

// Scheduled messages: each as a message, dated by when it will be sent.
app.get('/api/v1/chat/:id/scheduled', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const list = await c.tg.scheduledMessages(c.chat.id);
  res.json({
    messages: list.map(function (m) {
      const out = apiMessage(c.tg, c.chat, m, new Map());
      out.date = (m.scheduling_state && m.scheduling_state.send_date) || 0;
      out.state = 'sent';
      out.read = false;
      return out;
    })
  });
});

// Send now / delete one (ids: all of an album): { left } = how many wait still.
app.post('/api/v1/chat/:id/scheduled/:mid/:action', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  if (!mid || (req.params.action !== 'send' && req.params.action !== 'delete')) return res.status(404).json({ error: 'missing', message: tr('No such message.') });
  const scheduled = (await c.tg.scheduledMessages(c.chat.id)).map(function (m) { return m.id; });
  const ids = idList(req.body.ids).filter(function (x) { return scheduled.indexOf(x) !== -1; });
  if (!ids.length && scheduled.indexOf(mid) !== -1) ids.push(mid);
  if (!ids.length) return res.status(404).json({ error: 'missing', message: tr('It isn\'t scheduled any more.') });
  try {
    if (req.params.action === 'send') {
      for (const one of ids) await c.tg.sendScheduledNow(c.chat.id, one);
    } else {
      await c.tg.deleteMessages(c.chat.id, ids, true);
    }
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json({ left: (await c.tg.scheduledMessages(c.chat.id)).length });
});

// A chat's info (the website's /chat/:id/info): a user's details, or a
// group's / channel's description, link and members.
// 1.6.2: a chat's pictures for the app's viewer, newest first:
// { items: [{ full, src }] }.
app.get('/api/v1/chat/:id/photos', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  if (c.tg.isSavedMessages(c.chat)) return res.json({ items: [] });
  const list = await c.tg.chatPhotos(c.chat);
  res.json({ items: list.map(function (p) { return { full: apiFileUrl(p.full), src: apiFileUrl(p.small) }; }) });
});

app.get('/api/v1/chat/:id/info', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const tg = c.tg, chat = c.chat;
  const info = await tg.profile(chat);
  const saved = tg.isSavedMessages(chat);
  const member = info.kind === 'user' ? {} : await tg.membership(chat);
  const out = {
    id: chat.id,
    kind: info.kind,
    title: saved ? tr('Saved Messages') : (chat.title || tr('Deleted account')),
    color: chat.accent_color_id,
    saved: saved,
    replies: tg.isRepliesChat(chat) || undefined,   // (1.17.0)
    photo: saved || tg.isRepliesChat(chat) ? '' : apiFileUrl(chat.photo ? chat.photo.small : null),
    full: saved || tg.isRepliesChat(chat) ? '' : apiFileUrl(chat.photo ? chat.photo.big : null),
    status: tg.chatSubtitle(chat) || '',
    muted: !!tg.isMuted(chat)
  };
  if (info.kind === 'user') {
    Object.assign(out, {
      userId: info.userId, first: info.first, last: info.last, phone: info.phone, username: info.username,
      bio: info.bio, contact: info.isContact, bot: info.isBot, deleted: info.deleted, blocked: info.blocked, self: info.self,
      common: info.common || 0,
      canShare: !info.deleted && !info.self
    });
  } else {
    Object.assign(out, {
      description: info.description, username: info.username, link: info.username ? 'https://t.me/' + info.username : info.inviteLink,
      members: info.members,
      canAdd: c.tg.canAddMembers(c.chat),   // 1.10.7
      canManage: c.tg.manageRights(c.chat).admin || undefined,   // 1.18.0
      // app 0.9.8: Join / Leave in the info's menu
      canJoin: member.canJoin,
      canLeave: member.canLeave,
      owner: member.owner,
      memberList: info.memberList.map(function (m) {
        return { id: m.id, name: m.name, color: Number.isInteger(m.accent) ? m.accent : -1, photo: apiFileUrl(m.photo), status: m.status, role: m.role,
          title: m.title || undefined };
      }),
      canShare: !!(info.username || info.inviteLink)
    });
  }
  res.json(out);
});

// Shared photos and videos, voice messages, files or links (?from= for
// more): { items (messages; links: their links), next }.
// 1.9.2: the groups and channels shared with a person: { chats (apiChat
// rows), next (?from= for more, 0 at the end) }.
app.get('/api/v1/chat/:id/common', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const t = c.chat.type || {};
  if (t._ !== 'chatTypePrivate') return res.json({ chats: [], next: 0 });
  try {
    const found = await c.tg.commonChats(t.user_id, parseId(String(req.query.from || '')) || 0);
    res.json({ chats: found.chats.map(function (x) { return Object.assign(apiChat(c.tg, x), { status: c.tg.chatSubtitle(x) || '' }); }), next: found.next });
  } catch (err) {
    res.status(502).json({ error: 'telegram', message: describeError(err) });
  }
});

app.get('/api/v1/chat/:id/info/:type', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  if (!profileViews.TYPES[req.params.type] && req.params.type !== 'music') return res.status(404).json({ error: 'type', message: tr('Nothing like that here.') });
  const from = parseId(String(req.query.from || '')) || 0;
  const found = await c.tg.sharedMedia(c.chat.id, req.params.type, from);
  res.json({
    next: found.next || 0,
    items: found.messages.map(function (m) {
      const out = apiMessage(c.tg, c.chat, m, new Map());
      if (req.params.type === 'links') out.links = profileViews.linksOf(m);
      return out;
    })
  });
});

// 1.7.1, swipes in the chat list: read=1 (all read) / read=0 (marked
// unread), and deleting a chat (a private chat's history for us, a group
// or channel left). { ok }.
// (1.10.2: also the website's hold menu, XHR: 204.)
app.post(['/chat/:id/read-state', '/api/v1/chat/:id/read-state'], async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  try {
    await c.tg.setChatRead(c.chat.id, req.body.read === '1');
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  if (req.path.indexOf('/api/') !== 0) return res.status(204).end();
  res.json({ ok: true });
});

app.post('/api/v1/chat/:id/delete-chat', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  try {
    await c.tg.deleteChat(c.chat.id);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json({ ok: true });
});

// Leaves a group or channel (the info's menu): { ok }.
app.post('/api/v1/chat/:id/leave', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  if (!(await c.tg.membership(c.chat)).canLeave) return res.status(400).json({ error: 'leave', message: tr('You can\'t leave this chat here.') });
  try {
    await c.tg.leaveGroup(c.chat.id);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json({ ok: true });
});

// The user of a private chat, or null after answering.
function apiInfoUser(c, res) {
  const t = c.chat.type || {};
  if (t._ !== 'chatTypePrivate') {
    res.status(400).json({ error: 'user', message: tr('This isn\'t a person.') });
    return null;
  }
  return t.user_id;
}

app.post('/api/v1/chat/:id/info/contact', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const userId = apiInfoUser(c, res);
  if (!userId) return;
  const first = String(req.body.first || '').trim().slice(0, 64);
  const last = String(req.body.last || '').trim().slice(0, 64);
  if (!first) return res.status(400).json({ error: 'first', message: tr('Enter a first name.') });
  try {
    await c.tg.saveContact(userId, first, last);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json({ ok: true });
});

app.post('/api/v1/chat/:id/info/contact/delete', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const userId = apiInfoUser(c, res);
  if (!userId) return;
  try {
    await c.tg.deleteContact(userId);
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json({ ok: true });
});

app.post('/api/v1/chat/:id/info/block', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const userId = apiInfoUser(c, res);
  if (!userId) return;
  try {
    await c.tg.setBlocked(userId, req.body.on === '1');
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
  res.json({ ok: true });
});

// Share a person's contact card, or a group's / channel's link, with a
// chat we can post in: { chat: where it went }.
app.post('/api/v1/chat/:id/info/share', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const to = parseId(String(req.body.to || ''));
  const target = to === null ? null : c.tg.getChat(to);
  if (!target || !c.tg.canPostTo(target)) return res.status(400).json({ error: 'target', message: tr('You can\'t post there.') });
  try {
    if ((c.chat.type || {})._ === 'chatTypePrivate') {
      await c.tg.sendContact(target.id, c.chat.type.user_id);
    } else {
      const info = await c.tg.profile(c.chat);
      const link = info.username ? 'https://t.me/' + info.username : info.inviteLink;
      if (!link) throw new UserError(tr('This chat has no link to share.'));
      await c.tg.sendText(target.id, link, 0);
    }
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  res.json({ chat: apiChat(c.tg, target) });
});

// ---- app 0.7.5: topics, comments, folders ----

// A forum's topics (?v= as for chats: the chat's messages version).
app.get('/api/v1/chat/:id/topics', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const tg = c.tg, chat = c.chat;
  if (!tg.isForum(chat)) return res.status(404).json({ error: 'topics', message: tr('This group has no topics.') });
  const version = String(tg.getMessagesVersion(chat.id));
  if (String(req.query.v) === version) return res.status(204).end();
  res.json(await apiTopics(tg, chat, version));
});

// A forum's topic list for the app (1.4.3: also preloaded with the chats).
async function apiTopics(tg, chat, version) {
  const topics = await tg.forumTopics(chat.id).catch(function () { return []; });
  const muted = !!tg.isMuted(chat);
  return {
    version: version,
    title: chat.title || tr('Topics'),
    status: tg.chatSubtitle(chat) || '',
    topics: topics.filter(function (t) { return !t.info.is_hidden; }).map(row),
    // 1.10.5: topics Telegram hides (a hidden General): the app shows them
    // when the list is pulled down.
    hidden: topics.filter(function (t) { return t.info.is_hidden; }).map(row)
  };
  function row(t) {
      const msg = t.last_message;
      let preview = '';
      if (msg) {
        const media = mediaPreview(msg);
        const service = contentText(msg.content) === null;
        preview = media ? media.text : previewText(msg, service ? (msg.is_outgoing ? 'You' : tg.senderName(msg)) : '', tg, { channel: isChannelChat(chat) });
      }
      const who = msg ? previewAuthor(chat, msg, tg, false) : '';
      const shown = msg ? String(preview || '').replace(/\s+/g, ' ').trim().slice(0, 200) : tr('No messages yet');
      return {
        id: t.info.forum_topic_id,
        name: t.info.name,
        // 1.10.4: emoji ranges like a chat row's (the app's pictures).
        emoji: { title: emojiRanges(t.info.name || ''), who: emojiRanges(who), preview: emojiRanges(shown), draft: [] },
        // The topic's icon color (0xRRGGBB), for its round mark.
        iconColor: t.info.icon ? t.info.icon.color : 0x6fb9f0,
        general: !!t.info.is_general,
        closed: !!t.info.is_closed,
        pinned: !!t.is_pinned,
        who: who,
        preview: shown,
        date: msg ? msg.date : 0,
        lastId: msg ? msg.id : 0,
        out: !!(msg && msg.is_outgoing),
        read: !!(msg && msg.is_outgoing && chat.last_read_outbox_message_id >= msg.id),
        unread: t.unread_count || 0,
        // 1.6.2: where its "Unread messages" line goes, so the topic opens
        // there at once (like a chat row's).
        lastRead: t.unread_count > 0 ? t.last_read_inbox_message_id || 0 : 0,
        mentions: t.unread_mention_count || 0,
        reactions: t.unread_reaction_count || 0,
        muted: muted
      };
  }
}

// A channel post's comments: the discussion group and the thread to open
// there ({ chat, thread: the query for its requests }).
// ---- 1.18.0: managing groups and channels ----

// The Manage screen: the chat's settings and what we may change
// (tg.manageInfo), with its picture.
async function apiManage(tg, chat) {
  const info = await tg.manageInfo(chat);
  // (1.18.0: the reactions that can be picked, with their pictures.)
  info.reactionChoices = info.reactionChoices.map(function (e) { return { emoji: e, pic: emojiUrl(e) }; });
  return Object.assign(info, {
    id: chat.id,
    color: chat.accent_color_id,
    photo: apiFileUrl(chat.photo ? chat.photo.small : null)
  });
}

function apiMember(m) {
  return { id: m.id, name: m.name, color: Number.isInteger(m.accent) ? m.accent : -1, photo: apiFileUrl(m.photo), status: m.status,
    role: m.role, title: m.title || undefined, rights: m.rights || undefined, canEdit: m.canEdit || undefined, view: m.view || undefined,
    canRemove: m.canRemove || undefined, date: m.date || undefined, bio: m.bio || undefined,
    canRestrict: m.canRestrict || undefined, permissions: m.permissions || undefined, until: m.until,
    canTransfer: m.canTransfer || undefined };
}

// A group or channel where we're the owner or an admin, else an error
// answer and null.
async function manageChatFor(req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return null;
  const t = c.chat.type || {};
  if ((t._ !== 'chatTypeSupergroup' && t._ !== 'chatTypeBasicGroup') || !c.tg.manageRights(c.chat).admin) {
    res.status(403).json({ error: 'rights', message: tr('You can\'t change this.') });
    return null;
  }
  return c;
}

// A change, then the Manage screen as it is now.
function manageAction(run) {
  return async function (req, res) {
    const c = await manageChatFor(req, res);
    if (!c) return;
    try {
      const extra = await run(c, req.body || {});
      res.json(Object.assign(await apiManage(c.tg, c.chat), extra || {}));
    } catch (err) {
      return failAction(req, res, describeError(err));
    }
  };
}

function jsonField(value) {
  try { const v = JSON.parse(String(value || '')); return v && typeof v === 'object' ? v : null; } catch (e) { return null; }
}

app.get('/api/v1/chat/:id/manage', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  res.json(await apiManage(c.tg, c.chat));
});

app.post('/api/v1/chat/:id/manage/info', manageAction(function (c, b) {
  return c.tg.saveChatInfo(c.chat, String(b.title || ''), String(b.description || '').trim());
}));
app.post('/api/v1/chat/:id/manage/photo', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  receiveSquarePhoto(req, res, async function (square) {
    await c.tg.setChatPicture(c.chat, square);
    return apiManage(c.tg, c.chat);
  });
});
app.post('/api/v1/chat/:id/manage/photo/delete', manageAction(function (c) { return c.tg.setChatPicture(c.chat, null); }));
app.post('/api/v1/chat/:id/manage/toggle', manageAction(function (c, b) {
  return c.tg.manageToggle(c.chat, String(b.what || ''), b.on === '1');
}));
app.post('/api/v1/chat/:id/manage/reactions', manageAction(function (c, b) {
  const mode = ['all', 'some', 'none'].indexOf(b.mode) !== -1 ? b.mode : 'all';
  const chosen = jsonField(b.chosen);
  return c.tg.setReactionsAllowed(c.chat, mode, Array.isArray(chosen) ? chosen : null);
}));
app.post('/api/v1/chat/:id/manage/autodelete', manageAction(function (c, b) {
  return c.tg.setAutoDelete(c.chat, parseInt(b.seconds, 10) || 0);
}));
app.post('/api/v1/chat/:id/manage/slowmode', manageAction(function (c, b) {
  return c.tg.setSlowMode(c.chat, parseInt(b.seconds, 10) || 0);
}));
app.post('/api/v1/chat/:id/manage/permissions', manageAction(function (c, b) {
  return c.tg.setPermissions(c.chat, jsonField(b.permissions) || {});
}));
app.post('/api/v1/chat/:id/manage/username', manageAction(function (c, b) {
  return c.tg.setPublicName(c.chat, String(b.name || '').slice(0, 64));
}));
app.post('/api/v1/chat/:id/manage/revoke', manageAction(async function (c) {
  return { newLink: await c.tg.revokeInviteLink(c.chat) };
}));
app.post('/api/v1/chat/:id/manage/delete', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  try {
    await c.tg.deleteForAll(c.chat);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// Members for the Manage screens: ?filter=admins|banned|recent, &q=,
// &offset=. { members, next }.
app.get('/api/v1/chat/:id/manage/members', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  try {
    const got = await c.tg.manageMembers(c.chat, String(req.query.filter || 'recent'), String(req.query.q || '').slice(0, 64),
      Math.max(0, parseInt(req.query.offset, 10) || 0));
    res.json({ members: got.members.map(apiMember), next: got.next });
  } catch (err) {
    res.status(502).json({ error: 'telegram', message: describeError(err) });
  }
});

// user, action = remove | unban | admin (rights: JSON, title) | dismiss.
app.post('/api/v1/chat/:id/manage/member', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  const user = parseId(String(req.body.user || ''));
  if (!user || user < 0) return failAction(req, res, tr('You can\'t change this.'));
  try {
    // (1.18.0: { chat } = a basic group made a supergroup on the way.)
    const done = await c.tg.manageMember(c.chat, user, String(req.body.action || ''), jsonField(req.body.rights), String(req.body.title || ''),
      { upgrade: req.body.upgrade === '1' });
    res.json(Object.assign({ ok: true }, done && done.chat && done.chat !== c.chat.id ? { chat: done.chat } : {}));
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
});

// ---- 1.18.1: managing, part 2 ----

// Our invite links (?revoked=1: the revoked ones).
app.get('/api/v1/chat/:id/manage/links', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  res.json({ links: await c.tg.inviteLinks(c.chat, req.query.revoked === '1') });
});
// A new link, or link= changes to one: name, expires (unix), limit, approve.
app.post('/api/v1/chat/:id/manage/link', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  const b = req.body;
  try {
    await c.tg.saveInviteLink(c.chat, String(b.link || ''), { name: String(b.name || ''), expires: parseInt(b.expires, 10) || 0,
      limit: parseInt(b.limit, 10) || 0, approve: b.approve === '1' });
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});
// action: revoke / delete / deleteAll.
app.post('/api/v1/chat/:id/manage/link/action', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  try {
    await c.tg.inviteLinkAction(c.chat, String(req.body.link || ''), String(req.body.action || ''));
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});
app.get('/api/v1/chat/:id/manage/link/members', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  res.json({ members: (await c.tg.inviteLinkMembers(c.chat, String(req.query.link || ''))).map(apiMember) });
});

// One member's restrictions: user, permissions (JSON), until (unix).
app.post('/api/v1/chat/:id/manage/restrict', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  const user = parseId(String(req.body.user || ''));
  if (!user || user < 0) return failAction(req, res, tr('You can\'t change this.'));
  try {
    await c.tg.restrictMember(c.chat, user, jsonField(req.body.permissions), parseInt(req.body.until, 10) || 0);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// Handing the chat over: GET says whether it can be done now; POST with
// user + password does it.
app.get('/api/v1/chat/:id/manage/transfer', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  res.json(await c.tg.canTransfer());
});
app.post('/api/v1/chat/:id/manage/transfer', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  const user = parseId(String(req.body.user || ''));
  if (!user || user < 0) return failAction(req, res, tr('You can\'t change this.'));
  try {
    await c.tg.transferOwnership(c.chat, user, String(req.body.password || ''));
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// A channel's discussion group: GET the groups that can be; POST group=
// (0 = none; from a group: unlinks it).
app.get('/api/v1/chat/:id/manage/discussion', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  res.json({ chats: (await c.tg.discussionChoices(c.chat)).map(function (g) {
    return { id: g.id, title: g.title, photo: apiFileUrl(g.photo), color: Number.isInteger(g.accent) ? g.accent : -1 };
  }) });
});
app.post('/api/v1/chat/:id/manage/discussion', manageAction(function (c, b) {
  return c.tg.setDiscussion(c.chat, parseId(String(b.group || '')) || 0);
}));

// A basic group made a supergroup: { chat } = the new chat.
app.post('/api/v1/chat/:id/manage/upgrade', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  try {
    res.json({ chat: await c.tg.upgradeGroup(c.chat) });
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
});

// Recent actions, ?from= the next page's event id.
app.get('/api/v1/chat/:id/manage/log', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  const log = await c.tg.adminLog(c.chat, /^\d+$/.test(String(req.query.from || '')) ? String(req.query.from) : 0);
  // (1.18.1) As a chat, oldest first: each event's line (names tappable),
  // then the message it's about, or its details as a bubble from whoever
  // did it.
  const isChannel = !!(c.chat.type && c.chat.type.is_channel);
  const out = [];
  log.events.slice().reverse().forEach(function (e) {
    const links = [];
    let from = 0;
    [{ id: e.whoId, name: e.who, chat: e.whoChat }].concat(e.people).forEach(function (p) {
      if (!p.id || !p.name) return;
      const at = e.text.indexOf(p.name, from);
      if (at < 0) return;
      links.push(p.chat ? { o: at, l: p.name.length, id: p.id, chat: true } : { o: at, l: p.name.length, id: p.id });
      from = at + p.name.length;
    });
    out.push({ id: 0, date: e.date, service: e.text, serviceLinks: links.length ? links : undefined, event: e.id });
    if (e.message) {
      const m = apiMessage(c.tg, c.chat, e.message, null);
      m.out = false;   // (on the left, like everyone's in the log)
      if (e.original) m.reply = { id: 0, name: tr('Original message'), text: e.original.replace(/\s+/g, ' ').slice(0, 100), color: -1 };
      m.event = e.id;
      out.push(m);
    } else if (e.detail) {
      const sender = { sender_id: e.whoChat ? { _: 'messageSenderChat', chat_id: e.whoId } : { _: 'messageSenderUser', user_id: e.whoId } };
      const accent = c.tg.senderAccent(sender);
      out.push({ id: 0, date: e.date, out: false, text: e.detail, sender: e.who, senderId: e.whoId, senderChat: e.whoChat || undefined,
        senderColor: Number.isInteger(accent) && accent >= 0 && accent <= 6 ? accent : -1, senderPhoto: apiFileUrl(c.tg.senderPhoto(sender)),
        event: e.id });
    }
  });
  res.json({ messages: out, next: log.next, channel: isChannel || undefined });
});

app.get('/api/v1/chat/:id/manage/requests', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  res.set('Cache-Control', 'no-store');
  res.json({ requests: (await c.tg.joinRequests(c.chat)).map(apiMember) });
});
app.post('/api/v1/chat/:id/manage/request', async function (req, res) {
  const c = await manageChatFor(req, res);
  if (!c) return;
  const user = parseId(String(req.body.user || ''));
  if (!user || user < 0) return failAction(req, res, tr('You can\'t change this.'));
  try {
    await c.tg.answerJoinRequest(c.chat, user, req.body.approve === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.json({ ok: true });
});

// 1.17.0: a reply in the Replies chat, in its comments: { chat (a list
// row), thread (the comments' query, '' when not in a thread), at }.
app.get('/api/v1/chat/:id/view/:mid', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  const m = mid ? await c.tg.getMessage(c.chat.id, mid) : null;
  const place = m ? await c.tg.replyPlace(m) : null;
  const chat = place ? c.tg.getChat(place.chatId) : null;
  if (!chat) return res.status(404).json({ error: 'gone', message: tr('This message isn\u2019t available.') });
  res.json({ chat: apiChat(c.tg, chat), thread: place.query, at: place.at });
});

app.get('/api/v1/chat/:id/comments/:post', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const post = parseId(req.params.post);
  const t = post ? await c.tg.commentThread(c.chat.id, post) : null;
  const group = t ? c.tg.getChat(t.chatId) : null;
  if (!group) return res.status(404).json({ error: 'comments', message: tr('Comments aren\'t available for this post.') });
  res.json({ chat: apiChat(c.tg, group), thread: 'thread=' + t.root + '&from=' + c.chat.id + '&post=' + post });
});

// A folder to edit (id, or 'new'): its name, chosen chats, and every chat
// to choose from (?chat= starts a new one with that chat).
app.get('/api/v1/folders/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const id = req.params.id === 'new' ? 0 : parseInt(req.params.id, 10) || 0;
  const preset = parseId(String(req.query.chat || ''));
  let folder = { name: '', chatIds: preset !== null && !id ? [preset] : [] };
  if (id) {
    folder = await tg.getFolder(id);
    if (!folder) return res.status(404).json({ error: 'folder', message: tr('This folder is gone.') });
  }
  await tg.ensureChats(CHATS_MAX);
  res.json({
    id: id,
    name: folder.name,
    chatIds: folder.chatIds,
    chats: tg.getChats(CHATS_MAX).map(function (chat) {
      const saved = tg.isSavedMessages(chat);
      return {
        id: chat.id,
        title: saved ? tr('Saved Messages') : (chat.title || tr('Deleted account')),
        saved: saved,
        color: chat.accent_color_id,
        photo: saved ? '' : apiFileUrl(chat.photo ? chat.photo.small : null)
      };
    })
  });
});

// Saves a folder (id 0: a new one; chats: comma-separated ids). { id }
app.post('/api/v1/folders/save', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = parseInt(req.body.id, 10) || 0;
  const name = String(req.body.name || '').replace(/^\s+|\s+$/g, '').slice(0, 12);
  const chatIds = String(req.body.chats || '').split(',').map(function (v) { return parseId(v.trim()); })
    .filter(function (v) { return v !== null; }).slice(0, 200);
  if (!name) return res.status(400).json({ error: 'name', message: tr('Enter a folder name.') });
  if (!chatIds.length) return res.status(400).json({ error: 'chats', message: tr('Choose at least one chat.') });
  try {
    res.json({ id: await tg.saveFolder(id, name, chatIds) });
  } catch (err) {
    res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
});

app.post('/api/v1/folders/:id/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  const id = parseInt(req.params.id, 10);
  if (id > 0) {
    try {
      await tg.deleteFolder(id);
    } catch (err) { /* already gone */ }
  }
  res.json({ ok: true });
});

function isGroupChat(chat) {
  const t = chat.type ? chat.type._ : '';
  return t === 'chatTypeBasicGroup' || (t === 'chatTypeSupergroup' && !chat.type.is_channel);
}

// The app's chat list preview (1.6.2): { text, label }, label = how many
// characters at the start name the kind of message (blue): "Photo",
// "Sticker", a file's name...; a caption follows (or replaces it for
// photos and videos, which show their picture).
function listPreview(msg, media) {
  const c = msg.content;
  const cap = c.caption && c.caption.text ? c.caption.text.replace(/\s+/g, ' ').trim() : '';
  if (media) return cap ? { text: cap, label: 0 } : { text: media.text, label: media.text.length };
  if (c._ === 'messageDocument') {
    const name = (c.document && c.document.file_name) || tr('File');
    return { text: cap ? name + ', ' + cap : name, label: name.length };
  }
  const t = contentText(c) || '';
  if (c._ === 'messageSticker') return { text: t, label: t.length };
  const m = /^\[([^\]]+)\]\s*/.exec(t);
  if (!m) return { text: t, label: 0 };
  const rest = t.slice(m[0].length);
  return { text: rest ? m[1] + ', ' + rest : m[1], label: m[1].length };
}

function apiChat(tg, chat, key) {
  const msg = chat.last_message;
  const saved = tg.isSavedMessages(chat);
  const counts = tg.listCounts(chat);
  const draft = tg.draftOf ? tg.draftOf(chat) : null;
  const block = tg.postBlock(chat);
  let preview = '';
  let label = 0;
  let thumb = null;
  if (msg) {
    const media = mediaPreview(msg);
    // A photo / video's small picture before the preview (app 0.3.3).
    if (media && (media.mini || media.file)) {
      thumb = { mini: media.mini && media.mini.data ? media.mini.data : '', src: apiFileUrl(media.file), round: !!media.round };
    }
    const service = contentText(msg.content) === null;
    preview = media ? media.text : previewText(msg, service ? (msg.is_outgoing ? 'You' : tg.senderName(msg)) : '', tg, { channel: isChannelChat(chat) });
    if (!service) {
      const listed = listPreview(msg, media);
      preview = listed.text;
      label = listed.label;
    }
  } else if (tg.chatSubtitle) {
    preview = tg.chatSubtitle(chat);
  }
  preview = String(preview || '').replace(/\s+/g, ' ').trim().slice(0, 200);
  label = Math.min(label, preview.length);
  const title = saved ? tr('Saved Messages') : (chat.title || tr('Deleted account'));
  // 1.6.2: "You:" / "Name:" only in groups, like Telegram (none in
  // private chats or channels).
  const who = msg && isGroupChat(chat) ? previewAuthor(chat, msg, tg, saved) : '';
  const draftText = draft ? String(draft.text || '').replace(/\s+/g, ' ').trim().slice(0, 200) : null;
  return {
    id: chat.id,
    title: title,
    saved: saved,
    replies: tg.isRepliesChat(chat) || undefined,
    group: isGroupChat(chat),
    who: who,
    preview: preview,
    // 1.6.2: the first `label` characters of the preview are a kind of
    // message ("Photo", "Sticker", a file's name), blue in the list; emoji
    // ranges of the title / who / preview / draft (as on messages).
    label: label,
    emoji: { title: emojiRanges(title), who: emojiRanges(who), preview: emojiRanges(preview), draft: draftText ? emojiRanges(draftText) : [] },
    // 1.4.3: a forum's last message's topic (a line above the preview).
    topic: msg && tg.lastTopicName ? tg.lastTopicName(chat) : '',
    thumb: draft ? null : thumb,
    draft: draftText,
    date: msg ? msg.date : 0,
    out: !!(msg && msg.is_outgoing && !saved),
    read: !!(msg && msg.is_outgoing && chat.last_read_outbox_message_id >= msg.id),
    marked: !!chat.is_marked_as_unread,   // (1.7.1: a blue dot without a count)
    unread: counts.unread || 0,
    mentions: counts.mentions || 0,
    reactions: counts.reactions || 0,
    muted: !!tg.isMuted(chat),
    pinned: !!tg.isPinnedIn(chat, key || 'chatListMain'),
    // app 0.7.5: a forum opens its topic list.
    forum: !!tg.isForum(chat),
    online: !saved && !!tg.isOnline(chat),
    color: chat.accent_color_id,
    photo: saved || tg.isRepliesChat(chat) ? '' : apiFileUrl(chat.photo ? chat.photo.small : null),
    // app 0.5.6: the chat opens with the right bar (Mute / Join / why not)
    // before its first answer, and knows if its kept messages are current.
    block: block ? block.text : null,
    limits: tg.sendLimits(chat),
    join: !!(block && block.join),
    mute: !!(block && block.mute),
    lastId: msg ? msg.id : 0,
    // app 0.7.5: where its "Unread messages" line goes (0: nothing unread),
    // so the chat opens there at once from what's kept on the phone.
    lastRead: counts.unread > 0 && !tg.isForum(chat) ? chat.last_read_inbox_message_id : 0
  };
}

// ---- Chats ----------------------------------------------------------------

// The chat list shows CHATS_FIRST chats and grows by CHATS_MORE as the
// user scrolls down (app.js asks /chats/list with a bigger n).
const CHATS_FIRST = 50;
const CHATS_MORE = 20;     // per batch when scrolling (small: quick to send and add)
const CHATS_PRELOAD = 40;  // loaded from Telegram ahead of the next batch
const CHATS_MAX = 1000;

// Which chat list a page shows: ?list=archive, ?folder=<id>, else the main
// list. Returns { key (see tg.getChats), query (to repeat in links) }.
// fields: req.query (pages, polls) or req.body (actions from the list).
function chatListOf(fields, tg) {
  if (fields.list === 'archive') return { key: 'chatListArchive', query: 'list=archive' };
  const folder = parseInt(fields.folder, 10);
  if (folder > 0 && tg.getFolders().some(function (f) { return f.id === folder; })) {
    return { key: 'folder:' + folder, query: 'folder=' + folder };
  }
  return { key: 'chatListMain', query: '' };
}

// The chat list last opened on this device (0.9.6): its query ('folder=3',
// 'list=archive' or '' for All), in a cookie, so "Chats" in a chat goes
// back to that list, scrolled to the chat.
const LIST_COOKIE = 'rg_list';

function lastListQuery(req) {
  const v = parseCookies(req)[LIST_COOKIE] || '';
  return /^(list=archive|folder=\d{1,6})$/.test(v) ? v : '';
}

// "Chats" in a chat: back to the last list, at this chat.
function chatsBackHref(req, chat) {
  const q = lastListQuery(req);
  return '/chats?' + (q ? q + '&' : '') + 'at=' + chat.id;
}

app.get('/chats', async function (req, res) {
  const tg = await currentClient(req);
  if (!tg || !tg.isReady()) return res.redirect(303, '/tg');
  tg.leaveChat();
  const list = chatListOf(req.query, tg);
  res.append('Set-Cookie', LIST_COOKIE + '=' + list.query + '; Path=/; HttpOnly; Secure; SameSite=Lax');
  // ?at=<chat>: back from that chat: show enough chats to include it, and
  // the page opens scrolled to it (data-at).
  const at = parseId(String(req.query.at || ''));
  let count = CHATS_FIRST;
  if (at) {
    for (let i = 0; i < 3; i++) {
      const index = tg.getChats(CHATS_MAX, list.key).findIndex(function (c) { return c.id === at; });
      if (index === -1 || index + 15 <= count) break;
      count = Math.min(CHATS_MAX, index + 15);
      await tg.ensureChats(count, list.key);
    }
  }
  const hasMore = await tg.ensureChats(count, list.key);
  send(res, chatsPage({
    platform: res.locals.platform,
    csrf: req.rgSession.csrf,
    at: at,
    chats: tg.getChats(count, list.key),
    loaded: tg.areChatsLoaded(),
    version: tg.getVersion(),
    hasMore: hasMore,
    gate: !!gate,
    peers: tg,
    me: tg.me(),
    list: list,
    folders: tg.getFolders(),
    archive: list.key === 'chatListMain' ? tg.archiveSummary() : null,
    archiveHidden: res.locals.prefs.archiveHidden
  }));
  // Get the first scroll batch from Telegram meanwhile.
  tg.ensureChats(CHATS_FIRST + CHATS_PRELOAD, list.key).catch(function () {});
});

// Poll endpoint: 204 if nothing changed since ?v=, else the first n chats
// (the page asks for more by sending a bigger n and no version).
// X-Has-More says whether there are chats after them. ?list= / ?folder= as
// for /chats. 409 if this session isn't logged in, so the page can reload.
app.get('/chats/list', async function (req, res) {
  const tg = await currentClient(req);
  if (!tg || !tg.isReady()) return res.status(409).end();
  const list = chatListOf(req.query, tg);
  if (req.query.from !== undefined) {
    // Scrolling: only the next batch of rows, to append (?from=<shown>).
    const from = Math.min(CHATS_MAX, Math.max(0, parseInt(req.query.from, 10) || 0));
    const hasMore = await tg.ensureChats(from + CHATS_MORE, list.key);
    const rows = tg.getChats(from + CHATS_MORE, list.key).slice(from);
    res.set('X-Has-More', hasMore ? '1' : '0');
    send(res, chatRows(rows, tg, list.key).__raw);
    // Get the batch after this one from Telegram meanwhile.
    tg.ensureChats(from + CHATS_MORE + CHATS_PRELOAD, list.key).catch(function () {});
    return;
  }
  const n = Math.min(CHATS_MAX, Math.max(CHATS_FIRST, parseInt(req.query.n, 10) || CHATS_FIRST));
  const hasMore = await tg.ensureChats(n, list.key);
  const version = tg.getVersion();
  if (String(req.query.v) === String(version)) return res.status(204).end();
  res.set('X-List-Version', String(version));
  res.set('X-Has-More', hasMore ? '1' : '0');
  const archive = list.key === 'chatListMain' ? tg.archiveSummary() : null;
  send(res, chatListItems(tg.getChats(n, list.key), tg.areChatsLoaded(), tg, archive, list.key, res.locals.prefs.archiveHidden).__raw);
});

// ---- Folders and the archive -------------------------------------------------

app.get('/folders', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, foldersPage(res.locals.platform, tg.getFolders()));
});

// Create (/folders/new) or edit a folder: name and chosen chats.
app.get('/folders/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = req.params.id === 'new' ? 0 : parseInt(req.params.id, 10);
  // ?chat=<id>: "New folder..." from a chat's hold sheet starts with that chat.
  const preset = parseId(String(req.query.chat || ''));
  let folder = { name: '', chatIds: preset !== null && !id ? [preset] : [] };
  if (id) {
    folder = await tg.getFolder(id);
    if (!folder) return res.redirect(303, '/folders');
  }
  await tg.ensureChats(CHATS_MAX);
  send(res, folderEditPage(res.locals.platform, req.rgSession.csrf, id, folder, tg.getChats(CHATS_MAX), tg));
});

app.post('/folders/save', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseInt(req.body.id, 10) || 0;
  const name = String(req.body.name || '').replace(/^\s+|\s+$/g, '').slice(0, 12);
  const chatIds = [].concat(req.body.chats || []).map(function (v) { return parseId(String(v)); })
    .filter(function (v) { return v !== null; }).slice(0, 200);
  const again = async function (error) {
    send(res, folderEditPage(res.locals.platform, req.rgSession.csrf, id, { name: name, chatIds: chatIds },
      tg.getChats(CHATS_MAX), tg, error), 400);
  };
  if (!name) return again('Enter a folder name.');
  if (!chatIds.length) return again('Choose at least one chat.');
  let saved;
  try {
    saved = await tg.saveFolder(id, name, chatIds);
  } catch (err) {
    return again(describeError(err));
  }
  res.redirect(303, '/chats?folder=' + saved);
});

app.get('/folders/:id/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseInt(req.params.id, 10);
  const folder = id > 0 ? await tg.getFolder(id) : null;
  if (!folder) return res.redirect(303, '/folders');
  send(res, folderDeletePage(res.locals.platform, req.rgSession.csrf, id, folder.name));
});

app.post('/folders/:id/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseInt(req.params.id, 10);
  if (id > 0) {
    try {
      await tg.deleteFolder(id);
    } catch (err) { /* already gone */ }
  }
  res.redirect(303, '/folders');
});

// For the chat list's hold sheet: is the chat pinned in the list shown
// (?list= / ?folder= as for /chats), archived, and which folders it's in
// (JSON).
app.get(['/chat/:id/lists', '/api/v1/chat/:id/lists'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const place = tg.pinPlace(chat, chatListOf(req.query, tg).key);
  res.json({
    pinned: !!place,
    canMoveUp: !!place && place.index > 0,
    canMoveDown: !!place && place.index < place.count - 1,
    archived: tg.isInList(chat, 'chatListArchive'),
    // 1.10.2: Mark as Read / Unread
    unread: chat.unread_count > 0 || !!chat.is_marked_as_unread,
    folders: tg.getFolders().map(function (f) {
      return { id: f.id, name: f.name, in: tg.isInList(chat, 'folder:' + f.id) };
    })
  });
});

// Pin (on=1) or unpin (on=0) a chat in one list: list=archive / folder=<id>
// as for /chats, else All. Pins in one list don't touch the others. XHR: 204.
app.post(['/chat/:id/pin-chat', '/api/v1/chat/:id/pin-chat'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const list = chatListOf(req.body, c.tg);
  if (!c.tg.isInList(c.chat, list.key) && !c.tg.isPinnedIn(c.chat, list.key)) return failAction(req, res, tr('This chat isn\'t in this list.'));
  try {
    await c.tg.setPinnedIn(c.chat.id, list.key, req.body.on === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Reactions (0.9.2). The emoji we may react with (JSON { reactions: [{
// emoji, html }] }: html shows newer emoji as pictures), and putting /
// taking back a reaction (XHR, 204).
app.get('/chat/:id/msg/:mid/reactions', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const mid = parseId(req.params.mid);
  if (id === null || !mid || !tg.getChat(id)) return res.status(404).end();
  const to = await tg.reactTarget(id, mid);   // (1.17.0)
  const list = await tg.availableReactions(to.chatId, to.msgId);
  res.set('Cache-Control', 'no-store');
  res.json({ reactions: list.map(function (e) { return { emoji: e, html: emojiImage(e) }; }) });
});

app.post(['/chat/:id/react', '/api/v1/chat/:id/react'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  const emoji = String(req.body.emoji || '');
  if (!mid || !emoji || emoji.length > 16) return failAction(req, res, tr('Not a reaction.'));
  // (1.4.4: TDLib puts the reaction on the message at once; Telegram's
  // answer can take seconds when the session is busy. After half a second
  // the answer goes without it: a later failure only shows in the next
  // poll, which has the message as Telegram has it.)
  let failure = null;
  // (1.17.0: a reply in the Replies chat reacts on the comment itself.)
  const to = await c.tg.reactTarget(c.chat.id, mid);
  const op = c.tg.setReaction(to.chatId, to.msgId, emoji, req.body.on === '1');
  const outcome = await Promise.race([
    op.then(function () { return 'ok'; }, function (err) { failure = err; return 'failed'; }),
    new Promise(function (resolve) { setTimeout(resolve, 500, 'slow'); })
  ]);
  if (outcome === 'failed') return failAction(req, res, describeError(failure));
  if (outcome === 'slow') op.catch(function (err) { console.error('[react] failed:', err.message || err); });
  if (req.path.indexOf('/api/v1/') !== 0) return res.status(204).end();
  // The app: the message's reactions now (with Premium, several of ours).
  const m = await Promise.race([
    c.tg.getMessage(to.chatId, to.msgId).catch(function () { return null; }),
    new Promise(function (resolve) { setTimeout(resolve, 1000, null); })
  ]);
  res.json(m ? { ok: true, reactions: apiReactions(m, c.tg, c.tg.getChat(to.chatId) || c.chat) } : { ok: true });
});

// Moves a pinned chat one place up or down (dir=up|down) among the pins of a
// list (list= / folder= as for pin-chat). XHR: 204.
app.post(['/chat/:id/pin-move', '/api/v1/chat/:id/pin-move'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const list = chatListOf(req.body, c.tg);
  try {
    await c.tg.movePin(c.chat.id, list.key, req.body.dir === 'up' ? -1 : 1);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Archive (on=1) or unarchive (on=0) a chat. XHR: 204.
app.post(['/chat/:id/archive', '/api/v1/chat/:id/archive'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  try {
    await c.tg.setArchived(c.chat.id, req.body.on === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Add (on=1) or remove (on=0) a chat from a folder. XHR: 204.
app.post(['/chat/:id/folder', '/api/v1/chat/:id/folder'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const folderId = parseInt(req.body.folder, 10);
  const folder = folderId > 0 ? await c.tg.getFolder(folderId) : null;
  if (!folder) return res.status(404).end();
  const ids = folder.chatIds.filter(function (x) { return x !== c.chat.id; });
  if (req.body.on === '1') ids.push(c.chat.id);
  if (!ids.length) return failAction(req, res, tr('A folder needs at least one chat. Delete the folder instead.'));
  try {
    await c.tg.saveFolder(folderId, folder.name, ids);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Search: chats by name and messages in all chats. As you type, app.js gets
// just the results (XHR); without JavaScript this is a page. ?offset= is the
// next page of message results ("More results").
const SEARCH_CHATS = 10;
const SEARCH_MESSAGES = 30;

app.get('/search', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return isXhr(req) ? res.status(409).end() : res.redirect(303, '/tg');
  const query = String(req.query.q || '').replace(/^\s+|\s+$/g, '').slice(0, 100);
  const offset = String(req.query.offset || '');
  if (!query) return isXhr(req) ? send(res, '') : res.redirect(303, '/chats');
  let found = { messages: [], nextOffset: '' };
  try {
    found = await tg.searchMessages(query, offset, SEARCH_MESSAGES);
  } catch (err) {
    console.error('[search] searchMessages failed:', err.message || err);
  }
  const getChat = function (id) { return tg.getChat(id); };
  if (offset) {
    // "More results": just the next message rows.
    return send(res, messageRows(found, query, tg, getChat).__raw);
  }
  const chats = await tg.searchChats(query, SEARCH_CHATS);
  const results = searchResults(query, chats, found, tg, getChat);
  if (isXhr(req)) return send(res, results.__raw);
  send(res, searchPage(res.locals.platform, query, results));
});

// ---- New group / New channel ---------------------------------------------------

app.get('/new/group', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, newGroupPage(res.locals.platform, req.rgSession.csrf, await tg.contacts()));
});

app.post('/new/group', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const title = String(req.body.title || '').replace(/^\s+|\s+$/g, '').slice(0, 128);
  const picked = [].concat(req.body.members || []).map(function (v) { return parseId(String(v)); })
    .filter(function (v) { return v && v > 0; }).slice(0, 200);
  if (!title) {
    return send(res, newGroupPage(res.locals.platform, req.rgSession.csrf, await tg.contacts(),
      { error: 'Enter a group name.', picked: picked }), 400);
  }
  let created;
  try {
    created = await tg.createGroup(title, picked);
  } catch (err) {
    return send(res, newGroupPage(res.locals.platform, req.rgSession.csrf, await tg.contacts(),
      { error: describeError(err), title: title, picked: picked }), 400);
  }
  if (created.failed) {
    // Some people's privacy settings don't let others add them to groups.
    return send(res, messagePage(res.locals.platform, 'Group created',
      created.failed + (created.failed === 1 ? ' person' : ' people') + ' couldn\'t be added because of their privacy settings. You can send them an invite link instead.',
      '/chat/' + created.chatId + '#bottom', 'Open the group'));
  }
  res.redirect(303, '/chat/' + created.chatId + '#bottom');
});

app.get('/new/channel', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, newChannelPage(res.locals.platform, req.rgSession.csrf));
});

app.post('/new/channel', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const title = String(req.body.title || '').replace(/^\s+|\s+$/g, '').slice(0, 128);
  const description = String(req.body.description || '').replace(/^\s+|\s+$/g, '').slice(0, 255);
  if (!title) {
    return send(res, newChannelPage(res.locals.platform, req.rgSession.csrf,
      { error: 'Enter a channel name.', description: description }), 400);
  }
  let chatId;
  try {
    chatId = await tg.createChannel(title, description);
  } catch (err) {
    return send(res, newChannelPage(res.locals.platform, req.rgSession.csrf,
      { error: describeError(err), title: title, description: description }), 400);
  }
  res.redirect(303, '/chat/' + chatId + '#bottom');
});

// ---- Settings ----------------------------------------------------------------

app.get('/settings', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, settingsPage(res.locals.platform, req.rgSession.csrf, tg.me(), res.locals.prefs, !!gate));
});

// Turns a preference (dark theme, auto-download photos) on or off.
app.post('/settings/pref', function (req, res) {
  prefs.set(res, String(req.body.name || ''), req.body.on === '1');
  // From the chat list's hold sheet (Hide / Unhide Archived chats): XHR.
  if (req.get('X-Requested-With') === 'XMLHttpRequest') return res.status(204).end();
  res.redirect(303, '/settings');
});

async function renderProfile(req, res, tg, opts, status) {
  opts = Object.assign({ me: tg.me(), photos: await tg.myProfilePhotos() }, opts);
  if (opts.bio === undefined && !opts.values) opts.bio = await tg.myBio();
  send(res, profilePage(res.locals.platform, req.rgSession.csrf, opts), status);
}

app.get('/settings/profile', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const saved = req.query.saved === 'photo' ? 'New photo set. It can take a moment to show everywhere.'
    : req.query.saved ? 'Saved.' : '';
  await renderProfile(req, res, tg, { saved: saved });
});

app.post('/settings/profile', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const clean = function (v, max) { return String(v || '').replace(/^\s+|\s+$/g, '').slice(0, max); };
  const values = {
    first: clean(req.body.first, 64),
    last: clean(req.body.last, 64),
    // A bio can't have line breaks (the box wraps, but Return can add them).
    bio: clean(String(req.body.bio || '').replace(/\s*[\r\n]+\s*/g, ' '), (tg.me() || {}).bioMax || 70),
    username: clean(req.body.username, 32).replace(/^@/, '')
  };
  if (!values.first) return renderProfile(req, res, tg, { values: values, error: 'Enter a first name.' }, 400);
  if (values.username && !/^[A-Za-z][A-Za-z0-9_]{4,31}$/.test(values.username)) {
    return renderProfile(req, res, tg, { values: values, error: FRIENDLY_ERRORS.USERNAME_INVALID }, 400);
  }
  try {
    await tg.saveProfile(values);
  } catch (err) {
    return renderProfile(req, res, tg, { values: values, error: describeError(err) }, 400);
  }
  res.redirect(303, '/settings/profile?saved=1');
});

// New profile photo: one JPEG/PNG of at most PHOTO_UPLOAD_MAX, streamed to
// the session's folder (uploads/), then given to TDLib. The CSRF token is
// the form's first field, so it's checked before any file is accepted.
const PHOTO_UPLOAD_MAX = 10 * 1024 * 1024;
const CROP_PREVIEW = 900;  // longest side of the preview the crop page shows
const PROFILE_PHOTO = 640; // size of the square profile photo we send
const UPLOAD_NAME = /^photo-\d+$/;

// An upload of this session, by its base name (photo-<time>), or null.
function uploadFile(req, base, suffix) {
  if (!UPLOAD_NAME.test(String(base || ''))) return null;
  const f = path.join(req.rgSession.dir, 'uploads', base + suffix);
  return fs.existsSync(f) ? f : null;
}
const UPLOAD_KEEP_MS = 60 * 60 * 1000;

app.post('/settings/photo', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const dir = path.join(req.rgSession.dir, 'uploads');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  // Old uploads: TDLib is long done with them.
  fs.readdirSync(dir).forEach(function (name) {
    const f = path.join(dir, name);
    try {
      if (Date.now() - fs.statSync(f).mtimeMs > UPLOAD_KEEP_MS) fs.unlinkSync(f);
    } catch (e) { /* gone already */ }
  });

  let csrfOk = false;
  let problem = tr('');
  let saving = null;
  let target = '';
  const bb = Busboy({ headers: req.headers, limits: { files: 1, fields: 5, fileSize: PHOTO_UPLOAD_MAX } });
  bb.on('field', function (name, value) {
    if (name === '_csrf' && value === req.rgSession.csrf) csrfOk = true;
  });
  bb.on('file', function (name, file, info) {
    const type = info.mimeType;
    if (!csrfOk || name !== 'photo' || !/^image\/(jpeg|png)$/.test(type)) {
      if (csrfOk && info.filename) problem = tr('Choose a JPEG or PNG photo.');
      file.resume();
      return;
    }
    target = path.join(dir, 'photo-' + Date.now() + (type === 'image/png' ? '.png' : '.jpg'));
    const out = fs.createWriteStream(target, { mode: 0o600 });
    file.on('limit', function () { problem = tr('That photo is too big (at most 10 MB).'); });
    saving = new Promise(function (resolve, reject) {
      out.on('finish', resolve);
      out.on('error', reject);
    });
    file.pipe(out);
  });
  bb.on('close', async function () {
    if (!csrfOk) {
      return send(res, messagePage(res.locals.platform, 'Expired form',
        'This form has expired. Go back, reload the page and try again.'), 403);
    }
    if (saving) await saving.catch(function () { problem = problem || tr('The upload failed. Try again.'); });
    if (problem || !saving) {
      if (target) fs.unlink(target, function () {});
      return renderProfile(req, res, tg, { error: problem || tr('Choose a photo first.') }, 400);
    }
    // Next: the crop page. Turn the photo upright (EXIF), and make a
    // smaller preview for the phone to frame on.
    const base = path.basename(target).replace(/\.(jpg|png)$/, '');
    try {
      await sharp(target).rotate().flatten({ background: '#ffffff' }).jpeg({ quality: 92 })
        .toFile(path.join(dir, base + '-upright.jpg'));
      await sharp(path.join(dir, base + '-upright.jpg'))
        .resize(CROP_PREVIEW, CROP_PREVIEW, { fit: 'inside', withoutEnlargement: true })
        .jpeg({ quality: 80 }).toFile(path.join(dir, base + '-preview.jpg'));
    } catch (err) {
      return renderProfile(req, res, tg, { error: 'That file isn\'t a photo Retrogram can read. Try another one.' }, 400);
    } finally {
      fs.unlink(target, function () {});
    }
    res.redirect(303, '/settings/photo/crop?f=' + base);
  });
  bb.on('error', function () {
    if (!res.headersSent) renderProfile(req, res, tg, { error: 'The upload failed. Try again.' }, 400);
  });
  req.pipe(bb);
});

// Crop page: the upright photo's preview under a square frame (iOS 6 style
// "Move and Scale"). public/profile.js lets the user move and zoom it; the
// form sends the square in preview pixels (default: the middle).
app.get('/settings/photo/crop', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const base = String(req.query.f || '');
  const preview = uploadFile(req, base, '-preview.jpg');
  if (!preview) return res.redirect(303, '/settings/profile');
  const meta = await sharp(preview).metadata();
  send(res, cropPage(res.locals.platform, req.rgSession.csrf, base, meta.width, meta.height));
});

app.get('/settings/photo/preview/:name', function (req, res) {
  const preview = uploadFile(req, req.params.name, '-preview.jpg');
  if (!preview) return res.status(404).end();
  res.set('Cache-Control', 'private, max-age=3600');
  res.type('image/jpeg').sendFile(preview);
});

app.post('/settings/photo/crop', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const base = String(req.body.f || '');
  const upright = uploadFile(req, base, '-upright.jpg');
  const preview = uploadFile(req, base, '-preview.jpg');
  if (!upright || !preview) return renderProfile(req, res, tg, { error: 'That photo is gone. Choose it again.' }, 400);
  try {
    const big = await sharp(upright).metadata();
    const small = await sharp(preview).metadata();
    // The square, from preview pixels to the full photo's, kept inside it.
    const k = big.width / small.width;
    const num = function (v) { const n = Number(v); return isFinite(n) ? n : 0; };
    const size = Math.max(1, Math.min(Math.round(num(req.body.size) * k), big.width, big.height));
    const left = Math.max(0, Math.min(Math.round(num(req.body.x) * k), big.width - size));
    const top = Math.max(0, Math.min(Math.round(num(req.body.y) * k), big.height - size));
    const square = path.join(path.dirname(upright), base + '-square.jpg');
    await sharp(upright).extract({ left: left, top: top, width: size, height: size })
      .resize(PROFILE_PHOTO, PROFILE_PHOTO).jpeg({ quality: 90 }).toFile(square);
    await tg.setProfilePhoto(square);
  } catch (err) {
    return renderProfile(req, res, tg, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/settings/profile?saved=photo');
});

// Deletes one of our profile photos (hold a photo in the gallery). XHR: 204.
app.post('/settings/photo/delete', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = String(req.body.id || '');
  if (!/^\d{1,20}$/.test(id)) return res.status(400).end();
  try {
    await tg.deleteProfilePhoto(id);
  } catch (err) {
    return res.status(400).type('text/plain').send(describeError(err));
  }
  res.status(204).end();
});

// The menu as a page, for browsers without JavaScript (with it, the chat
// list's sidebar shows the same).
app.get('/menu', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  send(res, menuPage(res.locals.platform, tg.me(), req.rgSession.csrf, !!gate));
});

// ---- One chat --------------------------------------------------------------

// The visitor's logged-in client, or null.
// (1.10.2) Asking makes us online, except for what the app asks by
// itself (preloads, other accounts' counts, emoji).
const QUIET_PATHS = /^\/(api\/v1\/(unread|preload|emoji)|emoji\/)/;
async function readyClient(req) {
  const tg = await currentClient(req);
  if (!tg || !tg.isReady()) return null;
  if (!QUIET_PATHS.test(req.path)) tg.touchOnline();
  refreshCountries(tg);
  return tg;
}

// 1.14.0: Telegram's countries for the app's login screen (a visitor
// there has no Telegram client yet): asked through any visitor's ready
// client once a week, kept in data/countries.json for everyone.
let countryList = null, countriesAt = 0, countriesAsking = false;
try {
  const kept = JSON.parse(fs.readFileSync(path.join(cfg.dataDir, 'countries.json'), 'utf8'));
  if (Array.isArray(kept.countries) && kept.countries.length) { countryList = kept.countries; countriesAt = kept.at || 0; }
} catch (e) { /* not yet */ }
function refreshCountries(tg) {
  if (countriesAsking || Date.now() - countriesAt < 7 * 86400 * 1000) return;
  countriesAsking = true;
  tg.countries().then(function (list) {
    if (!list.length) return;
    countryList = list;
    countriesAt = Date.now();
    fs.writeFile(path.join(cfg.dataDir, 'countries.json'), JSON.stringify({ at: countriesAt, countries: list }), function () {});
  }, function () { countriesAt = Date.now() - 6 * 86400 * 1000; })   // (again in a day)
    .then(function () { countriesAsking = false; });
}

app.get('/api/v1/countries', function (req, res) {
  if (!countryList) return res.status(503).json({ error: 'later', message: tr('Not known yet.') });
  res.set('Cache-Control', 'no-store');
  res.json({ countries: countryList });
});

// 1.10.5: a message's inline keyboard for the app (what a tap does is
// looked up again on the server: POST /button).
function inlineButtons(m) {
  const k = m.reply_markup;
  if (!k || k._ !== 'replyMarkupInlineKeyboard' || !k.rows.length) return undefined;
  const KINDS = { inlineKeyboardButtonTypeCallback: 'callback', inlineKeyboardButtonTypeUrl: 'url', inlineKeyboardButtonTypeCopyText: 'copy' };
  return k.rows.slice(0, 20).map(function (row) {
    return row.slice(0, 8).map(function (b) {
      return { text: String(b.text || '').slice(0, 100), kind: KINDS[b.type && b.type._] || 'other' };
    });
  });
}

// 1.10.5: a voice / video message's transcription, if asked for.
function transcriptOf(content) {
  const media = content && (content.voice_note || content.video_note);
  const r = media && media.speech_recognition_result;
  if (!r) return undefined;
  if (r._ === 'speechRecognitionResultText') return { text: r.text || '' };
  if (r._ === 'speechRecognitionResultPending') return { text: r.partial_text || '', pending: true };
  return { text: '', error: 'Couldn\u2019t recognize the speech.' };
}

// A voice / video message nobody played yet (ours: the other side; theirs: us).
function notOpened(m) {
  return (m.content._ === 'messageVoiceNote' && !m.content.is_listened) || (m.content._ === 'messageVideoNote' && !m.content.is_viewed);
}

// TDLib chat ids are integers (negative for groups and channels).
function parseId(value) {
  if (typeof value !== 'string' || !/^-?\d{1,19}$/.test(value)) return null;
  const n = Number(value);
  return Number.isSafeInteger(n) ? n : null;
}

// The messages a page marks as read when it shows them: all but unread
// mentions of us, which wait until they've been on screen (POST /seen), so
// the @ button doesn't vanish just because the chat was opened.
function readableIds(messages) {
  return messages.filter(function (m) { return !m.contains_unread_mention && !hasUnreadReactions(m); })
    .map(function (m) { return m.id; });
}

// New reactions to our message that we haven't seen (0.9.5): like unread
// mentions, read once on screen.
function hasUnreadReactions(m) {
  return !!(m.unread_reactions && m.unread_reactions.length);
}

// The thread a chat page shows, from ?topic= or ?thread=&from=&post= (in
// the page's links, its form actions and its requests): null for the whole
// chat, { topic, info (forumTopic), query } for a forum topic, or { root,
// from (the channel), post (its post), query } for a channel post's comments
// (root: the thread's first message in the discussion group). Passed as is
// to tg's history calls.
// 1.10.4: a topic stays a topic when Telegram can't describe it (or, with
// `quick`, takes over 1.5 s: routes that only need its id): a request in
// a topic used to fall back to the whole group (the @ button found other
// topics' mentions), or wait for getForumTopic (flood waits).
const TOPIC_STUB = { info: { get name() { return tr('Topic'); }, is_closed: false }, unread_count: 0, unread_mention_count: 0, unread_reaction_count: 0,
  last_read_inbox_message_id: 0, last_read_outbox_message_id: 0, last_message: null };

async function threadOf(fields, tg, chat, quick) {
  const topicId = parseInt(fields.topic, 10);
  if (topicId > 0 && tg.isForum(chat)) {
    let timer = null;
    const job = Promise.resolve(tg.forumTopic(chat.id, topicId)).catch(function () { return null; });
    const topic = quick
      ? await Promise.race([job, new Promise(function (resolve) { timer = setTimeout(function () { resolve(null); }, 1500); })]).finally(function () { clearTimeout(timer); })
      : await job;
    return { topic: topicId, info: topic || TOPIC_STUB, query: 'topic=' + topicId };
  }
  const root = parseId(String(fields.thread || ''));
  if (root && root > 0) {
    const from = parseId(String(fields.from || '')) || 0;
    const post = parseId(String(fields.post || '')) || 0;
    return { root: root, from: from, post: post, query: 'thread=' + root + (from ? '&from=' + from : '') + (post ? '&post=' + post : '') };
  }
  return null;
}

// Unread mentions of us and reactions to our messages for the @ and ♥
// buttons: in a topic, the topic's own (1.0.0); in comments, none.
function unreadCounts(chat, thread) {
  if (thread && thread.topic) {
    return { mentions: thread.info.unread_mention_count || 0, reactions: thread.info.unread_reaction_count || 0 };
  }
  if (thread) return { mentions: 0, reactions: 0 };
  return { mentions: chat.unread_mention_count || 0, reactions: chat.unread_reaction_count || 0 };
}

// A chat page's link back to itself (thread included).
function chatHref(chat, thread) {
  return '/chat/' + chat.id + (thread ? '?' + thread.query : '');
}

// Header and extras of a thread page (see chatPage's opts.thread).
async function threadView(tg, chat, thread) {
  if (!thread) return null;
  if (thread.topic) {
    return {
      query: thread.query, title: thread.info.info.name, subtitle: chat.title || '',
      back: { href: '/chat/' + chat.id, label: 'Topics' }, root: null, topic: thread.topic
    };
  }
  const channel = thread.from ? tg.getChat(thread.from) : null;
  const rootMsgs = await tg.threadRoot(chat.id, thread.root);
  return {
    query: thread.query, title: 'Comments', subtitle: channel ? channel.title : (chat.title || ''),
    back: channel ? { href: '/chat/' + channel.id + (thread.post ? '?at=' + thread.post : '#bottom'), label: 'Channel' } : { href: '/chats', label: 'Chats' },
    root: rootMsgs.length ? messageItems(chat, rootMsgs, tg, { noComments: true, asChannel: true, back: chatHref(chat, thread) }) : null,
    rootId: thread.root
  };
}

// Who may post where: in a topic (closed topics too), in comments, or in
// the chat.
function postBlockIn(tg, chat, thread) {
  if (thread && thread.topic) return tg.topicBlock(chat, thread.info);
  if (thread && thread.root) return tg.commentBlock(chat);
  return tg.postBlock(chat);
}

// Renders a chat page. opts: { beforeId, error, draft }
// opts: { beforeId (no-JS older page), aroundId (open at a message), error, draft }
// opts.thread: a topic or comments (threadOf), or null.
async function renderChat(req, res, tg, chat, opts, status) {
  opts = opts || {};
  const thread = opts.thread || null;
  const isLatest = !opts.beforeId && !opts.aroundId;
  // Read the version before the messages, so changes made meanwhile still
  // trigger a refresh on the next poll.
  const version = tg.getMessagesVersion(chat.id, thread);
  let messages;
  // A post's comments start from the first one (0.9.4); if there are more
  // than a page, newer ones load while scrolling down (?latest=1: the
  // newest, e.g. after sending or from the ↓ button).
  let fromStart = false;
  if (thread && thread.root && !opts.beforeId && !opts.aroundId && !opts.latest) {
    const first = await tg.getHistoryAfter(chat.id, thread.root, CHAT_PAGE, thread).catch(function () { return null; });
    if (first && first.hasMore) {
      messages = first.messages;
      fromStart = true;
    }
  }
  if (!messages) {
    messages = opts.aroundId
      ? await tg.getHistoryAround(chat.id, opts.aroundId, thread).catch(function () { return []; })
      : await tg.getHistory(chat.id, opts.beforeId || 0, CHAT_PAGE, thread).catch(function () { return []; });
  }
  let aroundId = opts.aroundId;
  let gotoId = 0;
  if (aroundId && !messages.some(function (m) { return m.id === aroundId; })) {
    // The message is gone (or never existed): open the chat normally.
    messages = await tg.getHistory(chat.id, 0, CHAT_PAGE, thread).catch(function () { return []; });
    aroundId = 0;
  } else if (aroundId && !thread && chat.last_message && messages.length &&
      messages[messages.length - 1].id >= chat.last_message.id) {
    // The page around the message reaches the newest one (e.g. back from a
    // post's comments): a normal live page, scrolled to that message, with
    // no "Latest messages" link for messages that aren't there.
    gotoId = aroundId;
    aroundId = 0;
  }
  // "Unread messages" line: before the first unread message, if it's among
  // the loaded ones (with more unread than that, the chat opens at the bottom).
  // In a topic, the topic's own read state counts; comments have none.
  const readState = thread && thread.topic ? thread.info : thread ? null : chat;
  const unreadAfter = readState && !gotoId && (isLatest || !aroundId) && readState.unread_count > 0 &&
    messages.some(function (m) { return !m.is_outgoing && m.id > readState.last_read_inbox_message_id; }) &&
    messages.length && messages[0].id <= readState.last_read_inbox_message_id
    ? readState.last_read_inbox_message_id : 0;
  // An around page that doesn't reach the newest message: newer ones load
  // while scrolling down (data-newest).
  const newestId = (aroundId && !thread && chat.last_message && messages.length &&
    messages[messages.length - 1].id < chat.last_message.id) || fromStart
    ? messages[messages.length - 1].id : 0;
  if ((isLatest && !fromStart) || (!aroundId && !fromStart)) {
    await tg.viewChat(chat.id);
    tg.markRead(chat.id, readableIds(messages), thread);
  } else {
    await tg.viewChat(chat.id);
  }
  const replies = await tg.replyTargets(chat.id, messages);
  const topicPins = thread && thread.topic ? await tg.pinnedMessages(chat.id, thread.topic).catch(function () { return []; }) : null;
  const pinned = topicPins ? topicPins[0] || null : thread ? null : await tg.pinnedMessage(chat.id);
  const pins = topicPins || (pinned ? await tg.pinnedMessages(chat.id).catch(function () { return []; }) : []);
  send(res, chatPage({
    platform: res.locals.platform,
    csrf: req.rgSession.csrf,
    chat: chat,
    messages: messages,
    peers: tg,
    version: version,
    olderId: fromStart ? null : messages.length >= (aroundId || gotoId ? 10 : CHAT_PAGE) ? messages[0].id : null,
    isLatest: !fromStart && (isLatest || (!!opts.aroundId && !aroundId)),
    fromStart: fromStart,
    newestId: newestId,
    aroundId: aroundId,
    gotoId: gotoId,
    replies: replies,
    pinned: pinned,
    pins: pins,
    forward: opts.forward,
    reply: opts.reply,
    search: opts.search || '',
    readOnly: postBlockIn(tg, chat, thread),
    autoLimits: res.locals.prefs.autoPhotos ? await tg.autoDownloadLimits() : null,
    subtitle: tg.chatSubtitle(chat),
    thread: await threadView(tg, chat, thread),
    mentions: unreadCounts(chat, thread).mentions,
    reactions: unreadCounts(chat, thread).reactions,
    backHref: chatsBackHref(req, chat),
    scheduled: thread ? 0 : (await tg.scheduledMessages(chat.id)).length,
    unreadAfter: unreadAfter,
    muted: tg.isMuted(chat),
    error: opts.error,
    draft: opts.draft
  }), status);
}

// A pending forward into `chat` (from the forward picker): { from, ids,
// title, preview }, or null if it isn't valid.
async function forwardDraft(tg, chat, fromValue, idsValue) {
  const from = parseId(String(fromValue || ''));
  const ids = idList(idsValue);
  if (!from || !ids.length || !tg.getChat(from) || !tg.canPostTo(chat)) return null;
  const first = await tg.getMessage(from, ids[0]);
  if (!first) return null;
  return {
    from: from,
    ids: ids,
    title: 'Forward ' + (ids.length > 1 ? ids.length + ' messages' : 'message') + ' from ' + tg.senderName(first),
    preview: quoteLine(first)
  };
}

function chatNotFound(res) {
  send(res, messagePage(res.locals.platform, 'Not found', 'This chat is not available.', '/chats', 'Chats'), 404);
}

app.get('/chat/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const beforeId = req.query.before !== undefined ? parseId(String(req.query.before)) : 0;
  const aroundId = req.query.at !== undefined ? parseId(String(req.query.at)) : 0;
  const thread = await threadOf(req.query, tg, chat);
  if (!thread && tg.isForum(chat)) {
    // A forum opens at its topics; a message link opens its topic there.
    const m = aroundId ? await tg.getMessage(chat.id, aroundId) : null;
    if (m && m.topic_id && m.topic_id._ === 'messageTopicForum') {
      return res.redirect(303, '/chat/' + chat.id + '?topic=' + m.topic_id.forum_topic_id + '&at=' + aroundId +
        (req.query.q ? '&q=' + encodeURIComponent(String(req.query.q).slice(0, 64)) : ''));
    }
    return renderTopics(req, res, tg, chat);
  }
  const forward = await forwardDraft(tg, chat, req.query.fwd_from, req.query.fwd_ids);
  // ?reply=<id>: open with a reply to that message set up (the info page's
  // viewer: Reply).
  // The chat's draft (0.9.7: kept by Telegram) fills the box, with its
  // reply, unless the page is about something else.
  const draft = !thread && !forward ? tg.draftOf(chat) : null;
  const replyId = parseId(String(req.query.reply || '')) || (draft && draft.replyTo) || null;
  const replyMsg = replyId && !forward && !postBlockIn(tg, chat, thread) ? await tg.getMessage(chat.id, replyId) : null;
  const reply = replyMsg ? { id: replyMsg.id, title: 'Reply to ' + tg.senderName(replyMsg), text: quoteLine(replyMsg) } : null;
  await renderChat(req, res, tg, chat, { beforeId: beforeId || 0, aroundId: aroundId || 0, forward: forward, thread: thread, reply: reply,
    latest: !!req.query.latest, draft: draft ? draft.text : '',
    // A search result opened (1.4.0): the strip that steps through them.
    search: String(req.query.q || '').replace(/\s+/g, ' ').trim().slice(0, 64) });
});

// ---- Topics (forum groups) and comments (channel posts) ----

async function renderTopics(req, res, tg, chat) {
  const version = tg.getMessagesVersion(chat.id);
  await tg.viewChat(chat.id);
  const topics = await tg.forumTopics(chat.id).catch(function () { return []; });
  send(res, topicsPage({
    platform: res.locals.platform, chat: chat, topics: topics, peers: tg, version: version,
    backHref: chatsBackHref(req, chat),
    subtitle: tg.chatSubtitle(chat)
  }));
}

// The topic list's poll: 204 if nothing changed since ?v=, else the rows.
app.get('/chat/:id/topics', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat || !tg.isForum(chat)) return res.status(404).end();
  const version = tg.getMessagesVersion(chat.id);
  if (String(req.query.v) === String(version)) return res.status(204).end();
  const topics = await tg.forumTopics(chat.id).catch(function () { return []; });
  res.set('X-List-Version', String(version));
  res.set('X-Chat-Status', encodeURIComponent(tg.chatSubtitle(chat)));
  send(res, topicRows(chat, topics, tg).__raw);
});

// "N comments" under a channel post: opens the post's thread in the
// channel's discussion group.
// 1.17.0: the website's View in chat (the Replies chat): the comments at
// the reply.
app.get('/chat/:id/view/:mid', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const mid = parseId(req.params.mid);
  const chat = id === null ? null : tg.getChat(id);
  const m = chat && mid ? await tg.getMessage(chat.id, mid) : null;
  const place = m ? await tg.replyPlace(m) : null;
  if (!place || !tg.getChat(place.chatId)) return chatNotFound(res);
  res.redirect(303, '/chat/' + place.chatId + '?' + (place.query ? place.query + '&' : '') + 'at=' + place.at);
});

app.get('/chat/:id/comments/:post', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const post = parseId(req.params.post);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat || !post) return chatNotFound(res);
  const t = await tg.commentThread(chat.id, post);
  if (!t || !tg.getChat(t.chatId)) {
    return send(res, messagePage(res.locals.platform, 'No comments', 'Comments aren\'t available for this post.', '/chat/' + chat.id + '?at=' + post, 'Back'), 404);
  }
  // Comments open at the top: the post, then the first comment (app.js).
  res.redirect(303, '/chat/' + t.chatId + '?thread=' + t.root + '&from=' + chat.id + '&post=' + post);
});

function isXhr(req) {
  return req.get('x-requested-with') === 'XMLHttpRequest';
}

// Sends the live message list: every message from `since` (the oldest one
// the page has loaded) to the newest, or the newest page if `since` is null.
// Marks the newest ones as read.
// unreadAfter: where the page shows its "Unread messages" line (it stays
// put while the page is open). Also sends the header's second line
// (X-Chat-Status, URL-encoded: names aren't ASCII) and the number of unread
// mentions (X-Mentions).
async function sendLiveList(res, tg, chat, since, unreadAfter, thread) {
  // Version first, so changes made while fetching trigger another refresh.
  const version = tg.getMessagesVersion(chat.id, thread);
  const messages = since
    ? await tg.getHistorySince(chat.id, since, LIVE_MAX, thread)
    : await tg.getHistory(chat.id, 0, CHAT_PAGE, thread);
  await tg.viewChat(chat.id);
  tg.markRead(chat.id, readableIds(messages.slice(-CHAT_PAGE)), thread);
  const replies = await tg.replyTargets(chat.id, messages);
  res.set('X-List-Version', String(version));
  res.set('X-Chat-Status', encodeURIComponent(tg.chatSubtitle(chat)));
  const counts = unreadCounts(chat, thread);
  res.set('X-Mentions', String(counts.mentions));
  res.set('X-Reactions', String(counts.reactions));
  // How many messages are scheduled here (0.9.5: the "N scheduled" link).
  res.set('X-Scheduled', String(thread ? 0 : (await tg.scheduledMessages(chat.id)).length));
  send(res, messageItems(chat, messages, tg, {
    back: chatHref(chat, thread),
    replies: replies, unreadAfter: unreadAfter, empty: thread && thread.root ? tr('No comments yet.') : '',
    hideReplyTo: thread && thread.root
  }).__raw);
}

// Chat XHR endpoint:
//   ?before=<id>          the OLDER_BATCH messages older than <id>, to prepend
//                         (X-Oldest, X-Has-More, X-Last-Day headers)
//   ?v=<version>&since=<id>  204 if nothing changed, else the live list
app.get('/chat/:id/messages', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const thread = await threadOf(req.query, tg, chat);

  if (req.query.after !== undefined) {
    // Newer messages after <id> (a page opened at an older message, or
    // comments from the first): X-Newest, X-Has-Newer, X-Attach (the first
    // continues the page's last group: it loses its tail). At the end,
    // X-List-Version: the page goes live.
    const after = parseId(String(req.query.after));
    if (!after) return res.status(400).end();
    const version = tg.getMessagesVersion(chat.id, thread);
    const got = await tg.getHistoryAfter(chat.id, after, NEWER_BATCH, thread).catch(function () { return { messages: [], hasMore: false }; });
    const newer = got.messages;
    const prev = newer.length ? await tg.getMessage(chat.id, after) : null;
    res.set('X-Newest', newer.length ? String(newer[newer.length - 1].id) : String(after));
    res.set('X-Has-Newer', got.hasMore ? '1' : '0');
    res.set('X-Attach', newer.length && prev && attached(prev, newer[0]) ? '1' : '0');
    if (!got.hasMore) res.set('X-List-Version', String(version));
    tg.markRead(chat.id, readableIds(newer), thread);
    const replies = await tg.replyTargets(chat.id, newer);
    return send(res, newer.length ? messageItems(chat, newer, tg, {
      prev: prev, replies: replies, hideReplyTo: thread && thread.root, back: chatHref(chat, thread)
    }).__raw : '');
  }

  if (req.query.before !== undefined) {
    const before = parseId(String(req.query.before));
    if (!before) return res.status(400).end();
    const older = await tg.getHistory(chat.id, before, OLDER_BATCH, thread);
    // The message currently at the top of the page, so grouping across the
    // join is right: X-Attach tells the page to merge it into the new group.
    const next = older.length ? await tg.getMessage(chat.id, before) : null;
    res.set('X-Oldest', older.length ? String(older[0].id) : '');
    res.set('X-Has-More', older.length >= OLDER_BATCH ? '1' : '0');
    res.set('X-Last-Day', older.length ? dayKey(older[older.length - 1].date) : '');
    res.set('X-Attach', older.length && attached(older[older.length - 1], next) ? '1' : '0');
    const replies = await tg.replyTargets(chat.id, older);
    return send(res, older.length ? messageItems(chat, older, tg, { next: next, replies: replies, hideReplyTo: thread && thread.root, back: chatHref(chat, thread) }).__raw : '');
  }

  if (String(req.query.v) === String(tg.getMessagesVersion(chat.id, thread))) return res.status(204).end();
  const since = req.query.since !== undefined ? parseId(String(req.query.since)) : null;
  await sendLiveList(res, tg, chat, since, parseId(String(req.query.unread || '')) || 0, thread);
});

// The chat's photos around one, for swiping in the viewer (JSON):
//   { total, items: [{ id, full, pos }] }, oldest first, up to MEDIA_AROUND
// on each side. pos is "N" of "N of total", counted from the oldest, or null
// if Telegram doesn't know the position.
const MEDIA_AROUND = 10;

// Also /api/v1/chat/:id/media for the app's viewer (0.3.3): the same JSON.
app.get(['/chat/:id/media', '/api/v1/chat/:id/media'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  const at = parseId(String(req.query.at || ''));
  if (!chat || !at) return res.status(404).end();
  let found;
  try {
    const dir = req.query.dir === 'older' || req.query.dir === 'newer' ? req.query.dir : '';
    found = await tg.searchChatPhotos(chat.id, at, MEDIA_AROUND, dir);
  } catch (err) {
    return res.status(502).end();
  }
  const fromNewest = await tg.photoPosition(chat.id, at);
  // info (0.9.4): who sent it and when, under "N of total" in the viewer.
  const items = found.messages.slice().reverse().map(function (m) {
    const info = mediaInfo(m.content);
    // mini / src (app 0.5.6): a blurry preview, then the chat's size, while
    // the full picture loads.
    return info && !info.video ? { id: m.id, full: info.full, src: info.src,
      mini: info.mini && info.mini.data ? info.mini.data : '',
      info: tg.senderName(m) + ' · ' + dayLabel(m.date) + ', ' + timeOfDay(m.date) } : null;
  }).filter(Boolean);
  const atIndex = items.findIndex(function (i) { return i.id === at; });
  const atPos = fromNewest && atIndex >= 0 ? found.total - fromNewest + 1 : null;
  items.forEach(function (item, i) {
    item.pos = atPos ? atPos + (i - atIndex) : null;
  });
  res.json({ total: found.total, items: items });
});

// Sending. From the page script (XHR): 200 with the updated live list, or
// 400 with a plain-text error. Without JavaScript: a normal form post.
app.post('/chat/:id/send', async function (req, res) {
  const xhr = isXhr(req);
  const tg = await readyClient(req);
  if (!tg) return xhr ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return xhr ? res.status(404).end() : chatNotFound(res);
  const text = String(req.body.text || '').replace(/^\s+|\s+$/g, '');
  const replyTo = parseId(String(req.body.reply_to || '')) || 0;
  const editId = parseId(String(req.body.edit || '')) || 0;
  const fwdFrom = parseId(String(req.body.fwd_from || '')) || 0;
  const fwdIds = fwdFrom ? idList(req.body.fwd_ids) : [];
  // Attached photos/videos (tokens from /upload); the text is their caption.
  const tokens = String(req.body.media || '').split(',').filter(Boolean).slice(0, 10);
  // Scheduled for later (0.9.5): a unix time, at least a minute ahead and
  // at most a year (Telegram's limit is 365 days).
  const sendAt = parseInt(req.body.schedule, 10) || 0;
  // A topic or comments: from the form's action URL (?topic= / ?thread=).
  const thread = await threadOf(req.query, tg, chat);
  if (sendAt && (sendAt < Date.now() / 1000 + 50 || sendAt > Date.now() / 1000 + 365 * 86400)) {
    const msg = tr('Choose a time at least a minute from now (and within a year).');
    return xhr ? res.status(400).type('text/plain').send(msg) : renderChat(req, res, tg, chat, { error: msg, draft: text, thread: thread }, 400);
  }
  const block = postBlockIn(tg, chat, thread);
  if ((text || fwdIds.length || tokens.length) && block) {
    return xhr ? res.status(400).type('text/plain').send(block.text) : renderChat(req, res, tg, chat, { error: block.text, thread: thread }, 400);
  }
  if (text || fwdIds.length || tokens.length) {
    try {
      if (tokens.length && !editId) {
        const items = readyUploads(tokens.map(function (t) { return media.upload(req.rgSession.dir, t); }));
        await tg.sendMedia(chat.id, items, text, replyTo, thread, sendAt, idList(req.body.mentions));
      } else if (editId) {
        await tg.editText(chat.id, editId, text);
      } else {
        // The comment goes first, then the forwarded messages (like Telegram).
        if (sendAt && fwdIds.length) throw new UserError(tr('Forwarded messages can\'t be scheduled.'));
        if (text && !tokens.length) await tg.sendText(chat.id, text, replyTo, thread, sendAt, idList(req.body.mentions));
        if (fwdIds.length) {
          if (!tg.getChat(fwdFrom) || !tg.canPostTo(chat)) throw new UserError(tr('These messages can\'t be forwarded here.'));
          await tg.forwardMessages(chat.id, fwdFrom, fwdIds);
        }
      }
    } catch (err) {
      const msg = err instanceof UserError ? err.message : describeError(err);
      if (xhr) return res.status(400).type('text/plain').send(msg);
      return renderChat(req, res, tg, chat, { error: msg, draft: text, thread: thread }, 400);
    }
  }
  if (!xhr) return res.redirect(303, chatHref(chat, thread) + '#bottom');
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await sendLiveList(res, tg, chat, since, parseId(String(req.body.unread || '')) || 0, thread);
});

// ---- Stickers and GIFs (1.1.0) ---------------------------------------------
// The picker: /stickers/tabs (the tab bar: Recent, GIFs, the installed
// sets) and /stickers/list?tab=recent|gifs|<set id>[&q=<search>][&offset=]
// (the grid of a tab: HTML fragments, X-Next = the offset of more GIF
// search results). Sending: POST /chat/:id/sticker (sticker=<file id> |
// gif=<file id> | inline=<query id>:<result id>), answered like /send.
// Without JavaScript: the /chat/:id/stickers page.

// A tab's grid: { markup, next }.
async function stickerTab(tg, tab, search, offset, chatId) {
  if (tab === 'gifs') {
    if (search) {
      const r = await tg.searchGifs(search, offset, chatId);
      const items = r.items.map(function (it) { return { resultId: it.resultId, queryId: r.queryId, animation: it.animation }; });
      return { markup: gifGrid(items, offset ? '' : 'No GIFs found.'), next: r.next };
    }
    const saved = await tg.savedGifs();
    return { markup: gifGrid(saved.map(function (a) { return { animation: a }; }), 'No saved GIFs yet. Search for one above.'), next: '' };
  }
  if (tab === 'search') {
    return { markup: stickerGrid(await tg.searchStickers(search), 'No stickers found.', await tg.favoriteStickerIds()), next: '' };
  }
  if (tab === 'recent') return { markup: recentGrid(await tg.recentStickers()), next: '' };
  const list = await tg.stickers(tab);
  return { markup: stickerGrid(list, 'This set is empty.', await tg.favoriteStickerIds()), next: '' };
}

function stickerTabOf(value) {
  const tab = String(value || 'recent');
  return tab === 'recent' || tab === 'gifs' || tab === 'search' || /^\d{1,20}$/.test(tab) ? tab : 'recent';
}

app.get('/stickers/tabs', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const sets = await tg.stickerSets().catch(function () { return []; });
  res.set('Cache-Control', 'no-store');
  send(res, pickerTabs(sets, '', function () { return '#'; }).__raw);
});

app.get('/stickers/list', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const chatId = parseId(String(req.query.chat || '')) || 0;
  try {
    const r = await stickerTab(tg, stickerTabOf(req.query.tab), String(req.query.q || '').trim().slice(0, 64),
      String(req.query.offset || '').slice(0, 64), chatId && tg.getChat(chatId) ? chatId : 0);
    res.set('Cache-Control', 'no-store');
    res.set('X-Next', encodeURIComponent(r.next));
    send(res, r.markup.__raw);
  } catch (err) {
    res.status(400).type('text/plain').send(err instanceof UserError ? err.message : describeError(err));
  }
});

// A sticker pack (1.1.1): the fragment for app.js's pack view.
app.get('/stickers/pack', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const pack = await tg.stickerPack(String(req.query.set || ''));
  if (!pack) return res.status(404).end();
  res.set('Cache-Control', 'no-store');
  send(res, packView(pack, await tg.favoriteStickerIds()).__raw);
});

// Add / remove a pack, a favorite, a saved GIF (1.1.1; XHR, 204).
//   /stickers/pack     set=<id>, on=1|0
//   /stickers/favorite file=<file id> (or chat=&msg= for a sticker in a
//                      chat), on=1|0
//   /stickers/gif      file=<file id> (or chat=&msg=), on=1|0
app.post(['/stickers/pack', '/stickers/favorite', '/stickers/gif'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const on = req.body.on === '1';
  try {
    if (/pack$/.test(req.path)) {
      await tg.setPackInstalled(String(req.body.set || ''), on);
    } else if (/favorite$/.test(req.path)) {
      let file = parseId(String(req.body.file || '')) || 0;
      const chatId = parseId(String(req.body.chat || ''));
      const msgId = parseId(String(req.body.msg || ''));
      if (!file && chatId !== null && msgId && tg.getChat(chatId)) {
        const st = await tg.messageSticker(chatId, msgId);
        file = st ? st.sticker.id : 0;
      }
      await tg.setFavorite(file, on);
    } else {
      let file = parseId(String(req.body.file || '')) || 0;
      const chatId = parseId(String(req.body.chat || ''));
      const msgId = parseId(String(req.body.msg || ''));
      if (!file && chatId !== null && msgId && tg.getChat(chatId)) {
        const a = await tg.messageAnimation(chatId, msgId);
        file = a ? a.animation.id : 0;
      }
      await tg.setGifSaved(file, on);
    }
  } catch (err) {
    return res.status(400).type('text/plain').send(err instanceof UserError ? err.message : describeError(err));
  }
  res.status(204).end();
});

// A sticker's picture, converted for Safari 6 (media.stickerImage):
// ?m=still|anim, ?s=128|300 (px). Like /file: only this session's files.
app.get('/sticker/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  if (!id || id <= 0) return res.status(404).end();
  const file = await tg.downloadFile(id);
  if (!file) return res.status(404).end();
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const side = req.query.s === '128' ? 128 : 300;
  const mode = req.query.m === 'anim' || req.query.m === 'once' ? req.query.m : 'still';
  const img = await media.stickerImage(req.rgSession.dir, file.remote.unique_id, input, mode, side);
  if (!img) return res.status(415).end();
  const stable = typeof req.query.u === 'string' && req.query.u === file.remote.unique_id;
  res.set('Cache-Control', stable ? 'private, max-age=31536000' : 'no-store');
  res.type(img.type).sendFile(img.path);
});

// Without JavaScript: the picker as a page.
app.get('/chat/:id/stickers', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const tab = stickerTabOf(req.query.tab);
  const search = String(req.query.q || '').trim().slice(0, 64);
  const sets = await tg.stickerSets().catch(function () { return []; });
  let items = [];
  let error = '';
  try {
    if (tab === 'gifs') {
      if (search) {
        const r = await tg.searchGifs(search, '', chat.id);
        items = r.items.map(function (it) { return { resultId: it.resultId, queryId: r.queryId, animation: it.animation }; });
      } else {
        items = (await tg.savedGifs()).map(function (a) { return { animation: a }; });
      }
    } else {
      items = await tg.stickers(tab);
    }
  } catch (err) {
    error = err instanceof UserError ? err.message : describeError(err);
  }
  send(res, stickersPage({
    platform: res.locals.platform, csrf: req.rgSession.csrf, chat: chat, sets: sets, tab: tab, items: items,
    search: search, error: error, query: thread ? thread.query : '', replyTo: parseId(String(req.query.reply_to || '')) || 0
  }));
});

app.post('/chat/:id/sticker', async function (req, res) {
  const xhr = isXhr(req);
  const tg = await readyClient(req);
  if (!tg) return xhr ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return xhr ? res.status(404).end() : chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const replyTo = parseId(String(req.body.reply_to || '')) || 0;
  const pick = {
    file: parseId(String(req.body.sticker || req.body.gif || '')) || 0,
    gif: !!req.body.gif,
    inline: req.body.inline ? String(req.body.inline) : ''
  };
  try {
    const block = postBlockIn(tg, chat, thread);
    if (block) throw new UserError(block.text);
    if (!pick.file && !pick.inline) throw new UserError(tr('Pick a sticker or GIF.'));
    await tg.sendPicked(chat.id, pick, replyTo, thread);
  } catch (err) {
    const msg = err instanceof UserError ? err.message : describeError(err);
    if (xhr) return res.status(400).type('text/plain').send(msg);
    return send(res, messagePage(res.locals.platform, 'Not sent', msg, '/chat/' + chat.id + '/stickers' + (thread ? '?' + thread.query : ''), 'Back'), 400);
  }
  if (!xhr) return res.redirect(303, chatHref(chat, thread) + '#bottom');
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await sendLiveList(res, tg, chat, since, parseId(String(req.body.unread || '')) || 0, thread);
});

// ---- Pinned messages (1.2.0) ----------------------------------------------
// The pin icon on the pinned bar: all of a chat's pinned messages as
// bubbles (oldest first). /api/v1/...: { messages } for the app.
app.get(['/chat/:id/pinned', '/api/v1/chat/:id/pinned'], async function (req, res) {
  const api = req.path.indexOf('/api/') === 0;
  const tg = await readyClient(req);
  if (!tg) return api ? res.status(401).json({ error: 'login', message: tr('Log in first.') }) : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return api ? res.status(404).json({ error: 'not_found', message: tr('Chat not found.') }) : chatNotFound(res);
  let list;
  try {
    // (1.9.1: ?topic= a topic's own)
    list = await tg.pinnedMessages(chat.id, /^\d{1,12}$/.test(String(req.query.topic || '')) ? Number(req.query.topic) : 0);
  } catch (err) {
    return api ? res.status(502).json({ error: 'telegram', message: describeError(err) }) : chatNotFound(res);
  }
  const replies = await tg.replyTargets(chat.id, list);
  if (api) {
    return res.json({ messages: list.slice().reverse().map(function (m) { return apiMessage(tg, chat, m, replies); }) });
  }
  send(res, pinnedPage(res.locals.platform, chat, list, tg, replies));
});

// ---- Search in a chat (1.4.0) ----------------------------------------------
// /chat/:id/search?q=&after=<id> (and ?topic= / ?thread=&from=&post= as
// for the chat: `from` is the comments' channel there, so the next batch
// starts `after`): the page; with XHR just the rows (X-Total); ?json=1 the ids
// for stepping in the chat ({ ids, total, next }). /api/v1/...: { results:
// [{ id, date, who, text, out }], total, next } for the app.
app.get(['/chat/:id/search', '/api/v1/chat/:id/search'], async function (req, res) {
  const api = req.path.indexOf('/api/') === 0;
  const tg = await readyClient(req);
  if (!tg) return api || isXhr(req) ? res.status(401).json({ error: 'login', message: tr('Log in first.') }) : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return api || isXhr(req) ? res.status(404).json({ error: 'not_found', message: tr('Chat not found.') }) : chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const query = String(req.query.q || '').replace(/\s+/g, ' ').trim().slice(0, 64);
  const after = parseId(String(req.query.after || '')) || 0;
  let found = { messages: [], total: 0, next: 0 };
  if (query) {
    try {
      found = await tg.searchChat(chat.id, query, after, thread);
    } catch (err) {
      if (api || isXhr(req)) return res.status(502).json({ error: 'telegram', message: describeError(err) });
    }
  }
  res.set('Cache-Control', 'no-store');
  if (api) {
    return res.json({
      results: found.messages.map(function (m) {
        return { id: m.id, date: m.date, out: !!m.is_outgoing, who: m.is_outgoing ? tr('You') : tg.senderName(m), text: messageLine(m) };
      }),
      total: found.total, next: found.next
    });
  }
  if (req.query.json) return res.json({ ids: found.messages.map(function (m) { return m.id; }), total: found.total, next: found.next });
  const base = chatHref(chat, thread);
  const searchBase = '/chat/' + chat.id + '/search?q=' + encodeURIComponent(query) + (thread ? '&' + thread.query : '');
  const rows = chatResultRows(chat, found, query, tg, base, searchBase);
  if (isXhr(req)) {
    res.set('X-Total', String(found.total));
    return send(res, rows.__raw);
  }
  const fields = {};
  if (thread) thread.query.split('&').forEach(function (pair) {
    const kv = pair.split('=');
    if (kv[0]) fields[decodeURIComponent(kv[0])] = decodeURIComponent(kv[1] || '');
  });
  const title = tg.isSavedMessages(chat) ? tr('Saved Messages') : (chat.title || tr('Deleted account'));
  send(res, chatSearchPage(res.locals.platform, chat, title, query, found.total, rows, base, fields));
});

// ---- Scheduled messages (0.9.5) --------------------------------------------
// The list of a chat's scheduled messages (from the "N scheduled" link),
// each with Send now and Delete. Plain forms.
app.get('/chat/:id/scheduled', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const list = await tg.scheduledMessages(chat.id);
  const notes = { sent: 'Sent.', deleted: 'Deleted.' };
  send(res, scheduledPage(res.locals.platform, req.rgSession.csrf, chat, list, tg, notes[req.query.done] || ''));
});

app.post('/chat/:id/scheduled/:mid/:action', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const mid = parseId(req.params.mid);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat || !mid || (req.params.action !== 'send' && req.params.action !== 'delete')) return chatNotFound(res);
  // An album: all its messages (ids), else the one.
  const ids = idList(req.body.ids).filter(function (x) { return x; });
  if (!ids.length) ids.push(mid);
  try {
    if (req.params.action === 'send') {
      for (const one of ids) await tg.sendScheduledNow(chat.id, one);
    } else {
      await tg.deleteMessages(chat.id, ids, true);
    }
  } catch (err) {
    const list = await tg.scheduledMessages(chat.id);
    return send(res, scheduledPage(res.locals.platform, req.rgSession.csrf, chat, list, tg, '', describeError(err)), 400);
  }
  const left = await tg.scheduledMessages(chat.id);
  if (!left.length) return res.redirect(303, '/chat/' + chat.id + '#bottom');
  res.redirect(303, '/chat/' + chat.id + '/scheduled?done=' + (req.params.action === 'send' ? 'sent' : 'deleted'));
});

// ---- Sending photos and videos (0.9.0) ------------------------------------
// The page uploads each picked file on its own (POST /chat/:id/upload, XHR,
// with progress); the server turns it into what Telegram gets (media.js:
// an upright JPEG, or an MP4 with a thumbnail) and answers a token and a
// preview. Sending the message then names the tokens (field `media`), and
// the typed text becomes the caption. Without JavaScript, /chat/:id/attach
// is a plain form doing both at once.
const SEND_PHOTO_MAX = 10 * 1024 * 1024;

// Reads a multipart form: the CSRF token must come first; files are saved
// into the session's outbox as they arrive. Resolves { csrfOk, fields,
// files: [{ path, kind, tooBig }] }.
// One session's waiting uploads may take at most this much disk (1.0.0
// security review: 2 GB videos, ten a form, would otherwise fill it).
const OUTBOX_MAX_BYTES = 4 * 1024 * 1024 * 1024;

function outboxBytes(dir) {
  let total = 0;
  try {
    fs.readdirSync(dir).forEach(function (f) {
      try {
        const p = path.join(dir, f);
        const st = fs.statSync(p);
        // (1.11.0: a file sent as it is lives in a folder of its own.)
        if (st.isDirectory()) fs.readdirSync(p).forEach(function (g) { total += fs.statSync(path.join(p, g)).size; });
        else total += st.size;
      } catch (e) { /* gone */ }
    });
  } catch (e) { /* none yet */ }
  return total;
}

function receiveUploads(req, maxFiles) {
  const dir = path.join(req.rgSession.dir, 'outbox');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  media.cleanOutbox(req.rgSession.dir);
  if (outboxBytes(dir) > OUTBOX_MAX_BYTES) {
    req.resume();
    return Promise.resolve({ csrfOk: true, fields: {}, files: [{ problem: tr('Too many uploads are waiting to be sent. Send or remove some, or try again tomorrow.') }] });
  }
  return new Promise(function (resolve) {
    let csrfOk = false;
    const fields = {};
    const files = [];
    const saving = [];
    const bb = Busboy({ headers: req.headers, defParamCharset: 'utf8', limits: { files: maxFiles, fields: 10, fieldSize: 8192, fileSize: cfg.sendVideoMaxMb * 1024 * 1024 } });
    bb.on('field', function (name, value) {
      if (name === '_csrf' && value === req.rgSession.csrf) csrfOk = true;
      else fields[name] = value;
    });
    bb.on('file', function (name, file, info) {
      const type = String(info.mimeType || '').toLowerCase();
      // 1.11.0: as_file=1 (a field before the file): kept as it is, sent
      // as a document (uncompressed), under its own name.
      const asFile = fields.as_file === '1';
      // 1.12.0: record=voice|note (a field before the file): recorded in
      // the app, made a voice message (Ogg Opus) or a video message.
      const recorded = fields.record === 'voice' || fields.record === 'note' ? fields.record : '';
      const kind = recorded || (asFile ? 'file' : /^image\/(jpeg|png|gif)$/.test(type) ? 'photo' : /^video\//.test(type) ? 'video' : '');
      if (!csrfOk || !kind) {
        if (csrfOk && info.filename) files.push({ problem: tr('Only photos and videos can be sent.') });
        file.resume();
        return;
      }
      const item = { path: path.join(dir, 'in-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8)), kind: kind, name: info.filename || '' };
      // 1.12.1: a video message's zoom steps (the app's pinch; checked in media.js).
      if (recorded === 'note' && typeof fields.zoom === 'string') item.zoom = fields.zoom;
      files.push(item);
      const out = fs.createWriteStream(item.path, { mode: 0o600 });
      let size = 0;
      file.on('data', function (d) {
        size += d.length;
        if (kind === 'photo' && size > SEND_PHOTO_MAX) item.problem = tr('That photo is too big (at most 10 MB).');
      });
      file.on('limit', function () { item.problem = kind === 'file' ? tr('That file is too big (at most %ld MB).', cfg.sendVideoMaxMb) : tr('That video is too big (at most %ld MB).', cfg.sendVideoMaxMb); });
      saving.push(new Promise(function (done) {
        out.on('finish', done);
        out.on('error', function () { item.problem = tr('The upload failed. Try again.'); done(); });
      }));
      file.pipe(out);
    });
    bb.on('close', async function () {
      await Promise.all(saving);
      resolve({ csrfOk: csrfOk, fields: fields, files: files });
    });
    bb.on('error', function () {
      resolve({ csrfOk: csrfOk, fields: fields, files: [{ problem: tr('The upload failed. Try again.') }] });
    });
    req.pipe(bb);
  });
}

// Prepares received files for Telegram (media.processUpload). Photos are
// ready at once; videos are prepared in the background (status
// 'processing'), and that job deletes its raw file; the other raw files are
// deleted here. Resolves the tokens' metadata, or throws a UserError.
async function processUploads(req, files) {
  const done = [];
  try {
    for (const f of files) {
      if (f.problem) throw new UserError(f.problem);
      try {
        const meta = await media.processUpload(req.rgSession.dir, f.kind, f.path, f.name, { zoom: f.zoom });
        if (f.kind === 'file') f.handedOver = true;   // (moved, not copied)
        if (meta.status === 'processing') f.handedOver = true;
        done.push(meta);
      } catch (err) {
        throw new UserError(err.message);
      }
    }
  } finally {
    files.forEach(function (f) { if (f.path && !f.handedOver) fs.rm(f.path, { force: true }, function () {}); });
  }
  return done;
}

// Waits for background-prepared videos (the no-JS attach form), up to ms.
async function waitForUploads(req, metas, ms) {
  const until = Date.now() + ms;
  let items = metas.map(function (m) { return media.upload(req.rgSession.dir, m.token); });
  while (items.some(function (u) { return u && u.status === 'processing'; }) && Date.now() < until) {
    await new Promise(function (r) { setTimeout(r, 1000); });
    items = metas.map(function (m) { return media.upload(req.rgSession.dir, m.token); });
  }
  return items;
}

// Checks uploads before sending: all there and ready (else a UserError).
function readyUploads(items) {
  items.forEach(function (u) {
    if (!u) throw new UserError(tr('An attached photo or video has expired. Attach it again.'));
    if (u.status === 'processing') throw new UserError(tr('A video is still being prepared. Wait until it\'s ready.'));
    if (u.status === 'error') throw new UserError(u.error || 'A video couldn\'t be prepared for sending.');
  });
  return items;
}

// One photo or video from the page (XHR): JSON { token, kind, duration,
// preview }, or 400 with a plain-text reason.
app.post('/chat/:id/upload', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const got = await receiveUploads(req, 1);
  if (!got.csrfOk) return res.status(403).type('text/plain').send('This page has expired. Reload it and try again.');
  if (!got.files.length) return res.status(400).type('text/plain').send('Choose a photo or video.');
  try {
    const meta = (await processUploads(req, got.files))[0];
    res.json({ token: meta.token, kind: meta.kind, status: meta.status || 'ready', duration: meta.duration || 0, preview: '/chat/' + chat.id + '/upload/' + meta.token });
  } catch (err) {
    res.status(400).type('text/plain').send(err instanceof UserError ? err.message : tr('The upload failed. Try again.'));
  }
});

// How a video being prepared is doing: JSON { status: processing (progress
// 0..1) | ready (duration) | error (error) }.
app.get(['/chat/:id/upload/:token/state', '/api/v1/chat/:id/upload/:token/state'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const u = media.upload(req.rgSession.dir, req.params.token);
  if (!u) return res.status(404).end();
  res.set('Cache-Control', 'no-store');
  res.json({ status: u.status, progress: u.progress || 0, duration: u.duration || 0, error: u.error || '' });
});

// The send bar's preview of an upload.
app.get('/chat/:id/upload/:token', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const u = media.upload(req.rgSession.dir, req.params.token);
  if (!u || !fs.existsSync(u.preview)) return res.status(404).end();
  res.set('Cache-Control', 'private, max-age=86400');
  res.type('image/jpeg').sendFile(u.preview);
});

// Without JavaScript: a page with a file field and a caption.
app.get('/chat/:id/attach', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  send(res, attachPage(res.locals.platform, req.rgSession.csrf, chat, thread ? thread.query : '', ''));
});

app.post('/chat/:id/attach', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const thread = await threadOf(req.query, tg, chat);
  const query = thread ? thread.query : '';
  const got = await receiveUploads(req, 10);
  if (!got.csrfOk) {
    got.files.forEach(function (f) { if (f.path) fs.rm(f.path, { force: true }, function () {}); });
    return send(res, messagePage(res.locals.platform, 'Expired form', 'This form has expired. Go back, reload the page and try again.'), 403);
  }
  const block = postBlockIn(tg, chat, thread);
  try {
    if (block) throw new UserError(block.text);
    if (!got.files.length) throw new UserError(tr('Choose a photo or video.'));
    // Without JavaScript the page waits for compressing (a long video may
    // take longer than this: then it says so).
    const items = readyUploads(await waitForUploads(req, await processUploads(req, got.files), 5 * 60 * 1000));
    await tg.sendMedia(chat.id, items, String(got.fields.caption || '').trim(), 0, thread);
  } catch (err) {
    got.files.forEach(function (f) { if (f.path) fs.rm(f.path, { force: true }, function () {}); });
    const msg = err instanceof UserError ? err.message : describeError(err);
    return send(res, attachPage(res.locals.platform, req.rgSession.csrf, chat, query, msg), 400);
  }
  res.redirect(303, '/chat/' + chat.id + (query ? '?' + query : '') + '#bottom');
});

// The message box's draft (0.9.7): saved by the page a moment after typing
// and when leaving the chat (XHR, 204). Empty text clears it.
app.post(['/chat/:id/draft', '/api/v1/chat/:id/draft'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const text = String(req.body.text || '').slice(0, 4096);
  const replyTo = parseId(String(req.body.reply_to || '')) || 0;
  try {
    await c.tg.setDraft(c.chat.id, /\S/.test(text) ? text : '', replyTo);
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Joins a group or channel (the Join button of a read-only chat).
app.post('/chat/:id/join', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  try {
    await tg.joinChat(chat.id);
  } catch (err) {
    return send(res, messagePage(res.locals.platform, 'Couldn\'t join', describeError(err), '/chat/' + chat.id + '#bottom', 'Back'), 400);
  }
  // Joined from a topic or comments: back there.
  const thread = await threadOf(req.query, tg, chat);
  res.redirect(303, chatHref(chat, thread) + '#bottom');
});

// Mutes (mute=1) or unmutes (mute=0) a chat: the Mute button of a channel
// you only read. XHR: 204; without JavaScript: back to the chat.
app.post(['/chat/:id/mute', '/api/v1/chat/:id/mute'], async function (req, res) {
  const xhr = isXhr(req);
  const tg = await readyClient(req);
  if (!tg) return xhr ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return xhr ? res.status(404).end() : chatNotFound(res);
  try {
    await tg.setMuted(chat.id, req.body.mute === '1');
  } catch (err) {
    return xhr ? res.status(400).type('text/plain').send(describeError(err)) : res.redirect(303, '/chat/' + chat.id + '#bottom');
  }
  if (xhr) return res.status(204).end();
  res.redirect(303, '/chat/' + chat.id + '#bottom');
});

// Mentions and t.me links: /resolve/<username> opens that user, group or
// channel (?post=<n> opens it at that post); /user/<id> opens the chat with
// a user mentioned by id.
app.get('/resolve/:username', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const username = String(req.params.username || '');
  if (!/^[A-Za-z0-9_]{3,32}$/.test(username)) return chatNotFound(res);
  const chat = await tg.resolveUsername(username);
  if (!chat) {
    return send(res, messagePage(res.locals.platform, 'Not found', '@' + username + ' doesn\'t exist.', '/chats', 'Chats'), 404);
  }
  const post = parseInt(req.query.post, 10);
  // Telegram's post numbers are server ids; TDLib's message ids are those x 2^20.
  res.redirect(303, '/chat/' + chat.id + (post > 0 ? '?at=' + post * 1048576 : '#bottom'));
});

// ---- Chat info (profiles, 0.9.1) -------------------------------------------

async function infoChat(req, res) {
  const tg = await readyClient(req);
  if (!tg) {
    res.redirect(303, '/tg');
    return null;
  }
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) {
    chatNotFound(res);
    return null;
  }
  return { tg: tg, chat: chat };
}

// ?back=: where the info page was opened from (a chat or a group's info),
// for its Back button. Only this server's own chat paths.
function infoBack(req) {
  const b = String(req.query.back || '');
  return /^\/chat\/-?\d+(\/info)?(\?[A-Za-z0-9=&_-]{0,80})?$/.test(b) ? b : '';
}

async function renderInfo(req, res, c, notes, status) {
  notes = notes || {};
  const info = await c.tg.profile(c.chat);
  send(res, profileViews.infoPage({
    back: infoBack(req),
    platform: res.locals.platform, csrf: req.rgSession.csrf, chat: c.chat, peers: c.tg, info: info,
    status: c.tg.chatSubtitle(c.chat), muted: c.tg.isMuted(c.chat), saved: c.tg.isSavedMessages(c.chat),
    polls: c.tg.canSendPoll(c.chat),
    message: notes.message, error: notes.error
  }), status);
}

app.get('/chat/:id/info', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const notes = { saved: 'Saved.', blocked: 'Blocked.', unblocked: 'Unblocked.', deleted: 'Contact deleted.', shared: 'Shared.' };
  await renderInfo(req, res, c, { message: notes[req.query.done] || '' });
});

// Shared photos, voice messages, files or links (?from= for more).
// 1.9.2: Chats in common (a person's info).
app.get('/chat/:id/info/common', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const t = c.chat.type || {};
  let found = { chats: [], next: 0 };
  if (t._ === 'chatTypePrivate') {
    found = await c.tg.commonChats(t.user_id, parseId(String(req.query.from || '')) || 0).catch(function () { return found; });
  }
  send(res, profileViews.commonChatsPage({
    back: infoBack(req), platform: res.locals.platform, peers: c.tg,
    chat: c.chat, chats: found.chats, next: found.next
  }));
});

app.get('/chat/:id/info/:type', async function (req, res, next) {
  // (contact and share have their own routes below; Express 5 has no
  // patterns in route paths.)
  if (!profileViews.TYPES[req.params.type]) return next();
  const c = await infoChat(req, res);
  if (!c) return;
  const from = parseId(String(req.query.from || '')) || 0;
  const found = await c.tg.sharedMedia(c.chat.id, req.params.type, from);
  if (isXhr(req)) {
    // The next batch for the page (info.js): just the items; X-Next is
    // where the one after starts ('' at the end).
    res.set('X-Next', String(found.next || ''));
    return send(res, profileViews.mediaItems(c.chat, req.params.type, found.messages, c.tg).__raw);
  }
  send(res, profileViews.mediaListPage({
    back: infoBack(req),
    platform: res.locals.platform, csrf: req.rgSession.csrf, peers: c.tg,
    chat: c.chat, type: req.params.type, messages: found.messages, next: found.next
  }));
});

app.post('/chat/:id/info/mute', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  try {
    await c.tg.setMuted(c.chat.id, req.body.mute === '1');
  } catch (err) {
    return renderInfo(req, res, c, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info');
});

// The user of a private chat's info page, or null (after answering).
function infoUser(c, res) {
  const t = c.chat.type || {};
  if (t._ !== 'chatTypePrivate') {
    res.redirect(303, '/chat/' + c.chat.id + '/info');
    return null;
  }
  return t.user_id;
}

app.get('/chat/:id/info/contact', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c || !infoUser(c, res)) return;
  send(res, profileViews.contactPage(res.locals.platform, req.rgSession.csrf, c.chat, await c.tg.profile(c.chat), '', infoBack(req)));
});

app.post('/chat/:id/info/contact', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const userId = infoUser(c, res);
  if (!userId) return;
  const first = String(req.body.first || '').trim().slice(0, 64);
  const last = String(req.body.last || '').trim().slice(0, 64);
  const info = await c.tg.profile(c.chat);
  if (!first) {
    return send(res, profileViews.contactPage(res.locals.platform, req.rgSession.csrf, c.chat,
      Object.assign(info, { first: first, last: last }), 'Enter a first name.'), 400);
  }
  try {
    await c.tg.saveContact(userId, first, last);
  } catch (err) {
    return send(res, profileViews.contactPage(res.locals.platform, req.rgSession.csrf, c.chat,
      Object.assign(info, { first: first, last: last }), describeError(err)), 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info?done=saved');
});

app.post('/chat/:id/info/contact/delete', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const userId = infoUser(c, res);
  if (!userId) return;
  try {
    await c.tg.deleteContact(userId);
  } catch (err) {
    return renderInfo(req, res, c, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info?done=deleted');
});

app.post('/chat/:id/info/block', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const userId = infoUser(c, res);
  if (!userId) return;
  const on = req.body.on === '1';
  try {
    await c.tg.setBlocked(userId, on);
  } catch (err) {
    return renderInfo(req, res, c, { error: describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + c.chat.id + '/info?done=' + (on ? 'blocked' : 'unblocked'));
});

// Share a user's contact card, or a group's / channel's link, with a chat.
app.get('/chat/:id/info/share', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const user = (c.chat.type || {})._ === 'chatTypePrivate';
  const targets = c.tg.getMainChats(CHAT_LIMIT).filter(function (t) { return c.tg.canPostTo(t); });
  send(res, profileViews.sharePage(res.locals.platform, req.rgSession.csrf, c.chat,
    user ? 'Share contact' : 'Share link', targets, c.tg));
});

app.post('/chat/:id/info/share', async function (req, res) {
  const c = await infoChat(req, res);
  if (!c) return;
  const to = parseId(String(req.body.to || ''));
  const target = to === null ? null : c.tg.getChat(to);
  if (!target || !c.tg.canPostTo(target)) return res.redirect(303, '/chat/' + c.chat.id + '/info');
  try {
    if ((c.chat.type || {})._ === 'chatTypePrivate') {
      await c.tg.sendContact(target.id, c.chat.type.user_id);
    } else {
      const info = await c.tg.profile(c.chat);
      const link = info.username ? 'https://t.me/' + info.username : info.inviteLink;
      if (!link) throw new UserError(tr('This chat has no link to share.'));
      await c.tg.sendText(target.id, link, 0);
    }
  } catch (err) {
    return renderInfo(req, res, c, { error: err instanceof UserError ? err.message : describeError(err) }, 400);
  }
  res.redirect(303, '/chat/' + target.id + '#bottom');
});

// A group member's info: their private chat's info page.
app.get('/user/:id/info', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id ? await tg.privateChat(id) : null;
  if (!chat) return chatNotFound(res);
  const back = infoBack(req);
  res.redirect(303, '/chat/' + chat.id + '/info' + (back ? '?back=' + encodeURIComponent(back) : ''));
});

app.get('/user/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id ? await tg.privateChat(id) : null;
  if (!chat) return chatNotFound(res);
  res.redirect(303, '/chat/' + chat.id + '#bottom');
});

// ---- Message actions ---------------------------------------------------------

// The chat of a POST to /chat/:id/..., or null after answering with an error.
// An action's error (400): plain text for the page's scripts, JSON for the
// app's /api/v1 paths (app 0.7.5), so it can say what went wrong.
function failAction(req, res, message) {
  if (req.path.indexOf('/api/v1/') === 0) return res.status(400).json({ error: 'telegram', message: message });
  return res.status(400).type('text/plain').send(message);
}

async function chatForAction(req, res) {
  const tg = await readyClient(req);
  if (!tg) {
    res.status(409).end();
    return null;
  }
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) {
    res.status(404).end();
    return null;
  }
  // (1.18.1) An action on a converted group's old message (shown in the
  // supergroup) goes to the old group, where the message is.
  const body = req.body || {};
  const mid = parseId(String(req.params.mid || body.msg || '')) || idList(body.ids)[0] || idList(req.query.ids)[0];
  if (mid && tg.oldChatOf(chat.id)) {
    const where = await tg.chatOfMessage(chat.id, mid);
    if (where !== chat.id && tg.getChat(where)) return { tg: tg, chat: tg.getChat(where), newChat: chat };
  }
  return { tg: tg, chat: chat };
}

// (1.6.0: up to 100, Telegram's limit for forwarding and deleting: the
// app's selection.)
function idList(value) {
  return String(value || '').split(',').map(function (v) { return parseId(v.trim()); })
    .filter(function (v) { return v; }).slice(0, 100);
}

// What the action sheet may offer for a message (JSON). For edit, the
// current text; for reply, the sender and a line of the message.
app.get(['/chat/:id/msg/:mid', '/api/v1/chat/:id/msg/:mid'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  const m = mid ? await c.tg.getMessage(c.chat.id, mid) : null;
  if (!m) return res.status(404).end();
  const p = await c.tg.messageProperties(c.chat.id, mid) || {};
  // 1.13.1: a media message's caption is edited too (an album's on the
  // photo that has it, else its first), and its photos / videos swapped
  // (`swappable`: the album's items Telegram lets change, in order).
  let editInfo = null;
  const captioned = m.content._ !== 'messageText' && m.content.caption !== undefined;
  if (captioned && (p.can_be_edited || p.can_edit_media)) {
    const album = await c.tg.albumMessages(c.chat.id, mid);
    const items = album.length ? album : [m];
    const holder = items.filter(function (x) { return x.content.caption && x.content.caption.text; })[0] || items[0];
    const swappable = [];
    for (const x of items) {
      if (x.content._ !== 'messagePhoto' && x.content._ !== 'messageVideo') continue;
      const xp = x.id === mid ? p : await c.tg.messageProperties(c.chat.id, x.id) || {};
      if (xp.can_edit_media) swappable.push({ id: x.id, video: x.content._ === 'messageVideo' });
    }
    const hp = holder.id === mid ? p : await c.tg.messageProperties(c.chat.id, holder.id) || {};
    if (hp.can_be_edited || swappable.length) {
      editInfo = { id: holder.id, text: holder.content.caption ? holder.content.caption.text : '',
        entities: holder.content.caption ? formatOf(holder.content.caption) : [], swappable: swappable };
    }
  }
  res.json({
    reply: !!p.can_be_replied || !!(c.newChat && p.can_be_replied_in_another_chat),   // (1.18.1: an old message, answered from the supergroup)
    // 1.13.0: the reply strip's Reply in Another Chat.
    replyElsewhere: !!p.can_be_replied_in_another_chat,
    forward: !!p.can_be_forwarded,
    pin: !!p.can_be_pinned && !m.is_pinned,
    unpin: !!p.can_be_pinned && !!m.is_pinned,
    edit: !!p.can_be_edited && m.content._ === 'messageText',
    editMedia: editInfo,   // (the app's; the website edits text only)
    deleteForMe: !!p.can_be_deleted_only_for_self,
    deleteForAll: !!p.can_be_deleted_for_all_users,
    // 1.10.7: who read it (our recent messages in small groups).
    viewers: !!p.can_get_viewers,
    // 1.11.0: who reacted (Telegram tells it in groups).
    reactors: !!(m.interaction_info && m.interaction_info.reactions && m.interaction_info.reactions.can_get_added_reactions &&
      (m.interaction_info.reactions.reactions || []).length),
    name: c.tg.senderName(m),
    preview: quoteLine(m),
    text: m.content._ === 'messageText' ? m.content.text.text : '',
    // 1.6.0: its formatting, so editing in the app keeps it.
    entities: m.content._ === 'messageText' ? formatOf(m.content.text) : [],
    // A sticker (1.1.1): whether it's a favorite, for the menu's toggle.
    sticker: m.content._ === 'messageSticker' && m.content.sticker
      ? { fav: (await c.tg.favoriteStickerIds()).has(m.content.sticker.sticker.id) }
      : null,
    // A GIF (1.1.1): whether it's in My GIFs, for the hold menu.
    gif: m.content._ === 'messageAnimation' && m.content.animation
      ? { saved: (await c.tg.savedGifIds()).has(m.content.animation.animation.id) }
      : null,
    // A poll (1.9.0): Retract Vote / Stop Poll in the menu.
    poll: m.content._ === 'messagePoll' && m.content.poll ? (function (d) {
      return { retract: d.canRetract, stop: !!p.can_be_edited && !d.closed, quiz: d.quiz };
    })(pollData(m)) : null
  });
});

// 1.11.0: who reacted, and with what: { people: [{ id, chat, name, color,
// photo, emoji, pic, date }], next (?offset= for more; '' at the end) }.
app.get('/api/v1/chat/:id/msg/:mid/reactors', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  if (!mid) return res.status(404).json({ error: 'message', message: tr('This message isn\u2019t available.') });
  try {
    const to = await c.tg.reactTarget(c.chat.id, mid);   // (1.17.0)
    const got = await c.tg.addedReactions(to.chatId, to.msgId, String(req.query.offset || '').slice(0, 200));
    res.json({
      people: got.items.map(function (r) {
        const s = r.sender.sender_id || {};
        const a = c.tg.senderAccent(r.sender);
        return { id: s.user_id || s.chat_id || 0, chat: s._ === 'messageSenderChat', name: c.tg.senderName(r.sender),
          color: Number.isInteger(a) ? a : -1, photo: apiFileUrl(c.tg.senderPhoto(r.sender)),
          emoji: r.emoji || '\u25c6', pic: r.emoji ? emojiUrl(r.emoji) : '', date: r.date };
      }),
      next: got.next
    });
  } catch (err) {
    res.status(502).json({ error: 'telegram', message: tr('Telegram doesn\u2019t say who reacted to this one.') });
  }
});

// 1.10.7: who read our message, and when: { viewers: [{ id, name, color,
// photo, date }] }, the latest first.
app.get('/api/v1/chat/:id/msg/:mid/viewers', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  if (!mid) return res.status(404).json({ error: 'message', message: tr('This message isn\u2019t available.') });
  try {
    const list = await c.tg.messageViewers(c.chat.id, mid);
    res.json({ viewers: list.map(function (v) {
      return { id: v.id, name: v.name, color: Number.isInteger(v.accent) ? v.accent : -1, photo: apiFileUrl(v.photo), date: v.date };
    }) });
  } catch (err) {
    res.status(502).json({ error: 'telegram', message: tr('Telegram doesn\u2019t say who read this one.') });
  }
});

// 1.10.7: who may be added (?q= searches): { people: [{ id, name, color,
// photo, username, bot }] }.
app.get('/api/v1/chat/:id/members/candidates', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  if (!c.tg.canAddMembers(c.chat)) return res.json({ people: [] });
  const list = await c.tg.memberCandidates(c.chat, String(req.query.q || '').slice(0, 64));
  res.json({ people: list.map(function (u) {
    return { id: u.id, name: u.name, color: Number.isInteger(u.accent) ? u.accent : -1, photo: apiFileUrl(u.photo), username: u.username || '', bot: !!u.bot };
  }) });
});

// 1.10.7: adds people to a group (ids: comma-separated, offered by
// /members/candidates): { added, failed }.
app.post('/api/v1/chat/:id/members/add', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  try {
    res.json(await c.tg.addMembers(c.chat, idList(req.body.ids)));
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
});

// ---- Polls (1.9.0) -------------------------------------------------------------
// One route each for the page's forms / scripts and the app (/api/v1).
// Plain forms get a 303 back to the poll's page, scripts and the app 204
// (the chat's next refresh shows the change: updatePoll bumps it).

async function pollFor(req, res) {
  const c = await chatForAction(req, res);
  if (!c) return null;
  const mid = parseId(req.params.mid);
  const m = mid ? await c.tg.getMessage(c.chat.id, mid) : null;
  if (!m || m.content._ !== 'messagePoll' || !m.content.poll) {
    res.status(404).end();
    return null;
  }
  c.msg = m;
  return c;
}

function pollDone(req, res, c, note) {
  if (req.path.indexOf('/api/v1/') === 0) return res.json({ ok: true, poll: pollData(c.msg) });
  if (isXhr(req)) return res.status(204).end();
  res.redirect(303, '/chat/' + c.chat.id + '/poll/' + c.msg.id + (note ? '?done=' + encodeURIComponent(note) : ''));
}

function pollFailed(req, res, c, err) {
  const message = err instanceof UserError ? err.message : describeError(err);
  if (req.path.indexOf('/api/v1/') === 0 || isXhr(req)) return failAction(req, res, message);
  res.redirect(303, '/chat/' + c.chat.id + '/poll/' + c.msg.id + '?error=' + encodeURIComponent(message));
}

// The answer after a change: the message as it is now.
async function pollFresh(c) {
  const m = await c.tg.getMessage(c.chat.id, c.msg.id);
  if (m && m.content._ === 'messagePoll') c.msg = m;
}

app.get('/chat/:id/poll/:mid', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const c = await pollFor(req, res);
  if (!c) return;
  const d = pollData(c.msg);
  const props = await c.tg.messageProperties(c.chat.id, c.msg.id) || {};
  const voters = {};
  if (d.canVoters) {
    const want = parseInt(req.query.option, 10);
    const from = parseInt(req.query.from, 10) || 0;
    await Promise.all(d.options.filter(function (o) { return o.votes > 0; }).map(async function (o) {
      voters[o.i] = await c.tg.pollVoters(c.chat.id, c.msg.id, o.i, o.i === want ? from : 0).catch(function () { return null; });
    }));
  }
  send(res, pollPage({
    platform: res.locals.platform, csrf: req.rgSession.csrf, chat: c.chat, msg: c.msg, data: d, voters: voters,
    canStop: !!props.can_be_edited, back: '/chat/' + c.chat.id + '?at=' + c.msg.id,
    error: req.query.error ? String(req.query.error).slice(0, 200) : '', note: req.query.done ? String(req.query.done).slice(0, 100) : ''
  }));
});

// Who voted for an option (the app): { voters: [{ id, chat, name, color,
// photo }], total, next }.
app.get('/api/v1/chat/:id/poll/:mid/voters', async function (req, res) {
  const c = await pollFor(req, res);
  if (!c) return;
  const option = parseInt(req.query.option, 10);
  if (!(option >= 0 && option < c.msg.content.poll.options.length)) return res.status(400).json({ error: 'option', message: tr('No such option.') });
  try {
    const r = await c.tg.pollVoters(c.chat.id, c.msg.id, option, Math.max(0, parseInt(req.query.offset, 10) || 0));
    res.json({
      voters: r.voters.map(function (v) { return { id: v.id, chat: v.chat, name: v.name, color: v.accent, photo: apiFileUrl(v.photo) }; }),
      total: r.total, next: r.next
    });
  } catch (err) {
    failAction(req, res, describeError(err));
  }
});

app.post(['/chat/:id/poll/:mid/vote', '/api/v1/chat/:id/poll/:mid/vote'], async function (req, res) {
  const c = await pollFor(req, res);
  if (!c) return;
  const count = c.msg.content.poll.options.length;
  const picked = [].concat(req.body.options || []).join(',').split(',')
    .map(function (v) { return parseInt(v, 10); })
    .filter(function (v, i, all) { return v >= 0 && v < count && all.indexOf(v) === i; })
    .sort(function (a, b) { return a - b; });
  if (!picked.length) return pollFailed(req, res, c, new UserError(tr('Choose an option first.')));
  const ids = c.msg.content.poll.allows_multiple_answers ? picked : picked.slice(0, 1);
  try {
    await c.tg.votePoll(c.chat.id, c.msg.id, ids);
    await pollFresh(c);
  } catch (err) {
    return pollFailed(req, res, c, err);
  }
  pollDone(req, res, c);
});

app.post(['/chat/:id/poll/:mid/retract', '/api/v1/chat/:id/poll/:mid/retract'], async function (req, res) {
  const c = await pollFor(req, res);
  if (!c) return;
  try {
    await c.tg.votePoll(c.chat.id, c.msg.id, []);
    await pollFresh(c);
  } catch (err) {
    return pollFailed(req, res, c, err);
  }
  pollDone(req, res, c, tr('Vote retracted.'));
});

app.post(['/chat/:id/poll/:mid/stop', '/api/v1/chat/:id/poll/:mid/stop'], async function (req, res) {
  const c = await pollFor(req, res);
  if (!c) return;
  try {
    await c.tg.stopPoll(c.chat.id, c.msg.id);
    await pollFresh(c);
  } catch (err) {
    return pollFailed(req, res, c, err);
  }
  pollDone(req, res, c, tr('The poll is stopped.'));
});

app.post(['/chat/:id/poll/:mid/add', '/api/v1/chat/:id/poll/:mid/add'], async function (req, res) {
  const c = await pollFor(req, res);
  if (!c) return;
  try {
    await c.tg.addPollOption(c.chat.id, c.msg.id, req.body.text);
    await pollFresh(c);
  } catch (err) {
    return pollFailed(req, res, c, err);
  }
  pollDone(req, res, c, tr('Option added.'));
});

// A new poll: the page (thread and reply in the query, like the chat's).
app.get('/chat/:id/poll', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return chatNotFound(res);
  const query = pollQuery(req.query);
  send(res, newPollPage({
    platform: res.locals.platform, csrf: req.rgSession.csrf, chat: chat, channel: isChannelChat(chat),
    query: query, back: '/chat/' + chat.id + (query ? '?' + query : '') + '#bottom',
    error: tg.canSendPoll(chat) ? '' : tr('Polls can\'t be sent to this chat (only to groups, channels, bots and Saved Messages).')
  }));
});

// The chat's thread query (topic / comments) for the poll page's form.
function pollQuery(q) {
  const parts = [];
  ['topic', 'thread', 'from', 'post', 'reply'].forEach(function (k) {
    if (q[k] && /^-?\d{1,20}$/.test(String(q[k]))) parts.push(k + '=' + q[k]);
  });
  return parts.join('&');
}

app.post(['/chat/:id/poll', '/api/v1/chat/:id/poll'], async function (req, res) {
  const api = req.path.indexOf('/api/v1/') === 0;
  const tg = await readyClient(req);
  if (!tg) return api ? res.status(409).end() : res.redirect(303, '/tg');
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return api ? res.status(404).end() : chatNotFound(res);
  const query = pollQuery(Object.assign({}, req.query, api ? { reply: req.body.reply_to } : {}));
  const thread = await threadOf(req.query, tg, chat);
  const threadQuery = pollQuery(Object.assign({}, req.query, { reply: '' }));
  const back = '/chat/' + chat.id + (threadQuery ? '?' + threadQuery : '');
  const r = readNewPoll(req.body, isChannelChat(chat));
  let error = r.error;
  if (!error) {
    try {
      if (!tg.canSendPoll(chat)) throw new UserError(tr('Polls can\'t be sent to this chat.'));
      const replyTo = parseId(String(req.body.reply_to || req.query.reply || '')) || 0;
      await sendOnce(req, function () { return tg.sendPoll(chat.id, r.poll, replyTo, thread); });
    } catch (err) {
      error = err instanceof UserError ? err.message : describeError(err);
    }
  }
  if (api) {
    if (error) return res.status(400).json({ error: 'poll', message: error });
    const since = req.body.since ? parseId(String(req.body.since)) : null;
    return apiChatAnswer(res, tg, chat, since, '', 0, thread);
  }
  if (error) {
    return send(res, newPollPage({ platform: res.locals.platform, csrf: req.rgSession.csrf, chat: chat, channel: isChannelChat(chat),
      query: query, back: back + '#bottom', error: error, values: r.values }));
  }
  res.redirect(303, back + '#bottom');
});

// What may be done with selected messages (1.6.0, the app's Select):
// ids = up to 100; each answer is true only when every one of them allows
// it. JSON { forward, deleteForMe, deleteForAll }.
app.get('/api/v1/chat/:id/props', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const ids = idList(req.query.ids);
  if (!ids.length) return res.status(400).json({ error: 'empty', message: tr('Select messages first.') });
  const props = await Promise.all(ids.map(function (mid) { return c.tg.messageProperties(c.chat.id, mid); }));
  const all = function (key) { return props.every(function (p) { return !!(p && p[key]); }); };
  res.json({
    forward: all('can_be_forwarded'),
    deleteForMe: all('can_be_deleted_only_for_self'),
    deleteForAll: all('can_be_deleted_for_all_users')
  });
});

// 1.10.7: some messages again (ids: up to 100), after the app changed
// them (a vote, a reaction, an edit...): refreshes only cover the newest
// 100, so an older one didn't change on screen. { messages, gone }.
app.get('/api/v1/chat/:id/messages', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const ids = idList(req.query.ids);
  if (!ids.length) return res.status(400).json({ error: 'ids', message: tr('Which messages?') });
  let got;
  try {
    got = await c.tg.messagesById(c.chat.id, ids);
  } catch (e) {
    return res.status(503).json({ error: 'busy', message: tr('Telegram didn\u2019t answer.') });
  }
  const found = got.filter(Boolean);
  const replies = await c.tg.replyTargets(c.chat.id, found);
  res.json({
    messages: found.map(function (m) { return apiMessage(c.tg, c.chat, m, replies); }),
    gone: ids.filter(function (id, i) { return !got[i]; })
  });
});

function quoteLine(m) {
  const media = mediaPreview(m);
  // (1.7.1: a file is just its name, no "[File]", in pins and quotes.)
  const text = media ? media.text : previewText(m);
  return String(m.content && m.content._ === 'messageDocument' ? String(text).replace(/^\[File\]\s*/, '') : text)
    .replace(/\s+/g, ' ').trim().slice(0, 100);
}

// The @ button: the next unread mention of us in a chat (JSON { id, left }),
// or 204 if there's none. ?after=<id>: the one the button showed last, so
// taps go on to newer ones even before Telegram has counted it as read.
// It's marked as read: the page shows it now.
// /chat/:id/reaction: the same for unread reactions to our messages (0.9.5).
app.get(['/chat/:id/mention', '/chat/:id/reaction', '/api/v1/chat/:id/mention', '/api/v1/chat/:id/reaction'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const after = parseId(String(req.query.after || '')) || 0;
  // In a topic (?topic=, 1.0.0): only the topic's.
  const thread = await threadOf(req.query, tg, chat, true);
  const topic = thread && thread.topic ? thread.topic : 0;
  const ids = /\/reaction$/.test(req.path) ? await tg.unreadReactions(chat.id, topic) : await tg.unreadMentions(chat.id, topic);
  const next = ids.filter(function (m) { return m > after; });
  const mid = next.length ? next[0] : ids[0];
  const field = /\/reaction$/.test(req.path) ? 'unread_reaction_count' : 'unread_mention_count';
  if (!mid) {
    if (topic) tg.setTopicUnread(chat.id, topic, field, 0);
    return res.status(204).end();
  }
  tg.markRead(chat.id, [mid], thread);
  const left = (next.length || ids.length) - 1;
  if (topic) tg.setTopicUnread(chat.id, topic, field, ids.length - 1);
  res.json({ id: mid, left: left });
});

// Messages that came into view on the page (unread mentions of us): marks
// them read. ids: comma-separated (an album lists all its items).
// 1.10.2: action=typing|photo|video|file|sticker|cancel for the chat (or
// ?topic= / ?thread=). 204.
app.post(['/chat/:id/action', '/api/v1/chat/:id/action'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  await tg.chatAction(chat.id, String(req.body.action || ''), await threadOf(req.query, tg, chat, true));
  res.status(204).end();
});

// 1.10.2: msg=<id>, a voice / video message played here. 204.
// 1.10.5: a button under a bot's message (row, col of the message's own
// keyboard): { text, alert, url }.
app.post('/api/v1/chat/:id/button', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  const row = Number(req.body.row), col = Number(req.body.col);
  if (!mid || !Number.isInteger(row) || !Number.isInteger(col) || row < 0 || col < 0) return res.status(404).end();
  try {
    res.json(await c.tg.pressButton(c.chat.id, mid, row, col));
  } catch (e) {
    const msg = String((e && e.message) || '');
    return failAction(req, res, !msg || /^[A-Z0-9_]+$/.test(msg) ? tr('The bot didn\u2019t answer.') : msg);
  }
});

// 1.10.5: transcribe a voice / video message (Premium, or Telegram's
// free weekly tries); the text comes with the next poll.
app.post('/api/v1/chat/:id/transcribe', async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  if (!mid) return res.status(404).end();
  try {
    await c.tg.transcribe(c.chat.id, mid);
  } catch (e) {
    const premium = /PREMIUM|TRIAL|LIMIT/i.test(String(e && e.message));
    return failAction(req, res, premium ? tr('Turning speech into text needs Telegram Premium.') : (e && e.code === undefined && e.message) || tr('Couldn\u2019t recognize the speech.'));
  }
  res.json({ ok: true });
});

app.post(['/chat/:id/opened', '/api/v1/chat/:id/opened'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  const mid = parseId(String(req.body.msg || ''));
  if (!chat || !mid) return res.status(404).end();
  await tg.openContent(chat.id, mid);
  res.status(204).end();
});

app.post(['/chat/:id/seen', '/api/v1/chat/:id/seen'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const ids = String(req.body.ids || '').split(',').slice(0, 100)
    .map(function (v) { return parseId(v); })
    .filter(function (v) { return v !== null && v > 0; });
  // (In a topic or comments: read there, ?topic= / ?thread=.)
  await tg.markRead(chat.id, ids, await threadOf(req.query, tg, chat, true));
  res.status(204).end();
});

// Members to suggest after "@" while typing in a group (JSON).
app.get(['/chat/:id/members', '/api/v1/chat/:id/members'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  const chat = id === null ? null : tg.getChat(id);
  if (!chat) return res.status(404).end();
  const q = String(req.query.q || '').slice(0, 32);
  res.json(await tg.mentionSuggestions(chat.id, q));
});

// Deletes messages (an album: all its items). revoke=1: for everyone.
app.post(['/chat/:id/delete', '/api/v1/chat/:id/delete'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const ids = idList(req.body.ids);
  if (!ids.length) return res.status(400).end();
  try {
    if (req.body.revoke === '1') await c.tg.keepAlbumCaption(c.chat.id, ids);   // (1.6.1)
    await c.tg.deleteMessages(c.chat.id, ids, req.body.revoke === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Pins (pin=1) or unpins (pin=0) a message.
app.post(['/chat/:id/pin', '/api/v1/chat/:id/pin'], async function (req, res) {
  const c = await chatForAction(req, res);
  if (!c) return;
  const mid = parseId(String(req.body.msg || ''));
  if (!mid) return res.status(400).end();
  try {
    await c.tg.setPinned(c.chat.id, mid, req.body.pin === '1');
  } catch (err) {
    return failAction(req, res, describeError(err));
  }
  res.status(204).end();
});

// Forwarding: pick a chat (a plain page with forms), then forward and open it.
app.get('/forward', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const from = parseId(String(req.query.from || ''));
  const ids = idList(req.query.ids);
  if (!from || !tg.getChat(from) || !ids.length) return res.redirect(303, '/chats');
  const targets = tg.getMainChats(CHAT_LIMIT).filter(function (c) { return tg.canPostTo(c); });
  send(res, forwardPage(res.locals.platform, req.rgSession.csrf, from, ids, targets, tg));
});

// Picking a chat opens it with a "Forward message" strip in the send bar, so
// a comment can be added first (like Telegram); sending forwards.
app.post('/forward', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.redirect(303, '/tg');
  const from = parseId(String(req.body.from || ''));
  const to = parseId(String(req.body.to || ''));
  const ids = idList(req.body.ids);
  const target = to ? tg.getChat(to) : null;
  if (!from || !target || !tg.getChat(from) || !ids.length || !tg.canPostTo(target)) return res.redirect(303, '/chats');
  res.redirect(303, '/chat/' + to + '?fwd_from=' + from + '&fwd_ids=' + ids.join(',') + '#bottom');
});

// ---- Files (photos, avatars) -----------------------------------------------

const IMAGE_TYPES = { '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif' };

// A file of the visitor's own session, downloaded through TDLib if needed.
// Links look like /file/<file id>?u=<Telegram's unique file id>. File ids only
// mean something inside one TDLib client, so other sessions' files can't be
// reached; the path is checked to be inside the session's folder as well.
// The unique id doesn't change for the same file, so a matching link may be
// cached by the phone for a year.
// ---- Media: videos, GIFs, voice messages, music, files (0.8.0) ----------
// /media/<chat>/<message>: the message's file, downloaded by the session's
// TDLib client in the background and converted for iOS 6 where needed
// (src/media.js). The kind and the file come from the message itself.
//   /state   JSON { state: downloading (progress 0-1) | converting | ready
//            | error (error: text) }: app.js asks until it's ready
//   (none)   the file, with Range support (Safari needs it for video and
//            audio); ?wait=1 waits up to MEDIA_WAIT_MS for it first (a tap
//            on play has to start playing right away on iOS); ?page=1 (no
//            JavaScript) shows "Preparing..." until it's ready
const MEDIA_WAIT_MS = 60000;

async function mediaState(req, tg) {
  const chatId = parseId(req.params.chat);
  const msgId = parseId(req.params.msg);
  if (chatId === null || !msgId || !tg.getChat(chatId)) return { status: 404 };
  const m = await tg.getMessage(chatId, msgId);
  return mediaStateOf(req, tg, m ? mediaFile(m.content) : null);
}

// The same for a GIF in the app's picker (1.1.17): /api/v1/gif/<file id>/
// <unique id>, only one the picker offered this session.
async function gifState(req, tg) {
  const a = tg.offeredGif(parseId(req.params.file));
  if (!a || a.animation.remote.unique_id !== req.params.uid) return { status: 404 };
  return mediaStateOf(req, tg, mediaFile({ _: 'messageAnimation', animation: a }));
}

async function mediaStateOf(req, tg, info) {
  if (!info) return { status: 404 };
  let file = await tg.getFile(info.file.id);
  if (!file) return { status: 404 };
  const size = file.size || file.expected_size || 0;
  if (size > cfg.mediaMaxMb * 1024 * 1024) {
    return { state: 'error', error: tr('This file is too big to open here (%@; the limit is %ld MB).', fileSize(size), cfg.mediaMaxMb) };
  }
  if (!file.local.is_downloading_completed) {
    if (!file.local.is_downloading_active) file = (await tg.startDownload(file.id)) || file;
    if (!file.local.is_downloading_completed) {
      return { state: 'downloading', progress: size ? Math.min(1, file.local.downloaded_size / size) : 0 };
    }
  }
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return { status: 404 };
  // ?as=video (app 0.8.1): a GIF as a silent MP4 the app loops, not the
  // website's real GIF (every frame of which iOS keeps in memory).
  if (info.kind === 'gif' && req.query.as === 'video') info = Object.assign({}, info, { kind: 'video' });
  const prepared = await media.prepare(req.rgSession.dir, file.remote.unique_id, info.kind, input, info.mime, info.duration);
  if (prepared.error) return { state: 'error', error: prepared.error };
  if (prepared.converting) return { state: 'converting', file: file, info: info };
  return { state: 'ready', path: prepared.path, file: file, info: info };
}

app.get(['/media/:chat/:msg/state', '/api/v1/gif/:file/:uid/state'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const st = req.params.uid ? await gifState(req, tg) : await mediaState(req, tg);
  if (st.status) return res.status(st.status).end();
  res.set('Cache-Control', 'no-store');
  res.json({ state: st.state, progress: st.progress, error: st.error });
});

app.get(['/media/:chat/:msg', '/api/v1/gif/:file/:uid'], async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return req.query.page ? res.redirect(303, '/tg') : res.status(409).end();
  const stateOf = function () { return req.params.uid ? gifState(req, tg) : mediaState(req, tg); };
  let st = await stateOf();
  if (req.query.wait) {
    const until = Date.now() + MEDIA_WAIT_MS;
    while ((st.state === 'downloading' || st.state === 'converting') && Date.now() < until) {
      if (st.state === 'converting') await media.waitFor(req.rgSession.dir, st.file.remote.unique_id, st.info.kind, 2000);
      else await new Promise(function (r) { setTimeout(r, 700); });
      st = await stateOf();
    }
  }
  if (st.status) return res.status(st.status).end();
  if (st.state !== 'ready') {
    if (!req.query.page) return res.status(st.state === 'error' ? 415 : 503).type('text/plain').send(st.error || 'Not ready yet.');
    // Without JavaScript: a page that reloads itself until the file is ready.
    const back = '/chat/' + req.params.chat + '?at=' + req.params.msg;
    if (st.state === 'error') return send(res, messagePage(res.locals.platform, 'Can\'t open', st.error, back, 'Back'), 415);
    res.set('Refresh', '3');
    return send(res, messagePage(res.locals.platform, 'Preparing',
      st.state === 'downloading' ? 'Downloading... ' + Math.round(st.progress * 100) + '%. This page reloads by itself.' : 'Converting for this phone... This page reloads by itself.',
      back, 'Back'));
  }
  const h = media.headersFor(st.info.kind, st.path, st.info.mime, st.info.name);
  res.set('Cache-Control', 'private, max-age=86400');
  res.set('X-Content-Type-Options', 'nosniff');
  if (h.disposition) res.set('Content-Disposition', h.disposition);
  res.type(h.type).sendFile(st.path, { acceptRanges: true });
});

// Pictures for emoji iOS 6 can't show, and for reactions (emoji.js):
// /emoji/<codepoints>.png, the same for everyone, so the phone may keep
// them. Telegram's pictures are fetched through this visitor's session.
// For the app's emoji pack (1.4.4): Telegram's picture of every emoji,
// made once through the visitor's session (one at a time, a pause
// between), into data/emoji/ like the ones made when an emoji first
// shows. Open it once while logged in; reload to see how far it got.
let emojiJob = null;
app.get('/emoji/prepare', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).type('text/plain').send('Log in first.');
  res.set('Cache-Control', 'no-store');
  if (!emojiJob) {
    const names = allEmojiNames();
    const dir = path.join(cfg.dataDir, 'emoji');
    emojiJob = { total: names.length, done: 0, telegram: 0, none: 0, finished: false };
    (async function () {
      for (const name of names) {
        if (!tg.isReady()) break;
        const had = fs.existsSync(path.join(dir, 'tg2-' + name + '.png')) || fs.existsSync(path.join(dir, 'tg2-' + name + '.none'));
        if (!had) {
          await emojiPng(cfg.dataDir, name, function (e) { return tg.emojiPicture(e); }).catch(function () { return null; });
          await new Promise(function (resolve) { setTimeout(resolve, 150); });
        }
        if (fs.existsSync(path.join(dir, 'tg2-' + name + '.png'))) emojiJob.telegram++; else emojiJob.none++;
        emojiJob.done++;
        if (emojiJob.done % 200 === 0) console.log('[emoji] ' + emojiJob.done + ' of ' + emojiJob.total + ' (Telegram had ' + emojiJob.telegram + ')');
      }
      emojiJob.finished = emojiJob.done === emojiJob.total;
      console.log('[emoji] ' + (emojiJob.finished ? 'done' : 'stopped') + ': ' + emojiJob.telegram + ' from Telegram, ' + emojiJob.none + ' Twemoji');
      if (!emojiJob.finished) emojiJob = null;   // (asked again: goes on where it stopped)
    })();
  }
  const j = emojiJob;
  res.type('text/plain').send(j.finished
    ? 'Done: ' + j.telegram + ' of ' + j.total + ' emoji from Telegram (the rest stay Twemoji). The app picks them up by itself.'
    : 'Making emoji pictures: ' + j.done + ' of ' + j.total + ' (Telegram had ' + j.telegram + '). Reload to see how far it got.');
});

// The app's emoji pack (1.4.4): a picture of every emoji iOS 6 lacks
// (`isNewEmoji`; the app draws the others with its own font): Apple's
// with EMOJI_SET=apple, else Telegram's this server made
// (data/emoji/tg2-*.png), each compressed to a 256-color palette once
// (app-* / tgp-*), in one file the app downloads once per version and
// keeps. Built when the server starts, no session needed. Never in the
// app's published build: the pictures are Apple's / Telegram's.
// Format: "RGEP1\n", then per picture a 1-byte name length, the name
// (codepoints, e.g. 1f970), a 4-byte big-endian length and the PNG.
let emojiPack = null;   // { version, file, count, bytes }
let packing = null;
const PALETTE = { palette: true, quality: 90, effort: 10, compressionLevel: 9 };
function packVersion() {
  const dir = path.join(cfg.dataDir, 'emoji');
  let n = 0, newest = 0;
  for (const f of fs.existsSync(dir) ? fs.readdirSync(dir) : []) {
    if (!/^tg2-[0-9a-f-]+\.png$/.test(f)) continue;
    n++;
    newest = Math.max(newest, Math.floor(fs.statSync(path.join(dir, f)).mtimeMs / 1000));
  }
  return { version: (appleSource('1f970') ? 'a16.' : '') + n + '-' + newest };
}
// A palette copy of `src` at `small`, made when missing or older.
async function paletteCopy(src, small, resize) {
  if (fs.existsSync(small) && fs.statSync(small).mtimeMs >= fs.statSync(src).mtimeMs) return fs.readFileSync(small);
  let img = sharp(src);
  if (resize) img = img.resize(resize, resize, { fit: 'contain', background: { r: 0, g: 0, b: 0, alpha: 0 } });
  const png = await img.png(PALETTE).toBuffer();
  fs.writeFileSync(small, png);
  return png;
}
async function currentPack() {
  const want = packVersion();
  if (emojiPack && emojiPack.from === want.version) return emojiPack;
  if (packing) return packing;
  packing = (async function () {
    const dir = path.join(cfg.dataDir, 'emoji');
    fs.mkdirSync(dir, { recursive: true });
    const parts = [Buffer.from('RGEP1\n')];
    let count = 0, apple = 0;
    for (const name of allEmojiNames()) {
      // (1.6.1: with Apple's, every emoji: iOS 6's own look older, e.g.
      // its 🔥; Telegram's only for those iOS 6 lacks.)
      const ap = appleSource(name);
      if (!ap && !isNewEmoji(name)) continue;
      const tg = path.join(dir, 'tg2-' + name + '.png');
      let data = null;
      if (ap) { data = await paletteCopy(ap, path.join(dir, 'app-' + name + '.png'), 44); apple++; }
      else if (fs.existsSync(tg)) data = await paletteCopy(tg, path.join(dir, 'tgp-' + name + '.png'));
      if (!data) continue;
      const head = Buffer.alloc(1 + name.length + 4);
      head.writeUInt8(name.length, 0);
      head.write(name, 1, 'ascii');
      head.writeUInt32BE(data.length, 1 + name.length);
      parts.push(head, data);
      count++;
    }
    const file = path.join(dir, 'pack.bin');
    const all = Buffer.concat(parts);
    fs.writeFileSync(file + '.tmp', all);
    fs.renameSync(file + '.tmp', file);
    // (The version phones see is the contents' fingerprint: a new Telegram
    // picture that doesn't end up in the pack changes nothing for them.)
    const version = crypto.createHash('sha1').update(all).digest('hex').slice(0, 16);
    emojiPack = { version: version, from: want.version, file: file, count: count, bytes: all.length };
    console.log('[emoji] pack ready: ' + count + ' pictures (' + apple + ' Apple), ' + Math.round(emojiPack.bytes / 1024) + ' KB');
    return emojiPack;
  })().finally(function () { packing = null; });
  return packing;
}
// At start: Apple's pictures (EMOJI_SET=apple), then the pack. Until
// Apple's are there the pack answers 503 (the app asks again), so phones
// don't download a pack about to be replaced.
let packStarting = cfg.emojiSet === 'apple';
(async function () {
  if (cfg.emojiSet === 'apple') {
    await prepareApple(cfg.dataDir).catch(function (err) {
      console.error('[emoji] Apple\'s emoji failed (using Telegram\'s / Twemoji):', err.message || err);
    });
  }
  packStarting = false;
  await currentPack();
})().catch(function (err) { packStarting = false; console.error('[emoji] pack failed:', err.message || err); });

// (No login needed: the app gets it on its first launch, before login.)
app.get('/api/v1/emoji/pack', async function (req, res) {
  res.set('Cache-Control', 'no-store');
  const making = { error: 'making', message: tr('The server is making the emoji pack.') };
  if (packStarting) return res.status(503).json(making);
  // (Building takes a minute or more: answered at once, the app asks
  // again; a pack made before is served meanwhile.)
  const job = currentPack().catch(function (err) {
    console.error('[emoji] pack failed:', err.message || err);
    return null;
  });
  const pack = packing ? emojiPack : await job;
  if (!pack) return res.status(503).json(packing ? making : { error: 'pack', message: tr('No emoji pack yet.') });
  // ?info=1: just which version there is (the app asks on launch).
  if (req.query.info) return res.json({ version: pack.version, count: pack.count, bytes: pack.bytes });
  res.set('X-Pack-Version', pack.version);
  res.type('application/octet-stream').sendFile(pack.file);
});

app.get('/emoji/:file', async function (req, res) {
  const m = /^([0-9a-f-]+)\.png$/.exec(String(req.params.file));
  const tg = await currentClient(req).catch(function () { return null; });
  const fetchTelegram = tg && tg.isReady() ? function (e) { return tg.emojiPicture(e); } : null;
  // Telegram's picture can take long the first time (a download per
  // emoji): after 5 s Twemoji's stands in, not to be kept (no-store), and
  // Telegram's is made meanwhile for the next time. (1.4.2: a topic full of
  // new emoji held the app's picture downloads for a minute.)
  const job = m ? emojiPng(cfg.dataDir, m[1], fetchTelegram).catch(function () { return null; }) : null;
  let timer = null;
  const slow = new Promise(function (resolve) { timer = setTimeout(function () { resolve('slow'); }, 5000); });
  let png = job ? await Promise.race([job, slow]) : null;
  clearTimeout(timer);
  let temporary = false;
  if (png === 'slow') {
    png = await twemojiPng(cfg.dataDir, m[1]).catch(function () { return null; });
    temporary = true;
  }
  if (!png) return res.status(404).end();
  res.set('Cache-Control', temporary ? 'no-store' : 'public, max-age=31536000, immutable');
  res.type('image/png').sendFile(png);
});

// 1.15.0: a location message's map (Telegram's map thumbnail, with our
// pin), taken from the message itself, never from the link: ll only
// tells whether the link is current (then the phone may keep it).
app.get('/map/:chat/:msg', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const chatId = parseId(req.params.chat), msgId = parseId(req.params.msg);
  if (!chatId || !msgId || !tg.getChat(chatId)) return res.status(404).end();
  const m = await tg.getMessage(chatId, msgId).catch(function () { return null; });
  const loc = m && locationOf(m.content);
  if (!loc || !isFinite(loc.lat) || !isFinite(loc.lon)) return res.status(404).end();
  const ll = loc.lat.toFixed(5) + ',' + loc.lon.toFixed(5);
  const live = req.query.live === '1';
  const file = await tg.mapFile(loc.lat, loc.lon, 15, MAP_W, MAP_H, 2, chatId);
  if (!file) return res.status(404).end();
  const input = path.resolve(file.local.path);
  if (!input.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const out = await media.mapPicture(req.rgSession.dir, 'map_' + ll, input, live).catch(function () { return null; });
  if (!out) return res.status(404).end();
  res.set('Cache-Control', req.query.ll === ll ? 'private, max-age=31536000' : 'no-store');
  res.type('image/png').sendFile(out);
});

// 1.15.0: sending a location from the app: lat / lon (degrees), accuracy
// (meters), live = 900 / 3600 / 28800 seconds for a live one (then the
// app moves it: /location/live), reply_to, schedule (not live). Answered
// like /send, with `sent` = [the message's id].
const LIVE_PERIODS = [900, 3600, 28800];
function readPlace(body) {
  const lat = parseFloat(body.lat), lon = parseFloat(body.lon);
  if (!isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
  const accuracy = Math.max(0, Math.min(1500, parseFloat(body.accuracy) || 0));
  return { lat: lat, lon: lon, accuracy: accuracy };
}

app.post('/api/v1/chat/:id/location', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const loc = readPlace(req.body);
  if (!loc) return res.status(400).json({ error: 'place', message: tr('Which place?') });
  const live = parseInt(req.body.live, 10) || 0;
  if (live && LIVE_PERIODS.indexOf(live) === -1) return res.status(400).json({ error: 'live', message: tr('Which place?') });
  const heading = Math.max(0, Math.min(360, parseInt(req.body.heading, 10) || 0));
  const sendAt = parseInt(req.body.schedule, 10) || 0;
  if (sendAt && (live || sendAt < Date.now() / 1000 + 50 || sendAt > Date.now() / 1000 + 365 * 86400)) {
    return res.status(400).json({ error: 'schedule', message: tr('Choose a time at least a minute from now (and within a year).') });
  }
  const thread = await threadOf(req.query, c.tg, c.chat);
  const block = postBlockIn(c.tg, c.chat, thread);
  if (block) return res.status(400).json({ error: 'blocked', message: block.text });
  const replyTo = await replyOf(c.tg, c.chat, req.body);
  let sent;
  try {
    sent = await sendOnce(req, function () { return c.tg.sendLocation(c.chat.id, loc, live, heading, replyTo, thread, sendAt); });
  } catch (err) {
    return res.status(400).json({ error: 'telegram', message: err instanceof UserError ? err.message : describeError(err) });
  }
  const since = req.body.since ? parseId(String(req.body.since)) : null;
  await apiChatAnswer(res, c.tg, c.chat, since, '', 0, thread, { sent: [sent] });
});

// 1.15.0: our live location moved (msg, lat, lon, accuracy, heading), or
// stopped (stop=1). { ok } / { error, done: true } when it can't be
// moved any more (ended, deleted: the app stops sharing it).
app.post('/api/v1/chat/:id/location/live', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const msgId = parseId(String(req.body.msg || ''));
  if (!msgId) return res.status(400).json({ error: 'msg', message: tr('Which message?') });
  const stop = req.body.stop === '1';
  const loc = stop ? null : readPlace(req.body);
  if (!stop && !loc) return res.status(400).json({ error: 'place', message: tr('Which place?') });
  const heading = Math.max(0, Math.min(360, parseInt(req.body.heading, 10) || 0));
  try {
    await c.tg.moveLiveLocation(c.chat.id, msgId, loc, heading);
    res.json({ ok: true });
  } catch (err) {
    // (Our own limit: tried again later.)
    if (err instanceof UserError) return res.status(429).json({ error: 'rate', message: err.message });
    const msg = String(err && err.message || '');
    // (Ended, gone or not ours: nothing more to move.)
    const done = /not found|can't be edited|MESSAGE_ID_INVALID|not modified|expired/i.test(msg);
    res.status(400).json({ error: 'telegram', done: done || undefined, message: describeError(err) });
  }
});

app.get('/file/:id', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(409).end();
  const id = parseId(req.params.id);
  if (!id || id <= 0) return res.status(404).end();
  const file = await tg.downloadFile(id);
  if (!file) return res.status(404).end();
  const filePath = path.resolve(file.local.path);
  if (!filePath.startsWith(req.rgSession.dir + path.sep)) return res.status(404).end();
  const type = IMAGE_TYPES[path.extname(filePath).toLowerCase()];
  if (!type) return res.status(415).end();
  const stable = typeof req.query.u === 'string' && req.query.u === file.remote.unique_id;
  // A link naming another file (a stale id: ids belong to one TDLib
  // client) gets nothing, rather than another picture the app would keep
  // under that name (1.1.13: other people's photos on a bot's messages).
  if (typeof req.query.u === 'string' && req.query.u && !stable) return res.status(404).end();
  res.set('Cache-Control', stable ? 'private, max-age=31536000' : 'no-store');
  res.type(type).sendFile(filePath);
});

app.use(function (req, res) {
  send(res, messagePage(res.locals.platform, 'Not found', 'Page not found.', '/', 'Home'), 404);
});

app.use(function (err, req, res, next) { // eslint-disable-line no-unused-vars
  const p = res.locals.platform || 'ios6';
  const xhr = req.get('x-requested-with') === 'XMLHttpRequest';
  if (err instanceof sessionsLib.ServerBusyError) {
    if (xhr) return res.status(503).end();
    return send(res, messagePage(p, 'Server busy',
      'This Retrogram server is full right now. Try again in a few minutes.', req.originalUrl), 503);
  }
  if (err instanceof sessionsLib.RateLimitError) {
    return send(res, messagePage(p, 'Slow down',
      'Too many sign-ins from your network. Try again in an hour.', '/tg'), 429);
  }
  console.error(err);
  if (xhr) return res.status(500).end();
  send(res, messagePage(p, 'Error', 'Something went wrong on the server.', '/', 'Home'), 500);
});

// ---- Plain HTTP: redirect to HTTPS (plus Let's Encrypt's check) ----------
// There's no landing page any more (1.0.0): iOS 5/6 open the HTTPS site
// directly; the README explains TLSFix / root certificates for phones that
// need them.

function sendCaCert(req, res) {
  const der = path.join(cfg.certDir, 'ca.der');
  // Private-CA mode only, for development; nothing links it.
  if (publicCert || !fs.existsSync(der)) return res.status(404).type('text/plain').send('Not available.');
  // This content type makes iOS Safari offer "Install Profile".
  res.type('application/x-x509-ca-cert').sendFile(der);
}

function httpApp() {
  const a = express();
  a.disable('x-powered-by');
  a.get('/ca.crt', sendCaCert);
  // Let's Encrypt's HTTP check (certbot --webroot -w data/acme): renewal
  // works while Retrogram keeps port 80 (1.0.0 deployment).
  a.use('/.well-known/acme-challenge', express.static(path.join(cfg.dataDir, 'acme', '.well-known', 'acme-challenge'), {
    dotfiles: 'deny', index: false, fallthrough: false
  }));
  a.use(function (req, res) {
    res.redirect(301, 'https://' + httpsHost(req) + req.originalUrl);
  });
  return a;
}

function httpsHost(req) {
  // Prefer TLS_HOST: the certificate is issued for that name, not for
  // whatever address the phone typed.
  const hostHeader = (req.headers.host || '').replace(/:\d+$/, '');
  const host = cfg.tlsHost || hostHeader || 'localhost';
  return cfg.port === 443 ? host : host + ':' + cfg.port;
}

// ---- Start ----------------------------------------------------------------

let initialTls;
try {
  initialTls = loadTls();
} catch (err) {
  console.error(err.message);
  process.exit(1);
}
const httpsServer = https.createServer(initialTls, app);
const httpServer = http.createServer(httpApp());

// Keep idle connections open longer than Safari does. Node closes them
// after 5 s by default; Safari then reuses a connection the server already
// closed. For page loads it silently retries, but an upload's body can't be
// sent twice: iOS reports "request body stream exhausted" or "could not
// establish a secure connection" (that broke profile photo uploads in 0.6.0).
[httpsServer, httpServer].forEach(function (server) {
  server.keepAliveTimeout = 120 * 1000;
  server.headersTimeout = 125 * 1000; // must be longer than keepAliveTimeout
});
// On HTTPS a whole request may take up to an hour: sending a big video from
// the phone (Node's default of 5 minutes cut uploads off). The plain HTTP
// redirect keeps the default.
httpsServer.requestTimeout = 60 * 60 * 1000;

// Pick up renewed certificates (e.g. certbot) without a restart.
fs.watchFile(certPath, { interval: 60 * 1000 }, function () {
  try {
    httpsServer.setSecureContext(loadTls());
    console.log('TLS certificate reloaded');
  } catch (err) {
    console.error('TLS reload failed:', err.message);
  }
});

httpsServer.listen(cfg.port, function () {
  console.log('Retrogram (HTTPS) on port ' + cfg.port +
    (publicCert ? ' [public certificate]' : ' [private CA]') +
    (cfg.tlsLegacy ? ' [TLS 1.0 legacy mode]' : '') +
    (gate ? ' [password protected]' : ' [open to everyone]'));
});
httpServer.listen(cfg.httpPort, function () {
  console.log('Redirect to HTTPS (HTTP) on port ' + cfg.httpPort);
});

let stopping = false;
async function shutdown() {
  if (stopping) return;
  stopping = true;
  console.log('Shutting down...');
  fs.unwatchFile(certPath);
  httpsServer.close();
  httpServer.close();
  await sessions.closeAll();
  process.exit(0);
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
