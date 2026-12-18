#!/bin/sh
# Screenshot of the whole tablet screen through rm-shot (xovi). Usage: tools/shot.sh [out.png]
OUT=${1:-shot.png}
ssh rmpp "rm -f /tmp/rm-shot.png
echo '>etakeScreenshot:/tmp/rm-shot.png,0' > /run/xovi-mb
timeout 10 cat /run/xovi-mb-out >/dev/null
i=0; while [ ! -s /tmp/rm-shot.png ] && [ \$i -lt 20 ]; do sleep 0.5; i=\$((i+1)); done
test -s /tmp/rm-shot.png" && scp -q rmpp:/tmp/rm-shot.png "$OUT" && echo "$OUT"
