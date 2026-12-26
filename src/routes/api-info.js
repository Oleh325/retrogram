'use strict';

const tr = require('../lang').t;
const profileViews = require('../views/profile');
const apiFileUrl = require('../views/avatar').fileUrl;
const { UserError } = require('../telegram');
const { emojiUrl } = require('../emoji');
const { apiChatFor, apiTopics, app, describeError, idList, parseId, readyClient } = require('./common');
const { apiChat, apiMessage, customEmojiUrl } = require('../api');

// 1.22.1: Telegram's regular reactions, in its order ({ reactions: [{
// emoji, pic }] }), which the app keeps for good: its menu has them all
// also offline.
app.get('/api/v1/reactions/default', async function (req, res) {
  const tg = await readyClient(req);
  if (!tg) return res.status(401).json({ error: 'login', message: tr('Log in first.') });
  res.set('Cache-Control', 'no-store');
  res.json({ reactions: tg.reactionChoices().map(function (e) { return { emoji: e, pic: emojiUrl(e) }; }) });
});

// The emoji a message may get as a reaction: { reactions: [{ emoji, pic }] }.
app.get('/api/v1/chat/:id/msg/:mid/reactions', async function (req, res) {
  const c = await apiChatFor(req, res);
  if (!c) return;
  const mid = parseId(req.params.mid);
  if (!mid) return res.status(404).json({ error: 'missing', message: tr('No such message.') });
  const to = await c.tg.reactTarget(c.chat.id, mid);   // (1.17.0)
  const list = await c.tg.availableReactions(to.chatId, to.msgId).catch(function () { return []; });
  // 1.20.1: custom emoji ones after them ({ emoji: 'custom:<id>', pic,
  // custom }), and anyCustom: the grid may offer the account's packs.
  const more = c.tg.availableCustom(to.chatId);
  res.json({
    reactions: list.map(function (e) { return { emoji: e, pic: emojiUrl(e) }; }).concat(more.custom.map(function (id) {
      return { emoji: 'custom:' + id, custom: id, pic: customEmojiUrl(id, false, 64) };
    })),
    anyCustom: more.any
  });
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
