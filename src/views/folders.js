'use strict';

// Folders (from the menu): the list of your folders, and creating/editing
// one: its name and which chats are in it (checkboxes, like New group).
// Folder settings made in other apps ("all groups", "exclude muted"...) are
// kept when saving; here you only choose chats by hand.

const { html, csrfField, layout } = require('./html');
const { avatar, savedMessagesAvatar, chatPhoto } = require('./avatar');

function foldersPage(platform, folders) {
  return layout({
    title: 'Folders',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/chats', label: 'Chats' },
    body: html`
${folders.length ? html`<div class="group">${folders.map(function (f) {
  return html`<a href="/folders/${f.id}" class="item folder-item">${f.name}<span class="chevron-right"></span></a>`;
})}</div>` : html`<p class="group-note">Folders sort your chats into tabs at the top of the chat list (Work, Family...).</p>`}
<div class="group">
  <a href="/folders/new" class="item folder-item new">New folder<span class="chevron-right"></span></a>
</div>`
  });
}

// id: 0 for a new folder; folder: { name, chatIds }; chats: tg.getChats()
// Save and Delete sit above the chats (people have thousands of them), and
// the chats already in the folder come first.
function folderEditPage(platform, csrf, id, folder, chats, peers, error) {
  const inFolder = function (c) { return folder.chatIds.indexOf(c.id) !== -1; };
  const sorted = chats.filter(inFolder).concat(chats.filter(function (c) { return !inFolder(c); }));
  const rows = sorted.map(function (c) {
    const saved = peers.isSavedMessages(c);
    const title = saved ? 'Saved Messages' : (c.title || 'Deleted account');
    return html`<label class="item contact" data-name="${title.toLowerCase()}">
  <input type="checkbox" name="chats" value="${c.id}"${inFolder(c) ? ' checked' : ''}>
  ${saved ? savedMessagesAvatar('small') : avatar(c.title, c.accent_color_id, c.id, 'small', chatPhoto(c))}
  <span class="contact-name">${title}</span>
  <span class="check"></span>
</label>`;
  });
  return layout({
    title: id ? 'Edit folder' : 'New folder',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: id ? '/chats?folder=' + id : '/folders', label: id ? 'Folder' : 'Folders' },
    scripts: ['/static/filter.js'],
    body: html`
${error ? html`<p class="group-message error">${error}</p>` : ''}
<form method="post" action="/folders/save">
  ${csrfField(csrf)}
  <input type="hidden" name="id" value="${id}">
  <p class="group-title">Folder name</p>
  <div class="group fields">
    <input type="text" name="name" value="${folder.name}" placeholder="e.g. Work" maxlength="12">
  </div>
  <div class="actions top-actions"><button type="submit" class="button">${id ? 'Save' : 'Create folder'}</button>${id ? html`
    <a href="/folders/${id}/delete" class="button danger" onclick="if (confirm('Delete this folder? The chats stay where they are.')) { document.getElementById('delete-form').submit(); } return false;">Delete folder</a>` : ''}</div>
  <p class="group-title">Chats<span class="picked-count" id="picked-count"></span></p>
  <div class="group fields filter-box" style="display:none"><input type="search" id="contact-filter" placeholder="Search chats" autocomplete="off" autocorrect="off" autocapitalize="off"></div>
  <div class="group contacts picker"><div class="picker-scroll" id="contacts">${rows}</div></div>
</form>
${id ? html`<form method="post" action="/folders/${id}/delete" id="delete-form">${csrfField(csrf)}</form>` : ''}`
  });
}

// Without JavaScript, Delete folder asks here.
function folderDeletePage(platform, csrf, id, name) {
  return layout({
    title: 'Delete folder',
    platform: platform,
    bodyClass: 'settings-page',
    back: { href: '/folders/' + id, label: 'Folder' },
    body: html`
<p class="group-note">Delete the folder "${name}"? The chats stay where they are.</p>
<form method="post" action="/folders/${id}/delete" class="actions">
  ${csrfField(csrf)}
  <button type="submit" class="button danger">Delete folder</button>
</form>`
  });
}

module.exports = { foldersPage, folderEditPage, folderDeletePage };
