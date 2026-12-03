#!/bin/sh
# Certbot deploy hook: copies a new Let's Encrypt certificate where
# Retrogram reads it (data/le/, readable only by the retrogram user).
# Retrogram notices the new file and reloads it without a restart.
# Set up by deploy/install.sh; certbot runs it after each renewal.
set -eu
DIR="${RETROGRAM_DIR:-/opt/retrogram}"
LIVE="${RENEWED_LINEAGE:?certbot sets RENEWED_LINEAGE}"
install -d -m 700 -o retrogram -g retrogram "$DIR/data/le"
install -m 600 -o retrogram -g retrogram "$LIVE/privkey.pem" "$DIR/data/le/privkey.pem"
install -m 644 -o retrogram -g retrogram "$LIVE/fullchain.pem" "$DIR/data/le/fullchain.pem"
