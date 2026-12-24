'use strict';

// 1.21.2: decodes one HEIC / HEIF picture (an iPhone's photo sent as a
// file) off the main thread: libheif as WebAssembly (heic-decode) takes
// a couple of seconds for 12 MP, which would stall every session.
// workerData: the file's bytes; posts { width, height, data } (RGBA) or
// { error }.
const { parentPort, workerData } = require('node:worker_threads');
const decode = require('heic-decode');

decode({ buffer: Buffer.from(workerData) }).then(function (img) {
  const data = Buffer.from(img.data.buffer, img.data.byteOffset, img.data.byteLength);
  parentPort.postMessage({ width: img.width, height: img.height, data: data }, [data.buffer]);
}, function (err) {
  parentPort.postMessage({ error: String((err && err.message) || err) });
});
