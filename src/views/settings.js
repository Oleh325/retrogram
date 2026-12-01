'use strict';

// Settings (from the menu), laid out like iOS 6's grouped tables:
//   /settings          your profile (tap to edit), Dark theme, Auto-download
//                      photos, Log out, version
//   /settings/profile  photo, name, bio, @username
// Switches are small forms (POST /settings/pref), so they work without
// JavaScript; the server answers with the page again (redirect).

const { html, csrfField, layout } = require('./html');
const { avatar } = require('./avatar');
const { VERSION } = require('../version');

function toggle(csrf, name, label, on, note) {
  return html`<form method="post" action="/settings/pref" class="item switch-row">
  ${csrfField(csrf)}
  <input type="hidden" name="name" value="${name}">
  <input type="hidden" name="on" value="${on ? '0' : '1'}">
  <span class="item-label">${label}</span>
  <button type="submit" class="switch${on ? ' on' : ''}" aria-label="${label}: ${on ? 'on' : 'off'}"><span>${on ? 'ON' : 'OFF'}</span></button>
</form>${note ? html`<p class="group-note">${note}</p>` : ''}`;
}

// me: tg.me(); prefs: { dark, autoPhotos }; gate: instance password set
function settingsPage(platform, csrf, me, prefs, gate) {
  me = me || {};
  return layout({
    title: 'Settings',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/chats', label: 'Chats' },
    body: html`
<div class="group">
  <a href="/settings/profile" class="item profile-item">
    ${avatar(me.name, me.accent, me.id, 'large', me.photo)}
    <span class="profile-text"><span class="profile-name">${me.name || ''}</span>
    ${me.username ? html`<span class="profile-sub">@${me.username}</span>` : ''}
    ${me.phone ? html`<span class="profile-sub">+${me.phone}</span>` : ''}</span>
    <span class="chevron-right"></span>
  </a>
</div>

<p class="group-title">Appearance</p>
<div class="group">
  ${toggle(csrf, 'theme', 'Dark theme', prefs.dark)}
</div>

<p class="group-title">Photos</p>
<div class="group">
  ${toggle(csrf, 'photos', 'Auto-download photos', prefs.autoPhotos)}
</div>
<p class="group-note">When off, photos load when you tap them, to save data. These settings are for this device.</p>

<div class="group">
  <form method="post" action="/tg/logout" class="item" onsubmit="return confirm('Log out? Your session will be deleted from this server.');">
    ${csrfField(csrf)}
    <button type="submit" class="item-button danger">Log out</button>
  </form>
  ${gate ? html`<form method="post" action="/lock" class="item">
    ${csrfField(csrf)}
    <button type="submit" class="item-button">Lock Retrogram</button>
  </form>` : ''}
</div>
<p class="group-note center">Retrogram ${VERSION}</p>`
  });
}

// opts: { me, bio, error, saved, values (what was typed, after an error) }
function profilePage(platform, csrf, opts) {
  const me = opts.me || {};
  const v = opts.values || { first: me.first, last: me.last, bio: opts.bio, username: me.editableUsername };
  return layout({
    title: 'Edit profile',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/settings', label: 'Settings' },
    body: html`
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
${opts.saved ? html`<p class="group-message saved">${opts.saved}</p>` : ''}

<form method="post" action="/settings/photo" enctype="multipart/form-data" class="group photo-group" id="photo-form">
  ${csrfField(csrf)}
  ${avatar(me.name, me.accent, me.id, 'large', me.photo)}
  <label class="photo-pick">Choose a new photo
    <input type="file" name="photo" accept="image/*" id="photo-input" onchange="if (this.value) this.form.submit();">
  </label>
  <button type="submit" class="button secondary photo-submit">Upload photo</button>
</form>

<form method="post" action="/settings/profile">
  ${csrfField(csrf)}
  <p class="group-title">Name</p>
  <div class="group fields">
    <input type="text" name="first" value="${v.first || ''}" placeholder="First name (required)" maxlength="64">
    <input type="text" name="last" value="${v.last || ''}" placeholder="Last name" maxlength="64">
  </div>
  <p class="group-title">Bio</p>
  <div class="group fields">
    <textarea name="bio" rows="3" placeholder="A few words about you" maxlength="${me.bioMax || 70}">${v.bio || ''}</textarea>
  </div>
  <p class="group-note">Up to ${me.bioMax || 70} characters.</p>
  <p class="group-title">Username</p>
  <div class="group fields username">
    <span class="at">@</span><input type="text" name="username" value="${v.username || ''}" placeholder="username" maxlength="32" autocorrect="off" autocapitalize="off" autocomplete="off">
  </div>
  <p class="group-note">People can find you by it and write to you without your phone number. 5–32 characters: a–z, 0–9 and underscores.</p>
  <div class="actions"><button type="submit" class="button">Save</button></div>
</form>`
  });
}

module.exports = { settingsPage, profilePage };
