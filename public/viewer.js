/* Retrogram: the full-screen photo viewer and the action sheet, shared by
   the chat page (app.js) and the profile photo pages. Safari 6, ES5.

   Retro.viewer(opts) opens a photo full screen, with pinch/double-tap zoom,
   swiping between photos, an "N of total" counter and an optional hold menu:
     opts.src          the photo to show first
     opts.items        [{ id, full, pos }] oldest first (optional)
     opts.total        how many there are (for "N of total")
     opts.currentId    id of the first photo among items
     opts.fetchAround  function (id, done) loading more items around id:
                       done({ items, total }) (optional; the chat uses it)
     opts.hold         function (item) returning action sheet buttons for a
                       long press on the photo (optional)
   Retro.sheet(buttons) opens an action sheet (like iOS 6's):
     buttons [{ label, danger, run }] or [{ label, input }] (a file field
     over the button); Cancel is added. Retro.closeSheet(). */
(function () {
  var Retro = window.Retro = {};

  // Pinch to zoom for the full-screen viewer. The page itself can't zoom
  // (user-scalable=no), so this is done with touch events and a GPU
  // transform (translate3d + scale) on the image:
  //   - two fingers: zoom around the point between them (1x-4x), and move
  //   - one finger: move the zoomed image, within its edges
  //   - double tap: zoom to 2.5x at that point, or back to 1x
  //   - single tap: close (after a short wait, in case it's a double tap)
  //   - not zoomed in: a sideways swipe goes to the next/previous photo
  //     (nav.canGo / nav.go); a short one springs back
  //   - hold (one finger, not moving, HOLD_MS): onHold(), e.g. an action sheet
  var SWIPE_MIN = 60;
  var ZOOM_MAX = 4;
  var ZOOM_DOUBLE_TAP = 2.5;
  var HOLD_MS = 600;

  function zoomable(viewer, img, close, nav, onHold) {
    var scale = 1;
    var x = 0; // translation, in screen pixels, from the centered position
    var y = 0;
    var start = null;
    var moved = false;
    var lastTap = 0;
    var tapTimer = null;
    var lastPoint = null;
    var swiping = false;
    var holdTimer = null;
    var held = false;

    function cancelHold() {
      clearTimeout(holdTimer);
      holdTimer = null;
    }

    function clamp(v, lo, hi) {
      return Math.min(hi, Math.max(lo, v));
    }

    function apply(animate) {
      img.style.webkitTransition = animate ? '-webkit-transform 0.2s ease-out' : 'none';
      img.style.webkitTransform = 'translate3d(' + x + 'px,' + y + 'px,0) scale(' + scale + ')';
    }

    // Point relative to the screen center (where the image is centered).
    function point(t) {
      return { x: t.clientX - window.innerWidth / 2, y: t.clientY - window.innerHeight / 2 };
    }

    // Changes the scale so that the image point under p stays under p.
    function zoomAt(p, from, newScale) {
      x = p.x - (p.x - from.x) * newScale / from.scale;
      y = p.y - (p.y - from.y) * newScale / from.scale;
      scale = newScale;
    }

    // Snaps back into range: scale 1-4, and no empty space past the edges.
    function settle() {
      if (scale < 1) {
        scale = 1;
      } else if (scale > ZOOM_MAX) {
        zoomAt(lastPoint || { x: 0, y: 0 }, { x: x, y: y, scale: scale }, ZOOM_MAX);
      }
      var maxX = Math.max(0, (img.offsetWidth * scale - window.innerWidth) / 2);
      var maxY = Math.max(0, (img.offsetHeight * scale - window.innerHeight) / 2);
      x = clamp(x, -maxX, maxX);
      y = clamp(y, -maxY, maxY);
      apply(true);
    }

    function pinchState(touches) {
      var a = point(touches[0]);
      var b = point(touches[1]);
      return {
        dist: Math.max(1, Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y))),
        mid: { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 },
        x: x,
        y: y,
        scale: scale
      };
    }

    function panState(t) {
      var p = point(t);
      return { px: p.x, py: p.y, x: x, y: y, scale: scale };
    }

    function tap(p) {
      var now = new Date().getTime();
      if (now - lastTap < 300) {
        clearTimeout(tapTimer);
        lastTap = 0;
        if (scale > 1) {
          scale = 1;
          x = 0;
          y = 0;
          apply(true);
        } else {
          zoomAt(p, { x: x, y: y, scale: scale }, ZOOM_DOUBLE_TAP);
          settle();
        }
        return;
      }
      lastTap = now;
      tapTimer = setTimeout(close, 300);
    }

    viewer.addEventListener('touchstart', function (e) {
      e.preventDefault(); // no page scrolling under the viewer, no click
      cancelHold();
      if (e.touches.length >= 2) {
        start = pinchState(e.touches);
        moved = true;
      } else if (e.touches.length === 1) {
        start = panState(e.touches[0]);
        moved = false;
        swiping = false;
        held = false;
        if (onHold) {
          holdTimer = setTimeout(function () {
            if (!moved) {
              held = true;
              onHold();
            }
          }, HOLD_MS);
        }
      }
    }, false);

    viewer.addEventListener('touchmove', function (e) {
      e.preventDefault();
      if (!start) {
        return;
      }
      if (e.touches.length >= 2 && start.dist) {
        var now = pinchState(e.touches);
        // A little past the limits while pinching; settle() snaps back.
        var newScale = clamp(start.scale * now.dist / start.dist, 0.8, ZOOM_MAX * 1.25);
        x = start.x;
        y = start.y;
        zoomAt(start.mid, start, newScale);
        // Moving the fingers together moves the image too.
        x += now.mid.x - start.mid.x;
        y += now.mid.y - start.mid.y;
        lastPoint = now.mid;
        apply(false);
      } else if (e.touches.length === 1 && start.px !== undefined) {
        var p = point(e.touches[0]);
        if (Math.abs(p.x - start.px) > 6 || Math.abs(p.y - start.py) > 6) {
          moved = true;
          cancelHold();
        }
        if (scale > 1) {
          x = start.x + p.x - start.px;
          y = start.y + p.y - start.py;
          apply(false);
        } else if (nav && moved) {
          // Not zoomed: the photo follows the finger sideways (swipe).
          swiping = true;
          x = p.x - start.px;
          y = 0;
          apply(false);
        }
      }
    }, false);

    function endSwipe() {
      var dir = x < 0 ? 1 : -1;
      if (Math.abs(x) > SWIPE_MIN && nav.canGo(dir)) {
        nav.go(dir);
      } else {
        x = 0;
        apply(true);
      }
    }

    function touchEnd(e) {
      e.preventDefault();
      cancelHold();
      if (held) {
        // The hold opened something (an action sheet): not a tap.
        held = false;
        start = null;
        return;
      }
      if (e.touches.length === 1) {
        // One finger lifted from a pinch: keep moving with the other one.
        start = panState(e.touches[0]);
        return;
      }
      if (e.touches.length === 0) {
        if (!moved && e.changedTouches.length) {
          tap(point(e.changedTouches[0]));
        } else if (swiping) {
          endSwipe();
        } else {
          settle();
        }
        swiping = false;
        start = null;
      }
    }
    viewer.addEventListener('touchend', touchEnd, false);
    viewer.addEventListener('touchcancel', touchEnd, false);

    return {
      // Slides the photo off screen (dir +1: to the left), then calls done()
      // and puts the (new) photo back in the middle, unzoomed.
      slideOut: function (dir, done) {
        x = -dir * window.innerWidth;
        y = 0;
        apply(true);
        setTimeout(function () {
          scale = 1;
          x = 0;
          y = 0;
          apply(false);
          done();
        }, 200);
      }
    };
  }


  /* A box that scrolls by itself (-webkit-overflow-scrolling: touch)
     without the page scrolling along: iOS 6 passes a scroll on to the page
     once the box is at its top or bottom, so it's never left exactly
     there, and when it has nothing to scroll, moves are cancelled. */
  function contain(box) {
    box.addEventListener('touchstart', function () {
      var max = box.scrollHeight - box.clientHeight;
      if (max > 0) {
        if (box.scrollTop <= 0) {
          box.scrollTop = 1;
        } else if (box.scrollTop >= max) {
          box.scrollTop = max - 1;
        }
      }
    }, false);
    box.addEventListener('touchmove', function (e) {
      if (box.scrollHeight - box.clientHeight <= 0) {
        e.preventDefault();
      }
    }, false);
  }

  var sheetCleanup = null;

  function closeSheet() {
    if (sheetCleanup) {
      sheetCleanup();
      sheetCleanup = null;
    }
    var sheet = document.getElementById('sheet');
    var backdrop = document.getElementById('sheet-backdrop');
    if (sheet) {
      sheet.parentNode.removeChild(sheet);
    }
    if (backdrop) {
      backdrop.parentNode.removeChild(backdrop);
    }
  }

  // buttons: [{ label (or html: trusted markup from the server), danger,
  // run }]; opts.grid: small square buttons in rows (the emoji picker).
  function openSheet(buttons, opts) {
    closeSheet();
    var backdrop = document.createElement('div');
    backdrop.id = 'sheet-backdrop';
    // A sheet opened by holding a finger down must ignore the click iOS
    // sends when that finger lifts (it lands on the backdrop or a button,
    // and closed the sheet in 0.7.0-0.7.1). So on a touch screen, clicks
    // only count after a new touch has started.
    var armed = !('ontouchstart' in window);
    var arm = function () {
      armed = true;
    };
    document.addEventListener('touchstart', arm, true);
    sheetCleanup = function () {
      document.removeEventListener('touchstart', arm, true);
    };
    backdrop.addEventListener('touchmove', function (e) {
      e.preventDefault();
    }, false);
    backdrop.onclick = function () {
      if (armed) {
        closeSheet();
      }
      return false;
    };
    var sheet = document.createElement('div');
    sheet.id = 'sheet';
    // The buttons scroll in their own box when there are more than fit (a
    // long list of folders ran off the top of the screen); Cancel stays.
    var list = document.createElement('div');
    list.className = 'sheet-list' + (opts && opts.grid ? ' grid' : '');
    list.style.maxHeight = Math.max(110, window.innerHeight - 100) + 'px';
    sheet.appendChild(list);
    contain(list);
    sheet.addEventListener('touchmove', function (e) {
      for (var n = e.target; n && n !== sheet; n = n.parentNode) {
        if (n === list) {
          return;
        }
      }
      e.preventDefault();
    }, false);
    buttons.concat([{ label: 'Cancel', cancel: true, run: function () {} }]).forEach(function (b) {
      var button = document.createElement('a');
      button.href = '#';
      button.className = 'sheet-button' + (b.danger ? ' danger' : '') + (b.cancel ? ' cancel' : '');
      if (b.html) {
        button.innerHTML = b.html; // from the server, escaped there
      } else {
        button.textContent = b.label;
      }
      if (b.input) {
        // A file field lies over the button (transparent): a tap opens iOS's
        // picker directly, which a script can't do. Its handler closes the
        // sheet once files are chosen.
        b.input.className = 'sheet-input';
        button.appendChild(b.input);
      } else {
        button.onclick = function () {
          if (armed) {
            closeSheet();
            b.run();
          }
          return false;
        };
      }
      (b.cancel ? sheet : list).appendChild(button);
    });
    document.body.appendChild(backdrop);
    document.body.appendChild(sheet);
    setTimeout(function () {
      sheet.classList.add('open');
      backdrop.classList.add('open');
    }, 10);
    // No transform once it's in place: iOS 6 scrolls a box inside a
    // transformed element badly, and the GPU layer isn't needed any more.
    setTimeout(function () {
      sheet.classList.add('settled');
    }, 300);
  }


  function viewer(opts) {
    var el = document.createElement('div');
    el.id = 'viewer';
    el.innerHTML = '<div class="viewer-bar"><span class="viewer-count"></span><span class="viewer-info"></span></div>' +
      '<span class="viewer-loading">Loading...</span><img alt="">';
    var img = el.lastChild;
    var count = el.querySelector('.viewer-count');
    var infoLine = el.querySelector('.viewer-info');
    var items = (opts.items || []).slice();
    var total = opts.total || items.length;
    var currentId = opts.currentId || 0;
    var index = items.map(function (i) { return String(i.id); }).indexOf(String(currentId));

    function show(photoSrc) {
      el.classList.remove('ready');
      var shownId = currentId;
      img.onload = function () {
        el.classList.add('ready');
        // (The chat then shows this photo's tile too: opts.onShow, 1.0.0.)
        if (opts.onShow && shownId) {
          opts.onShow(shownId);
        }
      };
      img.src = photoSrc;
    }

    function updateCount() {
      var item = items[index];
      count.textContent = item && item.pos ? item.pos + ' of ' + total : '';
      // Who sent it and when (0.9.4), under the count.
      infoLine.textContent = item && item.info ? item.info : '';
      if (infoLine.textContent) {
        el.classList.add('with-info');
      } else {
        el.classList.remove('with-info');
      }
      // (classList.toggle's second argument isn't supported on iOS 6)
      if (count.textContent || infoLine.textContent) {
        el.classList.add('has-count');
      } else {
        el.classList.remove('has-count');
      }
    }

    // Loads the next and previous photos ahead, so swiping shows them quickly.
    function preload() {
      [index - 1, index + 1].forEach(function (i) {
        if (items[i]) {
          new Image().src = items[i].full;
        }
      });
    }

    // Asks for more photos around `id` and merges them into the list.
    function fetchAround(id) {
      if (!opts.fetchAround) {
        return;
      }
      opts.fetchAround(id, function (data) {
        if (!el.parentNode || !data) {
          return;
        }
        var byId = {};
        items.concat(data.items).forEach(function (item) {
          if (!byId[item.id] || item.pos) {
            byId[item.id] = item;
          }
        });
        items = Object.keys(byId).map(function (k) { return byId[k]; })
          .sort(function (a, b) { return a.id - b.id; });
        total = data.total;
        index = items.map(function (i) { return String(i.id); }).indexOf(String(currentId));
        updateCount();
        preload();
      });
    }

    function close() {
      if (el.parentNode) {
        el.parentNode.removeChild(el);
      }
    }

    var nav = {
      // dir: +1 = next (newer, swipe left), -1 = previous (older, swipe right)
      canGo: function (dir) {
        return index >= 0 && !!items[index + dir];
      },
      go: function (dir) {
        index += dir;
        currentId = items[index].id;
        zoom.slideOut(dir, function () {
          show(items[index].full);
          updateCount();
          preload();
          // Near the end of what's loaded: fetch more around this photo.
          if (index < 3 || index > items.length - 4) {
            fetchAround(currentId);
          }
        });
      }
    };

    var onHold = opts.hold ? function () {
      var item = items[index] || { id: currentId, full: opts.src };
      var buttons = opts.hold(item, close);
      if (buttons && buttons.length) {
        openSheet(buttons);
      }
    } : null;

    // Without touch (desktop testing) a click closes; on the phone, taps
    // are handled by zoomable (which stops the click).
    el.onclick = close;
    var zoom = zoomable(el, img, close, nav, onHold);
    show(opts.src);
    document.body.appendChild(el);
    updateCount();
    preload();
    if (currentId) {
      fetchAround(currentId);
    }
    return { close: close };
  }

  Retro.viewer = viewer;
  Retro.sheet = openSheet;
  Retro.closeSheet = closeSheet;
  Retro.contain = contain;
})();
