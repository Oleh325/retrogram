'use strict';

const tr = require('../lang').t;
const { pollData, pollPage, newPollPage, readNewPoll } = require('../views/poll');
const apiFileUrl = require('../views/avatar').fileUrl;
const { UserError } = require('../telegram');
const { apiChatAnswer, app, chatForAction, chatNotFound, describeError, failAction, isXhr, parseId, readyClient, send, sendOnce, threadOf } = require('./common');
const { isChannelChat } = require('../api');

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
