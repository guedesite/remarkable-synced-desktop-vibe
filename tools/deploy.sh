#!/bin/sh
# Build Paper Desk and copy it to the tablet over SSH.
#   tools/deploy.sh          backend (Go) + interface
#   tools/deploy.sh ui       interface (QML) only: a few seconds
# Tablet address: $RMPP_HOST (default: the ssh alias "rmpp").
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP=/home/root/xovi/exthome/appload/paperdesk
HOST=${RMPP_HOST:-rmpp}
PATH="$HOME/tools/go/bin:$PATH"
cd "$ROOT/tablet"
if [ "$1" != "ui" ]; then
  command -v go >/dev/null || { echo "Go est introuvable (winget install GoLang.Go)"; exit 1; }
  (cd backend && GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o ../app/backend/entry .)
  # resources.rcc (the small loader) is committed; rebuild it only if PySide6 is there.
  RCC="$(python -c 'import PySide6,os;print(os.path.dirname(PySide6.__file__))' 2>/dev/null || true)/rcc.exe"
  if [ -x "$RCC" ]; then (cd app && "$RCC" --binary --no-compress -o resources.rcc resources.qrc); fi
fi
cd app
[ -f backend/entry ] || { echo "backend/entry manquant : lancez d'abord tools/deploy.sh sans argument"; exit 1; }
tar -cf - manifest.json icon.png resources.rcc ui backend/entry | ssh "$HOST" "mkdir -p $APP && cd $APP && tar -xf - && chown -R root:root $APP && chmod +x backend/entry"
echo "Paper Desk copié sur $HOST:$APP"
