// Makes the app's icon PNGs (ios/Resources/Icon*.png) from ios/tools/icon.png
// (the user's own design, 881 x 881)
// with sharp (a server dependency): node ios/tools/make-icons.js
// Square and flat: iOS 6 rounds the corners and adds the gloss itself.
const path = require('path');
const sharp = require('sharp');

const res = path.join(__dirname, '..', 'Resources');
const source = path.join(__dirname, 'icon.png');
const sizes = { 'Icon.png': 57, 'Icon@2x.png': 114, 'Icon-72.png': 72, 'Icon-Small.png': 29, 'Icon-Small@2x.png': 58 };

Promise.all(Object.keys(sizes).map(function (name) {
  return sharp(source).resize(sizes[name], sizes[name], { kernel: 'lanczos3' })
    .png().toFile(path.join(res, name));
})).then(function () { console.log('Icons written to ' + res); });
