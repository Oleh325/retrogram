'use strict';

// New group and New channel (from the menu), styled like Settings. Plain
// forms: they work without JavaScript. The contact list for a new group is
// checkboxes (shown as iOS checkmarks); /static/filter.js adds a filter box.

const { html, csrfField, layout } = require('./html');
const { avatar } = require('./avatar');

// contacts: tg.contacts(); opts: { error, title, picked: [ids] }
function newGroupPage(platform, csrf, contacts, opts) {
  opts = opts || {};
  const picked = opts.picked || [];
  const rows = contacts.map(function (c) {
    return html`<label class="item contact" data-name="${c.name.toLowerCase()}">
  <input type="checkbox" name="members" value="${c.id}"${picked.indexOf(c.id) !== -1 ? ' checked' : ''}>
  ${avatar(c.name, c.accent, c.id, 'small', c.photo)}
  <span class="contact-name">${c.name}</span>
  <span class="check"></span>
</label>`;
  });
  return layout({
    title: 'New group',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/chats', label: 'Chats' },
    scripts: ['/static/filter.js'],
    body: html`
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
<form method="post" action="/new/group">
  ${csrfField(csrf)}
  <p class="group-title">Group name</p>
  <div class="group fields">
    <input type="text" name="title" value="${opts.title || ''}" placeholder="Group name" maxlength="128">
  </div>
  <div class="actions top-actions"><button type="submit" class="button">Create group</button></div>
  ${contacts.length ? html`<p class="group-note">Pick members below, or create the group alone and add people later.</p>` : ''}
  <p class="group-title">Members<span class="picked-count" id="picked-count"></span></p>
  ${contacts.length ? html`
  <div class="group fields filter-box" style="display:none"><input type="search" id="contact-filter" placeholder="Search contacts" autocomplete="off" autocorrect="off" autocapitalize="off"></div>
  <div class="group contacts picker"><div class="picker-scroll" id="contacts">${rows}</div></div>` : html`
  <p class="group-note">You have no contacts yet. You can still create the group and invite people with a link later.</p>`}
</form>`
  });
}

// opts: { error, title, description }
function newChannelPage(platform, csrf, opts) {
  opts = opts || {};
  return layout({
    title: 'New channel',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/chats', label: 'Chats' },
    body: html`
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
<form method="post" action="/new/channel">
  ${csrfField(csrf)}
  <p class="group-title">Channel name</p>
  <div class="group fields">
    <input type="text" name="title" value="${opts.title || ''}" placeholder="Channel name" maxlength="128">
  </div>
  <p class="group-title">Description</p>
  <div class="group fields">
    <textarea name="description" rows="3" placeholder="What's the channel about? (optional)" maxlength="255">${opts.description || ''}</textarea>
  </div>
  <p class="group-note">Channels are for broadcasting to many people: only you (and admins you add) can post.</p>
  <div class="actions"><button type="submit" class="button">Create channel</button></div>
</form>`
  });
}

module.exports = { newGroupPage, newChannelPage };
