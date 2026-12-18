#!/bin/sh
# Installs Paper Desk on the reMarkable Paper Pro, from the PC (Git Bash).
# Run it with the tablet plugged in by USB, after pc/install.ps1.
#
#   tools/install-tablet.sh
#
# What it does (each step is skipped when already done):
#   1. checks SSH to the tablet ($RMPP_HOST, default: the ssh alias "rmpp")
#   2. installs xovi + AppLoad if missing (pinned versions below)
#   3. builds and copies the app (tools/deploy.sh)
#   4. writes the tablet's config: PC token + routes (USB, Tailscale)
#   5. installs the "press power 3 times to start xovi" watcher
#
# It never runs `umount -R /etc` (that kills SSH on the Paper Pro): files that
# must survive a reboot are written through a bind mount of / instead.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOST=${RMPP_HOST:-rmpp}
PATH="$HOME/tools/go/bin:$PATH"
XOVI_URL=https://github.com/asivery/rm-xovi-extensions/releases/download/pre-v20-08092026/xovi-aarch64.tar.gz
APPLOAD_URL=https://github.com/asivery/rm-appload/releases/download/v0.6.0/appload-aarch64.tar.gz
step() { printf '\n== %s\n' "$*"; }
die() { printf 'ERREUR : %s\n' "$*" >&2; exit 1; }

step "1/5 Connexion à la tablette ($HOST)"
ssh -o ConnectTimeout=8 "$HOST" 'grep IMG_VERSION /etc/os-release' || die "SSH impossible. Voir README, étape « Accès SSH »."
command -v go >/dev/null || die "Go est introuvable : winget install GoLang.Go, puis rouvrez le terminal."
command -v node >/dev/null || die "Node.js est introuvable : lancez d'abord pc/install.ps1."

step "2/5 xovi + AppLoad"
if ssh "$HOST" 'test -f /home/root/xovi/extensions.d/appload.so'; then
  echo "déjà installés"
else
  TMP=$(mktemp -d)
  curl -fsSL -o "$TMP/xovi.tar.gz" "$XOVI_URL"
  curl -fsSL -o "$TMP/appload.tar.gz" "$APPLOAD_URL"
  scp -q "$TMP/xovi.tar.gz" "$TMP/appload.tar.gz" "$HOST:/tmp/"
  rm -rf "$TMP"
  ssh "$HOST" 'set -e; cd /home/root; tar -xzf /tmp/xovi.tar.gz
    mkdir -p /tmp/al && tar -xzf /tmp/appload.tar.gz -C /tmp/al
    cp -f /tmp/al/appload.so xovi/extensions.d/
    mkdir -p xovi/exthome/appload && cp -rf /tmp/al/shims xovi/exthome/appload/
    [ -f xovi/inactive-extensions/xovi-message-broker.so ] && mv -f xovi/inactive-extensions/xovi-message-broker.so xovi/extensions.d/ || true
    rm -rf /tmp/al /tmp/xovi.tar.gz /tmp/appload.tar.gz'
  echo "Construction de la table de ressources de xovi (1 à 3 minutes, l'écran clignote)…"
  ssh "$HOST" 'echo | timeout 300 /home/root/xovi/rebuild_hashtable 2>&1 | tail -3'
fi

step "3/5 Application Paper Desk"
"$ROOT/tools/deploy.sh"

step "4/5 Configuration (jeton du PC, routes USB et Tailscale)"
TOKEN=$(node "$ROOT/pc/bin/paper.js" token)
[ -n "$TOKEN" ] || die "jeton introuvable : le service du PC est-il installé (pc/install.ps1) ?"
TSIP=$(tailscale ip -4 2>/dev/null | head -1 || true)
PCNAME=$(hostname)
ROUTES='{"name":"usb","addr":"10.11.99.2:8765"}'
if [ -n "$TSIP" ]; then
  ROUTES="$ROUTES,{\"name\":\"tailscale\",\"addr\":\"$TSIP:8765\",\"socks\":\"127.0.0.1:1055\"}"
  echo "Tailscale du PC : $TSIP"
else
  echo "ATTENTION : Tailscale n'est pas démarré sur le PC. Seule la route USB est configurée ;"
  echo "relancez ce script une fois Tailscale actif pour ajouter l'accès à distance."
fi
# Sent on stdin so the token never appears in a command line.
printf '{"name":"%s","token":"%s","routes":[%s]}\n' "$PCNAME" "$TOKEN" "$ROUTES" |
  ssh "$HOST" 'mkdir -p /home/root/.config/paperdesk && umask 077 && cat > /home/root/.config/paperdesk/config.json'

step "5/5 Triple appui sur le bouton power = démarrer xovi (après un redémarrage)"
(cd "$ROOT/tablet/tripletap" && GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o watch .)
ssh "$HOST" 'mkdir -p /home/root/paperdesk-tripletap'
scp -q "$ROOT/tablet/tripletap/watch" "$HOST:/home/root/paperdesk-tripletap/watch"
scp -q "$ROOT/tablet/tripletap/paperdesk-tripletap.service" "$HOST:/tmp/paperdesk-tripletap.service"
ssh "$HOST" 'set -e; chmod +x /home/root/paperdesk-tripletap/watch
  if ! cmp -s /tmp/paperdesk-tripletap.service /etc/systemd/system/paperdesk-tripletap.service; then
    B=$(mktemp -d)
    mount -o remount,rw /
    mount --bind / "$B"
    cp /tmp/paperdesk-tripletap.service "$B/etc/systemd/system/"
    mkdir -p "$B/etc/systemd/system/multi-user.target.wants"
    ln -sf ../paperdesk-tripletap.service "$B/etc/systemd/system/multi-user.target.wants/paperdesk-tripletap.service"
    umount "$B"; rmdir "$B"
    mount -o remount,ro / || true
  fi
  rm -f /tmp/paperdesk-tripletap.service
  systemctl daemon-reload
  systemctl restart paperdesk-tripletap'
# Make sure SSH still works (it is what would break if /etc were touched).
ssh -o ControlMaster=no -o ConnectTimeout=8 "$HOST" true || die "SSH ne répond plus : NE PAS redémarrer la tablette, voir README « Dépannage »."

cat <<'EOF'

Installation terminée.
  - Démarrez xovi : appuyez 3 fois sur le bouton power (ou : ssh rmpp /home/root/xovi/start)
  - Puis sur la tablette : menu > AppLoad > Paper Desk
EOF
