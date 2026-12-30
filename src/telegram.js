'use strict';

// One TDLib client for one visitor's session. src/sessions.js creates and
// closes these; routes never create them directly.
//
// Login: instead of tdl's client.login() (built for terminal prompts), we
// follow updateAuthorizationState ourselves and let the web forms send the
// phone, code and password.
//
// Chats: an in-memory cache kept up to date by TDLib updates. `version` goes
// up on every change, so the poller can get a 204 when nothing changed.

const os = require('node:os');
const crypto = require('node:crypto');
const path = require('node:path');
const fs = require('node:fs');
const EventEmitter = require('node:events');
const tdl = require('tdl');
const { dayLabel, timeOfDay } = require('./views/time');
const { t: tr, tp } = require('./lang');
// Telegram's usual free reactions, for a chat allowing all of them while
// Telegram's own list is slow to come (1.10.4).
const USUAL_REACTIONS = ['👍', '👎', '❤', '🔥', '🥰', '👏', '😁', '🤔', '🤯', '😱', '🤬', '😢', '🎉', '🤩', '🤮', '💩', '🙏', '👌', '🕊', '🤡',
  '🥱', '🥴', '😍', '🐳', '❤\u200d🔥', '🌚', '🌭', '💯', '🤣', '⚡', '🍌', '🏆', '💔', '🤨', '😐', '🍓', '🍾', '💋', '😈', '😴'];
// 1.18.0: the admin rights the Manage screens set (chatAdministratorRights).
const RIGHT_KEYS = ['can_manage_chat', 'can_change_info', 'can_post_messages', 'can_edit_messages', 'can_delete_messages',
  'can_invite_users', 'can_restrict_members', 'can_pin_messages', 'can_manage_topics', 'can_promote_members',
  'can_manage_video_chats', 'can_manage_tags', 'is_anonymous'];
const { getTdjson } = require('prebuilt-tdlib');
const { VERSION } = require('./version');
const backgrounds = require('./backgrounds');
const {
  limit, checkLength, topicIdOf, setPosition, listKey, sameItems, chatListOf, actionLabel, members,
  statusText, replyInput, inputContent, scheduleOptions, msgText, durationWords, historyRequest, sendTarget,
  UserError
} = require('./tgutil');

const AUTH_WAIT_MS = 10000;
const INIT_STATE = 'authorizationStateWaitTdlibParameters';
const HISTORY_MAX_CALLS = 5;
const SENDS_PER_MINUTE = 20;
// Everything else that changes something on Telegram (reactions, drafts,
// pins, archiving, folders, contacts, blocking, joining, deleting,
// editing, notifications): at most this many a minute per session. All
// visitors share one API ID, and scripted floods could get it banned.
const ACTIONS_PER_MINUTE = 60;
// New groups and channels: at most this many an hour per session.
const CREATES_PER_HOUR = 5;
const SEND_CONFIRM_MS = 3000; // how long sendText waits for Telegram to confirm
const DOWNLOAD_TIMEOUT_MS = 30000;
const STORAGE_CHECK_MS = 6 * 3600 * 1000; // how often downloaded files are trimmed
const FILE_TTL_SECONDS = 7 * 24 * 3600;   // files unused this long are deleted
const REPLY_CACHE_MAX = 500;  // replied-to messages remembered per session
const AROUND_LIMIT = 50;      // messages shown when opening a chat at a message

// Versions the poller compares. A per-process random prefix plus one counter
// shared by every client, so a version never repeats: not after a restart,
// and not when an idle client is reopened.
const BOOT_ID = crypto.randomBytes(3).toString('hex');
let versionCounter = 0;
function nextVersion() {
  versionCounter++;
  return BOOT_ID + '-' + versionCounter;
}

const CAPTION_MAX = 1024; // Telegram's caption limit (more with Premium)

let configured = false;

function configure() {
  if (configured) return;
  tdl.configure({ tdjson: getTdjson(), verbosityLevel: 0 });
  configured = true;
}

// Emits:
//   'auth'   (state)        every authorization state change
//   'closed' ({ loggedOut }) the client is gone; loggedOut = the Telegram
//                            session ended (our logOut or terminated remotely)
function create(cfg, dir) {
  configure();

  const events = new EventEmitter();
  let authState = { _: INIT_STATE };
  let codeAt = 0;   // (1.13.2) when the code was sent: resending waits for its timeout
  let sawLoggingOut = false;
  let closed = false;
  const chats = new Map(); // id -> chat object (as TDLib sends it, patched by updates)
  const users = new Map(); // id -> { name, accent }, for message senders
  const scopeMuteFor = new Map(); // notification scope type -> mute_for (seconds)
  const supergroups = new Map();  // id -> { status, isChannel } (our membership)
  // 1.18.0: Telegram's reactions that can be allowed in a chat
  // (updateActiveEmojiReactions), until it says: USUAL_REACTIONS.
  let activeEmojis = null;
  // 1.18.0: chat id -> { at, map: user id -> 'owner' | 'admin' | custom
  // title } (getChatAdministrators), for the tags beside senders' names.
  const adminTitles = new Map();
  const basicGroups = new Map();  // id -> status
  let myId = 0; // the logged-in user's id (for Saved Messages)
  let bioMax = 70; // bio length limit for this account (option bio_length_max)
  const keyboards = new Map(); // 1.10.5: chat id -> the message with the bot keyboard shown, or null
  const unreadLoading = new Map(); // 1.22.4: list key -> when its unloaded unread chats were last loaded
  const botCommandCache = new Map(); // 1.22.3: chat id -> { at, value } (tg.botCommands)
  let speechTrial = null; // 1.10.5: updateSpeechRecognitionTrial (transcribing without Premium)
  const messageVersions = new Map(); // chat id -> version of its messages
  let version = nextVersion(); // version of the chat list
  let chatsLoaded = false;
  const allLoaded = new Set(); // list keys TDLib said have no more chats to load
  let folders = []; // [{ id, name }] from updateChatFolders
  let mainListPosition = 0; // where "All" sits among the folder tabs
  const unreadChats = new Map(); // list key -> unread chats with notifications on (1.7.1)
  // Folder id -> its pinned chat ids, in order, from the folder itself
  // (getChatFolder). Chat positions alone didn't show a folder's existing
  // pins (0.7.3), so the folder's own list decides. Cleared on
  // updateChatFolders (pinning or reordering edits the folder) and reloaded
  // when the folder is shown.
  const folderPins = new Map();
  let autoLimits = null; // tg.autoDownloadLimits(), read once
  const chatActions = new Map(); // chat id -> Map(sender key -> { action, until }), for "typing..."
  const MAIN = 'chatListMain';
  let openChatId = null; // the chat whose page the user is on (TDLib openChat)
  const sendTimes = [];
  const actionTimes = [];
  const createTimes = [];
  // Temporary ids of sent messages that Telegram has already confirmed (or
  // rejected), for sendText's wait. The update can arrive before
  // sendMessage's own reply, so results are remembered for a short while.
  const sendResults = new Map(); // temporary id -> the sent message's id
  // Messages that others reply to, for the quotes in bubbles: "chat:id" ->
  // message, or null if it's gone. Kept current by edits and deletions.
  const replyCache = new Map();
  // (1.17.0) The Replies chat's id (Telegram's @replies, unless TDLib
  // says otherwise) and its replies' comments: 'chat:msg' -> message.
  let repliesId = 1271266957;
  const sourceCache = new Map();
  // Chat id -> its pinned messages, newest first (1.2.0), until a pin
  // changes (updateMessageIsPinned) or messages are deleted.
  const pinnedLists = new Map();

  // A chat's kept pin lists: the chat's own and (1.9.1) each topic's.
  function dropPins(chatId) {
    pinnedLists.delete(chatId);
    Array.from(pinnedLists.keys()).forEach(function (k) {
      if (String(k).indexOf(chatId + ':') === 0) pinnedLists.delete(k);
    });
  }

  function cacheReply(chatId, id, message) {
    replyCache.set(chatId + ':' + id, message);
    if (replyCache.size > REPLY_CACHE_MAX) replyCache.delete(replyCache.keys().next().value);
  }

  // Counts toward the per-session send limit (sending and forwarding).
  function countSend() {
    const now = Date.now();
    while (sendTimes.length && now - sendTimes[0] > 60000) sendTimes.shift();
    if (sendTimes.length >= SENDS_PER_MINUTE) {
      throw new UserError(tr('You are sending messages too fast. Wait a minute.'));
    }
    sendTimes.push(now);
  }

  // Rate limits for actions and for creating groups/channels (see above).
  function countAction() {
    limit(actionTimes, 60000, ACTIONS_PER_MINUTE, 'You are doing that too fast. Wait a minute.');
  }

  function countCreate() {
    limit(createTimes, 3600000, CREATES_PER_HOUR, 'You have created several groups or channels already. Wait an hour.');
  }

  const client = tdl.createClient({
    apiId: cfg.apiId,
    apiHash: cfg.apiHash,
    databaseDirectory: path.join(dir, 'db'),
    filesDirectory: path.join(dir, 'files'),
    tdlibParameters: {
      use_message_database: true,
      use_secret_chats: false,
      system_language_code: 'en',
      application_version: VERSION,
      device_model: 'Retrogram',
      system_version: os.type()
    }
  });
  // A closed client's invoke throws instead of rejecting (tdl), and calls
  // left over from timers or `.catch()` chains then crashed the whole
  // server (a logout in 1.7.2): make it reject, so their handlers take it.
  const rawInvoke = client.invoke.bind(client);
  client.invoke = function (request) {
    let p;
    try {
      p = rawInvoke(request);
    } catch (err) {
      return Promise.reject(err);
    }
    // 1.22.3: Telegram says a message TDLib still keeps doesn't exist
    // (deleted on another device while TDLib missed it): noted, and left
    // out of everything from now on (noteGone).
    if (request && request.chat_id && request.message_id && request._ !== 'editMessageLiveLocation') {
      p = p.catch(function (err) {
        if (/MESSAGE_ID_INVALID/.test(String((err && err.message) || ''))) noteGone(request.chat_id, request.message_id);
        throw err;
      });
    }
    return p;
  };

  client.on('error', function (err) {
    console.error('[tdl] error:', err && err.message ? err.message : err);
  });

  client.on('update', onUpdate);

  // Keep this session's downloaded files (photos, avatars) under the size cap.
  const storageTimer = setInterval(trimStorage, STORAGE_CHECK_MS);

  function trimStorage() {
    if (authState._ !== 'authorizationStateReady') return;
    client.invoke({
      _: 'optimizeStorage',
      size: cfg.filesMaxMb * 1024 * 1024,
      ttl: FILE_TTL_SECONDS,
      count: -1,
      immunity_delay: -1,
      file_types: [],
      chat_ids: [],
      exclude_chat_ids: [],
      return_deleted_file_statistics: false,
      chat_limit: 0
    }).catch(function (err) {
      console.error('[tdl] optimizeStorage failed:', err.message || err);
    });
  }

  client.on('close', function () {
    clearInterval(storageTimer);
    closed = true;
    events.emit('closed', { loggedOut: sawLoggingOut });
  });

  function bump() {
    version = nextVersion();
  }

  // 1.22.3: messages Telegram's servers say are gone but TDLib still has
  // ("chat:id", kept in the session folder, the newest 2000).
  const goneFile = path.join(dir, 'gone.json');
  const gone = new Set();
  try { JSON.parse(fs.readFileSync(goneFile, 'utf8')).forEach(function (k) { gone.add(String(k)); }); } catch (e) { /* none yet */ }
  function isGone(chatId, id) { return gone.size > 0 && gone.has(chatId + ':' + id); }
  function noteGone(chatId, id) {
    const key = chatId + ':' + id;
    if (gone.has(key)) return;
    gone.add(key);
    while (gone.size > 2000) gone.delete(gone.values().next().value);
    fs.writeFile(goneFile, JSON.stringify(Array.from(gone)), { mode: 0o600 }, function () {});
    bumpMessages(chatId);
  }

  function bumpMessages(chatId) {
    messageVersions.set(chatId, nextVersion());
    // (1.18.1) A converted group's old messages show in the supergroup:
    // a change there is the supergroup's too.
    const newer = upgradedTo.get(chatId);
    if (newer) messageVersions.set(newer, nextVersion());
  }
  const upgradedTo = new Map();   // old basic group chat id -> supergroup chat id (1.18.1)

  // A forum's unread count, unread mentions and unread reactions, summed
  // from its topics. Telegram doesn't lower a forum's own counts when its
  // topics are read (in Retrogram or elsewhere), so the list showed e.g.
  // 20 unread or a ♥ with every topic read (1.0.0).
  // chatId -> { unread, mentions, reactions }; refreshed (getForumTopics,
  // at most every 2 s) when a topic or the chat's read state changes.
  const forumUnread = new Map();
  const forumTimers = new Map();

  function isForumChat(chatId) {
    const c = chats.get(chatId);
    const t = c && c.type;
    const sg = t && t._ === 'chatTypeSupergroup' && !t.is_channel ? supergroups.get(t.supergroup_id) : null;
    return !!(sg && sg.isForum);
  }

  function setForumUnread(chatId, topics) {
    const sum = function (field) {
      return topics.reduce(function (n, t) { return n + (t[field] || 0); }, 0);
    };
    const next = { unread: sum('unread_count'), mentions: sum('unread_mention_count'), reactions: sum('unread_reaction_count') };
    const old = forumUnread.get(chatId);
    // (1.4.3: the topics' names, for the list's "which topic" line; a new
    // one shows with the next refresh.)
    let named = false;
    topics.forEach(function (t) {
      const key = chatId + ':' + t.info.forum_topic_id;
      if (topicNames.get(key) !== t.info.name) named = true;
      topicNames.set(key, t.info.name);
    });
    if (named) bump();
    if (!old || old.unread !== next.unread || old.mentions !== next.mentions || old.reactions !== next.reactions) {
      forumUnread.set(chatId, next);
      bump();
    }
  }

  // ---- Topics (1.4.3) ----
  // An open topic polls every few seconds. With the chat's version, any
  // change anywhere in a big forum made every poll fetch the topic's
  // history (and getForumTopic) from Telegram's servers again, and
  // Telegram slowed them down: topics took a minute to open. So each topic
  // has its own version (bumped by its own messages, known from the
  // messages seen: `msgTopics`), plus one for changes every topic sees
  // (`topicsAll`: read ticks); topics and the topic list are kept briefly.
  const msgTopics = new Map();     // 'chat:msg' -> forum topic id
  const topicVersions = new Map(); // 'chat:topic' -> version
  const topicsAll = new Map();     // chat id -> version
  const topicCache = new Map();    // 'chat:topic' -> { at, job } (getForumTopic)
  const topicLists = new Map();    // chat id -> { at, job } (getForumTopics)
  const topicNames = new Map();    // 'chat:topic' -> name (the chat list's line)

  // 1.9.0: which message a poll is in (updatePoll names only the poll),
  // noted wherever messages pass, so a vote refreshes its chat.
  const pollPlaces = new Map();    // poll id -> { chat, msg }
  // 1.10.2: we're online while the app or a page asks (a minute after the
  // last request: then offline), and our chat actions, at most one per
  // chat and kind every 4 s.
  let onlineOn = false, onlineTimer = null;
  const actionsSent = new Map();
  function notePoll(chatId, m) {
    if (!m || !m.content || m.content._ !== 'messagePoll' || !m.content.poll) return;
    pollPlaces.set(String(m.content.poll.id), { chat: chatId, msg: m.id });
    if (pollPlaces.size > 5000) pollPlaces.delete(pollPlaces.keys().next().value);
  }

  function noteTopics(chatId, messages) {
    (messages || []).forEach(function (m) {
      notePoll(chatId, m);
      const t = topicIdOf(m);
      if (!t) return;
      msgTopics.set(chatId + ':' + m.id, t);
      if (msgTopics.size > 30000) msgTopics.delete(msgTopics.keys().next().value);
    });
  }

  function bumpTopic(chatId, topicId) {
    if (!topicId) return;
    topicVersions.set(chatId + ':' + topicId, nextVersion());
    // (1.4.4: marked stale, not dropped: every change asked getForumTopic
    // again, and Telegram made those wait up to half a minute.)
    const hit = topicCache.get(chatId + ':' + topicId);
    if (hit) hit.stale = true;
  }

  function bumpTopicOf(chatId, messageId) {
    bumpTopic(chatId, msgTopics.get(chatId + ':' + messageId) || 0);
  }

  function refreshForumUnread(chatId) {
    if (forumTimers.has(chatId) || closed) return;
    forumTimers.set(chatId, setTimeout(function () {
      // (Closed meanwhile, e.g. logged out: tdl throws, not rejects, 1.7.2.)
      if (closed) { forumTimers.delete(chatId); return; }
      client.invoke({
        _: 'getForumTopics', chat_id: chatId, query: '', offset_date: 0, offset_message_id: 0,
        offset_forum_topic_id: 0, limit: 100
      }).then(function (r) {
        forumTimers.delete(chatId);
        setForumUnread(chatId, r.topics);
      }, function () {
        forumTimers.delete(chatId);
      });
    }, 6000));   // (1.4.3: was 2 s; busy forums change all the time)
  }

  // 1.18.3: what Telegram allows with each message (getMessageProperties),
  // "chat:id" -> { props, at }: the app's messages carry it, so its menu
  // opens at once. Kept 30 s, and dropped when the message changes.
  const propsCache = new Map();
  const PROPS_MS = 30000;

  // 1.19.0: chat backgrounds and themes. Every background seen (installed
  // ones, chats', themes') by its key (backgrounds.keyOf), so its picture
  // can be made when the phone asks; Telegram's emoji chat themes by name.
  // 1.19.1: who reacted, asked for when Telegram's message lists fewer
  // recent senders than reactions (it fills them in only once the
  // messages are viewed, and a peek views nothing): `chat:msg` ->
  // { sig, byEmoji: emoji -> [sender_id] } or 'asking'.
  const reactorsCache = new Map();
  // 1.20.0: custom emoji (id -> TDLib sticker, null = Telegram has none),
  // and the ids being asked for (id -> promise).
  const customEmoji = new Map();
  const customPacks = new Map();   // (1.20.1) set id -> { at, pack }
  const customAsking = new Map();
  const bgSeen = new Map();
  let emojiThemes = new Map();
  function noteBackground(bg) {
    const spec = backgrounds.specOf(bg);
    if (!spec) return null;
    const key = backgrounds.keyOf(spec);
    bgSeen.set(key, { spec: spec, bg: bg });
    if (bgSeen.size > 500) bgSeen.delete(bgSeen.keys().next().value);
    return key;
  }

  function onUpdate(u) {
    if (u.chat_id && u.message_id) propsCache.delete(u.chat_id + ':' + u.message_id);
    if (u._ === 'updateMessageSendSucceeded' && u.message) propsCache.delete(u.message.chat_id + ':' + u.old_message_id);
    if (u._ === 'updateDeleteMessages') u.message_ids.forEach(function (id) { propsCache.delete(u.chat_id + ':' + id); });
    switch (u._) {
      case 'updateAuthorizationState':
        if (u.authorization_state._ === 'authorizationStateWaitCode') codeAt = Date.now();
        authState = u.authorization_state;
        if (authState._ === 'authorizationStateLoggingOut') sawLoggingOut = true;
        events.emit('auth', authState);
        if (authState._ === 'authorizationStateReady') {
          loadChats();
          // A few archived chats too, for the "Archived chats" row.
          loadChats(20, 'chatListArchive');
          trimStorage();
        }
        break;

      case 'updateNewChat':
        chats.set(u.chat.id, u.chat);
        noteBoth(u.chat, 'updateNewChat');
        bump();
        break;

      case 'updateChatTitle':
        patch(u.chat_id, function (c) { c.title = u.title; });
        break;

      case 'updateChatLastMessage':
        patch(u.chat_id, function (c) {
          c.last_message = u.last_message;
          u.positions.forEach(function (p) { setPosition(c, p); });
          noteBoth(c, 'updateChatLastMessage');
        });
        break;

      case 'updateChatPosition':
        patch(u.chat_id, function (c) { setPosition(c, u.position); noteBoth(c, 'updateChatPosition'); });
        break;

      // 1.22.3: a bot's or a group's commands may have changed.
      case 'updateUserFullInfo':
        botCommandCache.delete(u.user_id);
        break;
      case 'updateSupergroupFullInfo':
      case 'updateBasicGroupFullInfo':
        botCommandCache.clear();
        break;

      case 'updateChatReplyMarkup':
        keyboards.set(u.chat_id, u.reply_markup_message || null);
        if (keyboards.size > 500) keyboards.delete(keyboards.keys().next().value);
        bumpMessages(u.chat_id);
        break;

      case 'updateChatDraftMessage':
        patch(u.chat_id, function (c) {
          c.draft_message = u.draft_message || null;
          u.positions.forEach(function (p) { setPosition(c, p); });
          noteBoth(c, 'updateChatDraftMessage');
        });
        break;

      case 'updateUser': {
        const name = [u.user.first_name, u.user.last_name].filter(Boolean).join(' ');
        users.set(u.user.id, {
          // (1.14.0: worded when read, in the asking app's language.)
          get name() { return name || tr('Deleted account'); },
          username: u.user.usernames && u.user.usernames.active_usernames.length ? u.user.usernames.active_usernames[0] : '',
          first: u.user.first_name || '',
          last: u.user.last_name || '',
          editableUsername: u.user.usernames ? u.user.usernames.editable_username : '',
          status: u.user.status,
          isBot: !!(u.user.type && u.user.type._ === 'userTypeBot'),
          phone: u.user.phone_number || '',
          isContact: !!u.user.is_contact,
          deleted: !!(u.user.type && u.user.type._ === 'userTypeDeleted'),
          accent: u.user.accent_color_id,
          premium: !!u.user.is_premium,
          photo: u.user.profile_photo ? u.user.profile_photo.small : null
        });
        break;
      }

      case 'updateChatMember': {
        // (1.18.0: someone made admin / dismissed / retitled: ask again.)
        const was = u.old_chat_member || {}, now = u.new_chat_member || {};
        if ((was.status && was.status._) !== (now.status && now.status._) || (was.tag || '') !== (now.tag || '')) {
          const kept = adminTitles.get(u.chat_id);
          if (kept && !kept.asking) kept.at = 0;
        }
        break;
      }

      case 'updateActiveEmojiReactions':
        activeEmojis = (u.emojis || []).slice();
        break;

      case 'updateSupergroup':
        supergroups.set(u.supergroup.id, {
          status: u.supergroup.status, isChannel: u.supergroup.is_channel, members: u.supergroup.member_count,
          isForum: !!u.supergroup.is_forum, joinToSend: !!u.supergroup.join_to_send_messages,
          username: u.supergroup.usernames && u.supergroup.usernames.active_usernames.length ? u.supergroup.usernames.active_usernames[0] : ''
        });
        break;

      // Topics changed (name, closed, unread...): the topic list refreshes
      // through the chat's messages version.
      case 'updateForumTopicInfo':
        bumpMessages(u.info.chat_id);
        bumpTopic(u.info.chat_id, u.info.forum_topic_id);
        if (u.info.name) topicNames.set(u.info.chat_id + ':' + u.info.forum_topic_id, u.info.name);
        break;

      case 'updateForumTopic': {
        // (1.13.2) The kept topic takes the new counts: it was asked again
        // only every 30-60 s, so a topic's @ button came back after a jump.
        const kept = topicCache.get(u.chat_id + ':' + u.forum_topic_id);
        if (kept && kept.value) {
          ['last_read_inbox_message_id', 'last_read_outbox_message_id', 'unread_mention_count', 'unread_reaction_count', 'is_pinned']
            .forEach(function (k) { if (u[k] !== undefined) kept.value[k] = u[k]; });
        }
      }
        bumpMessages(u.chat_id);
        bumpTopic(u.chat_id, u.forum_topic_id);
        if (forumUnread.has(u.chat_id)) refreshForumUnread(u.chat_id);
        break;

      case 'updateBasicGroup':
        basicGroups.set(u.basic_group.id, { status: u.basic_group.status, members: u.basic_group.member_count });
        break;

      case 'updateSpeechRecognitionTrial':
        speechTrial = { max: u.max_media_duration || 0, left: u.left_count || 0 };
        break;

      case 'updateOption':
        if (u.name === 'my_id' && u.value && u.value.value !== undefined) myId = Number(u.value.value);
        // (1.17.0) The Replies chat: replies to our comments, forwarded.
        if (u.name === 'replies_bot_chat_id' && u.value && u.value.value !== undefined) repliesId = Number(u.value.value) || repliesId;
        // How long our bio may be: 70, more with Telegram Premium.
        if (u.name === 'bio_length_max' && u.value && u.value.value !== undefined) bioMax = Number(u.value.value) || bioMax;
        break;

      case 'updateScopeNotificationSettings':
        scopeMuteFor.set(u.scope._, u.notification_settings.mute_for);
        bump();
        break;

      case 'updateChatNotificationSettings':
        patch(u.chat_id, function (c) { c.notification_settings = u.notification_settings; });
        break;

      case 'updateChatPhoto':
        patch(u.chat_id, function (c) { c.photo = u.photo; });
        break;

      case 'updateChatBackground':
        patch(u.chat_id, function (c) { c.background = u.background; });
        bumpMessages(u.chat_id);
        break;

      case 'updateChatTheme':
        patch(u.chat_id, function (c) { c.theme = u.theme; });
        bumpMessages(u.chat_id);
        break;

      case 'updateEmojiChatThemes':
        emojiThemes = new Map((u.chat_themes || []).map(function (t) { return [t.name, t]; }));
        break;

      case 'updateChatAccentColors':
        patch(u.chat_id, function (c) { c.accent_color_id = u.accent_color_id; });
        break;

      case 'updateChatReadOutbox':
        // Our messages up to this id were read: ticks change in the list and the chat.
        patch(u.chat_id, function (c) { c.last_read_outbox_message_id = u.last_read_outbox_message_id; });
        bumpMessages(u.chat_id);
        topicsAll.set(u.chat_id, nextVersion());
        break;

      case 'updateNewMessage':
        bumpMessages(u.message.chat_id);
        noteTopics(u.message.chat_id, [u.message]);
        bumpTopic(u.message.chat_id, topicIdOf(u.message));
        break;

      case 'updateMessageSendSucceeded':
      case 'updateMessageSendFailed':
        bumpMessages(u.message.chat_id);
        noteTopics(u.message.chat_id, [u.message]);
        bumpTopic(u.message.chat_id, topicIdOf(u.message));
        sendResults.set(u.old_message_id, u.message.id);
        if (sendResults.size > 50) sendResults.delete(sendResults.keys().next().value);
        events.emit('sent', u.old_message_id);
        break;

      case 'updateMessageContent': {
        const cached = replyCache.get(u.chat_id + ':' + u.message_id);
        if (cached) cached.content = u.new_content;
        bumpMessages(u.chat_id);
        bumpTopicOf(u.chat_id, u.message_id);
        break;
      }

      // 1.9.0: a poll's votes changed: its chat refreshes (the message's
      // content in the reply cache too).
      case 'updatePoll': {
        const place = pollPlaces.get(String(u.poll.id));
        if (!place) break;
        const cached = replyCache.get(place.chat + ':' + place.msg);
        if (cached && cached.content && cached.content._ === 'messagePoll') cached.content.poll = u.poll;
        bumpMessages(place.chat);
        bumpTopicOf(place.chat, place.msg);
        break;
      }

      // 1.8.0: our voice / video message was played (the dot goes).
      case 'updateMessageContentOpened':
        bumpMessages(u.chat_id);
        bumpTopicOf(u.chat_id, u.message_id);
        break;

      case 'updateMessageEdited':
        bumpMessages(u.chat_id);
        bumpTopicOf(u.chat_id, u.message_id);
        break;

      case 'updateMessageIsPinned':
        dropPins(u.chat_id);
        bumpMessages(u.chat_id);
        bumpTopicOf(u.chat_id, u.message_id);
        break;

      // Reactions, views, comment counts changed: the chat refreshes.
      case 'updateMessageInteractionInfo':
        bumpMessages(u.chat_id);
        // (1.17.0) A comment shown in the Replies chat: its reactions are
        // shown there, so the Replies chat changes too.
        if (sourceCache.has(u.chat_id + ':' + u.message_id)) {
          const src = sourceCache.get(u.chat_id + ':' + u.message_id);
          if (src) src.interaction_info = u.interaction_info;
          bumpMessages(repliesId);
        }
        bumpTopicOf(u.chat_id, u.message_id);
        break;

      case 'updateDeleteMessages':
        // from_cache = only dropped from TDLib's memory, not really deleted.
        if (u.is_permanent || !u.from_cache) {
          u.message_ids.forEach(function (id) {
            if (replyCache.has(u.chat_id + ':' + id)) cacheReply(u.chat_id, id, null);
            bumpTopicOf(u.chat_id, id);
          });
          dropPins(u.chat_id);
          bumpMessages(u.chat_id);
        }
        break;

      case 'updateChatFolders':
        mainListPosition = u.main_chat_list_position || 0;
        folders = u.chat_folders.map(function (f) {
          // (1.20.0: its custom emoji, for the app's tabs: `entities`)
          return { id: f.id, name: f.name && f.name.text ? f.name.text.text : 'Folder',
            entities: f.name && f.name.text && f.name.text.entities ? f.name.text.entities : [] };
        });
        folderPins.clear();
        bump();
        break;

      case 'updateChatUnreadMentionCount':
      case 'updateMessageMentionRead':
        patch(u.chat_id, function (c) { c.unread_mention_count = u.unread_mention_count; });
        bumpMessages(u.chat_id);
        if (forumUnread.has(u.chat_id)) refreshForumUnread(u.chat_id);
        break;

      // Scheduled messages came or went (0.9.5): the chat shows how many.
      case 'updateChatHasScheduledMessages':
        patch(u.chat_id, function (c) { c.has_scheduled_messages = u.has_scheduled_messages; });
        bumpMessages(u.chat_id);
        break;

      // Unread reactions to our messages (0.9.5): like mentions.
      case 'updateChatUnreadReactionCount':
      case 'updateMessageUnreadReactions':
        patch(u.chat_id, function (c) { c.unread_reaction_count = u.unread_reaction_count; });
        bumpMessages(u.chat_id);
        if (forumUnread.has(u.chat_id)) refreshForumUnread(u.chat_id);
        break;

      case 'updateChatAction': {
        // "typing..." etc.: kept for a few seconds (TDLib repeats it while
        // it lasts, and sends chatActionCancel when it stops).
        const key = u.sender_id ? (u.sender_id.user_id || u.sender_id.chat_id) : 0;
        let acts = chatActions.get(u.chat_id);
        if (u.action._ === 'chatActionCancel') {
          if (acts) acts.delete(key);
        } else {
          if (!acts) chatActions.set(u.chat_id, acts = new Map());
          acts.set(key, { action: u.action._, sender: u.sender_id, until: Date.now() + 6000 });
        }
        bumpMessages(u.chat_id);
        bumpTopic(u.chat_id, topicIdOf(u));
        break;
      }

      case 'updateUserStatus': {
        const user = users.get(u.user_id);
        const wasOnline = user && user.status && user.status._ === 'userStatusOnline';
        if (user) user.status = u.status;
        // A private chat's id is the user's id: refresh its header, and the
        // chat list when its online dot comes or goes (0.9.3).
        if (chats.has(u.user_id)) {
          bumpMessages(u.user_id);
          if (wasOnline !== (u.status && u.status._ === 'userStatusOnline')) bump();
        }
        break;
      }

      // 1.7.1: Read / Unread by swiping, and the folder tabs' counts.
      case 'updateChatIsMarkedAsUnread':
        patch(u.chat_id, function (c) { c.is_marked_as_unread = u.is_marked_as_unread; });
        break;

      case 'updateUnreadChatCount':
        unreadChats.set(listKey(u.chat_list), u.unread_unmuted_count || 0);
        bump();
        break;

      case 'updateChatReadInbox':
        patch(u.chat_id, function (c) {
          c.unread_count = u.unread_count;
          c.last_read_inbox_message_id = u.last_read_inbox_message_id;
        });
        if (forumUnread.has(u.chat_id)) refreshForumUnread(u.chat_id);
        break;

      default:
        break;
    }
  }

  // Waits (up to ms) for a chat's read line to reach a message, or for
  // nothing to be left unread.
  function readLineReaches(chatId, upTo, ms) {
    const until = Date.now() + ms;
    return new Promise(function (resolve) {
      (function check() {
        const c = chats.get(chatId);
        if (!c || c.unread_count === 0 || (c.last_read_inbox_message_id || 0) >= upTo) return resolve(true);
        if (Date.now() >= until) return resolve(false);
        setTimeout(check, 100);
      })();
    });
  }

  function patch(chatId, fn) {
    const c = chats.get(chatId);
    if (!c) return;
    fn(c);
    bump();
  }

  // Asks TDLib for more chats of a list (they arrive as updates).
  // TDLib answers 404 once every chat of the list is loaded.
  async function loadChats(limit, key) {
    key = key || MAIN;
    try {
      await client.invoke({ _: 'loadChats', chat_list: chatListOf(key), limit: limit || 100 });
    } catch (err) {
      if (err && err.code === 404) allLoaded.add(key);
      else console.error('[tdl] loadChats failed:', err.message || err);
    }
    if (key === MAIN) chatsLoaded = true;
    bump();
  }

  // Reads a folder's pinned chats (folderPins), once until it changes, and
  // makes sure TDLib knows those chats.
  async function loadFolderPins(id) {
    if (folderPins.has(id)) return;
    let pins = [];
    try {
      const f = await client.invoke({ _: 'getChatFolder', chat_folder_id: id });
      pins = f.pinned_chat_ids || [];
    } catch (err) { /* folder gone: no pins */ }
    folderPins.set(id, pins);
    await Promise.all(pins.filter(function (c) { return !chats.has(c); }).map(function (c) {
      return client.invoke({ _: 'getChat', chat_id: c }).catch(function () {});
    }));
    bump();
  }

  // 1.22.0: a chat's place in a list. A chat is in the main list or in
  // the archive, never both (Telegram's apps agree); one that has both
  // here counts as archived, and the first such case is logged with the
  // update that made it (noteBoth), to find where the main place came from.
  function placeIn(c, key) {
    const ps = c.positions || [];
    if (key === MAIN && ps.some(function (p) { return p.list._ === 'chatListArchive' && p.order !== '0'; })) return null;
    return ps.find(function (p) { return listKey(p.list) === key && p.order !== '0'; }) || null;
  }
  let bothLogged = 0;
  function noteBoth(c, via) {
    if (bothLogged >= 5) return;
    const ps = c.positions || [];
    const main = ps.find(function (p) { return p.list._ === 'chatListMain'; });
    const arch = ps.find(function (p) { return p.list._ === 'chatListArchive'; });
    if (!main || !arch) return;
    bothLogged++;
    // check-server: ok (no ids or names: the update's kind and the orders' types)
    console.warn('[lists] a chat is in both main and archive after ' + via + ' (main order ' + typeof main.order + ' ' + (main.order === '0' ? 'zero' : 'set') + ', archive order ' + typeof arch.order + ')');
  }

  // Pinned chats of a list, in their order.
  function pinnedIds(key) {
    if (/^folder:\d+$/.test(key) && folderPins.has(Number(key.slice(7)))) {
      return folderPins.get(Number(key.slice(7))).filter(function (c) { return chats.has(c); });
    }
    const out = [];
    chats.forEach(function (c) {
      const pos = placeIn(c, key);
      if (pos && pos.is_pinned) out.push({ id: c.id, order: BigInt(pos.order) });
    });
    out.sort(function (a, b) { return a.order < b.order ? 1 : a.order > b.order ? -1 : 0; });
    return out.map(function (x) { return x.id; });
  }

  function listChatCount(key) {
    let n = 0;
    chats.forEach(function (c) {
      if (placeIn(c, key)) n++;
    });
    return n;
  }

  // Waits until the auth state is something other than `fromType`, or the timeout.
  function waitForAuthChange(fromType) {
    if (authState._ !== fromType) return Promise.resolve(authState);
    return new Promise(function (resolve) {
      const timer = setTimeout(function () {
        events.off('auth', onAuth);
        resolve(authState);
      }, AUTH_WAIT_MS);
      function onAuth(state) {
        if (state._ === fromType) return;
        clearTimeout(timer);
        events.off('auth', onAuth);
        resolve(state);
      }
      events.on('auth', onAuth);
    });
  }

  // Our membership status in a group or channel, or null if unknown.
  function memberStatus(chat) {
    const t = chat.type || {};
    if (t._ === 'chatTypeBasicGroup') {
      const bg = basicGroups.get(t.basic_group_id);
      return bg ? bg.status : null;
    }
    if (t._ === 'chatTypeSupergroup') {
      const sg = supergroups.get(t.supergroup_id);
      return sg ? sg.status : null;
    }
    return null;
  }

  // A person's profile photos, newest first (1.13.2: all of them, 100 a
  // time, 500 at most; it stopped at 100).
  async function allProfilePhotos(userId) {
    const all = [];
    for (let offset = 0; offset < 500; offset += 100) {
      const r = await client.invoke({ _: 'getUserProfilePhotos', user_id: userId, offset: offset, limit: 100 });
      const got = r.photos || [];
      all.push.apply(all, got);
      if (got.length < 100 || all.length >= (r.total_count || 0)) break;
    }
    return all;
  }

  // Unread mentions or reactions of a chat: message ids, oldest first (at
  // most 100). If Telegram finds none while the chat still counts some, the
  // count is stale: it's cleared (readAll), so the button goes away.
  // topic (1.0.0): a forum topic's id, to search only there; a stale count
  // is then cleared with the topic's own call (readAllForumTopic...).
  async function unreadOf(chatId, filter, countField, readAll, topic) {
    let ids = [];
    try {
      const q = {
        _: 'searchChatMessages', chat_id: chatId, query: '', from_message_id: 0, offset: 0, limit: 100,
        filter: { _: filter }
      };
      if (topic) q.topic_id = { _: 'messageTopicForum', forum_topic_id: topic };
      const r = await client.invoke(q);
      ids = r.messages.map(function (m) { return m.id; }).sort(function (a, b) { return a - b; });
    } catch (err) {
      console.error('[tdl] ' + filter + ' search failed:', err.message || err);
      return [];
    }
    if (ids.length) return ids;
    if (topic) {
      const t = await client.invoke({ _: 'getForumTopic', chat_id: chatId, forum_topic_id: topic }).catch(function () { return null; });
      if (t && t[countField] > 0) {
        await client.invoke({ _: readAll.replace('readAllChat', 'readAllForumTopic'), chat_id: chatId, forum_topic_id: topic }).catch(function () {});
      }
      return ids;
    }
    const chat = chats.get(chatId);
    if (chat && chat[countField] > 0) {
      await client.invoke({ _: readAll, chat_id: chatId }).catch(function () {});
    }
    return ids;
  }

  // One page of history: of the whole chat, of a forum topic
  // (thread.topic: forum_topic_id) or of a message thread (thread.root: the
  // thread's first message, e.g. a channel post's comments). TDLib's three
  // calls take the same paging arguments.
  // A history request; the messages' topics are noted (1.4.3).
  // getMessageAvailableReactions, kept per chat (1.10.4: also when it
  // answers after the menu stopped waiting).
  // (1.20.1) A reaction's key, as the app's pills name it: the emoji, or
  // 'custom:<id>' for a custom emoji ('' for others).
  function reactionKey(type) {
    if (!type) return '';
    if (type._ === 'reactionTypeEmoji') return type.emoji;
    if (type._ === 'reactionTypeCustomEmoji') return 'custom:' + type.custom_emoji_id;
    return '';
  }

  function fetchReactions(chatId, messageId) {
    const pending = reactionLists.get(chatId);
    if (pending && pending.job && Date.now() - pending.asked < 30000) return pending.job;
    const job = client.invoke({ _: 'getMessageAvailableReactions', chat_id: chatId, message_id: messageId, row_size: 6 }).then(function (r) {
      const out = [], custom = [];
      const me = users.get(myId);
      const premium = !!(me && me.premium);
      [r.top_reactions, r.recent_reactions, r.popular_reactions].forEach(function (list) {
        (list || []).forEach(function (a) {
          if (!a.type || (a.needs_premium && !premium)) return;
          // (1.20.1: custom emoji ones too, kept apart for the app's grid)
          if (a.type._ === 'reactionTypeCustomEmoji') {
            const id = String(a.type.custom_emoji_id);
            if (custom.indexOf(id) === -1) custom.push(id);
            return;
          }
          if (a.needs_premium || a.type._ !== 'reactionTypeEmoji') return;
          if (out.indexOf(a.type.emoji) === -1) out.push(a.type.emoji);
        });
      });
      // (1.22.1: all of them: Telegram has some 75 regular ones, and the
      // first 40 left a different few out each time)
      const list = out.slice(0, 150);
      if (list.length || custom.length) {
        reactionLists.set(chatId, { at: Date.now(), list: list, custom: custom.slice(0, 40), any: !!r.allow_custom_emoji && premium });
        if (reactionLists.size > 100) reactionLists.delete(reactionLists.keys().next().value);
      } else {
        reactionLists.delete(chatId);
      }
      return list;
    }, function () {
      const now = reactionLists.get(chatId);
      if (now && now.job === job) reactionLists.delete(chatId);
      return [];
    });
    const was = reactionLists.get(chatId);
    reactionLists.set(chatId, { at: was && was.list ? was.at : 0, list: was && was.list, job: job, asked: Date.now() });
    return job;
  }

  async function historyInvoke(chatId, thread, from, offset, limit) {
    const r = await client.invoke(historyRequest(chatId, thread, from, offset, limit));
    if (gone.size && r.messages) r.messages = r.messages.filter(function (m) { return !m || !isGone(m.chat_id, m.id); });
    noteTopics(chatId, r.messages);
    return r;
  }

  // 1.18.1: an admin log event as words ({ text, detail }), in Telegram's
  // words (Channel.AdminLog.* of its language packs).
  function nameOf(id) { return id ? (users.get(id) || {}).name || tr('Unknown') : ''; }
  function eventLine(a, who, channel, tg) {
    const st = function (s) { return s && s._ || ''; };
    const link = function (l) { return l && l.invite_link ? l.invite_link.replace(/^https:\/\//, '') : ''; };
    const lead = function (text) { return who ? who + ' ' + text : text; };
    switch (a._) {
      case 'chatEventMessageEdited': return { text: tr('%@ edited message:', who), detail: msgText(a.new_message) };
      case 'chatEventMessageDeleted': return { text: tr('%@ deleted message:', who), detail: msgText(a.message) };
      case 'chatEventMessagePinned': return { text: tr('%@ pinned message:', who), detail: msgText(a.message) };
      case 'chatEventMessageUnpinned': return { text: tr('%@ unpinned message', who) };
      case 'chatEventPollStopped': return { text: tr('%@ stopped poll', who) };
      case 'chatEventMemberJoined': return { text: tr('%@ joined the group', who) };
      case 'chatEventMemberJoinedByInviteLink': return { text: tr('%1$@ joined via invite link %2$@', who, link(a.invite_link)) };
      case 'chatEventMemberJoinedByRequest':
        return { text: a.invite_link ? tr('%1$@ joined via invite link %2$@, approved by %3$@', who, link(a.invite_link), nameOf(a.approver_user_id))
          : tr('%1$@ joined via public request, approved by %2$@', who, nameOf(a.approver_user_id)) };
      case 'chatEventMemberInvited': return { text: lead(tr('invited %1$@', nameOf(a.user_id))) };
      case 'chatEventMemberLeft': return { text: tr('%@ left the group', who) };
      case 'chatEventMemberPromoted': {
        const was = st(a.old_status), now = st(a.new_status), name = nameOf(a.user_id);
        if (now === 'chatMemberStatusCreator') return { text: lead(tr('transferred ownership to %1$@', name)) };
        if (now === 'chatMemberStatusAdministrator' && was !== 'chatMemberStatusAdministrator') return { text: lead(tr('promoted %1$@', name)) };
        if (was === 'chatMemberStatusAdministrator' && now !== 'chatMemberStatusAdministrator') return { text: lead(tr('demoted %1$@', name)) };
        return { text: lead(tr('changed privileges for %1$@', name)) };
      }
      case 'chatEventMemberRestricted': {
        const was = st(a.old_status), now = st(a.new_status);
        const name = a.member_id && a.member_id.user_id ? nameOf(a.member_id.user_id) : a.member_id ? (chats.get(a.member_id.chat_id) || {}).title || '' : '';
        if (now === 'chatMemberStatusBanned') return { text: lead(tr('banned %1$@', name)) };
        if (was === 'chatMemberStatusBanned') return { text: lead(tr('unbanned %1$@', name)) };
        const until = now === 'chatMemberStatusRestricted' && a.new_status.restricted_until_date ? a.new_status.restricted_until_date : 0;
        return { text: lead(tr('changed restrictions for %1$@', name)),
          detail: now === 'chatMemberStatusRestricted' ? (until ? tr('until %@', dayLabel(until) + ' ' + timeOfDay(until)) : tr('indefinitely')) : '' };
      }
      case 'chatEventMemberTagChanged': return { text: lead(tr('changed member tag for %1$@: %2$@', nameOf(a.user_id), a.new_tag || '')) };
      case 'chatEventAvailableReactionsChanged': {
        const now = a.new_available_reactions || {};
        if (now._ === 'chatAvailableReactionsAll') return { text: tr('%1$@ enabled all reactions', who) };
        const list = (now.reactions || []).map(function (r) { return r.emoji || (r.type && r.type.emoji) || ''; }).filter(Boolean);
        return list.length ? { text: tr('%1$@ updated the list of allowed reactions to: %2$@', who, list.join(' ')) } : { text: tr('%1$@ disabled reactions', who) };
      }
      case 'chatEventDescriptionChanged':
        return { text: channel ? tr('%@ edited channel description', who) : tr('%@ edited the group description:', who), detail: a.new_description || '' };
      case 'chatEventLinkedChatChanged': {
        const other = (chats.get(a.new_linked_chat_id || a.old_linked_chat_id) || {}).title || '';
        if (channel) return { text: a.new_linked_chat_id ? tr('%1$@ made %2$@ the discussion group for this channel', who, other) : tr('%1$@ removed the discussion group %2$@', who, other) };
        return { text: a.new_linked_chat_id ? tr('%1$@ linked this group to %2$@', who, other) : tr('%1$@ unlinked this group from %2$@', who, other) };
      }
      case 'chatEventMessageAutoDeleteTimeChanged':
        return { text: a.new_message_auto_delete_time ? tr('%1$@ set auto-delete timer to %2$@', who, durationWords(a.new_message_auto_delete_time)) : tr('%1$@ disabled auto-delete timer', who) };
      case 'chatEventPhotoChanged':
        return { text: channel ? lead(a.new_photo ? tr('Channel photo updated') : tr('Channel photo removed'))
          : a.new_photo ? tr('%@ changed the group photo', who) : tr('%@ removed the group photo', who) };
      case 'chatEventSlowModeDelayChanged':
        return { text: a.new_slow_mode_delay ? tr('%1$@ set the slow mode timer to %2$@', who, durationWords(a.new_slow_mode_delay)) : tr('%@ disabled the slow mode', who) };
      case 'chatEventTitleChanged':
        return { text: channel ? lead(tr('Channel name changed to "%@"', a.new_title)) : tr('%@ changed the group name to "%@"', who, a.new_title) };
      case 'chatEventUsernameChanged':
        if (!a.new_username) return { text: channel ? tr('%@ removed channel link', who) : tr('%@ removed group link', who) };
        return { text: channel ? tr('%@ changed channel link:', who) : tr('%@ changed group link:', who), detail: 't.me/' + a.new_username };
      case 'chatEventHasProtectedContentToggled':
        return { text: a.has_protected_content ? tr('%@ restricted message forwarding', who) : tr('%@ allowed message forwarding', who) };
      case 'chatEventInvitesToggled': return { text: a.can_invite_users ? tr('%@ enabled group invites', who) : tr('%@ disabled group invites', who) };
      case 'chatEventIsAllHistoryAvailableToggled':
        return { text: a.is_all_history_available ? tr('%@ made the group history visible for new members', who) : tr('%@ made the group history hidden for new members', who) };
      case 'chatEventSignMessagesToggled': return { text: a.sign_messages ? tr('%@ enabled signatures', who) : tr('%@ disabled signatures', who) };
      case 'chatEventInviteLinkEdited': return { text: tr('%1$@ edited invite link %2$@', who, link(a.new_invite_link)) };
      case 'chatEventInviteLinkRevoked': return { text: tr('%1$@ revoked invite link %2$@', who, link(a.invite_link)) };
      case 'chatEventInviteLinkDeleted': return { text: tr('%1$@ deleted the invite link %2$@', who, link(a.invite_link)) };
      case 'chatEventVideoChatCreated': return { text: channel ? tr('%1$@ started a live stream', who) : tr('%1$@ started a video chat', who) };
      case 'chatEventVideoChatEnded': return { text: channel ? tr('%1$@ ended the live stream', who) : tr('%1$@ ended the video chat', who) };
      case 'chatEventIsForumToggled': return { text: a.is_forum ? tr('%1$@ enabled topics', who) : tr('%1$@ disabled topics', who) };
      case 'chatEventForumTopicCreated': return { text: tr('%1$@ created topic %2$@', who, a.topic_info ? a.topic_info.name : '') };
      case 'chatEventForumTopicDeleted': return { text: tr('%1$@ deleted topic %2$@', who, a.topic_info ? a.topic_info.name : '') };
      case 'chatEventForumTopicEdited':
        return { text: tr('%1$@ renamed topic %2$@ to %3$@', who, a.old_topic_info ? a.old_topic_info.name : '', a.new_topic_info ? a.new_topic_info.name : '') };
      case 'chatEventForumTopicToggleIsClosed': {
        const ti = a.topic_info || {};
        return { text: ti.is_closed ? tr('%1$@ closed topic %2$@', who, ti.name || '') : tr('%1$@ reopened topic %2$@', who, ti.name || '') };
      }
      case 'chatEventForumTopicToggleIsHidden': {
        const ti = a.topic_info || {};
        return { text: ti.is_hidden ? tr('%1$@ hid topic %2$@', who, ti.name || '') : tr('%1$@ unhid topic %2$@', who, ti.name || '') };
      }
      case 'chatEventForumTopicPinned': {
        const ti = a.new_topic_info || a.old_topic_info || {};
        return { text: a.new_topic_info ? tr('%1$@ pinned topic %2$@', who, ti.name || '') : tr('%1$@ unpinned topic %2$@', who, ti.name || '') };
      }
      default: return { text: tr('%@ changed the settings', who) };
    }
  }

  // 1.18.1: supergroups made from basic groups: chat id -> the basic
  // group's chat id (0: none), and the old messages handed out.
  const upgradedChats = new Map();
  const oldMessages = new Map();   // supergroup chat id -> Set of ids

  async function upgradedFrom(chatId) {
    if (upgradedChats.has(chatId)) return upgradedChats.get(chatId);
    const c = chats.get(chatId);
    const t = c && c.type;
    let old = 0;
    if (t && t._ === 'chatTypeSupergroup' && !t.is_channel) {
      const full = await client.invoke({ _: 'getSupergroupFullInfo', supergroup_id: t.supergroup_id }).catch(function () { return null; });
      if (!full) return 0;   // (asked again next time)
      if (full.upgraded_from_basic_group_id) {
        const chat = await client.invoke({ _: 'createBasicGroupChat', basic_group_id: full.upgraded_from_basic_group_id, force: false })
          .catch(function () { return null; });
        old = chat ? chat.id : 0;
      }
    }
    upgradedChats.set(chatId, old);
    if (old) upgradedTo.set(old, chatId);
    return old;
  }

  function noteOld(chatId, messages) {
    if (!messages.length) return;
    if (!oldMessages.has(chatId)) oldMessages.set(chatId, new Set());
    const set = oldMessages.get(chatId);
    messages.forEach(function (m) { set.add(m.id); });
  }

  // Whether an id is the old group's: handed out before, or not a message
  // of the supergroup but one of the old group (after a restart).
  async function isOldMessage(chatId, old, id) {
    if (oldMessages.has(chatId) && oldMessages.get(chatId).has(id)) return true;
    const here = await client.invoke({ _: 'getMessage', chat_id: chatId, message_id: id }).catch(function () { return null; });
    if (here) return false;
    const there = await client.invoke({ _: 'getMessage', chat_id: old, message_id: id }).catch(function () { return null; });
    return !!there;
  }

  // `page` is newest first. If its oldest message is part of an album, adds
  // the album's older items, so a page (or older batch) never starts in the
  // middle of an album and the album shows as one bubble. Albums have at
  // most 10 items.
  async function completeAlbum(chatId, page, thread) {
    const oldest = page[page.length - 1];
    if (!oldest || !oldest.media_album_id || oldest.media_album_id === '0') return;
    const r = await historyInvoke(chatId, thread, oldest.id, 0, 11)
      .catch(function () { return { messages: [] }; });
    for (const m of r.messages) {
      if (m.id >= oldest.id) continue;
      if (m.media_album_id !== oldest.media_album_id) break;
      page.push(m);
    }
  }

  // Text with mentions by id (1.4.1): for each picked person (in order),
  // their first name as a whole word after the previous one becomes a
  // textEntityTypeMentionName (a link to them that notifies them, like
  // Telegram's apps make for people without a @username). A name that was
  // deleted from the text is skipped. Offsets are UTF-16, like JS strings.
  // format (1.6.0): formatting chosen before sending (TDLib textEntity
  // objects, checked by the server's parseFormat), kept as they are.
  function withMentions(text, ids, format) {
    const entities = (format || []).slice();
    let from = 0;
    (ids || []).slice(0, 20).forEach(function (id) {
      const u = users.get(id);
      const name = u ? (u.first || u.name || '') : '';
      if (!name) return;
      for (let at = text.indexOf(name, from); at !== -1; at = text.indexOf(name, at + 1)) {
        const before = at > 0 ? text.charAt(at - 1) : '';
        const after = text.charAt(at + name.length);
        if (/[\p{L}\p{N}_]/u.test(before) || /[\p{L}\p{N}_]/u.test(after)) continue;
        entities.push({ _: 'textEntity', offset: at, length: name.length, type: { _: 'textEntityTypeMentionName', user_id: id } });
        from = at + name.length;
        return;
      }
    });
    return entities.length ? { _: 'formattedText', text: text, entities: entities } : { _: 'formattedText', text: text };
  }

  const reactionLists = new Map();   // chat id -> { at, list } (availableReactions)

  // Pack covers asked for (1.4.4): set id -> a sticker whose picture can be
  // drawn (one with an image thumbnail, else the first), or null.
  const setCovers = new Map();
  let fetchingCovers = false;
  async function fetchSetCovers(ids) {
    if (fetchingCovers || !ids.length) return;
    fetchingCovers = true;
    try {
      for (const id of ids.slice(0, 40)) {
        if (closed) break;
        const s = await client.invoke({ _: 'getStickerSet', set_id: id }).catch(function () { return null; });
        const list = s && s.stickers ? s.stickers : [];
        const drawable = list.find(function (st) {
          return st.format._ !== 'stickerFormatTgs' || (st.thumbnail && /^thumbnailFormat(Webp|Jpeg|Png)$/.test(st.thumbnail.format._));
        });
        setCovers.set(id, drawable || null);
      }
      bump();
    } finally {
      fetchingCovers = false;
    }
  }

  // A group's members (user ids), for @ suggestions by name (1.4.0): a
  // basic group's all, a supergroup's 200 most recent. Kept 10 minutes.
  const memberLists = new Map();
  const offeredMembers = new Set();   // 1.10.7: who Add Members offered
  const offeredInvites = new Set();   // 1.21.0: invite links linkTarget showed
  async function memberIds(chatId) {
    const hit = memberLists.get(chatId);
    if (hit && Date.now() - hit.at < 10 * 60 * 1000) return hit.ids;
    const chat = chats.get(chatId);
    let ids = [];
    try {
      if (chat && chat.type._ === 'chatTypeBasicGroup') {
        const f = await client.invoke({ _: 'getBasicGroupFullInfo', basic_group_id: chat.type.basic_group_id });
        ids = (f.members || []).map(function (m) { return m.member_id && m.member_id.user_id; }).filter(Boolean);
      } else if (chat && chat.type._ === 'chatTypeSupergroup' && !chat.type.is_channel) {
        const r = await client.invoke({ _: 'getSupergroupMembers', supergroup_id: chat.type.supergroup_id,
          filter: { _: 'supergroupMembersFilterRecent' }, offset: 0, limit: 200 });
        ids = (r.members || []).map(function (m) { return m.member_id && m.member_id.user_id; }).filter(Boolean);
      }
    } catch (err) { /* none: Telegram's search alone */ }
    memberLists.set(chatId, { at: Date.now(), ids: ids });
    while (memberLists.size > 30) memberLists.delete(memberLists.keys().next().value);
    return ids;
  }

  // Resolves when the message with this temporary id was sent or failed,
  // or after SEND_CONFIRM_MS.
  // ---- stickers and GIFs (1.1.0) ----
  // What the sticker / GIF picker offered this session: file id -> { kind:
  // 'sticker' | 'gif', item }. Sending takes only these, so a page can't
  // send other files of the session as stickers. GIF search results: query
  // id -> Map(result id -> animation).
  const offered = new Map();
  const inlineQueries = new Map();
  let gifBotId = null;

  function offer(kind, item, file) {
    if (!file) return;
    offered.delete(file.id);
    offered.set(file.id, { kind: kind, item: item });
    while (offered.size > 3000) offered.delete(offered.keys().next().value);
  }

  // Resolves with the sent message's id (1.3.1), or the temporary one
  // when Telegram didn't confirm in time.
  function waitForSent(tempId) {
    if (sendResults.has(tempId)) return Promise.resolve(sendResults.get(tempId));
    return new Promise(function (resolve) {
      const timer = setTimeout(done, SEND_CONFIRM_MS);
      function onSent(id) {
        if (id === tempId) done();
      }
      function done() {
        clearTimeout(timer);
        events.off('sent', onSent);
        resolve(sendResults.has(tempId) ? sendResults.get(tempId) : tempId);
      }
      events.on('sent', onSent);
    });
  }

  // Sends an auth request and waits for the state to move on.
  // Throws a TDLib error (e.g. PHONE_CODE_INVALID) so the form can show it.
  async function authStep(request) {
    const before = authState._;
    await client.invoke(request);
    return waitForAuthChange(before);
  }

  return {
    events,

    // Resolves once TDLib has opened its database and reported a real state.
    started() {
      return waitForAuthChange(INIT_STATE);
    },

    isClosed() {
      return closed;
    },

    async close() {
      if (!closed) await client.close().catch(function () {});
    },

    getAuthState() {
      return authState;
    },

    // Telegram's countries (1.14.0, for the app's login): [{ iso, name,
    // flag, codes }], hidden ones left out.
    async countries() {
      const r = await client.invoke({ _: 'getCountries' });
      return (r.countries || []).filter(function (c) { return !c.is_hidden && c.calling_codes && c.calling_codes.length; })
        .map(function (c) { return { iso: c.country_code, name: c.english_name || c.name, flag: c.flag_emoji || '', codes: c.calling_codes }; });
    },

    // Seconds until the code may be sent again (Telegram's timeout).
    resendIn() {
      const info = authState._ === 'authorizationStateWaitCode' && authState.code_info;
      if (!info || !info.next_type) return 0;
      return Math.max(0, Math.ceil((info.timeout || 0) - (Date.now() - codeAt) / 1000));
    },

    isReady() {
      return authState._ === 'authorizationStateReady';
    },

    // Resolves once the login state changes from `from` (an auth update
    // after a login step: TDLib answers the step first, the new state comes
    // a moment later), or after ms.
    waitForAuthChange(from, ms) {
      if (authState !== from) return Promise.resolve();
      return new Promise(function (resolve) {
        const done = function () {
          clearTimeout(timer);
          events.removeListener('auth', done);
          resolve();
        };
        const timer = setTimeout(done, ms);
        events.on('auth', done);
      });
    },

    submitPhone(phone) {
      return authStep({ _: 'setAuthenticationPhoneNumber', phone_number: phone });
    },

    // 1.7.2: log in by scanning a QR code with Telegram on another device
    // (authorizationStateWaitOtherDeviceConfirmation, its link renewed by
    // TDLib as it expires).
    requestQr() {
      return authStep({ _: 'requestQrCodeAuthentication', other_user_ids: [] });
    },

    submitCode(code) {
      return authStep({ _: 'checkAuthenticationCode', code: code });
    },

    submitPassword(password) {
      return authStep({ _: 'checkAuthenticationPassword', password: password });
    },

    resendCode() {
      return client.invoke({ _: 'resendAuthenticationCode' });
    },

    // Ends the Telegram session. TDLib then closes the client ('closed' with loggedOut).
    async logOut() {
      sawLoggingOut = true;
      await client.invoke({ _: 'logOut' });
    },

    getVersion() {
      return version;
    },

    areChatsLoaded() {
      return chatsLoaded;
    },

    // Makes sure at least `count` chats of the main list are loaded (if there
    // are that many). Returns true if there may be more after them.
    async ensureChats(count, key) {
      key = key || MAIN;
      if (/^folder:\d+$/.test(key)) await loadFolderPins(Number(key.slice(7)));
      for (let i = 0; i < 5 && !allLoaded.has(key) && listChatCount(key) < count; i++) {
        await loadChats(Math.max(20, count - listChatCount(key) + 10), key);
      }
      return !allLoaded.has(key) || listChatCount(key) > count;
    },

    // The logged-in user, for the sidebar: { id, name, username, phone,
    // photo, accent }, or null if not known yet.
    me() {
      const u = users.get(myId);
      if (!u) return null;
      return {
        id: myId, name: u.name, first: u.first, last: u.last, username: u.username,
        editableUsername: u.editableUsername || '', phone: u.phone, photo: u.photo, accent: u.accent,
        bioMax: bioMax, premium: !!u.premium
      };
    },

    // Our contacts, for picking group members: [{ id, name, photo, accent }],
    // sorted by name.
    async contacts() {
      let ids = [];
      try {
        ids = (await client.invoke({ _: 'getContacts' })).user_ids;
      } catch (err) { /* none */ }
      return ids.map(function (id) {
        const u = users.get(id);
        return u && !u.deleted ? { id: id, name: u.name, photo: u.photo, accent: u.accent } : null;
      }).filter(Boolean).sort(function (a, b) { return a.name.localeCompare(b.name); });
    },

    // 1.10.7: may we add members here? The owner, admins with the right,
    // and members of a group whose permissions let them (not channels).
    canAddMembers(chat) {
      const s = memberStatus(chat);
      const t = chat.type || {};
      if (!s || (t._ !== 'chatTypeBasicGroup' && t._ !== 'chatTypeSupergroup')) return false;
      if (s._ === 'chatMemberStatusCreator') return !!s.is_member;
      if (s._ === 'chatMemberStatusAdministrator') return !!(s.rights && s.rights.can_invite_users);
      if (t.is_channel) return false;
      const perms = chat.permissions || {};
      if (s._ === 'chatMemberStatusMember') return !!perms.can_invite_users;
      if (s._ === 'chatMemberStatusRestricted') return !!(s.is_member && s.permissions && s.permissions.can_invite_users && perms.can_invite_users);
      return false;
    },

    // 1.10.7: who may be added to a group: people and bots from our chats
    // (the most recent first), then contacts, and with a query also
    // Telegram's search (names, @usernames); members we know are left out.
    // [{ id, name, accent, photo, username, bot }]. Only these may be
    // added afterwards (offeredMembers).
    async memberCandidates(chat, query) {
      const q = String(query || '').trim().toLowerCase().replace(/^@/, '');
      const ids = [];
      const add = function (id) { if (id && ids.indexOf(id) === -1) ids.push(id); };
      const userOf = function (c) { return c && c.type && c.type._ === 'chatTypePrivate' ? c.type.user_id : 0; };
      if (q) {
        (await this.searchChats(q, 30)).forEach(function (c) { add(userOf(c)); });
        if (q.length >= 3) {
          const r = await client.invoke({ _: 'searchPublicChats', query: q }).catch(function () { return { chat_ids: [] }; });
          r.chat_ids.forEach(function (id) { add(userOf(chats.get(id))); });
        }
      }
      this.getChats(400).forEach(function (c) { add(userOf(c)); });
      (await this.contacts()).forEach(function (c) { add(c.id); });
      const inIt = new Set(await memberIds(chat.id));
      const out = [];
      ids.forEach(function (id) {
        const u = users.get(id);
        if (!u || u.deleted || id === myId || inIt.has(id)) return;
        if (q) {
          const name = u.name.toLowerCase();
          const hit = name.indexOf(q) === 0 || name.indexOf(' ' + q) !== -1 || (u.username && u.username.toLowerCase().indexOf(q) === 0);
          if (!hit) return;
        }
        offeredMembers.add(id);
        out.push({ id: id, name: u.name, accent: u.accent, photo: u.photo, username: u.username, bot: u.isBot });
      });
      while (offeredMembers.size > 3000) offeredMembers.delete(offeredMembers.values().next().value);
      return out.slice(0, 300);
    },

    // 1.10.7: adds people offered by memberCandidates (never others) to
    // a group. { added, failed } (failed: privacy settings, already in...).
    async addMembers(chat, userIds) {
      if (!this.canAddMembers(chat)) throw new UserError(tr('You can\u2019t add members here.'));
      const ids = userIds.filter(function (id) { return offeredMembers.has(id); }).slice(0, 50);
      if (!ids.length) throw new UserError(tr('Pick the people to add.'));
      countAction();
      let failed = 0;
      if ((chat.type || {})._ === 'chatTypeSupergroup') {
        const r = await client.invoke({ _: 'addChatMembers', chat_id: chat.id, user_ids: ids });
        failed = r && r.failed_to_add_members ? r.failed_to_add_members.length : 0;
      } else {
        for (const id of ids) {
          try {
            const r = await client.invoke({ _: 'addChatMember', chat_id: chat.id, user_id: id, forward_limit: 0 });
            if (r && r.failed_to_add_members && r.failed_to_add_members.length) failed++;
          } catch (err) { failed++; }
        }
      }
      return { added: ids.length - failed, failed: failed };
    },

    // 1.11.0: our user id (0 until Telegram has said).
    myUserId() {
      return myId;
    },

    // 1.11.0: who reacted to a message, where Telegram tells it (groups,
    // not channels): { items: [{ sender (a message-like { sender_id }),
    // emoji ('' for a custom one), date }], next ('' at the end) }.
    async addedReactions(chatId, messageId, offset) {
      const r = await client.invoke({ _: 'getMessageAddedReactions', chat_id: chatId, message_id: messageId,
        reaction_type: null, offset: offset || '', limit: 50 });
      return {
        items: (r.reactions || []).map(function (a) {
          return { sender: { sender_id: a.sender_id }, emoji: reactionKey(a.type), date: a.date };
        }),
        next: r.next_offset || ''
      };
    },

    // 1.20.0: custom emoji's stickers, asked for in batches of 200 (one
    // getCustomEmojiStickers) and kept for the session; ids as strings.
    async loadCustomEmoji(ids) {
      const want = [], waits = [];
      for (const id of new Set((ids || []).map(String))) {
        if (!/^\d{1,20}$/.test(id) || customEmoji.has(id)) continue;
        if (customAsking.has(id)) waits.push(customAsking.get(id));
        else want.push(id);
      }
      for (let i = 0; i < want.length; i += 200) {
        const part = want.slice(i, i + 200);
        const asking = client.invoke({ _: 'getCustomEmojiStickers', custom_emoji_ids: part }).then(function (r) {
          const got = new Map();
          (r.stickers || []).forEach(function (st) {
            const id = st.full_type && st.full_type.custom_emoji_id ? String(st.full_type.custom_emoji_id) : '';
            if (id) got.set(id, st);
          });
          part.forEach(function (id) { customEmoji.set(id, got.get(id) || null); });
          if (customEmoji.size > 5000) customEmoji.delete(customEmoji.keys().next().value);
        }, function () {}).then(function () { part.forEach(function (id) { customAsking.delete(id); }); });
        part.forEach(function (id) { customAsking.set(id, asking); });
        waits.push(asking);
      }
      await Promise.all(waits);
    },
    // 1.20.1: the account's custom emoji packs, for the picker (Premium):
    // [{ id, title, stickers }], in the account's order. Each pack's
    // stickers are kept 10 minutes; their custom emoji are noted, so
    // pictures and sends know them.
    async customEmojiPacks() {
      const r = await client.invoke({ _: 'getInstalledStickerSets', sticker_type: { _: 'stickerTypeCustomEmoji' } });
      const sets = (r.sets || []).filter(function (set) { return !set.is_archived; }).slice(0, 60);
      const now = Date.now();
      const out = [];
      for (let i = 0; i < sets.length; i += 6) {
        const part = await Promise.all(sets.slice(i, i + 6).map(async function (info) {
          const id = String(info.id);
          const kept = customPacks.get(id);
          if (kept && now - kept.at < 600000) return kept.pack;
          const set = await client.invoke({ _: 'getStickerSet', set_id: id }).catch(function () { return null; });
          if (!set) return null;
          const pack = { id: id, title: set.title, stickers: set.stickers || [] };
          pack.stickers.forEach(function (st) {
            const cid = st.full_type && st.full_type.custom_emoji_id ? String(st.full_type.custom_emoji_id) : '';
            if (cid) customEmoji.set(cid, st);
          });
          customPacks.set(id, { at: now, pack: pack });
          return pack;
        }));
        part.forEach(function (p) { if (p) out.push(p); });
      }
      return out;
    },
    // 1.20.1: emoji for words in the given languages (Telegram's keywords;
    // nothing changes on Telegram).
    async searchEmojis(text, langs) {
      const r = await client.invoke({ _: 'searchEmojis', text: String(text).slice(0, 64), input_language_codes: langs });
      const seen = new Set();
      return ((r && r.emoji_keywords) || []).map(function (k) { return k.emoji; }).filter(function (e) {
        if (!e || seen.has(e)) return false;
        seen.add(e);
        return true;
      });
    },
    // The kept sticker of a custom emoji (undefined: not asked yet).
    customEmojiSticker(id) {
      return customEmoji.get(String(id));
    },
    // The custom emoji in messages (text, captions, reactions).
    customEmojiIds(messages) {
      const ids = [];
      (messages || []).forEach(function (m) {
        if (!m || !m.content) return;
        const ft = m.content._ === 'messageText' ? m.content.text : m.content.caption;
        ((ft && ft.entities) || []).forEach(function (e) {
          if (e.type && e.type._ === 'textEntityTypeCustomEmoji') ids.push(String(e.type.custom_emoji_id));
        });
        const r = m.interaction_info && m.interaction_info.reactions && m.interaction_info.reactions.reactions;
        (r || []).forEach(function (x) {
          if (x.type && x.type._ === 'reactionTypeCustomEmoji') ids.push(String(x.type.custom_emoji_id));
        });
      });
      return ids;
    },

    // 1.19.1: who left a message's reactions, for faces on small pills
    // whose recent senders Telegram hasn't sent yet. Fetched in the
    // background for the newest few such messages (the chat is bumped
    // when they come); reactorsOf answers from what's kept.
    reactionSig(m) {
      const list = m.interaction_info && m.interaction_info.reactions && m.interaction_info.reactions.reactions;
      return (list || []).map(function (r) { return (reactionKey(r.type) || r.type._) + '=' + r.total_count; }).join(',');
    },
    reactorsOf(chatId, m) {
      const kept = reactorsCache.get(chatId + ':' + m.id);
      return kept && kept !== 'asking' && kept.sig === this.reactionSig(m) ? kept.byEmoji : null;
    },
    fillReactors(chatId, messages) {
      const chat = chats.get(chatId);
      if (!chat || !chat.type || chat.type._ === 'chatTypePrivate' || chat.type._ === 'chatTypeSecret' ||
          (chat.type._ === 'chatTypeSupergroup' && chat.type.is_channel)) return;
      const self = this;
      let asked = 0;
      for (let i = messages.length - 1; i >= 0 && asked < 6; i--) {
        const m = messages[i];
        const info = m && m.interaction_info && m.interaction_info.reactions;
        if (!info || !info.can_get_added_reactions || !info.reactions || !info.reactions.length) continue;
        const total = info.reactions.reduce(function (n, r) { return n + (r.total_count || 0); }, 0);
        if (total >= 4) continue;
        const missing = info.reactions.some(function (r) {
          return reactionKey(r.type) && (r.recent_sender_ids || []).length < r.total_count;
        });
        if (!missing) continue;
        const key = chatId + ':' + m.id, sig = self.reactionSig(m);
        const kept = reactorsCache.get(key);
        if (kept === 'asking' || (kept && kept.sig === sig)) continue;
        asked++;
        reactorsCache.set(key, 'asking');
        client.invoke({ _: 'getMessageAddedReactions', chat_id: chatId, message_id: m.id, reaction_type: null, offset: '', limit: 10 })
          .then(function (r) {
            const byEmoji = {};
            (r.reactions || []).forEach(function (a) {
              const k = reactionKey(a.type);
              if (k) (byEmoji[k] = byEmoji[k] || []).push(a.sender_id);
            });
            reactorsCache.set(key, { sig: sig, byEmoji: byEmoji });
            if (reactorsCache.size > 2000) reactorsCache.delete(reactorsCache.keys().next().value);
            bumpMessages(chatId);
          }, function () {
            reactorsCache.set(key, { sig: sig, byEmoji: {} });
          });
      }
    },

    // 1.10.7: who read our message in a small group, and when (Telegram
    // tells it only for recent messages): [{ id, name, accent, photo, date }],
    // the latest first.
    async messageViewers(chatId, messageId) {
      const r = await client.invoke({ _: 'getMessageViewers', chat_id: chatId, message_id: messageId });
      return (r.viewers || []).map(function (v) {
        const u = users.get(v.user_id) || {};
        return { id: v.user_id, name: u.name || tr('Deleted account'), accent: u.accent, photo: u.photo, date: v.view_date };
      }).sort(function (a, b) { return b.date - a.date; });
    },

    // Creates a group with these members (may be none). Returns { chatId,
    // failed }: failed = how many couldn't be added (their privacy settings).
    async createGroup(title, userIds) {
      countCreate();
      const r = await client.invoke({ _: 'createNewBasicGroupChat', user_ids: userIds, title: title, message_auto_delete_time: 0 });
      const failed = r.failed_to_add_members ? r.failed_to_add_members.failed_to_add_members.length : 0;
      return { chatId: r.chat_id, failed: failed };
    },

    // Creates a channel; returns its chat id.
    async createChannel(title, description) {
      countCreate();
      const chat = await client.invoke({
        _: 'createNewSupergroupChat',
        title: title,
        is_forum: false,
        is_channel: true,
        description: description,
        message_auto_delete_time: 0,
        for_import: false
      });
      return chat.id;
    },

    // Our bio (the profile's "about" text), or ''.
    async myBio() {
      try {
        const info = await client.invoke({ _: 'getUserFullInfo', user_id: myId });
        return info.bio ? info.bio.text : '';
      } catch (err) {
        return '';
      }
    },

    // Saves the profile fields that changed: { first, last, bio, username }.
    // Throws Telegram's error (e.g. USERNAME_OCCUPIED) for the first failure.
    async saveProfile(fields) {
      const me = this.me() || {};
      countAction();   // (1.18.2: it wasn't counted)
      if (fields.first !== me.first || fields.last !== me.last) {
        await client.invoke({ _: 'setName', first_name: fields.first, last_name: fields.last });
      }
      if (fields.bio !== await this.myBio()) {
        await client.invoke({ _: 'setBio', bio: fields.bio });
      }
      if (fields.username !== (me.editableUsername || '')) {
        await client.invoke({ _: 'setUsername', username: fields.username });
      }
    },

    // All our profile photos, the current one first: [{ id, full }] where
    // full is the largest size (a TDLib file). Ids are strings (int64).
    async myProfilePhotos() {
      try {
        const r = { photos: await allProfilePhotos(myId) };
        return r.photos.map(function (p) {
          const sizes = (p.sizes || []).filter(function (s) { return s.photo; })
            .sort(function (a, b) { return a.width - b.width; });
          return sizes.length ? { id: p.id, full: sizes[sizes.length - 1].photo } : null;
        }).filter(Boolean);
      } catch (err) {
        return [];
      }
    },

    // A chat's pictures for the viewer (1.6.2), newest first, at most 100:
    // a person's profile photos; a group's or channel's photo changes
    // (else its current photo). [{ full, small }] (file objects).
    async chatPhotos(chat) {
      const pick = function (p) {
        const sizes = ((p && p.sizes) || []).filter(function (s) { return s.photo; })
          .sort(function (a, b) { return a.width - b.width; });
        return sizes.length ? { full: sizes[sizes.length - 1].photo, small: sizes[0].photo } : null;
      };
      const current = chat.photo ? [{ full: chat.photo.big, small: chat.photo.small }] : [];
      try {
        if (chat.type && chat.type._ === 'chatTypePrivate') {
          const list = (await allProfilePhotos(chat.type.user_id)).map(pick).filter(Boolean);
          return list.length ? list : current;
        }
        // (1.13.2: all of them, 100 a time, 500 at most.)
        const messages = [];
        let from = 0;
        for (let i = 0; i < 5; i++) {
          const r = await client.invoke({
            _: 'searchChatMessages', chat_id: chat.id, query: '', from_message_id: from, offset: 0, limit: 100,
            filter: { _: 'searchMessagesFilterChatPhoto' }
          });
          const got = r.messages || [];
          got.forEach(function (m) { if (!messages.length || m.id < messages[messages.length - 1].id) messages.push(m); });
          if (got.length < 100 || !r.next_from_message_id) break;
          from = r.next_from_message_id;
        }
        const list = messages.map(function (m) {
          return m.content && m.content._ === 'messageChatChangePhoto' ? pick(m.content.photo) : null;
        }).filter(Boolean);
        return list.length ? list : current;
      } catch (err) {
        return current;
      }
    },

    async deleteProfilePhoto(id) {
      countAction();   // (1.18.2)
      await client.invoke({ _: 'deleteProfilePhoto', profile_photo_id: id });
    },

    // New profile photo from an uploaded image file (TDLib uploads it).
    async setProfilePhoto(path) {
      countAction();   // (1.18.2)
      await client.invoke({
        _: 'setProfilePhoto',
        photo: { _: 'inputChatPhotoStatic', photo: { _: 'inputFileLocal', path: path } },
        is_public: false
      });
    },

    // Chats matching a name: our own chats (searchChats, local), then
    // searchChatsOnServer for ones TDLib doesn't have locally. Chat objects.
    async searchChats(query, limit) {
      const ids = [];
      for (const method of ['searchChats', 'searchChatsOnServer']) {
        try {
          const r = await client.invoke({ _: method, query: query, limit: limit });
          r.chat_ids.forEach(function (id) {
            if (ids.indexOf(id) === -1) ids.push(id);
          });
        } catch (err) { /* nothing found, or offline */ }
        if (ids.length >= limit) break;
      }
      return ids.map(function (id) { return chats.get(id); }).filter(Boolean).slice(0, limit);
    },

    // Messages matching `query` in all chats of the main list, newest first.
    // offset: '' for the first page, then the returned nextOffset.
    // Search in one chat (1.4.0, `searchChatMessages`), newest first, 50 a
    // batch from `fromId` (older than it). thread: a topic or comments.
    // { messages, total, next } (next: the id to go on from, 0 = no more).
    async searchChat(chatId, query, fromId, thread) {
      const q = { _: 'searchChatMessages', chat_id: chatId, query: query, from_message_id: fromId || 0, offset: 0, limit: 50, filter: null };
      if (thread && thread.topic) q.topic_id = { _: 'messageTopicForum', forum_topic_id: thread.topic };
      if (thread && thread.root) q.topic_id = { _: 'messageTopicThread', message_thread_id: thread.root };
      const r = await client.invoke(q);
      const messages = (r.messages || []).filter(function (m) { return !fromId || m.id < fromId; });
      const next = r.next_from_message_id || (messages.length >= 50 ? messages[messages.length - 1].id : 0);
      return { messages: messages, total: Math.max(r.total_count || 0, messages.length), next: messages.length ? next : 0 };
    },

    // 1.22.0: public channels' posts with a hashtag or cashtag
    // (`searchPublicMessagesByTag`), like searchMessages' answer.
    async searchPublicTag(tag, offset, limit) {
      const r = await client.invoke({ _: 'searchPublicMessagesByTag', tag: tag, offset: offset || '', limit: limit });
      return { messages: r.messages || [], nextOffset: r.next_offset || '', total: r.total_count };
    },

    async searchMessages(query, offset, limit) {
      const r = await client.invoke({
        _: 'searchMessages',
        chat_list: { _: 'chatListMain' },
        query: query,
        offset: offset || '',
        limit: limit,
        min_date: 0,
        max_date: 0
      });
      return { messages: r.messages, nextOffset: r.next_offset || '', total: r.total_count };
    },

    getChat(chatId) {
      return chats.get(chatId) || null;
    },

    // Display name of a message's sender (a user, or a chat for channel posts).
    senderName(msg) {
      const s = msg.sender_id;
      if (!s) return '';
      if (s._ === 'messageSenderUser') {
        const u = users.get(s.user_id);
        return u ? u.name : tr('Unknown');
      }
      const c = chats.get(s.chat_id);
      return c ? c.title : '';
    },

    // Accent color id of a message's sender (for names and avatars in groups).
    // The sender's small profile photo (a TDLib file), or null.
    senderPhoto(msg) {
      const s = msg.sender_id;
      if (!s) return null;
      if (s._ === 'messageSenderUser') {
        const u = users.get(s.user_id);
        return u ? u.photo : null;
      }
      const c = chats.get(s.chat_id);
      return c && c.photo ? c.photo.small : null;
    },

    // Downloads a file of this session (waiting until it's complete) and
    // returns the TDLib file, or null if it can't be downloaded.
    async downloadFile(fileId) {
      let timer;
      const timeout = new Promise(function (resolve) {
        timer = setTimeout(function () { resolve(null); }, DOWNLOAD_TIMEOUT_MS);
      });
      const download = client.invoke({
        _: 'downloadFile',
        file_id: fileId,
        priority: 16,
        offset: 0,
        limit: 0,
        synchronous: true
      }).catch(function () { return null; });
      const file = await Promise.race([download, timeout]);
      clearTimeout(timer);
      return file && file.local && file.local.is_downloading_completed ? file : null;
    },

    // A file's current state (TDLib file: local.downloaded_size,
    // local.is_downloading_completed, size / expected_size), or null.
    async getFile(fileId) {
      try {
        return await client.invoke({ _: 'getFile', file_id: fileId });
      } catch (err) {
        return null;
      }
    },

    // Telegram's auto-download limits (the "medium" preset, which Telegram
    // apps use by default on mobile data): { video, other } in bytes. Videos,
    // GIFs and video messages up to `video`, voice messages, music and files
    // up to `other` download by themselves when auto-download is on.
    async autoDownloadLimits() {
      if (!autoLimits) {
        try {
          const p = await client.invoke({ _: 'getAutoDownloadSettingsPresets' });
          const s = p && p.medium;
          autoLimits = !s ? { video: 10 * 1024 * 1024, other: 1024 * 1024 }
            : s.is_auto_download_enabled ? { video: s.max_video_file_size || 0, other: s.max_other_file_size || 0 }
              : { video: 0, other: 0 };
        } catch (err) {
          return { video: 10 * 1024 * 1024, other: 1024 * 1024 };
        }
      }
      return autoLimits;
    },

    // Starts downloading a file in the background (media to play or open);
    // getFile shows the progress. Returns the file's state.
    async startDownload(fileId) {
      try {
        return await client.invoke({ _: 'downloadFile', file_id: fileId, priority: 24, offset: 0, limit: 0, synchronous: false });
      } catch (err) {
        return null;
      }
    },

    senderAccent(msg) {
      const s = msg.sender_id;
      if (!s) return 0;
      if (s._ === 'messageSenderUser') {
        const u = users.get(s.user_id);
        return u ? u.accent : s.user_id;
      }
      const c = chats.get(s.chat_id);
      return c ? c.accent_color_id : s.chat_id;
    },

    // "Forwarded from" name, or '' if unknown.
    forwardedFrom(msg) {
      const o = msg.forward_info && msg.forward_info.origin;
      if (!o) return '';
      switch (o._) {
        case 'messageOriginUser': {
          const u = users.get(o.sender_user_id);
          return u ? u.name : '';
        }
        case 'messageOriginHiddenUser': return o.sender_name;
        case 'messageOriginChat': {
          const c = chats.get(o.sender_chat_id);
          return c ? c.title : '';
        }
        case 'messageOriginChannel': {
          const c = chats.get(o.chat_id);
          return c ? c.title : '';
        }
        default: return '';
      }
    },

    // Muted chats get a gray unread badge. A chat either has its own setting
    // or follows the default for its kind (private chats, groups, channels).
    isMuted(chat) {
      const ns = chat.notification_settings;
      if (ns && !ns.use_default_mute_for) return ns.mute_for > 0;
      const t = chat.type ? chat.type._ : '';
      const scope = t === 'chatTypePrivate' || t === 'chatTypeSecret'
        ? 'notificationSettingsScopePrivateChats'
        : (t === 'chatTypeSupergroup' && chat.type.is_channel)
          ? 'notificationSettingsScopeChannelChats'
          : 'notificationSettingsScopeGroupChats';
      return (scopeMuteFor.get(scope) || 0) > 0;
    },

    // Why we can't send messages in a chat: { text, join } (join: a Join
    // button makes sense), or null if we can. Private chats: unless the user
    // is deleted. Channels: owners and admins who may post. Groups: owners
    // and admins, members if the group lets members write, restricted
    // members if their own permissions allow it. If our membership isn't
    // known (yet), this says null: the page shows the message box rather
    // than wrongly hiding it.
    postBlock(chat) {
      const t = chat.type || {};
      if (t._ === 'chatTypePrivate') {
        // (1.17.0) The Replies chat can't be written to: Mute / Unmute, like a channel.
        if (chat.id === repliesId) return { text: tr('You can\'t send messages here.'), join: false, mute: true };
        const u = users.get(t.user_id);
        return u && u.deleted ? { text: tr('This account is deleted.'), join: false } : null;
      }
      if (t._ === 'chatTypeSecret') return { text: tr('Secret chats aren\'t supported.'), join: false };
      const status = memberStatus(chat);
      if (!status) return null;
      const isChannel = t._ === 'chatTypeSupergroup' && t.is_channel;
      const membersMayWrite = !!(chat.permissions && chat.permissions.can_send_basic_messages);
      switch (status._) {
        case 'chatMemberStatusCreator':
          return null;
        case 'chatMemberStatusAdministrator':
          return !isChannel || (status.rights && status.rights.can_post_messages)
            ? null
            : { text: tr('Only admins with posting rights can post here.'), join: false, mute: true };
        case 'chatMemberStatusMember':
          // In a channel you only read, the bar offers Mute/Unmute (like Telegram).
          if (isChannel) return { text: tr('Only the channel\'s admins can post here.'), join: false, mute: true };
          return membersMayWrite ? null : { text: tr('Only admins can write in this group.'), join: false };
        case 'chatMemberStatusRestricted':
          if (!status.is_member) return { text: isChannel ? tr('You\'re not subscribed to this channel.') : tr('You\'re not a member of this group.'), join: true };
          return status.permissions && status.permissions.can_send_basic_messages
            ? null
            : { text: tr('You can\'t write in this group.'), join: false };
        case 'chatMemberStatusLeft':
          return { text: isChannel ? tr('You\'re not subscribed to this channel.') : tr('You\'re not a member of this group.'), join: true };
        case 'chatMemberStatusBanned':
          return { text: isChannel ? tr('You were banned from this channel.') : tr('You were removed from this group.'), join: false };
        default:
          return { text: tr('You can\'t send messages here.'), join: false };
      }
    },

    // 1.18.1: a supergroup's old basic group (0: none or not known yet),
    // and which of them holds message `id` (for actions on old messages).
    oldChatOf(chatId) { return upgradedChats.get(chatId) || 0; },
    async chatOfMessage(chatId, id) {
      const old = await upgradedFrom(chatId);
      return old && id && await isOldMessage(chatId, old, id) ? old : chatId;
    },

    // 1.18.1: what we may not send in a group (the group's permissions, and
    // ours when restricted): ['photos', 'videos', 'music', 'files', 'voice',
    // 'notes', 'stickers', 'polls', 'links'], or undefined (all allowed:
    // private chats, owners, admins, channels).
    sendLimits(chat) {
      const t = chat.type || {};
      if (t._ !== 'chatTypeBasicGroup' && !(t._ === 'chatTypeSupergroup' && !t.is_channel)) return undefined;
      const status = memberStatus(chat);
      if (!status || status._ === 'chatMemberStatusCreator' || status._ === 'chatMemberStatusAdministrator') return undefined;
      const group = chat.permissions || {};
      const own = status._ === 'chatMemberStatusRestricted' ? status.permissions || {} : null;
      const may = function (k) { return !!group[k] && (!own || !!own[k]); };
      const keys = { photos: 'can_send_photos', videos: 'can_send_videos', music: 'can_send_audios', files: 'can_send_documents',
        voice: 'can_send_voice_notes', notes: 'can_send_video_notes', stickers: 'can_send_other_messages', polls: 'can_send_polls',
        links: 'can_add_link_previews' };
      const out = Object.keys(keys).filter(function (k) { return !may(keys[k]); });
      return out.length ? out : undefined;
    },

    // Is the other person of a private chat online now? (The chat list's
    // blue dot; not for ourselves, bots or deleted accounts.)
    isOnline(chat) {
      const t = chat.type || {};
      if (t._ !== 'chatTypePrivate' || t.user_id === myId) return false;
      const u = users.get(t.user_id);
      if (!u || u.isBot || u.deleted || !u.status || u.status._ !== 'userStatusOnline') return false;
      return !u.status.expires || u.status.expires * 1000 > Date.now();
    },

    // ---- drafts (0.9.7) ----

    // A chat's draft: { text, replyTo } (replyTo: a message id or 0), or null.
    draftOf(chat) {
      const d = chat && chat.draft_message;
      const text = d && d.content && d.content._ === 'draftMessageContentText' && d.content.text ? d.content.text.text : '';
      if (!text) return null;
      const r = d.reply_to;
      // (1.20.2: `ft`, the formatted text: its formatting and custom emoji)
      return { text: text, ft: d.content.text, replyTo: r && r._ === 'inputMessageReplyToMessage' ? r.message_id : 0 };
    },

    // Saves what's in the message box as the chat's draft (Telegram keeps
    // it, so other devices see it), or clears it (empty text).
    // (1.20.2: entities = TDLib textEntity list, from parseFormat)
    async setDraft(chatId, text, replyToId, entities) {
      countAction();
      await client.invoke({
        _: 'setChatDraftMessage',
        chat_id: chatId,
        draft_message: text ? {
          _: 'draftMessage',
          reply_to: replyToId ? { _: 'inputMessageReplyToMessage', message_id: replyToId } : null,
          date: 0,
          content: { _: 'draftMessageContentText', text: { _: 'formattedText', text: text, entities: entities || [] } }
        } : null
      });
    },

    // ---- scheduled messages (0.9.5) ----

    // A chat's scheduled messages, soonest first (TDLib message objects with
    // scheduling_state). Empty when the chat has none.
    async scheduledMessages(chatId) {
      const chat = chats.get(chatId);
      if (chat && chat.has_scheduled_messages === false) return [];
      const r = await client.invoke({ _: 'getChatScheduledMessages', chat_id: chatId }).catch(function () { return { messages: [] }; });
      return (r.messages || []).slice().sort(function (a, b) {
        const da = a.scheduling_state && a.scheduling_state.send_date || 0;
        const db = b.scheduling_state && b.scheduling_state.send_date || 0;
        return da - db;
      });
    },

    // Sends a scheduled message now.
    async sendScheduledNow(chatId, messageId) {
      countAction();
      await client.invoke({ _: 'editMessageSchedulingState', chat_id: chatId, message_id: messageId, scheduling_state: null });
    },

    // ---- reactions (0.9.2) ----

    // The regular-emoji reactions we may put on a message, in Telegram's
    // order (top, recent, popular), without Premium-only ones: [emoji].
    // Custom-emoji reactions are left out (they can't be shown yet).
    // (1.4.4: kept per chat for 10 minutes, and at most 4 s waited for:
    // the message menu waited on it, up to half a minute in topics.)
    // 1.10.4: Telegram can take long to say (big forums): a chat that
    // allows only some reactions answers with them at once; others wait
    // 1.5 s at most, then get the usual list (a chat allowing all takes
    // any). The answer that comes later is kept for next time.
    async availableReactions(chatId, messageId) {
      const hit = reactionLists.get(chatId);
      if (hit && Date.now() - hit.at < 10 * 60 * 1000) return hit.list;
      const chat = chats.get(chatId);
      const allowed = chat && chat.available_reactions;
      if (allowed && allowed._ === 'chatAvailableReactionsSome') {
        const some = (allowed.reactions || []).filter(function (t) { return t && t._ === 'reactionTypeEmoji'; }).map(function (t) { return t.emoji; });
        if (!hit) fetchReactions(chatId, messageId);
        return some.slice(0, 150);
      }
      const job = hit && hit.job ? hit.job : fetchReactions(chatId, messageId);
      let timer = null;
      const list = await Promise.race([
        job,
        new Promise(function (resolve) { timer = setTimeout(function () { resolve(null); }, 1500); })
      ]).finally(function () { clearTimeout(timer); });
      if (list && list.length) return list;
      if (hit && hit.list) return hit.list;
      // (1.22.1: a chat allowing all of them: Telegram's whole list)
      return allowed && allowed._ === 'chatAvailableReactionsAll' ? this.reactionChoices() : USUAL_REACTIONS;
    },

    // 1.20.1: after availableReactions, the custom emoji a message may get
    // (Telegram's suggestions) and whether any custom emoji may be picked
    // (Premium, in a chat allowing all reactions): { custom: [ids], any }.
    availableCustom(chatId) {
      const chat = chats.get(chatId);
      const allowed = chat && chat.available_reactions;
      const me = users.get(myId);
      if (allowed && allowed._ === 'chatAvailableReactionsSome') {
        return {
          custom: (allowed.reactions || []).filter(function (t) { return t && t._ === 'reactionTypeCustomEmoji'; })
            .map(function (t) { return String(t.custom_emoji_id); }).slice(0, 40),
          any: false
        };
      }
      const hit = reactionLists.get(chatId);
      return { custom: hit && hit.custom ? hit.custom : [], any: hit ? !!hit.any : !!(me && me.premium) };
    },

    // Telegram's own picture of an emoji (0.9.2): the reaction's static icon
    // if it's a reaction, else the still frame of Telegram's animated emoji.
    // Resolves the downloaded file's path (WebP/JPEG/PNG), or null.
    async emojiPicture(emoji) {
      const still = function (s) {
        if (!s) return null;
        if (s.format && s.format._ === 'stickerFormatWebp') return s.sticker;
        const t = s.thumbnail;
        return t && t.format && /^thumbnailFormat(Webp|Jpeg|Png)$/.test(t.format._) ? t.file : null;
      };
      const variants = [emoji, emoji.replace(/\uFE0F/g, '')].filter(function (v, i, a) { return v && a.indexOf(v) === i; });
      for (const e of variants) {
        for (const ask of ['getEmojiReaction', 'getAnimatedEmoji']) {
          const r = await client.invoke({ _: ask, emoji: e }).catch(function () { return null; });
          const file = r ? still(ask === 'getEmojiReaction' ? r.static_icon : r.sticker) : null;
          if (!file) continue;
          const got = await this.downloadFile(file.id);
          if (got && got.local && got.local.path) return got.local.path;
        }
      }
      return null;
    },

    // Puts (on) or takes back (off) our reaction on a message.
    // (1.20.1: 'custom:<id>' = a custom emoji, as the app's pills name it)
    async setReaction(chatId, messageId, emoji, on) {
      countAction();
      const custom = /^custom:(\d{1,20})$/.exec(emoji);
      const type = custom ? { _: 'reactionTypeCustomEmoji', custom_emoji_id: custom[1] } : { _: 'reactionTypeEmoji', emoji: emoji };
      if (on) {
        await client.invoke({ _: 'addMessageReaction', chat_id: chatId, message_id: messageId, reaction_type: type,
          is_big: false, update_recent_reactions: true });
      } else {
        await client.invoke({ _: 'removeMessageReaction', chat_id: chatId, message_id: messageId, reaction_type: type });
      }
    },

    // ---- profiles (0.9.1) ----

    // What a chat's info page shows. For a private chat: { kind: 'user',
    // userId, name, first, last, phone, username, bio, isContact, isBot,
    // blocked, deleted }; for groups and channels: { kind: 'group' |
    // 'channel', description, username, inviteLink, members (count),
    // memberList: [{ id, name, accent, photo, status }] (groups only, up to
    // 50) }. Telegram's own data, fetched when the page opens.
    async profile(chat) {
      const t = chat.type || {};
      if (t._ === 'chatTypePrivate' || t._ === 'chatTypeSecret') {
        const u = users.get(t.user_id) || {};
        const full = await client.invoke({ _: 'getUserFullInfo', user_id: t.user_id }).catch(function () { return {}; });
        return {
          kind: 'user', userId: t.user_id, name: u.name || chat.title, first: u.first || '', last: u.last || '',
          phone: u.phone || '', username: u.username || '', bio: full.bio ? full.bio.text : '',
          isContact: !!u.isContact, isBot: !!u.isBot, deleted: !!u.deleted,
          blocked: !!full.block_list, self: t.user_id === myId,
          common: full.group_in_common_count || 0   // (1.9.2) groups and channels shared with them
        };
      }
      const out = { kind: t._ === 'chatTypeSupergroup' && t.is_channel ? 'channel' : 'group', description: '', username: '',
        inviteLink: '', members: 0, memberList: [] };
      let memberIds = [];
      if (t._ === 'chatTypeSupergroup') {
        const sg = supergroups.get(t.supergroup_id) || {};
        out.username = sg.username || '';
        const full = await client.invoke({ _: 'getSupergroupFullInfo', supergroup_id: t.supergroup_id }).catch(function () { return {}; });
        out.description = full.description || '';
        out.members = full.member_count || sg.members || 0;
        out.inviteLink = full.invite_link ? full.invite_link.invite_link : '';
        if (out.kind === 'group') {
          const r = await client.invoke({ _: 'getSupergroupMembers', supergroup_id: t.supergroup_id,
            filter: { _: 'supergroupMembersFilterRecent' }, offset: 0, limit: 50 }).catch(function () { return { members: [] }; });
          memberIds = r.members;
        }
      } else if (t._ === 'chatTypeBasicGroup') {
        const full = await client.invoke({ _: 'getBasicGroupFullInfo', basic_group_id: t.basic_group_id }).catch(function () { return {}; });
        out.description = full.description || '';
        out.inviteLink = full.invite_link ? full.invite_link.invite_link : '';
        memberIds = (full.members || []).slice(0, 50);
        out.members = (basicGroups.get(t.basic_group_id) || {}).members || memberIds.length;
      }
      out.memberList = memberIds.filter(function (m) { return m.member_id && m.member_id._ === 'messageSenderUser'; })
        .map(function (m) {
          const id = m.member_id.user_id;
          const u = users.get(id) || {};
          const st = m.status ? m.status._ : '';
          return { id: id, name: u.name || tr('Unknown'), accent: u.accent, photo: u.photo || null,
            status: id === myId ? 'you' : statusText(u.status),
            role: st === 'chatMemberStatusCreator' ? 'owner' : st === 'chatMemberStatusAdministrator' ? 'admin' : '',
            title: m.tag || '' };   // (1.18.1: a custom title / member tag)
        });
      return out;
    },

    // ---- 1.18.0: managing groups and channels (owners and admins) ----

    // What we may do here: the rights of our admin status (an owner has
    // them all), plus deleting (chat.can_be_deleted_for_all_users).
    manageRights(chat) {
      const status = memberStatus(chat);
      const owner = !!status && status._ === 'chatMemberStatusCreator';
      const r = owner ? null : status && status._ === 'chatMemberStatusAdministrator' ? status.rights || {} : {};
      const has = function (k) { return owner || !!r[k]; };
      return { owner: owner, admin: owner || (!!status && status._ === 'chatMemberStatusAdministrator'),
        info: has('can_change_info'), invite: has('can_invite_users'), restrict: has('can_restrict_members'),
        promote: has('can_promote_members'), topics: has('can_manage_topics'), anonymous: !owner && !!r.is_anonymous };
    },

    // The Manage screen's settings, read fresh from TDLib.
    async manageInfo(chat) {
      const t = chat.type || {};
      const fresh = await client.invoke({ _: 'getChat', chat_id: chat.id }).catch(function () { return chat; });
      const rights = this.manageRights(chat);
      const kind = t._ === 'chatTypeSupergroup' && t.is_channel ? 'channel' : 'group';
      const reactions = fresh.available_reactions || {};
      const out = {
        kind: kind, basic: t._ === 'chatTypeBasicGroup', title: fresh.title || '', description: '', username: '', link: '',
        rights: Object.assign({ delete: !!fresh.can_be_deleted_for_all_users }, rights),
        protect: !!fresh.has_protected_content, autoDelete: fresh.message_auto_delete_time || 0,
        reactions: reactions._ === 'chatAvailableReactionsAll' ? 'all' : (reactions.reactions || []).length ? 'some' : 'none',
        reactionList: (reactions.reactions || []).filter(function (r) { return r.type ? r.type._ === 'reactionTypeEmoji' : r._ === 'reactionTypeEmoji'; })
          .map(function (r) { return (r.type || r).emoji; }),
        reactionChoices: this.reactionChoices(),
        permissions: Object.assign({}, fresh.permissions || {}),
        history: false, slowMode: 0, signatures: false, forum: false, joinRequests: false,
        counts: { admins: 0, banned: 0, requests: fresh.pending_join_requests ? fresh.pending_join_requests.total_count || 0 : 0, members: 0 }
      };
      delete out.permissions._;
      if (t._ === 'chatTypeSupergroup') {
        const sg = await client.invoke({ _: 'getSupergroup', supergroup_id: t.supergroup_id }).catch(function () { return {}; });
        const full = await client.invoke({ _: 'getSupergroupFullInfo', supergroup_id: t.supergroup_id }).catch(function () { return {}; });
        out.username = sg.usernames && sg.usernames.editable_username ? sg.usernames.editable_username : '';
        out.description = full.description || '';
        out.link = full.invite_link ? full.invite_link.invite_link : '';
        out.history = !!full.is_all_history_available;
        out.slowMode = full.slow_mode_delay || 0;
        out.signatures = !!sg.sign_messages;
        out.forum = !!sg.is_forum;
        out.joinRequests = !!sg.join_by_request;
        out.counts.admins = full.administrator_count || 0;
        out.counts.banned = full.banned_count || 0;
        out.counts.members = full.member_count || sg.member_count || 0;
        // 1.18.1: a channel's discussion group / a group's channel
        if (full.linked_chat_id) {
          const linked = chats.get(full.linked_chat_id) || await client.invoke({ _: 'getChat', chat_id: full.linked_chat_id }).catch(function () { return null; });
          out.linked = { id: full.linked_chat_id, title: linked ? linked.title || '' : '' };
        }
        out.log = true;   // (the admin log: supergroups and channels)
      } else if (t._ === 'chatTypeBasicGroup') {
        const full = await client.invoke({ _: 'getBasicGroupFullInfo', basic_group_id: t.basic_group_id }).catch(function () { return {}; });
        out.description = full.description || '';
        out.link = full.invite_link ? full.invite_link.invite_link : '';
        out.counts.admins = (full.members || []).filter(function (m) {
          return m.status && (m.status._ === 'chatMemberStatusCreator' || m.status._ === 'chatMemberStatusAdministrator');
        }).length;
        out.counts.members = (full.members || []).length;
      }
      return out;
    },

    // Name and description (only what changed).
    async saveChatInfo(chat, title, description) {
      const now = await this.manageInfo(chat);
      if (!now.rights.info) throw new UserError(tr('You can\'t change this.'));
      title = String(title || '').trim();
      if (!title) throw new UserError(tr('Type a name first.'));
      if (title.length > 128) throw new UserError(tr('A name can be at most %ld characters.', 128));
      if (description.length > 255) throw new UserError(tr('A description can be at most %ld characters.', 255));
      if (title !== now.title) { countAction(); await client.invoke({ _: 'setChatTitle', chat_id: chat.id, title: title }); }
      if (description !== now.description) { countAction(); await client.invoke({ _: 'setChatDescription', chat_id: chat.id, description: description }); }
    },

    // A new picture (an uploaded square JPEG), or none (path null).
    async setChatPicture(chat, path) {
      if (!this.manageRights(chat).info) throw new UserError(tr('You can\'t change this.'));
      countAction();
      await client.invoke({ _: 'setChatPhoto', chat_id: chat.id,
        photo: path ? { _: 'inputChatPhotoStatic', photo: { _: 'inputFileLocal', path: path } } : null });
    },

    // One of the switches: history (new members see older messages),
    // protect (no saving or forwarding), signatures (channels), forum
    // (topics), joinRequests (new members need approval: public groups).
    async manageToggle(chat, what, on) {
      const t = chat.type || {};
      const rights = this.manageRights(chat);
      const sg = t._ === 'chatTypeSupergroup' ? t.supergroup_id : 0;
      countAction();
      if (what === 'protect' && rights.info) return client.invoke({ _: 'toggleChatHasProtectedContent', chat_id: chat.id, has_protected_content: on });
      if (what === 'history' && sg && rights.info) return client.invoke({ _: 'toggleSupergroupIsAllHistoryAvailable', supergroup_id: sg, is_all_history_available: on });
      if (what === 'signatures' && sg && rights.info) return client.invoke({ _: 'toggleSupergroupSignMessages', supergroup_id: sg, sign_messages: on, show_message_sender: false });
      if (what === 'forum' && sg && rights.info) return client.invoke({ _: 'toggleSupergroupIsForum', supergroup_id: sg, is_forum: on, has_forum_tabs: false });
      if (what === 'joinRequests' && sg && rights.invite) return client.invoke({ _: 'toggleSupergroupJoinByRequest', supergroup_id: sg, join_by_request: on });
      throw new UserError(tr('You can\'t change this.'));
    },

    // Emoji that may be allowed as reactions, in Telegram's order.
    reactionChoices() {
      return activeEmojis && activeEmojis.length ? activeEmojis.slice() : USUAL_REACTIONS.slice();
    },

    // Reactions: 'all', 'none', or 'some' (chosen: emoji out of
    // reactionChoices; none chosen = the usual ones).
    async setReactionsAllowed(chat, mode, chosen) {
      if (!this.manageRights(chat).info) throw new UserError(tr('You can\'t change this.'));
      const allowed = this.reactionChoices();
      const pick = (chosen || []).filter(function (e, i, a) { return typeof e === 'string' && allowed.indexOf(e) !== -1 && a.indexOf(e) === i; });
      countAction();
      const list = mode === 'all' ? { _: 'chatAvailableReactionsAll', max_reaction_count: 11 }
        : { _: 'chatAvailableReactionsSome', max_reaction_count: 11,
          reactions: mode === 'some' ? (pick.length ? pick : USUAL_REACTIONS).map(function (e) { return { _: 'reactionTypeEmoji', emoji: e }; }) : [] };
      await client.invoke({ _: 'setChatAvailableReactions', chat_id: chat.id, available_reactions: list });
      reactionLists.delete(chat.id);
    },

    async setAutoDelete(chat, seconds) {
      if (!this.manageRights(chat).info) throw new UserError(tr('You can\'t change this.'));
      if ([0, 86400, 604800, 2678400].indexOf(seconds) === -1) throw new UserError(tr('You can\'t change this.'));
      countAction();
      await client.invoke({ _: 'setChatMessageAutoDeleteTime', chat_id: chat.id, message_auto_delete_time: seconds });
    },

    async setSlowMode(chat, seconds) {
      if (!this.manageRights(chat).restrict) throw new UserError(tr('You can\'t change this.'));
      if ([0, 10, 30, 60, 300, 900, 3600].indexOf(seconds) === -1) throw new UserError(tr('You can\'t change this.'));
      countAction();
      await client.invoke({ _: 'setChatSlowModeDelay', chat_id: chat.id, slow_mode_delay: seconds });
    },

    // What members may do: only TDLib's chatPermissions keys, the rest as
    // they are.
    async setPermissions(chat, wanted) {
      if (!this.manageRights(chat).restrict) throw new UserError(tr('You can\'t change this.'));
      const fresh = await client.invoke({ _: 'getChat', chat_id: chat.id });
      const p = Object.assign({}, fresh.permissions || {});
      Object.keys(p).forEach(function (k) { if (k !== '_' && typeof wanted[k] === 'boolean') p[k] = wanted[k]; });
      p._ = 'chatPermissions';
      countAction();
      await client.invoke({ _: 'setChatPermissions', chat_id: chat.id, permissions: p });
    },

    // The public link's name ('' = private). Checked first, so the answer
    // says why a name can't be had.
    async setPublicName(chat, name) {
      const t = chat.type || {};
      if (t._ !== 'chatTypeSupergroup' || !this.manageRights(chat).info) throw new UserError(tr('You can\'t change this.'));
      name = String(name || '').trim().replace(/^@/, '').replace(/^(https?:\/\/)?t\.me\//, '');
      if (name) {
        const r = await client.invoke({ _: 'checkChatUsername', chat_id: chat.id, username: name });
        const why = {
          checkChatUsernameResultUsernameInvalid: tr('This link name isn\'t valid: 5-32 letters, numbers and underscores.'),
          checkChatUsernameResultUsernameOccupied: tr('This link name is taken.'),
          checkChatUsernameResultUsernamePurchasable: tr('This link name is taken.'),
          checkChatUsernameResultPublicChatsTooMany: tr('You have too many public groups and channels. Make one of them private first.'),
          checkChatUsernameResultPublicGroupsUnavailable: tr('You can\'t make groups public.')
        }[r._];
        if (why) throw new UserError(why);
      }
      countAction();
      await client.invoke({ _: 'setSupergroupUsername', supergroup_id: t.supergroup_id, username: name });
    },

    // A new primary invite link (the old one stops working).
    async revokeInviteLink(chat) {
      if (!this.manageRights(chat).invite) throw new UserError(tr('You can\'t change this.'));
      countAction();
      const r = await client.invoke({ _: 'replacePrimaryChatInviteLink', chat_id: chat.id });
      return r.invite_link || '';
    },

    // People of a group / channel for the Manage screens: filter 'admins',
    // 'banned' (removed), 'recent' or 'search' (query). 50 at a time from
    // offset. { members: [{ id, name, accent, photo, status, role, title,
    // rights, canEdit, canRemove }], next }.
    async manageMembers(chat, filter, query, offset) {
      const t = chat.type || {};
      const mine = this.manageRights(chat);
      let list = [], total = 0;
      if (t._ === 'chatTypeSupergroup') {
        const f = filter === 'admins' ? { _: 'supergroupMembersFilterAdministrators' }
          : filter === 'banned' ? { _: 'supergroupMembersFilterBanned', query: query || '' }
          : query ? { _: 'supergroupMembersFilterSearch', query: query } : { _: 'supergroupMembersFilterRecent' };
        const r = await client.invoke({ _: 'getSupergroupMembers', supergroup_id: t.supergroup_id, filter: f, offset: offset || 0, limit: 50 });
        list = r.members || [];
        total = r.total_count || 0;
      } else if (t._ === 'chatTypeBasicGroup') {
        const full = await client.invoke({ _: 'getBasicGroupFullInfo', basic_group_id: t.basic_group_id });
        list = (full.members || []).filter(function (m) {
          const st = m.status ? m.status._ : '';
          if (filter === 'admins') return st === 'chatMemberStatusCreator' || st === 'chatMemberStatusAdministrator';
          if (filter === 'banned') return false;
          if (!query) return true;
          const u = m.member_id && users.get(m.member_id.user_id) || {};
          return (u.name || '').toLowerCase().indexOf(query.toLowerCase()) !== -1 || (u.username || '').toLowerCase().indexOf(query.toLowerCase()) === 0;
        });
        total = list.length;
        list = list.slice(offset || 0, (offset || 0) + 50);
      }
      const members = list.filter(function (m) { return m.member_id && m.member_id._ === 'messageSenderUser'; }).map(function (m) {
        const id = m.member_id.user_id;
        const u = users.get(id) || {};
        const st = m.status || {};
        const role = st._ === 'chatMemberStatusCreator' ? 'owner' : st._ === 'chatMemberStatusAdministrator' ? 'admin' : st._ === 'chatMemberStatusBanned' ? 'banned'
          : st._ === 'chatMemberStatusRestricted' ? 'restricted' : '';
        const limits = st._ === 'chatMemberStatusRestricted' && st.permissions ? Object.assign({}, st.permissions) : null;
        if (limits) delete limits._;
        const rights = st._ === 'chatMemberStatusAdministrator' && st.rights ? Object.assign({}, st.rights) : null;
        if (rights) delete rights._;
        const self = id === myId;
        return { id: id, name: u.name || tr('Unknown'), accent: u.accent, photo: u.photo || null,
          status: self ? tr('you') : statusText(u.status), role: role, title: m.tag || '', rights: rights,
          // Admins we promoted (or any, as owner); members we may remove.
          // (1.18.0: admins' rights can be looked at by any admin: view.)
          canEdit: !self && role !== 'owner' && mine.promote && (role !== 'admin' || !!st.can_be_edited || mine.owner),
          view: role === 'admin' || role === 'owner',
          // 1.18.1: one member's restrictions (supergroups), and handing
          // the group over (owners, to an admin).
          canRestrict: !self && (role === '' || role === 'restricted') && mine.restrict && t._ === 'chatTypeSupergroup' && !t.is_channel,
          permissions: limits, until: st._ === 'chatMemberStatusRestricted' ? st.restricted_until_date || 0 : undefined,
          canTransfer: !self && role === 'admin' && mine.owner && t._ === 'chatTypeSupergroup',
          canRemove: !self && role !== 'owner' && role !== 'banned' && mine.restrict && (role !== 'admin' || !!st.can_be_edited || mine.owner) };
      });
      const next = (offset || 0) + list.length;
      return { members: members, next: list.length && next < total ? next : 0 };
    },

    // remove (out of the group, onto the removed list in supergroups),
    // unban (off that list), admin (rights { can_...: bool }, title),
    // dismiss (an admin back to a member).
    async manageMember(chat, userId, action, rights, title, options) {
      const t = chat.type || {};
      options = options || {};
      const mine = this.manageRights(chat);
      const who = { _: 'messageSenderUser', user_id: userId };
      if (userId === myId) throw new UserError(tr('You can\'t change this.'));
      countAction();
      if (action === 'remove' && mine.restrict) {
        return client.invoke({ _: 'banChatMember', chat_id: chat.id, member_id: who, banned_until_date: 0, revoke_messages: false });
      }
      if (action === 'unban' && mine.restrict) {
        return client.invoke({ _: 'setChatMemberStatus', chat_id: chat.id, member_id: who, status: { _: 'chatMemberStatusLeft' } });
      }
      if (action === 'dismiss' && mine.promote) {
        adminTitles.delete(chat.id);
        return client.invoke({ _: 'setChatMemberStatus', chat_id: chat.id, member_id: who, status: { _: 'chatMemberStatusMember', member_until_date: 0 } });
      }
      if (action === 'admin' && mine.promote) {
        const r = { _: 'chatAdministratorRights' };
        RIGHT_KEYS.forEach(function (k) { r[k] = !!(rights && rights[k]); });
        r.can_manage_chat = true;   // (every admin has it)
        // Stories go with posting (channels) / changing the info (groups),
        // as in Telegram's apps.
        const stories = t.is_channel ? r.can_post_messages : r.can_change_info;
        r.can_post_stories = r.can_edit_stories = r.can_delete_stories = !!stories;
        if (t.is_channel) r.can_manage_direct_messages = r.can_post_messages;
        let target = chat;
        // A basic group gives every admin all rights (1.18.0): fewer need a
        // supergroup, made first when asked (upgrade).
        if (t._ === 'chatTypeBasicGroup' && options.upgrade) {
          if (!mine.owner) throw new UserError(tr('You can\'t change this.'));
          target = await client.invoke({ _: 'upgradeBasicGroupChatToSupergroupChat', chat_id: chat.id });
        }
        await client.invoke({ _: 'setChatMemberStatus', chat_id: target.id, member_id: who,
          status: { _: 'chatMemberStatusAdministrator', can_be_edited: true, rights: r } });
        await this.setMemberTag(target, userId, title);
        adminTitles.delete(chat.id);
        adminTitles.delete(target.id);
        return { chat: target.id };
      }
      throw new UserError(tr('You can\'t change this.'));
    },

    // A member's tag (an admin's custom title), only when it changed.
    async setMemberTag(chat, userId, tag) {
      tag = String(tag || '').trim().slice(0, 16);
      const now = await client.invoke({ _: 'getChatMember', chat_id: chat.id, member_id: { _: 'messageSenderUser', user_id: userId } })
        .catch(function () { return null; });
      if (now && (now.tag || '') === tag) return;
      await client.invoke({ _: 'setChatMemberTag', chat_id: chat.id, user_id: userId, tag: tag });
    },

    // user id -> { title (custom), owner } of a group's admins, for what
    // goes beside their names.
    // Kept 10 minutes; fetched in the background (empty meanwhile).
    adminTitles(chat) {
      const t = chat && chat.type || {};
      if (!(t._ === 'chatTypeBasicGroup' || (t._ === 'chatTypeSupergroup' && !t.is_channel))) return null;
      const kept = adminTitles.get(chat.id);
      if (kept && Date.now() - kept.at < 10 * 60 * 1000) return kept.map;
      if (!kept || !kept.asking) {
        const entry = { at: kept ? kept.at : 0, map: kept ? kept.map : new Map(), asking: true };
        adminTitles.set(chat.id, entry);
        client.invoke({ _: 'getChatAdministrators', chat_id: chat.id }).then(function (r) {
          const map = new Map();
          (r.administrators || []).forEach(function (a) { map.set(a.user_id, { title: a.custom_title || '', owner: !!a.is_owner }); });
          const same = map.size === entry.map.size && Array.from(map).every(function (kv) {
            const was = entry.map.get(kv[0]);
            return was && was.title === kv[1].title && was.owner === kv[1].owner;
          });
          adminTitles.set(chat.id, { at: Date.now(), map: map });
          if (!same) bumpMessages(chat.id);
        }).catch(function () { adminTitles.set(chat.id, { at: Date.now(), map: entry.map }); });
      }
      return kept ? kept.map : null;
    },

    // ---- 1.18.1: managing, part 2 ----

    // Our invite links (revoked: the revoked ones). [{ link, name, primary,
    // revoked, date, expires, limit, count, requests, approve }].
    async inviteLinks(chat, revoked) {
      if (!this.manageRights(chat).invite) return [];
      const r = await client.invoke({ _: 'getChatInviteLinks', chat_id: chat.id, creator_user_id: myId, is_revoked: !!revoked,
        offset_date: 0, offset_invite_link: '', limit: 100 }).catch(function () { return { invite_links: [] }; });
      return (r.invite_links || []).map(function (l) {
        return { link: l.invite_link, name: l.name || '', primary: !!l.is_primary, revoked: !!l.is_revoked, date: l.date || 0,
          expires: l.expiration_date || 0, limit: l.member_limit || 0, count: l.member_count || 0,
          requests: l.pending_join_request_count || 0, approve: !!l.creates_join_request };
      });
    },

    // A new link, or (link) changes to one of ours: name (32 at most),
    // expires (unix, 0 = never), limit (members, 0 = none; not with
    // approve), approve (join requests).
    async saveInviteLink(chat, link, o) {
      if (!this.manageRights(chat).invite) throw new UserError(tr('You can\'t change this.'));
      const fields = { chat_id: chat.id, name: String(o.name || '').trim().slice(0, 32),
        expiration_date: o.expires > Date.now() / 1000 ? Math.floor(o.expires) : 0,
        member_limit: o.approve ? 0 : Math.max(0, Math.min(99999, Math.floor(o.limit) || 0)), creates_join_request: !!o.approve };
      countAction();
      if (link) await client.invoke(Object.assign({ _: 'editChatInviteLink', invite_link: link }, fields));
      else await client.invoke(Object.assign({ _: 'createChatInviteLink' }, fields));
    },

    // revoke / delete (a revoked one) / deleteAll (every revoked one).
    async inviteLinkAction(chat, link, action) {
      if (!this.manageRights(chat).invite) throw new UserError(tr('You can\'t change this.'));
      countAction();
      if (action === 'revoke') return client.invoke({ _: 'revokeChatInviteLink', chat_id: chat.id, invite_link: link });
      if (action === 'delete') return client.invoke({ _: 'deleteRevokedChatInviteLink', chat_id: chat.id, invite_link: link });
      if (action === 'deleteAll') return client.invoke({ _: 'deleteAllRevokedChatInviteLinks', chat_id: chat.id, creator_user_id: myId });
      throw new UserError(tr('You can\'t change this.'));
    },

    // Who joined by a link: [{ id, name, accent, photo, date }].
    async inviteLinkMembers(chat, link) {
      if (!this.manageRights(chat).invite) return [];
      const r = await client.invoke({ _: 'getChatInviteLinkMembers', chat_id: chat.id, invite_link: link,
        only_with_expired_subscription: false, offset_member: null, limit: 100 }).catch(function () { return { members: [] }; });
      const missing = (r.members || []).filter(function (m) { return !users.has(m.user_id); });
      for (const m of missing) await client.invoke({ _: 'getUser', user_id: m.user_id }).catch(function () {});
      return (r.members || []).map(function (m) {
        const u = users.get(m.user_id) || {};
        return { id: m.user_id, name: u.name || tr('Unknown'), accent: u.accent, photo: u.photo || null, date: m.joined_chat_date || 0 };
      });
    },

    // One member's restrictions (supergroups): permissions as
    // chatPermissions keys (the rest stay as the group's), until (unix, 0
    // = for good).
    async restrictMember(chat, userId, wanted, until) {
      const t = chat.type || {};
      if (t._ !== 'chatTypeSupergroup' || t.is_channel || !this.manageRights(chat).restrict || userId === myId) throw new UserError(tr('You can\'t change this.'));
      const fresh = await client.invoke({ _: 'getChat', chat_id: chat.id });
      const p = Object.assign({}, fresh.permissions || {});
      Object.keys(p).forEach(function (k) { if (k !== '_' && wanted && typeof wanted[k] === 'boolean') p[k] = wanted[k]; });
      p._ = 'chatPermissions';
      countAction();
      await client.invoke({ _: 'setChatMemberStatus', chat_id: chat.id, member_id: { _: 'messageSenderUser', user_id: userId },
        status: { _: 'chatMemberStatusRestricted', is_member: true, restricted_until_date: until > Date.now() / 1000 ? Math.floor(until) : 0, permissions: p } });
    },

    // Whether ownership can be handed over now: 'ok', 'password' (needs
    // the 2-step password, then asked), 'set' (no password set), or
    // 'wait' with retry (seconds).
    async canTransfer() {
      const r = await client.invoke({ _: 'canTransferOwnership' }).catch(function (e) { return { _: 'error', message: e.message }; });
      if (r._ === 'canTransferOwnershipResultOk') return { state: 'ok' };
      if (r._ === 'canTransferOwnershipResultPasswordNeeded') return { state: 'set' };
      if (r._ === 'canTransferOwnershipResultPasswordTooFresh' || r._ === 'canTransferOwnershipResultSessionTooFresh') return { state: 'wait', retry: r.retry_after || 0 };
      return { state: 'error' };
    },

    async transferOwnership(chat, userId, password) {
      if (!this.manageRights(chat).owner || userId === myId) throw new UserError(tr('You can\'t change this.'));
      countAction();
      await client.invoke({ _: 'transferChatOwnership', chat_id: chat.id, user_id: userId, password: String(password || '') });
    },

    // Groups that can be a channel's discussion group: [{ id, title }].
    async discussionChoices(chat) {
      if (!this.manageRights(chat).info) return [];
      const r = await client.invoke({ _: 'getSuitableDiscussionChats' }).catch(function () { return { chat_ids: [] }; });
      const out = [];
      for (const id of r.chat_ids || []) {
        const c = chats.get(id) || await client.invoke({ _: 'getChat', chat_id: id }).catch(function () { return null; });
        if (c) out.push({ id: c.id, title: c.title || '', photo: c.photo ? c.photo.small : null, accent: c.accent_color_id });
      }
      return out;
    },

    // A channel's discussion group (0: none); a group unlinks itself with
    // its channel (channel id given, group 0).
    async setDiscussion(chat, groupId) {
      if (!this.manageRights(chat).info) throw new UserError(tr('You can\'t change this.'));
      const t = chat.type || {};
      countAction();
      if (t.is_channel) return client.invoke({ _: 'setChatDiscussionGroup', chat_id: chat.id, discussion_chat_id: groupId || 0 });
      const full = await client.invoke({ _: 'getSupergroupFullInfo', supergroup_id: t.supergroup_id });
      if (!full.linked_chat_id) return null;
      return client.invoke({ _: 'setChatDiscussionGroup', chat_id: full.linked_chat_id, discussion_chat_id: 0 });
    },

    // A basic group made a supergroup (owners): the new chat's id.
    async upgradeGroup(chat) {
      if ((chat.type || {})._ !== 'chatTypeBasicGroup' || !this.manageRights(chat).owner) throw new UserError(tr('You can\'t change this.'));
      countAction();
      const c = await client.invoke({ _: 'upgradeBasicGroupChatToSupergroupChat', chat_id: chat.id });
      return c.id;
    },

    // Recent actions (the admin log, supergroups and channels), newest
    // first, 50 at a time from event id `from`: { events: [{ id, date,
    // who, whoId, text, detail }], next }.
    async adminLog(chat, from) {
      const t = chat.type || {};
      if (t._ !== 'chatTypeSupergroup' || !this.manageRights(chat).admin) return { events: [], next: '' };
      const r = await client.invoke({ _: 'getChatEventLog', chat_id: chat.id, query: '', from_event_id: from || 0, limit: 50,
        filters: null, user_ids: [] }).catch(function () { return { events: [] }; });
      const list = r.events || [];
      const ids = new Set();
      list.forEach(function (e) {
        if (e.member_id && e.member_id.user_id) ids.add(e.member_id.user_id);
        const a = e.action || {};
        [a.user_id, a.approver_user_id, a.member_id && a.member_id.user_id].forEach(function (id) { if (id) ids.add(id); });
      });
      for (const id of ids) if (!users.has(id)) await client.invoke({ _: 'getUser', user_id: id }).catch(function () {});
      const self = this;
      const events = list.map(function (e) {
        const actor = e.member_id && e.member_id.user_id ? (users.get(e.member_id.user_id) || {}).name || tr('Unknown')
          : e.member_id && e.member_id.chat_id ? (chats.get(e.member_id.chat_id) || {}).title || '' : '';
        const a = e.action || {};
        const line = eventLine(a, actor, !!t.is_channel, self);
        // (1.18.1: the app shows the log as a chat: the message the event is
        // about as its bubble, the names in the line tappable.)
        const message = a.new_message || a.message || null;
        const people = [a.user_id, a.approver_user_id, a.member_id && a.member_id.user_id].filter(Boolean);
        return { id: String(e.id), date: e.date, who: actor, whoId: e.member_id ? (e.member_id.user_id || e.member_id.chat_id || 0) : 0,
          whoChat: !!(e.member_id && e.member_id.chat_id), text: line.text, detail: line.detail || '',
          message: message, original: a._ === 'chatEventMessageEdited' && a.old_message ? msgText(a.old_message) : '',
          people: people.map(function (id) { return { id: id, name: (users.get(id) || {}).name || '' }; }) };
      });
      return { events: events, next: list.length >= 50 ? String(list[list.length - 1].id) : '' };
    },

    // People asking to join: [{ id, name, accent, photo, date, bio }].
    async joinRequests(chat) {
      if (!this.manageRights(chat).invite) return [];
      const r = await client.invoke({ _: 'getChatJoinRequests', chat_id: chat.id, invite_link: '', query: '', offset_request: null, limit: 100 })
        .catch(function () { return { requests: [] }; });
      const missing = (r.requests || []).filter(function (q) { return !users.has(q.user_id); });
      for (const q of missing) await client.invoke({ _: 'getUser', user_id: q.user_id }).catch(function () {});
      return (r.requests || []).map(function (q) {
        const u = users.get(q.user_id) || {};
        return { id: q.user_id, name: u.name || tr('Unknown'), accent: u.accent, photo: u.photo || null, date: q.date || 0, bio: q.bio || '' };
      });
    },

    async answerJoinRequest(chat, userId, approve) {
      if (!this.manageRights(chat).invite) throw new UserError(tr('You can\'t change this.'));
      countAction();
      await client.invoke({ _: 'processChatJoinRequest', chat_id: chat.id, user_id: userId, approve: !!approve });
    },

    // Deletes the group / channel for everyone (owners).
    async deleteForAll(chat) {
      const fresh = await client.invoke({ _: 'getChat', chat_id: chat.id });
      if (!fresh.can_be_deleted_for_all_users) throw new UserError(tr('You can\'t change this.'));
      countAction();
      await client.invoke({ _: 'deleteChat', chat_id: chat.id });
    },

    // A chat's shared media for its info page, newest first: type 'photos'
    // (photos and videos),
    // 'voice', 'files' or 'links'; fromId: the oldest one already shown (0
    // for the first page). Returns { messages, next (fromId for more, or 0) }.
    async sharedMedia(chatId, type, fromId) {
      const filters = { photos: 'searchMessagesFilterPhotoAndVideo', voice: 'searchMessagesFilterVoiceAndVideoNote',   // (1.16.1: with video messages)
        files: 'searchMessagesFilterDocument', links: 'searchMessagesFilterUrl',
        // (1.16.0: the app's music playlist, not on the info page)
        music: 'searchMessagesFilterAudio' };
      if (!filters[type]) return { messages: [], next: 0 };
      const limit = type === 'photos' ? 60 : type === 'music' ? 100 : 40;
      const r = await client.invoke({ _: 'searchChatMessages', chat_id: chatId, query: '', from_message_id: fromId || 0,
        offset: 0, limit: limit, filter: { _: filters[type] } }).catch(function () { return { messages: [] }; });
      const messages = (r.messages || []).filter(function (m) { return !fromId || m.id < fromId; });
      return { messages: messages, next: messages.length >= limit - 1 ? messages[messages.length - 1].id : 0 };
    },

    // Adds a user to contacts, or renames one (Edit contact).
    async saveContact(userId, first, last) {
      countAction();
      const u = users.get(userId) || {};
      await client.invoke({ _: 'addContact', user_id: userId,
        contact: { _: 'importedContact', phone_number: u.phone || '', first_name: first, last_name: last },
        share_phone_number: false });
    },

    async deleteContact(userId) {
      countAction();
      await client.invoke({ _: 'removeContacts', user_ids: [userId] });
    },

    async setBlocked(userId, blocked) {
      countAction();
      await client.invoke({ _: 'setMessageSenderBlockList', sender_id: { _: 'messageSenderUser', user_id: userId },
        block_list: blocked ? { _: 'blockListMain' } : null });
    },

    // Sends a user's contact card to a chat (Share contact).
    async sendContact(chatId, userId) {
      const u = users.get(userId) || {};
      countSend();
      const pending = await client.invoke({ _: 'sendMessage', chat_id: chatId, input_message_content: {
        _: 'inputMessageContact',
        contact: { _: 'contact', phone_number: u.phone || '', first_name: u.first || u.name || '', last_name: u.last || '', vcard: '', user_id: userId }
      } });
      await waitForSent(pending.id);
    },

    // ---- topics (forum groups) and comments (message threads) ----

    // A group shown as topics (each topic a chat of its own).
    isForum(chat) {
      const t = chat.type || {};
      const sg = t._ === 'chatTypeSupergroup' && !t.is_channel ? supergroups.get(t.supergroup_id) : null;
      return !!(sg && sg.isForum);
    },

    // A forum's topics (TDLib forumTopic), in Telegram's order: pinned first,
    // then the most recent. Up to 100.
    // (1.4.3: kept 4 s, one request at a time: the topic list polls.)
    async forumTopics(chatId) {
      const hit = topicLists.get(chatId);
      if (hit && Date.now() - hit.at < 4000) return hit.job;
      const job = client.invoke({
        _: 'getForumTopics', chat_id: chatId, query: '', offset_date: 0, offset_message_id: 0,
        offset_forum_topic_id: 0, limit: 100
      }).then(function (r) {
        setForumUnread(chatId, r.topics);
        const now = Date.now();
        r.topics.forEach(function (t) {
          topicNames.set(chatId + ':' + t.info.forum_topic_id, t.info.name);
          // (1.4.4: the list has each topic whole, so opening or preloading
          // one needs no getForumTopic of its own.)
          const key = chatId + ':' + t.info.forum_topic_id;
          const had = topicCache.get(key);
          if (!had || now - had.at > 2000) topicCache.set(key, { at: now, job: Promise.resolve(t), value: t });
          if (t.last_message) noteTopics(chatId, [t.last_message]);
        });
        return r.topics;
      });
      topicLists.set(chatId, { at: Date.now(), job: job });
      job.catch(function () { topicLists.delete(chatId); });
      return job;
    },

    // The counts a chat's row shows: { unread, mentions, reactions }. A
    // forum's come from its topics (fetched in the background the first
    // time; the chat's own counts meanwhile).
    listCounts(chat) {
      const own = { unread: chat.unread_count || 0, mentions: chat.unread_mention_count || 0, reactions: chat.unread_reaction_count || 0 };
      if (!forumUnread.has(chat.id) && !own.unread && !own.mentions && !own.reactions) return own;
      if (!isForumChat(chat.id)) return own;
      if (!forumUnread.has(chat.id)) {
        refreshForumUnread(chat.id);
        return own;
      }
      return forumUnread.get(chat.id);
    },

    unreadCount(chat) {
      return this.listCounts(chat).unread;
    },

    // (1.4.3: kept until the topic changes, at most a minute: every
    // request in a topic asks for it.)
    // A topic's unread mentions / reactions as we now know them (1.13.2:
    // what's left after a jump, before Telegram's update says so).
    setTopicUnread(chatId, topicId, field, count) {
      const kept = topicCache.get(chatId + ':' + topicId);
      if (kept && kept.value) kept.value[field] = Math.max(0, count);
    },

    async forumTopic(chatId, topicId) {
      const key = chatId + ':' + topicId;
      const hit = topicCache.get(key);
      const age = hit ? Date.now() - hit.at : Infinity;
      if (hit && !hit.stale && age < 60000) return hit.job;
      // Known: answered at once, refreshed in the background (30 s apart
      // at most); only a topic never seen is waited for.
      if (hit && hit.value) {
        if (age > 30000 && !hit.refreshing) {
          hit.refreshing = true;
          client.invoke({ _: 'getForumTopic', chat_id: chatId, forum_topic_id: topicId }).then(function (t) {
            if (t && t.info) topicNames.set(key, t.info.name);
            if (t) topicCache.set(key, { at: Date.now(), job: Promise.resolve(t), value: t });
            else hit.refreshing = false;
          }, function () { hit.refreshing = false; hit.at = Date.now(); });
        }
        return hit.value;
      }
      const job = client.invoke({ _: 'getForumTopic', chat_id: chatId, forum_topic_id: topicId }).then(function (t) {
        if (t && t.info) topicNames.set(key, t.info.name);
        const entry = topicCache.get(key);
        if (entry && entry.job === job) entry.value = t;
        return t;
      }, function () {
        topicCache.delete(key);
        return null;
      });
      topicCache.set(key, { at: Date.now(), job: job });
      return job;
    },

    // Why we can't post in a topic ({ text, join } like postBlock), or null:
    // the group's own rules, then a closed topic (admins who manage topics
    // can still write).
    topicBlock(chat, topic) {
      const block = this.postBlock(chat);
      if (block || !topic || !topic.info.is_closed) return block;
      const status = memberStatus(chat);
      const manages = status && (status._ === 'chatMemberStatusCreator' ||
        (status._ === 'chatMemberStatusAdministrator' && status.rights && status.rights.can_manage_topics));
      return manages ? null : { text: tr('This topic is closed.'), join: false };
    },

    // A channel post's comments: { chatId (the discussion group), root (the
    // thread's first message there), messages (that message: the post as
    // the group got it) }, or null if the post has no comments.
    async commentThread(channelId, postId) {
      let info;
      try {
        info = await client.invoke({ _: 'getMessageThread', chat_id: channelId, message_id: postId });
      } catch (err) {
        return null;
      }
      // Make sure the discussion group is known (it may not be in our lists).
      if (!chats.has(info.chat_id)) {
        await client.invoke({ _: 'getChat', chat_id: info.chat_id }).catch(function () {});
      }
      return { chatId: info.chat_id, root: info.message_thread_id, messages: info.messages || [] };
    },

    // The messages a thread starts with (the post atop its comments: all of
    // an album, not just its first photo), oldest first.
    async threadRoot(chatId, rootId) {
      try {
        const info = await client.invoke({ _: 'getMessageThread', chat_id: chatId, message_id: rootId });
        if (info.messages && info.messages.length) {
          return info.messages.slice().sort(function (a, b) { return a.id - b.id; });
        }
      } catch (err) { /* fall back to the one message */ }
      const m = await this.getMessage(chatId, rootId);
      return m ? [m] : [];
    },

    // Why we can't comment (like postBlock), or null. Commenting doesn't
    // need joining the discussion group, unless the group says so.
    commentBlock(chat) {
      const t = chat.type || {};
      const sg = t._ === 'chatTypeSupergroup' ? supergroups.get(t.supergroup_id) : null;
      const status = memberStatus(chat);
      if (status && status._ === 'chatMemberStatusLeft' && sg && !sg.joinToSend) return null;
      if (!status && sg && !sg.joinToSend) return null;
      const block = this.postBlock(chat);
      return block && block.join ? { text: tr('Join the discussion group to comment.'), join: true } : block;
    },

    // Can we send (or forward) messages into this chat? Like postBlock, but
    // strict: an unknown membership counts as no (for the forward picker).
    canPostTo(chat) {
      const t = chat.type || {};
      if ((t._ === 'chatTypeBasicGroup' || t._ === 'chatTypeSupergroup') && !memberStatus(chat)) return false;
      return !this.postBlock(chat);
    },

    // Mutes (forever) or unmutes a chat's notifications. setChatNotificationSettings
    // replaces all of them, so the chat's other settings are copied over.
    async setMuted(chatId, muted) {
      countAction();
      const c = chats.get(chatId);
      const settings = Object.assign({}, c && c.notification_settings, {
        _: 'chatNotificationSettings',
        use_default_mute_for: false,
        mute_for: muted ? 2147483647 : 0
      });
      await client.invoke({ _: 'setChatNotificationSettings', chat_id: chatId, notification_settings: settings });
      if (c) {
        c.notification_settings = settings;
        bump();
      }
    },

    async joinChat(chatId) {
      countAction();
      await client.invoke({ _: 'joinChat', chat_id: chatId });
    },

    // Leaves a group or channel (app 0.9.8's info). (leaveChat is taken:
    // it closes the open chat.)
    async leaveGroup(chatId) {
      countAction();
      await client.invoke({ _: 'leaveChat', chat_id: chatId });
    },

    // Can we join / leave this group or channel? (Unknown: neither. The
    // owner isn't offered Leave: Telegram would want the group deleted.)
    async membership(chat) {
      let s = memberStatus(chat);
      // Not known yet (no update about the group so far): ask Telegram.
      const t = chat.type || {};
      if (!s && t._ === 'chatTypeSupergroup') {
        const sg = await client.invoke({ _: 'getSupergroup', supergroup_id: t.supergroup_id }).catch(function () { return null; });
        s = sg ? sg.status : null;
      } else if (!s && t._ === 'chatTypeBasicGroup') {
        const bg = await client.invoke({ _: 'getBasicGroup', basic_group_id: t.basic_group_id }).catch(function () { return null; });
        s = bg ? bg.status : null;
      }
      if (!s) return { canJoin: false, canLeave: false, owner: false };
      const inIt = s._ === 'chatMemberStatusMember' || s._ === 'chatMemberStatusAdministrator' ||
        (s._ === 'chatMemberStatusRestricted' && s.is_member);
      const out = s._ === 'chatMemberStatusLeft' || (s._ === 'chatMemberStatusRestricted' && !s.is_member);
      return { canJoin: out, canLeave: inIt, owner: s._ === 'chatMemberStatusCreator' };
    },

    // Opens a public username (user, group, channel): the chat, or null.
    async resolveUsername(username) {
      try {
        return await client.invoke({ _: 'searchPublicChat', username: username });
      } catch (err) {
        return null;
      }
    },

    // (1.21.0) Where a Telegram link (t.me, telegram.me, tg://) leads,
    // read by TDLib itself: { chat, msg } / { invite: { link, title, about,
    // join } } (a group or channel we're not in) / { set } (a sticker or
    // emoji pack) / { url } (anything else, opened as a web page), or null.
    async linkTarget(url) {
      const type = await client.invoke({ _: 'getInternalLinkType', link: url }).catch(function () { return null; });
      if (!type) return /^https?:\/\//i.test(url) ? { url: url } : null;
      if (type._ === 'internalLinkTypePublicChat') {
        const chat = await this.resolveUsername(type.chat_username);
        return chat ? { chat: chat, msg: 0 } : null;
      }
      if (type._ === 'internalLinkTypeMessage') {
        const info = await client.invoke({ _: 'getMessageLinkInfo', url: type.url }).catch(function () { return null; });
        const chat = info && info.chat_id ? await this.loadChat(info.chat_id) : null;
        return chat ? { chat: chat, msg: info.message ? info.message.id : 0 } : null;
      }
      if (type._ === 'internalLinkTypeChatInvite') {
        const info = await client.invoke({ _: 'checkChatInviteLink', invite_link: type.invite_link }).catch(function () { return null; });
        if (!info) return null;
        // (Already in it: chat_id without a preview's limited access.)
        const chat = info.chat_id && !info.accessible_for ? await this.loadChat(info.chat_id) : null;
        if (chat) return { chat: chat, msg: 0 };
        const channel = !!(info.type && info.type._ === 'inviteLinkChatTypeChannel');
        offeredInvites.add(type.invite_link);
        return { invite: { link: type.invite_link, title: info.title || '', channel: channel,
          about: [members(info.member_count || 0, channel), String(info.description || '').slice(0, 300)].filter(Boolean).join('\n\n'),
          request: !!info.creates_join_request } };
      }
      if (type._ === 'internalLinkTypeStickerSet') {
        const set = await client.invoke({ _: 'searchStickerSet', name: type.sticker_set_name, ignore_cache: false }).catch(function () { return null; });
        return set ? { set: String(set.id) } : null;
      }
      return /^https?:\/\//i.test(url) ? { url: url } : null;
    },

    // (1.21.0) Joins through an invite link linkTarget offered: the chat,
    // or null when only a request to join was sent.
    async joinByInvite(link) {
      if (!offeredInvites.has(link)) throw new UserError(tr('This invite link isn\'t valid or has expired.'));
      countAction();
      try {
        const chat = await client.invoke({ _: 'joinChatByInviteLink', invite_link: link });
        return (await this.loadChat(chat.id)) || chat;
      } catch (err) {
        if (/INVITE_REQUEST_SENT/.test(err.message || '')) return null;
        throw err;
      }
    },

    // The private chat with a user (created if needed), or null.
    async privateChat(userId) {
      try {
        return await client.invoke({ _: 'createPrivateChat', user_id: userId, force: false });
      } catch (err) {
        return null;
      }
    },

    // The chat with yourself.
    isSavedMessages(chat) {
      return !!myId && chat.type && chat.type._ === 'chatTypePrivate' && chat.type.user_id === myId;
    },

    // thread: a topic has its own (1.4.3, see msgTopics).
    getMessagesVersion(chatId, thread) {
      if (thread && thread.topic) {
        const key = chatId + ':' + thread.topic;
        if (!topicVersions.has(key)) topicVersions.set(key, nextVersion());
        if (!topicsAll.has(chatId)) topicsAll.set(chatId, nextVersion());
        return topicsAll.get(chatId) + '-' + topicVersions.get(key);
      }
      if (!messageVersions.has(chatId)) messageVersions.set(chatId, nextVersion());
      // (1.14.1) A post's comments change with the post too (its
      // reactions, in the channel): both versions.
      if (thread && thread.root && thread.from && thread.from !== chatId) {
        if (!messageVersions.has(thread.from)) messageVersions.set(thread.from, nextVersion());
        return messageVersions.get(chatId) + '-' + messageVersions.get(thread.from);
      }
      return messageVersions.get(chatId);
    },

    // The forum topic a message is in (0: none known), and a topic's name.
    topicOf(chatId, messageId) {
      return msgTopics.get(chatId + ':' + messageId) || 0;
    },
    topicName(chatId, topicId) {
      return topicNames.get(chatId + ':' + topicId) || '';
    },

    // The topic a forum's last message is in, for its list row (1.4.3);
    // '' while not known (the topics are fetched then).
    lastTopicName(chat) {
      const t = topicIdOf(chat.last_message);
      if (!t || !isForumChat(chat.id)) return '';
      const name = topicNames.get(chat.id + ':' + t);
      if (!name) refreshForumUnread(chat.id);
      return name || '';
    },

    // Up to `limit` messages, oldest first. beforeId = 0 for the newest ones,
    // otherwise only messages older than beforeId. TDLib may return fewer
    // messages per call than asked (e.g. while loading from the network), so
    // we ask a few times.
    // thread: null for the whole chat, or { topic } / { root } (see
    // historyRequest); the same for the other history calls.
    async getHistory(chatId, beforeId, limit, thread) {
      // 1.18.1: a supergroup made from a basic group goes on with the
      // basic group's messages (Telegram keeps them there).
      const old = thread ? 0 : await upgradedFrom(chatId);
      if (old && beforeId && await isOldMessage(chatId, old, beforeId)) {
        const before = await this.getHistory(old, beforeId, limit, null);
        noteOld(chatId, before);
        return before;
      }
      const out = [];
      const seen = new Set();
      let from = beforeId || 0;
      for (let i = 0; i < HISTORY_MAX_CALLS && out.length < limit; i++) {
        const r = await historyInvoke(chatId, thread, from, 0,
          Math.min(100, limit - out.length + (from ? 1 : 0)));
        let added = 0;
        for (const m of r.messages) {
          // offset 0 includes from_message_id itself; skip it and repeats.
          if (seen.has(m.id) || (beforeId && m.id >= beforeId)) continue;
          seen.add(m.id);
          out.push(m);
          added++;
        }
        if (!r.messages.length || !added) break;
        from = r.messages[r.messages.length - 1].id;
      }
      const page = out.slice(0, limit);
      await completeAlbum(chatId, page, thread);
      if (old && page.length < limit) {
        const more = await this.getHistory(old, 0, limit - page.length, null).catch(function () { return []; });
        noteOld(chatId, more);
        return more.concat(page.reverse());
      }
      return page.reverse();
    },

    // All messages from sinceId (inclusive) to the newest, oldest first, at
    // most `cap`. Used by the live chat page once older messages were loaded
    // into it, so a refresh keeps them.
    async getHistorySince(chatId, sinceId, cap, thread) {
      // 1.18.1: from a message of the group this supergroup was before:
      // all of the supergroup's, then the old group's from there.
      const old = thread ? 0 : await upgradedFrom(chatId);
      if (old && sinceId > 0 && await isOldMessage(chatId, old, sinceId)) {
        const mine = await this.getHistorySince(chatId, -1, cap, null);
        const before = mine.length < cap ? await this.getHistorySince(old, sinceId, cap - mine.length, null) : [];
        noteOld(chatId, before);
        return before.concat(mine);
      }
      const out = [];
      const seen = new Set();
      let from = 0;
      const maxCalls = Math.ceil(cap / 50) + HISTORY_MAX_CALLS;
      for (let i = 0; i < maxCalls && out.length < cap; i++) {
        const r = await historyInvoke(chatId, thread, from, 0, 100);
        let added = 0;
        let reached = false;
        for (const m of r.messages) {
          if (seen.has(m.id)) continue;
          seen.add(m.id);
          if (m.id < sinceId) {
            reached = true;
            break;
          }
          out.push(m);
          added++;
        }
        if (reached || !r.messages.length || !added) break;
        from = r.messages[r.messages.length - 1].id;
      }
      return out.slice(0, cap).reverse();
    },

    // Photos of a chat around a message (Telegram's photo filter): up to
    // `around` older and newer ones. Returns { total, messages } (newest first).
    // dir (1.1.18): 'older' / 'newer' asks only that way (twice as many),
    // for the app's viewer at an end: asked around the end, Telegram may
    // answer with fewer, all on the other side.
    async searchChatPhotos(chatId, messageId, around, dir) {
      const r = await client.invoke({
        _: 'searchChatMessages',
        chat_id: chatId,
        query: '',
        from_message_id: messageId,
        offset: dir === 'older' ? 0 : dir === 'newer' ? -around * 2 : -around,
        limit: around * 2 + 1,
        filter: { _: 'searchMessagesFilterPhoto' }
      });
      return { total: r.total_count, messages: r.messages };
    },

    // 1-based position of a photo among the chat's photos, counted from the
    // newest (that's how TDLib counts: the number of newer ones plus one), or
    // null if Telegram doesn't know it.
    async photoPosition(chatId, messageId) {
      try {
        const r = await client.invoke({
          _: 'getChatMessagePosition',
          chat_id: chatId,
          message_id: messageId,
          filter: { _: 'searchMessagesFilterPhoto' }
        });
        return r.count > 0 ? r.count : null;
      } catch (err) {
        return null;
      }
    },

    // 1.10.7: these messages as TDLib has them now (null: gone). Throws
    // when Telegram can't be asked (nothing is known then).
    async messagesById(chatId, ids) {
      const r = await client.invoke({ _: 'getMessages', chat_id: chatId, message_ids: ids });
      return ids.map(function (id, i) {
        const m = isGone(chatId, id) ? null : (r.messages || [])[i] || null;
        if (m) notePoll(chatId, m);
        return m;
      });
    },

    // One message, or null if it's not available.
    async getMessage(chatId, messageId) {
      try {
        if (isGone(chatId, messageId)) return null;
        const m = await client.invoke({ _: 'getMessage', chat_id: chatId, message_id: messageId });
        notePoll(chatId, m);
        return m;
      } catch (err) {
        return null;
      }
    },

    // Tells TDLib which chat is on screen (needed for read status and for
    // updates in big groups). Opening one chat closes the previous one.
    async viewChat(chatId) {
      if (openChatId === chatId) return;
      await this.leaveChat();
      openChatId = chatId;
      await client.invoke({ _: 'openChat', chat_id: chatId }).catch(function () {});
    },

    async leaveChat() {
      if (openChatId === null) return;
      const id = openChatId;
      openChatId = null;
      await client.invoke({ _: 'closeChat', chat_id: id }).catch(function () {});
    },

    // A chat this session hasn't loaded yet (an idle client reopened from
    // disk knows only what Telegram sent since): fetched, or null.
    async loadChat(chatId) {
      if (!chats.has(chatId)) await client.invoke({ _: 'getChat', chat_id: chatId }).catch(function () {});
      return chats.get(chatId) || null;
    },

    // Marks messages as read, also on the user's other devices. Answers
    // whether Telegram took it (1.18.3): for a whole chat, its read line
    // must reach the newest of them. viewMessages on a closed chat could
    // leave it where it was (a channel stayed unread on other devices while
    // the app counted it read), so then it's tried again with the chat
    // open, as the website reads; false lets the app's outbox try later.
    async markRead(chatId, messageIds, thread) {
      if (!messageIds.length) return true;
      const view = function () {
        return client.invoke({
          _: 'viewMessages',
          chat_id: chatId,
          message_ids: messageIds,
          source: { _: thread && thread.topic ? 'messageSourceForumTopicHistory'
            : thread && thread.root ? 'messageSourceMessageThreadHistory' : 'messageSourceChatHistory' },
          force_read: true
        }).then(function () { return true; }, function (err) {
          console.error('[tdl] viewMessages failed:', err.message || err);
          return false;
        });
      };
      const viewed = await view();
      if (thread) return viewed;   // (topics and comments keep their own lines)
      const upTo = Math.max.apply(null, messageIds);
      if (await readLineReaches(chatId, upTo, 1500)) return true;
      const opened = openChatId === chatId;
      if (!opened) await client.invoke({ _: 'openChat', chat_id: chatId }).catch(function () {});
      await view();
      const reached = await readLineReaches(chatId, upTo, 2500);
      if (!opened && openChatId !== chatId) await client.invoke({ _: 'closeChat', chat_id: chatId }).catch(function () {});
      if (reached) return true;
      // (A message that's gone can't be read: nothing to try again.)
      const there = await client.invoke({ _: 'getMessage', chat_id: chatId, message_id: upTo }).catch(function () { return null; });
      return !there;
    },

    // replyToId: the message this one replies to, or 0. thread: into a forum
    // topic or a message thread (comments), as for getHistory.
    // sendAt (0.9.5): a unix time to schedule it for, or 0 to send now.
    // mentions (1.4.1): user ids picked from the @ suggestions without a
    // @username (their first name was put in the text): see withMentions.
    // format (1.6.0): bold, links... chosen in the app (see withMentions).
    async sendText(chatId, text, replyToId, thread, sendAt, mentions, format) {
      checkLength(text);
      countSend();
      const request = {
        _: 'sendMessage',
        chat_id: chatId,
        input_message_content: {
          _: 'inputMessageText',
          text: withMentions(text, mentions, format)
        }
      };
      if (replyToId) request.reply_to = replyInput(replyToId);
      if (thread && thread.topic) request.topic_id = { _: 'messageTopicForum', forum_topic_id: thread.topic };
      if (thread && thread.root) request.topic_id = { _: 'messageTopicThread', message_thread_id: thread.root };
      if (sendAt) request.options = scheduleOptions(sendAt);
      const pending = await client.invoke(request);
      // Wait for Telegram to confirm, so the page can show the message as
      // sent right away instead of "sending..." until the next poll.
      await waitForSent(pending.id);
    },

    // Sends uploaded photos and videos (media.upload() items: { kind, path,
    // thumb, width, height, duration, thumbWidth, thumbHeight }): one as a
    // message, 2-10 as an album. The caption goes on the first one (Telegram
    // shows an album's caption from it). replyToId / thread as for sendText.
    // ---- stickers and GIFs (1.1.0) ----

    // Installed sticker sets: [{ id, title, cover (a sticker for the tab) }].
    // (1.20.2: emoji = the custom emoji packs.)
    async stickerSets(emoji) {
      const r = await client.invoke({ _: 'getInstalledStickerSets', sticker_type: { _: emoji ? 'stickerTypeCustomEmoji' : 'stickerTypeRegular' } });
      // (Archived packs stay out, 1.4.3.)
      const sets = r.sets.filter(function (set) { return !set.is_archived; });
      // A pack listed without stickers (covers) or a drawable thumbnail
      // showed its letter for good: its stickers are asked for once in
      // the background (`setCovers`), for the next time (1.4.4).
      const missing = [];
      const out = sets.map(function (set) {
        const id = String(set.id);
        let cover = set.covers && set.covers[0] ? set.covers[0] : null;
        if (setCovers.has(id) && setCovers.get(id)) cover = setCovers.get(id);
        const t = set.thumbnail;
        const thumbOk = t && t.format && /^thumbnailFormat(Webp|Png|Webm)$/.test(t.format._);
        const coverOk = cover && (cover.format._ !== 'stickerFormatTgs' || (cover.thumbnail && /^thumbnailFormat(Webp|Jpeg|Png)$/.test(cover.thumbnail.format._)));
        if (!coverOk && !thumbOk && !setCovers.has(id)) missing.push(id);
        return { id: id, title: set.title, size: set.size || 0, cover: coverOk ? cover : null, thumbnail: thumbOk ? t : null };
      });
      fetchSetCovers(missing);
      return out;
    },

    // The stickers of a tab: 'recent' (favorites, then recently used) or a
    // set's id. Each is remembered as offered.
    async stickers(source) {
      let list;
      if (source === 'recent') {
        const fav = await client.invoke({ _: 'getFavoriteStickers' }).catch(function () { return { stickers: [] }; });
        const rec = await client.invoke({ _: 'getRecentStickers', is_attached: false }).catch(function () { return { stickers: [] }; });
        const seen = new Set();
        list = fav.stickers.concat(rec.stickers).filter(function (st) {
          if (seen.has(st.sticker.id)) return false;
          seen.add(st.sticker.id);
          return true;
        });
      } else {
        if (!/^\d{1,20}$/.test(String(source))) return [];
        const set = await client.invoke({ _: 'getStickerSet', set_id: String(source) }).catch(function () { return null; });
        list = set ? set.stickers : [];
      }
      list.forEach(function (st) { offer('sticker', st, st.sticker); });
      return list;
    },

    // The first tab (1.1.1): { favorites, recent } (recent without the
    // favorites), all remembered as offered.
    async recentStickers() {
      const fav = await client.invoke({ _: 'getFavoriteStickers' }).catch(function () { return { stickers: [] }; });
      const rec = await client.invoke({ _: 'getRecentStickers', is_attached: false }).catch(function () { return { stickers: [] }; });
      const favIds = new Set(fav.stickers.map(function (st) { return st.sticker.id; }));
      const all = fav.stickers.concat(rec.stickers);
      all.forEach(function (st) { offer('sticker', st, st.sticker); });
      return { favorites: fav.stickers, recent: rec.stickers.filter(function (st) { return !favIds.has(st.sticker.id); }) };
    },

    // File ids of the favorite stickers (to mark them in a pack).
    async favoriteStickerIds() {
      const fav = await client.invoke({ _: 'getFavoriteStickers' }).catch(function () { return { stickers: [] }; });
      return new Set(fav.stickers.map(function (st) { return st.sticker.id; }));
    },

    // Stickers for an emoji or a keyword (1.1.1): an emoji asks for the
    // stickers Telegram has for it, words search by keyword.
    async searchStickers(query) {
      query = String(query).trim().slice(0, 64);
      if (!query) return [];
      const isEmoji = !/[A-Za-z0-9Ѐ-ӿ]/.test(query);
      const r = isEmoji
        ? await client.invoke({ _: 'getStickers', sticker_type: { _: 'stickerTypeRegular' }, query: query, limit: 60, chat_id: 0 })
        : await client.invoke({ _: 'searchStickers', sticker_type: { _: 'stickerTypeRegular' }, emojis: '', query: query,
          input_language_codes: ['en'], offset: 0, limit: 60 });
      r.stickers.forEach(function (st) { offer('sticker', st, st.sticker); });
      return r.stickers;
    },

    // A sticker pack (1.1.1): { id, title, installed, stickers }, or null.
    async stickerPack(setId) {
      if (!/^\d{1,20}$/.test(String(setId)) || String(setId) === '0') return null;
      const set = await client.invoke({ _: 'getStickerSet', set_id: String(setId) }).catch(function () { return null; });
      if (!set) return null;
      set.stickers.forEach(function (st) { offer('sticker', st, st.sticker); });
      return { id: String(set.id), title: set.title, installed: !!set.is_installed && !set.is_archived, stickers: set.stickers,
        emoji: !!(set.sticker_type && set.sticker_type._ === 'stickerTypeCustomEmoji') };
    },

    async setPackInstalled(setId, on) {
      if (!/^\d{1,20}$/.test(String(setId))) throw new UserError(tr('Unknown sticker pack.'));
      countAction();
      await client.invoke({ _: 'changeStickerSet', set_id: String(setId), is_installed: !!on, is_archived: false });
    },

    // The sticker of a message in a chat, or null (for Add to Favorites
    // from the message menu).
    async messageSticker(chatId, messageId) {
      const m = await client.invoke({ _: 'getMessage', chat_id: chatId, message_id: messageId }).catch(function () { return null; });
      const st = m && m.content._ === 'messageSticker' ? m.content.sticker : null;
      if (st) offer('sticker', st, st.sticker);
      return st;
    },

    // The GIF of a message (offered, for Add to My GIFs), or null.
    async messageAnimation(chatId, messageId) {
      const m = await client.invoke({ _: 'getMessage', chat_id: chatId, message_id: messageId }).catch(function () { return null; });
      const a = m && m.content._ === 'messageAnimation' ? m.content.animation : null;
      if (a) offer('gif', a, a.animation);
      return a;
    },

    // A GIF the picker offered (its TDLib animation), or null: the app's
    // panel plays only these (app 1.1.17).
    offeredGif(fileId) {
      const o = offered.get(Number(fileId));
      return o && o.kind === 'gif' ? o.item : null;
    },

    // File ids of the saved GIFs.
    async savedGifIds() {
      const r = await client.invoke({ _: 'getSavedAnimations' }).catch(function () { return { animations: [] }; });
      return new Set(r.animations.map(function (a) { return a.animation.id; }));
    },

    // Favorites and saved GIFs (1.1.1): only stickers / GIFs this session
    // was shown (offered), like sending.
    async setFavorite(fileId, on) {
      const o = offered.get(Number(fileId));
      if (!o || o.kind !== 'sticker') throw new UserError(tr('That sticker isn\'t available any more.'));
      countAction();
      await client.invoke({ _: on ? 'addFavoriteSticker' : 'removeFavoriteSticker', sticker: { _: 'inputFileId', id: Number(fileId) } });
    },

    async setGifSaved(fileId, on) {
      const o = offered.get(Number(fileId));
      if (!o || o.kind !== 'gif') throw new UserError(tr('That GIF isn\'t available any more.'));
      countAction();
      await client.invoke({ _: on ? 'addSavedAnimation' : 'removeSavedAnimation', animation: { _: 'inputFileId', id: Number(fileId) } });
    },

    // Saved GIFs (TDLib animations), remembered as offered.
    async savedGifs() {
      const r = await client.invoke({ _: 'getSavedAnimations' });
      r.animations.forEach(function (a) { offer('gif', a, a.animation); });
      return r.animations;
    },

    // GIF search through Telegram's GIF bot (@gif, like Telegram's apps):
    // { queryId, next (offset for more, '' at the end), items: [{ resultId,
    // animation }] }.
    async searchGifs(query, offset, chatId) {
      countAction();
      if (!gifBotId) {
        const opt = await client.invoke({ _: 'getOption', name: 'animation_search_bot_username' }).catch(function () { return null; });
        const name = opt && opt.value ? opt.value : 'gif';
        const bot = await client.invoke({ _: 'searchPublicChat', username: name });
        gifBotId = bot.type && bot.type.user_id;
        if (!gifBotId) throw new UserError(tr('GIF search isn\'t available.'));
      }
      const r = await client.invoke({
        _: 'getInlineQueryResults', bot_user_id: gifBotId, chat_id: chatId || 0,
        query: String(query).slice(0, 64), offset: String(offset || '')
      });
      const results = new Map();
      const items = [];
      r.results.forEach(function (res) {
        if (res._ !== 'inlineQueryResultAnimation' || !res.animation) return;
        results.set(res.id, res.animation);
        offer('gif', res.animation, res.animation.animation);
        items.push({ resultId: res.id, animation: res.animation });
      });
      inlineQueries.set(String(r.inline_query_id), results);
      while (inlineQueries.size > 20) inlineQueries.delete(inlineQueries.keys().next().value);
      return { queryId: String(r.inline_query_id), next: r.next_offset || '', items: items };
    },

    // Sends a sticker or saved GIF the picker offered (by its file id), or
    // a GIF search result ("<query id>:<result id>").
    async sendPicked(chatId, pick, replyToId, thread) {
      let request;
      let saveGif = null;
      if (pick.inline) {
        const m = /^(\d{1,20}):(.{1,64})$/.exec(String(pick.inline));
        const results = m ? inlineQueries.get(m[1]) : null;
        const animation = results ? results.get(m[2]) : null;
        if (!animation) throw new UserError(tr('That GIF isn\'t available any more. Search again.'));
        countSend();
        const pending = await client.invoke(Object.assign({
          _: 'sendInlineQueryResultMessage', query_id: m[1], result_id: m[2], hide_via_bot: true
        }, sendTarget(chatId, replyToId, thread)));
        await waitForSent(pending.id);
        client.invoke({ _: 'addSavedAnimation', animation: { _: 'inputFileId', id: animation.animation.id } }).catch(function () {});
        return;
      }
      const o = offered.get(Number(pick.file));
      if (!o || o.kind !== (pick.gif ? 'gif' : 'sticker')) throw new UserError(tr('That one isn\'t available any more. Open the stickers again.'));
      countSend();
      if (o.kind === 'sticker') {
        const st = o.item;
        request = Object.assign({
          _: 'sendMessage',
          input_message_content: {
            _: 'inputMessageSticker',
            sticker: { _: 'inputSticker', sticker: { _: 'inputFileId', id: st.sticker.id }, width: st.width, height: st.height },
            emoji: st.emoji || ''
          }
        }, sendTarget(chatId, replyToId, thread));
      } else {
        const a = o.item;
        saveGif = a.animation.id;
        request = Object.assign({
          _: 'sendMessage',
          input_message_content: {
            _: 'inputMessageAnimation',
            animation: { _: 'inputAnimation', animation: { _: 'inputFileId', id: a.animation.id }, duration: a.duration, width: a.width, height: a.height }
          }
        }, sendTarget(chatId, replyToId, thread));
      }
      const pending = await client.invoke(request);
      await waitForSent(pending.id);
      if (o.kind === 'sticker') {
        client.invoke({ _: 'addRecentSticker', is_attached: false, sticker: { _: 'inputFileId', id: o.item.sticker.id } }).catch(function () {});
      } else if (saveGif) {
        client.invoke({ _: 'addSavedAnimation', animation: { _: 'inputFileId', id: saveGif } }).catch(function () {});
      }
    },

    // (apart, 1.12.0: files one message each instead of a group.)
    async sendMedia(chatId, items, caption, replyToId, thread, sendAt, mentions, format, apart) {
      if (!items.length || items.length > 10) throw new UserError(tr('Send 1 to 10 photos or videos at a time.'));
      // (An album is all files or no files: Telegram's rule.)
      if (items.length > 1 && items.some(function (it) { return it.kind === 'file'; }) && !items.every(function (it) { return it.kind === 'file' || it.kind === 'audio'; }))
        throw new UserError(tr('Send files and photos separately.'));
      // (1.21.0: songs group only with songs.)
      if (items.length > 1 && items.some(function (it) { return it.kind === 'audio'; }) && !items.every(function (it) { return it.kind === 'audio'; }))
        throw new UserError(tr('Send music separately from other files.'));
      if (items.length > 1 && items.some(function (it) { return it.kind === 'voice' || it.kind === 'note'; }))
        throw new UserError(tr('Send a recording on its own.'));
      if (caption && caption.length > CAPTION_MAX) throw new UserError(tr('A caption can be at most %ld characters.', CAPTION_MAX));
      countSend();
      const contents = items.map(function (it, i) {
        return inputContent(it, i === 0 && caption ? withMentions(caption, mentions, format) : undefined);
      });
      const request = { chat_id: chatId };
      if (sendAt) request.options = scheduleOptions(sendAt);
      if (replyToId) request.reply_to = replyInput(replyToId);
      if (thread && thread.topic) request.topic_id = { _: 'messageTopicForum', forum_topic_id: thread.topic };
      if (thread && thread.root) request.topic_id = { _: 'messageTopicThread', message_thread_id: thread.root };
      // The sent messages' ids, in the items' order (1.3.1: the app shows
      // them from the files it sent).
      if (contents.length === 1) {
        const pending = await client.invoke(Object.assign({ _: 'sendMessage', input_message_content: contents[0] }, request));
        return [await waitForSent(pending.id)];
      }
      if (apart && items.every(function (it) { return it.kind === 'file' || it.kind === 'audio'; })) {
        const sent = [];
        for (let i = 0; i < contents.length; i++) {
          if (i) countSend();   // (each its own message)
          // (The reply goes with the first only.)
          const one = Object.assign({ _: 'sendMessage', input_message_content: contents[i] }, request);
          if (i) delete one.reply_to;
          const pending = await client.invoke(one);
          sent.push(await waitForSent(pending.id));
        }
        return sent;
      }
      const r = await client.invoke(Object.assign({ _: 'sendMessageAlbum', input_message_contents: contents }, request));
      return Promise.all((r.messages || []).map(function (m) { return waitForSent(m.id); }));
    },

    // The messages replied to by `messages` (same chat only), as a Map
    // id -> message (or null if deleted). Uses the messages themselves and
    // the cache first; the rest is fetched in one request.
    // (1.17.0) Is this the Replies chat?
    isRepliesChat(chat) {
      return !!chat && chat.id === repliesId;
    },

    // (1.17.0) The comment a message of the Replies chat is a copy of:
    // { chatId, msgId }, or null.
    replySource(m) {
      const s = m && m.forward_info && m.forward_info.source;
      return s && s.chat_id && s.message_id ? { chatId: s.chat_id, msgId: s.message_id } : null;
    },

    // (1.17.0) The comments of a reply in the Replies chat, opened at it:
    // { chatId, at, query } (query: the thread, as the comments' pages
    // name it), or null.
    async replyPlace(m) {
      const src = this.replySource(m);
      if (!src) return null;
      if (!chats.has(src.chatId)) await client.invoke({ _: 'getChat', chat_id: src.chatId }).catch(function () {});
      if (!chats.has(src.chatId)) return null;
      let info = null;
      try {
        info = await client.invoke({ _: 'getMessageThread', chat_id: src.chatId, message_id: src.msgId });
      } catch (err) { /* not in a thread: the group itself */ }
      if (!info || !info.message_thread_id) return { chatId: src.chatId, at: src.msgId, query: '' };
      // The post, as the channel has it (the group's copy names it).
      const first = (info.messages || []).slice().sort(function (a, b) { return a.id - b.id; })[0];
      const origin = first && first.forward_info && first.forward_info.origin;
      const from = origin && origin._ === 'messageOriginChannel' ? origin.chat_id : 0;
      const post = origin && origin._ === 'messageOriginChannel' ? origin.message_id : 0;
      return { chatId: info.chat_id || src.chatId, at: src.msgId,
        query: 'thread=' + info.message_thread_id + (from && post ? '&from=' + from + '&post=' + post : '') };
    },

    // (1.17.0) Where a reaction on this message goes: a reply in the
    // Replies chat reacts on the comment itself. { chatId, msgId }.
    async reactTarget(chatId, msgId) {
      // (1.18.1: a converted group's old message is in the old group.)
      if (upgradedChats.get(chatId)) return { chatId: await this.chatOfMessage(chatId, msgId), msgId: msgId };
      if (chatId !== repliesId) return { chatId: chatId, msgId: msgId };
      const m = await this.getMessage(chatId, msgId);
      const src = this.replySource(m);
      if (src && !chats.has(src.chatId)) await client.invoke({ _: 'getChat', chat_id: src.chatId }).catch(function () {});
      return src && chats.has(src.chatId) ? src : { chatId: chatId, msgId: msgId };
    },

    async replyTargets(chatId, messages) {
      // (1.20.0) Every page and batch of messages comes through here: their
      // custom emoji are asked for meanwhile (1.5 s at most), so apiMessage
      // knows which are text-colored and which lone ones move.
      const emoji = this.customEmojiIds(messages);
      const warming = emoji.length ? Promise.race([this.loadCustomEmoji(emoji), new Promise(function (r) { setTimeout(r, 1500); })]) : null;
      const out = new Map();
      // (1.17.0) In the Replies chat, each reply's comment too ('src:<id>'),
      // whose reactions show there.
      if (chatId === repliesId) await this.addSources(messages, out);
      // (1.18.1) A supergroup made from a basic group: replies between the
      // old group's messages, and to them from the new ones, are this
      // chat's too (each looked up where it is).
      const old = upgradedChats.get(chatId) || 0;
      const onPage = new Map(messages.map(function (m) { return [m.id, m]; }));
      const missing = new Map();   // chat -> [ids]
      messages.forEach(function (m) {
        const r = m.reply_to;
        if (!r || r._ !== 'messageReplyToMessage' || !r.message_id) return;
        const where = r.chat_id || m.chat_id || chatId;
        if (where !== chatId && (!old || where !== old)) return;
        const id = r.message_id;
        if (out.has(id) || (missing.get(where) || []).indexOf(id) !== -1) return;
        if (onPage.has(id)) out.set(id, onPage.get(id));
        else if (replyCache.has(where + ':' + id)) out.set(id, replyCache.get(where + ':' + id));
        else {
          if (!missing.has(where)) missing.set(where, []);
          missing.get(where).push(id);
        }
      });
      for (const [where, ids] of missing) {
        const r = await client.invoke({ _: 'getMessages', chat_id: where, message_ids: ids })
          .catch(function () { return { messages: [] }; });
        ids.forEach(function (id, i) {
          const m = r.messages[i] || null;
          cacheReply(where, id, m);
          out.set(id, m);
        });
      }
      if (warming) await warming;
      return out;
    },

    // (1.17.0) The comments the Replies chat's messages copy, kept (their
    // reactions change: updateMessageInteractionInfo), into `out` as
    // 'src:<id>' -> { chatId, message }.
    async addSources(messages, out) {
      const want = new Map();   // chat -> [msg ids]
      messages.forEach(function (m) {
        const s = m.forward_info && m.forward_info.source;
        if (!s || !s.chat_id || !s.message_id || sourceCache.has(s.chat_id + ':' + s.message_id)) return;
        if (!want.has(s.chat_id)) want.set(s.chat_id, []);
        if (want.get(s.chat_id).indexOf(s.message_id) === -1) want.get(s.chat_id).push(s.message_id);
      });
      for (const [chatId, ids] of want) {
        if (!chats.has(chatId)) await client.invoke({ _: 'getChat', chat_id: chatId }).catch(function () {});
        for (let i = 0; i < ids.length; i += 100) {
          const part = ids.slice(i, i + 100);
          const r = await client.invoke({ _: 'getMessages', chat_id: chatId, message_ids: part }).catch(function () { return null; });
          if (!r) continue;   // (asked again next time)
          part.forEach(function (id, k) { sourceCache.set(chatId + ':' + id, (r.messages || [])[k] || null); });
        }
      }
      if (sourceCache.size > 3000) sourceCache.clear();   // (refetched as needed)
      messages.forEach(function (m) {
        const s = m.forward_info && m.forward_info.source;
        const src = s && s.chat_id && s.message_id ? sourceCache.get(s.chat_id + ':' + s.message_id) : null;
        if (src) out.set('src:' + m.id, { chatId: s.chat_id, message: src });
      });
    },

    // What may be done with a message (TDLib messageProperties), or null.
    // 1.19.0: Telegram's backgrounds for the phone's theme: [{ key, kind,
    // colors, dark }] (kind wallpaper / pattern / fill; colors: the fill's).
    async installedBackgrounds(dark) {
      const r = await client.invoke({ _: 'getInstalledBackgrounds', for_dark_theme: !!dark });
      const out = [];
      for (const bg of r.backgrounds || []) {
        const key = noteBackground(bg);
        if (!key) continue;
        const spec = bgSeen.get(key).spec;
        const item = { key: key, kind: spec.kind, colors: spec.colors || [], dark: !!bg.is_dark };
        // (1.19.1) A pattern's shape, so the app lists each once under
        // Patterns, to be drawn over colors of the user's choosing.
        if (spec.kind === 'pattern' && spec.id) {
          const doc = bg.document && bg.document.document;
          item.pattern = (doc && doc.remote && doc.remote.unique_id) || spec.id;
          item.intensity = spec.intensity;
        }
        out.push(item);
      }
      return out;
    },

    // 1.19.1: a pattern seen this session (`key`) over other colors and
    // at another intensity (-100..100: negative = the dark theme's black
    // with the colors through it): the key of that, drawn like any.
    patternKey(key, colors, intensity) {
      const seen = bgSeen.get(key);
      if (!seen || seen.spec.kind !== 'pattern' || !seen.spec.id) return null;
      const spec = { kind: 'pattern', id: seen.spec.id, colors: colors, angle: colors.length === 2 ? 0 : seen.spec.angle || 0,
        intensity: intensity, inverted: false };
      const made = backgrounds.keyOf(spec);
      bgSeen.set(made, { spec: spec, bg: seen.bg });
      if (bgSeen.size > 500) bgSeen.delete(bgSeen.keys().next().value);
      return made;
    },

    // A chat's own look (1.19.0): { light, dark }, each { bg (a key), out
    // (our bubbles' color), accent, dim (0-100, dark only) }, or null. Its
    // theme (an emoji or gift theme) gives both; its own background
    // (chat.background) goes over the theme's.
    chatLook(chat) {
      if (!chat) return null;
      let theme = null;
      const t = chat.theme;
      if (t && t._ === 'chatThemeEmoji') theme = emojiThemes.get(t.name) || null;
      else if (t && t._ === 'chatThemeGift' && t.gift_theme) theme = t.gift_theme;
      const side = function (s) {
        if (!s) return {};
        const out = {};
        const fill = backgrounds.fillOf(s.outgoing_message_fill);
        if (fill && fill.colors.length) out.out = fill.colors[0];
        if (s.has_outgoing_message_accent_color) out.accent = s.outgoing_message_accent_color & 0xffffff;
        else if (Number.isInteger(s.accent_color)) out.accent = s.accent_color & 0xffffff;
        const key = s.background ? noteBackground(s.background) : null;
        if (key) out.bg = key;
        return out;
      };
      const look = { light: theme ? side(theme.light_settings) : {}, dark: theme ? side(theme.dark_settings) : {} };
      const own = chat.background;
      if (own && own.background) {
        let key = null, darkKey = null;
        if (own.background.type && own.background.type._ === 'backgroundTypeChatTheme') {
          const th = emojiThemes.get(own.background.type.theme_name);
          if (th) { key = side(th.light_settings).bg; darkKey = side(th.dark_settings).bg; }
        } else {
          key = darkKey = noteBackground(own.background);
        }
        if (key) look.light.bg = key;
        if (darkKey) { look.dark.bg = darkKey; look.dark.dim = own.dark_theme_dimming || 0; }
      }
      if (!Object.keys(look.light).length && !Object.keys(look.dark).length) return null;
      return look;
    },

    // The picture of a background seen in this session (a key from
    // installedBackgrounds / chatLook): a JPEG's path, or null.
    async backgroundPicture(dataDir, key, thumb) {
      const seen = bgSeen.get(key);
      if (!seen) return null;
      const self = this;
      return backgrounds.backgroundJpeg(dataDir, seen.spec, thumb, async function () {
        if (!seen.bg.document || !seen.bg.document.document) return null;
        const got = await self.downloadFile(seen.bg.document.document.id);
        return got && got.local ? got.local.path : null;
      });
    },

    // (1.18.3) Fetches what's not kept of the messages' properties
    // (local to TDLib, all at once), for propsOf.
    async loadProps(messages) {
      const now = Date.now();
      const want = (messages || []).filter(function (m) {
        if (!m || !m.id || m.sending_state) return false;   // (still sending: nothing to offer yet)
        const k = propsCache.get(m.chat_id + ':' + m.id);
        return !(k && now - k.at < PROPS_MS);
      });
      await Promise.all(want.map(function (m) {
        return client.invoke({ _: 'getMessageProperties', chat_id: m.chat_id, message_id: m.id }).then(function (p) {
          propsCache.set(m.chat_id + ':' + m.id, { props: p, at: now });
        }, function () {});
      }));
      if (propsCache.size > 3000) {
        for (const [k, v] of propsCache) if (now - v.at >= PROPS_MS) propsCache.delete(k);
        while (propsCache.size > 3000) propsCache.delete(propsCache.keys().next().value);
      }
    },

    propsOf(m) {
      const k = propsCache.get(m.chat_id + ':' + m.id);
      return k ? k.props : null;
    },

    async messageProperties(chatId, messageId) {
      try {
        return await client.invoke({ _: 'getMessageProperties', chat_id: chatId, message_id: messageId });
      } catch (err) {
        return null;
      }
    },

    // (1.13.1: a photo / video / file's caption too, which may be empty.)
    async editText(chatId, messageId, text, format) {
      const m = await this.getMessage(chatId, messageId);
      if (m && m.content._ !== 'messageText' && m.content.caption !== undefined) {
        if (text.length > CAPTION_MAX) throw new UserError(tr('A caption can be at most %ld characters.', CAPTION_MAX));
        countAction();
        await client.invoke({ _: 'editMessageCaption', chat_id: chatId, message_id: messageId,
          caption: text ? withMentions(text, [], format) : { _: 'formattedText', text: '', entities: [] } });
        return;
      }
      if (!text) throw new UserError(tr('Type a message first.'));
      countAction();
      checkLength(text);
      await client.invoke({
        _: 'editMessageText',
        chat_id: chatId,
        message_id: messageId,
        input_message_content: {
          _: 'inputMessageText',
          text: withMentions(text, [], format)
        }
      });
    },

    // 1.13.1: a message's photo or video swapped for a prepared upload,
    // keeping its caption (and spoiler, unless the new one says).
    async editMedia(chatId, messageId, item) {
      const m = await this.getMessage(chatId, messageId);
      if (!m) throw new UserError(tr('That message is gone.'));
      if (item.kind !== 'photo' && item.kind !== 'video') throw new UserError(tr('Only photos and videos can be swapped in.'));
      const kind = m.content._;
      if (kind !== 'messagePhoto' && kind !== 'messageVideo') throw new UserError(tr('Only a photo or a video can be swapped.'));
      countAction();
      const content = inputContent(Object.assign({}, item, { spoiler: item.spoiler || !!m.content.has_spoiler }), m.content.caption);
      await client.invoke({ _: 'editMessageMedia', chat_id: chatId, message_id: messageId, input_message_content: content });
    },

    // revoke: also for the other people in the chat.
    async deleteMessages(chatId, messageIds, revoke) {
      countAction();
      await client.invoke({ _: 'deleteMessages', chat_id: chatId, message_ids: messageIds, revoke: !!revoke });
    },

    // The messages of the album a message is in (1.13.0), oldest first
    // ([] when it's in none).
    async albumMessages(chatId, id) {
      const m = await this.getMessage(chatId, id);
      if (!m || !m.media_album_id || m.media_album_id === '0') return [];
      const r = await historyInvoke(chatId, null, id, -10, 20).catch(function () { return null; });
      return (r ? r.messages : []).filter(function (x) { return x.media_album_id === m.media_album_id; })
        .sort(function (a, b) { return a.id - b.id; });
    },

    // Deleting (for everyone) the photo of an album that carries the
    // caption (1.6.1): the caption moves to the first photo that stays,
    // when we may edit it and it has none; only deleting the whole album
    // takes the caption away.
    async keepAlbumCaption(chatId, messageIds) {
      const gone = new Set(messageIds);
      for (const id of messageIds.slice(0, 10)) {
        const m = await client.invoke({ _: 'getMessage', chat_id: chatId, message_id: id }).catch(function () { return null; });
        const caption = m && m.media_album_id && m.media_album_id !== '0' && m.content && m.content.caption;
        if (!caption || !caption.text) continue;
        const r = await historyInvoke(chatId, null, id, -10, 20).catch(function () { return null; });
        const stay = (r ? r.messages : []).filter(function (x) {
          return x.media_album_id === m.media_album_id && !gone.has(x.id);
        }).sort(function (a, b) { return a.id - b.id; })[0];
        if (!stay || (stay.content.caption && stay.content.caption.text)) continue;
        const p = await client.invoke({ _: 'getMessageProperties', chat_id: chatId, message_id: stay.id }).catch(function () { return null; });
        if (!p || !p.can_be_edited) continue;
        await client.invoke({ _: 'editMessageCaption', chat_id: chatId, message_id: stay.id, caption: caption }).catch(function (err) {
          console.error('[tdl] editMessageCaption failed:', err.message || err);
        });
      }
    },

    // ---- polls (1.9.0) ----

    // Whether a poll may be sent here: not to people (only bots and Saved
    // Messages, Telegram's rule), and only where we may post.
    canSendPoll(chat) {
      const t = chat.type || {};
      if (t._ === 'chatTypeSecret') return false;
      if (t._ === 'chatTypePrivate') {
        const u = users.get(t.user_id);
        if (!(t.user_id === myId || (u && u.isBot))) return false;
      }
      if (t._ === 'chatTypeBasicGroup' || (t._ === 'chatTypeSupergroup' && !t.is_channel)) {
        const status = memberStatus(chat);
        const admin = status && (status._ === 'chatMemberStatusCreator' || status._ === 'chatMemberStatusAdministrator');
        if (!admin && chat.permissions && chat.permissions.can_send_polls === false) return false;
      }
      return !this.postBlock(chat);
    },

    // Votes (option indexes; [] takes the vote back).
    async votePoll(chatId, messageId, optionIds) {
      countAction();
      await client.invoke({ _: 'setPollAnswer', chat_id: chatId, message_id: messageId, option_ids: optionIds });
    },

    async stopPoll(chatId, messageId) {
      countAction();
      await client.invoke({ _: 'stopPoll', chat_id: chatId, message_id: messageId });
    },

    async addPollOption(chatId, messageId, text) {
      countAction();
      text = String(text || '').trim();
      if (!text || text.length > 100) throw new UserError(tr('An option is 1 to 100 characters.'));
      await client.invoke({ _: 'addPollOption', chat_id: chatId, message_id: messageId,
        option: { _: 'inputPollOption', text: { _: 'formattedText', text: text, entities: [] } } });
    },

    // Who voted for an option: { voters: [{ id, chat, name, accent, photo }], next }.
    async pollVoters(chatId, messageId, option, offset) {
      const r = await client.invoke({ _: 'getPollVoters', chat_id: chatId, message_id: messageId,
        option_id: option, offset: offset, limit: 50 });
      const self = this;
      const voters = (r.voters || []).map(function (v) {
        const s = v.voter_id || {};
        const msg = { sender_id: s };
        return { id: s.user_id || s.chat_id || 0, chat: s._ === 'messageSenderChat', name: self.senderName(msg),
          accent: self.senderAccent(msg), photo: self.senderPhoto(msg) };
      });
      const next = voters.length && offset + voters.length < (r.total_count || 0) ? offset + voters.length : 0;
      return { voters: voters, total: r.total_count || 0, next: next };
    },

    // Sends a poll. p: { question, description, options [text], anonymous,
    // multiple, adding, revote, shuffle, quiz, correct (index),
    // explanation, period (seconds, 0 = none) }, checked by the caller.
    async sendPoll(chatId, p, replyToId, thread) {
      countSend();
      const ft = function (text) { return { _: 'formattedText', text: text, entities: [] }; };
      const content = {
        _: 'inputMessagePoll',
        question: ft(p.question),
        options: p.options.map(function (o) { return { _: 'inputPollOption', text: ft(o) }; }),
        is_anonymous: p.anonymous,
        allows_multiple_answers: p.multiple && !p.quiz,
        allows_revoting: p.revote && !p.quiz,
        shuffle_options: p.shuffle,
        type: p.quiz
          ? { _: 'inputPollTypeQuiz', correct_option_ids: [p.correct], explanation: ft(p.explanation || '') }
          : { _: 'inputPollTypeRegular', allow_adding_options: p.adding && !p.anonymous },
        open_period: p.period || 0
      };
      if (p.description) content.description = ft(p.description);
      const request = { _: 'sendMessage', chat_id: chatId, input_message_content: content };
      if (replyToId) request.reply_to = replyInput(replyToId);
      if (thread && thread.topic) request.topic_id = { _: 'messageTopicForum', forum_topic_id: thread.topic };
      if (thread && thread.root) request.topic_id = { _: 'messageTopicThread', message_thread_id: thread.root };
      const pending = await client.invoke(request);
      await waitForSent(pending.id);
    },

    // 1.15.0: a location (loc = { lat, lon, accuracy }), or a live one
    // for `live` seconds (60-86400, 0x7FFFFFFF = until stopped); heading
    // 1-360 or 0. Resolves with the sent message's id.
    async sendLocation(chatId, loc, live, heading, replyToId, thread, sendAt) {
      countSend();
      const location = { _: 'location', latitude: loc.lat, longitude: loc.lon, horizontal_accuracy: loc.accuracy || 0 };
      const content = live
        ? { _: 'inputMessageLiveLocation', location: { _: 'liveLocation', location: location, live_period: live, heading: heading || 0, proximity_alert_radius: 0 } }
        : { _: 'inputMessageLocation', location: location };
      const request = Object.assign({ _: 'sendMessage' }, sendTarget(chatId, replyToId, thread), { input_message_content: content });
      if (sendAt && !live) request.options = { _: 'messageSendOptions', scheduling_state: { _: 'messageSchedulingStateSendAtDate', send_date: sendAt } };
      const pending = await client.invoke(request);
      return waitForSent(pending.id);
    },

    // 1.15.0: a live location moved (loc), or stopped (null). Only our
    // own, still running ones can be edited (Telegram checks).
    async moveLiveLocation(chatId, messageId, loc, heading) {
      countAction();
      await client.invoke({
        _: 'editMessageLiveLocation', chat_id: chatId, message_id: messageId,
        location: loc ? {
          _: 'liveLocation',
          location: { _: 'location', latitude: loc.lat, longitude: loc.lon, horizontal_accuracy: loc.accuracy || 0 },
          live_period: 0, heading: heading || 0, proximity_alert_radius: 0
        } : null
      });
    },

    // 1.15.0: Telegram's map of a place (getMapThumbnailFile), downloaded:
    // the TDLib file, or null.
    async mapFile(lat, lon, zoom, width, height, scale, chatId) {
      const file = await client.invoke({
        _: 'getMapThumbnailFile', location: { _: 'location', latitude: lat, longitude: lon, horizontal_accuracy: 0 },
        zoom: zoom, width: width, height: height, scale: scale, chat_id: chatId || 0
      }).catch(function () { return null; });
      return file ? this.downloadFile(file.id) : null;
    },

    async setPinned(chatId, messageId, pinned) {
      countAction();
      if (pinned) {
        await client.invoke({ _: 'pinChatMessage', chat_id: chatId, message_id: messageId, disable_notification: false, only_for_self: false });
      } else {
        await client.invoke({ _: 'unpinChatMessage', chat_id: chatId, message_id: messageId });
      }
    },

    // copy (1.13.0): without the sender's name (Telegram's "Hide Sender's
    // Name": the messages are sent as ours).
    async forwardMessages(toChatId, fromChatId, messageIds, copy) {
      countAction();
      countSend();
      await client.invoke({
        _: 'forwardMessages',
        chat_id: toChatId,
        from_chat_id: fromChatId,
        message_ids: messageIds,
        send_copy: !!copy,
        remove_caption: false
      });
    },

    // All of a chat's pinned messages (1.2.0), newest first, at most 300:
    // the pinned bar steps through them, and the Pinned page shows them.
    // topic (1.9.1): a forum topic's own pins.
    async pinnedMessages(chatId, topic) {
      const key = topic ? chatId + ':' + topic : chatId;
      if (pinnedLists.has(key)) return pinnedLists.get(key);
      const all = [];
      let from = 0;
      for (let i = 0; i < 3; i++) {
        const r = await client.invoke({
          _: 'searchChatMessages',
          chat_id: chatId,
          query: '',
          from_message_id: from,
          offset: 0,
          limit: 100,
          filter: { _: 'searchMessagesFilterPinned' },
          topic_id: topic ? { _: 'messageTopicForum', forum_topic_id: topic } : undefined
        });
        const page = r.messages.filter(function (m) { return !from || m.id < from; });
        if (!page.length) break;
        page.forEach(function (m) { all.push(m); });
        from = page[page.length - 1].id;
        if (all.length >= r.total_count) break;
      }
      pinnedLists.set(key, all);
      if (pinnedLists.size > 100) pinnedLists.delete(pinnedLists.keys().next().value);
      return all;
    },

    // 1.9.2: the groups and channels we share with a person, 50 at a
    // time from `from` (a chat id; 0 = the start): { chats, next }.
    async commonChats(userId, from) {
      const r = await client.invoke({ _: 'getGroupsInCommon', user_id: userId, offset_chat_id: from || 0, limit: 50 });
      const ids = r.chat_ids || [];
      const list = [];
      for (const id of ids) {
        if (!chats.has(id)) await client.invoke({ _: 'getChat', chat_id: id }).catch(function () {});
        if (chats.has(id)) list.push(chats.get(id));
      }
      return { chats: list, next: ids.length === 50 ? ids[ids.length - 1] : 0 };
    },

    // The newest pinned message of a chat, or null.
    async pinnedMessage(chatId) {
      try {
        return await client.invoke({ _: 'getChatPinnedMessage', chat_id: chatId });
      } catch (err) {
        return null;
      }
    },

    // Up to `limit` messages newer than afterId, oldest first (0.9.4: a page
    // opened at an older message loads newer ones as you scroll down; a
    // post's comments start from the first). Returns { messages, hasMore }.
    // An album at the newest end that may go on is left for the next batch,
    // so a batch never splits one.
    async getHistoryAfter(chatId, afterId, limit, thread) {
      limit = Math.min(limit, 99);   // (TDLib takes at most 100: limit + 1)
      const r = await historyInvoke(chatId, thread, afterId, -limit, limit + 1);
      let page = r.messages.filter(function (m) { return m.id > afterId; })
        .sort(function (a, b) { return a.id - b.id; }).slice(0, limit);
      const chat = chats.get(chatId);
      const newest = page.length ? page[page.length - 1].id : 0;
      let hasMore = page.length > 0 && (thread
        ? page.length >= limit
        : !!(chat && chat.last_message && newest < chat.last_message.id));
      const last = page[page.length - 1];
      if (hasMore && last && last.media_album_id && last.media_album_id !== '0') {
        const kept = page.filter(function (m) { return m.media_album_id !== last.media_album_id; });
        if (kept.length) page = kept;
      }
      return { messages: page, hasMore: hasMore };
    },

    // About AROUND_LIMIT messages around messageId (oldest first), for
    // opening a chat at a message (replies, the pinned banner).
    // 1.10.3, the floating date's tap: the id of the first message sent at
    // or after `start` (unix seconds, the day's start on the phone) and
    // before `end`, or 0. The whole chat only: getChatMessageByDate
    // knows no topics or threads.
    async firstOfDay(chatId, start, end) {
      const prev = await client.invoke({ _: 'getChatMessageByDate', chat_id: chatId, date: start - 1 }).catch(function () { return null; });
      if (!prev || !prev.id) return 0;
      const r = await historyInvoke(chatId, null, prev.id, -3, 4).catch(function () { return { messages: [] }; });
      let first = null;
      for (const m of r.messages) {
        if (m.id > prev.id && m.date >= start && (!first || m.id < first.id)) first = m;
      }
      return first && first.date < end ? first.id : 0;
    },

    // 1.22.4: around a message, which is fetched first when TDLib doesn't
    // have it yet (its history around an unknown message came back empty:
    // a chat opened from a saved forward waited for good).
    async historyAroundLoaded(chatId, messageId, thread) {
      let page = await this.getHistoryAround(chatId, messageId, thread);
      if (!page.some(function (m) { return m.id === messageId; })) {
        await this.getMessage(chatId, messageId);
        page = await this.getHistoryAround(chatId, messageId, thread);
        // (TDLib fills history in parts: once more when it gave few.)
        if (page.length < 5) page = await this.getHistoryAround(chatId, messageId, thread);
      }
      return page;
    },

    async getHistoryAround(chatId, messageId, thread) {
      const r = await historyInvoke(chatId, thread, messageId, -Math.floor(AROUND_LIMIT / 2), AROUND_LIMIT);
      const page = r.messages.slice();
      await completeAlbum(chatId, page, thread);
      return page.reverse();
    },

    // Chats of a list (key: see chatListOf; default the main list), in the
    // list's order.
    // Pinned chats come first, in their pinned order (for folders, the
    // folder's own list), then the rest.
    getChats(limit, key) {
      key = key || MAIN;
      const pins = pinnedIds(key);
      const out = [];
      chats.forEach(function (c) {
        if (pins.indexOf(c.id) !== -1) return;
        const pos = placeIn(c, key);
        if (pos) out.push({ chat: c, order: BigInt(pos.order) });
      });
      out.sort(function (a, b) { return a.order < b.order ? 1 : a.order > b.order ? -1 : 0; });
      return pins.map(function (id) { return chats.get(id); })
        .concat(out.map(function (x) { return x.chat; })).slice(0, limit);
    },

    getMainChats(limit) {
      return this.getChats(limit, MAIN);
    },

    // ---- folders and the archive ----

    getFolders() {
      return folders.slice();
    },

    // How many of a list's chats are unread, counting only ones with
    // notifications on (1.7.1, the folder tabs' badges). TDLib's count
    // (updateUnreadChatCount) when it sent one, else the chats loaded.
    // 1.10.2: online now, and for a minute more.
    touchOnline() {
      function setOnline(on) {
        client.invoke({ _: 'setOption', name: 'online', value: { _: 'optionValueBoolean', value: on } }).catch(function () {});
      }
      if (!onlineOn) { onlineOn = true; setOnline(true); }
      clearTimeout(onlineTimer);
      onlineTimer = setTimeout(function () { onlineOn = false; setOnline(false); }, 60000);
      if (onlineTimer.unref) onlineTimer.unref();
    },

    // 1.10.2: "typing..." / "sending a photo..." for the others in a chat
    // (or a topic / comments: thread from threadOf). kind: typing, photo,
    // video, file, sticker, cancel.
    async chatAction(chatId, kind, thread) {
      const ACTIONS = { typing: 'chatActionTyping', photo: 'chatActionUploadingPhoto', video: 'chatActionUploadingVideo',
        file: 'chatActionUploadingDocument', sticker: 'chatActionChoosingSticker', cancel: 'chatActionCancel',
        // (1.12.0: recording in the app, then sending it.)
        record_voice: 'chatActionRecordingVoiceNote', record_note: 'chatActionRecordingVideoNote',
        voice: 'chatActionUploadingVoiceNote', note: 'chatActionUploadingVideoNote' };
      if (!ACTIONS[kind]) return;
      const key = chatId + '|' + (thread ? thread.query : '') + '|' + kind;
      const now = Date.now();
      if (kind !== 'cancel' && now - (actionsSent.get(key) || 0) < 4000) return;
      actionsSent.set(key, now);
      if (actionsSent.size > 200) actionsSent.delete(actionsSent.keys().next().value);
      const q = { _: 'sendChatAction', chat_id: chatId, action: { _: ACTIONS[kind] } };
      if (thread && thread.topic) q.topic_id = { _: 'messageTopicForum', forum_topic_id: thread.topic };
      else if (thread && thread.root) q.topic_id = { _: 'messageTopicThread', message_thread_id: thread.root };
      await client.invoke(q).catch(function () {});
    },

    // 1.10.2: a voice / video message we played: listened (its dot goes,
    // and the sender sees it).
    // 1.10.5: the reply keyboard a bot shows in this chat: { msg, rows:
    // [[{ text, kind: 'text' | 'other' }]], placeholder, oneTime }, or null.
    // 1.22.3: may this chat have bot commands (a bot's private chat, or a
    // group: its bots')? The app then asks botCommands.
    mayHaveBots(chat) {
      const t = chat.type || {};
      if (t._ === 'chatTypePrivate') { const u = users.get(t.user_id); return !!(u && u.isBot); }
      return t._ === 'chatTypeBasicGroup' || (t._ === 'chatTypeSupergroup' && !t.is_channel);
    },

    // 1.22.3: the commands the chat's bots offer, for the box's menu and
    // "/" suggestions: { commands: [{ command, description, bot }], menu }.
    // A bot's private chat: its bot_info (menu = its menu button's text
    // when it opens a web app instead of the list); a group: each bot's
    // list (a command is named /cmd@bot when there are several bots). Kept
    // 10 minutes, dropped on full info updates.
    async botCommands(chat) {
      const had = botCommandCache.get(chat.id);
      if (had && Date.now() - had.at < 600000) return had.value;
      const t = chat.type || {};
      let lists = [], menu = null;
      if (t._ === 'chatTypePrivate') {
        const u = users.get(t.user_id);
        if (u && u.isBot) {
          const full = await client.invoke({ _: 'getUserFullInfo', user_id: t.user_id }).catch(function () { return null; });
          const info = full && full.bot_info;
          if (info) {
            lists = [{ bot_user_id: t.user_id, commands: info.commands || [] }];
            if (info.menu_button && info.menu_button.text) menu = { text: String(info.menu_button.text).slice(0, 64) };
          }
        }
      } else if (t._ === 'chatTypeSupergroup' && !t.is_channel) {
        const full = await client.invoke({ _: 'getSupergroupFullInfo', supergroup_id: t.supergroup_id }).catch(function () { return null; });
        lists = (full && full.bot_commands) || [];
      } else if (t._ === 'chatTypeBasicGroup') {
        const full = await client.invoke({ _: 'getBasicGroupFullInfo', basic_group_id: t.basic_group_id }).catch(function () { return null; });
        lists = (full && full.bot_commands) || [];
      }
      const several = lists.filter(function (l) { return l.commands && l.commands.length; }).length > 1;
      const commands = [];
      lists.forEach(function (l) {
        const u = users.get(l.bot_user_id);
        const name = u && u.username ? u.username : '';
        (l.commands || []).forEach(function (c) {
          if (commands.length >= 200 || !c.command) return;
          commands.push({
            command: String(c.command).slice(0, 64) + (several && name ? '@' + name : ''),
            description: String(c.description || '').slice(0, 256),
            bot: u ? u.name : ''
          });
        });
      });
      const value = { commands: commands, menu: menu };
      botCommandCache.set(chat.id, { at: Date.now(), value: value });
      if (botCommandCache.size > 300) botCommandCache.delete(botCommandCache.keys().next().value);
      return value;
    },

    async replyKeyboard(chat) {
      let m = keyboards.get(chat.id);
      if (m === undefined) {
        m = chat.reply_markup_message_id ? await this.getMessage(chat.id, chat.reply_markup_message_id) : null;
        keyboards.set(chat.id, m);
      }
      const k = m && m.reply_markup;
      if (!k || k._ !== 'replyMarkupShowKeyboard') return null;
      return {
        msg: m.id,
        rows: k.rows.slice(0, 30).map(function (row) {
          return row.slice(0, 12).map(function (b) {
            return { text: String(b.text || '').slice(0, 200), kind: b.type && b.type._ === 'keyboardButtonTypeText' ? 'text' : 'other' };
          });
        }),
        placeholder: k.input_field_placeholder || '',
        oneTime: !!k.one_time
      };
    },

    // 1.10.5: a button under a bot's message (callback data only; the
    // button is looked up on the message itself, never taken from the
    // app): { text, alert, url } from getCallbackQueryAnswer.
    async pressButton(chatId, messageId, row, col) {
      const m = await this.getMessage(chatId, messageId);
      const k = m && m.reply_markup;
      const b = k && k._ === 'replyMarkupInlineKeyboard' && k.rows[row] && k.rows[row][col];
      if (!b) throw new Error(tr('This button is gone.'));
      const type = b.type || {};
      if (type._ === 'inlineKeyboardButtonTypeUrl') return { url: type.url };
      if (type._ === 'inlineKeyboardButtonTypeCopyText') return { text: (type.text || '').slice(0, 500) };
      if (type._ !== 'inlineKeyboardButtonTypeCallback') throw new Error(tr('Retrogram can\u2019t do what this button does yet.'));
      countAction();
      const a = await client.invoke({ _: 'getCallbackQueryAnswer', chat_id: chatId, message_id: messageId,
        payload: { _: 'callbackQueryPayloadData', data: type.data } });
      return { text: a.text || '', alert: !!a.show_alert, url: a.url || '' };
    },

    // 1.10.5: whether a voice / video message this long can be turned into
    // text: with Premium, or while the free weekly tries last.
    canTranscribe(duration) {
      const u = users.get(myId);
      if (u && u.premium) return true;
      return !!(speechTrial && speechTrial.left > 0 && (duration || 0) <= speechTrial.max);
    },

    // Telegram's recognizeSpeech: the text comes in updateMessageContent
    // (pending with partial text, then the text or an error), which bumps
    // the chat, so polls bring it. Its answer only comes once the text is
    // done (25 s and more), so this waits 1.5 s at most, for quick
    // refusals (no Premium, no tries left).
    async transcribe(chatId, messageId) {
      countAction();
      const asked = client.invoke({ _: 'recognizeSpeech', chat_id: chatId, message_id: messageId });
      asked.catch(function () {});
      await Promise.race([asked, new Promise(function (resolve) { setTimeout(resolve, 1500); })]);
    },

    async openContent(chatId, messageId) {
      await client.invoke({ _: 'openMessageContent', chat_id: chatId, message_id: messageId }).catch(function () {});
    },

    // Whether Telegram has said the list's count (updateUnreadChatCount).
    unreadKnown(key) {
      return unreadChats.has(key);
    },

    // Unread unmuted chats of a list (folder tabs, the app's badge).
    // 1.22.4: a forum counts by its topics (tg.listCounts, as the list's
    // badges do): Telegram doesn't lower a forum's own count as its topics
    // are read, so its count (updateUnreadChatCount) took read forums in.
    // Chats it counts that aren't loaded yet are loaded meanwhile, then
    // counted here.
    unreadChatCount(key) {
      let n = 0, readForums = 0;
      for (const c of chats.values()) {
        if (!placeIn(c, key) || this.isMuted(c)) continue;
        const own = c.unread_count > 0 || c.is_marked_as_unread;
        const shown = c.is_marked_as_unread || this.listCounts(c).unread > 0;
        if (shown) n++;
        else if (own) readForums++;
      }
      if (!unreadChats.has(key) || allLoaded.has(key)) return n;
      const told = Math.max(0, unreadChats.get(key) - readForums);
      if (told > n && Date.now() - (unreadLoading.get(key) || 0) > 60000) {
        unreadLoading.set(key, Date.now());
        const self = this;
        self.ensureChats(listChatCount(key) + 100, key).then(function () { bump(); }).catch(function () {});
      }
      return Math.max(n, told);
    },

    // Read (everything, and not marked unread any more) or marked unread
    // (1.7.1, a swipe in the chat list).
    async setChatRead(chatId, read) {
      countAction();
      const c = chats.get(chatId);
      if (!c) return;
      if (read) {
        if (c.last_message) {
          await client.invoke({ _: 'viewMessages', chat_id: chatId, message_ids: [c.last_message.id],
            source: { _: 'messageSourceChatList' }, force_read: true });
        }
        if (c.unread_mention_count) await client.invoke({ _: 'readAllChatMentions', chat_id: chatId }).catch(function () {});
        if (c.unread_reaction_count) await client.invoke({ _: 'readAllChatReactions', chat_id: chatId }).catch(function () {});
      }
      if (!!c.is_marked_as_unread !== !read) {
        await client.invoke({ _: 'toggleChatIsMarkedAsUnread', chat_id: chatId, is_marked_as_unread: !read });
      }
    },

    // Deletes a chat from the list (1.7.1): a private chat's history for
    // us (the chat goes), a group or channel left. The owner of a group
    // is refused (Telegram would want it deleted for everyone).
    async deleteChat(chatId) {
      const c = chats.get(chatId);
      if (!c) return;
      const t = c.type ? c.type._ : '';
      if (t === 'chatTypePrivate' || t === 'chatTypeSecret') {
        countAction();
        await client.invoke({ _: 'deleteChatHistory', chat_id: chatId, remove_from_chat_list: true, revoke: false });
        return;
      }
      if (!(await this.membership(c)).canLeave) throw new UserError(tr('You can\'t leave this chat here.'));
      countAction();
      await client.invoke({ _: 'leaveChat', chat_id: chatId });
      if (t === 'chatTypeBasicGroup') {
        await client.invoke({ _: 'deleteChatHistory', chat_id: chatId, remove_from_chat_list: true, revoke: false }).catch(function () {});
      }
    },

    // A folder's name and chosen chats: { name, chatIds }, or null. Telegram
    // keeps the folder's pinned chats apart from its other chosen ones
    // (pinned_chat_ids / included_chat_ids); both are chosen here.
    async getFolder(id) {
      try {
        const f = await client.invoke({ _: 'getChatFolder', chat_folder_id: id });
        const chatIds = (f.pinned_chat_ids || []).concat((f.included_chat_ids || []).filter(function (c) {
          return (f.pinned_chat_ids || []).indexOf(c) === -1;
        }));
        return { name: f.name && f.name.text ? f.name.text.text : '', chatIds: chatIds, raw: f };
      } catch (err) {
        return null;
      }
    },

    // Creates (id 0) or changes a folder: its name and chosen chats. Other
    // folder settings (made in other apps: "all groups" etc.) are kept.
    async saveFolder(id, name, chatIds) {
      countAction();
      const existing = id ? await this.getFolder(id) : null;
      const base = existing ? existing.raw : {
        icon: null, color_id: -1, is_shareable: false, pinned_chat_ids: [], excluded_chat_ids: [],
        exclude_muted: false, exclude_read: false, exclude_archived: false, include_contacts: false,
        include_non_contacts: false, include_bots: false, include_groups: false, include_channels: false
      };
      // Chosen chats that were pinned in the folder stay pinned (and are
      // listed only there); the rest are included; none can be excluded.
      const pinned = (base.pinned_chat_ids || []).filter(function (c) { return chatIds.indexOf(c) !== -1; });
      const folder = Object.assign({}, base, {
        _: 'chatFolder',
        name: { _: 'chatFolderName', text: { _: 'formattedText', text: name, entities: [] }, animate_custom_emoji: false },
        included_chat_ids: chatIds.filter(function (c) { return pinned.indexOf(c) === -1; }),
        pinned_chat_ids: pinned,
        excluded_chat_ids: (base.excluded_chat_ids || []).filter(function (c) { return chatIds.indexOf(c) === -1; })
      });
      if (id) {
        await client.invoke({ _: 'editChatFolder', chat_folder_id: id, folder: folder });
        return id;
      }
      const info = await client.invoke({ _: 'createChatFolder', folder: folder });
      return info.id;
    },

    async deleteFolder(id) {
      countAction();
      await client.invoke({ _: 'deleteChatFolder', chat_folder_id: id, leave_chat_ids: [] });
    },

    // Is the chat pinned in this list (key: see chatListOf)? Each list has
    // its own pins: All, the archive, and every folder.
    isPinnedIn(chat, key) {
      return pinnedIds(key).indexOf(chat.id) !== -1;
    },

    // Where a pinned chat is among the list's pins: { index, count }, or null.
    pinPlace(chat, key) {
      const pins = pinnedIds(key);
      const i = pins.indexOf(chat.id);
      return i === -1 ? null : { index: i, count: pins.length };
    },

    async setPinnedIn(chatId, key, pinned) {
      countAction();
      await client.invoke({ _: 'toggleChatIsPinned', chat_list: chatListOf(key), chat_id: chatId, is_pinned: pinned });
      await this.refreshPins(key);
    },

    // 1.7.0, reordering by dragging. Each takes the whole new order, which
    // must hold exactly what's there now (a page can't add or drop any).
    async setPinOrder(key, ids) {
      const pins = pinnedIds(key);
      if (!sameItems(pins, ids)) throw new UserError(tr('The pinned chats changed meanwhile. Try again.'));
      countAction();
      await client.invoke({ _: 'setPinnedChats', chat_list: chatListOf(key), chat_ids: ids });
      await this.refreshPins(key);
    },

    async setFolderOrder(ids) {
      if (!sameItems(folders.map(function (f) { return f.id; }), ids)) throw new UserError(tr('The folders changed meanwhile. Try again.'));
      countAction();
      await client.invoke({ _: 'reorderChatFolders', chat_folder_ids: ids, main_chat_list_position: mainListPosition });
    },

    async setStickerSetOrder(ids, emoji) {
      const type = { _: emoji ? 'stickerTypeCustomEmoji' : 'stickerTypeRegular' };
      const r = await client.invoke({ _: 'getInstalledStickerSets', sticker_type: type });
      const have = r.sets.filter(function (set) { return !set.is_archived; }).map(function (set) { return String(set.id); });
      if (!sameItems(have, ids)) throw new UserError(tr('Your sticker packs changed meanwhile. Try again.'));
      countAction();
      await client.invoke({ _: 'reorderInstalledStickerSets', sticker_type: type, sticker_set_ids: ids });
    },

    // Moves a pinned chat one place up (dir -1) or down (+1) among the pins.
    async movePin(chatId, key, dir) {
      countAction();
      const pins = pinnedIds(key);
      const i = pins.indexOf(chatId);
      const j = i + dir;
      if (i === -1 || j < 0 || j >= pins.length) return;
      pins[i] = pins[j];
      pins[j] = chatId;
      await client.invoke({ _: 'setPinnedChats', chat_list: chatListOf(key), chat_ids: pins });
      await this.refreshPins(key);
    },

    // After changing a folder's pins: read them again (don't wait for
    // updateChatFolders).
    async refreshPins(key) {
      if (/^folder:\d+$/.test(key)) {
        folderPins.delete(Number(key.slice(7)));
        await loadFolderPins(Number(key.slice(7)));
      }
      bump();
    },

    async setArchived(chatId, archived) {
      countAction();
      await client.invoke({ _: 'addChatToList', chat_id: chatId, chat_list: chatListOf(archived ? 'chatListArchive' : MAIN) });
    },

    // For the "Archived chats" row: { count, unread, names } (known chats).
    archiveSummary() {
      const list = this.getChats(1000, 'chatListArchive');
      return {
        count: list.length,
        unread: list.reduce((n, c) => n + (this.unreadCount(c) > 0 ? 1 : 0), 0),
        names: list.slice(0, 3).map(function (c) { return c.title; })
      };
    },

    // ---- the chat header's second line ----

    // "typing...", "online", "last seen ...", "12 members", "300 subscribers", or ''.
    // What Telegram's search shows under a chat's name (1.13.2): a
    // public group's / channel's @name with its count, "bot", else last
    // seen / the member count (no typing).
    searchSubtitle(chat) {
      const t = chat.type || {};
      if (t._ === 'chatTypePrivate') {
        if (this.isSavedMessages(chat) || this.isRepliesChat(chat)) return '';   // (1.17.0: not "bot")
        const u = users.get(t.user_id);
        if (!u || u.deleted) return '';
        if (u.isBot) return u.username ? '@' + u.username + ', ' + tr('bot') : tr('bot');
        return statusText(u.status);
      }
      if (t._ === 'chatTypeSupergroup') {
        const sg = supergroups.get(t.supergroup_id);
        if (!sg) return '';
        const count = sg.members ? members(sg.members, t.is_channel) : (t.is_channel ? tr('channel') : tr('group'));
        return sg.username ? '@' + sg.username + ', ' + count : count;
      }
      if (t._ === 'chatTypeBasicGroup') {
        const bg = basicGroups.get(t.basic_group_id);
        return bg && bg.members ? members(bg.members) : tr('group');
      }
      return '';
    },

    chatSubtitle(chat) {
      const now = Date.now();
      const acts = chatActions.get(chat.id);
      const active = [];
      if (acts) {
        acts.forEach(function (a, key) {
          if (a.until > now && Number(key) !== myId) active.push(a);
        });
      }
      const t = chat.type || {};
      if (active.length) {
        const what = actionLabel(active[0].action);
        if (t._ === 'chatTypePrivate') return tr(what + '...');
        if (active.length > 1 && what === 'typing') return tp(active.length, '%ld person is typing...', '%ld people are typing...');
        const s = active[0].sender;
        const u = s && s.user_id ? users.get(s.user_id) : null;
        return tr('%@ is ' + what + '...', u ? u.name.split(' ')[0] : tr('Someone'));
      }
      if (t._ === 'chatTypePrivate') {
        if (this.isSavedMessages(chat) || this.isRepliesChat(chat)) return '';   // (1.17.0: not "bot")
        const u = users.get(t.user_id);
        if (!u || u.deleted) return '';
        if (u.isBot) return tr('bot');
        return statusText(u.status);
      }
      if (t._ === 'chatTypeBasicGroup') {
        const bg = basicGroups.get(t.basic_group_id);
        return bg && bg.members ? members(bg.members) : '';
      }
      if (t._ === 'chatTypeSupergroup') {
        const sg = supergroups.get(t.supergroup_id);
        if (!sg || !sg.members) return '';
        return members(sg.members, t.is_channel);
      }
      return '';
    },

    // ---- mentions ----

    // Unread mentions of us in a chat: message ids, oldest first (at most
    // 100). If Telegram finds none while the chat still counts some, the
    // count is stale: it's cleared, so the @ button goes away.
    async unreadMentions(chatId, topic) {
      return unreadOf(chatId, 'searchMessagesFilterUnreadMention', 'unread_mention_count', 'readAllChatMentions', topic);
    },

    // The same for unread reactions to our messages (0.9.5).
    async unreadReactions(chatId, topic) {
      return unreadOf(chatId, 'searchMessagesFilterUnreadReaction', 'unread_reaction_count', 'readAllChatReactions', topic);
    },

    // Group members matching what was typed after "@", for suggestions:
    // [{ username, name }] (only members with a username can be mentioned
    // in plain text).
    // 1.4.0: also by name: "@Богд" offers Bogdan (any word of the name
    // starting with it), matched here on the chat's members (Telegram's
    // member search missed names), then Telegram's own results. 1.4.1:
    // people without a @username too ({ id, name, first, username: '' }):
    // picking one puts their first name in, sent as a mention by id.
    async mentionSuggestions(chatId, query) {
      const q = String(query || '').toLowerCase();
      const out = [];
      const seen = new Set();
      function matches(u) {
        if (!q || (u.username && u.username.toLowerCase().indexOf(q) === 0)) return true;
        return String(u.name || '').toLowerCase().split(/\s+/).some(function (w) { return w.indexOf(q) === 0; });
      }
      function add(id) {
        const u = id ? users.get(id) : null;
        if (!u || u.deleted || u.isBot && !u.username || id === myId || seen.has(id) || out.length >= 10 || !matches(u)) return;
        seen.add(id);
        out.push({ id: id, username: u.username || '', name: u.name, first: u.first || u.name });
      }
      (await memberIds(chatId)).forEach(add);
      try {
        const r = await client.invoke({ _: 'searchChatMembers', chat_id: chatId, query: query, limit: 30 });
        r.members.forEach(function (m) { add(m.member_id && m.member_id.user_id); });
      } catch (err) { /* (the members' list is enough) */ }
      return out;
    },

    // Whether a chat is in a list (e.g. 'chatListArchive', 'folder:3').
    isInList(chat, key) {
      return !!placeIn(chat, key);
    }
  };
}

module.exports = { create, UserError };
