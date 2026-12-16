'use strict';

const { t: tr } = require('../lang');

// Polls and quizzes (1.9.0): the data both the website and the app use
// (`pollData`), the block in a chat bubble (`pollBlock`), the poll's own
// page (`pollPage`: voting without JavaScript, results, who voted, take a
// vote back, stop, add an option) and the page to create one
// (`newPollPage`).

const { html, csrfField, layout } = require('./html');
const { timeOfDay, dayLabel } = require('./time');
const { avatar } = require('./avatar');

// Why we can't vote, in plain words (null: we can, or it doesn't matter).
function restrictionText(r) {
  switch (r && r._) {
    case 'pollVoteRestrictionReasonMembershipRequired': return tr('Only people who have been members for a day can vote.');
    case 'pollVoteRestrictionReasonCountryRestricted': return tr('Voting isn\'t open to your country.');
    case 'pollVoteRestrictionReasonOther': return tr('You can\'t vote in this poll.');
    default: return null;
  }
}

// A poll message's state for showing it:
// { question, description, kind ("Anonymous Poll" ...), options [{ i,
// text, votes, percent, chosen, correct }] (in the poll's order), total,
// quiz, multiple, anonymous, closed, voted, results (counts are shown),
// canVote, canRetract, canVoters, canAdd, explanation, closeDate,
// restriction }.
function pollData(m) {
  const c = m.content;
  const p = c.poll;
  const quiz = p.type && p.type._ === 'pollTypeQuiz';
  const correct = quiz ? (p.type.correct_option_ids || []) : [];
  const voted = p.options.some(function (o) { return o.is_chosen; });
  const closed = !!p.is_closed;
  const results = (voted || closed) && p.can_see_results !== false;
  const order = p.option_order && p.option_order.length === p.options.length ? p.option_order : p.options.map(function (o, i) { return i; });
  const options = order.map(function (i) {
    const o = p.options[i];
    return {
      i: i,
      text: o.text ? o.text.text : '',
      votes: o.voter_count || 0,
      percent: o.vote_percentage || 0,
      chosen: !!o.is_chosen,
      correct: correct.indexOf(i) >= 0
    };
  });
  const anonymous = !!p.is_anonymous;
  const kind = closed ? tr('Final Results') : quiz ? (anonymous ? tr('Anonymous Quiz') : tr('Quiz')) : (anonymous ? tr('Anonymous Poll') : tr('Public Poll'));
  const sending = !!m.sending_state || m.scheduling_state;
  return {
    question: p.question ? p.question.text : '',
    description: c.description && c.description.text ? c.description.text : '',
    kind: kind,
    options: options,
    total: p.total_voter_count || 0,
    quiz: quiz,
    multiple: !!p.allows_multiple_answers,
    anonymous: anonymous,
    closed: closed,
    voted: voted,
    results: results,
    canVote: !closed && !voted && !p.vote_restriction_reason && !sending,
    canRetract: voted && !closed && !quiz && p.allows_revoting !== false,
    canVoters: !!p.can_get_voters && !anonymous && results,
    canAdd: !!c.can_add_option && !closed,
    explanation: quiz && voted && p.type.explanation && p.type.explanation.text ? p.type.explanation.text : '',
    closeDate: !closed && p.close_date ? p.close_date : 0,
    restriction: closed || voted ? null : restrictionText(p.vote_restriction_reason)
  };
}

function votesLabel(n, quiz) {
  if (!n) return quiz ? 'No answers' : 'No votes';
  return n + (quiz ? (n === 1 ? ' answer' : ' answers') : (n === 1 ? ' vote' : ' votes'));
}

function closesLabel(d) {
  return d.closeDate ? 'ends ' + (Math.abs(d.closeDate - Date.now() / 1000) < 86400 ? timeOfDay(d.closeDate) : dayLabel(d.closeDate) + ' ' + timeOfDay(d.closeDate)) : '';
}

// An option's mark once results show: ✓ chosen / the quiz's answer, ✗ a
// wrong quiz answer of ours.
function optionClass(d, o) {
  let k = 'poll-res';
  if (o.chosen) k += ' chosen';
  if (d.quiz && o.correct) k += ' correct';
  if (d.quiz && o.chosen && !o.correct) k += ' wrong';
  return k;
}

const BAR_PX = 180; // the bars' full width in the 240 px bubble (after the percentage)

// The block in a chat's bubble. With JavaScript a tap on an option votes
// (app.js, data-vote; a poll with several answers ticks first, then
// "Vote"); without, options and the footer open the poll's page.
function pollBlock(m, chat) {
  const d = pollData(m);
  const page = '/chat/' + chat.id + '/poll/' + m.id;
  const opts = d.results
    ? d.options.map(function (o) {
      return html`<li class="${optionClass(d, o)}"><span class="poll-pct">${o.percent}%</span><span class="poll-text">${o.text}</span><span class="poll-bar" style="width:${Math.max(2, Math.round(BAR_PX * o.percent / 100))}px"></span></li>`;
    })
    : d.options.map(function (o) {
      return html`<li class="poll-opt${o.chosen ? ' chosen' : ''}"><a href="${page}"${d.canVote ? html` data-vote="${o.i}"` : ''}><span class="poll-radio${d.multiple ? ' multi' : ''}"></span><span class="poll-text">${o.text}</span></a></li>`;
    });
  const sub = [d.kind, closesLabel(d)].filter(Boolean).join(' · ');
  return html`<div class="poll" data-poll="${page}" data-msg="${m.id}"${d.multiple && d.canVote ? html` data-multi="1"` : ''}>
<div class="poll-q">${d.question}</div>
${d.description ? html`<div class="poll-desc">${d.description}</div>` : ''}
<div class="poll-kind">${sub}</div>
<ul class="poll-options">${opts}</ul>
${d.explanation ? html`<div class="poll-expl">${d.explanation}</div>` : ''}
${d.restriction ? html`<div class="poll-note">${d.restriction}</div>` : ''}
<a class="poll-foot" href="${page}">${d.multiple && d.canVote ? html`<span class="poll-submit" data-submit="1">Vote</span>` : ''}<span class="poll-count">${d.voted && !d.results ? 'Results after the poll closes' : d.results && d.canVoters ? 'View results' : votesLabel(d.total, d.quiz)}</span></a>
</div>`;
}

// The poll's page: vote (plain forms), results with who voted (`voters`:
// option index -> { voters, next }), take the vote back, stop it, add
// an option. opts: { platform, csrf, chat, msg, data, voters, canStop,
// back, error, note }.
function pollPage(opts) {
  const d = opts.data;
  const base = '/chat/' + opts.chat.id + '/poll/' + opts.msg.id;
  const csrf = csrfField(opts.csrf);
  let body;
  if (d.canVote) {
    const type = d.multiple ? 'checkbox' : 'radio';
    body = html`<form method="post" action="${base}/vote">${csrf}
<div class="group">${d.options.map(function (o) {
      return html`<label class="item check-row"><input type="${type}" name="options" value="${o.i}"> <span>${o.text}</span></label>`;
    })}</div>
<div class="actions"><button type="submit" class="button">Vote</button></div>
</form>`;
  } else {
    body = d.options.map(function (o) {
      const list = opts.voters && opts.voters[o.i];
      const who = list && list.voters.length ? html`<div class="group">${list.voters.map(function (v) {
        return html`<a class="item voter" href="${v.chat ? '/chat/' + v.id + '/info' : '/user/' + v.id + '/info'}">${avatar(v.name, v.accent, v.id, 'small', v.photo)}<span>${v.name}</span></a>`;
      })}${list.next ? html`<a class="item more" href="${base}?option=${o.i}&from=${list.next}">More</a>` : ''}</div>` : '';
      return html`<p class="group-title">${o.text}${d.results ? html` · ${o.percent}% (${o.votes})` : ''}${o.chosen ? ' · your vote' : ''}${d.quiz && o.correct ? ' · right answer' : ''}</p>
<div class="group poll-page-bar"><span class="${optionClass(d, o)}"><span class="poll-bar" style="width:${d.results ? Math.max(o.percent, 1) : 0}%"></span></span></div>${who}`;
    });
  }
  return layout({
    title: d.quiz ? 'Quiz' : 'Poll',
    platform: opts.platform,
    bodyClass: 'settings-page poll-page',
    back: { href: opts.back, label: 'Back' },
    body: html`
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
${opts.note ? html`<p class="group-message saved">${opts.note}</p>` : ''}
<p class="poll-page-q">${d.question}</p>
${d.description ? html`<p class="group-note">${d.description}</p>` : ''}
<p class="group-note">${[d.kind, votesLabel(d.total, d.quiz), closesLabel(d)].filter(Boolean).join(' · ')}</p>
${d.restriction ? html`<p class="group-message error">${d.restriction}</p>` : ''}
${body}
${d.explanation ? html`<p class="group-title">Explanation</p><p class="group-note">${d.explanation}</p>` : ''}
${d.canAdd ? html`<form method="post" action="${base}/add">${csrf}<p class="group-title">Add an option</p><div class="group fields"><input type="text" name="text" maxlength="100" placeholder="Option"></div><div class="actions"><button type="submit" class="button secondary">Add</button></div></form>` : ''}
${d.canRetract ? html`<form method="post" action="${base}/retract">${csrf}<div class="actions"><button type="submit" class="button secondary">Retract vote</button></div></form>` : ''}
${opts.canStop && !d.closed ? html`<form method="post" action="${base}/stop" onsubmit="return confirm('Stop the poll? Nobody can vote after that.');">${csrf}<div class="actions"><button type="submit" class="button danger">Stop poll</button></div></form>` : ''}`
  });
}

const DURATIONS = [[0, 'No limit'], [300, '5 minutes'], [3600, '1 hour'], [21600, '6 hours'], [86400, '1 day'], [604800, '1 week']];
const POLL_OPTIONS = 10;

// The page to create a poll (or quiz). v: what was typed (after an error).
function newPollPage(opts) {
  const v = opts.values || {};
  const opt = v.options || [];
  const box = function (name, label, on, note) {
    return html`<label class="item check-row"><input type="checkbox" name="${name}" value="1"${on ? ' checked' : ''}> <span>${label}</span></label>${note ? html`<p class="group-note">${note}</p>` : ''}`;
  };
  const fresh = !opts.values;
  const rows = [];
  for (let i = 0; i < POLL_OPTIONS; i++) {
    rows.push(html`<input type="text" name="option${i}" value="${opt[i] || ''}" maxlength="100" placeholder="${i < 2 ? 'Option ' + (i + 1) : 'Option ' + (i + 1) + ' (optional)'}">`);
  }
  const correct = [];
  for (let i = 0; i < POLL_OPTIONS; i++) correct.push(html`<option value="${i}"${Number(v.correct) === i ? ' selected' : ''}>Option ${i + 1}</option>`);
  return layout({
    title: 'New Poll',
    platform: opts.platform,
    bodyClass: 'settings-page poll-new',
    back: { href: opts.back, label: 'Cancel' },
    body: html`
${opts.error ? html`<p class="group-message error">${opts.error}</p>` : ''}
<form method="post" action="/chat/${opts.chat.id}/poll${opts.query ? '?' + opts.query : ''}">
  ${csrfField(opts.csrf)}
  <p class="group-title">Question</p>
  <div class="group fields"><input type="text" name="question" value="${v.question || ''}" maxlength="255" placeholder="Ask a question"></div>
  <p class="group-title">Description</p>
  <div class="group fields"><input type="text" name="description" value="${v.description || ''}" maxlength="1024" placeholder="Add a description (optional)"></div>
  <p class="group-title">Options</p>
  <div class="group fields">${rows}</div>
  <p class="group-title">Settings</p>
  <div class="group">
    ${opts.channel ? '' : box('public', 'Show who voted', v.public)}
    ${box('multiple', 'Allow multiple answers', v.multiple)}
    ${opts.channel ? '' : box('adding', 'Allow adding options', v.adding)}
    ${box('revote', 'Allow changing the vote', fresh ? true : v.revote)}
    ${box('shuffle', 'Shuffle options', v.shuffle)}
    ${box('quiz', 'Quiz (one right answer)', v.quiz)}
  </div>
  <p class="group-note">${opts.channel ? 'Polls in channels are anonymous. ' : ''}Adding options works only when voters are shown. A quiz has one answer and no changing the vote.</p>
  <p class="group-title">Quiz: right answer</p>
  <div class="group fields"><select name="correct">${correct}</select>
  <input type="text" name="explanation" value="${v.explanation || ''}" maxlength="200" placeholder="Explanation (optional)"></div>
  <p class="group-title">Duration</p>
  <div class="group fields"><select name="period">${DURATIONS.map(function (d) { return html`<option value="${d[0]}"${Number(v.period) === d[0] ? ' selected' : ''}>${d[1]}</option>`; })}</select></div>
  <div class="actions"><button type="submit" class="button">Send</button></div>
</form>`
  });
}

// Reads a new poll from a form or the app's POST (fields as in
// newPollPage; the app sends options as `options` = JSON array). Returns
// { poll } or { error, values }.
function readNewPoll(body, channel) {
  const str = function (k) { return String(body[k] || '').trim(); };
  let options = [];
  if (body.options !== undefined) {
    try { options = JSON.parse(String(body.options)); } catch (e) { options = []; }
    if (!Array.isArray(options)) options = [];
    options = options.map(function (o) { return String(o || '').trim(); });
  } else {
    for (let i = 0; i < POLL_OPTIONS; i++) options.push(str('option' + i));
  }
  const values = {
    question: str('question'), description: str('description'), options: options,
    public: body.public === '1', multiple: body.multiple === '1', adding: body.adding === '1',
    revote: body.revote === '1', shuffle: body.shuffle === '1', quiz: body.quiz === '1',
    correct: parseInt(body.correct, 10) || 0, explanation: str('explanation'),
    period: parseInt(body.period, 10) || 0
  };
  const filled = options.filter(Boolean);
  const fail = function (message) { return { error: message, values: values }; };
  if (!values.question) return fail(tr('Type a question.'));
  if (values.question.length > 255) return fail(tr('The question is too long (255 characters at most).'));
  if (values.description.length > 1024) return fail(tr('The description is too long.'));
  if (filled.length < 2) return fail(tr('Add at least two options.'));
  if (filled.length > POLL_OPTIONS) return fail(tr('At most %ld options.', POLL_OPTIONS));
  if (filled.some(function (o) { return o.length > 100; })) return fail(tr('An option is 100 characters at most.'));
  if (values.explanation.length > 200) return fail(tr('The explanation is 200 characters at most.'));
  if (DURATIONS.every(function (d) { return d[0] !== values.period; })) values.period = 0;
  // The right answer counts among the filled options (empty ones are left out).
  let correct = -1;
  if (values.quiz) {
    if (!options[values.correct]) return fail(tr('The right answer must be one of the options.'));
    correct = options.slice(0, values.correct).filter(Boolean).length;
  }
  const anonymous = channel || !values.public;
  return {
    values: values,
    poll: {
      question: values.question, description: values.description, options: filled,
      anonymous: anonymous, multiple: values.multiple, adding: values.adding && !anonymous,
      revote: values.revote, shuffle: values.shuffle, quiz: values.quiz, correct: correct,
      explanation: values.quiz ? values.explanation : '', period: values.period
    }
  };
}

module.exports = { pollData, pollBlock, pollPage, newPollPage, readNewPoll };
