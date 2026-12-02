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
const path = require('node:path');
const { spawn } = require('node:child_process');

const MAX_JOBS = 2;
const GIF_FRAMES = 150;
const JOB_TIMEOUT_MS = 10 * 60 * 1000;
const CONVERTED_DAYS = 3;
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
  function exec(program, args, timeoutMs) {
    return new Promise(function (resolve, reject) {
      let out = '';
      let errTail = '';
      let child;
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

  async function hasFfmpeg() {
    if (available === null || (!available && Date.now() - checkedAt > 60000)) {
      const before = available;
      checkedAt = Date.now();
      available = await exec(ffmpeg, ['-version'], 10000).then(function () { return true; }, function () { return false; });
      if (!available && before === null) console.error('[media] ffmpeg not found (' + ffmpeg + '): voice messages, GIFs and some videos can\'t be converted. Install it or set FFMPEG.');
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
    if (kind === 'audio') return !PLAYABLE_AUDIO.test(String(mime || '').toLowerCase());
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
      return { error: 'This can\'t be played here: the server can\'t convert it (ffmpeg isn\'t installed).' };
    }
    if (failed.has(output)) {
      failed.delete(output);
      return { error: 'This file couldn\'t be converted for this phone.' };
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
      return { type: converted || !PLAYABLE_AUDIO.test(String(mime || '').toLowerCase()) ? 'audio/mp4' : String(mime).toLowerCase() };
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

  return { KINDS, hasFfmpeg, prepare, waitFor, headersFor, cleanup };
}

module.exports = { createMedia };
