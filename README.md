# ppng

A single file PNG loader for Free Pascal, with an interface inspired by
[`stb_image.h`](https://github.com/nothings/stb). It exists for the same reason:
to let a game, demo, or tool add PNG support by dropping one source file into the
build, with no external library to link.

The whole loader is the unit `ppng.pas`. Add it to your `uses` clause and call
one function. Decoded pixels come back as a flat byte buffer you can hand
straight to OpenGL, a blitter, or a texture upload.

## Status

Decoder for the PNG baseline: color types greyscale, greyscale+alpha,
truecolor, truecolor+alpha, and palette; bit depths 1, 2, 4, 8, and 16; all five
scanline filters; and Adam7 interlacing. Pixels come back 8 bits per channel by
default, or 16 bits per channel through the `PpngLoad16` entry points. Optional
switches flip the image vertically and premultiply colour by alpha. The loader
does not write PNG files and does not decode APNG animation.

## API

The unit exposes a small, flat API. There are no classes and no exceptions: a
call either returns a pixel buffer, or returns `nil` and leaves a reason string
you can read.

```pascal
uses ppng;

function PpngLoad(const fileName: String;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PByte;

function PpngLoadFromMemory(data: PByte; len: LongInt;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PByte;

function PpngLoad16(const fileName: String;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PWord;

function PpngLoadFromMemory16(data: PByte; len: LongInt;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PWord;

function PpngInfo(const fileName: String;
  out width, height, channels: LongInt): Boolean;

function PpngInfoFromMemory(data: PByte; len: LongInt;
  out width, height, channels: LongInt): Boolean;

procedure PpngSetLimits(maxWidth, maxHeight, maxPixels: LongInt);

procedure PpngSetFlipVertically(flip: Boolean);
procedure PpngSetPremultiplyAlpha(premultiply: Boolean);

procedure PpngFree(pixels: PByte);
procedure PpngFree16(pixels: PWord);

function PpngFailureReason: String;
```

### Loading pixels

`PpngLoad` reads a PNG file from disk. `PpngLoadFromMemory` reads a PNG that is
already in memory, for example from an archive or an embedded resource; `data`
points at the first byte of the PNG signature and `len` is the length of the
whole file.

On success both return a pointer to `width * height * N` bytes, where `N` is the
channel count of the returned buffer (see `desiredChannels` below). Pixels are
stored row by row from the top of the image down, and within a row from left to
right. Channels are interleaved: for an RGBA buffer the bytes run R, G, B, A, R,
G, B, A, and so on. There is no row padding.

Both functions set three `out` parameters:

- `width`, `height`: the image size in pixels.
- `channels`: the channel count the file holds natively, before any conversion.
  Greyscale is 1, greyscale+alpha is 2, truecolor is 3, truecolor+alpha is 4,
  and palette is 3. A `tRNS` transparency chunk adds an alpha channel, so a
  greyscale image with `tRNS` reports 2 and a truecolor or palette image with
  `tRNS` reports 4. For greyscale and truecolor the chunk gives a single
  colour-key: pixels that match it exactly come back with alpha 0, all others
  with alpha 255.

On failure both return `nil`, leave the `out` parameters untouched, and set a
message you can retrieve with `PpngFailureReason`.

### Choosing the channel count

`desiredChannels` forces the shape of the returned buffer, which is often more
convenient than taking whatever the file happens to hold:

| value | returned buffer                 |
|-------|---------------------------------|
| 0     | the file's native channels      |
| 1     | grey                            |
| 2     | grey, alpha                     |
| 3     | red, green, blue                |
| 4     | red, green, blue, alpha         |

When you pass a non-zero value the buffer always has that many channels no
matter what the file holds. Alpha that the file does not carry is filled with
255 (opaque). Colour collapsed to grey uses the Rec. 601 luma weights. The
`channels` out parameter still reports the file's native count, so you can tell
what was actually in the file even when you asked for a fixed shape.

A texture upload path that always wants RGBA is the common case:

```pascal
var
  pixels: PByte;
  w, h, n: LongInt;
begin
  pixels := PpngLoad('sprite.png', w, h, n, 4);
  if pixels = nil then begin
    WriteLn(StdErr, 'load failed: ', PpngFailureReason);
    Halt(1);
  end;
  { pixels now holds w*h*4 bytes of RGBA }
  UploadTexture(pixels, w, h);
  PpngFree(pixels);
end;
```

### 16 bits per channel

`PpngLoad16` and `PpngLoadFromMemory16` are the same as the 8-bit loaders but
return a `PWord` buffer of `width * height * channels` 16-bit samples in host
byte order, so a 16-bit PNG keeps its full precision. `desiredChannels` works
exactly as above. Samples narrower than 16 bits are expanded to the full range:
an 8-bit sample becomes `(v shl 8) or v`, so 255 maps to 65535, not 65280, and
palette entries expand the same way. Alpha the file does not carry is filled with
65535. Free the result with `PpngFree16`.

```pascal
var
  pixels: PWord;
  w, h, n: LongInt;
begin
  pixels := PpngLoad16('height.png', w, h, n, 1);  { 16-bit greyscale }
  if pixels = nil then Halt(1);
  { pixels holds w*h Word samples }
  PpngFree16(pixels);
end;
```

### Flipping and premultiplying

Two per-thread switches change how later loads produce their pixels. Both are
off by default, apply to the 8-bit and 16-bit loaders alike, and do not affect
`PpngInfo`.

```pascal
PpngSetFlipVertically(True);    { first output row is the bottom of the image }
PpngSetPremultiplyAlpha(True);  { colour channels scaled by alpha }
```

`PpngSetFlipVertically` reverses the row order, so the first row of the returned
buffer is the bottom row of the image. This suits APIs such as OpenGL whose
textures start at the bottom-left corner.

`PpngSetPremultiplyAlpha` multiplies each colour channel by that pixel's alpha,
rounding to nearest, when the returned buffer has an alpha channel (2 or 4
channels). The alpha channel itself is left unchanged. Output with no alpha (1
or 3 channels) is untouched. Premultiplied alpha is what a "source over"
compositing pass expects, so this saves a per-pixel multiply at blend time.

A switch stays set until you change it, so turn one off again when you no longer
want it. Because the state is per thread, a thread that never calls these keeps
the default behaviour.

### Querying size without decoding

`PpngInfo` and `PpngInfoFromMemory` read only the header and report `width`,
`height`, and native `channels` without decoding the image data. They return
`True` on success and `False` on failure. Use them to size a layout or reject an
oversized image before paying for a full decode.

### Limiting untrusted input

A PNG header can claim any dimensions, so a small malicious file can ask the
decoder to allocate a very large buffer. When you decode input you do not
control, set a ceiling first:

```pascal
PpngSetLimits(8192, 8192, 8192 * 8192);  { max width, height, and pixels }
```

An image that exceeds any non-zero limit fails before the decoder allocates its
pixel buffers, so an oversized claim cannot force a large allocation.
`PpngFailureReason` then names which limit was hit. A value of 0, the default,
means no limit for that field, so without a call to `PpngSetLimits` behaviour is
unchanged. The limits are per thread, and they do not affect `PpngInfo`: you can
still read the dimensions of an image that loading would reject.

### Freeing the buffer

Pass any buffer you got from `PpngLoad` or `PpngLoadFromMemory` to `PpngFree`
when you are done with it. Do not free it with `FreeMem` yourself: the pairing is
part of the contract so the library stays free to change how it allocates.
Passing `nil` to `PpngFree` is allowed and does nothing.

### Failure reasons

`PpngFailureReason` returns a short message describing the most recent failure,
such as `not a PNG file` or `IDAT: bad zlib checksum`. The reason is stored per
thread, so a failure on one thread does not clobber the message another thread is
about to read. The string is only meaningful right after a call returned `nil` or
`False`.

## Vendoring

The loader is one file with no dependency beyond the Free Pascal RTL (it uses
only `SysUtils`), so vendoring is a copy:

1. Copy `ppng.pas` into your project's source tree, for example into a `third/`
   or `vendor/` directory.
2. Put that directory on the compiler's unit search path. With a direct `fpc`
   call that is `-Fuvendor`; in a Lazarus project add it under "Other unit
   files". If `ppng.pas` sits next to the program's main file, nothing is
   needed.
3. Add `ppng` to a `uses` clause and call `PpngLoad`.

The unit carries its own `{$mode objfpc}{$H+}` directive, so it compiles the
same way whatever mode your program uses. It was developed and tested against
FPC 3.2.2 and expects a 32-bit or 64-bit target. There is nothing to configure
and no build step for the loader itself: the file you copy is the whole library.

Because machine-written code carries no copyright, you may vendor `ppng.pas`
with or without its header comment and under whatever terms suit your project.
The SPDX line in the file records that it is free of restrictions.

## Building and testing

The loader needs no build. The `Makefile` builds and runs the test suite, which
decodes a generated corpus of PNG files and checks the result against committed
PNM ground truth.

```
make test           # generate the corpus, build, and run the tests
make leakcheck      # run the suite with FPC heaptrc leak detection
make memcheck       # run the suite under valgrind
make fuzz           # mutation-fuzz the decoder (FUZZSEED, FUZZITER)
make fuzz-valgrind  # fuzz under valgrind for memory errors and leaks
make data           # (re)generate the PNG corpus only
make clean          # remove build output and generated PNGs
make help           # list targets
```

Generating the corpus needs ImageMagick (`convert`) and, for two extra files,
netpbm (`pnmtopng`). The committed `tests/data/*.ppm` and `*.pgm` files are the
ground truth; the encoders only tag and compress the same samples. The corpus
exercises every colour type, bit depths 1 through 16, all five scanline filters,
interlaced and non-interlaced layout, all three DEFLATE block types, every
transparency form (palette, greyscale, and truecolor `tRNS`), both the 8-bit and
16-bit output paths, the channel-conversion paths, the vertical-flip and
premultiplied-alpha options, and the failure paths (missing file, bad signature,
truncated data, corrupt data).

The decoder is also mutation-fuzzed. `make fuzz` takes the corpus as seeds,
mutates copies, and feeds them to the loader, checking that no input causes a
crash, a hang, or a leak. One mutation strategy corrupts a chunk's data and
repairs its CRC, so the malformed bytes reach inflate, defiltering, and pixel
extraction rather than being rejected at the CRC check. Runs are deterministic
(`FUZZSEED`, `FUZZITER`), so a failure reproduces exactly. `make fuzz-valgrind`
runs the same under valgrind to catch invalid memory access that does not crash
on its own.

All multi-byte values the decoder reads (chunk lengths and CRCs, zlib fields,
16-bit samples, `tRNS` keys) are assembled from individual bytes rather than
reinterpreted from memory, so decoding does not depend on the host byte order,
and sizes use fixed-width integers. To confirm this holds in practice, CI runs
the full test suite on a big-endian 64-bit target (s390x) and a 32-bit target
(armv7) under QEMU, in addition to the native x86_64 run.

## License

Machine-written code, placed in the public domain.



SPDX-License-Identifier: Unlicense OR CC0-1.0
