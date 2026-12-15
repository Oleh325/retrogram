'use strict';

// Plain-text descriptions of message content, shared by the chat list
// (previews) and the chat page. Results are plain text; callers escape them.

function caption(c) {
  return c.caption && c.caption.text ? ' ' + c.caption.text : '';
}

function plural(n, one, many) {
  return n + ' ' + (n === 1 ? one : (many || one + 's'));
}

// "2:05" / "1:02:05".
function clock(sec) {
  sec = Math.max(0, Math.round(sec || 0));
  const h = Math.floor(sec / 3600), m = Math.floor(sec / 60) % 60, s = sec % 60;
  return (h ? h + ':' + String(m).padStart(2, '0') : String(m)) + ':' + String(s).padStart(2, '0');
}

// "1 day", "2 weeks"... (auto-delete timers, video chat lengths).
function span(sec) {
  sec = Math.max(0, Math.round(sec || 0));
  if (sec < 60) return plural(sec, 'second');
  if (sec < 3600) return plural(Math.round(sec / 60), 'minute');
  if (sec < 86400) return plural(Math.round(sec / 3600), 'hour');
  if (sec < 7 * 86400) return plural(Math.round(sec / 86400), 'day');
  if (sec < 30 * 86400) return plural(Math.round(sec / (7 * 86400)), 'week');
  if (sec < 365 * 86400) return plural(Math.round(sec / (30 * 86400)), 'month');
  return plural(Math.round(sec / (365 * 86400)), 'year');
}

// Telegram's amounts are in the currency's smallest unit.
const NO_CENTS = ['JPY', 'KRW', 'VND', 'CLP', 'ISK', 'HUF', 'XTR'];
function money(amount, currency) {
  currency = String(currency || '');
  if (currency === 'XTR') return plural(amount, 'Star');
  const n = NO_CENTS.indexOf(currency) !== -1 ? String(amount) : (amount / 100).toFixed(2);
  return n + ' ' + currency;
}

function stars(n) {
  return plural(n || 0, 'Star');
}

function months(content) {
  if (content.month_count) return plural(content.month_count, 'month');
  return plural(content.day_count || 0, 'day');
}

function prizeText(prize) {
  if (!prize) return 'a prize';
  if (prize._ === 'giveawayPrizePremium') return 'Telegram Premium for ' + plural(prize.month_count, 'month');
  if (prize._ === 'giveawayPrizeStars') return stars(prize.star_count);
  return 'a prize';
}

function callText(c) {
  const kind = c.is_video ? 'Video call' : 'Call';
  const why = c.discard_reason && c.discard_reason._;
  if (why === 'callDiscardReasonMissed') return 'Missed ' + kind.toLowerCase();
  if (why === 'callDiscardReasonDeclined') return 'Declined ' + kind.toLowerCase();
  if (why === 'callDiscardReasonEmpty' && !c.duration) return 'Cancelled ' + kind.toLowerCase();
  return kind + (c.duration ? ' (' + clock(c.duration) + ')' : '');
}

// Text for normal messages: the full text, or a [Label] plus caption for media.
function contentText(content) {
  if (!content) return '';
  const c = content;
  switch (c._) {
    case 'messageText': return c.text.text;
    // (1.5.0: a message that is a single emoji; the app and the page may
    // show it big, see animatedEmoji in views/stickers.js.)
    case 'messageAnimatedEmoji': return c.emoji || '';
    case 'messagePhoto': return '[Photo]' + caption(c);
    case 'messageVideo': return '[Video]' + caption(c);
    case 'messageAnimation': return '[GIF]' + caption(c);
    case 'messageDocument': return '[File] ' + (c.document ? c.document.file_name : '') + caption(c);
    case 'messageAudio': return '[Audio]' + caption(c);
    case 'messageVoiceNote': return '[Voice message]' + caption(c);
    case 'messageVideoNote': return '[Video message]';
    case 'messageSticker': return (c.sticker && c.sticker.emoji ? c.sticker.emoji + ' ' : '') + 'Sticker';
    case 'messageContact': return '[Contact] ' + (c.contact ? [c.contact.first_name, c.contact.last_name].filter(Boolean).join(' ') : '');
    case 'messageLocation': return '[Location]';
    case 'messageLiveLocation': return '[Live location]';
    case 'messageVenue': return '[Venue] ' + (c.venue ? c.venue.title : '');
    case 'messagePoll': return '[Poll] ' + (c.poll && c.poll.question ? c.poll.question.text : '');
    case 'messageChecklist': return '[Checklist] ' + (c.list && c.list.title ? c.list.title.text : '');
    case 'messageCall': return '[' + callText(c) + ']';
    case 'messageDice': return '[Dice] ' + (c.emoji || '');
    case 'messageStakeDice': return '[Dice]';
    case 'messageGame': return '[Game]' + (c.game && c.game.title ? ' ' + c.game.title : '');
    case 'messageInvoice': return '[Invoice]' + (c.product_info && c.product_info.title ? ' ' + c.product_info.title : '');
    case 'messageStory': return '[Story]';
    case 'messagePaidMedia': return '[Paid media, ' + stars(c.star_count) + ']' + caption(c);
    case 'messageGiveaway': return '[Giveaway] ' + plural(c.winner_count || 0, 'winner') + ', ' + prizeText(c.prize);
    case 'messageWidget': return '[Widget]' + caption(c);
    case 'messageRichMessage': return '[Message]';
    case 'messageUnsupported': return '[Not supported by this Telegram version]';
    default: return null; // a service message, see serviceText()
  }
}

// A name for a user id or a MessageSender ("You" for us), through
// `peers` (tg: senderName, me); '' when there's no way to know.
function nameOf(peers, x) {
  if (!peers || x === undefined || x === null) return '';
  const sender = typeof x === 'object' ? x : { _: 'messageSenderUser', user_id: x };
  const me = peers.me && peers.me();
  if (me && sender._ === 'messageSenderUser' && sender.user_id === me.id) return 'You';
  return peers.senderName({ sender_id: sender }) || '';
}

function listNames(names) {
  names = names.filter(Boolean);
  if (!names.length) return '';
  if (names.length === 1) return names[0];
  if (names.length > 3) return names.slice(0, 2).join(', ') + ' and ' + plural(names.length - 2, 'other');
  return names.slice(0, -1).join(', ') + ' and ' + names[names.length - 1];
}

function isNow(n) {
  return n + (n === 'You' ? ' are' : ' is') + ' the new owner';
}

// "You" as an object: "added you", not "added You".
function obj(name) {
  return name === 'You' ? 'you' : name;
}

// Text for service messages ("Alice joined the group"), or null if `content`
// is a normal message. `who` is the sender's name (for a channel post, the
// channel's). peers (1.5.0, optional): tg, for other people's names;
// opts.channel: worded for a channel.
function serviceText(content, who, peers, opts) {
  if (!content || contentText(content) !== null) return null;
  const c = content;
  const channel = !!(opts && opts.channel);
  const name = function (x) { return nameOf(peers, x); };
  const subject = who || 'Someone';
  switch (c._) {
    case 'messageBasicGroupChatCreate': return subject + ' created the group' + (c.title ? ' "' + c.title + '"' : '');
    case 'messageSupergroupChatCreate': return channel ? 'Channel created' : subject + ' created the group' + (c.title ? ' "' + c.title + '"' : '');
    case 'messageChatChangeTitle': return channel ? 'Channel name changed to "' + c.title + '"' : subject + ' changed the group name to "' + c.title + '"';
    case 'messageChatChangePhoto': return channel ? 'Channel photo updated' : subject + ' changed the group photo';
    case 'messageChatDeletePhoto': return channel ? 'Channel photo removed' : subject + ' removed the group photo';
    case 'messageChatAddMembers': {
      const ids = c.member_user_ids || [];
      const sender = peers && opts && opts.senderId;
      if (ids.length === 1 && sender && ids[0] === sender) return subject + ' joined the group';
      const added = listNames(ids.map(function (id) { return obj(name(id)); }));
      return subject + ' added ' + (added || 'members');
    }
    case 'messageChatJoinByLink': return subject + ' joined the group via invite link';
    case 'messageChatJoinByRequest': return subject + ' was accepted into the group';
    case 'messageChatDeleteMember': {
      const sender = opts && opts.senderId;
      if (sender && c.user_id === sender) return subject + ' left the group';
      const gone = obj(name(c.user_id));
      return subject + ' removed ' + (gone || 'a member');
    }
    case 'messageChatUpgradeTo': return 'The group was upgraded to a supergroup';
    case 'messageChatUpgradeFrom': return 'The group "' + c.title + '" was upgraded to a supergroup';
    case 'messagePinMessage': return subject + ' pinned a message';
    case 'messageScreenshotTaken': return subject + ' took a screenshot';
    case 'messageContactRegistered': return subject + ' joined Telegram';
    case 'messageChatSetMessageAutoDeleteTime': {
      const by = c.from_user_id ? name(c.from_user_id) || subject : subject;
      return c.message_auto_delete_time
        ? by + ' set messages to auto-delete in ' + span(c.message_auto_delete_time)
        : by + ' turned off auto-delete';
    }
    case 'messageAutoDeleteTime': return 'Messages auto-delete in ' + span(c.time);
    case 'messageChatSetBackground': return subject + ' set a new background' + (c.only_for_self ? ' for themselves' : '');
    case 'messageChatSetTheme': {
      const t = c.theme;
      if (!t) return subject + ' turned off the chat theme';
      return subject + ' changed the chat theme' + (t._ === 'chatThemeEmoji' && t.name ? ' to ' + t.name : '');
    }
    case 'messageChatBoost': return subject + ' boosted the group' + (c.boost_count > 1 ? ' ' + c.boost_count + ' times' : '');
    case 'messageChatOwnerChanged': return name(c.new_owner_user_id) ? isNow(name(c.new_owner_user_id)) : 'The group has a new owner';
    case 'messageChatOwnerLeft': return c.new_owner_user_id && name(c.new_owner_user_id)
      ? 'The owner left; ' + isNow(name(c.new_owner_user_id)) : 'The owner left the group';
    case 'messageChatHasProtectedContentToggled': return subject + (c.new_has_protected_content
      ? ' turned on content protection (no forwarding or saving)' : ' turned off content protection');
    case 'messageChatHasProtectedContentDisableRequested': return subject + ' asked to turn off content protection' + (c.is_expired ? ' (expired)' : '');
    case 'messageChatAddedToCommunity': return 'The group was added to a community';
    case 'messageChatRemovedFromCommunity': return 'The group was removed from its community';
    case 'messageChatJoinFromCommunity': return subject + ' joined from the community';
    case 'messageChatShared': return subject + ' shared ' + (c.chat && c.chat.title ? '"' + c.chat.title + '"' : 'a chat') + ' with the bot';
    case 'messageUsersShared': {
      const users = (c.users || []).map(function (u) { return [u.first_name, u.last_name].filter(Boolean).join(' '); });
      return subject + ' shared ' + (listNames(users) || 'contacts') + ' with the bot';
    }
    case 'messageBotInvite': return name(c.inviter_user_id) ? name(c.inviter_user_id) + ' added the bot' : 'The bot was added';
    case 'messageBotWriteAccessAllowed': {
      const r = c.reason && c.reason._;
      if (r === 'botWriteAccessAllowReasonConnectedWebsite') return 'You allowed this bot to message you when you logged in on ' + c.reason.domain_name;
      if (r === 'botWriteAccessAllowReasonLaunchedWebApp') return 'You allowed this bot to message you when you opened ' + ((c.reason.web_app && c.reason.web_app.title) || 'its app');
      return 'You allowed this bot to message you';
    }
    case 'messageManagedBotCreated': return 'A bot was created' + (name(c.bot_user_id) ? ': ' + name(c.bot_user_id) : '');
    case 'messageWebAppDataSent': return 'Data from "' + c.button_text + '" sent to the bot';
    case 'messageWebAppDataReceived': return 'Data received from "' + c.button_text + '"';
    case 'messageCustomServiceAction': return c.text || 'Service message';
    case 'messageForumTopicCreated': return subject + ' created the topic "' + c.name + '"';
    case 'messageForumTopicEdited': return c.name ? subject + ' renamed the topic to "' + c.name + '"' : subject + ' changed the topic icon';
    case 'messageForumTopicIsClosedToggled': return subject + (c.is_closed ? ' closed the topic' : ' reopened the topic');
    case 'messageForumTopicIsHiddenToggled': return c.is_hidden ? 'The General topic was hidden' : 'The General topic was unhidden';
    case 'messageVideoChatScheduled': return (channel ? 'Live stream' : 'Video chat') + ' scheduled';
    case 'messageVideoChatStarted': return subject + ' started a ' + (channel ? 'live stream' : 'video chat');
    case 'messageVideoChatEnded': return (channel ? 'Live stream' : 'Video chat') + ' ended (' + span(c.duration) + ')';
    case 'messageInviteVideoChatParticipants': {
      const invited = listNames((c.user_ids || []).map(function (id) { return obj(name(id)); }));
      return subject + ' invited ' + (invited || 'people') + ' to the video chat';
    }
    case 'messageGroupCall': {
      const kind = c.is_video ? 'Group video call' : 'Group call';
      if (c.is_active) return kind + ' in progress';
      if (c.was_missed) return 'Missed ' + kind.toLowerCase();
      return kind + (c.duration ? ' (' + clock(c.duration) + ')' : '');
    }
    case 'messageGameScore': return subject + ' scored ' + c.score;
    case 'messagePaymentSuccessful': return 'You paid ' + money(c.total_amount, c.currency) + (c.invoice_name ? ' for ' + c.invoice_name : '') +
      (c.is_recurring ? ' (subscription)' : '');
    case 'messagePaymentSuccessfulBot': return 'Payment received: ' + money(c.total_amount, c.currency);
    case 'messagePaymentRefunded': return 'Refunded ' + money(c.total_amount, c.currency);
    case 'messagePaidMessagesRefunded': return subject + ' refunded ' + stars(c.star_count) + ' for ' + plural(c.message_count, 'message');
    case 'messagePaidMessagePriceChanged': return c.paid_message_star_count
      ? 'Messages here now cost ' + stars(c.paid_message_star_count) : 'Messages here are free now';
    case 'messageDirectMessagePriceChanged': return !c.is_enabled ? 'Direct messages to the channel are off'
      : c.paid_message_star_count ? 'Direct messages to the channel cost ' + stars(c.paid_message_star_count) : 'Direct messages to the channel are free';
    case 'messageUnpaidMessagesAllowedByLink': return 'You can message here for free';
    case 'messageGift': {
      const from = c.sender_id ? name(c.sender_id) : '';
      const to = name(c.receiver_id);
      const worth = c.gift && c.gift.star_count ? ' worth ' + stars(c.gift.star_count) : '';
      if (c.was_refunded) return 'A gift was refunded';
      return (from || subject) + ' sent ' + (to && to !== from ? obj(to) + ' ' : '') + 'a gift' + worth;
    }
    case 'messageUpgradedGift': case 'messageRefundedUpgradedGift': {
      const g = c.gift ? (c.gift.title || 'gift') + (c.gift.number ? ' #' + c.gift.number : '') : 'a gift';
      if (c._ === 'messageRefundedUpgradedGift') return g + ' was refunded';
      const from = c.sender_id ? name(c.sender_id) : '';
      return from ? from + ' sent ' + g : g + ' was upgraded';
    }
    case 'messageUpgradedGiftPurchaseOffer': case 'messageUpgradedGiftOnChainPurchaseOffer':
      return 'An offer to buy ' + ((c.gift && c.gift.title) || 'a gift') + (c.gift && c.gift.number ? ' #' + c.gift.number : '');
    case 'messageUpgradedGiftPurchaseOfferRejected': return 'The offer to buy ' + ((c.gift && c.gift.title) || 'a gift') + (c.was_expired ? ' expired' : ' was declined');
    case 'messageGiftedPremium': return name(c.gifter_user_id) + ' gifted ' + (name(c.receiver_user_id) && name(c.receiver_user_id) !== name(c.gifter_user_id) ? obj(name(c.receiver_user_id)) + ' ' : '') + 'Telegram Premium for ' + months(c);
    case 'messagePremiumGiftCode': return (c.is_from_giveaway ? 'A giveaway prize: ' : 'A gift code: ') + 'Telegram Premium for ' + months(c);
    case 'messageGiftedStars': return name(c.gifter_user_id) + ' gifted ' + (name(c.receiver_user_id) && name(c.receiver_user_id) !== name(c.gifter_user_id) ? obj(name(c.receiver_user_id)) + ' ' : '') + stars(c.star_count);
    case 'messageGiftedGrams': return name(c.gifter_user_id) + ' gifted ' + (c.gram_amount || 0) + ' TON';
    case 'messageGiveawayCreated': return subject + ' started a giveaway' + (c.star_count ? ' of ' + stars(c.star_count) : '');
    case 'messageGiveawayCompleted': return 'The giveaway ended: ' + plural(c.winner_count || 0, 'winner') + (c.unclaimed_prize_count ? ', ' + c.unclaimed_prize_count + ' unclaimed' : '');
    case 'messageGiveawayWinners': {
      const winners = listNames((c.winner_user_ids || []).map(function (id) { return name(id); }));
      return 'Giveaway winners: ' + (winners || plural(c.winner_count || 0, 'winner')) + ' (' + prizeText(c.prize) + ')';
    }
    case 'messageGiveawayPrizeStars': return 'You won ' + stars(c.star_count) + ' in a giveaway';
    case 'messageExpiredPhoto': return 'Photo has expired';
    case 'messageExpiredVideo': return 'Video has expired';
    case 'messageExpiredVideoNote': return 'Video message has expired';
    case 'messageExpiredVoiceNote': return 'Voice message has expired';
    case 'messageProximityAlertTriggered': return name(c.traveler_id) + (name(c.traveler_id) === 'You' ? ' are' : ' is') + ' within ' + c.distance + ' m of ' + obj(name(c.watcher_id));
    case 'messageSuggestProfilePhoto': return subject + ' suggested a profile photo';
    case 'messageSuggestBirthdate': return subject + ' suggested a birthday';
    case 'messagePassportDataSent': return 'You sent Telegram Passport data';
    case 'messagePassportDataReceived': return 'Telegram Passport data received';
    case 'messageChecklistTasksDone': {
      const done = (c.marked_as_done_task_ids || []).length, undone = (c.marked_as_not_done_task_ids || []).length;
      return subject + (done ? ' marked ' + plural(done, 'task') + ' as done' : '') + (done && undone ? ' and' : '') +
        (undone ? ' marked ' + plural(undone, 'task') + ' as not done' : '');
    }
    case 'messageChecklistTasksAdded': return subject + ' added ' + plural((c.tasks || []).length, 'task') + ' to the checklist';
    case 'messagePollOptionAdded': return subject + ' added the option "' + (c.text && c.text.text || '') + '" to the poll';
    case 'messagePollOptionDeleted': return subject + ' removed the option "' + (c.text && c.text.text || '') + '" from the poll';
    case 'messageSuggestedPostApproved': return 'The suggested post was approved';
    case 'messageSuggestedPostDeclined': return 'The suggested post was declined' + (c.comment ? ': ' + c.comment : '');
    case 'messageSuggestedPostApprovalFailed': return 'The suggested post couldn’t be approved';
    case 'messageSuggestedPostPaid': return 'The suggested post was paid for';
    case 'messageSuggestedPostRefunded': return 'The suggested post was refunded';
    case 'messageTonWalletTransfer': return 'TON transfer: ' + (c.amount || '');
    case 'messageTonConnectRequest': return 'A TON Connect request' + (c.dapp_name ? ' from ' + c.dapp_name : '');
    default: return 'Service message';
  }
}

// For photo and video messages: what the chat list shows instead of a
// "[Photo]" label, like other Telegram clients: a small thumbnail (the inline
// minithumbnail, plus the smallest real image as a TDLib file) and the
// caption, or "Photo" / "Video" / "Album" without one. Null for other messages.
function mediaPreview(msg) {
  const c = msg && msg.content;
  if (!c) return null;
  const album = msg.media_album_id && msg.media_album_id !== '0';
  const caption = c.caption && c.caption.text ? c.caption.text : '';
  // (1.13.2) Sent with a spoiler: only the blurry minithumbnail.
  if ((c._ === 'messagePhoto' || c._ === 'messageVideo') && c.has_spoiler) {
    const mini = c._ === 'messagePhoto' ? c.photo && c.photo.minithumbnail : c.video && c.video.minithumbnail;
    return { mini: mini, file: null, spoiler: true, text: caption || (album ? 'Album' : c._ === 'messagePhoto' ? 'Photo' : 'Video') };
  }
  if (c._ === 'messagePhoto' && c.photo) {
    const sizes = (c.photo.sizes || []).filter(function (s) { return s.photo; })
      .sort(function (a, b) { return a.width - b.width; });
    return { mini: c.photo.minithumbnail, file: sizes.length ? sizes[0].photo : null, text: caption || (album ? 'Album' : 'Photo') };
  }
  if (c._ === 'messageVideo' && c.video) {
    const t = c.video.thumbnail;
    const jpeg = t && t.format && t.format._ === 'thumbnailFormatJpeg';
    return { mini: c.video.minithumbnail, file: jpeg ? t.file : null, text: caption || (album ? 'Album' : 'Video') };
  }
  // 1.7.2: a video message's picture, round.
  if (c._ === 'messageVideoNote' && c.video_note) {
    const t = c.video_note.thumbnail;
    const jpeg = t && t.format && t.format._ === 'thumbnailFormatJpeg';
    return { mini: c.video_note.minithumbnail, file: jpeg ? t.file : null, text: 'Video message', round: true };
  }
  return null;
}

// One-line preview for the chat list.
// who: the sender's name, for service messages ("Alice joined the group");
// without it they read "joined the group".
function previewText(msg, who, peers, opts) {
  if (!msg || !msg.content) return '';
  const t = contentText(msg.content);
  return t !== null ? t : serviceText(msg.content, who || '', peers, serviceOpts(msg, opts)).trim();
}

// The options serviceText needs from the message itself.
function serviceOpts(msg, opts) {
  const s = msg && msg.sender_id;
  return Object.assign({ senderId: s && s._ === 'messageSenderUser' ? s.user_id : 0 }, opts || {});
}

module.exports = { contentText, serviceText, serviceOpts, previewText, mediaPreview };
