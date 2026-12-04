#!/bin/bash
# Installs (or updates) Retrogram on an Ubuntu/Debian VPS:
#   - Node.js, ffmpeg, git and certbot
#   - a "retrogram" system user, the code in /opt/retrogram
#   - a Let's Encrypt RSA certificate for your domain, renewed while
#     Retrogram keeps running (it answers the check on port 80 itself)
#   - a systemd service serving HTTPS on 443 (80 redirects to it)
#
# Point your domain's DNS A record at this server first, then run as root:
#   sudo DOMAIN=retrogram.example.org EMAIL=you@example.org bash deploy/install.sh
# The first run creates /opt/retrogram/.env and stops: put your TG_API_ID
# and TG_API_HASH there (from my.telegram.org) and run it again.
# Running it again later updates the code and restarts the service.
set -euo pipefail

DOMAIN="${DOMAIN:?Set DOMAIN, e.g. DOMAIN=retrogram.example.org}"
EMAIL="${EMAIL:?Set EMAIL, where Lets Encrypt sends expiry warnings}"
REPO="${REPO:-https://github.com/Oleh325/retrogram.git}"
DIR="${DIR:-/opt/retrogram}"
NODE_MAJOR="${NODE_MAJOR:-26}"

# Opens ports 80 and 443 in the server's own firewall (ufw, or Oracle's
# iptables rules).
open_ports() {
  if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
    ufw allow 80/tcp >/dev/null
    ufw allow 443/tcp >/dev/null
  fi
  # Oracle Cloud's Ubuntu images block everything but SSH in iptables
  # (saved in /etc/iptables/rules.v4): let 80 and 443 in, and keep that.
  if [ -f /etc/iptables/rules.v4 ] && command -v iptables >/dev/null; then
    for port in 80 443; do
      iptables -C INPUT -p tcp --dport "$port" -m state --state NEW -j ACCEPT 2>/dev/null ||
        iptables -I INPUT 1 -p tcp --dport "$port" -m state --state NEW -j ACCEPT
    done
    if command -v netfilter-persistent >/dev/null; then
      netfilter-persistent save >/dev/null
    else
      iptables-save > /etc/iptables/rules.v4
    fi
  fi
}

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root (sudo)." >&2
  exit 1
fi

# A small server (e.g. Oracle's free 1 GB micro VM): add swap, and fewer
# people at once / smaller video uploads in .env (set below).
MEM_MB=$(awk '/MemTotal/ {print int($2 / 1024)}' /proc/meminfo)
SMALL=0
[ "$MEM_MB" -lt 2000 ] && SMALL=1

echo "== Packages"
apt-get update -q
apt-get install -y -q ca-certificates curl git ffmpeg certbot iptables

if [ "$SMALL" = 1 ] && ! swapon --show | grep -q /swapfile; then
  echo "== Swap (${MEM_MB} MB RAM: adding 2 GB swap)"
  if [ ! -f /swapfile ]; then
    fallocate -l 2G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
  fi
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  sysctl -q vm.swappiness=10
  echo 'vm.swappiness=10' > /etc/sysctl.d/99-retrogram.conf
fi
if ! command -v node >/dev/null || ! node -v | grep -q "^v${NODE_MAJOR}\."; then
  curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash -
  apt-get install -y -q nodejs
fi
echo "node $(node -v), $(ffmpeg -version | head -1)"

echo "== User and code"
id retrogram >/dev/null 2>&1 || useradd --system --home-dir "$DIR" --shell /usr/sbin/nologin retrogram
if [ -d "$DIR/.git" ]; then
  # The code belongs to the retrogram user; root pulls it (git refuses a
  # repository owned by someone else unless it's marked safe).
  git config --global --get-all safe.directory | grep -qx "$DIR" || git config --global --add safe.directory "$DIR"
  git -C "$DIR" pull --ff-only
else
  git clone "$REPO" "$DIR"
fi
install -d -m 700 -o retrogram -g retrogram "$DIR/data"
install -d -m 755 -o retrogram -g retrogram "$DIR/data/acme"
chown -R retrogram:retrogram "$DIR"
sudo -u retrogram -H bash -c "cd '$DIR' && npm ci --omit=dev --no-audit --no-fund"
chmod 755 "$DIR/deploy/certbot-deploy-hook.sh"

echo "== Settings (.env)"
if [ ! -f "$DIR/.env" ]; then
  sed -e "s/^PORT=.*/PORT=443/" -e "s/^HTTP_PORT=.*/HTTP_PORT=80/" \
      -e "s/^TLS_HOST=.*/TLS_HOST=$DOMAIN/" \
      -e "s|^#TLS_CERT=.*|TLS_CERT=data/le/fullchain.pem|" -e "s|^#TLS_KEY=.*|TLS_KEY=data/le/privkey.pem|" \
      "$DIR/.env.example" > "$DIR/.env"
  if [ "$SMALL" = 1 ]; then
    # Little RAM and CPU: fewer Telegram clients at once, smaller videos
    # to compress.
    sed -i -e "s/^#MAX_ACTIVE=.*/MAX_ACTIVE=8/" -e "s/^#SEND_VIDEO_MAX_MB=.*/SEND_VIDEO_MAX_MB=300/" "$DIR/.env"
  fi
  chown retrogram:retrogram "$DIR/.env"
  chmod 600 "$DIR/.env"
fi
if ! grep -q "^TG_API_ID=[0-9]" "$DIR/.env" || ! grep -q "^TG_API_HASH=." "$DIR/.env"; then
  echo
  echo "Now put your TG_API_ID and TG_API_HASH (my.telegram.org -> API development tools)"
  echo "into $DIR/.env, then run this script again."
  exit 0
fi

echo "== Firewall"
open_ports

echo "== Certificate"
if [ ! -f "$DIR/data/le/fullchain.pem" ]; then
  # First time: certbot answers the check itself, so port 80 must be free.
  systemctl stop retrogram 2>/dev/null || true
  certbot certonly --standalone --non-interactive --agree-tos -m "$EMAIL" \
    --key-type rsa --rsa-key-size 2048 -d "$DOMAIN" \
    --deploy-hook "$DIR/deploy/certbot-deploy-hook.sh"
fi

echo "== Service"
install -m 644 "$DIR/deploy/retrogram.service" /etc/systemd/system/retrogram.service
sed -i "s|/opt/retrogram|$DIR|g" /etc/systemd/system/retrogram.service
systemctl daemon-reload
systemctl enable retrogram >/dev/null
systemctl restart retrogram
sleep 2
systemctl --no-pager --lines=5 status retrogram || true

echo "== Renewal while running"
# From now on renewals use Retrogram's own port 80 (data/acme), so it never
# has to stop. (certbot checks this right away with a dry run.)
if certbot --help all 2>/dev/null | grep -q "reconfigure"; then
  certbot reconfigure --cert-name "$DOMAIN" --webroot -w "$DIR/data/acme" \
    --deploy-hook "$DIR/deploy/certbot-deploy-hook.sh" --non-interactive
else
  # Older certbot (Ubuntu 22.04) has no "reconfigure": edit the renewal
  # settings directly, then check them with a dry run.
  CONF="/etc/letsencrypt/renewal/$DOMAIN.conf"
  sed -i -e "s/^authenticator = .*/authenticator = webroot/" "$CONF"
  grep -q "^webroot_path" "$CONF" || sed -i "/^\[renewalparams\]/a webroot_path = $DIR/data/acme," "$CONF"
  grep -q "^\[\[webroot_map\]\]" "$CONF" || printf '[[webroot_map]]\n%s = %s\n' "$DOMAIN" "$DIR/data/acme" >> "$CONF"
  grep -q "^renew_hook\|^deploy_hook" "$CONF" || sed -i "/^\[renewalparams\]/a renew_hook = $DIR/deploy/certbot-deploy-hook.sh" "$CONF"
  certbot renew --cert-name "$DOMAIN" --dry-run --non-interactive ||
    echo "Note: the renewal dry run failed; check $CONF (renewals may need port 80 free)."
fi

echo
echo "Done: https://$DOMAIN/"
echo "Logs: journalctl -u retrogram -f"
