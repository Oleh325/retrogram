'use strict';

// The app version, from package.json. Versioning is X.Y.Z:
// X = major release, Y = new feature release, Z = bugfixes and improvements.
const { version } = require('../package.json');

module.exports = { VERSION: version };
