'use strict';

const { html, layout } = require('./html');

function unlockPage(platform, error) {
  return layout({
    title: 'Retrogram',
    platform: platform,
    body: html`
<form method="post" action="/unlock" class="panel">
  <p>Enter the app password.</p>
  ${error ? html`<p class="error">${error}</p>` : ''}
  <input type="password" name="password" autocorrect="off" autocapitalize="off" placeholder="App password">
  <input type="submit" class="button" value="Unlock">
</form>`
  });
}

module.exports = { unlockPage };
