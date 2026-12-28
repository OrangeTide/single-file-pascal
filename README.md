# single-file-pascal

[![CI](https://github.com/OrangeTide/single-file-pascal/actions/workflows/ci.yml/badge.svg)](https://github.com/OrangeTide/single-file-pascal/actions/workflows/ci.yml)

A small collection of independent single-file units for Free Pascal, in the
spirit of the [single-file C header libraries](https://github.com/nothings/stb).
Each unit is one source file and stands alone with no dependency on the others,
so you add a feature to a game, demo, or tool by dropping one file into the
build, with no external library to link.

- `ppng.pas`, a PNG image loader, described below.
- `pgif.pas`, a GIF image and animation loader and writer with the same shape of
  API. See [GIF loading with pgif](#gif-loading-with-pgif).
- `plzw.pas`, a variable-width LZW encoder and decoder of the kind GIF and TIFF
  use. `pgif` decodes its image data with it. See [LZW with plzw](#lzw-with-plzw).
- `pconfig.pas`, a reader for git's config file format. See
  [Configuration with pconfig](#configuration-with-pconfig).
- `pdata.pas`, a locator for an app's read-only asset directory. See
  [Asset files with pdata](#asset-files-with-pdata).
- `phash.pas`, SHA-256 and MD5 with buffer and file helpers. See
  [Hashing with phash](#hashing-with-phash).
- `pfontfind.pas`, a locator for a usable system TrueType font. See
  [Finding a font with pfontfind](#finding-a-font-with-pfontfind).
- `sdl3.pas`, a runtime-loaded SDL3 binding, with a `sdl3util.pas` companion.
  See [SDL3 with sdl3](#sdl3-with-sdl3).

The two loaders take their interface from
[`stb_image.h`](https://github.com/nothings/stb): add the unit to your `uses`
clause and call one function. Decoded pixels come back as a flat byte buffer you
can hand straight to OpenGL, a blitter, or a texture upload. They expose no
classes and no exceptions.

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

## GIF loading with pgif

`pgif.pas` is a second single-file loader, for GIF. It keeps the flat, nil-on-
failure style of `ppng` and adds what GIF needs that PNG does not: a palette, an
animation of several frames, and the frame disposal rules that composite them.
It decodes both GIF87a and GIF89a: the global and local colour tables, the LZW
image data, interlacing, graphic-control transparency, the three disposal
methods, and the NETSCAPE loop count. It also writes GIF89a; see
[Writing a GIF](#writing-a-gif).

```pascal
uses pgif;

type
  PPgifAnimation = ^TPgifAnimation;
  TPgifAnimation = record
    width, height, channels: LongInt;
    frameCount: LongInt;
    loopCount: LongInt;
    pixels: PByte;
    delays: PLongInt;
  end;

function PgifLoad(const fileName: String;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PByte;

function PgifLoadFromMemory(data: PByte; len: LongInt;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PByte;

function PgifLoadAnimation(const fileName: String;
  desiredChannels: LongInt): PPgifAnimation;

function PgifLoadAnimationFromMemory(data: PByte; len: LongInt;
  desiredChannels: LongInt): PPgifAnimation;

function PgifInfo(const fileName: String;
  out width, height, channels, frameCount: LongInt): Boolean;
function PgifInfoFromMemory(data: PByte; len: LongInt;
  out width, height, channels, frameCount: LongInt): Boolean;

procedure PgifSetLimits(maxWidth, maxHeight, maxPixels: LongInt);
procedure PgifSetFlipVertically(flip: Boolean);
procedure PgifSetPremultiplyAlpha(premultiply: Boolean);

procedure PgifFree(pixels: PByte);
procedure PgifFreeAnimation(anim: PPgifAnimation);

function PgifFailureReason: String;
```

### Loading the first frame

`PgifLoad` and `PgifLoadFromMemory` return the first frame, composited onto the
logical screen, as a flat buffer of `width * height * N` bytes. Rows run top to
bottom and left to right, with the channels interleaved and no row padding,
exactly as `PpngLoad` lays them out. `desiredChannels` forces the buffer shape
by the same table as `ppng`: 0 keeps the native count, and 1 through 4 request
grey, grey+alpha, rgb, or rgba.

The `channels` out parameter reports the native count, which is 3 for an opaque
image and 4 when the image can carry transparent pixels. An image is treated as
transparent when a frame sets the transparent-colour flag, when the first frame
does not cover the whole screen, or when a frame disposes to the background. As
with `ppng`, the count is the file's native shape even when you force a fixed
`desiredChannels`.

A single call suits a plain, non-animated GIF. For an animation it decodes only
the first frame, which is cheaper than the whole clip.

### Loading an animation

`PgifLoadAnimation` and `PgifLoadAnimationFromMemory` decode every frame and
return a `TPgifAnimation`. Each frame is composited onto the logical screen, so
all frames share the same `width`, `height`, and `channels`. Frame `f` starts at
`pixels + f * width * height * channels` and holds a full image, not just the
rectangle the file stored for that frame. `delays[f]` is frame `f`'s display
time in hundredths of a second, the unit the file uses. `loopCount` is the
NETSCAPE loop count: 0 means loop forever, and a file with no loop extension
reports 1.

Compositing follows the GIF disposal rules. A frame draws its non-transparent
pixels over the running canvas. Disposal "do not dispose" leaves the result in
place for the next frame, "restore to background" clears the frame's rectangle
to transparent, and "restore to previous" rolls the canvas back to its state
before the frame. The canvas starts fully transparent, so any pixel no frame has
drawn comes back with alpha 0.

```pascal
var
  anim: PPgifAnimation;
  f: LongInt;
begin
  anim := PgifLoadAnimation('loading.gif', 4);  { every frame as RGBA }
  if anim = nil then begin
    WriteLn(StdErr, 'load failed: ', PgifFailureReason);
    Halt(1);
  end;
  for f := 0 to anim^.frameCount - 1 do
    UploadFrame(anim^.pixels + f * anim^.width * anim^.height * anim^.channels,
      anim^.width, anim^.height, anim^.delays[f]);
  PgifFreeAnimation(anim);
end;
```

Free the pixel buffer from `PgifLoad` with `PgifFree`, and free an animation
with `PgifFreeAnimation`, which releases its pixel and delay buffers too. Passing
`nil` to either is allowed and does nothing.

### Shared behaviour

`PgifInfo` and `PgifInfoFromMemory` report `width`, `height`, native
`channels`, and `frameCount` without decoding pixel data. They still walk the
file's block structure, so they are faster than a full load but not free.

`PgifSetLimits`, `PgifSetFlipVertically`, `PgifSetPremultiplyAlpha`, and
`PgifFailureReason` match their `ppng` counterparts. The limits cap the logical
screen and reject an oversized claim before any pixel buffer is allocated. The
flip and premultiply switches are per thread, off by default, and apply to the
first-frame and animation loaders alike. `PgifFailureReason` returns the last
failure message for the calling thread.

### Writing a GIF

`pgif` writes GIF89a as well as reads it. The lowest-level pair takes an image
that is already a palette: `indices` is `width * height` bytes, row major and
top to bottom, each one an entry in `palette`, which holds `paletteCount` RGB
triples with `paletteCount` in 1 through 256.

```pascal
function PgifWriteIndexed(const fileName: String; width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount: LongInt;
  transparentIndex: LongInt): Boolean;

function PgifWriteIndexedToMemory(width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount: LongInt;
  transparentIndex: LongInt; out outLen: LongInt): PByte;
```

`transparentIndex` names one palette entry to mark transparent, which adds a
graphic-control extension so a reader shows those pixels as transparent; pass
`-1` for a fully opaque image. `PgifWriteIndexed` returns `False` on a bad
argument or a write error, with the reason in `PgifFailureReason`.
`PgifWriteIndexedToMemory` returns the encoded bytes and their length through
`outLen`, or `nil` on failure; free the buffer with `PgifFree`. The written
file is a single frame covering the whole screen, with one global colour table
and no interlacing.

The higher-level pair takes ordinary pixels and reduces them to a palette, so a
buffer straight from `ppng` or a renderer can become a GIF without the caller
building a palette.

```pascal
function PgifWrite(const fileName: String; width, height, channels: LongInt;
  pixels: PByte): Boolean;

function PgifWriteToMemory(width, height, channels: LongInt; pixels: PByte;
  out outLen: LongInt): PByte;
```

`pixels` is `width * height * channels` bytes, row major and top to bottom, with
`channels` 1 (grey), 2 (grey+alpha), 3 (rgb), or 4 (rgba), the same shapes the
loaders return. An image that already uses 256 or fewer distinct colours keeps
every colour exactly, so a palette-sourced picture round-trips without loss. A
richer image is quantised to 256 colours by median cut. When the input has an
alpha channel, a pixel whose alpha falls below half maps to one transparent
palette entry, the single bit of transparency a GIF frame can carry; the colour
channels of the other pixels are preserved. These calls do not apply the
per-thread flip or premultiply switches, which belong to loading.

An animation writes through the same `TPgifAnimation` the loader returns, so a
clip can be loaded, edited, and saved.

```pascal
function PgifWriteAnimation(const fileName: String; anim: PPgifAnimation): Boolean;

function PgifWriteAnimationToMemory(anim: PPgifAnimation;
  out outLen: LongInt): PByte;
```

Each frame is reduced to its own local colour table, `delays` carry over frame
by frame, and `loopCount` becomes a NETSCAPE loop extension unless it is 1, the
single-iteration default. The writer expects whole composited frames, the shape
the loader produces, not the partial rectangles a GIF may store internally. When
any frame has transparent pixels, every frame restores to the background between
frames so transparency replays correctly; a fully opaque clip leaves each frame
in place instead, which keeps its reported channel count at 3.

## LZW with plzw

`plzw.pas` is the variable-width LZW codec that GIF and TIFF image data uses. It
is one engine for both ends: `PlzwEncode` compresses a byte buffer into a packed
code stream, and `PlzwDecode` unpacks a stream back into bytes. `pgif` decodes
its image data through it, and a future TIFF unit can share the same code.

Two things differ between the formats that use LZW, so both are parameters in a
`TLzwConfig`. The first is the bit packing order: GIF places the least
significant bit of a code at the lowest free bit of the output byte, while TIFF
places the most significant bit first. The second is the moment the code width
grows: TIFF widens one dictionary entry sooner than GIF, the quirk usually
called "early change". `LzwGifConfig` and `LzwTiffConfig` build the right record
for each; the same config must decode a stream that encode produced.

```pascal
uses plzw;

type
  TLzwBitOrder = (lzwLsbFirst, lzwMsbFirst);

  TLzwConfig = record
    minCodeSize: LongInt;
    bitOrder: TLzwBitOrder;
    earlyChange: Boolean;
  end;

function LzwGifConfig(minCodeSize: LongInt): TLzwConfig;
function LzwTiffConfig(minCodeSize: LongInt): TLzwConfig;

function PlzwEncode(const cfg: TLzwConfig; data: PByte; len: LongInt;
  out outLen: LongInt): PByte;
function PlzwDecode(const cfg: TLzwConfig; data: PByte; len: LongInt;
  outBuf: PByte; outCount: LongInt): Boolean;

procedure PlzwFree(p: PByte);
function PlzwFailureReason: String;
```

`minCodeSize` is the literal code width in bits, 2 through 11. It fixes the
reserved codes: the clear code is `1 shl minCodeSize`, the end code one past it,
and the first dictionary entry two past it. For GIF it is the number of bits a
palette index needs, at least 2.

`PlzwEncode` returns a freshly allocated stream and its length through `outLen`;
free it with `PlzwFree`. `PlzwDecode` writes into a caller-supplied buffer of
`outCount` bytes, the size the caller already knows from the image geometry. It
writes at most that many bytes: codes that would overrun are decoded and
dropped, and a stream that ends early leaves the tail untouched, so clear the
buffer first if that matters. It returns `False` only on a corrupt stream, with
`PlzwFailureReason` carrying the message; a merely truncated stream returns
`True`. Neither call raises. The unit handles only the packed code stream; the
GIF image descriptor and its one-byte-length sub-blocks stay the caller's job.

## Configuration with pconfig

`pconfig.pas` reads git's config file format. It is not INI and not TOML: a file
is a list of `[section]` or `[section "subsection"]` headers, each followed by
`key = value` lines. A key may repeat to give a multi-valued key. A bare key
with no `=` is a valueless key, which git reads as the boolean true (see
`GetBool`). Section and
key names compare case-insensitively; a subsection compares exactly, as in git.
Sections and keys keep their file order, so a caller that lists the subsections
or keys of a section reads them in the order written.

A line whose first non-blank character is `#` or `;` is a comment. Later on a
line a `#` or `;` begins a comment only when whitespace precedes it, so a value
that is itself a marked token, such as a `#rrggbb` colour, survives whole. A
double-quoted span keeps its spaces and its `#` or `;` literally, with `\"`,
`\\`, `\n`, and `\t` escapes; the quotes themselves drop out.

```pascal
uses pconfig;

type
  TConfig = class
    function Load(const path: String): Boolean;
    function LoadFromString(const text: String): Boolean;
    function LoadFirst(const paths: array of String): Boolean;
    function LoadApp(const app: String; const name: String = 'config'): Boolean;

    function Get(const section, subsection, key, default: String): String;
    function GetInt(const section, subsection, key: String; default: LongInt): LongInt;
    function GetBool(const section, subsection, key: String; default: Boolean): Boolean;
    function GetInt2(const section, subsection, key: String; var a, b: LongInt): Boolean;
    function GetFallback(const section, subsection, key, default: String): String;
    function GetPath(const section, subsection, key, default: String): String;
    function GetValues(const section, subsection, key: String): TStrArr;
    function Subsections(const section: String): TStrArr;
    function Keys(const section, subsection: String): TStrArr;

    property Loaded: Boolean read FLoaded;
  end;

function PconfigExpandPath(const p: String): String;
function PconfigAppName(const explicit: String = ''): String;
function PconfigUserDir(const app: String): String;
function PconfigUserFile(const app: String; const name: String = 'config'): String;
function PconfigSystemDir(const app: String): String;
function PconfigBundledDir: String;
function PconfigReadPaths(const app: String; const name: String = 'config'): TStrArr;
```

Create a `TConfig`, load a source, then query it. `Load` reads a file;
`LoadFromString` parses text already in memory. Every lookup takes a default and
returns it when the source, the section, or the key is absent, so a missing file
is not an error: `Load` returns `False`, `Loaded` stays `False`, and each lookup
falls back to its default. An empty subsection names the bare `[section]`.

- `Get` returns the first value of a key. `GetValues` returns every value of a
  repeated key, in file order.
- `GetInt` reads the first value as a whole number, falling back to the default
  when it is absent or not an integer. `GetInt2` reads a `"a b"` pair into two
  integers and returns `False`, leaving the arguments untouched, when the key is
  absent or malformed.
- `GetBool` reads the first value as a git-style boolean: `true`, `yes`, `on`, or
  `1` for true, and `false`, `no`, `off`, or `0` for false, compared without
  regard to case. A valueless key (a bare name with no `=`) reads as true, as in
  git. It falls back to the default when the key is absent or holds anything else.
- `GetFallback` tries `[section "subsection"]` first, then the bare `[section]`,
  then the default. `GetPath` is `Get` with a leading `~` and any `$VAR`
  expanded, the same expansion `PconfigExpandPath` performs on a bare string.
- `Subsections` lists the distinct subsections under a section, and `Keys` lists
  the distinct keys under a section and subsection, both in file order. `Keys`
  lets a caller read back a section whose key names are themselves data.

### Standard locations

A config file can live in more than one place: the user's own writable copy, a
system-wide copy, and a read-only default shipped with the program. `LoadApp` is
the simple policy over all three.

```pascal
cfg.LoadApp('myprog');   { or cfg.LoadApp(PconfigAppName) }
```

`LoadApp(app)` reads the first file that exists, in priority order: the per-user
file, then the system-wide file, then the bundled default. So a user's own file
overrides a packaged default, and a program that ships a default still works with
no user file. It returns `False` only when none is present, which is not an
error. `PconfigAppName` derives `app` from the executable when you do not name it
explicitly.

Underneath, each location is a portable primitive, so an app writer can take
exactly the path they want:

- `PconfigUserDir` and `PconfigUserFile` give the writable per-user location,
  following each platform's convention: `%APPDATA%\<app>` on Windows,
  `~/Library/Application Support/<app>` on macOS, and `$XDG_CONFIG_HOME/<app>`
  (or `~/.config/<app>`) elsewhere. This is the path to write when saving a
  user's settings.
- `PconfigSystemDir` gives the system-wide, read-only directory:
  `%PROGRAMDATA%\<app>` on Windows, `/Library/Application Support/<app>` on
  macOS, and the first of `$XDG_CONFIG_DIRS` (or `/etc/xdg`) with `/<app>`
  elsewhere.
- `PconfigBundledDir` gives the directory of defaults shipped with the program.
  On macOS, when the program runs from an `.app` bundle, this is its
  `Contents/Resources`; otherwise it is the directory holding the executable.
- `PconfigReadPaths` returns those three as the ordered list of files `LoadApp`
  tries, so you can inspect or reorder them. `LoadFirst` loads the first existing
  file from any list you hand it, for a policy of your own.

```pascal
var
  cfg: TConfig;
  width: LongInt;
begin
  cfg := TConfig.Create;
  try
    if not cfg.Load('settings.ini') then
      WriteLn('using defaults');     { not fatal }
    width := cfg.GetInt('window', '', 'width', 800);
    { [window] width = ... , or 800 when absent }
  finally
    cfg.Free;
  end;
end;
```

Free the `TConfig` when done; it owns nothing else the caller must release.

## Asset files with pdata

`pdata.pas` finds the directory holding an app's read-only assets, the images,
fonts, sounds, or binaries it ships rather than files a user edits. This is the
asset counterpart to pconfig's config paths. A program cannot assume its working
directory: a launcher sets none, an install puts the data under a prefix, and a
macOS bundle hides it inside `Contents/Resources`. pdata resolves the data root
once, relative to the running executable, then joins asset paths against it.

```pascal
uses pdata;

type
  TDataBytes = array of Byte;

function PdataAppId(const explicit: String = ''): String;
procedure PdataSetAppId(const id: String);
procedure PdataSetMarker(const name: String);
procedure PdataSetRoot(const dir: String);
procedure PdataReset;

function PdataRoot: String;
function PdataPath(const rel: String): String;
function PdataExists(const rel: String): Boolean;
function PdataReadFile(const rel: String; out bytes: TDataBytes): Boolean;
```

A valid data root holds a marker subdirectory, `assets` by default, which tells
a real root apart from an unrelated directory. The search runs once and takes
the first candidate whose marker exists:

1. `$<APPID>_DATA`, if set: an explicit override naming the root.
2. the directory holding the executable, for a portable copy.
3. `<exedir>/../share/<appid>`, the Unix install layout.
4. `<exedir>/../Resources`, the macOS bundle layout.
5. the working directory, for running from the source tree. Here the root is
   empty and paths pass through unchanged, so a loader reports its own
   missing-file error against the working directory.

The app id defaults to the executable's base name and drives both the override
variable name and the `share` subdirectory. Set it with `PdataSetAppId`, and
change the marker with `PdataSetMarker`. An app that already knows where its data
lives can skip the search entirely with `PdataSetRoot`, which also makes the
resolution deterministic under a test or an embedding host.

```pascal
begin
  PdataSetAppId('myprog');          { override is $MYPROG_DATA, install share/myprog }
  if PdataExists('fonts/ui.ttf') then
    LoadFont(PdataPath('fonts/ui.ttf'));
end;
```

`PdataRoot` returns the resolved root with a trailing delimiter, or an empty
string when none was found. `PdataExists` tests for an asset as a file or a
directory. `PdataReadFile` reads a whole asset into a byte array, returning
`False` with an empty array when the file cannot be opened. `PdataReset` forgets
the cached root and any forced root, so the next lookup searches again.

## Hashing with phash

`phash.pas` computes SHA-256 and MD5. It is self-contained, so a project needs
no external crypto library. The common use is to verify a downloaded asset or
binary against a published checksum, or to fingerprint content for change
detection. These are not for any security purpose.

```pascal
uses phash;

type
  TSha256Digest = array[0..31] of Byte;
  TMd5Digest = array[0..15] of Byte;

  TSha256 = class
    procedure Init;
    procedure Update(const data; len: LongInt);
    procedure Final(out digest: TSha256Digest);
  end;
  { TMd5 has the same shape. }

function PhashSha256Buf(const data; len: LongInt): String;
function PhashSha256File(const path: String): String;
function PhashSha256Hex(const digest: TSha256Digest): String;

function PhashMd5Buf(const data; len: LongInt): String;
function PhashMd5File(const path: String): String;
function PhashMd5Hex(const digest: TMd5Digest): String;

function PhashFile(const algo, path: String): String;
```

The free functions return a lowercase hex string. `PhashSha256Buf` hashes a
memory buffer in one call; `PhashSha256File` streams a whole file in chunks and
returns `''` when the file cannot be read, so no call raises. `PhashFile` picks
the algorithm by name, `'sha256'` or `'md5'` (case-insensitive), and returns
`''` for an unknown name or an unreadable file.

```pascal
if PhashSha256File('game.pak') = expectedSha then
  LoadPack('game.pak')
else
  WriteLn(StdErr, 'checksum mismatch, refusing to load');
```

For data that arrives in pieces, create a `TSha256` or `TMd5`, call `Update` as
many times as needed, then `Final` to read the digest and `PhashSha256Hex` or
`PhashMd5Hex` to format it. Call `Init` to reuse the object for another hash.
Both follow their specifications (FIPS 180-4 and RFC 1321) and are checked
against the standard test vectors.

## Finding a font with pfontfind

`pfontfind.pas` finds a usable TrueType file on the host at run time, so a
program that draws text needs no font path baked into its source or its build.

```pascal
uses pfontfind;

function PfontFindFile(const prefer: String = '';
  const envVar: String = 'PFONT'): String;
```

`PfontFindFile` returns a readable font path, or `''` when it finds none. It
looks in order:

1. the override environment variable, `PFONT` by default, so a user or a
   launcher can force a specific file.
2. the platform's own pick: on Linux it asks fontconfig through `fc-match`; on
   macOS it maps the family to a shipped system font (and tries fontconfig too,
   in case it was installed); on Windows it scans the system Fonts directory.
3. a short list of common system font locations.

`prefer` names a fontconfig family to try first, such as `'monospace'` or
`'serif'`; `''` asks for a default sans. It is ignored on Windows, which has no
fontconfig. `envVar` names the override variable, so an app can use its own, for
example `PfontFindFile('', 'MYAPP_FONT')`.

```pascal
font := PfontFindFile('monospace');
if font = '' then
  font := PdataPath('fonts/bundled.ttf');   { fall back to a shipped font }
```

An app that ships its own font should prefer it, locating it with pdata as
above, and fall back to `PfontFindFile` only when the bundled file is missing.
The family passed to `fc-match` is shell-quoted, so a value with spaces or shell
metacharacters is matched literally and cannot run a command.

## SDL3 with sdl3

`sdl3.pas` binds the SDL3 entry points a small game or tool needs: video and
windows, the 2D renderer, textures, surfaces, events and text input, the
clipboard, a device audio stream, and the OpenGL context calls. `sdl3util.pas`
is an optional companion with Pascal-string and rectangle-builder helpers over
the raw binding.

Unlike a usual binding, this one links nothing. It loads libSDL3 at run time
through the RTL `dynlibs` unit, so a program compiles and ships with no SDL3
present and resolves the library when it starts. Call `Sdl3Load` once before any
`SDL_` call and check the result:

```pascal
uses sdl3, sdl3util;

begin
  if not Sdl3Load then begin
    WriteLn(StdErr, 'SDL3 not available: ', Sdl3Error);
    Halt(1);
  end;
  if not SDL_Init(SDL_INIT_VIDEO) then
    WriteLn(StdErr, SdlError);
  { ... }
  SDL_Quit();
  Sdl3Unload;
end.
```

`Sdl3Load` takes an optional library name to override the platform default
(`libSDL3.so.0` on Linux, `libSDL3.dylib` on macOS, `SDL3.dll` on Windows). It
returns `False` and sets `Sdl3Error` when the library cannot be loaded or a
symbol is missing. `Sdl3Loaded` reports the current state, and `Sdl3Unload`
releases the library. Because the entry points are function-pointer variables, a
call that passes no argument needs empty parentheses, such as `SDL_Quit()` and
`SDL_GetTicks()`.

The constants and struct layouts follow the SDL3 headers, verified against SDL
3.4. This is the one unit in the collection that is two files (`sdl3.pas` plus
the optional `sdl3util.pas`) and the one that needs a runtime dependency,
libSDL3, on the machine that runs the program.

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

The other units vendor the same way. `pgif` uses only `SysUtils`, as `ppng`
does; `pconfig`, `pdata`, and `phash` use `SysUtils` and `Classes` (`pdata` also
uses `BaseUnix` on Unix); `pfontfind` uses `SysUtils` and, on Unix, the `Unix`
unit for `fc-match`; `sdl3` uses `ctypes` and `dynlibs`, and `sdl3util` uses
`ctypes`. All are standard in the Free Pascal RTL. The units are independent, so
copy whichever you need, except that `sdl3util` needs `sdl3`, and `sdl3` needs
libSDL3 present on the machine that runs the program.

Because machine-written code carries no copyright, you may vendor any of these
units with or without its header comment and under whatever terms suit your
project. The SPDX line in each file records that it is free of restrictions.

## Building and testing

None of the units needs a build. The `Makefile` builds and runs the test
suites. The loader suites decode a generated corpus and check the result against
committed PNM ground truth; the config suite parses text in memory and a
temporary file, the pdata suite builds a temporary asset tree, the phash suite
checks fixed vectors, and the pfontfind suite uses temporary files and the
environment, so none of them needs a corpus. The sdl3 smoke checks the helper
builders, then loads libSDL3 and resolves the entry points; it skips cleanly
when the library is absent, so it is safe to run with or without SDL3 installed.

```
make test           # generate the corpora, build, and run the suites
make leakcheck      # run the suites with FPC heaptrc leak detection
make memcheck       # run the suites under valgrind
make rtcheck        # run the suites with FPC range/overflow/stack checks
make fuzz           # mutation-fuzz the parsers (FUZZSEED, FUZZITER)
make fuzz-valgrind  # fuzz under valgrind for memory errors and leaks
make data           # (re)generate the PNG and GIF corpora only
make clean          # remove build output and generated corpora
make help           # list targets
```

Generating the corpora needs ImageMagick (`convert`) and, for two extra PNG
files, netpbm (`pnmtopng`). The committed `tests/data/*.ppm` and `*.pgm` files
are the ground truth; the encoders only tag and compress the same samples, and
GIF keeps up to 256 palette colours with no loss. The PNG corpus exercises every
colour type, bit depths 1 through 16, all five scanline filters, interlaced and
non-interlaced layout, all three DEFLATE block types, every transparency form
(palette, greyscale, and truecolor `tRNS`), both the 8-bit and 16-bit output
paths, the channel-conversion paths, the vertical-flip and premultiplied-alpha
options, and the failure paths (missing file, bad signature, truncated data,
corrupt data). The GIF corpus covers colour and greyscale images, interlaced and
non-interlaced layout, a transparent colour, a multi-frame animation with a known
delay and loop count, and both the GIF87a and GIF89a signatures. The GIF suite
also builds a few images in memory to check frame compositing, transparency, and
each disposal method against a known result. The config suite checks the parsing
rules directly: sections and subsections, multi-valued keys, the quoting and
inline-comment handling, integer and pair lookups, section fallback, BOM
stripping, a malformed header, and path expansion. The pdata suite builds a
temporary asset tree and checks the forced root, path joining, the existence
probes, the whole-file read, and the working-directory passthrough.

All three parsers are mutation-fuzzed. `make fuzz` mutates copies of seed input
and feeds them to the loader, checking that no input causes a crash, a hang, or
a leak. For PNG one mutation strategy corrupts a chunk's data and repairs its
CRC, so the malformed bytes reach inflate, defiltering, and pixel extraction
rather than being rejected at the CRC check; GIF has no such checksum, so plain
byte mutations reach the LZW and compositing stages directly; the config fuzzer
seeds from a set of representative files, mutates them, parses each, and runs a
battery of lookups over the result. phash is fuzzed differently, since it parses
nothing: it hashes random buffers both in one call and streamed in random-sized
chunks and checks the two digests match, which catches a buffering bug a fixed
vector set would miss. Runs are deterministic (`FUZZSEED`, `FUZZITER`), so a
failure reproduces exactly. `make fuzz-valgrind` runs the same under valgrind to
catch invalid memory access that does not crash on its own.

Three checked builds back the plain test run. `make leakcheck` builds with the
FPC heap-trace unit and fails on any unfreed block. `make memcheck` runs the
suites under valgrind for invalid reads and writes, uninitialized values, and
leaks. `make rtcheck` builds with FPC's range, overflow, stack, and object-range
checks and its assertions, the nearest FPC has to a UndefinedBehaviorSanitizer
pass. ASan and UBSan proper instrument C and C++ through gcc or clang, so they do
not apply to FPC-generated code; valgrind covers the memory-error side that ASan
would.

All multi-byte values the decoders read (chunk lengths and CRCs, zlib fields,
16-bit samples, `tRNS` keys, and the GIF screen and frame fields) are assembled
from individual bytes rather than reinterpreted from memory, so decoding does not
depend on the host byte order, and sizes use fixed-width integers. CI runs the
full test suite on x86_64 and aarch64 Linux. Both are little-endian, so for now
the big-endian path rests on this construction rather than a CI run against a
big-endian target.

## Roadmap

Each unit carries its own age in the `Created` and `Updated` dates in its header;
the collection has no single version number and no release tags. This section
tracks work that is planned or under consideration, per unit, with a final bucket
for collection-wide ideas that have no home yet. Nothing here is a commitment.

### ppng

- A PNG writer, so a program can save as well as load.
- APNG animation decoding.

### pgif

- None planned.

### plzw

- A TIFF reader or writer to share the codec. The MSB-first packing and the
  early-change code growth are already in place for it.

### pconfig

- A `Has` presence check, to tell a key that is set from one that is absent
  without reading its value. The parser already stores every key, valueless
  ones included, so this is a thin lookup over `FindLine`.

### Unassigned

Candidate units not yet started, each a single file in the same spirit:

- `pgimage`, a thin convenience layer that picks `ppng` or `pgif` by content.
- `pfs`, a virtual directory model for grouping several asset sources.
- `pfont`, glyph rasterisation. This likely needs a C dependency, so it may be
  two files rather than one.

## Changelog

Notable changes to each unit, newest first. The dates match the `Updated` field
in each unit's header.

### ppng

- **2026-12-27** Tidy the internal case and else blocks.
- **2026-12-16** Add the vertical-flip and premultiply-alpha options.
- **2026-12-15** First version: a PNG baseline decoder (all colour types, bit
  depths 1 to 16, every scanline filter, and Adam7 interlacing), a
  16-bit-per-channel output path, a size guard for untrusted input, and
  greyscale and truecolor `tRNS` transparency.

### pgif

- **2026-12-28** Add a GIF89a writer: palette indices directly, RGB and RGBA
  pixels reduced to a palette by an exact or median-cut quantiser, and whole
  animations with per-frame delays and the loop count. Size the colour table for
  a full 256 entries, and decode the LZW image data through the shared `plzw`
  codec.
- **2026-12-27** First version: a GIF87a and GIF89a loader with global and local
  colour tables, LZW image data, interlacing, graphic-control transparency and
  frame disposal, and the NETSCAPE loop count. Reports the native channel count.

### plzw

- **2026-12-28** First version: a variable-width LZW encoder and decoder with
  the GIF (LSB-first) and TIFF (MSB-first, early-change) conventions.

### pconfig

- **2026-12-28** Add `GetBool`, `SetBool`, and `SetFlag` for git-style boolean
  values, and parse a bare valueless key as the boolean true.
- **2026-12-28** Add a gitconfig-style writer and create the target directory on
  save.
- **2026-12-27** First version: a reader for git's config file format.

### pdata

- **2026-12-27** First version: a locator for an app's read-only asset directory.

### phash

- **2026-12-27** First version: streaming SHA-256 and MD5 with buffer and file
  helpers.

### pfontfind

- **2026-12-27** First version: a runtime locator for a usable system TrueType
  font.

### sdl3

- **2026-12-28** First version: a runtime-loaded SDL3 binding with the `sdl3util`
  companion unit.

## License

Machine-written code, placed in the public domain.



SPDX-License-Identifier: Unlicense OR CC0-1.0
