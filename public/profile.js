/* Retrogram: your profile photos (Edit profile) and the crop page.
   Safari 6, ES5. Uses public/viewer.js (Retro.viewer, Retro.sheet).

   Edit profile: tapping your photo opens all of them full screen (newest
   first, "1 of N", swipe); holding a photo offers Download (opens it, so
   iOS's own Save Image works) and Delete.

   Crop page ("Move and Scale"): the photo moves under a fixed square frame.
   One finger moves it, two fingers zoom around the point between them; it
   always covers the frame. Choose sends the square in preview pixels. */
(function () {
  function byId(id) {
    return document.getElementById(id);
  }

  function post(url, form, fields, done) {
    var body = '_csrf=' + encodeURIComponent(form.elements._csrf.value);
    Object.keys(fields).forEach(function (k) {
      body += '&' + k + '=' + encodeURIComponent(fields[k]);
    });
    var xhr = new XMLHttpRequest();
    xhr.onreadystatechange = function () {
      if (xhr.readyState === 4) {
        done(xhr);
      }
    };
    xhr.open('POST', url, true);
    xhr.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
    xhr.send(body);
  }

  // ---- all your profile photos ----

  var mine = byId('my-photos');
  if (mine && window.Retro) {
    var photos = JSON.parse(mine.getAttribute('data-photos') || '[]');
    mine.onclick = function () {
      if (!photos.length) {
        return false;
      }
      Retro.viewer({
        src: photos[0].full,
        items: photos,
        total: photos.length,
        currentId: photos[0].id,
        hold: function (item, close) {
          return [
            { label: 'Download', run: function () {
              // iOS 6 can't save from a page: open the photo, where holding
              // it gives Safari's own "Save Image".
              window.open(item.full);
            } },
            { label: 'Delete', danger: true, run: function () {
              if (!confirm('Delete this profile photo?')) {
                return;
              }
              post('/settings/photo/delete', byId('photo-form'), { id: item.id }, function (xhr) {
                if (xhr.status === 204) {
                  close();
                  window.location.reload();
                } else {
                  alert(xhr.responseText || 'Could not delete the photo.');
                }
              });
            } }
          ];
        }
      });
      return false;
    };
  }

  // ---- crop page ----

  var crop = byId('crop');
  if (!crop) {
    return;
  }
  var img = byId('crop-img');
  var frameEl = byId('crop-frame');
  var pw = Number(crop.getAttribute('data-w'));
  var ph = Number(crop.getAttribute('data-h'));
  var MARGIN = 12;
  var MAX_ZOOM = 5;

  // The crop area is as wide as the page and as tall as fits on the screen
  // with the header, the hint and the Choose button (so no scrolling); the
  // square frame is centred in it.
  var BELOW = 45 + 100; // header + hint + button, in pixels
  var W = crop.offsetWidth || window.innerWidth;
  var H = Math.max(180, Math.min(W, window.innerHeight - BELOW));
  crop.style.height = H + 'px';
  var fs = Math.min(W, H) - 2 * MARGIN; // frame size and position, in crop-area pixels
  var fx = (W - fs) / 2;
  var fy = (H - fs) / 2;
  frameEl.style.left = fx + 'px';
  frameEl.style.top = fy + 'px';
  frameEl.style.width = fs + 'px';
  frameEl.style.height = fs + 'px';

  var minScale = Math.max(fs / pw, fs / ph);
  var scale = minScale;
  var ox = fx + (fs - pw * scale) / 2; // image position in the crop area
  var oy = fy + (fs - ph * scale) / 2;
  img.style.width = pw + 'px';
  img.style.height = ph + 'px';
  img.style.webkitTransformOrigin = '0 0';

  function clamp(v, lo, hi) {
    return Math.min(hi, Math.max(lo, v));
  }

  // Keeps the frame covered: zoom at least minScale, no gap at any edge.
  function keepCovered() {
    scale = clamp(scale, minScale, minScale * MAX_ZOOM);
    ox = clamp(ox, fx + fs - pw * scale, fx);
    oy = clamp(oy, fy + fs - ph * scale, fy);
  }

  function apply() {
    img.style.webkitTransform = 'translate3d(' + ox + 'px,' + oy + 'px,0) scale(' + scale + ')';
  }

  // Touch position in crop-area pixels (pageX minus the area's page offset).
  function areaPoint(t) {
    var left = 0;
    var top = 0;
    for (var n = crop; n; n = n.offsetParent) {
      left += n.offsetLeft;
      top += n.offsetTop;
    }
    return { x: t.pageX - left, y: t.pageY - top };
  }

  var start = null;

  function startState(touches) {
    if (touches.length >= 2) {
      var a = areaPoint(touches[0]);
      var b = areaPoint(touches[1]);
      return {
        pinch: true,
        dist: Math.max(1, Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y))),
        mid: { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 },
        ox: ox, oy: oy, scale: scale
      };
    }
    var p = areaPoint(touches[0]);
    return { pinch: false, px: p.x, py: p.y, ox: ox, oy: oy, scale: scale };
  }

  crop.addEventListener('touchstart', function (e) {
    e.preventDefault();
    start = startState(e.touches);
  }, false);

  crop.addEventListener('touchmove', function (e) {
    e.preventDefault();
    if (!start) {
      return;
    }
    if (start.pinch && e.touches.length >= 2) {
      var now = startState(e.touches);
      scale = start.scale * now.dist / start.dist;
      // Zoom around the starting midpoint, and move with the fingers.
      ox = start.mid.x - (start.mid.x - start.ox) * scale / start.scale + (now.mid.x - start.mid.x);
      oy = start.mid.y - (start.mid.y - start.oy) * scale / start.scale + (now.mid.y - start.mid.y);
    } else if (!start.pinch && e.touches.length === 1) {
      var p = areaPoint(e.touches[0]);
      ox = start.ox + p.x - start.px;
      oy = start.oy + p.y - start.py;
    }
    keepCovered();
    apply();
  }, false);

  function touchEnd(e) {
    // Fingers left: carry on from where things are now.
    start = e.touches.length ? startState(e.touches) : null;
  }
  crop.addEventListener('touchend', touchEnd, false);
  crop.addEventListener('touchcancel', touchEnd, false);

  byId('crop-form').onsubmit = function () {
    // The frame, in preview pixels.
    byId('crop-x').value = Math.round((fx - ox) / scale);
    byId('crop-y').value = Math.round((fy - oy) / scale);
    byId('crop-size').value = Math.round(fs / scale);
    return true;
  };

  byId('crop-hint').textContent = 'Move and pinch the photo to fit the square.';
  keepCovered();
  apply();
})();
