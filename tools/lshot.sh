#!/bin/sh
# Landscape screenshot (2160 x 1620) of the tablet: tools/lshot.sh out.png [maxwidth]
OUT=${1:-shot.png}
"$(dirname "$0")/shot.sh" "$OUT.raw.png" >/dev/null && python -c "
import sys
from PIL import Image
im = Image.open(sys.argv[1]).rotate(90, expand=True)
w = int(sys.argv[3])
if w < im.width: im = im.resize((w, int(im.height * w / im.width)))
im.save(sys.argv[2])" "$OUT.raw.png" "$OUT" "${2:-2160}" && rm -f "$OUT.raw.png" && echo "$OUT"
