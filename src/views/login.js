'use strict';

// Telegram login steps. Each one is a plain form with a full page load,
// so login works even with JavaScript off.

const { html, csrfField, layout } = require('./html');

function errorLine(error) {
  return error ? html`<p class="error">${error}</p>` : '';
}

function lockForm(csrf) {
  return html`
<form method="post" action="/lock" class="panel subtle">
  ${csrfField(csrf)}
  <input type="submit" class="button secondary" value="Lock Retrogram">
</form>`;
}

function startOverForm(csrf) {
  return html`
<form method="post" action="/tg/reset" class="panel subtle">
  ${csrfField(csrf)}
  <input type="submit" class="button secondary" value="Start over">
</form>`;
}

function phoneForm(csrf, error, phone) {
  return html`
<form method="post" action="/tg/phone" class="panel">
  ${csrfField(csrf)}
  <p>Sign in to Telegram. Enter your phone number in international format.</p>
  ${errorLine(error)}
  <input type="tel" name="phone" value="${phone || ''}" placeholder="+1 555 123 4567" autocorrect="off">
  <input type="submit" class="button" value="Next">
</form>
<p class="note">Your Telegram session will be kept on this Retrogram server, so only
sign in on servers you trust. Use "Log out" when you're done.</p>`;
}

function codeHint(state) {
  const t = state.code_info && state.code_info.type ? state.code_info.type._ : '';
  switch (t) {
    case 'authenticationCodeTypeTelegramMessage': return 'The code was sent to your Telegram app on another device.';
    case 'authenticationCodeTypeSms': return 'The code was sent by SMS.';
    case 'authenticationCodeTypeCall': return 'You will get a phone call with the code.';
    case 'authenticationCodeTypeFragment': return 'The code was sent via Fragment.';
    default: return 'Enter the login code you received.';
  }
}

// 1.13.2: what the resend button does next.
function resendLabel(next) {
  const t = next ? next._ : '';
  if (/Sms/.test(t)) return 'Send the code by SMS';
  if (/Call/.test(t)) return 'Call me with the code';
  if (/TelegramMessage/.test(t)) return 'Send the code to Telegram';
  return 'Send the code another way';
}

function codeForm(csrf, error, state) {
  const phone = state.code_info ? state.code_info.phone_number : '';
  const canResend = state.code_info && state.code_info.next_type;
  return html`
<form method="post" action="/tg/code" class="panel">
  ${csrfField(csrf)}
  <p>${codeHint(state)}${phone ? ' (' + phone + ')' : ''}</p>
  ${errorLine(error)}
  <input type="text" name="code" pattern="[0-9]*" autocorrect="off" autocomplete="off" placeholder="Code">
  <input type="submit" class="button" value="Next">
</form>
${canResend ? html`
<form method="post" action="/tg/resend" class="panel subtle">
  ${csrfField(csrf)}
  <input type="submit" class="button secondary" value="${resendLabel(state.code_info.next_type)}">
</form>` : ''}`;
}

function passwordForm(csrf, error, state) {
  return html`
<form method="post" action="/tg/password" class="panel">
  ${csrfField(csrf)}
  <p>This account has two-step verification. Enter your cloud password.</p>
  ${state.password_hint ? html`<p class="hint">Hint: ${state.password_hint}</p>` : ''}
  ${errorLine(error)}
  <input type="password" name="password" autocorrect="off" autocapitalize="off" placeholder="Password">
  <input type="submit" class="button" value="Sign in">
</form>`;
}

function waitingNote(state) {
  return html`
<div class="panel">
  <p>Connecting to Telegram (${state._.replace('authorizationState', '')})...</p>
  <p><a href="/tg" class="button">Refresh</a></p>
</div>`;
}

function unsupportedNote(state) {
  return html`
<div class="panel">
  <p class="error">Telegram asked for a login step Retrogram doesn't support yet:
  <b>${state._.replace('authorizationState', '')}</b>.</p>
  <p>Finish this step in an official Telegram app, then try again here.</p>
  <p><a href="/tg" class="button">Refresh</a></p>
</div>`;
}

// Renders whatever the current auth state calls for.
// opts: { error, phone, gate (show the lock button) }
function loginPage(platform, csrf, state, opts) {
  opts = opts || {};
  let body;
  let canReset = true;
  switch (state._) {
    case 'authorizationStateWaitPhoneNumber':
      body = phoneForm(csrf, opts.error, opts.phone);
      canReset = false;
      break;
    case 'authorizationStateWaitCode':
      body = codeForm(csrf, opts.error, state);
      break;
    case 'authorizationStateWaitPassword':
      body = passwordForm(csrf, opts.error, state);
      break;
    case 'authorizationStateWaitTdlibParameters':
    case 'authorizationStateLoggingOut':
    case 'authorizationStateClosing':
    case 'authorizationStateClosed':
      body = waitingNote(state);
      break;
    default:
      body = unsupportedNote(state);
  }
  return layout({
    title: 'Sign in',
    platform: platform,
    body: html`${body}${canReset ? startOverForm(csrf) : ''}${opts.gate ? lockForm(csrf) : ''}`
  });
}

module.exports = { loginPage };
