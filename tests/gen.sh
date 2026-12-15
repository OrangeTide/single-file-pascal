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
