'use strict';

// Telegram formatted text (text + entities) to HTML for bubbles: bold,
// italic, underline, strikethrough, code, pre, spoilers, quotes, and links.
//   - links (URL, text URL, email, phone) open outside Retrogram (target _blank);
//     t.me/<username>[/<post>] links open inside it (/resolve)
//   - @mentions open the user/chat (/resolve/<username>, /user/<id>)
// Entity offsets are in UTF-16 code units, like JavaScript strings.
// Everything is escaped; only http(s), mailto and tel links are made.

const { raw, esc } = require('./html');

const TME = /^(?:https?:\/\/)?(?:www\.)?(?:t\.me|telegram\.me)\/([A-Za-z0-9_]{3,32})(?:\/(\d+))?\/?$/i;

// A safe href for a URL, or '' if it isn't a web link.
function webHref(url) {
  const u = String(url).trim();
  const tme = TME.exec(u);
  if (tme) return '/resolve/' + tme[1] + (tme[2] ? '?post=' + tme[2] : '');
  if (/^https?:\/\//i.test(u)) return u;
  if (/^[a-z][a-z0-9+.-]*:/i.test(u)) return ''; // other schemes: not a link
  return 'http://' + u;
}

function link(href, inner, external, cls) {
  if (!href) return inner;
  return '<a href="' + esc(href) + '"' + (external ? ' target="_blank"' : '') +
    ' class="' + (cls || 'link') + '">' + inner + '</a>';
}

// Wraps already-escaped `inner` for one entity. `piece` is the entity's text.
function wrap(e, inner, piece, opts) {
  const t = e.type;
  switch (t._) {
    case 'textEntityTypeBold': return '<b>' + inner + '</b>';
    case 'textEntityTypeItalic': return '<i>' + inner + '</i>';
    case 'textEntityTypeUnderline': return '<u>' + inner + '</u>';
    case 'textEntityTypeStrikethrough': return '<s>' + inner + '</s>';
    case 'textEntityTypeCode': return '<code>' + inner + '</code>';
    case 'textEntityTypePre':
    case 'textEntityTypePreCode': return '<code class="pre">' + inner + '</code>';
    case 'textEntityTypeSpoiler': return '<span class="spoiler">' + inner + '</span>';
    case 'textEntityTypeBlockQuote':
    case 'textEntityTypeExpandableBlockQuote': return '<span class="quote">' + inner + '</span>';
    case 'textEntityTypeUrl': {
      const href = webHref(piece);
      return link(href, inner, href.charAt(0) !== '/');
    }
    case 'textEntityTypeTextUrl': {
      const href = webHref(t.url);
      return link(href, inner, href.charAt(0) !== '/');
    }
    case 'textEntityTypeEmailAddress': return link('mailto:' + piece, inner, false);
    case 'textEntityTypePhoneNumber': return link('tel:' + piece.replace(/[^\d+]/g, ''), inner, false);
    case 'textEntityTypeMention': {
      const name = piece.replace(/^@/, '');
      return /^[A-Za-z0-9_]{3,32}$/.test(name) ? link('/resolve/' + name, inner, false, 'mention') : inner;
    }
    case 'textEntityTypeMentionName': return link('/user/' + t.user_id, inner, false, 'mention');
    // 1.22.0: a hashtag searches the chat for it (opts.tagBase), else all chats.
    case 'textEntityTypeHashtag':
    case 'textEntityTypeCashtag':
      return link((opts.tagBase || '/search?q=') + encodeURIComponent(piece), inner, false, 'tag');
    // 1.22.0: a bot command is sent to the chat on a tap (app.js); without
    // JS it's text.
    case 'textEntityTypeBotCommand': return '<a href="#" class="tag command" data-command="' + esc(piece) + '">' + inner + '</a>';
    default: return inner; // custom emoji etc.: the text itself is the fallback
  }
}

// formattedText -> raw HTML (line breaks as <br>). opts.tagBase: where a
// hashtag goes, its text appended (1.22.0).
function formatText(ft, opts) {
  opts = opts || {};
  const text = ft && ft.text ? ft.text : '';
  const entities = (ft && ft.entities || []).filter(function (e) {
    return e.length > 0 && e.offset >= 0 && e.offset + e.length <= text.length;
  });
  const plain = function (s) { return esc(s).replace(/\r?\n/g, '<br>'); };
  if (!entities.length) return raw(plain(text));

  // Cut the text wherever an entity starts or ends; each piece is wrapped
  // in every entity covering it, outermost (longest) first.
  const cuts = [0, text.length];
  entities.forEach(function (e) { cuts.push(e.offset, e.offset + e.length); });
  const points = cuts.filter(function (v, i) { return cuts.indexOf(v) === i; }).sort(function (a, b) { return a - b; });
  let out = '';
  for (let i = 0; i < points.length - 1; i++) {
    const a = points[i];
    const b = points[i + 1];
    const covering = entities
      .filter(function (e) { return e.offset <= a && e.offset + e.length >= b; })
      .sort(function (x, y) { return (y.length - x.length) || (x.offset - y.offset); });
    let inner = plain(text.slice(a, b));
    for (let k = covering.length - 1; k >= 0; k--) {
      const e = covering[k];
      inner = wrap(e, inner, text.slice(e.offset, e.offset + e.length), opts);
    }
    out += inner;
  }
  return raw(out);
}

module.exports = { formatText, webHref };
