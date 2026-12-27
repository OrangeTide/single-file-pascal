#!/bin/sh
# gen.sh : generate the PNG test corpus from the committed PNM sources.
# SPDX-License-Identifier: Unlicense OR CC0-1.0
#
# Encoders (ImageMagick convert, netpbm pnmtopng) only tag and compress; they do
# not alter sample values. The committed PNM files stay the ground truth that the
# test program checks the decoder against.

set -e
cd "$(dirname "$0")/data"

CONVERT="${CONVERT:-convert}"

# 8-bit, one per colour type.
$CONVERT gray.pgm -depth 8 -define png:color-type=0 gray8.png
$CONVERT rgb.ppm  -depth 8 -define png:color-type=2 rgb8.png
$CONVERT rgb.ppm  -type Palette PNG8:pal8.png

# Truecolour with alpha (colour type 6), alpha taken from alpha.pgm.
$CONVERT rgb.ppm alpha.pgm -alpha off -compose CopyOpacity -composite \
  -define png:color-type=6 rgba8.png

# Palette with a tRNS transparency chunk (colour type 3 + tRNS), as some icon
# exporters emit. Decodes to RGBA. The PNG8 coder stores binary transparency,
# so this uses a 0/255 alpha mask (atrns.pgm) that it preserves exactly.
$CONVERT rgb.ppm atrns.pgm -alpha off -compose CopyOpacity -composite \
  PNG8:paltrns.png

# Colour-key transparency (tRNS) for truecolour and greyscale.
# Truecolour: convert emits colour type 2 plus tRNS directly, marking pure
# black (the pixel at row 1, column 0 of rgb.ppm) transparent.
$CONVERT rgb.ppm -transparent 'rgb(0,0,0)' -define png:color-type=2 ct2trns.png

# Greyscale: convert will not emit a grey colour-key, so inject a tRNS chunk
# (grey level 85 transparent) into a plain type-0 PNG. A PNG chunk CRC is the
# standard CRC-32, which gzip also computes, so take it from a gzip trailer
# (stored little-endian there, emitted big-endian here). Escapes are octal so
# that a POSIX printf (dash) handles them, since \x is a bash extension.
$CONVERT gray.pgm -depth 8 -define png:color-type=0 gtmp.png
trns_crc_be() {
  printf "$1" | gzip -c | tail -c8 | head -c4 | od -An -tu1 \
    | awk '{printf "\\%03o\\%03o\\%03o\\%03o", $4, $3, $2, $1}'
}
gdata='\164\122\116\123\000\125'   # "tRNS" + grey level 85
gcrc="$(trns_crc_be "$gdata")"
gins=$(( $(grep -abo IDAT gtmp.png | head -1 | cut -d: -f1) - 4 ))
head -c "$gins" gtmp.png > gtrns.png
printf '\000\000\000\002'"$gdata$gcrc" >> gtrns.png
tail -c +$((gins + 1)) gtmp.png >> gtrns.png
rm -f gtmp.png

# Sub-8-bit greyscale (bit depths 1, 2, 4).
$CONVERT gray1.pgm -depth 1 gray1.png
$CONVERT gray2.pgm -depth 2 gray2.png
$CONVERT gray4.pgm -depth 4 gray4.png

# 16-bit greyscale and truecolour.
$CONVERT gray16.pgm -depth 16 -define png:color-type=0 gray16.png
$CONVERT rgb16.ppm  -depth 16 -define png:color-type=2 rgb16.png

# Adam7 interlacing.
$CONVERT rgb.ppm -depth 8 -define png:color-type=2 -interlace PNG interlaced.png

# A stored (uncompressed) zlib stream, to exercise the stored-block path.
$CONVERT rgb.ppm -depth 8 -define png:color-type=2 \
  -define png:compression-level=0 stored.png

# One file per scanline filter (0 none, 1 sub, 2 up, 3 average, 4 paeth).
for f in 0 1 2 3 4; do
  $CONVERT rgb.ppm -depth 8 -define png:color-type=2 \
    -define png:compression-filter="$f" "filt$f.png"
done

# A second encoder, for output that does not come from convert.
if command -v pnmtopng >/dev/null 2>&1; then
  pnmtopng rgb.ppm  > pnm_rgb8.png  2>/dev/null
  pnmtopng gray.pgm > pnm_gray8.png 2>/dev/null
fi

echo "generated $(ls *.png | wc -l) PNG files in $(pwd)"

# ---- GIF corpus (for pgif) ----
#
# GIF stores at most 256 palette colours with no loss, so each source here has
# few enough colours that convert reproduces its samples exactly. The PNM files
# stay the ground truth the test program checks against.

# Basic colour and greyscale, both GIF89a.
$CONVERT rgb.ppm  rgb.gif
$CONVERT gray.pgm gray.gif

# The same colour image interlaced, to exercise the four-pass row order. The
# test decodes both and checks that they match.
$CONVERT big.ppm              big.gif
$CONVERT big.ppm -interlace GIF bigi.gif

# A transparent colour: pure blue (the pixel at row 0, column 2 of rgb.ppm) is
# marked transparent, so the decoder must report an alpha channel.
$CONVERT rgb.ppm -transparent 'rgb(0,0,255)' trans.gif

# A three-frame animation with a known delay and loop count. Frame order is
# rgb, gray, rgb; the test checks the composited frames and the metadata.
$CONVERT -delay 7 -loop 2 rgb.ppm gray.pgm rgb.ppm anim.gif

# A GIF87a copy of rgb.gif: flip the version byte '9' to '7' in place. The
# decoder must accept both versions.
cp rgb.gif rgb87.gif
printf '7' | dd of=rgb87.gif bs=1 seek=4 count=1 conv=notrunc 2>/dev/null

echo "generated $(ls *.gif | wc -l) GIF files in $(pwd)"
