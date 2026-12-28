{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 27, 2026
  Updated: December 28, 2026 }
unit pgif;
{** Single file GIF loader, a companion to ppng, inspired by stb_image.h.
  Decodes the GIF87a and GIF89a formats: the global and local colour tables,
  LZW image data, interlacing, the graphic-control transparency and frame
  disposal methods, and the NETSCAPE loop extension. Frames come back fully
  composited onto the logical screen as a flat 8-bit-per-channel buffer. It also
  writes GIF89a, either from palette indices or from RGB and RGBA pixels it
  reduces to a palette, keeping a 256-colour image exactly and median-cutting a
  richer one, and it writes whole animations back out. The API is flat and
  returns nil or False on failure rather than raising; a per-thread reason string
  explains the last failure. See README.md for the contract. }

{$mode objfpc}{$H+}

interface

type
  { A decoded animation. pixels holds frameCount images, each width*height*
    channels bytes, row major and top to bottom (unless flipped). Frame f starts
    at pixels + f*width*height*channels. Every frame is composited onto the
    logical screen, so all frames share the same dimensions and channel count.
    delays[f] is frame f's display time in hundredths of a second. loopCount is
    the NETSCAPE loop count: 0 means loop forever, and a file with no loop
    extension reports 1. Free with PgifFreeAnimation. }
  PPgifAnimation = ^TPgifAnimation;
  TPgifAnimation = record
    width, height, channels: LongInt;
    frameCount: LongInt;
    loopCount: LongInt;
    pixels: PByte;
    delays: PLongInt;
  end;

{ Load the first frame of a GIF from a file. On success returns
  width*height*channels bytes (row major, top to bottom, 8 bits per channel) and
  sets width, height, and the file's native channel count. desiredChannels
  forces the output channel count (0 keeps the native count; 1..4 request grey,
  grey+alpha, rgb, rgba). The native count is 3 (rgb) for an opaque image, or 4
  (rgba) when the image can contain transparent pixels. Returns nil on failure;
  see PgifFailureReason. Free the result with PgifFree. }
function PgifLoad(const fileName: String;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PByte;

{ Load the first frame of a GIF from a memory buffer that holds the whole file. }
function PgifLoadFromMemory(data: PByte; len: LongInt;
  out width, height, channels: LongInt;
  desiredChannels: LongInt): PByte;

{ Load every frame of a GIF, composited onto the logical screen. desiredChannels
  works as for PgifLoad. Returns nil on failure; free with PgifFreeAnimation. }
function PgifLoadAnimation(const fileName: String;
  desiredChannels: LongInt): PPgifAnimation;

function PgifLoadAnimationFromMemory(data: PByte; len: LongInt;
  desiredChannels: LongInt): PPgifAnimation;

{ Report width, height, native channel count, and frame count without decoding
  pixel data. Faster than a full load, but it still walks the file's block
  structure. }
function PgifInfo(const fileName: String;
  out width, height, channels, frameCount: LongInt): Boolean;
function PgifInfoFromMemory(data: PByte; len: LongInt;
  out width, height, channels, frameCount: LongInt): Boolean;

{ Write a single-frame GIF89a from palette indices. indices holds width*height
  bytes, row major and top to bottom, each a palette entry. palette holds
  paletteCount RGB triples (paletteCount * 3 bytes), with paletteCount in 1..256.
  transparentIndex marks one palette entry transparent, or -1 for a fully opaque
  image. Returns False on failure (a bad argument or a write error); see
  PgifFailureReason. These are the low-level entry points: the caller has already
  reduced the image to a palette. }
function PgifWriteIndexed(const fileName: String; width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount: LongInt;
  transparentIndex: LongInt): Boolean;

{ Encode the same GIF into a freshly allocated buffer instead of a file, with
  its length in outLen. Returns nil on failure; free the result with PgifFree. }
function PgifWriteIndexedToMemory(width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount: LongInt;
  transparentIndex: LongInt; out outLen: LongInt): PByte;

{ Write a single-frame GIF89a from 8-bit pixels, reducing them to a palette.
  pixels holds width*height*channels bytes, row major and top to bottom, with
  channels 1 (grey), 2 (grey+alpha), 3 (rgb), or 4 (rgba). An image with 256 or
  fewer distinct colours keeps them exactly; a richer one is quantised to 256.
  With an alpha channel, a pixel whose alpha is below half maps to a single
  transparent palette entry, the one bit of transparency GIF allows. Returns
  False on failure; see PgifFailureReason. }
function PgifWrite(const fileName: String; width, height, channels: LongInt;
  pixels: PByte): Boolean;

{ Encode the same GIF into a freshly allocated buffer, with its length in outLen.
  Returns nil on failure; free the result with PgifFree. }
function PgifWriteToMemory(width, height, channels: LongInt; pixels: PByte;
  out outLen: LongInt): PByte;

{ Write a multi-frame GIF89a from a TPgifAnimation, the shape PgifLoadAnimation
  returns, so an animation can be loaded, changed, and saved. Each frame is
  reduced to its own local colour table. delays carry over frame by frame, and
  loopCount becomes a NETSCAPE loop extension unless it is 1. A frame with
  transparent pixels makes every frame restore to the background between frames,
  so transparency replays correctly. Returns False on failure; see
  PgifFailureReason. }
function PgifWriteAnimation(const fileName: String; anim: PPgifAnimation): Boolean;

{ Encode the same animation into a freshly allocated buffer, with its length in
  outLen. Returns nil on failure; free the result with PgifFree. }
function PgifWriteAnimationToMemory(anim: PPgifAnimation;
  out outLen: LongInt): PByte;

{ Set per-thread size limits for later load calls. A value of 0, the default,
  means no limit for that field. maxPixels caps width*height of the logical
  screen. Use this to reject oversized untrusted input cheaply: an over-limit
  image fails before any pixel buffer is allocated. PgifInfo is not affected. }
procedure PgifSetLimits(maxWidth, maxHeight, maxPixels: LongInt);

{ Flip each decoded frame vertically, so the first output row is the bottom row
  of the image. Off by default. The setting is per-thread and applies to later
  load calls. Useful for APIs such as OpenGL whose textures start at the
  bottom-left. PgifInfo is not affected. }
procedure PgifSetFlipVertically(flip: Boolean);

{ Premultiply each colour channel by its alpha when the output has an alpha
  channel (2 or 4 channels). Off by default. The setting is per-thread and
  applies to later load calls. Output with no alpha channel is unaffected. }
procedure PgifSetPremultiplyAlpha(premultiply: Boolean);

{ Free a buffer returned by PgifLoad or PgifLoadFromMemory. nil is allowed. }
procedure PgifFree(pixels: PByte);

{ Free an animation returned by the PgifLoadAnimation entry points, including
  its pixel and delay buffers. nil is allowed. }
procedure PgifFreeAnimation(anim: PPgifAnimation);

{ The reason for the most recent failure on the calling thread. }
function PgifFailureReason: String;

implementation

uses SysUtils, plzw;

{ ---- Constants ---- }

const
  { Block introducers and the GIF trailer. }
  BlockExtension = $21;
  BlockImage     = $2C;
  BlockTrailer   = $3B;
  { Extension labels. }
  ExtGraphicCtl  = $F9;
  ExtComment     = $FE;
  ExtPlainText   = $01;
  ExtApplication = $FF;
  { Interlace pass starts and strides, as GIF defines them. }
  InterlaceStart: array[0..3] of LongInt = (0, 4, 2, 1);
  InterlaceStep:  array[0..3] of LongInt = (8, 8, 4, 2);

{ ---- Types ---- }

type
  EPgif = class(Exception);

  TPalette = record
    size: LongInt;
    rgb: array[0..256 * 3 - 1] of Byte;   { up to 256 colours, 3 bytes each }
  end;

  TGif = record
    { Input (whole GIF file). }
    input: PByte;
    inputLen: LongInt;
    pos: LongInt;
    { Logical screen. }
    width, height: LongInt;
    bgIndex: LongInt;
    gct: TPalette;
    hasGct: Boolean;
    loopCount: LongInt;
    { Graphic control extension pending for the next frame. }
    gceTransparent: Boolean;
    gceTransIndex: LongInt;
    gceDisposal: LongInt;
    gceDelay: LongInt;
    { Working canvas (RGBA, width*height*4) and the save for disposal 3. }
    canvas: PByte;
    saved: PByte;
    { Decoded output frames, RGBA, grown as frames arrive. }
    frames: PByte;
    frameCap: Int64;
    frameCount: LongInt;
    delays: PLongInt;
    delayCap: LongInt;
    { Native channel count: 4 if the image can be transparent, else 3. }
    hasAlpha: Boolean;
  end;

{ ---- Globals ---- }

threadvar
  gReason: String;
  gMaxWidth, gMaxHeight, gMaxPixels: LongInt;  { 0 = no limit }
  gFlipVertical: Boolean;
  gPremultiply: Boolean;

{ ---- Forward declarations ---- }

function InterlacedRow(height, y: LongInt): LongInt; forward;

{ ---- Error helper ---- }

procedure Die(const msg: String);
begin
  raise EPgif.Create(msg);
end;

{ ---- Byte-level input ---- }

function ReadByte(var ctx: TGif): LongInt;
begin
  if ctx.pos >= ctx.inputLen then Die('gif: unexpected end of file');
  ReadByte := ctx.input[ctx.pos];
  Inc(ctx.pos);
end;

function ReadU16(var ctx: TGif): LongInt;
var
  lo, hi: LongInt;
begin
  lo := ReadByte(ctx);
  hi := ReadByte(ctx);
  ReadU16 := lo or (hi shl 8);
end;

procedure NeedBytes(var ctx: TGif; n: LongInt);
begin
  if (n < 0) or (ctx.pos + n > ctx.inputLen) then
    Die('gif: unexpected end of file');
end;

{ Read a colour table of count entries (3 bytes each) into pal. }
procedure ReadPalette(var ctx: TGif; var pal: TPalette; count: LongInt);
var
  i: LongInt;
begin
  NeedBytes(ctx, count * 3);
  pal.size := count;
  for i := 0 to count * 3 - 1 do
    pal.rgb[i] := ctx.input[ctx.pos + i];
  Inc(ctx.pos, count * 3);
end;

{ Skip a run of sub-blocks up to and including the zero-length terminator. }
procedure SkipSubBlocks(var ctx: TGif);
var
  sz: LongInt;
begin
  repeat
    sz := ReadByte(ctx);
    if sz > 0 then begin
      NeedBytes(ctx, sz);
      Inc(ctx.pos, sz);
    end;
  until sz = 0;
end;

{ Concatenate a run of sub-blocks (up to the terminator) into a fresh buffer.
  Returns the buffer through data and its length through len; data is nil when
  the run is empty. The caller frees data with FreeMem. }
procedure ReadSubBlocks(var ctx: TGif; out data: PByte; out len: LongInt);
var
  sz, cap: LongInt;
  p: PByte;
begin
  data := nil;
  len := 0;
  cap := 0;
  repeat
    sz := ReadByte(ctx);
    if sz > 0 then begin
      NeedBytes(ctx, sz);
      if len + sz > cap then begin
        if cap = 0 then cap := 1024;
        while cap < len + sz do cap := cap * 2;
        p := GetMem(cap);
        if data <> nil then begin
          if len > 0 then Move(data^, p^, len);
          FreeMem(data);
        end;
        data := p;
      end;
      Move((ctx.input + ctx.pos)^, (data + len)^, sz);
      Inc(len, sz);
      Inc(ctx.pos, sz);
    end;
  until sz = 0;
end;

{ ---- LZW decoding ---- }

{ Decode one GIF image's LZW stream (data .. data+len) into the index buffer
  indices, which holds exactly indexCount entries. The shared plzw codec does
  the work with the GIF convention; its tolerance matches what GIF needs, so
  codes past indexCount are consumed and dropped and a short stream leaves the
  tail of indices untouched. A corrupt stream raises through Die. }
procedure LzwDecode(data: PByte; len, minCodeSize: LongInt;
  indices: PByte; indexCount: LongInt);
begin
  if not PlzwDecode(LzwGifConfig(minCodeSize), data, len, indices, indexCount) then
    Die(PlzwFailureReason);
end;

{ ---- Frame output buffer ---- }

{ Append the current RGBA canvas as one output frame, and record its delay. }
procedure AppendFrame(var ctx: TGif);
var
  frameBytes: Int64;
  need: Int64;
  p: PByte;
  pd: PLongInt;
  i, newCap: LongInt;
begin
  frameBytes := Int64(ctx.width) * ctx.height * 4;
  need := Int64(ctx.frameCount + 1) * frameBytes;
  if need > ctx.frameCap then begin
    if ctx.frameCap = 0 then ctx.frameCap := frameBytes;
    while ctx.frameCap < need do ctx.frameCap := ctx.frameCap * 2;
    if ctx.frameCap > High(LongInt) then Die('gif: image too large');
    p := GetMem(LongInt(ctx.frameCap));
    if ctx.frames <> nil then begin
      Move(ctx.frames^, p^, Int64(ctx.frameCount) * frameBytes);
      FreeMem(ctx.frames);
    end;
    ctx.frames := p;
  end;
  Move(ctx.canvas^, (ctx.frames + Int64(ctx.frameCount) * frameBytes)^, frameBytes);

  if ctx.frameCount >= ctx.delayCap then begin
    if ctx.delayCap = 0 then newCap := 16 else newCap := ctx.delayCap * 2;
    pd := PLongInt(GetMem(newCap * SizeOf(LongInt)));
    if ctx.delays <> nil then begin
      for i := 0 to ctx.frameCount - 1 do pd[i] := ctx.delays[i];
      FreeMem(ctx.delays);
    end;
    ctx.delays := pd;
    ctx.delayCap := newCap;
  end;
  ctx.delays[ctx.frameCount] := ctx.gceDelay;

  Inc(ctx.frameCount);
end;

{ ---- Image block ---- }

{ Read one image descriptor and its data. When wantPixels is false the LZW data
  is skipped and the canvas is left alone; otherwise the frame is decoded and
  composited onto the canvas, then stored. }
procedure ReadImage(var ctx: TGif; wantPixels: Boolean);
var
  fx, fy, fw, fh, flags, lctSize, minCodeSize: LongInt;
  interlace, hasLct: Boolean;
  pal: ^TPalette;
  lct: TPalette;
  data: PByte;
  len: LongInt;
  indices: PByte;
  idxCount: LongInt;
  row, col, dstX, dstY, idx: LongInt;
  cp, op: PByte;
begin
  fx := ReadU16(ctx);
  fy := ReadU16(ctx);
  fw := ReadU16(ctx);
  fh := ReadU16(ctx);
  flags := ReadByte(ctx);
  interlace := (flags and $40) <> 0;
  hasLct := (flags and $80) <> 0;

  lct.size := 0;
  if hasLct then begin
    lctSize := 1 shl ((flags and 7) + 1);
    ReadPalette(ctx, lct, lctSize);
  end;

  { A frame that does not cover the whole screen leaves transparent edges. }
  if (ctx.frameCount = 0)
    and ((fx <> 0) or (fy <> 0) or (fw <> ctx.width) or (fh <> ctx.height)) then
    ctx.hasAlpha := True;

  minCodeSize := ReadByte(ctx);

  if not wantPixels then begin
    SkipSubBlocks(ctx);
    Inc(ctx.frameCount);
    { Reset the graphic control for the next frame. }
    ctx.gceTransparent := False;
    ctx.gceDisposal := 0;
    ctx.gceDelay := 0;
    exit;
  end;

  if hasLct then pal := @lct
  else if ctx.hasGct then pal := @ctx.gct
  else Die('gif: image has no colour table');

  idxCount := fw * fh;
  if idxCount < 0 then Die('gif: bad frame size');
  if idxCount = 0 then indices := nil
  else begin
    indices := GetMem(idxCount);
    FillChar(indices^, idxCount, 0);
  end;

  data := nil;
  try
    ReadSubBlocks(ctx, data, len);
    if idxCount > 0 then
      LzwDecode(data, len, minCodeSize, indices, idxCount);

    { Save the canvas if this frame restores to it afterward. }
    if ctx.gceDisposal = 3 then
      Move(ctx.canvas^, ctx.saved^, Int64(ctx.width) * ctx.height * 4);

    { Composite the frame onto the canvas, honouring transparency and clipping
      to the logical screen. }
    for row := 0 to fh - 1 do begin
      if interlace then dstY := fy + InterlacedRow(fh, row)
      else dstY := fy + row;
      if (dstY < 0) or (dstY >= ctx.height) then continue;
      for col := 0 to fw - 1 do begin
        dstX := fx + col;
        if (dstX < 0) or (dstX >= ctx.width) then continue;
        idx := indices[row * fw + col];
        if ctx.gceTransparent and (idx = ctx.gceTransIndex) then continue;
        if idx >= pal^.size then Die('gif: colour index out of range');
        op := ctx.canvas + (Int64(dstY) * ctx.width + dstX) * 4;
        cp := @pal^.rgb[idx * 3];
        op[0] := cp[0];
        op[1] := cp[1];
        op[2] := cp[2];
        op[3] := 255;
      end;
    end;

    AppendFrame(ctx);

    { Apply this frame's disposal to the canvas for the next frame. }
    case ctx.gceDisposal of
      2: { Restore the frame rectangle to the (transparent) background. }
        for row := 0 to fh - 1 do begin
          dstY := fy + row;
          if (dstY < 0) or (dstY >= ctx.height) then continue;
          for col := 0 to fw - 1 do begin
            dstX := fx + col;
            if (dstX < 0) or (dstX >= ctx.width) then continue;
            op := ctx.canvas + (Int64(dstY) * ctx.width + dstX) * 4;
            op[0] := 0; op[1] := 0; op[2] := 0; op[3] := 0;
          end;
        end;
      3: Move(ctx.saved^, ctx.canvas^, Int64(ctx.width) * ctx.height * 4);
    end;
  finally
    if data <> nil then FreeMem(data);
    if indices <> nil then FreeMem(indices);
  end;

  { Reset the graphic control for the next frame. }
  ctx.gceTransparent := False;
  ctx.gceDisposal := 0;
  ctx.gceDelay := 0;
end;

{ ---- Extension blocks ---- }

procedure ReadGraphicControl(var ctx: TGif);
var
  sz, flags: LongInt;
begin
  sz := ReadByte(ctx);
  if sz < 4 then Die('gif: bad graphic control block');
  NeedBytes(ctx, sz);
  flags := ctx.input[ctx.pos];
  ctx.gceDisposal := (flags shr 2) and 7;
  ctx.gceTransparent := (flags and 1) <> 0;
  ctx.gceDelay := ctx.input[ctx.pos + 1] or (ctx.input[ctx.pos + 2] shl 8);
  ctx.gceTransIndex := ctx.input[ctx.pos + 3];
  if ctx.gceTransparent or (ctx.gceDisposal = 2) then ctx.hasAlpha := True;
  Inc(ctx.pos, sz);
  SkipSubBlocks(ctx);
end;

procedure ReadApplicationExt(var ctx: TGif);
var
  sz, i, bs: LongInt;
  id: array[0..10] of Byte;
  isNetscape: Boolean;
const
  NetscapeId: array[0..7] of Char = ('N', 'E', 'T', 'S', 'C', 'A', 'P', 'E');
begin
  sz := ReadByte(ctx);
  NeedBytes(ctx, sz);
  for i := 0 to 10 do
    if i < sz then id[i] := ctx.input[ctx.pos + i] else id[i] := 0;
  Inc(ctx.pos, sz);

  isNetscape := sz >= 8;
  if isNetscape then
    for i := 0 to 7 do
      if id[i] <> Byte(NetscapeId[i]) then isNetscape := False;

  if isNetscape then begin
    { Sub-blocks: the loop count rides in a block led by the byte 1. }
    repeat
      bs := ReadByte(ctx);
      if bs > 0 then begin
        NeedBytes(ctx, bs);
        if (bs >= 3) and (ctx.input[ctx.pos] = 1) then
          ctx.loopCount := ctx.input[ctx.pos + 1] or (ctx.input[ctx.pos + 2] shl 8);
        Inc(ctx.pos, bs);
      end;
    until bs = 0;
  end else
    SkipSubBlocks(ctx);
end;

procedure ReadExtension(var ctx: TGif);
var
  label_: LongInt;
begin
  label_ := ReadByte(ctx);
  case label_ of
    ExtGraphicCtl: ReadGraphicControl(ctx);
    ExtApplication: ReadApplicationExt(ctx);
    ExtComment, ExtPlainText: SkipSubBlocks(ctx);
  else
    { Unknown extension: its body is still a run of sub-blocks. }
    SkipSubBlocks(ctx);
  end;
end;

{ ---- Header and block walk ---- }

procedure ReadHeader(var ctx: TGif);
var
  i, flags, gctSize: LongInt;
begin
  NeedBytes(ctx, 6);
  if (ctx.input[0] <> Ord('G')) or (ctx.input[1] <> Ord('I'))
    or (ctx.input[2] <> Ord('F')) then Die('not a GIF file');
  if ctx.input[3] <> Ord('8') then Die('unsupported GIF version');
  if (ctx.input[4] <> Ord('7')) and (ctx.input[4] <> Ord('9')) then
    Die('unsupported GIF version');
  if ctx.input[5] <> Ord('a') then Die('unsupported GIF version');
  ctx.pos := 6;

  ctx.width := ReadU16(ctx);
  ctx.height := ReadU16(ctx);
  if (ctx.width <= 0) or (ctx.height <= 0) then Die('bad image dimensions');
  flags := ReadByte(ctx);
  ctx.bgIndex := ReadByte(ctx);
  i := ReadByte(ctx);           { pixel aspect ratio, ignored }
  if i < 0 then ;

  ctx.hasGct := (flags and $80) <> 0;
  if ctx.hasGct then begin
    gctSize := 1 shl ((flags and 7) + 1);
    ReadPalette(ctx, ctx.gct, gctSize);
  end;
end;

{ Walk every block. When wantPixels is false, image data is skipped and only the
  frame count and metadata are gathered. }
procedure WalkBlocks(var ctx: TGif; wantPixels: Boolean);
var
  sep: LongInt;
begin
  while True do begin
    if ctx.pos >= ctx.inputLen then break;  { tolerate a missing trailer }
    sep := ReadByte(ctx);
    case sep of
      BlockTrailer: break;
      BlockImage: ReadImage(ctx, wantPixels);
      BlockExtension: ReadExtension(ctx);
    else
      Die('gif: unknown block introducer');
    end;
  end;
  if ctx.frameCount = 0 then Die('gif: no image frames');
end;

{ ---- Channel conversion ---- }

function LumaByte(r, g, b: Byte): Byte;
begin
  LumaByte := Byte((LongInt(r) * 77 + LongInt(g) * 150 + LongInt(b) * 29) shr 8);
end;

{ Convert one RGBA frame to desired channels, with optional vertical flip, into
  dst (width*height*desired bytes). }
procedure ConvertFrame(src: PByte; width, height, desired: LongInt;
  flip: Boolean; dst: PByte);
var
  x, y, srcY: LongInt;
  s, d: PByte;
  r, g, b, a: Byte;
begin
  for y := 0 to height - 1 do begin
    if flip then srcY := height - 1 - y else srcY := y;
    s := src + Int64(srcY) * width * 4;
    d := dst + Int64(y) * width * desired;
    for x := 0 to width - 1 do begin
      r := s[0]; g := s[1]; b := s[2]; a := s[3];
      case desired of
        1: d[0] := LumaByte(r, g, b);
        2: begin d[0] := LumaByte(r, g, b); d[1] := a; end;
        3: begin d[0] := r; d[1] := g; d[2] := b; end;
        4: begin d[0] := r; d[1] := g; d[2] := b; d[3] := a; end;
      end;
      s := s + 4;
      d := d + desired;
    end;
  end;
end;

procedure PremultiplyAlpha8(buf: PByte; pixels, channels: LongInt);
var
  i, c, a: LongInt;
  p: PByte;
begin
  p := buf;
  for i := 0 to pixels - 1 do begin
    a := p[channels - 1];
    for c := 0 to channels - 2 do
      p[c] := Byte((LongInt(p[c]) * a + 127) div 255);
    p := p + channels;
  end;
end;

{ ---- Decode driver ---- }

{ Allocate the working canvas and clear it to transparent. }
procedure InitCanvas(var ctx: TGif);
var
  bytes: Int64;
begin
  bytes := Int64(ctx.width) * ctx.height * 4;
  if bytes > High(LongInt) then Die('gif: image too large');
  ctx.canvas := GetMem(LongInt(bytes));
  ctx.saved := GetMem(LongInt(bytes));
  FillChar(ctx.canvas^, LongInt(bytes), 0);
  FillChar(ctx.saved^, LongInt(bytes), 0);
end;

procedure CheckLimits(var ctx: TGif);
begin
  if (gMaxWidth > 0) and (ctx.width > gMaxWidth) then
    Die('image width exceeds configured limit');
  if (gMaxHeight > 0) and (ctx.height > gMaxHeight) then
    Die('image height exceeds configured limit');
  if (gMaxPixels > 0)
    and (Int64(ctx.width) * ctx.height > Int64(gMaxPixels)) then
    Die('image pixel count exceeds configured limit');
end;

{ Decode the whole file into ctx (canvas, frames, delays, metadata). maxFrames
  of 0 means all frames; a positive value stops after that many. }
procedure DecodeGif(var ctx: TGif; maxFrames: LongInt);
begin
  ReadHeader(ctx);
  CheckLimits(ctx);
  InitCanvas(ctx);
  if maxFrames <= 0 then
    WalkBlocks(ctx, True)
  else begin
    { Walk block by block, stopping once enough frames are composited. }
    while (ctx.pos < ctx.inputLen) and (ctx.frameCount < maxFrames) do begin
      case ReadByte(ctx) of
        BlockTrailer: break;
        BlockImage: ReadImage(ctx, True);
        BlockExtension: ReadExtension(ctx);
      else
        Die('gif: unknown block introducer');
      end;
    end;
    if ctx.frameCount = 0 then Die('gif: no image frames');
  end;
end;

{ Resolve the output channel count from the decoded image and the request. }
function ResolveChannels(var ctx: TGif; desiredChannels: LongInt): LongInt;
begin
  if (desiredChannels < 0) or (desiredChannels > 4) then
    Die('desiredChannels must be 0..4');
  if desiredChannels <> 0 then
    ResolveChannels := desiredChannels
  else if ctx.hasAlpha then
    ResolveChannels := 4
  else
    ResolveChannels := 3;
end;

procedure FreeContext(var ctx: TGif);
begin
  if ctx.canvas <> nil then begin FreeMem(ctx.canvas); ctx.canvas := nil; end;
  if ctx.saved <> nil then begin FreeMem(ctx.saved); ctx.saved := nil; end;
  if ctx.frames <> nil then begin FreeMem(ctx.frames); ctx.frames := nil; end;
  if ctx.delays <> nil then begin FreeMem(ctx.delays); ctx.delays := nil; end;
end;

{ Shared single-frame decode: returns frame 0 converted to the chosen channels. }
function DecodeFirstFrame(data: PByte; len: LongInt;
  out width, height, channels: LongInt; desiredChannels: LongInt): PByte;
var
  ctx: TGif;
  finalCh: LongInt;
  frameBytes: Int64;
begin
  FillChar(ctx, SizeOf(ctx), 0);
  ctx.input := data;
  ctx.inputLen := len;
  ctx.loopCount := 1;
  DecodeFirstFrame := nil;
  try
    DecodeGif(ctx, 1);
    finalCh := ResolveChannels(ctx, desiredChannels);
    frameBytes := Int64(ctx.width) * ctx.height * finalCh;
    if frameBytes > High(LongInt) then Die('gif: image too large');
    DecodeFirstFrame := GetMem(LongInt(frameBytes));
    ConvertFrame(ctx.frames, ctx.width, ctx.height, finalCh, gFlipVertical,
      DecodeFirstFrame);
    if gPremultiply and ((finalCh = 2) or (finalCh = 4)) then
      PremultiplyAlpha8(DecodeFirstFrame, ctx.width * ctx.height, finalCh);
    width := ctx.width;
    height := ctx.height;
    { Report the native channel count, as ppng does: the caller already knows
      the forced count it asked for. }
    if ctx.hasAlpha then channels := 4 else channels := 3;
  finally
    FreeContext(ctx);
  end;
end;

{ Shared animation decode: returns every frame converted to the chosen channels. }
function DecodeAnimation(data: PByte; len: LongInt;
  desiredChannels: LongInt): PPgifAnimation;
var
  ctx: TGif;
  finalCh, f: LongInt;
  frameBytes, total: Int64;
  anim: PPgifAnimation;
begin
  FillChar(ctx, SizeOf(ctx), 0);
  ctx.input := data;
  ctx.inputLen := len;
  ctx.loopCount := 1;
  DecodeAnimation := nil;
  anim := nil;
  try
    DecodeGif(ctx, 0);
    finalCh := ResolveChannels(ctx, desiredChannels);
    frameBytes := Int64(ctx.width) * ctx.height * finalCh;
    total := frameBytes * ctx.frameCount;
    if total > High(LongInt) then Die('gif: image too large');

    anim := PPgifAnimation(GetMem(SizeOf(TPgifAnimation)));
    FillChar(anim^, SizeOf(TPgifAnimation), 0);
    anim^.width := ctx.width;
    anim^.height := ctx.height;
    anim^.channels := finalCh;
    anim^.frameCount := ctx.frameCount;
    anim^.loopCount := ctx.loopCount;
    anim^.pixels := GetMem(LongInt(total));
    anim^.delays := PLongInt(GetMem(ctx.frameCount * SizeOf(LongInt)));

    for f := 0 to ctx.frameCount - 1 do begin
      ConvertFrame(ctx.frames + Int64(f) * ctx.width * ctx.height * 4,
        ctx.width, ctx.height, finalCh, gFlipVertical,
        anim^.pixels + Int64(f) * frameBytes);
      anim^.delays[f] := ctx.delays[f];
      if gPremultiply and ((finalCh = 2) or (finalCh = 4)) then
        PremultiplyAlpha8(anim^.pixels + Int64(f) * frameBytes,
          ctx.width * ctx.height, finalCh);
    end;
    DecodeAnimation := anim;
    anim := nil;
  finally
    FreeContext(ctx);
    if anim <> nil then PgifFreeAnimation(anim);
  end;
end;

{ ---- Whole-file reader ---- }

function ReadFileBytes(const fileName: String; out len: LongInt): PByte;
var
  f: File;
  got: LongInt;
begin
  ReadFileBytes := nil;
  len := 0;
  Assign(f, fileName);
  {$I-} Reset(f, 1); {$I+}
  if IOResult <> 0 then exit;
  len := FileSize(f);
  if len < 0 then begin Close(f); len := 0; exit; end;
  if len = 0 then begin Close(f); exit; end;
  ReadFileBytes := GetMem(len);
  {$I-} BlockRead(f, ReadFileBytes^, len, got); {$I+}
  Close(f);
  if (IOResult <> 0) or (got <> len) then begin
    FreeMem(ReadFileBytes);
    ReadFileBytes := nil;
    len := 0;
  end;
end;

{ Write len bytes to fileName, replacing it. Returns False on any I/O error. }
function WriteFileBytes(const fileName: String; data: PByte; len: LongInt): Boolean;
var
  f: File;
begin
  WriteFileBytes := False;
  Assign(f, fileName);
  {$I-} Rewrite(f, 1); {$I+}
  if IOResult <> 0 then exit;
  if len > 0 then begin {$I-} BlockWrite(f, data^, len); {$I+} end;
  if IOResult <> 0 then begin Close(f); exit; end;
  {$I-} Close(f); {$I+}
  WriteFileBytes := IOResult = 0;
end;

{ ---- GIF writing ---- }

{ A growable byte buffer for building a GIF in memory. }
type
  TGifWriter = record
    buf: PByte;
    cap: LongInt;
    len: LongInt;
  end;

procedure WInit(out w: TGifWriter; capHint: LongInt);
begin
  if capHint < 256 then capHint := 256;
  w.buf := GetMem(capHint);
  w.cap := capHint;
  w.len := 0;
end;

procedure WFree(var w: TGifWriter);
begin
  if w.buf <> nil then begin FreeMem(w.buf); w.buf := nil; end;
  w.cap := 0;
  w.len := 0;
end;

procedure WNeed(var w: TGifWriter; extra: LongInt);
var
  p: PByte;
  newCap: LongInt;
begin
  if w.len + extra <= w.cap then exit;
  newCap := w.cap;
  while newCap < w.len + extra do newCap := newCap * 2;
  p := GetMem(newCap);
  if w.len > 0 then Move(w.buf^, p^, w.len);
  FreeMem(w.buf);
  w.buf := p;
  w.cap := newCap;
end;

procedure WByte(var w: TGifWriter; b: Byte);
begin
  WNeed(w, 1);
  w.buf[w.len] := b;
  Inc(w.len);
end;

procedure WU16(var w: TGifWriter; v: LongInt);
begin
  WByte(w, Byte(v and $FF));
  WByte(w, Byte((v shr 8) and $FF));
end;

procedure WBytes(var w: TGifWriter; data: PByte; n: LongInt);
begin
  if n <= 0 then exit;
  WNeed(w, n);
  Move(data^, (w.buf + w.len)^, n);
  Inc(w.len, n);
end;

{ The fewest bits a code needs to name any of count palette entries, floored at
  2 as GIF requires. This is the LZW minimum code size and fixes the padded
  colour-table size at 1 shl result. }
function MinCodeSizeFor(count: LongInt): LongInt;
var
  bits: LongInt;
begin
  bits := 2;
  while (1 shl bits) < count do Inc(bits);
  MinCodeSizeFor := bits;
end;

{ Append the image data block: the minimum-code-size byte, the LZW stream split
  into sub-blocks of at most 255 bytes, and the zero terminator. }
procedure WriteImageData(var w: TGifWriter; indices: PByte; count, minCodeSize: LongInt);
var
  stream: PByte;
  streamLen, pos, chunk: LongInt;
begin
  WByte(w, Byte(minCodeSize));
  stream := PlzwEncode(LzwGifConfig(minCodeSize), indices, count, streamLen);
  if stream = nil then Die(PlzwFailureReason);
  try
    pos := 0;
    while pos < streamLen do begin
      chunk := streamLen - pos;
      if chunk > 255 then chunk := 255;
      WByte(w, Byte(chunk));
      WBytes(w, stream + pos, chunk);
      Inc(pos, chunk);
    end;
  finally
    PlzwFree(stream);
  end;
  WByte(w, 0);   { block terminator }
end;

{ Build a whole single-frame GIF89a into w. palette is paletteCount RGB triples;
  the global colour table is padded with zeros to 1 shl minCodeSize entries. }
procedure WriteGif(var w: TGifWriter; width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount, transparentIndex: LongInt);
var
  minCodeSize, tableSize, i, count: LongInt;
begin
  if (width <= 0) or (height <= 0) then Die('gif: bad image dimensions');
  if (paletteCount < 1) or (paletteCount > 256) then
    Die('gif: palette size out of range');
  if (transparentIndex >= paletteCount)
    or (transparentIndex < -1) then Die('gif: transparent index out of range');
  count := width * height;
  if count <= 0 then Die('gif: image too large');
  for i := 0 to count - 1 do
    if indices[i] >= paletteCount then Die('gif: colour index out of range');

  minCodeSize := MinCodeSizeFor(paletteCount);
  tableSize := 1 shl minCodeSize;

  { Header and logical screen descriptor. }
  WByte(w, Ord('G')); WByte(w, Ord('I')); WByte(w, Ord('F'));
  WByte(w, Ord('8')); WByte(w, Ord('9')); WByte(w, Ord('a'));
  WU16(w, width);
  WU16(w, height);
  { Packed: global table present, colour resolution = minCodeSize-1, no sort,
    global table size = minCodeSize-1 (so 1 shl minCodeSize entries). }
  WByte(w, Byte($80 or ((minCodeSize - 1) shl 4) or (minCodeSize - 1)));
  if transparentIndex >= 0 then WByte(w, Byte(transparentIndex))
  else WByte(w, 0);                 { background colour index }
  WByte(w, 0);                      { pixel aspect ratio }

  { Global colour table, padded to the table size with zeros. }
  WBytes(w, palette, paletteCount * 3);
  for i := paletteCount to tableSize - 1 do begin
    WByte(w, 0); WByte(w, 0); WByte(w, 0);
  end;

  { Graphic control extension, only when a colour is transparent. }
  if transparentIndex >= 0 then begin
    WByte(w, BlockExtension);
    WByte(w, ExtGraphicCtl);
    WByte(w, 4);                    { block size }
    WByte(w, 1);                    { packed: transparency flag set, no disposal }
    WU16(w, 0);                     { delay }
    WByte(w, Byte(transparentIndex));
    WByte(w, 0);                    { sub-block terminator }
  end;

  { Image descriptor, covering the whole screen, no local table, no interlace. }
  WByte(w, BlockImage);
  WU16(w, 0); WU16(w, 0);
  WU16(w, width); WU16(w, height);
  WByte(w, 0);

  WriteImageData(w, indices, count, minCodeSize);

  WByte(w, BlockTrailer);
end;

{ Build the GIF in a growable buffer and hand a trimmed copy to the caller, or
  nil with a reason set if WriteGif rejects the arguments. }
function EmitGifToMemory(width, height: LongInt; indices, palette: PByte;
  paletteCount, transparentIndex: LongInt; out outLen: LongInt): PByte;
var
  w: TGifWriter;
begin
  outLen := 0;
  EmitGifToMemory := nil;
  WInit(w, 1024);
  try
    try
      WriteGif(w, width, height, indices, palette, paletteCount, transparentIndex);
      EmitGifToMemory := GetMem(w.len);
      Move(w.buf^, EmitGifToMemory^, w.len);
      outLen := w.len;
    except
      on e: Exception do begin
        gReason := e.Message;
        EmitGifToMemory := nil;
        outLen := 0;
      end;
    end;
  finally
    WFree(w);
  end;
end;

{ ---- Colour quantisation (for the RGB/RGBA writer) ---- }

const
  QBits = 5;                            { bits per channel in the histogram }
  QLevels = 1 shl QBits;                { 32 }
  QBuckets = QLevels * QLevels * QLevels;  { 32768 }
  AlphaCutoff = 128;                    { below this an alpha is transparent }

type
  { One occupied histogram cell: a 15-bit colour box with its pixel count and
    the full-precision channel sums, so a merged box averages accurately. }
  TQCell = record
    bucket: LongInt;
    sumR, sumG, sumB, count: LongInt;
    r, g, b: Byte;
  end;
  TQCellArray = array of TQCell;

{ Pull one pixel's colour and alpha out of the source layout. }
procedure GetPixel(pixels: PByte; channels, i: LongInt; out r, g, b, a: Byte);
var
  p: PByte;
begin
  p := pixels + Int64(i) * channels;
  case channels of
    1: begin r := p[0]; g := p[0]; b := p[0]; a := 255; end;
    2: begin r := p[0]; g := p[0]; b := p[0]; a := p[1]; end;
    3: begin r := p[0]; g := p[1]; b := p[2]; a := 255; end;
  else begin r := p[0]; g := p[1]; b := p[2]; a := p[3]; end;
  end;
end;

function BucketOf(r, g, b: Byte): LongInt;
begin
  BucketOf := ((LongInt(r) shr (8 - QBits)) shl (2 * QBits))
    or ((LongInt(g) shr (8 - QBits)) shl QBits)
    or (LongInt(b) shr (8 - QBits));
end;

{ Sort cells[lo..hi] in place by one channel (0=r, 1=g, 2=b), a plain
  quicksort with an insertion-sort tail for small ranges. }
procedure SortCells(var cells: TQCellArray; lo, hi, channel: LongInt);
var
  i, j: LongInt;
  pivot: Byte;
  tmp: TQCell;

  function Key(const c: TQCell): Byte;
  begin
    case channel of
      0: Key := c.r;
      1: Key := c.g;
    else Key := c.b;
    end;
  end;

begin
  while hi - lo > 12 do begin
    pivot := Key(cells[(lo + hi) div 2]);
    i := lo;
    j := hi;
    repeat
      while Key(cells[i]) < pivot do Inc(i);
      while Key(cells[j]) > pivot do Dec(j);
      if i <= j then begin
        tmp := cells[i]; cells[i] := cells[j]; cells[j] := tmp;
        Inc(i); Dec(j);
      end;
    until i > j;
    { Recurse into the smaller side, loop on the larger, to bound depth. }
    if (j - lo) < (hi - i) then begin
      SortCells(cells, lo, j, channel);
      lo := i;
    end else begin
      SortCells(cells, i, hi, channel);
      hi := j;
    end;
  end;
  for i := lo + 1 to hi do begin
    tmp := cells[i];
    j := i - 1;
    while (j >= lo) and (Key(cells[j]) > Key(tmp)) do begin
      cells[j + 1] := cells[j];
      Dec(j);
    end;
    cells[j + 1] := tmp;
  end;
end;

{ Reduce the occupied cells to at most maxColors boxes by median cut, writing
  each box's average colour into palette and recording, for every cell, the box
  (palette index) it fell in through bucketToPal. Returns the box count. }
function MedianCut(var cells: TQCellArray; cellCount, maxColors: LongInt;
  palette: PByte; bucketToPal: PLongInt): LongInt;
var
  boxLo, boxHi: array of LongInt;
  nboxes, best, bestSpread, b, i, c: LongInt;
  lo, hi, ch, mn, mx, spread, half, acc, mid: LongInt;
  rmn, rmx, gmn, gmx, bmn, bmx: LongInt;
  sumR, sumG, sumB, cnt: LongInt;
begin
  SetLength(boxLo, maxColors);
  SetLength(boxHi, maxColors);
  boxLo[0] := 0;
  boxHi[0] := cellCount - 1;
  nboxes := 1;

  while nboxes < maxColors do begin
    { Pick the widest splittable box, measuring spread on its best channel. }
    best := -1;
    bestSpread := -1;
    for b := 0 to nboxes - 1 do begin
      if boxHi[b] <= boxLo[b] then continue;
      rmn := 256; rmx := -1; gmn := 256; gmx := -1; bmn := 256; bmx := -1;
      for i := boxLo[b] to boxHi[b] do begin
        if cells[i].r < rmn then rmn := cells[i].r;
        if cells[i].r > rmx then rmx := cells[i].r;
        if cells[i].g < gmn then gmn := cells[i].g;
        if cells[i].g > gmx then gmx := cells[i].g;
        if cells[i].b < bmn then bmn := cells[i].b;
        if cells[i].b > bmx then bmx := cells[i].b;
      end;
      spread := rmx - rmn;
      if (gmx - gmn) > spread then spread := gmx - gmn;
      if (bmx - bmn) > spread then spread := bmx - bmn;
      if spread > bestSpread then begin bestSpread := spread; best := b; end;
    end;
    if best < 0 then break;   { every box is a single cell }

    lo := boxLo[best];
    hi := boxHi[best];
    rmn := 256; rmx := -1; gmn := 256; gmx := -1; bmn := 256; bmx := -1;
    for i := lo to hi do begin
      if cells[i].r < rmn then rmn := cells[i].r;
      if cells[i].r > rmx then rmx := cells[i].r;
      if cells[i].g < gmn then gmn := cells[i].g;
      if cells[i].g > gmx then gmx := cells[i].g;
      if cells[i].b < bmn then bmn := cells[i].b;
      if cells[i].b > bmx then bmx := cells[i].b;
    end;
    ch := 0; mn := rmn; mx := rmx;
    if (gmx - gmn) > (mx - mn) then begin ch := 1; mn := gmn; mx := gmx; end;
    if (bmx - bmn) > (mx - mn) then begin ch := 2; mn := bmn; mx := bmx; end;

    SortCells(cells, lo, hi, ch);

    { Split where the running pixel count passes half the box. }
    half := 0;
    for i := lo to hi do half := half + cells[i].count;
    half := half div 2;
    acc := 0;
    mid := lo;
    for i := lo to hi - 1 do begin
      acc := acc + cells[i].count;
      if acc >= half then begin mid := i; break; end;
      mid := i;
    end;
    if mid >= hi then mid := hi - 1;   { keep both halves non-empty }

    boxHi[best] := mid;
    boxLo[nboxes] := mid + 1;
    boxHi[nboxes] := hi;
    Inc(nboxes);
  end;

  { Emit each box's average colour and tag its cells with the palette index. }
  for b := 0 to nboxes - 1 do begin
    sumR := 0; sumG := 0; sumB := 0; cnt := 0;
    for i := boxLo[b] to boxHi[b] do begin
      sumR := sumR + cells[i].sumR;
      sumG := sumG + cells[i].sumG;
      sumB := sumB + cells[i].sumB;
      cnt := cnt + cells[i].count;
      bucketToPal[cells[i].bucket] := b;
    end;
    if cnt = 0 then cnt := 1;
    palette[b * 3] := Byte((sumR + cnt div 2) div cnt);
    palette[b * 3 + 1] := Byte((sumG + cnt div 2) div cnt);
    palette[b * 3 + 2] := Byte((sumB + cnt div 2) div cnt);
  end;
  c := nboxes;
  MedianCut := c;
end;

{ Reduce pixels to palette indices. Allocates indices (width*height) and palette
  (768 bytes); the caller frees both. palCount is the number of palette entries
  used and transIndex the transparent entry, or -1 when the image is opaque. }
procedure QuantizeToIndexed(pixels: PByte; width, height, channels: LongInt;
  out indices: PByte; out palette: PByte; out palCount, transIndex: LongInt);
var
  count, i, available, exactCount, color, slot, probe: LongInt;
  r, g, b, a: Byte;
  needsTrans, exact: Boolean;
  hashKey: array of LongInt;   { colour+1, 0 = empty }
  hashVal: array of LongInt;   { palette index }
  hashCap, hashMask: LongInt;
  cells: TQCellArray;
  cellCount: LongInt;
  cellOf: PLongInt;            { bucket -> cell index, -1 = empty }
  bucketToPal: PLongInt;       { bucket -> palette index }
  bucket: LongInt;
begin
  count := width * height;
  indices := GetMem(count);
  palette := GetMem(256 * 3);
  FillChar(palette^, 256 * 3, 0);

  { A transparent slot is needed only if some pixel is see-through. }
  needsTrans := False;
  if channels in [2, 4] then
    for i := 0 to count - 1 do begin
      GetPixel(pixels, channels, i, r, g, b, a);
      if a < AlphaCutoff then begin needsTrans := True; break; end;
    end;
  available := 256;
  if needsTrans then Dec(available);

  { First try an exact palette: works when the opaque pixels use at most
    "available" distinct colours, and is then lossless. }
  hashCap := 1024;
  hashMask := hashCap - 1;
  SetLength(hashKey, hashCap);
  SetLength(hashVal, hashCap);
  exact := True;
  exactCount := 0;
  for i := 0 to count - 1 do begin
    GetPixel(pixels, channels, i, r, g, b, a);
    if (channels in [2, 4]) and (a < AlphaCutoff) then continue;
    color := (LongInt(r) shl 16) or (LongInt(g) shl 8) or b;
    probe := (color xor (color shr 7) xor (color shr 14)) and hashMask;
    while (hashKey[probe] <> 0) and (hashKey[probe] <> color + 1) do
      probe := (probe + 1) and hashMask;
    if hashKey[probe] = 0 then begin
      if exactCount >= available then begin exact := False; break; end;
      hashKey[probe] := color + 1;
      hashVal[probe] := exactCount;
      palette[exactCount * 3] := r;
      palette[exactCount * 3 + 1] := g;
      palette[exactCount * 3 + 2] := b;
      Inc(exactCount);
    end;
  end;

  if exact then begin
    palCount := exactCount;
    for i := 0 to count - 1 do begin
      GetPixel(pixels, channels, i, r, g, b, a);
      if (channels in [2, 4]) and (a < AlphaCutoff) then begin
        indices[i] := 0;   { fixed up to transIndex below }
        continue;
      end;
      color := (LongInt(r) shl 16) or (LongInt(g) shl 8) or b;
      probe := (color xor (color shr 7) xor (color shr 14)) and hashMask;
      while hashKey[probe] <> color + 1 do probe := (probe + 1) and hashMask;
      indices[i] := Byte(hashVal[probe]);
    end;
  end else begin
    { Too many colours: build the 15-bit histogram and median-cut it. }
    cellOf := GetMem(QBuckets * SizeOf(LongInt));
    bucketToPal := GetMem(QBuckets * SizeOf(LongInt));
    try
      for i := 0 to QBuckets - 1 do cellOf[i] := -1;
      SetLength(cells, 0);
      cellCount := 0;
      for i := 0 to count - 1 do begin
        GetPixel(pixels, channels, i, r, g, b, a);
        if (channels in [2, 4]) and (a < AlphaCutoff) then continue;
        bucket := BucketOf(r, g, b);
        slot := cellOf[bucket];
        if slot < 0 then begin
          slot := cellCount;
          cellOf[bucket] := slot;
          if cellCount >= Length(cells) then begin
            if Length(cells) = 0 then SetLength(cells, 256)
            else SetLength(cells, Length(cells) * 2);
          end;
          cells[slot].bucket := bucket;
          cells[slot].sumR := 0; cells[slot].sumG := 0; cells[slot].sumB := 0;
          cells[slot].count := 0;
          Inc(cellCount);
        end;
        Inc(cells[slot].sumR, r);
        Inc(cells[slot].sumG, g);
        Inc(cells[slot].sumB, b);
        Inc(cells[slot].count);
      end;

      if cellCount = 0 then
        palCount := 0   { fully transparent image; only the trans slot remains }
      else begin
        for i := 0 to cellCount - 1 do begin
          cells[i].r := Byte((cells[i].sumR + cells[i].count div 2) div cells[i].count);
          cells[i].g := Byte((cells[i].sumG + cells[i].count div 2) div cells[i].count);
          cells[i].b := Byte((cells[i].sumB + cells[i].count div 2) div cells[i].count);
        end;
        palCount := MedianCut(cells, cellCount, available, palette, bucketToPal);
      end;

      for i := 0 to count - 1 do begin
        GetPixel(pixels, channels, i, r, g, b, a);
        if (channels in [2, 4]) and (a < AlphaCutoff) then begin
          indices[i] := 0;
          continue;
        end;
        indices[i] := Byte(bucketToPal[BucketOf(r, g, b)]);
      end;
    finally
      FreeMem(cellOf);
      FreeMem(bucketToPal);
    end;
  end;

  { Append the transparent entry and point every transparent pixel at it. }
  if needsTrans then begin
    transIndex := palCount;
    palette[transIndex * 3] := 0;
    palette[transIndex * 3 + 1] := 0;
    palette[transIndex * 3 + 2] := 0;
    Inc(palCount);
    for i := 0 to count - 1 do begin
      GetPixel(pixels, channels, i, r, g, b, a);
      if a < AlphaCutoff then indices[i] := Byte(transIndex);
    end;
  end else
    transIndex := -1;

  if palCount = 0 then palCount := 1;   { a GIF needs at least one colour }
end;

{ ---- GIF animation writing ---- }

type
  { One frame reduced to a palette, held through the two passes the animation
    writer makes: one to quantise and learn whether any frame is transparent,
    one to emit. }
  TQFrame = record
    indices, palette: PByte;
    palCount, transIndex: LongInt;
  end;

{ Append one animation frame: its graphic-control extension (disposal, delay,
  and transparency), then a full-screen image descriptor with a local colour
  table and the LZW data. }
procedure WriteAnimFrame(var w: TGifWriter; width, height: LongInt;
  const fr: TQFrame; delay, disposal: LongInt);
var
  minCodeSize, tableSize, i: LongInt;
  flags: Byte;
begin
  minCodeSize := MinCodeSizeFor(fr.palCount);
  tableSize := 1 shl minCodeSize;

  { Graphic control extension. }
  WByte(w, BlockExtension);
  WByte(w, ExtGraphicCtl);
  WByte(w, 4);
  flags := Byte((disposal shl 2));
  if fr.transIndex >= 0 then flags := flags or 1;
  WByte(w, flags);
  WU16(w, delay);
  if fr.transIndex >= 0 then WByte(w, Byte(fr.transIndex)) else WByte(w, 0);
  WByte(w, 0);

  { Image descriptor with a local colour table. }
  WByte(w, BlockImage);
  WU16(w, 0); WU16(w, 0);
  WU16(w, width); WU16(w, height);
  WByte(w, Byte($80 or (minCodeSize - 1)));   { LCT present, its size }

  WBytes(w, fr.palette, fr.palCount * 3);
  for i := fr.palCount to tableSize - 1 do begin
    WByte(w, 0); WByte(w, 0); WByte(w, 0);
  end;

  WriteImageData(w, fr.indices, width * height, minCodeSize);
end;

{ Build a whole multi-frame GIF89a into w. }
procedure WriteAnimation(var w: TGifWriter; anim: PPgifAnimation);
var
  frames: array of TQFrame;
  width, height, channels, n, f, disposal, delay: LongInt;
  frameBytes: Int64;
  anyTrans: Boolean;
begin
  width := anim^.width;
  height := anim^.height;
  channels := anim^.channels;
  n := anim^.frameCount;
  if (width <= 0) or (height <= 0) then Die('gif: bad image dimensions');
  if (channels < 1) or (channels > 4) then Die('gif: channels must be 1..4');
  if n < 1 then Die('gif: no image frames');
  if anim^.pixels = nil then Die('gif: empty input');
  frameBytes := Int64(width) * height * channels;

  SetLength(frames, n);
  for f := 0 to n - 1 do begin frames[f].indices := nil; frames[f].palette := nil; end;
  try
    anyTrans := False;
    for f := 0 to n - 1 do begin
      QuantizeToIndexed(anim^.pixels + Int64(f) * frameBytes, width, height,
        channels, frames[f].indices, frames[f].palette,
        frames[f].palCount, frames[f].transIndex);
      if frames[f].transIndex >= 0 then anyTrans := True;
    end;
    { Full composited frames replay correctly either by overwriting opaque
      pixels (do not dispose) or, when transparency is in play, by clearing the
      canvas between frames (restore to background). }
    if anyTrans then disposal := 2 else disposal := 0;

    { Header and logical screen descriptor, no global colour table. }
    WByte(w, Ord('G')); WByte(w, Ord('I')); WByte(w, Ord('F'));
    WByte(w, Ord('8')); WByte(w, Ord('9')); WByte(w, Ord('a'));
    WU16(w, width);
    WU16(w, height);
    WByte(w, $70);     { no GCT, 8-bit colour resolution }
    WByte(w, 0);       { background colour index }
    WByte(w, 0);       { pixel aspect ratio }

    { NETSCAPE loop extension, unless the single-iteration default applies. }
    if anim^.loopCount <> 1 then begin
      WByte(w, BlockExtension);
      WByte(w, ExtApplication);
      WByte(w, 11);
      WBytes(w, PByte(PChar('NETSCAPE2.0')), 11);
      WByte(w, 3);     { sub-block length }
      WByte(w, 1);     { loop sub-block id }
      WU16(w, anim^.loopCount);
      WByte(w, 0);     { terminator }
    end;

    for f := 0 to n - 1 do begin
      if anim^.delays <> nil then delay := anim^.delays[f] else delay := 0;
      WriteAnimFrame(w, width, height, frames[f], delay, disposal);
    end;

    WByte(w, BlockTrailer);
  finally
    for f := 0 to n - 1 do begin
      if frames[f].indices <> nil then FreeMem(frames[f].indices);
      if frames[f].palette <> nil then FreeMem(frames[f].palette);
    end;
  end;
end;

{ ---- Public API ---- }

function PgifLoadFromMemory(data: PByte; len: LongInt;
  out width, height, channels: LongInt; desiredChannels: LongInt): PByte;
begin
  gReason := '';
  if (data = nil) or (len <= 0) then begin
    gReason := 'empty input';
    exit(nil);
  end;
  try
    PgifLoadFromMemory := DecodeFirstFrame(data, len, width, height, channels,
      desiredChannels);
  except
    on e: Exception do begin
      gReason := e.Message;
      PgifLoadFromMemory := nil;
    end;
  end;
end;

function PgifLoad(const fileName: String;
  out width, height, channels: LongInt; desiredChannels: LongInt): PByte;
var
  buf: PByte;
  len: LongInt;
begin
  gReason := '';
  buf := ReadFileBytes(fileName, len);
  if buf = nil then begin
    gReason := 'cannot read file';
    exit(nil);
  end;
  try
    try
      PgifLoad := DecodeFirstFrame(buf, len, width, height, channels,
        desiredChannels);
    except
      on e: Exception do begin
        gReason := e.Message;
        PgifLoad := nil;
      end;
    end;
  finally
    FreeMem(buf);
  end;
end;

function PgifLoadAnimationFromMemory(data: PByte; len: LongInt;
  desiredChannels: LongInt): PPgifAnimation;
begin
  gReason := '';
  if (data = nil) or (len <= 0) then begin
    gReason := 'empty input';
    exit(nil);
  end;
  try
    PgifLoadAnimationFromMemory := DecodeAnimation(data, len, desiredChannels);
  except
    on e: Exception do begin
      gReason := e.Message;
      PgifLoadAnimationFromMemory := nil;
    end;
  end;
end;

function PgifLoadAnimation(const fileName: String;
  desiredChannels: LongInt): PPgifAnimation;
var
  buf: PByte;
  len: LongInt;
begin
  gReason := '';
  buf := ReadFileBytes(fileName, len);
  if buf = nil then begin
    gReason := 'cannot read file';
    exit(nil);
  end;
  try
    try
      PgifLoadAnimation := DecodeAnimation(buf, len, desiredChannels);
    except
      on e: Exception do begin
        gReason := e.Message;
        PgifLoadAnimation := nil;
      end;
    end;
  finally
    FreeMem(buf);
  end;
end;

function PgifInfoFromMemory(data: PByte; len: LongInt;
  out width, height, channels, frameCount: LongInt): Boolean;
var
  ctx: TGif;
begin
  gReason := '';
  if (data = nil) or (len <= 0) then begin
    gReason := 'empty input';
    exit(False);
  end;
  FillChar(ctx, SizeOf(ctx), 0);
  ctx.input := data;
  ctx.inputLen := len;
  ctx.loopCount := 1;
  try
    ReadHeader(ctx);
    WalkBlocks(ctx, False);
    width := ctx.width;
    height := ctx.height;
    if ctx.hasAlpha then channels := 4 else channels := 3;
    frameCount := ctx.frameCount;
    PgifInfoFromMemory := True;
  except
    on e: Exception do begin
      gReason := e.Message;
      PgifInfoFromMemory := False;
    end;
  end;
  FreeContext(ctx);
end;

function PgifInfo(const fileName: String;
  out width, height, channels, frameCount: LongInt): Boolean;
var
  buf: PByte;
  len: LongInt;
begin
  gReason := '';
  buf := ReadFileBytes(fileName, len);
  if buf = nil then begin
    gReason := 'cannot read file';
    exit(False);
  end;
  try
    PgifInfo := PgifInfoFromMemory(buf, len, width, height, channels, frameCount);
  finally
    FreeMem(buf);
  end;
end;

function PgifWriteIndexedToMemory(width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount: LongInt;
  transparentIndex: LongInt; out outLen: LongInt): PByte;
begin
  gReason := '';
  outLen := 0;
  PgifWriteIndexedToMemory := nil;
  if (indices = nil) or (palette = nil) then begin
    gReason := 'empty input';
    exit;
  end;
  PgifWriteIndexedToMemory := EmitGifToMemory(width, height, indices, palette,
    paletteCount, transparentIndex, outLen);
end;

function PgifWriteToMemory(width, height, channels: LongInt; pixels: PByte;
  out outLen: LongInt): PByte;
var
  indices, palette: PByte;
  palCount, transIndex: LongInt;
begin
  gReason := '';
  outLen := 0;
  PgifWriteToMemory := nil;
  if pixels = nil then begin gReason := 'empty input'; exit; end;
  if (channels < 1) or (channels > 4) then begin
    gReason := 'gif: channels must be 1..4';
    exit;
  end;
  if (width <= 0) or (height <= 0) then begin
    gReason := 'gif: bad image dimensions';
    exit;
  end;
  if Int64(width) * height > High(LongInt) then begin
    gReason := 'gif: image too large';
    exit;
  end;
  indices := nil;
  palette := nil;
  try
    QuantizeToIndexed(pixels, width, height, channels, indices, palette,
      palCount, transIndex);
    PgifWriteToMemory := EmitGifToMemory(width, height, indices, palette,
      palCount, transIndex, outLen);
  finally
    if indices <> nil then FreeMem(indices);
    if palette <> nil then FreeMem(palette);
  end;
end;

function PgifWrite(const fileName: String; width, height, channels: LongInt;
  pixels: PByte): Boolean;
var
  buf: PByte;
  len: LongInt;
begin
  PgifWrite := False;
  buf := PgifWriteToMemory(width, height, channels, pixels, len);
  if buf = nil then exit;
  try
    if WriteFileBytes(fileName, buf, len) then
      PgifWrite := True
    else
      gReason := 'cannot write file';
  finally
    FreeMem(buf);
  end;
end;

function PgifWriteIndexed(const fileName: String; width, height: LongInt;
  indices: PByte; palette: PByte; paletteCount: LongInt;
  transparentIndex: LongInt): Boolean;
var
  buf: PByte;
  len: LongInt;
begin
  PgifWriteIndexed := False;
  buf := PgifWriteIndexedToMemory(width, height, indices, palette, paletteCount,
    transparentIndex, len);
  if buf = nil then exit;
  try
    if WriteFileBytes(fileName, buf, len) then
      PgifWriteIndexed := True
    else
      gReason := 'cannot write file';
  finally
    FreeMem(buf);
  end;
end;

function PgifWriteAnimationToMemory(anim: PPgifAnimation;
  out outLen: LongInt): PByte;
var
  w: TGifWriter;
begin
  gReason := '';
  outLen := 0;
  PgifWriteAnimationToMemory := nil;
  if anim = nil then begin gReason := 'empty input'; exit; end;
  WInit(w, 1024);
  try
    try
      WriteAnimation(w, anim);
      PgifWriteAnimationToMemory := GetMem(w.len);
      Move(w.buf^, PgifWriteAnimationToMemory^, w.len);
      outLen := w.len;
    except
      on e: Exception do begin
        gReason := e.Message;
        PgifWriteAnimationToMemory := nil;
        outLen := 0;
      end;
    end;
  finally
    WFree(w);
  end;
end;

function PgifWriteAnimation(const fileName: String; anim: PPgifAnimation): Boolean;
var
  buf: PByte;
  len: LongInt;
begin
  PgifWriteAnimation := False;
  buf := PgifWriteAnimationToMemory(anim, len);
  if buf = nil then exit;
  try
    if WriteFileBytes(fileName, buf, len) then
      PgifWriteAnimation := True
    else
      gReason := 'cannot write file';
  finally
    FreeMem(buf);
  end;
end;

procedure PgifSetLimits(maxWidth, maxHeight, maxPixels: LongInt);
begin
  gMaxWidth := maxWidth;
  gMaxHeight := maxHeight;
  gMaxPixels := maxPixels;
end;

procedure PgifSetFlipVertically(flip: Boolean);
begin
  gFlipVertical := flip;
end;

procedure PgifSetPremultiplyAlpha(premultiply: Boolean);
begin
  gPremultiply := premultiply;
end;

procedure PgifFree(pixels: PByte);
begin
  if pixels <> nil then FreeMem(pixels);
end;

procedure PgifFreeAnimation(anim: PPgifAnimation);
begin
  if anim = nil then exit;
  if anim^.pixels <> nil then FreeMem(anim^.pixels);
  if anim^.delays <> nil then FreeMem(anim^.delays);
  FreeMem(anim);
end;

function PgifFailureReason: String;
begin
  PgifFailureReason := gReason;
end;

{ ---- Interlaced row mapping ---- }

{ Map the y-th stored row of an interlaced frame of the given height to its
  destination row. GIF interlacing has four passes: rows 0,8,16..; 4,12,20..;
  2,6,10..; then 1,3,5.. }
function InterlacedRow(height, y: LongInt): LongInt;
var
  pass, count, offset: LongInt;
begin
  offset := y;
  for pass := 0 to 3 do begin
    count := (height - InterlaceStart[pass] + InterlaceStep[pass] - 1)
      div InterlaceStep[pass];
    if count < 0 then count := 0;
    if offset < count then begin
      InterlacedRow := InterlaceStart[pass] + offset * InterlaceStep[pass];
      exit;
    end;
    offset := offset - count;
  end;
  InterlacedRow := y;  { should not happen }
end;

end.
</content>
