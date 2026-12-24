/* Retrogram: shared media on a chat's info page (Safari 6, ES5). Needs
   viewer.js.
   - The next batch loads by itself when the page is scrolled near its end
     (#shared-list data-next; the server answers just the items and X-Next),
     so everything stays on one page. Without JavaScript, "More" does it.
   - A photo opens the viewer like in the chat: "N of total" counts all the
     chat's photos, and swiping goes on through them (/chat/:id/media);
     holding one offers Go to message.
   - A video plays in iOS's player (the request waits on the server until
     the video is downloaded). */
(function () {
  var list = document.getElementById('shared-list');
  if (!list) {
    return;
  }
  var chatPath = window.location.pathname.replace(/\/info\/[a-z]+$/, '');
  var pageUrl = window.location.pathname;
  var next = list.getAttribute('data-next') || '';
  var loading = false;
  var more = document.getElementById('shared-more');

  function request(target, done) {
    var xhr = new XMLHttpRequest();
    xhr.onreadystatechange = function () {
      if (xhr.readyState === 4) {
        done(xhr);
      }
    };
    xhr.open('GET', target, true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    xhr.send(null);
  }

  function scrollTop() {
    return window.pageYOffset || document.documentElement.scrollTop || document.body.scrollTop || 0;
  }

  function pageHeight() {
    return Math.max(document.body.scrollHeight, document.documentElement.scrollHeight);
  }

  function loadMore() {
    if (!next || loading) {
      return;
    }
    loading = true;
    if (more) {
      more.firstChild.textContent = 'Loading...';
    }
    request(pageUrl + '?from=' + encodeURIComponent(next) + '&t=' + new Date().getTime(), function (xhr) {
      loading = false;
      if (xhr.status !== 200) {
        if (more) {
          more.firstChild.textContent = 'More';
        }
        return;
      }
      var holder = document.createElement('div');
      holder.innerHTML = xhr.responseText;
      while (holder.firstChild) {
        list.appendChild(holder.firstChild);
      }
      if (list.children.length) {
        list.style.display = '';
      }
      next = xhr.getResponseHeader('X-Next') || '';
      if (more) {
        if (next) {
          more.firstChild.textContent = 'More';
          more.firstChild.href = pageUrl + '?from=' + next;
        } else {
          more.parentNode.removeChild(more);
          more = null;
        }
      }
      if (!list.children.length && !next) {
        var note = document.createElement('p');
        note.className = 'group-note center';
        note.textContent = 'Nothing here yet.';
        list.parentNode.insertBefore(note, list);
      }
      check(); // still near the end (e.g. a batch of links had none)
    });
  }

  function check() {
    if (next && pageHeight() - scrollTop() - window.innerHeight < window.innerHeight * 1.5) {
      loadMore();
    }
  }

  window.addEventListener('scroll', check, false);

  var csrf = list.getAttribute('data-csrf') || '';

  function post(path, fields, done) {
    var body = '_csrf=' + encodeURIComponent(csrf);
    Object.keys(fields).forEach(function (k) {
      body += '&' + k + '=' + encodeURIComponent(fields[k]);
    });
    var xhr = new XMLHttpRequest();
    xhr.onreadystatechange = function () {
      if (xhr.readyState === 4) {
        done(xhr);
      }
    };
    xhr.open('POST', chatPath + path, true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
    xhr.send(body);
  }

  // Links: holding one offers Go to message (and Open link). The tap that
  // ends the hold doesn't open the link.
  if (list.getAttribute('data-type') === 'links' && window.Retro) {
    var holdTimer = null;
    var holdStart = null;
    var held = false;
    list.addEventListener('touchstart', function (e) {
      var row = e.target;
      while (row && row !== list && !(row.className && row.className.indexOf('link-row') !== -1)) {
        row = row.parentNode;
      }
      held = false;
      clearTimeout(holdTimer);
      if (!row || row === list || e.touches.length !== 1) {
        return;
      }
      holdStart = { x: e.touches[0].clientX, y: e.touches[0].clientY };
      holdTimer = setTimeout(function () {
        held = true;
        Retro.sheet([
          { label: 'Open link', run: function () { window.open(row.href); } },
          { label: 'Go to message', run: function () {
            window.location.href = chatPath + '?at=' + row.getAttribute('data-msg');
          } }
        ]);
      }, 600);
    }, false);
    list.addEventListener('touchmove', function (e) {
      if (holdStart && (Math.abs(e.touches[0].clientX - holdStart.x) > 8 || Math.abs(e.touches[0].clientY - holdStart.y) > 8)) {
        clearTimeout(holdTimer);
      }
    }, false);
    list.addEventListener('touchend', function (e) {
      clearTimeout(holdTimer);
      if (held) {
        e.preventDefault();
      }
    }, false);
    list.addEventListener('click', function (e) {
      if (held) {
        held = false;
        e.preventDefault();
      }
    }, true);
  }
  if (more) {
    more.firstChild.onclick = function () {
      loadMore();
      return false;
    };
  }
  check();

  if (list.getAttribute('data-type') !== 'photos' || !window.Retro) {
    return;
  }

  function playVideo(url) {
    var v = document.createElement('video');
    v.className = 'media-video';
    v.setAttribute('controls', 'controls');
    v.src = url + '?wait=1';
    document.body.appendChild(v);
    var done = function () {
      v.pause();
      if (v.parentNode) {
        v.parentNode.removeChild(v);
      }
    };
    v.addEventListener('webkitendfullscreen', done, false);
    v.addEventListener('ended', done, false);
    v.play();
  }

  // 1.21.1: a picture sent as a file opens in the viewer.
  list.addEventListener('click', function (e) {
    var el = e.target;
    while (el && el !== list && !(el.getAttribute && el.getAttribute('data-image'))) {
      el = el.parentNode;
    }
    if (!el || el === list) {
      return;
    }
    e.preventDefault();
    Retro.viewer({ src: el.getAttribute('data-image') });
  }, false);

  list.addEventListener('click', function (e) {
    var el = e.target;
    while (el && el !== list && !(el.className && el.className.indexOf('shared-photo') !== -1)) {
      el = el.parentNode;
    }
    if (!el || el === list) {
      return;
    }
    e.preventDefault();
    if (el.getAttribute('data-media')) {
      playVideo(el.getAttribute('data-media'));
      return;
    }
    Retro.viewer({
      src: el.getAttribute('data-full'),
      currentId: Number(el.getAttribute('data-msg')),
      // Like the chat: the photos around this one, with their positions
      // among all of the chat's photos.
      fetchAround: function (id, done) {
        request(chatPath + '/media?at=' + encodeURIComponent(id) + '&t=' + new Date().getTime(), function (xhr) {
          var data = null;
          try {
            data = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
          } catch (err) { /* ignore */ }
          done(data);
        });
      },
      hold: photoHold
    });
  }, false);

  // Holding a photo in the viewer: Save image, Go to message, and Reply /
  // Delete when Telegram allows them (like the chat's viewer). Reply opens
  // the chat with the reply set up.
  function photoHold(item, close) {
    mediaMenu(String(item.id), close, { label: 'Save image', url: item.full });
    return null; // the sheet opens once Telegram has said what's allowed
  }

  // A photo's or video's menu: Save (opens the file), Go to message, and
  // Reply / Delete when Telegram allows them.
  function mediaMenu(id, close, save) {
    request(chatPath + '/msg/' + id + '?t=' + new Date().getTime(), function (xhr) {
      var p = null;
      try {
        p = xhr.status === 200 ? JSON.parse(xhr.responseText) : null;
      } catch (err) { /* ignore */ }
      var buttons = [{ label: save.label, run: function () {
        window.open(save.url); // a photo: holding it there gives Safari's Save Image
      } }, { label: 'Go to message', run: function () {
        close();
        window.location.href = chatPath + '?at=' + id;
      } }];
      if (p && p.reply) {
        buttons.push({ label: 'Reply', run: function () {
          close();
          window.location.href = chatPath + '?reply=' + id + '#bottom';
        } });
      }
      if (p && (p.deleteForMe || p.deleteForAll)) {
        buttons.push({ label: 'Delete', danger: true, run: function () {
          var gone = function (revoke) {
            return function () {
              post('/delete', { ids: id, revoke: revoke ? '1' : '0' }, function (r) {
                if (r.status !== 204) {
                  alert(r.responseText || 'Could not delete the photo.');
                  return;
                }
                close();
                var tile = list.querySelector('[data-msg="' + id + '"]');
                if (tile) {
                  tile.parentNode.removeChild(tile);
                }
              });
            };
          };
          var choices = [];
          if (p.deleteForAll) {
            choices.push({ label: p.deleteForMe ? 'Delete for everyone' : 'Delete', danger: true, run: gone(true) });
          }
          if (p.deleteForMe) {
            choices.push({ label: p.deleteForAll ? 'Delete for me' : 'Delete', danger: true, run: gone(false) });
          }
          setTimeout(function () { Retro.sheet(choices); }, 0);
        } });
      }
      Retro.sheet(buttons);
    });
  }

  // Holding a video tile opens its menu (the tap that ends the hold doesn't
  // play it).
  var vidTimer = null;
  var vidStart = null;
  var vidHeld = false;
  list.addEventListener('touchstart', function (e) {
    clearTimeout(vidTimer);
    vidHeld = false;
    var el = e.target;
    while (el && el !== list && !(el.getAttribute && el.getAttribute('data-media'))) {
      el = el.parentNode;
    }
    if (!el || el === list || e.touches.length !== 1) {
      return;
    }
    vidStart = { x: e.touches[0].clientX, y: e.touches[0].clientY };
    vidTimer = setTimeout(function () {
      vidHeld = true;
      mediaMenu(el.getAttribute('data-msg'), function () {}, { label: 'Save video', url: el.getAttribute('data-media') + '?page=1' });
    }, 600);
  }, false);
  list.addEventListener('touchmove', function (e) {
    if (vidStart && (Math.abs(e.touches[0].clientX - vidStart.x) > 8 || Math.abs(e.touches[0].clientY - vidStart.y) > 8)) {
      clearTimeout(vidTimer);
    }
  }, false);
  list.addEventListener('touchend', function (e) {
    clearTimeout(vidTimer);
    if (vidHeld) {
      e.preventDefault();
    }
  }, false);
  list.addEventListener('click', function (e) {
    if (vidHeld) {
      vidHeld = false;
      e.preventDefault();
      e.stopPropagation();
    }
  }, true);
})();
