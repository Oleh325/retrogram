'use strict';

// Makes a private CA and a server certificate in data/certs/ using the
// system `openssl` command.
//
//   npm run certs                  # host from TLS_HOST in .env
//   npm run certs -- 192.168.1.20  # or pass it as an argument
//
// The CA is created once and reused, so the phones keep trusting it when the
// server certificate is reissued (new IP, expiry). Delete data/certs/ca.*
// to start a new CA; every phone then needs the new one installed.
//
// RSA keys only: iOS 3/4 can't verify ECDSA. The host goes in both the CN and
// the subjectAltName, because old iOS may read only the CN.

const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const { execFileSync } = require('node:child_process');
const { dataDir } = require('../src/config');

const host = (process.argv[2] || process.env.TLS_HOST || '').trim();
if (!host) {
  console.error('Set TLS_HOST in .env or run: npm run certs -- <lan-ip-or-hostname>');
  process.exit(1);
}
if (!/^[A-Za-z0-9.:-]+$/.test(host)) {
  console.error('TLS_HOST must be an IP address or hostname, got: ' + host);
  process.exit(1);
}

const dir = path.join(dataDir, 'certs');
fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
const f = function (name) { return path.join(dir, name); };

function openssl(args) {
  execFileSync('openssl', args, { stdio: ['ignore', 'ignore', 'inherit'] });
}

if (!fs.existsSync(f('ca.key')) || !fs.existsSync(f('ca.crt'))) {
  console.log('Creating CA...');
  fs.writeFileSync(f('ca.ext'), [
    'basicConstraints=critical,CA:TRUE',
    'keyUsage=critical,keyCertSign,cRLSign',
    'subjectKeyIdentifier=hash'
  ].join('\n') + '\n');
  openssl(['genrsa', '-out', f('ca.key'), '2048']);
  openssl(['req', '-new', '-key', f('ca.key'), '-subj', '/CN=Retrogram Local CA/O=Retrogram',
    '-out', f('ca.csr')]);
  openssl(['x509', '-req', '-in', f('ca.csr'), '-signkey', f('ca.key'), '-sha256', '-days', '3650',
    '-extfile', f('ca.ext'), '-out', f('ca.crt')]);
  fs.unlinkSync(f('ca.csr'));
  fs.unlinkSync(f('ca.ext'));
} else {
  console.log('Reusing existing CA.');
}
openssl(['x509', '-in', f('ca.crt'), '-outform', 'der', '-out', f('ca.der')]);

console.log('Creating server certificate for ' + host + '...');
const sans = [net.isIP(host) ? 'IP:' + host : 'DNS:' + host, 'DNS:localhost', 'IP:127.0.0.1'];
fs.writeFileSync(f('server.ext'), [
  'basicConstraints=CA:FALSE',
  'keyUsage=critical,digitalSignature,keyEncipherment',
  'extendedKeyUsage=serverAuth',
  'subjectAltName=' + Array.from(new Set(sans)).join(',')
].join('\n') + '\n');
openssl(['genrsa', '-out', f('server.key'), '2048']);
openssl(['req', '-new', '-key', f('server.key'), '-subj', '/CN=' + host, '-out', f('server.csr')]);
// 825 days: the longest that current macOS/iOS accept, handy for desktop testing.
openssl(['x509', '-req', '-in', f('server.csr'), '-CA', f('ca.crt'), '-CAkey', f('ca.key'),
  '-CAcreateserial', '-sha256', '-days', '825', '-extfile', f('server.ext'), '-out', f('server.crt')]);
fs.unlinkSync(f('server.csr'));
fs.unlinkSync(f('server.ext'));

for (const name of ['ca.key', 'server.key']) fs.chmodSync(f(name), 0o600);

console.log('Done. Files are in ' + dir);
console.log('On each phone: open http://' + host + ':' + (process.env.HTTP_PORT || 8080) + '/ and tap "Install certificate".');
