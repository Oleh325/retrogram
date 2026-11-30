'use strict';

// One chat: messages (oldest at the top), an "Older messages" button, and
// the send form.
//   iOS 3: everything in normal page flow (no fixed bars, no inner scrolling);
//          the header's "Latest" button jumps to the bottom.
//   iOS 6: the send form is fixed to the bottom of the screen, with a round
//          "jump to latest" button above it (CSS under .ios6).
// With JavaScript (public/app.js), older messages are added to the top of
// the same list, and sending doesn't reload the page. Without it, the links
// and the form still work with full page loads.

const { html, raw, esc, csrfField, layout } = require('./html');
const { contentText, serviceText } = require('./content');
const { timeOfDay, dayLabel, dayKey } = require('./time');

function multiline(text) {
  return raw(esc(text).replace(/\r?\n/g, '<br>'));
}

// Groups show sender names; private chats and channels don't need them.
function showsSenders(chat) {
  const t = chat.type ? chat.type._ : '';
  return t === 'chatTypeBasicGroup' || (t === 'chatTypeSupergroup' && !chat.type.is_channel);
}

function sendingLabel(m) {
  if (!m.sending_state) return '';
  return m.sending_state._ === 'messageSendingStateFailed' ? 'not sent' : 'sending...';
}

function messageItem(m, nameOf, withSender) {
  const who = nameOf(m);
  const service = serviceText(m.content, who);
  if (service !== null) return html`<li class="service">${service}</li>`;

  const meta = [timeOfDay(m.date), m.edit_date ? 'edited' : '', sendingLabel(m)]
    .filter(Boolean).join(' · ');
  return html`<li class="msg ${m.is_outgoing ? 'out' : 'in'}${m.sending_state ? ' pending' : ''}">
${withSender && !m.is_outgoing ? html`<span class="from">${who}</span>` : ''}
${m.forward_info ? html`<span class="fwd">Forwarded</span>` : ''}
<span class="text">${multiline(contentText(m.content))}</span>
<span class="meta">${meta}</span>
</li>`;
}

// Just the message list markup: used in the page and by the poller.
// nameOf(message) returns the sender's display name.
function messageItems(chat, messages, nameOf) {
  if (!messages.length) return html`<li class="empty">No messages here yet.</li>`;
  const withSender = showsSenders(chat);
  const parts = [];
  let lastDay = null;
  messages.forEach(function (m) {
    const day = dayKey(m.date);
    if (day !== lastDay) {
      parts.push(html`<li class="day" data-day="${day}">${dayLabel(m.date)}</li>`);
      lastDay = day;
    }
    parts.push(messageItem(m, nameOf, withSender));
  });
  return html`${parts}`;
}

// opts: { platform, csrf, chat, messages, nameOf, version, olderId, isLatest, error, draft }
//   olderId: id of the oldest message shown, if there may be older ones
//   isLatest: showing the newest messages (live updates, sticks to the bottom)
function chatPage(opts) {
  const chat = opts.chat;
  const oldest = opts.messages.length ? opts.messages[0].id : '';
  const live = opts.isLatest
    ? html`id="live" data-poll="/chat/${chat.id}/messages" data-version="${opts.version}" data-stick="1" data-oldest="${oldest}"`
    : '';
  return layout({
    title: chat.title || 'Deleted account',
    platform: opts.platform,
    back: { href: '/chats', label: 'Chats' },
    action: { href: opts.isLatest ? '#bottom' : '/chat/' + chat.id + '#bottom', label: 'Latest', id: 'latest' },
    scripts: opts.isLatest ? ['/static/app.js'] : [],
    body: html`
${opts.olderId ? html`<p class="more" id="older-wrap"><a href="/chat/${chat.id}?before=${opts.olderId}" id="older" class="button secondary">Older messages</a></p>` : ''}
<ul class="messages" ${live}>${messageItems(chat, opts.messages, opts.nameOf)}</ul>
${opts.isLatest ? '' : html`<p class="more"><a href="/chat/${chat.id}#bottom" class="button secondary">Latest messages</a></p>`}
<div class="compose-spacer"></div>
${opts.isLatest ? html`<a href="#bottom" id="jump" class="jump">&#8595;</a>` : ''}
<form method="post" action="/chat/${chat.id}/send" class="compose" id="compose">
  ${csrfField(opts.csrf)}
  <p class="error" id="send-error"${opts.error ? '' : html` style="display:none"`}>${opts.error || ''}</p>
  <div class="row">
    <input type="text" name="text" id="compose-text" class="text-input" maxlength="4096" autocomplete="off" placeholder="Message" value="${opts.draft || ''}">
    <input type="submit" class="button send" id="send" value="Send">
  </div>
</form>
<a name="bottom" id="bottom"></a>`
  });
}

module.exports = { chatPage, messageItems };
