'use strict';

// "Forward to...": pick a chat. Each row is a small form, so it works
// without JavaScript; the server forwards and opens the chosen chat.

const { html, csrfField, layout } = require('./html');
const { avatar, savedMessagesAvatar, chatPhoto } = require('./avatar');

// fromChatId, messageIds: what to forward. peers: the session's client.
function forwardPage(platform, csrf, fromChatId, messageIds, chats, peers) {
  const rows = chats.map(function (chat) {
    const saved = peers.isSavedMessages(chat);
    return html`<li class="chat"><form method="post" action="/forward">
${csrfField(csrf)}
<input type="hidden" name="from" value="${fromChatId}">
<input type="hidden" name="ids" value="${messageIds.join(',')}">
<input type="hidden" name="to" value="${chat.id}">
<button type="submit" class="pick">
${saved ? savedMessagesAvatar() : avatar(chat.title, chat.accent_color_id, chat.id, '', chatPhoto(chat))}
<span class="row-body"><span class="row-top"><span class="title">${saved ? 'Saved Messages' : (chat.title || 'Deleted account')}</span></span></span>
</button>
</form></li>`;
  });
  return layout({
    title: 'Forward to...',
    platform: platform,
    bodyClass: 'list-page',
    back: { href: '/chat/' + fromChatId + '#bottom', label: 'Cancel' },
    body: html`<ul class="list chats forward-list">${rows}</ul>`
  });
}

module.exports = { forwardPage };
