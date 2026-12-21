'use strict';

const tr = require('../lang').t;
const { pollData } = require('../views/poll');
const apiFileUrl = require('../views/avatar').fileUrl;
const { emojiUrl } = require('../emoji');
const { apiChatFor, app, chatForAction, describeError, failAction, idList, parseId } = require('./common');
const { formatOf, quoteLine } = require('../api');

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
