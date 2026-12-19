#!/bin/zsh
# Puts a new logo in every place Pier for iPhone and iPad shows it.
#   brand/apply-icon.sh <mark.svg> <icon.svg>
# mark.svg: one white shape on nothing, viewBox 0 0 512 512 (the app colors it itself).
# icon.svg: the full square, 1024 x 1024, no rounded corners (iOS rounds it).
# Needs Google Chrome and python3 with Pillow. PIER_RENDER points at another copy of render.py.
set -euo pipefail
[[ $# == 2 && -f $1 && -f $2 ]] || { print -u2 "Usage: $0 <mark.svg> <icon.svg>"; exit 2 }
mark=${1:A} icon=${2:A} root=${0:A:h:h}
render=${PIER_RENDER:-$root/../tools/render.py}
[[ -f $render ]] || { print -u2 "There is no render.py at $render"; exit 1 }
assets=$root/Harbor/Resources/Assets.xcassets
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

python3 "$render" "$icon" "$work/icon.png" 1024
python3 "$render" "$mark" "$work/mark.png" 1024
python3 - "$work/icon.png" "$mark" "$work/mark.png" "$assets" "$root/docs/images/icon.png" <<'PY'
import re, sys
from PIL import Image, ImageDraw
drawn, mark, shape, assets, readme = sys.argv[1:]

# The app icon: 1024, without transparency (Apple refuses it).
full = Image.open(drawn).convert("RGBA")
if full.getchannel("A").getextrema()[0] < 255: sys.exit("icon.svg leaves part of the square empty; it has to fill it")
full.convert("RGB").save(f"{assets}/AppIcon.appiconset/icon.png", optimize=True)

# The mark inside the app (Home, welcome, profiles). It is a template image, so only its shape counts.
svg = open(mark, encoding="utf-8").read().strip()
head = re.search(r"<svg\b[^>]*>", svg)
if not head or 'viewBox="0 0 512 512"' not in head[0]: sys.exit("mark.svg needs viewBox 0 0 512 512")
# The empty edge around the shape goes, so the app shows the mark as large as the space it gives it.
left, top, right, bottom = Image.open(shape).convert("RGBA").getchannel("A").getbbox()
side = max(right - left, bottom - top) / 2 + 8
x, y = (left + right) / 2 - side, (top + bottom) / 2 - side
box = " ".join(f"{v:g}" for v in (x / 2, y / 2, side, side))
tag = re.sub(r'\s(width|height|role|aria-label|viewBox)="[^"]*"', "", head[0])
tag = tag[:-1] + f' viewBox="{box}"' + ' width="110" height="110" role="img" aria-label="Pier">'
open(f"{assets}/HarborMark.imageset/harbor-mark.svg", "w", encoding="utf-8").write(svg[:head.start()] + tag + svg[head.end():] + "\n")

# The README and AltStore picture: 512, with rounded corners of its own.
big = 2048
mask = Image.new("L", (big, big), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, big - 1, big - 1), radius=round(big * 0.2237), fill=255)
small = full.resize((512, 512), Image.LANCZOS)
# A thin light grey edge, so a white icon does not vanish on a white page.
edge = Image.new("L", (big, big), 0)
ImageDraw.Draw(edge).rounded_rectangle((0, 0, big - 1, big - 1), radius=round(big * 0.2237), outline=255, width=20)
small.paste((208, 212, 219), (0, 0), edge.resize((512, 512), Image.LANCZOS))
small.putalpha(mask.resize((512, 512), Image.LANCZOS))
small.save(readme, optimize=True)
PY
print "Logo set: app icon, the mark in the app, README and AltStore picture."
