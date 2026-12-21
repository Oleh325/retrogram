'use strict';

const { loginPage } = require('../views/login');
const { WAIT_PHONE, app, currentClient, describeError, gate, send, sessions } = require('./common');

// ---- Telegram login -------------------------------------------------------

function renderLogin(res, req, state, opts, status) {
  opts = Object.assign({ gate: !!gate }, opts);
  send(res, loginPage(res.locals.platform, req.rgSession.csrf, state, opts), status);
}

app.get('/tg', async function (req, res) {
  const tg = await currentClient(req);
  if (tg && tg.isReady()) return res.redirect(303, '/chats');
  renderLogin(res, req, tg ? tg.getAuthState() : WAIT_PHONE);
});

// Runs one login step. On a TDLib error, shows the same form with the message.
// Only the phone step may start a new TDLib client.
function loginStep(expectedState, field, method) {
  const isPhone = expectedState === WAIT_PHONE._;
  return async function (req, res) {
    const value = String(req.body[field] || '').trim();
    let tg = await currentClient(req);
    if (!tg && !isPhone) return res.redirect(303, '/tg');
    const state = tg ? tg.getAuthState() : WAIT_PHONE;
    if (state._ !== expectedState) return res.redirect(303, '/tg');
    if (!value) return renderLogin(res, req, state, { error: 'This field is required.' }, 400);
    if (!tg) tg = await sessions.getClient(req.rgSession, { create: true, ip: req.ip });
    try {
      await tg[method](value);
    } catch (err) {
      return renderLogin(res, req, tg.getAuthState(),
        { error: describeError(err), phone: isPhone ? value : '' }, 400);
    }
    res.redirect(303, '/tg');
  };
}

app.post('/tg/phone', loginStep(WAIT_PHONE._, 'phone', 'submitPhone'));
app.post('/tg/code', loginStep('authorizationStateWaitCode', 'code', 'submitCode'));
app.post('/tg/password', loginStep('authorizationStateWaitPassword', 'password', 'submitPassword'));

app.post('/tg/resend', async function (req, res) {
  const tg = await currentClient(req);
  if (!tg) return res.redirect(303, '/tg');
  try {
    await tg.resendCode();
  } catch (err) {
    return renderLogin(res, req, tg.getAuthState(), { error: describeError(err) }, 400);
  }
  res.redirect(303, '/tg');
});

// "Log out" and "Start over": end the Telegram session, delete its data,
// and give the visitor a fresh session id.
async function endSession(req, res) {
  await sessions.end(req.rgSession);
  sessions.newSession(req, res);
  res.redirect(303, '/tg');
}
app.post('/tg/logout', endSession);
app.post('/tg/reset', endSession);
