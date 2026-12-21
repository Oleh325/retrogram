'use strict';

const tr = require('../lang').t;
const apiFileUrl = require('../views/avatar').fileUrl;
const { emojiUrl } = require('../emoji');
const { apiChatFor, app, describeError, failAction, parseId, receiveSquarePhoto } = require('./common');
const { apiChat, apiMember, apiMessage } = require('../api');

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
