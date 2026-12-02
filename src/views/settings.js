'use strict';

// Settings (from the menu), laid out like iOS 6's grouped tables:
//   /settings          your profile (tap to edit), Dark theme, Auto-download
//                      photos, Log out, version
//   /settings/profile  photo, name, bio, @username
// Switches are small forms (POST /settings/pref), so they work without
// JavaScript; the server answers with the page again (redirect).

const { html, csrfField, layout } = require('./html');
const { avatar, fileUrl } = require('./avatar');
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

<p class="group-title">Media</p>
<div class="group">
  ${toggle(csrf, 'photos', 'Auto-download media', prefs.autoPhotos)}
</div>
<p class="group-note">Like Telegram: photos, and videos, GIFs, video messages, voice messages, music and files up to Telegram's size limits (usually 10 MB for videos, 1 MB for others), load by themselves as they come into view; bigger ones wait for a tap. When off, everything waits for a tap, to save data. These settings are for this device.</p>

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

// opts: { me, bio, photos, error, saved, values (what was typed, after an error) }
//   photos: tg.myProfilePhotos(); tapping the avatar opens them in the viewer
//   (public/profile.js), "1 of N", swipe, hold for Save / Delete.
function profilePage(platform, csrf, opts) {
  const me = opts.me || {};
  const photos = (opts.photos || []).map(function (p, i) {
    return { id: String(p.id), full: fileUrl(p.full), pos: i + 1 };
  });
  const v = opts.values || { first: me.first, last: me.last, bio: opts.bio, username: me.editableUsername };
  return layout({
    title: 'Edit profile',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/settings', label: 'Settings' },
    scripts: ['/static/viewer.js', '/static/profile.js'],
    body: html`
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
${opts.saved ? html`<p class="group-message saved">${opts.saved}</p>` : ''}

<form method="post" action="/settings/photo" enctype="multipart/form-data" class="group photo-group" id="photo-form">
  ${csrfField(csrf)}
  <a href="${photos.length ? photos[0].full : '#'}" id="my-photos" class="my-photos" data-photos="${JSON.stringify(photos)}">${avatar(me.name, me.accent, me.id, 'large', me.photo)}</a>
  ${photos.length > 1 ? html`<span class="photo-count">${photos.length} photos · tap to see them</span>` : ''}
  <label class="photo-pick">Choose a new photo
    <input type="file" name="photo" accept="image/*" id="photo-input" onchange="if (this.value) this.form.submit();">
  </label>
  <noscript><button type="submit" class="button secondary photo-submit">Upload photo</button></noscript>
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

// The crop page ("Move and Scale"): the upright photo's preview (w x h
// pixels) under a square frame. Without JavaScript the middle square is used.
function cropPage(platform, csrf, base, w, h) {
  const size = Math.min(w, h);
  return layout({
    title: 'Move and scale',
    platform: platform,
    bodyClass: 'crop-page',
    back: { href: '/settings/profile', label: 'Cancel' },
    scripts: ['/static/profile.js'],
    body: html`
<div class="crop" id="crop" data-w="${w}" data-h="${h}">
  <img src="/settings/photo/preview/${base}" id="crop-img" alt="">
  <div class="crop-frame" id="crop-frame"></div>
</div>
<p class="crop-hint" id="crop-hint">Move and pinch the photo to fit the square.</p>
<form method="post" action="/settings/photo/crop" id="crop-form" class="crop-actions">
  ${csrfField(csrf)}
  <input type="hidden" name="f" value="${base}">
  <input type="hidden" name="x" id="crop-x" value="${Math.round((w - size) / 2)}">
  <input type="hidden" name="y" id="crop-y" value="${Math.round((h - size) / 2)}">
  <input type="hidden" name="size" id="crop-size" value="${size}">
  <button type="submit" class="button">Choose</button>
</form>`
  });
}

module.exports = { settingsPage, profilePage, cropPage };
