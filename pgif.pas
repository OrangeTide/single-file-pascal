{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 27, 2026 }
unit pgif;
{** Single file GIF loader, a companion to ppng, inspired by stb_image.h.
  Decodes the GIF87a and GIF89a formats: the global and local colour tables,
  LZW image data, interlacing, the graphic-control transparency and frame
  disposal methods, and the NETSCAPE loop extension. Frames come back fully
  composited onto the logical screen as a flat 8-bit-per-channel buffer. The API
  is flat and returns nil on failure rather than raising; a per-thread reason
  string explains the last failure. See README.md for the contract. }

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

uses SysUtils;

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
    rgb: array[0..255 * 3 - 1] of Byte;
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
  indices, which holds exactly indexCount entries. Codes past indexCount are
  consumed and dropped; a short stream leaves the tail of indices untouched. }
procedure LzwDecode(data: PByte; len, minCodeSize: LongInt;
  indices: PByte; indexCount: LongInt);
var
  prefix: array[0..4095] of LongInt;
  suffix: array[0..4095] of LongInt;
  stack: array[0..4095] of LongInt;
  clearCode, endCode, codeSize, next, code, prevCode, first, sp, written, curr: LongInt;
  bitPos, bitbuf, bitcnt, i: LongInt;

  function GetCode: LongInt;
  begin
    while bitcnt < codeSize do begin
      if bitPos >= len then begin GetCode := -1; exit; end;
      bitbuf := bitbuf or (data[bitPos] shl bitcnt);
      Inc(bitPos);
      Inc(bitcnt, 8);
    end;
    GetCode := bitbuf and ((1 shl codeSize) - 1);
    bitbuf := bitbuf shr codeSize;
    Dec(bitcnt, codeSize);
  end;

begin
  if (minCodeSize < 2) or (minCodeSize > 11) then Die('gif: bad LZW code size');
  clearCode := 1 shl minCodeSize;
  endCode := clearCode + 1;
  for i := 0 to clearCode - 1 do begin
    prefix[i] := -1;
    suffix[i] := i;
  end;

  bitPos := 0;
  bitbuf := 0;
  bitcnt := 0;
  codeSize := minCodeSize + 1;
  next := endCode + 1;
  prevCode := -1;
  first := 0;
  written := 0;

  while True do begin
    code := GetCode;
    if (code < 0) or (code = endCode) then break;
    if code = clearCode then begin
      codeSize := minCodeSize + 1;
      next := endCode + 1;
      prevCode := -1;
      continue;
    end;

    if prevCode = -1 then begin
      { First code after a clear must be a root. }
      if code >= clearCode then Die('gif: corrupt LZW stream');
      if written < indexCount then begin
        indices[written] := Byte(code);
        Inc(written);
      end;
      first := code;
      prevCode := code;
      continue;
    end;

    if code > next then Die('gif: LZW code out of range');

    { Expand the string for code onto the stack (reversed). For the special
      case code = next, the string is prevCode's string plus its own first
      byte, so push that byte first and then expand prevCode. }
    sp := 0;
    if code = next then begin
      stack[sp] := first;
      Inc(sp);
      curr := prevCode;
    end else
      curr := code;
    while curr >= clearCode do begin
      stack[sp] := suffix[curr];
      Inc(sp);
      curr := prefix[curr];
    end;
    stack[sp] := suffix[curr];
    Inc(sp);
    first := curr;

    while sp > 0 do begin
      Dec(sp);
      if written < indexCount then begin
        indices[written] := Byte(stack[sp]);
        Inc(written);
      end;
    end;

    { Add prevString + firstByte(current) as the next table entry. }
    if next < 4096 then begin
      prefix[next] := prevCode;
      suffix[next] := first;
      Inc(next);
      if (next = (1 shl codeSize)) and (codeSize < 12) then Inc(codeSize);
    end;
    prevCode := code;
  end;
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
