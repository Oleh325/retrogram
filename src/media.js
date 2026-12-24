'use strict';

// Playing and opening media on iOS 6 (0.8.0). TDLib downloads the file into
// the session's folder; some kinds then need converting with ffmpeg, because
// Safari 6 can't use them as they are:
//   voice  Opus voice messages            -> AAC (.m4a), mono
//   audio  music that isn't MP3/AAC       -> AAC (.m4a)
//   gif    Telegram "GIFs" (silent MP4s)  -> a real looping GIF, so it can
//                                            play inside the chat (videos
//                                            only play fullscreen on iPhone)
//   video  videos that aren't H.264       -> H.264 Baseline MP4 (+ AAC)
//   note   round video messages           -> like video
//   file   documents                      -> served as they are (safe types)
// Conversions go into <session>/converted/ and are kept for CONVERTED_DAYS.
// At most MAX_JOBS ffmpeg processes run at once (the rest wait), and the same
// conversion is never started twice.

const fs = require('node:fs');
const { t: tr } = require('./lang');

// An error of ours, in plain words for the user (in the app's language:
// src/lang.js); others are logged and replaced by a general message.
function ownError(message) {
  const err = new Error(tr(message));
  err.ours = true;
  return err;
}
const path = require('node:path');
const { spawn } = require('node:child_process');
const { Worker } = require('node:worker_threads');
const sharp = require('sharp');
const lottie = require('./lottie');

const MAX_JOBS = 2;
// The only formats ffmpeg / ffprobe may read (1.0.0 security review): files
// come from other people (anything sent on Telegram, uploads here), and
// some formats (HLS playlists, concat lists) make ffmpeg open other files
// or URLs, e.g. a "video" that's a playlist of /etc files. Real media only.
const FORMAT_WHITELIST = 'mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,aac,flac,wav,gif,mpegts,avi,flv,amr,asf';
const GIF_FRAMES = 150;
const JOB_TIMEOUT_MS = 10 * 60 * 1000;
const CONVERTED_DAYS = 3;
// Sending (0.9.0): photos and videos the visitor uploads go into
// <session>/outbox/<token>.*, kept OUTBOX_HOURS (TDLib reads them while it
// uploads them to Telegram, which can take a while for videos).
const OUTBOX_HOURS = 24;
const TOKEN = /^m[0-9a-z]{6,20}$/;
const PHOTO_MAX_SIDE = 2560; // Telegram's largest photo size
const PREVIEW_SIDE = 200;    // the thumbnails in the send bar
const COMPRESS_BITRATE = 3000000; // bits/s above which a video is compressed
const COMPRESS_TIMEOUT_MS = 60 * 60 * 1000;
const KINDS = ['video', 'note', 'gif', 'voice', 'audio', 'file'];

// Audio Safari 6 plays as it is.
const PLAYABLE_AUDIO = /^audio\/(mpeg|mp3|mp4|aac|x-m4a|m4a|x-aac)$/;

// Documents that may be shown in the browser (iOS's preview opens these).
// Anything else is sent as a download, never inline: a file from Telegram
// must not run as a page on our site (HTML, SVG, XML could run scripts with
// the visitor's session).
const INLINE_TYPES = {
  '.pdf': 'application/pdf',
  '.txt': 'text/plain; charset=utf-8',
  '.log': 'text/plain; charset=utf-8',
  '.csv': 'text/plain; charset=utf-8',
  '.rtf': 'application/rtf',
  '.doc': 'application/msword',
  '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  '.ppt': 'application/vnd.ms-powerpoint',
  '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  '.pages': 'application/x-iwork-pages-sffpages',
  '.numbers': 'application/x-iwork-numbers-sffnumbers',
  '.key': 'application/x-iwork-keynote-sffkey',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.gif': 'image/gif',
  '.mp3': 'audio/mpeg',
  '.m4a': 'audio/mp4',
  '.aac': 'audio/aac',
  '.wav': 'audio/wav',
  '.mp4': 'video/mp4',
  '.m4v': 'video/mp4',
  '.mov': 'video/quicktime'
};

function createMedia(cfg) {
  const ffmpeg = cfg.ffmpeg || 'ffmpeg';
  const ffprobe = cfg.ffprobe || 'ffprobe';
  let available = null; // ffmpeg found? (checked again a minute after a miss)
  let checkedAt = 0;
  let active = 0;
  const waiting = [];
  const jobs = new Map(); // output path -> Promise
  const probes = new Map(); // input path -> 'ok' | 'convert'
  const failed = new Set(); // outputs whose conversion failed (reported once)

  // Runs a program; resolves with its stdout, rejects on failure.
  // formats: more demuxers for this run only (1.21.2: jpeg_pipe, one
  // JPEG file: a song's cover).
  function exec(program, args, timeoutMs, formats) {
    return new Promise(function (resolve, reject) {
      let out = '';
      let errTail = '';
      let child;
      if (program === ffmpeg) args = ['-nostdin', '-format_whitelist', FORMAT_WHITELIST + (formats ? ',' + formats : '')].concat(args);
      if (program === ffprobe) args = ['-format_whitelist', FORMAT_WHITELIST].concat(args);
      try {
        child = spawn(program, args, { stdio: ['ignore', 'pipe', 'pipe'] });
      } catch (err) {
        return reject(err);
      }
      const timer = setTimeout(function () { child.kill('SIGKILL'); }, timeoutMs);
      child.stdout.on('data', function (d) { if (out.length < 100000) out += d; });
      // The end of ffmpeg's error output, for the log when it fails.
      child.stderr.on('data', function (d) { errTail = (errTail + d).slice(-400); });
      child.on('error', function (err) { clearTimeout(timer); reject(err); });
      child.on('close', function (code) {
        clearTimeout(timer);
        if (code === 0) resolve(out);
        else reject(new Error(program + ' exited with ' + code + ': ' + errTail.replace(/\s+/g, ' ').trim()));
      });
    });
  }

  // ffmpeg reading raw frames we made ourselves from its standard input
  // (1.5.0: animated stickers drawn by lottie.js). Only rawvideo is read.
  function execFrames(args, input, timeoutMs) {
    return new Promise(function (resolve, reject) {
      let errTail = '';
      let child;
      try {
        child = spawn(ffmpeg, ['-format_whitelist', 'rawvideo'].concat(args), { stdio: ['pipe', 'ignore', 'pipe'] });
      } catch (err) {
        return reject(err);
      }
      const timer = setTimeout(function () { child.kill('SIGKILL'); }, timeoutMs);
      child.stderr.on('data', function (d) { errTail = (errTail + d).slice(-400); });
      child.stdin.on('error', function () {});   // (ffmpeg gone: reported by close)
      child.on('error', function (err) { clearTimeout(timer); reject(err); });
      child.on('close', function (code) {
        clearTimeout(timer);
        if (code === 0) resolve();
        else reject(new Error('ffmpeg exited with ' + code + ': ' + errTail.replace(/\s+/g, ' ').trim()));
      });
      child.stdin.end(input);
    });
  }

  // (1.10.4: one check at a time, and only a missing program counts as
  // missing: a busy server timed the check out and said "not found".)
  let checking = null;
  async function hasFfmpeg() {
    if (checking) return checking;
    if (available === null || (!available && Date.now() - checkedAt > 60000)) {
      const before = available;
      checking = exec(ffmpeg, ['-version'], 30000).then(function () { return true; }, function (err) {
        if (err && err.code === 'ENOENT') {
          if (before === null) console.error('[media] ffmpeg not found (' + ffmpeg + '): voice messages, GIFs and some videos can\'t be converted. Install it or set FFMPEG.');
          return false;
        }
        console.error('[media] ffmpeg check failed:', (err && err.message) || err);
        return before === null ? null : before;
      }).then(function (ok) {
        available = ok;
        checkedAt = Date.now();
        checking = null;
        return !!ok;
      });
      return checking;
    }
    return available;
  }

  // A slot among the MAX_JOBS ffmpeg processes.
  function slot() {
    if (active < MAX_JOBS) {
      active++;
      return Promise.resolve();
    }
    return new Promise(function (resolve) { waiting.push(resolve); });
  }

  function release() {
    const next = waiting.shift();
    if (next) next();
    else active--;
  }

  // Does this video need converting? H.264 (not 10-bit or 4:4:4) at most
  // 1920 px wide, with AAC/MP3 or no sound, plays as it is.
  async function videoNeedsConverting(input) {
    if (probes.has(input)) return probes.get(input) === 'convert';
    let verdict = 'ok';
    try {
      const out = JSON.parse(await exec(ffprobe, ['-v', 'error', '-show_entries',
        'stream=codec_type,codec_name,profile,width,pix_fmt', '-of', 'json', input], 30000));
      const streams = out.streams || [];
      const v = streams.find(function (s) { return s.codec_type === 'video'; });
      const a = streams.find(function (s) { return s.codec_type === 'audio'; });
      if (!v || v.codec_name !== 'h264' || /10|4:4:4|4:2:2/.test(v.profile || '') ||
          (v.pix_fmt && v.pix_fmt !== 'yuv420p' && v.pix_fmt !== 'yuvj420p') || v.width > 1920 ||
          (a && a.codec_name !== 'aac' && a.codec_name !== 'mp3')) {
        verdict = 'convert';
      }
    } catch (err) {
      // No ffprobe, or an odd file: try it as it is.
      verdict = 'ok';
    }
    probes.set(input, verdict);
    return verdict === 'convert';
  }

  // (1.16.1) Music marked MP3 / AAC plays as it is only when it's just
  // that: an M4A with its cover as a picture track, or another codec
  // inside, made iOS 6's player give up ("This phone can't play it").
  async function audioNeedsConverting(input) {
    const key = 'audio:' + input;
    if (probes.has(key)) return probes.get(key) === 'convert';
    let verdict = 'ok';
    try {
      const out = JSON.parse(await exec(ffprobe, ['-v', 'error', '-show_entries', 'stream=codec_type,codec_name', '-of', 'json', input], 30000));
      const streams = out.streams || [];
      if (!streams.length || streams.some(function (s) { return s.codec_type !== 'audio' || (s.codec_name !== 'aac' && s.codec_name !== 'mp3'); })) verdict = 'convert';
    } catch (err) {
      verdict = 'ok';
    }
    probes.set(key, verdict);
    return verdict === 'convert';
  }

  // seconds: the media's length (from Telegram), for GIFs.
  function argsFor(kind, input, output, seconds) {
    switch (kind) {
      case 'voice':
        return ['-y', '-i', input, '-vn', '-ac', '1', '-c:a', 'aac', '-b:a', '48k', output];
      case 'audio':
        return ['-y', '-i', input, '-vn', '-ac', '2', '-c:a', 'aac', '-b:a', '128k', output];
      case 'gif': {
        // iOS 6 holds every frame of an animated GIF in memory and gives up
        // on long ones, so a GIF has at most GIF_FRAMES frames: 15 a second
        // for short ones, fewer for longer ones (at least 6), cut at 25 s.
        // 320 px wide, with a palette made for the GIF's own colors.
        const len = Math.min(25, Math.max(1, Number(seconds) || 10));
        const fps = Math.max(6, Math.min(15, Math.floor(GIF_FRAMES / len)));
        return ['-y', '-t', String(len), '-i', input, '-an', '-vf',
          'fps=' + fps + ',scale=\'min(320,iw)\':-1:flags=lanczos,split[a][b];' +
          '[a]palettegen=max_colors=256:stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle',
          '-loop', '0', output];
      }
      default: // video, note
        return ['-y', '-i', input, '-c:v', 'libx264', '-profile:v', 'baseline', '-level', '3.1',
          '-preset', 'veryfast', '-crf', '26', '-vf', 'scale=\'min(960,iw)\':-2', '-pix_fmt', 'yuv420p',
          '-c:a', 'aac', '-b:a', '96k', '-ac', '2', '-movflags', '+faststart', output];
    }
  }

  function extFor(kind) {
    return kind === 'gif' ? '.gif' : kind === 'voice' || kind === 'audio' ? '.m4a' : '.mp4';
  }

  // Where a file's conversion goes (sessionDir/converted/<unique id>.<kind>.ext).
  function outputPath(sessionDir, uniqueId, kind) {
    const safe = String(uniqueId).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80);
    return path.join(sessionDir, 'converted', safe + '.' + kind + extFor(kind));
  }

  // Does this kind of file need converting before Safari 6 can use it?
  // mime: the file's MIME type from Telegram (for music).
  async function needsConverting(kind, input, mime) {
    if (kind === 'gif') return String(mime || '').toLowerCase() !== 'image/gif'; // a real GIF already
    if (kind === 'voice') return true;
    if (kind === 'audio') return !PLAYABLE_AUDIO.test(String(mime || '').toLowerCase()) || await audioNeedsConverting(input);
    if (kind === 'video' || kind === 'note') return videoNeedsConverting(input);
    return false;
  }

  // The file to send for a downloaded input: { path, converting, error }.
  // Starts the conversion if it's needed and not done yet (converting: true
  // until it's ready). Never throws.
  // seconds: the media's length (GIFs).
  async function prepare(sessionDir, uniqueId, kind, input, mime, seconds) {
    if (!(await needsConverting(kind, input, mime))) return { path: input };
    const output = outputPath(sessionDir, uniqueId, kind);
    if (fs.existsSync(output) && !jobs.has(output)) return { path: output };
    if (!(await hasFfmpeg())) {
      return { error: tr('This can\'t be played here: the server can\'t convert it (ffmpeg isn\'t installed).') };
    }
    if (failed.has(output)) {
      failed.delete(output);
      return { error: tr('This file couldn\'t be converted for this phone.') };
    }
    if (!jobs.has(output)) {
      const tmp = output.replace(/(\.\w+)$/, '.part$1');
      const job = (async function () {
        await slot();
        try {
          fs.mkdirSync(path.dirname(output), { recursive: true });
          await exec(ffmpeg, argsFor(kind, input, tmp, seconds), JOB_TIMEOUT_MS);
          fs.renameSync(tmp, output);
          return true;
        } catch (err) {
          console.error('[media] conversion failed (' + kind + '):', err.message);
          fs.rmSync(tmp, { force: true });
          return false;
        } finally {
          release();
        }
      })();
      jobs.set(output, job);
      job.then(function (ok) {
        jobs.delete(output);
        if (!ok) failed.add(output);
      });
    }
    return { converting: true };
  }

  // 1.21.1: a picture sent as a file, for the photo viewers: a JPEG or
  // PNG of at most IMAGE_SIDE and any GIF as it is (sniffed from the first
  // bytes, not the name), else (WebP, bigger ones) an upright JPEG made by
  // sharp once (converted/<id>.image.jpg). { path, type }, or null.
  const IMAGE_SIDE = 2560;
  // full (1.21.2, saving): JPEG / PNG at any size, and the others made a
  // JPEG at full size (converted/<id>.image-full.jpg).
  async function imagePicture(sessionDir, uniqueId, input, full) {
    const head = Buffer.alloc(12);
    let fd = null;
    try {
      fd = fs.openSync(input, 'r');
      fs.readSync(fd, head, 0, 12, 0);
    } catch (err) {
      return null;
    } finally {
      if (fd !== null) fs.closeSync(fd);
    }
    const jpeg = head[0] === 0xff && head[1] === 0xd8;
    const png = head.slice(0, 4).toString('hex') === '89504e47';
    const gif = head.slice(0, 4).toString('latin1') === 'GIF8';
    const webp = head.slice(0, 4).toString('latin1') === 'RIFF' && head.slice(8, 12).toString('latin1') === 'WEBP';
    // (1.21.2: HEIC / HEIF, iPhones' photos: an ISO box file of those brands)
    const heif = head.slice(4, 8).toString('latin1') === 'ftyp' && /^(heic|heix|heim|heis|hevc|hevx|mif1|msf1|avif)$/.test(head.slice(8, 12).toString('latin1'));
    if (gif) return { path: input, type: 'image/gif' };
    if (!jpeg && !png && !webp && !heif) return null;
    try {
      if (heif) return await heifPicture(sessionDir, uniqueId, input, full);
      if (!webp) {
        const meta = await sharp(input).metadata();
        if (full || (meta.width <= IMAGE_SIDE && meta.height <= IMAGE_SIDE)) return { path: input, type: jpeg ? 'image/jpeg' : 'image/png' };
      }
      const safe = String(uniqueId).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80);
      const out = path.join(sessionDir, 'converted', safe + (full ? '.image-full.jpg' : '.image.jpg'));
      const side = full ? 16384 : IMAGE_SIDE;
      if (!fs.existsSync(out)) {
        fs.mkdirSync(path.dirname(out), { recursive: true });
        await sharp(input, { limitInputPixels: 100000000 }).rotate().flatten({ background: '#ffffff' })
          .resize(side, side, { fit: 'inside', withoutEnlargement: true }).jpeg({ quality: full ? 92 : 88 }).toFile(out + '.part');
        fs.renameSync(out + '.part', out);
      }
      return { path: out, type: 'image/jpeg' };
    } catch (err) {
      return null;
    }
  }

  // An HEIC / HEIF picture as an upright JPEG (converted/<id>.image.jpg):
  // decoded in a worker (src/heic-worker.js), one at a time.
  let heifQueue = Promise.resolve();
  async function heifPicture(sessionDir, uniqueId, input, full) {
    const safe = String(uniqueId).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80);
    const out = path.join(sessionDir, 'converted', safe + (full ? '.image-full.jpg' : '.image.jpg'));
    const side = full ? 16384 : IMAGE_SIDE;
    if (fs.existsSync(out)) return { path: out, type: 'image/jpeg' };
    const turn = heifQueue.then(async function () {
      if (fs.existsSync(out)) return;
      const img = await new Promise(function (resolve, reject) {
        const worker = new Worker(path.join(__dirname, 'heic-worker.js'), { workerData: fs.readFileSync(input), resourceLimits: { maxOldGenerationSizeMb: 512 } });
        const timer = setTimeout(function () { worker.terminate(); reject(new Error('timeout')); }, 60000);
        worker.once('message', function (msg) { clearTimeout(timer); worker.terminate(); if (msg.error) reject(new Error(msg.error)); else resolve(msg); });
        worker.once('error', function (err) { clearTimeout(timer); reject(err); });
      });
      if (!(img.width > 0 && img.height > 0) || img.width * img.height > 100000000) throw new Error('bad size');
      fs.mkdirSync(path.dirname(out), { recursive: true });
      await sharp(Buffer.from(img.data.buffer, img.data.byteOffset, img.data.byteLength), { raw: { width: img.width, height: img.height, channels: 4 } })
        .flatten({ background: '#ffffff' }).resize(side, side, { fit: 'inside', withoutEnlargement: true })
        .jpeg({ quality: full ? 92 : 88 }).toFile(out + '.part');
      fs.renameSync(out + '.part', out);
    });
    heifQueue = turn.catch(function () {});
    await turn;
    return { path: out, type: 'image/jpeg' };
  }

  // 1.21.2: a song for saving on the phone, with Telegram's cover (its
  // thumbnail: Telegram keeps it apart from the file) and the title and
  // artist put inside: an MP3 (ID3v2.3 APIC) or M4A (covr), streams copied.
  // { path, type } (converted/<id>.song.mp3|m4a), or null (another kind of
  // file, no cover or no ffmpeg: the file as it is).
  async function songWithCover(sessionDir, uniqueId, input, cover, tags) {
    if (!cover || !(await hasFfmpeg())) return null;
    const head = Buffer.alloc(12);
    let fd = null;
    try {
      fd = fs.openSync(input, 'r');
      fs.readSync(fd, head, 0, 12, 0);
    } catch (err) {
      return null;
    } finally {
      if (fd !== null) fs.closeSync(fd);
    }
    const mp3 = head.slice(0, 3).toString('latin1') === 'ID3' || (head[0] === 0xff && (head[1] & 0xe0) === 0xe0);
    const m4a = head.slice(4, 8).toString('latin1') === 'ftyp';
    if (!mp3 && !m4a) return null;
    const safe = String(uniqueId).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80);
    const out = path.join(sessionDir, 'converted', safe + '.song.' + (mp3 ? 'mp3' : 'm4a'));
    const type = mp3 ? 'audio/mpeg' : 'audio/mp4';
    if (fs.existsSync(out)) return { path: out, type: type };
    const meta = [];
    if (tags && tags.title) meta.push('-metadata', 'title=' + tagText(tags.title));
    if (tags && tags.artist) meta.push('-metadata', 'artist=' + tagText(tags.artist));
    const args = ['-y', '-i', input, '-f', 'jpeg_pipe', '-i', cover, '-map', '0:a', '-map', '1:v', '-c', 'copy'].concat(meta,
      mp3 ? ['-id3v2_version', '3', '-metadata:s:v', 'title=Album cover', '-metadata:s:v', 'comment=Cover (front)', '-f', 'mp3']
        : ['-disposition:v:0', 'attached_pic', '-f', 'ipod'],
      [out + '.part']);
    try {
      fs.mkdirSync(path.dirname(out), { recursive: true });
      await exec(ffmpeg, args, 120000, 'jpeg_pipe');
      fs.renameSync(out + '.part', out);
      return { path: out, type: type };
    } catch (err) {
      fs.rmSync(out + '.part', { force: true });
      console.error('[media] cover not added:', err.message);
      return null;
    }
  }

  // Waits (up to ms) for a conversion started by prepare() to finish.
  async function waitFor(sessionDir, uniqueId, kind, ms) {
    const output = outputPath(sessionDir, uniqueId, kind);
    const job = jobs.get(output);
    if (!job) return;
    await Promise.race([job, new Promise(function (r) { setTimeout(r, ms); })]);
  }

  // Content type and disposition for sending a prepared file.
  // name: the file's name (documents).
  function headersFor(kind, filePath, mime, name) {
    const ext = path.extname(filePath).toLowerCase();
    const converted = filePath.indexOf(path.sep + 'converted' + path.sep) !== -1;
    if (kind === 'gif') return { type: 'image/gif' };
    if (kind === 'voice' || kind === 'audio') {
      // (1.16.1: by the file's own ending, not Telegram's type: an .m4a
      // labelled audio/mpeg was named .mp3 on the phone and wouldn't play.)
      if (converted || ext === '.m4a' || ext === '.mp4' || ext === '.aac') return { type: 'audio/mp4' };
      if (ext === '.mp3') return { type: 'audio/mpeg' };
      return { type: !PLAYABLE_AUDIO.test(String(mime || '').toLowerCase()) ? 'audio/mp4' : String(mime).toLowerCase() };
    }
    if (kind === 'video' || kind === 'note') return { type: 'video/mp4' };
    // Documents: only safe types inline, by the name's extension.
    const docExt = path.extname(String(name || '')).toLowerCase() || ext;
    const inline = INLINE_TYPES[docExt];
    const filename = String(name || 'file').replace(/[\r\n"]/g, '_');
    const disposition = (inline ? 'inline' : 'attachment') + '; filename="' + filename.replace(/[^\x20-\x7e]/g, '_') +
      '"; filename*=UTF-8\'\'' + encodeURIComponent(filename);
    return { type: inline || 'application/octet-stream', disposition: disposition };
  }

  // Deletes conversions older than CONVERTED_DAYS in every session.
  function cleanup() {
    const cutoff = Date.now() - CONVERTED_DAYS * 24 * 3600 * 1000;
    let sessions = [];
    try {
      sessions = fs.readdirSync(cfg.sessionsDir);
    } catch (err) {
      return;
    }
    sessions.forEach(function (s) {
      const dir = path.join(cfg.sessionsDir, s, 'converted');
      let files = [];
      try {
        files = fs.readdirSync(dir);
      } catch (err) {
        return;
      }
      files.forEach(function (f) {
        const p = path.join(dir, f);
        try {
          if (fs.statSync(p).mtimeMs < cutoff && !jobs.has(p)) fs.rmSync(p, { force: true });
        } catch (err) { /* gone */ }
      });
    });
  }
  const cleanupTimer = setInterval(cleanup, 6 * 3600 * 1000);
  cleanupTimer.unref();

  // ---- uploads to send (0.9.0) ----

  function outboxDir(sessionDir) {
    return path.join(sessionDir, 'outbox');
  }

  // A new token for an upload (also its file name).
  function newToken() {
    return 'm' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  }

  // Width, height (as shown: iPhone videos are stored sideways with a
  // rotation), duration and codec of a video.
  async function probeVideo(input) {
    const out = JSON.parse(await exec(ffprobe, ['-v', 'error', '-show_entries',
      'stream=codec_type,codec_name,width,height,pix_fmt:stream_side_data=rotation:stream_tags=rotate:format=duration',
      '-of', 'json', input], 30000));
    const v = (out.streams || []).find(function (s) { return s.codec_type === 'video'; });
    if (!v) throw new Error('no video stream');
    const a = (out.streams || []).find(function (s) { return s.codec_type === 'audio'; });
    let rotation = 0;
    (v.side_data_list || []).forEach(function (d) { if (d.rotation !== undefined) rotation = Number(d.rotation); });
    if (!rotation && v.tags && v.tags.rotate) rotation = Number(v.tags.rotate);
    const sideways = Math.abs(rotation) % 180 === 90;
    return {
      width: sideways ? v.height : v.width,
      height: sideways ? v.width : v.height,
      duration: Math.round(Number(out.format && out.format.duration) || 0),
      plain: v.codec_name === 'h264' && (v.pix_fmt === 'yuv420p' || v.pix_fmt === 'yuvj420p') &&
        (!a || a.codec_name === 'aac' || a.codec_name === 'mp3')
    };
  }

  const progress = new Map(); // token -> 0..1 while a video is being prepared

  // Runs ffmpeg with -progress, reporting how far it got (0..1 of seconds).
  function runWithProgress(args, seconds, onProgress, timeoutMs) {
    return new Promise(function (resolve, reject) {
      let child;
      try {
        child = spawn(ffmpeg, ['-nostdin', '-format_whitelist', FORMAT_WHITELIST, '-progress', 'pipe:1', '-nostats'].concat(args), { stdio: ['ignore', 'pipe', 'pipe'] });
      } catch (err) {
        return reject(err);
      }
      let errTail = '';
      let buf = '';
      const timer = setTimeout(function () { child.kill('SIGKILL'); }, timeoutMs);
      child.stdout.on('data', function (d) {
        buf += d;
        const lines = buf.split('\n');
        buf = lines.pop();
        lines.forEach(function (line) {
          const m = /^out_time_(?:us|ms)=(\d+)/.exec(line);
          if (m && seconds > 0) onProgress(Math.min(1, Number(m[1]) / 1e6 / seconds));
        });
      });
      child.stderr.on('data', function (d) { errTail = (errTail + d).slice(-400); });
      child.on('error', function (err) { clearTimeout(timer); reject(err); });
      child.on('close', function (code) {
        clearTimeout(timer);
        if (code === 0) resolve();
        else reject(new Error('ffmpeg exited with ' + code + ': ' + errTail.replace(/\s+/g, ' ').trim()));
      });
    });
  }

  // Makes an uploaded video ready for Telegram, in the background. Like
  // Telegram's apps, big videos are compressed: anything over 1280 px, over
  // COMPRESS_BITRATE, or not plain H.264 becomes 720p-class H.264 (at most
  // 1280 px on the long side, CRF 26, capped at 2.5 Mbit/s); others are
  // only repackaged. Then a thumbnail and the send bar's preview.
  async function prepareVideo(input, base, token) {
    const done = function (meta) {
      progress.delete(token);
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
    };
    await slot();
    try {
      let v;
      try {
        v = await probeVideo(input);
      } catch (err) {
        throw ownError('That file isn\'t a video Retrogram can read.');
      }
      const size = fs.statSync(input).size;
      const bitrate = v.duration > 0 ? size * 8 / v.duration : 0;
      const compress = !v.plain || Math.max(v.width, v.height) > 1280 || bitrate > COMPRESS_BITRATE;
      if (compress) {
        await runWithProgress(['-y', '-i', input, '-threads', '2', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '26',
          '-maxrate', '2500k', '-bufsize', '5000k', '-profile:v', 'high', '-level', '4.0', '-pix_fmt', 'yuv420p',
          '-vf', 'scale=\'if(gt(iw,ih),min(1280,iw),-2)\':\'if(gt(iw,ih),-2,min(1280,ih))\'',
          '-c:a', 'aac', '-b:a', '128k', '-ac', '2', '-movflags', '+faststart', base + '.mp4'],
        v.duration, function (p) { progress.set(token, p); }, COMPRESS_TIMEOUT_MS);
        v = await probeVideo(base + '.mp4'); // upright now, and its new size
      } else {
        await exec(ffmpeg, ['-y', '-i', input, '-c', 'copy', '-movflags', '+faststart', base + '.mp4'], JOB_TIMEOUT_MS);
      }
      // Thumbnail (Telegram: at most 320 px) and the send bar's preview,
      // from a frame half a second in (ffmpeg turns it upright).
      await exec(ffmpeg, ['-y', '-ss', v.duration > 1 ? '0.5' : '0', '-i', base + '.mp4', '-frames:v', '1',
        '-vf', 'scale=\'if(gt(iw,ih),320,-2)\':\'if(gt(iw,ih),-2,320)\'', base + '-thumb.jpg'], 60000);
      const thumb = await sharp(base + '-thumb.jpg').metadata();
      await sharp(base + '-thumb.jpg').resize(PREVIEW_SIDE, PREVIEW_SIDE, { fit: 'cover' })
        .jpeg({ quality: 75 }).toFile(base + '-preview.jpg');
      done({ token: token, kind: 'video', status: 'ready', width: v.width, height: v.height, duration: v.duration,
        thumbWidth: thumb.width, thumbHeight: thumb.height, compressed: compress });
    } catch (err) {
      ['.mp4', '-thumb.jpg', '-preview.jpg'].forEach(function (s) { fs.rmSync(base + s, { force: true }); });
      if (!err.ours) console.error('[media] video upload failed:', err.message);
      done({ token: token, kind: 'video', status: 'error',
        error: err.ours ? err.message : tr('That video couldn\'t be prepared for sending.') });
    } finally {
      release();
      fs.rm(input, { force: true }, function () {});
    }
  }

  // 1.12.0: a voice message recorded in the app (AAC): Ogg Opus, as
  // Telegram wants it, with its length and waveform (100 values of 0-31,
  // packed 5 bits each like Telegram's: the loudest part of each slice).
  async function prepareVoice(input, base, token) {
    const done = function (meta) {
      progress.delete(token);
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
    };
    await slot();
    try {
      await exec(ffmpeg, ['-y', '-i', input, '-vn', '-c:a', 'libopus', '-b:a', '32k', '-ac', '1', '-ar', '48000',
        '-application', 'voip', '-f', 'ogg', base + '.ogg'], JOB_TIMEOUT_MS);
      const pcm = await pcmOf(input);
      const samples = Math.floor(pcm.length / 2);
      const duration = Math.max(1, Math.round(samples / 8000));
      done({ token: token, kind: 'voice', status: 'ready', duration: duration, waveform: waveformOf(pcm) });
    } catch (err) {
      fs.rmSync(base + '.ogg', { force: true });
      console.error('[media] voice upload failed:', err.message);
      done({ token: token, kind: 'voice', status: 'error', error: tr('That recording couldn\'t be prepared for sending.') });
    } finally {
      release();
      fs.rm(input, { force: true }, function () {});
    }
  }

  // The recording as 8 kHz mono 16-bit samples (for the waveform and the
  // length).
  function pcmOf(input) {
    return new Promise(function (resolve, reject) {
      let child;
      try {
        child = spawn(ffmpeg, ['-nostdin', '-format_whitelist', FORMAT_WHITELIST, '-i', input, '-vn', '-ac', '1', '-ar', '8000',
          '-f', 's16le', 'pipe:1'], { stdio: ['ignore', 'pipe', 'ignore'] });
      } catch (err) {
        return reject(err);
      }
      const parts = [];
      let size = 0;
      const timer = setTimeout(function () { child.kill('SIGKILL'); }, 60000);
      child.stdout.on('data', function (d) {
        if (size < 8000 * 2 * 3600) { parts.push(d); size += d.length; }
      });
      child.on('error', function (err) { clearTimeout(timer); reject(err); });
      child.on('close', function (code) {
        clearTimeout(timer);
        if (code === 0) resolve(Buffer.concat(parts));
        else reject(new Error('ffmpeg exited with ' + code));
      });
    });
  }

  function waveformOf(pcm) {
    const n = Math.floor(pcm.length / 2);
    const count = 100;
    const peaks = [];
    let top = 1;
    for (let i = 0; i < count; i++) {
      const from = Math.floor(i * n / count), to = Math.max(from + 1, Math.floor((i + 1) * n / count));
      let peak = 0;
      for (let j = from; j < to && j < n; j++) peak = Math.max(peak, Math.abs(pcm.readInt16LE(j * 2)));
      peaks.push(peak);
      top = Math.max(top, peak);
    }
    const bytes = Buffer.alloc(Math.ceil(count * 5 / 8) + 1);
    peaks.forEach(function (p, i) {
      const v = Math.min(31, Math.round(p / top * 31));
      const bit = i * 5;
      const two = bytes[bit >> 3] | (bytes[(bit >> 3) + 1] << 8) | (v << (bit & 7));
      bytes[bit >> 3] = two & 255;
      bytes[(bit >> 3) + 1] = (two >> 8) & 255;
    });
    return bytes.slice(0, Math.ceil(count * 5 / 8)).toString('base64');
  }

  // 1.12.0: a video message recorded in the app: the middle square,
  // NOTE_SIDE px, H.264 + AAC, at most a minute; a thumbnail and the send
  // bar's preview.
  const NOTE_SIDE = 384;
  // 1.12.1: a video message's zoom over time, from the app
  // ("<seconds>:<factor>,...": at most 150 steps, 0-60 s, 1-3x), or null.
  function zoomSteps(text) {
    if (typeof text !== 'string' || !text || text.length > 3000) return null;
    const steps = [];
    for (const part of text.split(',')) {
      const m = /^(\d{1,2}(?:\.\d{1,3})?):(\d(?:\.\d{1,3})?)$/.exec(part);
      if (!m) return null;
      const t = Number(m[1]), k = Number(m[2]);
      if (t > 60 || k < 1 || k > 3) return null;
      steps.push([t, k]);
    }
    if (!steps.length || steps.length > 150) return null;
    steps.sort(function (a, b) { return a[0] - b[0]; });
    return steps.some(function (s) { return s[1] > 1.01; }) ? steps : null;
  }

  // ffmpeg's zoompan for them: each step's factor from its time on (1x
  // before the first), centered. A flat sum of the changes (nested if()s
  // a hundred deep broke ffmpeg's expression parser).
  function zoomFilter(steps) {
    let z = '1', was = 1;
    steps.forEach(function (s) {
      const d = s[1] - was;
      if (Math.abs(d) < 0.0005) return;
      z += (d > 0 ? '+' : '-') + Math.abs(d).toFixed(3) + '*gte(it,' + s[0].toFixed(2) + ')';
      was = s[1];
    });
    return 'zoompan=z=\'' + z + '\':x=\'iw/2-iw/zoom/2\':y=\'ih/2-ih/zoom/2\':d=1:fps=30:s=' + NOTE_SIDE + 'x' + NOTE_SIDE;
  }

  async function prepareNote(input, base, token, zoom) {
    const done = function (meta) {
      progress.delete(token);
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
    };
    await slot();
    try {
      let v;
      try {
        v = await probeVideo(input);
      } catch (err) {
        throw ownError('That recording isn\'t a video Retrogram can read.');
      }
      await runWithProgress(['-y', '-i', input, '-t', '60', '-threads', '2', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '24',
        '-profile:v', 'main', '-pix_fmt', 'yuv420p',
        '-vf', 'crop=\'min(iw,ih)\':\'min(iw,ih)\',' + (zoom ? zoomFilter(zoom) : 'scale=' + NOTE_SIDE + ':' + NOTE_SIDE),
        '-c:a', 'aac', '-b:a', '64k', '-ac', '1', '-movflags', '+faststart', base + '.mp4'],
      Math.min(60, v.duration), function (p) { progress.set(token, p); }, COMPRESS_TIMEOUT_MS);
      v = await probeVideo(base + '.mp4');
      await exec(ffmpeg, ['-y', '-ss', v.duration > 1 ? '0.3' : '0', '-i', base + '.mp4', '-frames:v', '1',
        '-vf', 'scale=240:240', base + '-thumb.jpg'], 60000);
      await sharp(base + '-thumb.jpg').resize(PREVIEW_SIDE, PREVIEW_SIDE, { fit: 'cover' })
        .jpeg({ quality: 75 }).toFile(base + '-preview.jpg');
      done({ token: token, kind: 'note', status: 'ready', width: NOTE_SIDE, height: NOTE_SIDE,
        duration: Math.max(1, Math.round(v.duration)), thumbWidth: 240, thumbHeight: 240 });
    } catch (err) {
      ['.mp4', '-thumb.jpg', '-preview.jpg'].forEach(function (s) { fs.rmSync(base + s, { force: true }); });
      if (!err.ours) console.error('[media] video message upload failed:', err.message);
      done({ token: token, kind: 'note', status: 'error',
        error: err.ours ? err.message : tr('That recording couldn\'t be prepared for sending.') });
    } finally {
      release();
      fs.rm(input, { force: true }, function () {});
    }
  }

  // Turns an uploaded file into what Telegram gets: a JPEG (upright, at most
  // PHOTO_MAX_SIDE) or an MP4 (an iPhone's .MOV is only repackaged; other
  // videos are converted), plus a thumbnail for the video and a preview for
  // the send bar. Returns { token, kind, width, height, duration }; throws a
  // plain-words Error if the file can't be used.
  async function processUpload(sessionDir, kind, input, name, opts) {
    const dir = outboxDir(sessionDir);
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    const token = newToken();
    const base = path.join(dir, token);
    let meta;
    if (kind === 'file') {
      // 1.11.0: sent as a file, byte for byte. TDLib names the document
      // after the path, so it goes in a folder of its own under its name.
      const safe = fileName(name);
      fs.mkdirSync(base + '.d', { mode: 0o700 });
      fs.renameSync(input, path.join(base + '.d', safe));
      meta = { token: token, kind: 'file', name: safe, size: fs.statSync(path.join(base + '.d', safe)).size };
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
      return meta;
    }
    if (kind === 'audio') {
      // 1.21.0: music from the phone's library, kept byte for byte like a
      // file (TDLib names it after the path), with its length, title and
      // artist (the app's, else the file's tags) and its cover art (the
      // file's picture, at most 320 px: Telegram's thumbnail).
      const safe = fileName(name);
      fs.mkdirSync(base + '.d', { mode: 0o700 });
      const file = path.join(base + '.d', safe);
      fs.renameSync(input, file);
      const o = opts || {};
      meta = { token: token, kind: 'audio', name: safe, size: fs.statSync(file).size,
        duration: Math.max(0, Math.round(Number(o.duration) || 0)), title: tagText(o.title), performer: tagText(o.artist) };
      if (await hasFfmpeg()) {
        try {
          const out = JSON.parse(await exec(ffprobe, ['-v', 'error', '-show_entries', 'stream=codec_type:format=duration:format_tags=title,artist', '-of', 'json', file], 30000));
          const f = out.format || {}, tags = f.tags || {};
          if (!meta.duration) meta.duration = Math.round(Number(f.duration) || 0);
          if (!meta.title) meta.title = tagText(tags.title || tags.TITLE);
          if (!meta.performer) meta.performer = tagText(tags.artist || tags.ARTIST);
          if ((out.streams || []).some(function (s) { return s.codec_type === 'video'; })) {
            await exec(ffmpeg, ['-y', '-i', file, '-an', '-map', '0:v:0', '-frames:v', '1', base + '-art.png'], 30000);
            const info = await sharp(base + '-art.png').resize(320, 320, { fit: 'inside', withoutEnlargement: true })
              .jpeg({ quality: 85 }).toFile(base + '-thumb.jpg');
            await sharp(base + '-thumb.jpg').resize(PREVIEW_SIDE, PREVIEW_SIDE, { fit: 'cover' }).jpeg({ quality: 75 }).toFile(base + '-preview.jpg');
            meta.cover = true;
            meta.thumbWidth = info.width;
            meta.thumbHeight = info.height;
          }
        } catch (err) {
          // (No cover or tags: sent without them.)
        } finally {
          fs.rm(base + '-art.png', { force: true }, function () {});
        }
      }
      // The app's cover (a base64 JPEG field: the phone's export leaves the
      // file's artwork out), when the file had none.
      if (!meta.cover && typeof o.cover === 'string' && o.cover.length && o.cover.length < 128 * 1024) {
        try {
          const img = Buffer.from(o.cover, 'base64');
          const kind = await sharp(img).metadata();
          if (kind.format !== 'jpeg' && kind.format !== 'png') throw new Error('not a picture');
          const info = await sharp(img).rotate().resize(320, 320, { fit: 'inside', withoutEnlargement: true })
            .jpeg({ quality: 85 }).toFile(base + '-thumb.jpg');
          await sharp(base + '-thumb.jpg').resize(PREVIEW_SIDE, PREVIEW_SIDE, { fit: 'cover' }).jpeg({ quality: 75 }).toFile(base + '-preview.jpg');
          meta.cover = true;
          meta.thumbWidth = info.width;
          meta.thumbHeight = info.height;
        } catch (err) {
          // (A bad picture: sent without a cover.)
        }
      }
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
      return meta;
    }
    if (kind === 'voice' || kind === 'note') {
      // 1.12.0: recorded in the app, prepared in the background like videos.
      if (!(await hasFfmpeg())) throw ownError('Recordings can\'t be sent from this server (ffmpeg isn\'t installed).');
      meta = { token: token, kind: kind, status: 'processing' };
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
      progress.set(token, 0);
      (kind === 'voice' ? prepareVoice(input, base, token) : prepareNote(input, base, token, zoomSteps(opts && opts.zoom))).catch(function () {});
      return meta;
    }
    if (kind === 'photo') {
      let info;
      try {
        info = await sharp(input).rotate().flatten({ background: '#ffffff' })
          .resize(PHOTO_MAX_SIDE, PHOTO_MAX_SIDE, { fit: 'inside', withoutEnlargement: true })
          .jpeg({ quality: 87 }).toFile(base + '.jpg');
        await sharp(base + '.jpg').resize(PREVIEW_SIDE, PREVIEW_SIDE, { fit: 'cover' })
          .jpeg({ quality: 75 }).toFile(base + '-preview.jpg');
      } catch (err) {
        throw ownError('That file isn\'t a photo Retrogram can read.');
      }
      meta = { token: token, kind: 'photo', width: info.width, height: info.height };
    } else {
      if (!(await hasFfmpeg())) throw ownError('Videos can\'t be sent from this server (ffmpeg isn\'t installed).');
      // Videos are prepared in the background (compressing a long one takes
      // minutes): the page asks uploadState() until it's ready.
      meta = { token: token, kind: 'video', status: 'processing' };
      fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
      progress.set(token, 0);
      prepareVideo(input, base, token).catch(function () {});
      return meta;
    }
    fs.writeFileSync(base + '.json', JSON.stringify(meta), { mode: 0o600 });
    return meta;
  }

  // A song's title or artist (1.21.0): one line, at most 256 characters.
  function tagText(v) {
    return typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 256) : '';
  }

  // A file's name as sent (1.11.0): no folders, no control characters,
  // at most 120 characters (its extension kept).
  function fileName(name) {
    let n = String(name || '').split(/[\\/]/).pop().replace(/[\u0000-\u001f\u007f]/g, '').trim();
    if (!n || n === '.' || n === '..') n = 'file';
    if (n.length > 120) {
      const ext = (n.match(/\.[A-Za-z0-9]{1,8}$/) || [''])[0];
      n = n.slice(0, 120 - ext.length) + ext;
    }
    return n.replace(/^\.+/, '_');
  }

  // An upload of this session by its token: { token, kind, width, height,
  // duration, path, thumb, preview }, or null.
  function upload(sessionDir, token) {
    if (!TOKEN.test(String(token || ''))) return null;
    const base = path.join(outboxDir(sessionDir), token);
    let meta;
    try {
      meta = JSON.parse(fs.readFileSync(base + '.json', 'utf8'));
    } catch (err) {
      return null;
    }
    meta.status = meta.status || 'ready';
    if (meta.status === 'processing') {
      if (!progress.has(token)) {
        // The server restarted while preparing it.
        meta.status = 'error';
        meta.error = 'That video\'s preparation was interrupted. Attach it again.';
      }
      meta.progress = progress.get(token) || 0;
    }
    meta.path = meta.kind === 'file' || meta.kind === 'audio' ? path.join(base + '.d', meta.name) : base + (meta.kind === 'photo' ? '.jpg' : meta.kind === 'voice' ? '.ogg' : '.mp4');
    meta.thumb = meta.kind === 'video' || meta.kind === 'note' || (meta.kind === 'audio' && meta.cover) ? base + '-thumb.jpg' : null;
    meta.preview = base + '-preview.jpg';
    if (meta.status === 'ready' && !fs.existsSync(meta.path)) return null;
    return meta;
  }

  // Deletes uploads older than OUTBOX_HOURS in one session's outbox.
  function cleanOutbox(sessionDir) {
    const dir = outboxDir(sessionDir);
    const cutoff = Date.now() - OUTBOX_HOURS * 3600 * 1000;
    let files = [];
    try {
      files = fs.readdirSync(dir);
    } catch (err) {
      return;
    }
    files.forEach(function (f) {
      const p = path.join(dir, f);
      try {
        if (fs.statSync(p).mtimeMs < cutoff) fs.rmSync(p, { force: true, recursive: true });
      } catch (err) { /* gone */ }
    });
  }

  // ---- Stickers (1.1.0) ----
  // Safari 6 can't show WebP or WebM, so a sticker becomes:
  //   still  a PNG (WebP stickers; the first frame of a video sticker)
  //   anim   a looping GIF with transparency (video stickers only), which
  //          app.js shows only while the sticker is on screen: iOS 6 keeps
  //          every frame of a GIF in memory
  // side: the longest side in px (chat stickers 300, picker 128, GIFs
  // 200). Animated (Lottie, .tgs) stickers can't be drawn here: they use
  // their still thumbnail. Converted once, in converted/.
  const STICKER_GIF_SIDE = 200;
  const STICKER_FPS = 15;

  // What a downloaded sticker file is, from its first bytes.
  function stickerFormat(input) {
    let head;
    try {
      const fd = fs.openSync(input, 'r');
      head = Buffer.alloc(12);
      fs.readSync(fd, head, 0, 12, 0);
      fs.closeSync(fd);
    } catch (err) {
      return null;
    }
    if (head.toString('ascii', 0, 4) === 'RIFF' && head.toString('ascii', 8, 12) === 'WEBP') return 'webp';
    if (head[0] === 0x1a && head[1] === 0x45 && head[2] === 0xdf && head[3] === 0xa3) return 'webm';
    if (head[0] === 0x89 && head.toString('ascii', 1, 4) === 'PNG') return 'png';
    if (head[0] === 0xff && head[1] === 0xd8) return 'jpeg';
    if (head[0] === 0x1f && head[1] === 0x8b) return 'tgs';   // (1.5.0: Lottie, gzipped)
    return null;
  }

  // Runs a conversion once (the same output is never made twice at a time).
  function once(output, make) {
    if (fs.existsSync(output) && !jobs.has(output)) return Promise.resolve(true);
    if (!jobs.has(output)) {
      const tmp = output.replace(/(\.\w+)$/, '.part$1');
      const job = (async function () {
        try {
          fs.mkdirSync(path.dirname(output), { recursive: true });
          await make(tmp);
          fs.renameSync(tmp, output);
          return true;
        } catch (err) {
          console.error('[media] sticker conversion failed:', err.message);
          fs.rmSync(tmp, { force: true });
          return false;
        }
      })();
      jobs.set(output, job);
      job.then(function () { jobs.delete(output); });
    }
    return jobs.get(output);
  }

  // The picture to send for a downloaded sticker: { path, type } or null.
  // mode: 'still' or 'anim'.
  async function stickerImage(sessionDir, uniqueId, input, mode, side) {
    const format = stickerFormat(input);
    if (!format) return null;
    // (once: a GIF that plays once, for an animated emoji, 1.5.0.)
    if ((mode === 'anim' || mode === 'once') && format !== 'webm' && format !== 'tgs') mode = 'still';
    const moving = mode === 'anim' || mode === 'once';
    const safe = String(uniqueId).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80);
    const base = path.join(sessionDir, 'converted', safe + '.sticker' + (moving ? STICKER_GIF_SIDE : side) + (mode === 'once' ? '.once' : ''));
    if (format === 'png' || format === 'jpeg') {
      // (Thumbnails: already something Safari shows.)
      return { path: input, type: format === 'png' ? 'image/png' : 'image/jpeg' };
    }
    if (format === 'webp') {
      const out = base + '.png';
      const ok = await once(out, function (tmp) {
        return sharp(input).resize(side, side, { fit: 'inside', withoutEnlargement: true }).png().toFile(tmp);
      });
      return ok ? { path: out, type: 'image/png' } : null;
    }
    if (format === 'tgs') {
      // Animated (Lottie) stickers and emoji (1.5.0): drawn by lottie.js;
      // the GIF made by ffmpeg like a video sticker's (faster and smaller
      // than sharp's here). Without ffmpeg only the still.
      if (moving && !(await hasFfmpeg())) mode = 'still';
      if (mode === 'still') {
        const out = base + '.png';
        const ok = await once(out, function (tmp) { return lottie.stillPng(input, side, tmp); });
        return ok ? { path: out, type: 'image/png' } : null;
      }
      const out = base + '.gif';
      const ok = await once(out, async function (tmp) {
        const frames = await lottie.frames(input, STICKER_GIF_SIDE, STICKER_FPS, 3);
        await slot();
        try {
          await execFrames(['-nostdin', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', STICKER_GIF_SIDE + 'x' + STICKER_GIF_SIDE,
            '-r', String(STICKER_FPS), '-i', 'pipe:0', '-vf',
            'split[a][b];[a]palettegen=reserve_transparent=1:max_colors=255:stats_mode=diff[p];' +
            '[b][p]paletteuse=alpha_threshold=128:diff_mode=rectangle', '-gifflags', '-offsetting',
            '-loop', mode === 'once' ? '-1' : '0', '-f', 'gif', tmp], Buffer.concat(frames.frames), 60000);
        } finally {
          release();
        }
      });
      return ok ? { path: out, type: 'image/gif' } : null;
    }
    // webm (video stickers, VP9 with transparency: decoded with libvpx to
    // keep it)
    if (!(await hasFfmpeg())) return null;
    const out = base + (moving ? '.gif' : '.png');
    const fit = 'scale=' + (moving ? STICKER_GIF_SIDE : side) + ':' + (moving ? STICKER_GIF_SIDE : side) +
      ':force_original_aspect_ratio=decrease:flags=lanczos';
    const args = moving
      ? ['-y', '-c:v', 'libvpx-vp9', '-i', input, '-an', '-t', '3', '-vf',
        'fps=' + STICKER_FPS + ',' + fit + ',split[a][b];[a]palettegen=reserve_transparent=1:max_colors=255:stats_mode=diff[p];' +
        '[b][p]paletteuse=alpha_threshold=128:diff_mode=rectangle', '-gifflags', '-offsetting', '-loop', mode === 'once' ? '-1' : '0', '-f', 'gif']
      : ['-y', '-c:v', 'libvpx-vp9', '-i', input, '-an', '-frames:v', '1', '-vf', fit, '-f', 'image2', '-c:v', 'png'];
    const ok = await once(out, async function (tmp) {
      await slot();
      try {
        await exec(ffmpeg, args.concat([tmp]), 60000);
      } finally {
        release();
      }
    });
    return ok ? { path: out, type: moving ? 'image/gif' : 'image/png' } : null;
  }

  // 1.15.0: a location's map (Telegram's map thumbnail, getMapThumbnailFile)
  // with a pin in the middle (our own shape), as PNG; live locations get a
  // round blue dot instead. key: names the place (made safe here).
  async function mapPicture(sessionDir, key, input, live) {
    const format = stickerFormat(input);
    if (format !== 'png' && format !== 'jpeg' && format !== 'webp') return null;
    const safe = String(key).replace(/[^A-Za-z0-9_.-]/g, '_').slice(0, 100);
    const out = path.join(sessionDir, 'converted', safe + (live ? '.live' : '') + '.map.png');
    const ok = await once(out, async function (tmp) {
      const meta = await sharp(input).metadata();
      const w = meta.width || 460, h = meta.height || 300;
      const k = Math.max(1, Math.round(w / 230));
      let svg, pw, ph;
      if (live) {
        pw = ph = 28 * k;
        svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' + pw + '" height="' + ph + '" viewBox="0 0 28 28">' +
          '<circle cx="14" cy="14" r="13" fill="#3a84cf" fill-opacity="0.25"/>' +
          '<circle cx="14" cy="14" r="7.5" fill="#fff"/><circle cx="14" cy="14" r="5.5" fill="#3a84cf"/></svg>';
      } else {
        pw = 26 * k; ph = 36 * k;
        svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' + pw + '" height="' + ph + '" viewBox="0 0 26 36">' +
          '<path d="M13 35 C13 35 2 21 2 13 A11 11 0 0 1 24 13 C24 21 13 35 13 35 Z" fill="#e0453a" stroke="#a52a22" stroke-width="1.2"/>' +
          '<circle cx="13" cy="13" r="4.2" fill="#fff"/></svg>';
      }
      // (A pin's point on the place; a dot's middle.)
      const left = Math.round(w / 2 - pw / 2), top = Math.round(live ? h / 2 - ph / 2 : h / 2 - ph);
      await sharp(input).composite([{ input: Buffer.from(svg), left: Math.max(0, left), top: Math.max(0, top) }]).png().toFile(tmp);
    });
    return ok ? out : null;
  }

  return { KINDS, hasFfmpeg, prepare, waitFor, headersFor, cleanup, processUpload, upload, cleanOutbox, stickerImage, stickerFormat, mapPicture, imagePicture, songWithCover };
}

module.exports = { createMedia };
