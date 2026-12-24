'use strict';

// Videos, GIFs, video messages, voice messages, music and files in a chat
// (0.8.0). The file itself is fetched through /media/<chat>/<message>
// (server.js): TDLib downloads it, ffmpeg converts what Safari 6 can't use,
// and app.js plays or opens it. Every item carries:
//   data-media  /media/<chat>/<message> (the server finds the file and its
//               kind from the message, never from the page)
//   data-kind   video | note | gif | voice | audio | file
//   data-ready  already downloaded on the server (plays or opens at once)
// Without JavaScript the links open /media/...?page=1, which waits for the
// file and then shows or plays it.

const { html } = require('./html');
const { fileUrl } = require('./avatar');
const icons = require('./icons');
const { t: tr } = require('../lang');

const MAX_W = 230;
const MAX_H = 300;
const MIN_W = 120;
const NOTE_SIZE = 200;

// The file a message plays or opens: { kind, file, mime, name, duration,
// width, height, thumb (JPEG file or null), mini, title }, or null.
function mediaFile(content) {
  if (!content) return null;
  const jpeg = function (t) {
    return t && t.format && t.format._ === 'thumbnailFormatJpeg' ? t.file : null;
  };
  switch (content._) {
    case 'messageVideo': {
      const v = content.video;
      return v && v.video ? { kind: 'video', file: v.video, mime: v.mime_type, name: v.file_name, duration: v.duration,
        width: v.width, height: v.height, thumb: jpeg(v.thumbnail), mini: v.minithumbnail } : null;
    }
    case 'messageAnimation': {
      const a = content.animation;
      return a && a.animation ? { kind: 'gif', file: a.animation, mime: a.mime_type, name: a.file_name, duration: a.duration,
        width: a.width, height: a.height, thumb: jpeg(a.thumbnail), mini: a.minithumbnail } : null;
    }
    case 'messageVideoNote': {
      const n = content.video_note;
      return n && n.video ? { kind: 'note', file: n.video, mime: 'video/mp4', duration: n.duration,
        width: n.length, height: n.length, thumb: jpeg(n.thumbnail), mini: n.minithumbnail } : null;
    }
    case 'messageVoiceNote': {
      const vn = content.voice_note;
      return vn && vn.voice ? { kind: 'voice', file: vn.voice, mime: vn.mime_type, duration: vn.duration, title: tr('Voice message') } : null;
    }
    case 'messageAudio': {
      const au = content.audio;
      if (!au || !au.audio) return null;
      const title = [au.performer, au.title].filter(Boolean).join(' – ') || au.file_name || tr('Audio');
      // (1.16.0: song, artist and the cover picture, for the lock screen.)
      return { kind: 'audio', file: au.audio, mime: au.mime_type, name: au.file_name, duration: au.duration, title: title,
        song: au.title || '', artist: au.performer || '', cover: jpeg(au.album_cover_thumbnail),
        // (1.21.1: the cover in the play button, its blur first)
        mini: au.album_cover_minithumbnail };
    }
    case 'messageDocument': {
      const d = content.document;
      // (1.21.1: Telegram's thumbnail of the file, for its row)
      return d && d.document ? { kind: 'file', file: d.document, mime: d.mime_type, name: d.file_name || tr('File'),
        thumb: jpeg(d.thumbnail), mini: d.minithumbnail } : null;
    }
    default:
      return null;
  }
}

// 1.21.1: a picture sent as a file, shown in the photo viewer
// (/media/<chat>/<msg>/image): JPEG, PNG, GIF, WebP or HEIC, at most 10 MB.
const IMAGE_FILE_MAX = 10 * 1024 * 1024;
function isImageFile(info) {
  if (!info || info.kind !== 'file') return false;
  const size = info.file.size || info.file.expected_size || 0;
  if (!size || size > IMAGE_FILE_MAX) return false;
  // (1.21.2: HEIC / HEIF too, iPhones' photos: made a JPEG by the server)
  return /^image\/(jpeg|png|gif|webp|heic|heif)$/i.test(String(info.mime || '')) || /\.(jpe?g|png|gif|webp|heic|heif)$/i.test(String(info.name || ''));
}

// Its picture's link, or ''.
function imageFileUrl(m, info) {
  return isImageFile(info) ? '/media/' + m.chat_id + '/' + m.id + '/image?u=' + encodeURIComponent((info.file.remote && info.file.remote.unique_id) || '') : '';
}

function isDownloaded(file) {
  return !!(file && file.local && file.local.is_downloading_completed);
}

function duration(s) {
  s = Math.max(0, Math.round(s || 0));
  const h = Math.floor(s / 3600);
  const m = Math.floor(s / 60) % 60;
  const sec = s % 60;
  return (h ? h + ':' + (m < 10 ? '0' : '') : '') + m + ':' + (sec < 10 ? '0' : '') + sec;
}

function fileSize(bytes) {
  if (!bytes) return '';
  if (bytes < 1024) return bytes + ' B';
  if (bytes < 1024 * 1024) return Math.round(bytes / 1024) + ' KB';
  return (bytes / 1024 / 1024).toFixed(bytes < 10 * 1024 * 1024 ? 1 : 0) + ' MB';
}

function sizeOf(file) {
  return file ? (file.size || file.expected_size || 0) : 0;
}

function miniStyle(mini) {
  return mini ? ';background-image:url(data:image/jpeg;base64,' + mini.data + ')' : '';
}

// data-size: the file's size, for auto-download (app.js compares it with
// Telegram's limits for the kind).
function attrs(m, info) {
  return html` data-media="/media/${m.chat_id}/${m.id}" data-kind="${info.kind}" data-size="${sizeOf(info.file)}"${isDownloaded(info.file) ? html` data-ready="1"` : ''}`;
}

// The round button: a download arrow while the file isn't on the server
// yet, then play (or "GIF"), like Telegram; the percentage while it
// downloads. CSS picks by data-ready / .preparing.
function playButton(info) {
  return html`<span class="play-btn">${icons.download}${info.kind === 'gif' ? html`<span class="gif-label">GIF</span>` : html`<span class="tri"></span>`}<span class="pct"></span></span>`;
}

// Video or GIF: its preview at the video's aspect ratio (like a photo),
// a play button, and the duration (or "GIF") in the corner. data-thumb:
// the preview image, loaded by app.js.
function visualBlock(m, info) {
  const ratio = info.width > 0 && info.height > 0 ? info.width / info.height : 16 / 9;
  let w = MAX_W;
  let h = Math.round(w / ratio);
  if (h > MAX_H) {
    h = MAX_H;
    w = Math.max(MIN_W, Math.round(h * ratio));
  }
  const thumb = fileUrl(info.thumb);
  const style = 'width:' + w + 'px;height:' + h + 'px' + miniStyle(info.mini);
  return {
    width: w,
    visual: true,
    markup: html`<a class="media-item visual ${info.kind}${m.content.has_spoiler ? ' spoiler' : ''}" href="/media/${m.chat_id}/${m.id}?page=1"${attrs(m, info)}${thumb ? html` data-thumb="${thumb}"` : ''} style="${style}">${playButton(info)}<span class="media-badge">${info.kind === 'gif' ? 'GIF' : duration(info.duration)}</span>${m.content.has_spoiler ? html`<span class="sp-cover"></span>` : ''}</a>`
  };
}

// Round video message: a circle with its preview, play button, duration.
function noteBlock(m, info) {
  const thumb = fileUrl(info.thumb);
  const style = 'width:' + NOTE_SIZE + 'px;height:' + NOTE_SIZE + 'px' + miniStyle(info.mini);
  return {
    width: NOTE_SIZE,
    visual: true,
    round: true,
    markup: html`<a class="media-item visual note" href="/media/${m.chat_id}/${m.id}?page=1"${attrs(m, info)}${thumb ? html` data-thumb="${thumb}"` : ''} style="${style}">${playButton(info)}<span class="media-badge">${duration(info.duration)}</span></a>`
  };
}

// Voice message or music: play/pause, the title, a progress bar (a tap
// seeks) and the time.
// 1.21.1: a song's cover as the button's background (cut round).
function playerBlock(m, info) {
  const cover = info.kind === 'audio' ? fileUrl(info.cover) : '';
  const art = cover ? 'background-image:url(' + cover + ')' + (info.mini ? ',url(data:image/jpeg;base64,' + info.mini.data + ')' : '') : '';
  return {
    inline: true,
    markup: html`<div class="media-item player ${info.kind}"${attrs(m, info)}>
<a class="player-btn${cover ? ' has-art' : ''}" href="/media/${m.chat_id}/${m.id}?page=1"${art ? html` style="${art}"` : ''}>${icons.download}<span class="tri"></span><span class="bars"></span><span class="pct"></span></a>
<span class="player-title">${info.title}</span>
<span class="player-bar"><span class="player-fill"></span></span>
<span class="player-time" data-duration="${duration(info.duration)}">${duration(info.duration)}</span>
</div>`
  };
}

// A file: an icon with its extension, the name, the size and type. A tap
// downloads it to the server first, then opens it (iOS shows PDFs, Office
// and iWork files, text...).
// 1.21.1: Telegram's thumbnail of the file instead of the colored square;
// a picture (isImageFile) opens in the viewer (data-image).
function fileBlock(m, info) {
  const ext = (/\.([A-Za-z0-9]{1,5})$/.exec(info.name || '') || [])[1] || '';
  const thumb = fileUrl(info.thumb);
  const art = thumb ? 'background-image:url(' + thumb + ')' + (info.mini ? ',url(data:image/jpeg;base64,' + info.mini.data + ')' : '') : '';
  const image = imageFileUrl(m, info);
  return {
    inline: true,
    markup: html`<a class="media-item doc" href="${image || '/media/' + m.chat_id + '/' + m.id + '?page=1'}" target="_blank"${attrs(m, info)}${image ? html` data-image="${image}"` : ''}>
<span class="doc-icon${thumb ? ' has-art' : ''}"${art ? html` style="${art}"` : ''}>${icons.download}<span class="doc-ext">${ext.toUpperCase().slice(0, 4) || 'FILE'}</span><span class="pct"></span></span>
<span class="doc-name">${info.name}</span>
<span class="doc-size">${[fileSize(sizeOf(info.file)), ext.toUpperCase()].filter(Boolean).join(' · ')}</span>
</a>`
  };
}

// The block for a media message: { markup, width?, visual?, round?,
// inline? } or null (photos and others are handled elsewhere).
function mediaBlock(m) {
  const info = mediaFile(m.content);
  if (!info) return null;
  if (info.kind === 'video' || info.kind === 'gif') return visualBlock(m, info);
  if (info.kind === 'note') return noteBlock(m, info);
  if (info.kind === 'voice' || info.kind === 'audio') return playerBlock(m, info);
  return fileBlock(m, info);
}

module.exports = { mediaFile, mediaBlock, duration, fileSize, isImageFile, imageFileUrl };
