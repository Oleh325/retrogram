'use strict';

const { html, layout } = require('./html');

// A simple page with a message and one button.
function messagePage(platform, title, text, link, linkText) {
  return layout({
    title: title,
    platform: platform,
    body: html`
<div class="panel">
  <p>${text}</p>
  <p><a href="${link || '/'}" class="button">${linkText || 'Try again'}</a></p>
</div>`
  });
}

module.exports = { messagePage };
