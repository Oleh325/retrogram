'use strict';

// Chat backgrounds (1.19.0): Telegram's wallpapers, patterns and fills
// drawn into plain JPEGs the phone can show (iOS 6 knows no TGV patterns
// or freeform gradients). A background is described by its spec (what
// decides its picture); the picture's name is a hash of it, so it's the
// same for everyone and made once, kept in data/backgrounds/.

const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const crypto = require('node:crypto');
const sharp = require('sharp');

const FULL = { w: 640, h: 1136 };
const THUMB = { w: 200, h: 300 };

function hex(n) {
  return '#' + ('000000' + ((Number(n) >>> 0) & 0xffffff).toString(16)).slice(-6);
}

function fillOf(fill) {
  if (!fill) return null;
  if (fill._ === 'backgroundFillSolid') return { colors: [fill.color & 0xffffff], angle: 0 };
  if (fill._ === 'backgroundFillGradient') return { colors: [fill.top_color & 0xffffff, fill.bottom_color & 0xffffff], angle: fill.rotation_angle || 0 };
  if (fill._ === 'backgroundFillFreeformGradient') return { colors: (fill.colors || []).map(function (c) { return c & 0xffffff; }).slice(0, 4), angle: 0 };
  return null;
}

// What decides a background's picture, or null (a chat theme's
// background is looked up by the caller).
function specOf(bg) {
  if (!bg || !bg.type) return null;
  const t = bg.type;
  if (t._ === 'backgroundTypeWallpaper') {
    if (!bg.document) return null;
    return { kind: 'wallpaper', id: String(bg.id), blur: !!t.is_blurred };
  }
  if (t._ === 'backgroundTypePattern') {
    const f = fillOf(t.fill);
    if (!f) return null;
    return { kind: 'pattern', id: bg.document ? String(bg.id) : '', colors: f.colors, angle: f.angle,
      intensity: t.intensity || 0, inverted: !!t.is_inverted };
  }
  if (t._ === 'backgroundTypeFill') {
    const f = fillOf(t.fill);
    return f ? { kind: 'fill', colors: f.colors, angle: f.angle } : null;
  }
  return null;
}

function keyOf(spec) {
  return crypto.createHash('sha1').update(JSON.stringify(spec)).digest('hex').slice(0, 16);
}

// The fill as SVG: one color, a linear gradient (Telegram's angle:
// clockwise from top to bottom), or a freeform gradient (3-4 colors
// in blobs, blurred after, like Telegram's at rest).
const BLOBS = [[0.80, 0.10], [0.35, 0.25], [0.65, 0.80], [0.20, 0.90]];
function fillSvg(spec, w, h) {
  const c = spec.colors || [0xdfe6ec];
  let body;
  if (c.length === 1) {
    body = '<rect width="100%" height="100%" fill="' + hex(c[0]) + '"/>';
  } else if (c.length === 2) {
    body = '<defs><linearGradient id="g" x1="0.5" y1="0" x2="0.5" y2="1" gradientTransform="rotate(' + Number(spec.angle || 0) +
      ' 0.5 0.5)"><stop offset="0" stop-color="' + hex(c[0]) + '"/><stop offset="1" stop-color="' + hex(c[1]) +
      '"/></linearGradient></defs><rect width="100%" height="100%" fill="url(#g)"/>';
  } else {
    let defs = '', rects = '';
    c.forEach(function (color, i) {
      const p = BLOBS[i];
      defs += '<radialGradient id="b' + i + '" cx="' + p[0] + '" cy="' + p[1] + '" r="0.7"><stop offset="0" stop-color="' + hex(color) +
        '" stop-opacity="1"/><stop offset="1" stop-color="' + hex(color) + '" stop-opacity="0"/></radialGradient>';
      rects += '<rect width="100%" height="100%" fill="url(#b' + i + ')"/>';
    });
    body = '<defs>' + defs + '</defs><rect width="100%" height="100%" fill="' + hex(c[0]) + '"/>' + rects;
  }
  return Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" width="' + w + '" height="' + h + '">' + body + '</svg>');
}

async function fillRaw(spec, w, h) {
  let img = sharp(fillSvg(spec, w, h));
  if ((spec.colors || []).length > 2) img = sharp(await img.png().toBuffer()).blur(Math.max(1, w / 16));
  return img.removeAlpha().raw().toBuffer();
}

// A pattern's coverage 0-255 per pixel: TGV files are gzipped SVGs
// (black shapes); anything else is a picture sharp reads.
async function patternMask(file, w, h) {
  let data = fs.readFileSync(file);
  if (data[0] === 0x1f && data[1] === 0x8b) data = zlib.gunzipSync(data, { maxOutputLength: 16 * 1024 * 1024 });
  const rgba = await sharp(data, { density: 72, limitInputPixels: 64e6 }).resize(w, h, { fit: 'cover' })
    .ensureAlpha().raw().toBuffer();
  const out = Buffer.alloc(w * h);
  for (let i = 0; i < w * h; i++) {
    const r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2], a = rgba[i * 4 + 3];
    out[i] = Math.round(a * (255 - (r * 0.3 + g * 0.59 + b * 0.11)) / 255);
  }
  return out;
}

async function render(spec, file, size) {
  const w = size.w, h = size.h;
  if (spec.kind === 'wallpaper') {
    let img = sharp(file, { limitInputPixels: 64e6 }).rotate().resize(w, h, { fit: 'cover' });
    if (spec.blur) img = img.blur(Math.max(1, w / 40));
    return img.jpeg({ quality: 85 }).toBuffer();
  }
  const rgb = await fillRaw(spec, w, h);
  if (spec.kind === 'pattern' && file) {
    const mask = await patternMask(file, w, h);
    const k = Math.min(100, Math.abs(spec.intensity || 50)) / 100;
    const dark = (spec.intensity || 0) < 0;
    for (let i = 0; i < w * h; i++) {
      let m = mask[i] / 255;
      if (spec.inverted) m = 1 - m;
      // Light: the pattern darkens the fill; dark (negative intensity):
      // black, the fill showing through the pattern.
      const f = dark ? m * k : 1 - m * k * 0.5;
      rgb[i * 3] = Math.round(rgb[i * 3] * f);
      rgb[i * 3 + 1] = Math.round(rgb[i * 3 + 1] * f);
      rgb[i * 3 + 2] = Math.round(rgb[i * 3 + 2] * f);
    }
  }
  return sharp(rgb, { raw: { width: w, height: h, channels: 3 } }).jpeg({ quality: 88 }).toBuffer();
}

const making = new Map();

// The picture's file (made once; full or thumb), or null. fetch() gives
// the background's document path when it has one (Telegram's file).
async function backgroundJpeg(dataDir, spec, thumb, fetch) {
  const dir = path.join(dataDir, 'backgrounds');
  const name = keyOf(spec) + (thumb ? '-t' : '') + '.jpg';
  const target = path.join(dir, name);
  if (fs.existsSync(target)) return target;
  if (making.has(target)) return making.get(target);
  const job = (async function () {
    const needsFile = spec.kind === 'wallpaper' || (spec.kind === 'pattern' && spec.id);
    const file = needsFile ? await fetch() : null;
    if (needsFile && !file) return null;
    const jpeg = await render(spec, file, thumb ? THUMB : FULL);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(target + '.tmp', jpeg);
    fs.renameSync(target + '.tmp', target);
    return target;
  })().finally(function () { making.delete(target); });
  making.set(target, job);
  return job;
}

module.exports = { specOf, keyOf, fillOf, backgroundJpeg };
