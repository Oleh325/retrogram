/* Retrogram: photos on the scheduled messages page (Safari 6, ES5). Photos
   already on the server (data-cached: uploaded from here) show at once;
   others load with a tap, like in the chat. Without JavaScript a photo's
   link opens it. */
(function () {
  function show(el) {
    var src = el.getAttribute('data-src');
    if (!src || el.getAttribute('data-shown')) {
      return;
    }
    el.setAttribute('data-shown', '1');
    el.classList.add('loading');
    var img = new Image();
    img.onload = function () {
      el.style.backgroundImage = 'url(' + src + ')';
      el.classList.remove('loading');
      el.classList.add('loaded');
    };
    img.onerror = function () {
      el.classList.remove('loading');
      el.removeAttribute('data-shown');
    };
    img.src = src;
  }
  var photos = document.querySelectorAll('.photo');
  Array.prototype.forEach.call(photos, function (el) {
    if (el.getAttribute('data-cached')) {
      show(el);
    }
    el.addEventListener('click', function (e) {
      if (!el.getAttribute('data-shown')) {
        e.preventDefault();
        show(el);
      }
    }, false);
  });
})();
