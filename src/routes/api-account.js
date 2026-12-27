'use strict';

const fs = require('fs');
const path = require('path');
const QRCode = require('qrcode');
const tr = require('../lang').t;
const apiFileUrl = require('../views/avatar').fileUrl;
const APP_VERSION = require('../version').VERSION;
const { CHATS_FIRST, CHATS_MAX, CHATS_PRELOAD, CHAT_LIMIT, FRIENDLY_ERRORS, cfg, SEARCH_CHATS, SEARCH_MESSAGES, WAIT_PHONE, apiChatAnswer, apiChatFor, app, chatListOf, codeVia, currentClient, describeError, idList, parseId, readyClient, receiveSquarePhoto, sessions } = require('./common');
const { apiChat, apiSearchChat, searchSnippet, wellFormed, withCustomEmoji } = require('../api');
const { emojiRanges } = require('../emoji');
const { isTag } = require('../tgutil');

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
    // 1.20.0: emoji = the name's custom emoji ranges, when it has any
    folders: tg.getFolders().map(function (f) {
      const custom = (f.entities || []).some(function (e) { return e.type && e.type._ === 'textEntityTypeCustomEmoji'; });
      return { id: f.id, name: f.name, unread: tg.unreadChatCount('folder:' + f.id),
        emoji: custom ? withCustomEmoji(emojiRanges(f.name), { text: f.name, entities: f.entities }, tg) : undefined };
    }),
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
    // (1.16.1: unread and unmuted, like Telegram's experimental option;
    // 1.20.1: a muted one too while it has an unread mention or reaction
    // to us)
    else if ((((tg.listCounts(c).unread || 0) > 0 || c.is_marked_as_unread) && !tg.isMuted(c)) ||
      tg.listCounts(c).mentions > 0 || tg.listCounts(c).reactions > 0) unread.push(c);
    else rest.push(c);
  });
  return pinned.concat(unread, rest).slice(0, n);
}

// A crash report from the app (app 0.1.1), sent when the user agrees:
// the app version and the call stack (code addresses), printed to the log
// to debug the app. One a minute per session, 8 KB at most.
const crashReports = new Map(); // session key -> last time
app.set('json replacer', function (key, value) {
  return typeof value === 'string' ? wellFormed(value) : value;
});

// messages in all chats (30 a page; next = the offset of more).
// 1.22.0: scope=public with a hashtag / cashtag: public channels' posts
// with it (no chats).
app.get('/api/v1/search', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const query = String(req.query.q || '').replace(/^\s+|\s+$/g, '').slice(0, 100);
  const offset = String(req.query.offset || '');
  if (!query) return res.json({ chats: [], messages: [], next: '' });
  const pub = req.query.scope === 'public' && isTag(query);
  // Both at once (searchChatsOnServer and searchMessages can each take a
  // while). A failed message search is an error, not "no results".
  let failed = false;
  const both = await Promise.all([
    (pub ? tg.searchPublicTag(query, offset, SEARCH_MESSAGES) : tg.searchMessages(query, offset, SEARCH_MESSAGES)).catch(function (err) {
      console.error('[search] message search failed:', err.message || err);
      failed = true;
      return { messages: [], nextOffset: '' };
    }),
    offset || pub ? Promise.resolve([]) : tg.searchChats(query, SEARCH_CHATS)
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

// The recent searches' chats as search shows them now (?ids=, at most
// 20; chats this session doesn't know are left out).
app.get('/api/v1/search/recent', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const ids = idList(req.query.ids).slice(0, 20);
  res.json({ chats: ids.map(function (id) { return tg.getChat(id); }).filter(Boolean).map(function (c) { return apiSearchChat(tg, c); }) });
});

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

// 1.21.0: any Telegram link (t.me, telegram.me, tg://), read by TDLib:
// a chat as a list row (+ msg), { invite }, { set } or { url }.
app.get('/api/v1/link', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  const url = String(req.query.url || '').trim();
  if (!url || url.length > 2048) return res.status(404).json({ error: 'missing', message: tr('This link doesn\'t work.') });
  const target = await tg.linkTarget(url);
  if (!target) return res.status(404).json({ error: 'missing', message: tr('This link doesn\'t work.') });
  if (!target.chat) return res.json(target);
  const row = apiChat(tg, target.chat);
  if (target.msg) row.msg = target.msg;
  res.json(row);
});

// Joining through an invite link GET /api/v1/link showed: the chat as a
// list row, or { requested } (the group takes requests).
app.post('/api/v1/link/join', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  try {
    const chat = await tg.joinByInvite(String(req.body.link || ''));
    res.json(chat ? apiChat(tg, chat) : { requested: true });
  } catch (err) {
    res.status(400).json({ error: 'telegram', message: describeError(err) });
  }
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
  console.log('[app crash report]\n' + text + '\n[end of report]');   // check-server: ok (the app's call stack, sent by the user's choice)
  res.json({ ok: true });
});

// 1.22.2: the app's performance log (Settings > Experimental), sent by the
// user's choice: stage names and times, nothing about chats. Kept as a file
// in data/perf/ (the newest 20) for the developer; one a minute per
// session, 30 an hour in all (shared with crash reports' clock).
const perfReports = new Map(); // session key -> last time
app.post('/api/v1/perf', function (req, res) {
  const last = perfReports.get(req.rgSession.key) || 0;
  while (crashTimes.length && Date.now() - crashTimes[0] > 3600 * 1000) crashTimes.shift();
  if (Date.now() - last < 60000 || crashTimes.length >= 30) return res.status(429).json({ error: 'later', message: tr('Try again in a minute.') });
  crashTimes.push(Date.now());
  perfReports.set(req.rgSession.key, Date.now());
  if (perfReports.size > 500) perfReports.forEach(function (t, k) { if (Date.now() - t > 60000) perfReports.delete(k); });
  const text = String(req.body.report || '').slice(0, 60000).replace(/[^\x20-\x7e\n]/g, '?');
  const dir = path.join(cfg.dataDir, 'perf');
  fs.mkdir(dir, { recursive: true }, function (err) {
    if (err) return res.status(500).json({ error: 'failed', message: tr('Couldn\u2019t send it.') });
    const name = new Date().toISOString().replace(/[:.]/g, '-') + '.txt';
    fs.writeFile(path.join(dir, name), text, function (err2) {
      if (err2) return res.status(500).json({ error: 'failed', message: tr('Couldn\u2019t send it.') });
      fs.readdir(dir, function (err3, names) {
        if (!err3) names.filter(function (n) { return /\.txt$/.test(n); }).sort().slice(0, -20).forEach(function (n) { fs.unlink(path.join(dir, n), function () {}); });
      });
      console.log('[perf] an app performance log was saved in data/perf/');
      res.json({ ok: true });
    });
  });
});
