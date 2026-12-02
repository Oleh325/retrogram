'use strict';

// The menu: your profile (photo, name, @username, phone), Settings, the
// version, and Log out / Lock.
// Shown as a sidebar on the chat list (app.js slides it in), and as the
// /menu page without JavaScript.

const { html, csrfField, layout } = require('./html');
const { avatar } = require('./avatar');
const { VERSION } = require('../version');

// me: tg.me() (may be null right after login). gate: an instance password is set.
function menuBody(me, csrf, gate) {
  const name = me ? me.name : '';
  return html`
<div class="menu-profile">
${avatar(name, me ? me.accent : 5, me ? me.id : 0, 'large', me ? me.photo : null)}
<span class="menu-name">${name}</span>
${me && me.username ? html`<span class="menu-sub">@${me.username}</span>` : ''}
${me && me.phone ? html`<span class="menu-sub">+${me.phone}</span>` : ''}
</div>
<div class="menu-items">
<a href="/new/group" class="menu-item">New group</a>
<a href="/new/channel" class="menu-item">New channel</a>
<a href="/folders" class="menu-item">Folders</a>
<a href="/settings" class="menu-item">Settings</a>
<form method="post" action="/tg/logout" onsubmit="return confirm('Log out? Your session will be deleted from this server.');">
  ${csrfField(csrf)}
  <button type="submit" class="menu-item danger">Log out</button>
</form>
${gate ? html`<form method="post" action="/lock">
  ${csrfField(csrf)}
  <button type="submit" class="menu-item">Lock Retrogram</button>
</form>` : ''}
</div>
<div class="menu-version">Retrogram ${VERSION}</div>`;
}

// The off-canvas sidebar for the chat list page.
function sidebar(me, csrf, gate) {
  return html`<div id="sidebar-backdrop"></div><div id="sidebar"><div class="sidebar-inner" id="sidebar-inner">${menuBody(me, csrf, gate)}</div></div>`;
}

// The /menu page (no JavaScript).
function menuPage(platform, me, csrf, gate) {
  return layout({
    title: 'Menu',
    platform: platform,
    bodyClass: 'menu-page',
    back: { href: '/chats', label: 'Chats' },
    body: html`<div class="menu-standalone">${menuBody(me, csrf, gate)}</div>`
  });
}

// The ☰ button for the chat list header. Opens the sidebar (app.js), or the
// /menu page without JavaScript.
function menuButton() {
  return html`<a href="/menu" class="menu-button" id="menu-button" aria-label="Menu"><span class="burger"></span></a>`;
}

module.exports = { sidebar, menuPage, menuButton };
