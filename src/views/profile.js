'use strict';

// Chat info pages (0.9.1), styled like Settings (iOS 6 grouped tables):
//   /chat/:id/info         a user's or group's / channel's profile: picture,
//                          name, status, phone / username / bio or
//                          description / link, notifications, contact,
//                          sharing, shared media, members, block
//   /chat/:id/info/<type>  shared photos (grid, viewer), voice messages,
//                          files or links, newest first, with "More"
//   /chat/:id/info/contact edit (or add) a contact
//   /chat/:id/info/share   pick a chat to share the contact / link with
// All plain forms and links: they work without JavaScript.

const { html, csrfField, layout } = require('./html');
const { avatar, savedMessagesAvatar, chatPhoto, fileUrl } = require('./avatar');
const { mediaFile, duration, fileSize, imageFileUrl } = require('./media');
const { dayLabel, timeOfDay } = require('./time');
const icons = require('./icons');

const TYPES = {
  photos: 'Photos and videos',
  voice: 'Voice messages',
  files: 'Files',
  links: 'Links'
};

function row(href, label, value, extra) {
  return html`<a href="${href}" class="item"${extra || ''}><span class="item-label">${label}</span>${value ? html`<span class="item-value">${value}</span>` : ''}<span class="chevron-right"></span></a>`;
}

function infoRow(label, value, href) {
  return href
    ? html`<a href="${href}" class="item info-row"><span class="info-label">${label}</span><span class="info-value">${value}</span></a>`
    : html`<div class="item info-row"><span class="info-label">${label}</span><span class="info-value">${value}</span></div>`;
}

// A form that's a single button row (notifications, block...).
function buttonForm(action, csrf, fields, label, cls) {
  return html`<form method="post" action="${action}" class="item button-row">
  ${csrfField(csrf)}
  ${Object.keys(fields).map(function (k) { return html`<input type="hidden" name="${k}" value="${fields[k]}">`; })}
  <button type="submit" class="row-button${cls ? ' ' + cls : ''}">${label}</button>
</form>`;
}

// The on/off switch for notifications, like Settings.
function muteSwitch(chat, csrf, muted) {
  return html`<form method="post" action="/chat/${chat.id}/info/mute" class="item switch-row">
  ${csrfField(csrf)}
  <input type="hidden" name="mute" value="${muted ? '0' : '1'}">
  <span class="item-label">Notifications</span>
  <button type="submit" class="switch${muted ? '' : ' on'}" aria-label="Notifications: ${muted ? 'off' : 'on'}"><span>${muted ? 'OFF' : 'ON'}</span></button>
</form>`;
}

// The query that keeps "where we came from" on the info subpages.
function backQuery(back) {
  return back ? '?back=' + encodeURIComponent(back) : '';
}

// opts: { platform, csrf, chat, peers, info (tg.profile), status, muted,
//         saved (Saved Messages), message, error, back (where it was opened
//         from: Back goes there, else to the chat) }
function infoPage(opts) {
  const chat = opts.chat;
  const info = opts.info;
  const base = '/chat/' + chat.id + '/info';
  const bq = backQuery(opts.back);
  const title = opts.saved ? 'Saved Messages' : (chat.title || 'Deleted account');
  const user = info.kind === 'user';
  const link = info.username ? 'https://t.me/' + info.username : info.inviteLink;

  const details = [];
  if (user && info.phone) details.push(infoRow('mobile', '+' + info.phone, 'tel:+' + info.phone));
  if (info.username) details.push(infoRow('username', '@' + info.username));
  if (user && info.bio) details.push(infoRow('bio', info.bio));
  if (!user && info.description) details.push(infoRow('description', info.description));
  if (!user && link) details.push(infoRow('link', link.replace(/^https:\/\//, ''), link));

  // 1.4.0: Search messages right under it.
  const actions = [row('/chat/' + chat.id + '#bottom', user ? 'Send message' : 'Open chat'), row('/chat/' + chat.id + '/search', 'Search messages')];
  // 1.9.0: a poll, where one may be sent (groups, channels, bots, Saved Messages).
  if (opts.polls) actions.push(row('/chat/' + chat.id + '/poll', 'Create a poll'));
  if (!opts.saved) actions.push(muteSwitch(chat, opts.csrf, opts.muted));
  if (user && !info.self && !info.deleted && !info.isBot) {
    actions.push(row(base + '/contact' + bq, info.isContact ? 'Edit contact' : 'Add to contacts'));
  }
  if ((user && !info.deleted && !info.self) || (!user && link)) {
    actions.push(row(base + '/share', user ? 'Share contact' : 'Share link'));
  }

  const media = Object.keys(TYPES).map(function (t) { return row(base + '/' + t + bq, TYPES[t]); });
  // 1.9.2: the groups and channels shared with them, after Links.
  if (user && info.common > 0) media.push(row(base + '/common' + bq, 'Groups', String(info.common)));

  const members = !user && info.memberList.length ? html`
<p class="group-title">${info.members ? info.members + ' members' : 'Members'}</p>
<div class="group members">${info.memberList.map(function (m) {
    return html`<a href="/user/${m.id}/info?back=${encodeURIComponent(base)}" class="item member">
  ${avatar(m.name, m.accent, m.id, 'small', m.photo)}
  <span class="member-name">${m.name}</span>
  <span class="member-status${m.status === 'online' ? ' online' : ''}">${m.role ? m.role + (m.status ? ' · ' : '') : ''}${m.status}</span>
</a>`;
  })}</div>` : '';

  const danger = user && !info.self && !info.deleted
    ? html`<div class="group">${buttonForm(base + '/block', opts.csrf, { on: info.blocked ? '0' : '1' },
      info.blocked ? 'Unblock' : (info.isBot ? 'Stop and block bot' : 'Block user'), info.blocked ? '' : 'danger')}</div>
${info.isContact ? html`<div class="group">${buttonForm(base + '/contact/delete', opts.csrf, {}, 'Delete contact', 'danger')}</div>` : ''}`
    : '';

  return layout({
    title: user ? 'Info' : info.kind === 'channel' ? 'Channel info' : 'Group info',
    platform: opts.platform,
    bodyClass: 'settings-page info-page',
    back: { href: opts.back ? opts.back + (/\/info$/.test(opts.back) ? '' : '#bottom') : '/chat/' + chat.id + '#bottom', label: 'Back' },
    body: html`
${opts.message ? html`<p class="group-message saved">${opts.message}</p>` : ''}
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
<div class="profile-head">
  ${opts.saved ? savedMessagesAvatar('large') : avatar(chat.title, chat.accent_color_id, chat.id, 'large', chatPhoto(chat))}
  <span class="profile-name">${title}</span>
  ${opts.status ? html`<span class="profile-status${opts.status === 'online' ? ' online' : ''}">${opts.status}</span>` : ''}
  ${info.blocked ? html`<span class="profile-status">blocked</span>` : ''}
</div>
${details.length ? html`<div class="group">${details}</div>` : ''}
<div class="group">${actions}</div>
<p class="group-title">Shared media</p>
<div class="group">${media}</div>
${members}
${danger}`
  });
}

// The smallest photo size at least `min` px wide (for grid tiles).
function smallPhoto(content, min) {
  const sizes = ((content.photo && content.photo.sizes) || []).slice().sort(function (a, b) { return a.width - b.width; });
  return sizes.find(function (s) { return s.width >= min; }) || sizes[sizes.length - 1];
}

function bigPhoto(content) {
  const sizes = ((content.photo && content.photo.sizes) || []).slice().sort(function (a, b) { return a.width - b.width; });
  return sizes[sizes.length - 1];
}

// http(s) links in a message (its text or caption): [{ url, label }].
function linksOf(m) {
  const ft = m.content.text || m.content.caption;
  if (!ft || !ft.text) return [];
  const out = [];
  (ft.entities || []).forEach(function (e) {
    let url = '';
    if (e.type._ === 'textEntityTypeUrl') url = ft.text.substr(e.offset, e.length);
    if (e.type._ === 'textEntityTypeTextUrl') url = e.type.url;
    url = String(url || '').trim();
    if (!url) return;
    // Only web links: other schemes (javascript:, tg:...) are left out.
    if (/^[a-z][a-z0-9+.-]*:/i.test(url) && !/^https?:\/\//i.test(url)) return;
    if (!/^https?:\/\//i.test(url)) url = 'http://' + url;
    if (!/^https?:\/\/[^\s<>"]+$/i.test(url)) return;
    if (out.some(function (x) { return x.url === url; })) return;
    out.push({ url: url, label: url.replace(/^https?:\/\/(www\.)?/i, '').replace(/\/$/, '') });
  });
  return out;
}

function snippet(m) {
  const ft = m.content.text || m.content.caption;
  const s = ft && ft.text ? ft.text.replace(/\s+/g, ' ').trim() : '';
  return s.length > 80 ? s.slice(0, 79) + '…' : s;
}

// Shared media items (without their container), for the page and for the
// next batches (app: info.js asks for them while scrolling).
// peers: the session's client (sender names).
function mediaItems(chat, type, messages, peers) {
  const from = function (m) {
    return peers ? peers.senderName(m) : '';
  };
  if (type === 'photos') {
    // Photos and videos: a grid of thumbnails. A photo opens the viewer
    // (info.js), a video plays; without JavaScript the full photo / the
    // video's "Preparing" page.
    return html`${messages.map(function (m) {
      if (m.content._ === 'messageVideo') {
        const info = mediaFile(m.content);
        if (!info) return '';
        const mini = info.mini;
        const thumb = fileUrl(info.thumb);
        const style = (thumb ? 'background-image:url(' + thumb + ')' + (mini ? ',' : '') : (mini ? 'background-image:' : '')) +
          (mini ? 'url(data:image/jpeg;base64,' + mini.data + ')' : '');
        return html`<a class="shared-photo video" href="/media/${chat.id}/${m.id}?page=1" data-media="/media/${chat.id}/${m.id}" data-msg="${m.id}" style="${style}"><span class="shared-badge">${duration(info.duration)}</span></a>`;
      }
      const small = smallPhoto(m.content, 160);
      const big = bigPhoto(m.content);
      if (!small || !big) return '';
      const mini = m.content.photo.minithumbnail;
      const style = 'background-image:url(' + fileUrl(small.photo) + ')' +
        (mini ? ',url(data:image/jpeg;base64,' + mini.data + ')' : '');
      return html`<a class="shared-photo" href="${fileUrl(big.photo)}" data-full="${fileUrl(big.photo)}" data-msg="${m.id}" style="${style}"></a>`;
    })}`;
  }
  if (type === 'voice') {
    return html`${messages.map(function (m) {
      const info = mediaFile(m.content);
      return html`<a href="/chat/${chat.id}?at=${m.id}" class="item shared-row">
  <span class="shared-icon voice">${icons.mic}</span>
  <span class="shared-title">${info && info.kind === 'note' ? 'Video message' : 'Voice message'} · ${duration(info ? info.duration : 0)}</span>
  <span class="shared-sub">${[from(m), dayLabel(m.date) + ', ' + timeOfDay(m.date)].filter(Boolean).join(' · ')}</span>
  <span class="chevron-right"></span>
</a>`;
    })}`;
  }
  if (type === 'files') {
    return html`${messages.map(function (m) {
      const info = mediaFile(m.content);
      if (!info) return '';
      const ext = (/\.([A-Za-z0-9]{1,5})$/.exec(info.name || '') || [])[1] || 'file';
      // (1.21.1: the file's preview when Telegram made one; a picture
      // opens in the viewer, info.js)
      const thumb = fileUrl(info.thumb);
      const art = thumb ? 'background-image:url(' + thumb + ')' + (info.mini ? ',url(data:image/jpeg;base64,' + info.mini.data + ')' : '') : '';
      const image = imageFileUrl(m, info);
      return html`<a href="${image || '/media/' + chat.id + '/' + m.id + '?page=1'}" target="_blank" class="item shared-row"${image ? html` data-image="${image}"` : ''}>
  <span class="shared-icon file-ext${thumb ? ' has-art' : ''}"${art ? html` style="${art}"` : ''}>${thumb ? '' : ext.toUpperCase().slice(0, 4)}</span>
  <span class="shared-title">${info.name}</span>
  <span class="shared-sub">${[from(m), fileSize(info.file.size || info.file.expected_size), dayLabel(m.date)].filter(Boolean).join(' · ')}</span>
</a>`;
    })}`;
  }
  const rows = [];
  messages.forEach(function (m) {
    linksOf(m).forEach(function (l) {
      // data-msg: holding the row offers Go to message (info.js).
      rows.push(html`<a href="${l.url}" target="_blank" class="item shared-row link-row" data-msg="${m.id}">
  <span class="shared-icon link">${(l.label[0] || '?').toUpperCase()}</span>
  <span class="shared-title">${l.label}</span>
  <span class="shared-sub">${[from(m), snippet(m) || dayLabel(m.date)].filter(Boolean).join(' · ')}</span>
</a>`);
    });
  });
  return html`${rows}`;
}

// opts: { platform, csrf, peers, chat, type, messages, next }
// #shared-list holds the items; data-next is where the next batch starts
// (info.js loads it near the bottom; without JavaScript, "More" does).
function mediaListPage(opts) {
  const chat = opts.chat;
  const base = '/chat/' + chat.id + '/info';
  const items = mediaItems(chat, opts.type, opts.messages, opts.peers);
  const empty = !items.__raw.trim();
  const list = opts.type === 'photos'
    ? html`<div class="shared-grid" id="shared-list" data-next="${opts.next || ''}" data-type="photos" data-csrf="${opts.csrf}">${items}</div>`
    : html`<div class="group" id="shared-list" data-next="${opts.next || ''}" data-type="${opts.type}" data-csrf="${opts.csrf}"${empty ? html` style="display:none"` : ''}>${items}</div>`;
  return layout({
    title: TYPES[opts.type],
    platform: opts.platform,
    bodyClass: 'settings-page info-page',
    back: { href: base + backQuery(opts.back), label: 'Info' },
    scripts: ['/static/viewer.js', '/static/info.js'],
    body: html`${empty && !opts.next ? html`<p class="group-note center">Nothing here yet.</p>` : ''}${list}
${opts.next ? html`<p class="more" id="shared-more"><a href="${base}/${opts.type}?from=${opts.next}${opts.back ? '&back=' + encodeURIComponent(opts.back) : ''}">More</a></p>` : ''}`
  });
}

// 1.9.2: the groups and channels shared with a person (tg.commonChats),
// each opening the chat; "More" from `next`.
function commonChatsPage(opts) {
  const chat = opts.chat;
  const base = '/chat/' + chat.id + '/info';
  const rows = opts.chats.map(function (c) {
    const status = opts.peers.chatSubtitle(c) || '';
    return html`<a href="/chat/${c.id}#bottom" class="item member">
  ${avatar(c.title, c.accent_color_id, c.id, 'small', chatPhoto(c))}
  <span class="member-name">${c.title || 'Chat'}</span>
  <span class="member-status">${status}</span>
</a>`;
  });
  return layout({
    title: 'Groups',
    platform: opts.platform,
    bodyClass: 'settings-page info-page',
    back: { href: base + backQuery(opts.back), label: 'Info' },
    body: html`${rows.length ? html`<div class="group members">${rows}</div>` : html`<p class="group-note center">No chats in common.</p>`}
${opts.next ? html`<p class="more"><a href="${base}/common?from=${opts.next}${opts.back ? '&back=' + encodeURIComponent(opts.back) : ''}">More</a></p>` : ''}`
  });
}

// Edit contact / Add to contacts. info: tg.profile(chat).
function contactPage(platform, csrf, chat, info, error, back) {
  return layout({
    title: info.isContact ? 'Edit contact' : 'New contact',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/chat/' + chat.id + '/info' + backQuery(back), label: 'Info' },
    body: html`
${error ? html`<p class="group-message error">${error}</p>` : ''}
<form method="post" action="/chat/${chat.id}/info/contact">
  ${csrfField(csrf)}
  <div class="group fields">
    <input type="text" name="first" value="${info.first}" placeholder="First name" maxlength="64">
    <input type="text" name="last" value="${info.last}" placeholder="Last name" maxlength="64">
  </div>
  ${info.phone ? html`<p class="group-note">+${info.phone}</p>` : html`<p class="group-note">Their phone number is hidden; they're added by name.</p>`}
  <div class="actions"><button type="submit" class="button">${info.isContact ? 'Save' : 'Add contact'}</button></div>
</form>`
  });
}

// Pick a chat to share a contact or a link with. Each row is a small form.
function sharePage(platform, csrf, chat, label, chats, peers) {
  const rows = chats.map(function (c) {
    const saved = peers.isSavedMessages(c);
    return html`<li class="chat"><form method="post" action="/chat/${chat.id}/info/share">
${csrfField(csrf)}
<input type="hidden" name="to" value="${c.id}">
<button type="submit" class="pick">
${saved ? savedMessagesAvatar() : avatar(c.title, c.accent_color_id, c.id, '', chatPhoto(c))}
<span class="row-body"><span class="row-top"><span class="title">${saved ? 'Saved Messages' : (c.title || 'Deleted account')}</span></span></span>
</button>
</form></li>`;
  });
  return layout({
    title: label,
    platform: platform,
    bodyClass: 'list-page',
    back: { href: '/chat/' + chat.id + '/info', label: 'Cancel' },
    body: html`<ul class="list chats forward-list">${rows}</ul>`
  });
}

module.exports = { infoPage, commonChatsPage, mediaListPage, mediaItems, contactPage, sharePage, TYPES, linksOf };
