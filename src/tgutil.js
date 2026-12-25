'use strict';

// What telegram.js's sessions share (1.18.2: from telegram.js, where they
// sat inside create() using nothing of the session): limits, chat list
// keys, the words of statuses and chat actions, and the inputs and
// requests TDLib takes.

const { lastSeenLabel } = require('./views/time');
const { t: tr, tp } = require('./lang');

const MAX_MESSAGE_LENGTH = 4096;

// Thrown for problems the user can fix (too long, sending too fast).
class UserError extends Error {}

function limit(times, windowMs, max, message) {
  const now = Date.now();
  while (times.length && now - times[0] > windowMs) times.shift();
  if (times.length >= max) throw new UserError(tr(message));
  times.push(now);
}

function checkLength(text) {
  if (text.length > MAX_MESSAGE_LENGTH) {
    throw new UserError(tr('That message is too long (at most %ld characters).', MAX_MESSAGE_LENGTH));
  }
}

function topicIdOf(m) {
  return m && m.topic_id && m.topic_id._ === 'messageTopicForum' ? m.topic_id.forum_topic_id : 0;
}

// A position with order "0" means the chat left that list.
function setPosition(chat, pos) {
  const list = listKey(pos.list);
  const rest = (chat.positions || []).filter(function (p) { return listKey(p.list) !== list; });
  if (pos.order !== '0') rest.push(pos);
  chat.positions = rest;
}

function listKey(list) {
  return list._ === 'chatListFolder' ? 'folder:' + list.chat_folder_id : list._;
}

// Do two lists hold the same items (any order, no repeats)?
function sameItems(a, b) {
  if (a.length !== b.length) return false;
  const set = new Set(a.map(String));
  return set.size === a.length && b.every(function (x) { return set.delete(String(x)); });
}

// Chat lists are named by key: 'chatListMain', 'chatListArchive' or
// 'folder:<id>' (like listKey). This is the TDLib chatList for a key.
function chatListOf(key) {
  if (key === 'chatListArchive') return { _: 'chatListArchive' };
  if (/^folder:\d+$/.test(key)) return { _: 'chatListFolder', chat_folder_id: Number(key.slice(7)) };
  return { _: 'chatListMain' };
}

// (1.14.0: English keys; chatSubtitle words them through tr().)
function actionLabel(action) {
  switch (action) {
    case 'chatActionRecordingVoiceNote': return 'recording a voice message';
    case 'chatActionRecordingVideoNote': return 'recording a video message';
    case 'chatActionUploadingPhoto': return 'sending a photo';
    case 'chatActionUploadingVideo': return 'sending a video';
    case 'chatActionUploadingDocument': return 'sending a file';
    case 'chatActionChoosingSticker': return 'choosing a sticker';
    default: return 'typing';
  }
}

function members(n, channel) {
  return channel ? tp(n, '%ld subscriber', '%ld subscribers') : tp(n, '%ld member', '%ld members');
}

// A user's status as Telegram apps show it ("online", "last seen ...").
function statusText(status) {
  if (!status) return '';
  switch (status._) {
    case 'userStatusOnline': return tr('online');
    case 'userStatusRecently': return tr('last seen recently');
    case 'userStatusLastWeek': return tr('last seen within a week');
    case 'userStatusLastMonth': return tr('last seen within a month');
    case 'userStatusOffline': {
      const when = new Date(status.was_online * 1000);
      const mins = Math.floor((Date.now() - when.getTime()) / 60000);
      if (mins < 1) return tr('last seen just now');
      if (mins < 60) return tp(mins, 'last seen %ld minute ago', 'last seen %ld minutes ago');
      // (In the visitor's time zone: views/time.js.)
      return lastSeenLabel(status.was_online);
    }
    default: return tr('last seen a long time ago');
  }
}

// A reply (1.11.0): a message id, or { id, quote, pos } replying with
// a piece of it quoted (pos: where it starts, UTF-16).
// 1.13.0: { chat } replies to a message of another chat.
function replyInput(r) {
  if (r && typeof r === 'object') {
    const quote = r.quote ? { _: 'inputTextQuote', text: { _: 'formattedText', text: r.quote, entities: [] }, position: r.pos || 0 } : null;
    if (r.chat) return { _: 'inputMessageReplyToExternalMessage', chat_id: r.chat, message_id: r.id, quote: quote };
    return { _: 'inputMessageReplyToMessage', message_id: r.id, quote: quote };
  }
  return { _: 'inputMessageReplyToMessage', message_id: r };
}

// What a picked file is sent as (1.13.1: shared by sending and
// swapping a message's photo / video). cap: the caption (formattedText).
function inputContent(it, cap) {
  if (it.kind === 'file') {
    // 1.11.0: as it is (a photo or video uncompressed).
    return {
      _: 'inputMessageDocument',
      document: { _: 'inputDocument', document: { _: 'inputFileLocal', path: it.path }, disable_content_type_detection: true },
      caption: cap
    };
  }
  if (it.kind === 'audio') {
    // 1.21.0: a song, with its cover (when the file had one).
    return {
      _: 'inputMessageAudio',
      audio: {
        _: 'inputAudio',
        audio: { _: 'inputFileLocal', path: it.path },
        album_cover_thumbnail: it.thumb ? { _: 'inputThumbnail', thumbnail: { _: 'inputFileLocal', path: it.thumb }, width: it.thumbWidth, height: it.thumbHeight } : undefined,
        duration: it.duration || 0,
        title: it.title || '',
        performer: it.performer || ''
      },
      caption: cap
    };
  }
  if (it.kind === 'voice') {
    // 1.12.0: recorded in the app.
    return {
      _: 'inputMessageVoiceNote',
      voice_note: { _: 'inputVoiceNote', voice_note: { _: 'inputFileLocal', path: it.path }, duration: it.duration, waveform: it.waveform || '' },
      caption: cap
    };
  }
  if (it.kind === 'note') {
    return {
      _: 'inputMessageVideoNote',
      video_note: {
        _: 'inputVideoNote',
        video_note: { _: 'inputFileLocal', path: it.path },
        thumbnail: { _: 'inputThumbnail', thumbnail: { _: 'inputFileLocal', path: it.thumb }, width: it.thumbWidth, height: it.thumbHeight },
        duration: it.duration, length: it.width
      }
    };
  }
  if (it.kind === 'photo') {
    return {
      _: 'inputMessagePhoto',
      photo: { _: 'inputPhoto', photo: { _: 'inputFileLocal', path: it.path }, width: it.width, height: it.height },
      caption: cap,
      has_spoiler: !!it.spoiler   // (1.11.0: hidden until tapped)
    };
  }
  return {
    _: 'inputMessageVideo',
    video: {
      _: 'inputVideo',
      video: { _: 'inputFileLocal', path: it.path },
      thumbnail: { _: 'inputThumbnail', thumbnail: { _: 'inputFileLocal', path: it.thumb }, width: it.thumbWidth, height: it.thumbHeight },
      duration: it.duration, width: it.width, height: it.height, supports_streaming: true
    },
    caption: cap,
    has_spoiler: !!it.spoiler
  };
}

// Send options for a message scheduled for a unix time (0.9.5).
function scheduleOptions(sendAt) {
  return { _: 'messageSendOptions', scheduling_state: { _: 'messageSchedulingStateSendAtDate', send_date: sendAt } };
}

function msgText(m) {
  const c = m && m.content || {};
  return (c.text && c.text.text) || (c.caption && c.caption.text) || '';
}

function durationWords(sec) {
  if (sec % 2592000 === 0 && sec) return tp(sec / 2592000, '%ld month', '%ld months');
  if (sec % 604800 === 0 && sec) return tp(sec / 604800, '%ld week', '%ld weeks');
  if (sec % 86400 === 0 && sec) return tp(sec / 86400, '%ld day', '%ld days');
  if (sec % 3600 === 0 && sec) return tp(sec / 3600, '%ld hour', '%ld hours');
  if (sec % 60 === 0 && sec) return tp(sec / 60, '%ld minute', '%ld minutes');
  return tp(sec, '%ld second', '%ld seconds');
}

function historyRequest(chatId, thread, from, offset, limit) {
  if (thread && thread.topic) {
    return { _: 'getForumTopicHistory', chat_id: chatId, forum_topic_id: thread.topic, from_message_id: from, offset: offset, limit: limit };
  }
  if (thread && thread.root) {
    return { _: 'getMessageThreadHistory', chat_id: chatId, message_id: thread.root, from_message_id: from, offset: offset, limit: limit };
  }
  return { _: 'getChatHistory', chat_id: chatId, from_message_id: from, offset: offset, limit: limit, only_local: false };
}

// A message's reply / thread / schedule fields (as sendText).
function sendTarget(chatId, replyToId, thread) {
  const request = { chat_id: chatId };
  if (replyToId) request.reply_to = replyInput(replyToId);
  if (thread && thread.topic) request.topic_id = { _: 'messageTopicForum', forum_topic_id: thread.topic };
  if (thread && thread.root) request.topic_id = { _: 'messageTopicThread', message_thread_id: thread.root };
  return request;
}

// 1.22.0: a hashtag or cashtag as Telegram makes them (# or $ and the
// tag's own characters), the kind searchPublicMessagesByTag takes.
function isTag(q) {
  return /^[#$][^\s#$@]{1,64}$/.test(String(q || ''));
}

module.exports = {
  isTag,
  limit,
  checkLength,
  topicIdOf,
  setPosition,
  listKey,
  sameItems,
  chatListOf,
  actionLabel,
  members,
  statusText,
  replyInput,
  inputContent,
  scheduleOptions,
  msgText,
  durationWords,
  historyRequest,
  sendTarget,
  UserError
};
