'use strict';

// Animated (Lottie) stickers and animated emoji (1.5.0): Telegram's .tgs
// files (gzipped Lottie JSON) drawn on the server with ThorVG
// (@lottiefiles/dotlottie-web, WebAssembly, software rendering into a
// pixel buffer: no browser, no canvas), then made into a PNG (a still) or
// a GIF (the animation) with sharp, so iOS 6 can show them.

const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');
const sharp = require('sharp');

const MAX_JSON = 4 * 1024 * 1024;   // unpacked; Telegram's are well under 1 MB
const LOAD_TIMEOUT_MS = 10000;

let DotLottie = null;
function engine() {
  if (DotLottie) return DotLottie;
  DotLottie = require('@lottiefiles/dotlottie-web').DotLottie;
  // The WebAssembly from the package itself, as a data: URL (Node's fetch
  // reads those; it can't read files), never from a CDN.
  const wasm = fs.readFileSync(path.join(path.dirname(require.resolve('@lottiefiles/dotlottie-web')), 'dotlottie-player.wasm'));
  DotLottie.setWasmUrl('data:application/wasm;base64,' + wasm.toString('base64'));
  return DotLottie;
}

// The animation's JSON from a .tgs file (or a plain .json), checked.
function readAnimation(file) {
  const raw = fs.readFileSync(file);
  const data = raw[0] === 0x1f && raw[1] === 0x8b ? zlib.gunzipSync(raw, { maxOutputLength: MAX_JSON }) : raw;
  if (data.length > MAX_JSON) throw new Error('animation too big');
  const json = JSON.parse(data.toString('utf8'));
  if (!json || typeof json !== 'object' || !Array.isArray(json.layers)) throw new Error('not a Lottie animation');
  return { text: data.toString('utf8'), fr: Number(json.fr) || 60, ip: Number(json.ip) || 0, op: Number(json.op) || 0 };
}

function loadPlayer(text, side) {
  const Player = engine();
  return new Promise(function (resolve, reject) {
    const player = new Player({ canvas: { width: side, height: side }, data: text, autoplay: false, loop: false });
    const timer = setTimeout(function () { player.destroy(); reject(new Error('animation load timed out')); }, LOAD_TIMEOUT_MS);
    player.addEventListener('load', function () { clearTimeout(timer); resolve(player); });
    player.addEventListener('loadError', function (e) {
      clearTimeout(timer);
      player.destroy();
      reject(new Error('animation failed to load' + (e && e.error ? ': ' + (e.error.message || e.error) : '')));
    });
  });
}

// One at a time: drawing runs on the main thread (a few ms a frame).
let chain = Promise.resolve();
function oneAtATime(job) {
  const run = chain.then(job, job);
  chain = run.catch(function () {});
  return run;
}

// Frames of the animation, side x side RGBA: `fps` a second, at most
// `seconds` long (only the first frame for a still).
function drawFrames(file, side, fps, seconds, stillOnly) {
  return oneAtATime(async function () {
    const anim = readAnimation(file);
    const player = await loadPlayer(anim.text, side);
    try {
      const total = Math.max(1, player.totalFrames || Math.round(anim.op - anim.ip) || 1);
      const step = Math.max(1, anim.fr / fps);
      const count = stillOnly ? 1 : Math.max(1, Math.min(Math.floor(total / step), Math.round(fps * seconds)));
      const out = [];
      for (let i = 0; i < count; i++) {
        player.setFrame(Math.min(total - 1, i * step));
        const b = player.buffer;
        if (!b || b.length !== side * side * 4) throw new Error('no frame drawn');
        out.push(Buffer.from(b));   // (a copy: the buffer is reused)
        if (i % 10 === 9) await new Promise(setImmediate);   // (let requests through)
      }
      return out;
    } finally {
      player.destroy();
    }
  });
}

// A still PNG (the first frame) of a .tgs file, into `out`.
async function stillPng(file, side, out) {
  const f = await drawFrames(file, side, 1, 0, true);
  await sharp(f[0], { raw: { width: side, height: side, channels: 4 } }).png().toFile(out);
}

// The animation's frames for a GIF: { frames: [RGBA side x side], fps }.
async function frames(file, side, fps, seconds) {
  return { frames: await drawFrames(file, side, fps, seconds, false), fps: fps };
}

// Is it a .tgs file (gzip)?
function isTgs(file) {
  try {
    const fd = fs.openSync(file, 'r');
    const head = Buffer.alloc(2);
    fs.readSync(fd, head, 0, 2, 0);
    fs.closeSync(fd);
    return head[0] === 0x1f && head[1] === 0x8b;
  } catch (err) {
    return false;
  }
}

module.exports = { stillPng, frames, isTgs };
