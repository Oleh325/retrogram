'use strict';

// Plain-text descriptions of message content, shared by the chat list
// (previews) and the chat page. Results are plain text; callers escape them.

function caption(c) {
  return c.caption && c.caption.text ? ' ' + c.caption.text : '';
}

// Text for normal messages: the full text, or a [Label] plus caption for media.
function contentText(content) {
  if (!content) return '';
  const c = content;
  switch (c._) {
    case 'messageText': return c.text.text;
    case 'messagePhoto': return '[Photo]' + caption(c);
    case 'messageVideo': return '[Video]' + caption(c);
    case 'messageAnimation': return '[GIF]' + caption(c);
    case 'messageDocument': return '[File] ' + (c.document ? c.document.file_name : '') + caption(c);
    case 'messageAudio': return '[Audio]' + caption(c);
    case 'messageVoiceNote': return '[Voice message]' + caption(c);
    case 'messageVideoNote': return '[Video message]';
    case 'messageSticker': return '[Sticker] ' + (c.sticker ? c.sticker.emoji : '');
    case 'messageContact': return '[Contact] ' + (c.contact ? [c.contact.first_name, c.contact.last_name].filter(Boolean).join(' ') : '');
    case 'messageLocation': return '[Location]';
    case 'messageVenue': return '[Venue] ' + (c.venue ? c.venue.title : '');
    case 'messagePoll': return '[Poll] ' + (c.poll && c.poll.question ? c.poll.question.text : '');
    case 'messageCall': return '[Call]';
    case 'messageDice': return '[Dice] ' + (c.emoji || '');
    case 'messageGame': return '[Game]';
    case 'messageInvoice': return '[Invoice]';
    case 'messageStory': return '[Story]';
    case 'messageUnsupported': return '[Not supported by this Telegram version]';
    default: return null; // a service message, see serviceText()
  }
}

// Text for service messages ("Alice joined the group"), or null if `content`
// is a normal message. `who` is the sender's name.
function serviceText(content, who) {
  if (!content || contentText(content) !== null) return null;
  switch (content._) {
    case 'messageBasicGroupChatCreate':
    case 'messageSupergroupChatCreate': return who + ' created the group';
    case 'messageChatChangeTitle': return who + ' changed the title to "' + content.title + '"';
    case 'messageChatChangePhoto': return who + ' changed the group photo';
    case 'messageChatDeletePhoto': return who + ' removed the group photo';
    case 'messageChatAddMembers': return who + ' added members';
    case 'messageChatJoinByLink':
    case 'messageChatJoinByRequest': return who + ' joined the group';
    case 'messageChatDeleteMember': return who + ' removed a member';
    case 'messagePinMessage': return who + ' pinned a message';
    case 'messageScreenshotTaken': return who + ' took a screenshot';
    case 'messageContactRegistered': return who + ' joined Telegram';
    case 'messageChatSetMessageAutoDeleteTime': return who + ' changed the auto-delete timer';
    case 'messageForumTopicCreated': return who + ' created a topic';
    default: return 'Service message';
  }
}

// One-line preview for the chat list.
function previewText(msg) {
  if (!msg || !msg.content) return '';
  const t = contentText(msg.content);
  return t !== null ? t : serviceText(msg.content, '').trim();
}

module.exports = { contentText, serviceText, previewText };
