'use strict';

// Plain-text descriptions of message content, shared by the chat list
// (previews) and the chat page. Results are plain text; callers escape them.

const { t, tp } = require('../lang');

// (1.14.0) Every word goes through t() / tp() (src/lang.js), so the app
// gets it in its language. Us: the English 'You' inside this file
// (nameOf, the callers' `who`), turned into the right words at the end.
const YOU = 'You';

function caption(c) {
  return c.caption && c.caption.text ? ' ' + c.caption.text : '';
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
  if (sec < 60) return tp(sec, '%ld second', '%ld seconds');
  if (sec < 3600) return tp(Math.round(sec / 60), '%ld minute', '%ld minutes');
  if (sec < 86400) return tp(Math.round(sec / 3600), '%ld hour', '%ld hours');
  if (sec < 7 * 86400) return tp(Math.round(sec / 86400), '%ld day', '%ld days');
  if (sec < 30 * 86400) return tp(Math.round(sec / (7 * 86400)), '%ld week', '%ld weeks');
  if (sec < 365 * 86400) return tp(Math.round(sec / (30 * 86400)), '%ld month', '%ld months');
  return tp(Math.round(sec / (365 * 86400)), '%ld year', '%ld years');
}

function stars(n) {
  return tp(n || 0, '%ld Star', '%ld Stars');
}

// Telegram's amounts are in the currency's smallest unit.
const NO_CENTS = ['JPY', 'KRW', 'VND', 'CLP', 'ISK', 'HUF', 'XTR'];
function money(amount, currency) {
  currency = String(currency || '');
  if (currency === 'XTR') return stars(amount);
  const n = NO_CENTS.indexOf(currency) !== -1 ? String(amount) : (amount / 100).toFixed(2);
  return n + ' ' + currency;
}

function months(content) {
  if (content.month_count) return tp(content.month_count, '%ld month', '%ld months');
  return tp(content.day_count || 0, '%ld day', '%ld days');
}

function winners(n) {
  return tp(n || 0, '%ld winner', '%ld winners');
}

function prizeText(prize) {
  if (prize && prize._ === 'giveawayPrizePremium') return t('Telegram Premium for %@', tp(prize.month_count, '%ld month', '%ld months'));
  if (prize && prize._ === 'giveawayPrizeStars') return stars(prize.star_count);
  return t('a prize');
}

function callText(c) {
  const why = c.discard_reason && c.discard_reason._;
  const v = !!c.is_video;
  if (why === 'callDiscardReasonMissed') return v ? t('Missed video call') : t('Missed call');
  if (why === 'callDiscardReasonDeclined') return v ? t('Declined video call') : t('Declined call');
  if (why === 'callDiscardReasonEmpty' && !c.duration) return v ? t('Cancelled video call') : t('Cancelled call');
  if (c.duration) return v ? t('Video call (%@)', clock(c.duration)) : t('Call (%@)', clock(c.duration));
  return v ? t('Video call') : t('Call');
}

function label(word) {
  return '[' + word + ']';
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
    case 'messagePhoto': return label(t('Photo')) + caption(c);
    case 'messageVideo': return label(t('Video')) + caption(c);
    case 'messageAnimation': return label(t('GIF')) + caption(c);
    case 'messageDocument': return label(t('File')) + ' ' + (c.document ? c.document.file_name : '') + caption(c);
    case 'messageAudio': return label(t('Audio')) + caption(c);
    case 'messageVoiceNote': return label(t('Voice message')) + caption(c);
    case 'messageVideoNote': return label(t('Video message'));
    case 'messageSticker': return (c.sticker && c.sticker.emoji ? c.sticker.emoji + ' ' : '') + t('Sticker');
    case 'messageContact': return label(t('Contact')) + ' ' + (c.contact ? [c.contact.first_name, c.contact.last_name].filter(Boolean).join(' ') : '');
    case 'messageLocation': return label(t('Location'));
    case 'messageLiveLocation': return label(t('Live location'));
    case 'messageVenue': return label(t('Venue')) + ' ' + (c.venue ? c.venue.title : '');
    case 'messagePoll': return label(c.poll && c.poll.type && c.poll.type._ === 'pollTypeQuiz' ? t('Quiz') : t('Poll')) + ' ' + (c.poll && c.poll.question ? c.poll.question.text : '');
    case 'messageChecklist': return label(t('Checklist')) + ' ' + (c.list && c.list.title ? c.list.title.text : '');
    case 'messageCall': return label(callText(c));
    case 'messageDice': return label(t('Dice')) + ' ' + (c.emoji || '');
    case 'messageStakeDice': return label(t('Dice'));
    case 'messageGame': return label(t('Game')) + (c.game && c.game.title ? ' ' + c.game.title : '');
    case 'messageInvoice': return label(t('Invoice')) + (c.product_info && c.product_info.title ? ' ' + c.product_info.title : '');
    case 'messageStory': return label(t('Story'));
    case 'messagePaidMedia': return label(t('Paid media, %@', stars(c.star_count))) + caption(c);
    case 'messageGiveaway': return label(t('Giveaway')) + ' ' + winners(c.winner_count) + ', ' + prizeText(c.prize);
    case 'messageWidget': return label(t('Widget')) + caption(c);
    case 'messageRichMessage': return label(t('Message'));
    case 'messageUnsupported': return label(t('Not supported by this Telegram version'));
    default: return null; // a service message, see serviceText()
  }
}

// A name for a user id or a MessageSender (YOU for us), through
// `peers` (tg: senderName, me); '' when there's no way to know.
function nameOf(peers, x) {
  if (!peers || x === undefined || x === null) return '';
  const sender = typeof x === 'object' ? x : { _: 'messageSenderUser', user_id: x };
  const me = peers.me && peers.me();
  if (me && sender._ === 'messageSenderUser' && sender.user_id === me.id) return YOU;
  return peers.senderName({ sender_id: sender }) || '';
}

// A name as the subject ("You") or the object ("you") of a sentence.
function shown(name) {
  return name === YOU ? t('You') : name;
}
function obj(name) {
  return name === YOU ? t('you') : name;
}

function listNames(names) {
  names = names.filter(Boolean);
  if (!names.length) return '';
  if (names.length === 1) return names[0];
  if (names.length > 3) return t('%@ and %@', names.slice(0, 2).join(', '), tp(names.length - 2, '%ld other', '%ld others'));
  return t('%@ and %@', names.slice(0, -1).join(', '), names[names.length - 1]);
}

// The sentence for us or for someone else: by(who, 'You left', '%@ left').
function by(who, mine, theirs) {
  const rest = Array.prototype.slice.call(arguments, 3);
  if (who === YOU) return t.apply(null, [mine].concat(rest));
  return t.apply(null, [theirs, who].concat(rest));
}

// Text for service messages ("Alice joined the group"), or null if `content`
// is a normal message. `who` is the sender's name (for a channel post, the
// channel's; 'You' for us). peers (1.5.0, optional): tg, for other people's
// names; opts.channel: worded for a channel.
function serviceText(content, who, peers, opts) {
  if (!content || contentText(content) !== null) return null;
  const c = content;
  const channel = !!(opts && opts.channel);
  const name = function (x) { return nameOf(peers, x); };
  const subject = who || t('Someone');
  const gift = function (g) { return g ? (g.title || t('gift')) + (g.number ? ' #' + g.number : '') : t('a gift'); };
  switch (c._) {
    case 'messageBasicGroupChatCreate': case 'messageSupergroupChatCreate':
      if (channel && c._ === 'messageSupergroupChatCreate') return t('Channel created');
      return c.title ? by(subject, 'You created the group "%@"', '%@ created the group "%@"', c.title) : by(subject, 'You created a group', '%@ created a group');
    case 'messageChatChangeTitle': return channel ? t('Channel name changed to "%@"', c.title) : by(subject, 'You changed the group name to "%@"', '%@ changed the group name to "%@"', c.title);
    case 'messageChatChangePhoto': return channel ? t('Channel photo updated') : by(subject, 'You changed the group photo', '%@ changed the group photo');
    case 'messageChatDeletePhoto': return channel ? t('Channel photo removed') : by(subject, 'You removed the group photo', '%@ removed the group photo');
    case 'messageChatAddMembers': {
      const ids = c.member_user_ids || [];
      const sender = peers && opts && opts.senderId;
      if (ids.length === 1 && sender && ids[0] === sender) return by(subject, 'You joined the group', '%@ joined the group');
      // (Us alone: a sentence of its own, since languages put "you" elsewhere.)
      if (ids.length === 1 && name(ids[0]) === YOU && subject !== YOU) return t('%@ added you', subject);
      const added = listNames(ids.map(function (id) { return obj(name(id)); }));
      return added ? by(subject, 'You added %@', '%@ added %@', added) : by(subject, 'You added members', '%@ added members');
    }
    case 'messageChatJoinByLink': return by(subject, 'You joined the group via invite link', '%@ joined the group via invite link');
    case 'messageChatJoinByRequest': return by(subject, 'Your request to join the group was approved', '%@ was accepted into the group');
    case 'messageChatDeleteMember': {
      const sender = opts && opts.senderId;
      if (sender && c.user_id === sender) return by(subject, 'You left the group', '%@ left the group');
      if (name(c.user_id) === YOU && subject !== YOU) return t('%@ removed you from the group', subject);
      const gone = obj(name(c.user_id));
      return gone ? by(subject, 'You removed %@', '%@ removed %@', gone) : by(subject, 'You removed a member', '%@ removed a member');
    }
    case 'messageChatUpgradeTo': return t('The group was upgraded to a supergroup');
    case 'messageChatUpgradeFrom': return t('The group "%@" was upgraded to a supergroup', c.title);
    case 'messagePinMessage': return by(subject, 'You pinned a message', '%@ pinned a message');
    case 'messageScreenshotTaken': return by(subject, 'You took a screenshot', '%@ took a screenshot');
    case 'messageContactRegistered': return t('%@ joined Telegram', shown(subject));
    case 'messageChatSetMessageAutoDeleteTime': {
      const who2 = c.from_user_id ? name(c.from_user_id) || subject : subject;
      return c.message_auto_delete_time
        ? by(who2, 'You set messages to auto-delete in %@', '%@ set messages to auto-delete in %@', span(c.message_auto_delete_time))
        : by(who2, 'You turned off auto-delete', '%@ turned off auto-delete');
    }
    case 'messageAutoDeleteTime': return t('Messages auto-delete in %@', span(c.time));
    case 'messageChatSetBackground': return c.only_for_self
      ? by(subject, 'You set a new background for yourself', '%@ set a new background for themselves')
      : by(subject, 'You set a new background', '%@ set a new background');
    case 'messageChatSetTheme': {
      const th = c.theme;
      if (!th) return by(subject, 'You turned off the chat theme', '%@ turned off the chat theme');
      if (th._ === 'chatThemeEmoji' && th.name) return by(subject, 'You changed the chat theme to %@', '%@ changed the chat theme to %@', th.name);
      return by(subject, 'You changed the chat theme', '%@ changed the chat theme');
    }
    case 'messageChatBoost': return c.boost_count > 1
      ? by(subject, 'You boosted the group %ld times', '%@ boosted the group %ld times', c.boost_count)
      : by(subject, 'You boosted the group', '%@ boosted the group');
    case 'messageChatOwnerChanged': {
      const n = name(c.new_owner_user_id);
      return n ? by(n, 'You are the new owner', '%@ is the new owner') : t('The group has a new owner');
    }
    case 'messageChatOwnerLeft': {
      const n = c.new_owner_user_id ? name(c.new_owner_user_id) : '';
      return n ? by(n, 'The owner left; you are the new owner', 'The owner left; %@ is the new owner') : t('The owner left the group');
    }
    case 'messageChatHasProtectedContentToggled': return c.new_has_protected_content
      ? by(subject, 'You turned on content protection (no forwarding or saving)', '%@ turned on content protection (no forwarding or saving)')
      : by(subject, 'You turned off content protection', '%@ turned off content protection');
    case 'messageChatHasProtectedContentDisableRequested': return c.is_expired
      ? by(subject, 'You asked to turn off content protection (expired)', '%@ asked to turn off content protection (expired)')
      : by(subject, 'You asked to turn off content protection', '%@ asked to turn off content protection');
    case 'messageChatAddedToCommunity': return t('The group was added to a community');
    case 'messageChatRemovedFromCommunity': return t('The group was removed from its community');
    case 'messageChatJoinFromCommunity': return by(subject, 'You joined the group via community', '%@ joined the group via community');
    case 'messageChatShared': return c.chat && c.chat.title
      ? by(subject, 'You shared "%@" with the bot', '%@ shared "%@" with the bot', c.chat.title)
      : by(subject, 'You shared a chat with the bot', '%@ shared a chat with the bot');
    case 'messageUsersShared': {
      const users = listNames((c.users || []).map(function (u) { return [u.first_name, u.last_name].filter(Boolean).join(' '); }));
      return users ? by(subject, 'You shared %@ with the bot', '%@ shared %@ with the bot', users)
        : by(subject, 'You shared contacts with the bot', '%@ shared contacts with the bot');
    }
    case 'messageBotInvite': {
      const n = name(c.inviter_user_id);
      return n ? by(n, 'You added the bot', '%@ added the bot') : t('The bot was added');
    }
    case 'messageBotWriteAccessAllowed': {
      const r = c.reason && c.reason._;
      if (r === 'botWriteAccessAllowReasonConnectedWebsite') return t('You allowed this bot to message you when you logged in on %@', c.reason.domain_name);
      if (r === 'botWriteAccessAllowReasonLaunchedWebApp') return c.reason.web_app && c.reason.web_app.title
        ? t('You allowed this bot to message you when you opened %@', c.reason.web_app.title) : t('You allowed this bot to message you in its web-app.');
      return t('You allowed this bot to message you');
    }
    case 'messageManagedBotCreated': return name(c.bot_user_id) ? t('A bot was created: %@', name(c.bot_user_id)) : t('A bot was created');
    case 'messageWebAppDataSent': return t('Data from "%@" sent to the bot', c.button_text);
    case 'messageWebAppDataReceived': return t('Data received from "%@"', c.button_text);
    case 'messageCustomServiceAction': return c.text || t('Service message');
    case 'messageForumTopicCreated': return by(subject, 'You created the topic "%@"', '%@ created the topic "%@"', c.name);
    case 'messageForumTopicEdited': return c.name
      ? by(subject, 'You changed the topic name to "%@"', '%@ changed the topic name to "%@"', c.name)
      : by(subject, 'You changed the topic icon', '%@ changed the topic icon');
    case 'messageForumTopicIsClosedToggled': return c.is_closed
      ? by(subject, 'You closed the topic', '%@ closed the topic')
      : by(subject, 'You reopened the topic', '%@ reopened the topic');
    case 'messageForumTopicIsHiddenToggled': return c.is_hidden ? t('The General topic was hidden') : t('The General topic was unhidden');
    case 'messageVideoChatScheduled': return channel ? t('Live stream scheduled') : t('Video chat scheduled');
    case 'messageVideoChatStarted': return channel
      ? by(subject, 'You started a live stream', '%@ started a live stream')
      : by(subject, 'You started a video chat', '%@ started a video chat');
    case 'messageVideoChatEnded': return channel ? t('Live stream ended (%@)', span(c.duration)) : t('Video chat ended (%@)', span(c.duration));
    case 'messageInviteVideoChatParticipants': {
      const ids = c.user_ids || [];
      if (ids.length === 1 && name(ids[0]) === YOU && subject !== YOU) return t('%@ invited you to the video chat', subject);
      const invited = listNames(ids.map(function (id) { return obj(name(id)); }));
      return invited ? by(subject, 'You invited %@ to the video chat', '%@ invited %@ to the video chat', invited)
        : by(subject, 'You invited people to the video chat', '%@ invited people to the video chat');
    }
    case 'messageGroupCall': {
      const v = !!c.is_video;
      if (c.is_active) return v ? t('Group video call in progress') : t('Group call in progress');
      if (c.was_missed) return v ? t('Missed group video call') : t('Missed group call');
      if (c.duration) return v ? t('Group video call (%@)', clock(c.duration)) : t('Group call (%@)', clock(c.duration));
      return v ? t('Group video call') : t('Group call');
    }
    case 'messageGameScore': return by(subject, 'You scored %@', '%@ scored %@', String(c.score));
    case 'messagePaymentSuccessful': {
      const sum = money(c.total_amount, c.currency);
      if (c.is_recurring) return c.invoice_name ? t('You paid %@ for %@ (subscription)', sum, c.invoice_name) : t('You paid %@ (subscription)', sum);
      return c.invoice_name ? t('You paid %@ for %@', sum, c.invoice_name) : t('You paid %@', sum);
    }
    case 'messagePaymentSuccessfulBot': return t('Payment received: %@', money(c.total_amount, c.currency));
    case 'messagePaymentRefunded': return t('Refunded %@', money(c.total_amount, c.currency));
    case 'messagePaidMessagesRefunded': return by(subject, 'You refunded %@ for %@', '%@ refunded %@ for %@', stars(c.star_count), tp(c.message_count, '%ld message', '%ld messages'));
    case 'messagePaidMessagePriceChanged': return c.paid_message_star_count
      ? t('Messages here now cost %@', stars(c.paid_message_star_count)) : t('Messages here are free now');
    case 'messageDirectMessagePriceChanged': return !c.is_enabled ? t('Direct messages to the channel are off')
      : c.paid_message_star_count ? t('Direct messages to the channel cost %@', stars(c.paid_message_star_count)) : t('Direct messages to the channel are free');
    case 'messageUnpaidMessagesAllowedByLink': return t('You can message here for free');
    case 'messageGift': {
      if (c.was_refunded) return t('A gift was refunded');
      const from = (c.sender_id ? name(c.sender_id) : '') || subject;
      const to = name(c.receiver_id);
      const worth = c.gift && c.gift.star_count ? stars(c.gift.star_count) : '';
      if (to && to !== from) return worth ? by(from, 'You sent %@ a gift worth %@', '%@ sent %@ a gift worth %@', obj(to), worth)
        : by(from, 'You sent %@ a gift', '%@ sent %@ a gift', obj(to));
      return worth ? by(from, 'You sent a gift worth %@', '%@ sent a gift worth %@', worth) : by(from, 'You sent a gift', '%@ sent a gift');
    }
    case 'messageUpgradedGift': case 'messageRefundedUpgradedGift': {
      const g = gift(c.gift);
      if (c._ === 'messageRefundedUpgradedGift') return t('%@ was refunded', g);
      const from = c.sender_id ? name(c.sender_id) : '';
      return from ? by(from, 'You sent %@', '%@ sent %@', g) : t('%@ was upgraded', g);
    }
    case 'messageUpgradedGiftPurchaseOffer': case 'messageUpgradedGiftOnChainPurchaseOffer':
      return t('An offer to buy %@', gift(c.gift));
    case 'messageUpgradedGiftPurchaseOfferRejected': return c.was_expired ? t('The offer to buy %@ expired', gift(c.gift)) : t('The offer to buy %@ was declined', gift(c.gift));
    case 'messageGiftedPremium': case 'messageGiftedStars': {
      const from = name(c.gifter_user_id), to = name(c.receiver_user_id);
      const what = c._ === 'messageGiftedStars' ? stars(c.star_count) : t('Telegram Premium for %@', months(c));
      return to && to !== from ? by(from, 'You gifted %@ %@', '%@ gifted %@ %@', obj(to), what) : by(from, 'You gifted %@', '%@ gifted %@', what);
    }
    case 'messagePremiumGiftCode': return c.is_from_giveaway ? t('A giveaway prize: Telegram Premium for %@', months(c)) : t('A gift code: Telegram Premium for %@', months(c));
    case 'messageGiftedGrams': return by(name(c.gifter_user_id), 'You gifted %@', '%@ gifted %@', (c.gram_amount || 0) + ' TON');
    case 'messageGiveawayCreated': return c.star_count
      ? by(subject, 'You started a giveaway of %@', '%@ started a giveaway of %@', stars(c.star_count))
      : by(subject, 'You started a giveaway', '%@ started a giveaway');
    case 'messageGiveawayCompleted': return c.unclaimed_prize_count
      ? t('The giveaway ended: %@, %ld unclaimed', winners(c.winner_count), c.unclaimed_prize_count)
      : t('The giveaway ended: %@', winners(c.winner_count));
    case 'messageGiveawayWinners': {
      const names = listNames((c.winner_user_ids || []).map(function (id) { return shown(name(id)); }));
      return t('Giveaway winners: %@ (%@)', names || winners(c.winner_count), prizeText(c.prize));
    }
    case 'messageGiveawayPrizeStars': return t('You won %@ in a giveaway', stars(c.star_count));
    case 'messageExpiredPhoto': return t('Photo has expired');
    case 'messageExpiredVideo': return t('Video has expired');
    case 'messageExpiredVideoNote': return t('Video message has expired');
    case 'messageExpiredVoiceNote': return t('Voice message has expired');
    case 'messageProximityAlertTriggered': {
      const a = name(c.traveler_id), b = name(c.watcher_id), d = c.distance + ' m';
      if (a === YOU) return t('You are within %@ of %@', d, b);
      if (b === YOU) return t('%@ is within %@ of you', a, d);
      return t('%@ is within %@ of %@', a, d, b);
    }
    case 'messageSuggestProfilePhoto': return by(subject, 'You suggested a profile photo', '%@ suggested a profile photo');
    case 'messageSuggestBirthdate': return by(subject, 'You suggested a birthday', '%@ suggested a birthday');
    case 'messagePassportDataSent': return t('You sent Telegram Passport data');
    case 'messagePassportDataReceived': return t('Telegram Passport data received');
    case 'messageChecklistTasksDone': {
      const done = (c.marked_as_done_task_ids || []).length, undone = (c.marked_as_not_done_task_ids || []).length;
      const tasks = function (n) { return tp(n, '%ld task', '%ld tasks'); };
      if (done && undone) return by(subject, 'You marked %@ as done and %@ as not done', '%@ marked %@ as done and %@ as not done', tasks(done), tasks(undone));
      if (undone) return by(subject, 'You marked %@ as not done', '%@ marked %@ as not done', tasks(undone));
      return by(subject, 'You marked %@ as done', '%@ marked %@ as done', tasks(done));
    }
    case 'messageChecklistTasksAdded': return by(subject, 'You added %@ to the checklist', '%@ added %@ to the checklist', tp((c.tasks || []).length, '%ld task', '%ld tasks'));
    case 'messagePollOptionAdded': return by(subject, 'You added the option "%@" to the poll', '%@ added the option "%@" to the poll', (c.text && c.text.text) || '');
    case 'messagePollOptionDeleted': return by(subject, 'You removed the option "%@" from the poll', '%@ removed the option "%@" from the poll', (c.text && c.text.text) || '');
    case 'messageSuggestedPostApproved': return t('The suggested post was approved');
    case 'messageSuggestedPostDeclined': return c.comment ? t('The suggested post was declined: %@', c.comment) : t('The suggested post was declined');
    case 'messageSuggestedPostApprovalFailed': return t('The suggested post couldn’t be approved');
    case 'messageSuggestedPostPaid': return t('The suggested post was paid for');
    case 'messageSuggestedPostRefunded': return t('The suggested post was refunded');
    case 'messageTonWalletTransfer': return t('TON transfer: %@', c.amount || '');
    case 'messageTonConnectRequest': return c.dapp_name ? t('A TON Connect request from %@', c.dapp_name) : t('A TON Connect request');
    default: return t('Service message');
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
    return { mini: mini, file: null, spoiler: true, text: caption || (album ? t('Album') : c._ === 'messagePhoto' ? t('Photo') : t('Video')) };
  }
  if (c._ === 'messagePhoto' && c.photo) {
    const sizes = (c.photo.sizes || []).filter(function (s) { return s.photo; })
      .sort(function (a, b) { return a.width - b.width; });
    return { mini: c.photo.minithumbnail, file: sizes.length ? sizes[0].photo : null, text: caption || (album ? t('Album') : t('Photo')) };
  }
  if (c._ === 'messageVideo' && c.video) {
    const thumb = c.video.thumbnail;
    const jpeg = thumb && thumb.format && thumb.format._ === 'thumbnailFormatJpeg';
    return { mini: c.video.minithumbnail, file: jpeg ? thumb.file : null, text: caption || (album ? t('Album') : t('Video')) };
  }
  // 1.7.2: a video message's picture, round.
  if (c._ === 'messageVideoNote' && c.video_note) {
    const thumb = c.video_note.thumbnail;
    const jpeg = thumb && thumb.format && thumb.format._ === 'thumbnailFormatJpeg';
    return { mini: c.video_note.minithumbnail, file: jpeg ? thumb.file : null, text: t('Video message'), round: true };
  }
  return null;
}

// One-line preview for the chat list.
// who: the sender's name, for service messages ("Alice joined the group");
// without it they read "joined the group".
function previewText(msg, who, peers, opts) {
  if (!msg || !msg.content) return '';
  const text = contentText(msg.content);
  return text !== null ? text : serviceText(msg.content, who || '', peers, serviceOpts(msg, opts)).trim();
}

// The options serviceText needs from the message itself.
function serviceOpts(msg, opts) {
  const s = msg && msg.sender_id;
  return Object.assign({ senderId: s && s._ === 'messageSenderUser' ? s.user_id : 0 }, opts || {});
}

module.exports = { contentText, serviceText, serviceOpts, previewText, mediaPreview };
