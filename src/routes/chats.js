'use strict';

const tr = require('../lang').t;
const { chatsPage, chatListItems, chatRows } = require('../views/chats');
const { foldersPage, folderEditPage, folderDeletePage } = require('../views/folders');
const { emojiImage } = require('../emoji');
const { searchResults, messageRows, searchPage } = require('../views/search');
const { CHATS_FIRST, CHATS_MAX, CHATS_PRELOAD, LIST_COOKIE, SEARCH_CHATS, SEARCH_MESSAGES, app, chatForAction, chatListOf, currentClient, describeError, failAction, gate, isXhr, parseId, readyClient, send } = require('./common');
const { apiReactions } = require('../api');
const { isTag } = require('../tgutil');
const CHATS_MORE = 20;     // per batch when scrolling (small: quick to send and add)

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
  if (!mid || !emoji || (emoji.length > 16 && !/^custom:\d{1,20}$/.test(emoji))) return failAction(req, res, tr('Not a reaction.'));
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

app.get('/search', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return isXhr(req) ? res.status(409).end() : res.redirect(303, '/tg');
  const query = String(req.query.q || '').replace(/^\s+|\s+$/g, '').slice(0, 100);
  const offset = String(req.query.offset || '');
  if (!query) return isXhr(req) ? send(res, '') : res.redirect(303, '/chats');
  // 1.22.0: scope=public: public channels' posts with the hashtag.
  const scope = req.query.scope === 'public' && isTag(query) ? 'public' : 'all';
  let found = { messages: [], nextOffset: '' };
  try {
    found = scope === 'public' ? await tg.searchPublicTag(query, offset, SEARCH_MESSAGES)
      : await tg.searchMessages(query, offset, SEARCH_MESSAGES);
  } catch (err) {
    console.error('[search] search failed:', err.message || err);
  }
  const getChat = function (id) { return tg.getChat(id); };
  if (offset) {
    // "More results": just the next message rows.
    return send(res, messageRows(found, query, tg, getChat, scope).__raw);
  }
  const chats = scope === 'public' ? [] : await tg.searchChats(query, SEARCH_CHATS);
  const results = searchResults(query, chats, found, tg, getChat, scope);
  if (isXhr(req)) return send(res, results.__raw);
  send(res, searchPage(res.locals.platform, query, results));
});
