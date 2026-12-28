{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_pgif;
{** Test runner for the pgif GIF loader.
  Decodes each GIF in tests/data and checks the result against the committed
  PNM source that the GIF was generated from, the way test_ppng does. GIF keeps
  up to 256 palette colours losslessly, so the encoder reproduces the PNM
  samples exactly. A few checks build GIF bytes in memory to exercise frame
  compositing, transparency, and disposal without depending on an encoder.
  Exits non-zero if any check fails. }

{$mode objfpc}{$H+}

uses SysUtils, Classes, pgif;

{ ---- Globals ---- }

var
  dataDir: String;
  passCount: LongInt = 0;
  failCount: LongInt = 0;

{ ---- Reporting ---- }

procedure Pass(const name: String);
begin
  Inc(passCount);
  WriteLn('ok   ', name);
end;

procedure Fail(const name, why: String);
begin
  Inc(failCount);
  WriteLn('FAIL ', name, ': ', why);
end;

{ ---- Ground-truth PNM reader (ASCII P2 and P3) ---- }

type
  TPnm = record
    width, height, channels: LongInt;
    maxval: LongInt;
    samples: array of Word;   { width*height*channels, row major }
  end;

function LoadPnm(const path: String; out pnm: TPnm): Boolean;
var
  text: String;
  sl: TStringList;
  toks: array of String;
  f: TextFile;
  line, tok: String;
  i, n, count: LongInt;
begin
  Result := False;
  pnm.channels := 0;
  if not FileExists(path) then exit;
  text := '';
  AssignFile(f, path);
  Reset(f);
  while not Eof(f) do begin
    ReadLn(f, line);
    i := Pos('#', line);
    if i > 0 then line := Copy(line, 1, i - 1);
    text := text + ' ' + line;
  end;
  CloseFile(f);

  sl := TStringList.Create;
  try
    sl.Delimiter := ' ';
    sl.StrictDelimiter := False;
    sl.DelimitedText := text;
    SetLength(toks, 0);
    for i := 0 to sl.Count - 1 do begin
      tok := Trim(sl[i]);
      if tok <> '' then begin
        SetLength(toks, Length(toks) + 1);
        toks[High(toks)] := tok;
      end;
    end;
  finally
    sl.Free;
  end;

  if Length(toks) < 4 then exit;
  if toks[0] = 'P2' then pnm.channels := 1
  else if toks[0] = 'P3' then pnm.channels := 3
  else exit;
  pnm.width := StrToIntDef(toks[1], 0);
  pnm.height := StrToIntDef(toks[2], 0);
  pnm.maxval := StrToIntDef(toks[3], 0);
  if (pnm.width <= 0) or (pnm.height <= 0) or (pnm.maxval <= 0) then exit;

  count := pnm.width * pnm.height * pnm.channels;
  if Length(toks) - 4 < count then exit;
  SetLength(pnm.samples, count);
  for n := 0 to count - 1 do
    pnm.samples[n] := Word(StrToIntDef(toks[4 + n], 0));
  Result := True;
end;

{ Rec. 601 luma, the same integer approximation the loader uses. }
function Luma(r, g, b: Byte): Byte;
begin
  Result := Byte((LongInt(r) * 77 + LongInt(g) * 150 + LongInt(b) * 29) shr 8);
end;

{ ---- Whole-file reader ---- }

function ReadWholeFile(const path: String; out len: LongInt): PByte;
var
  ms: TMemoryStream;
begin
  Result := nil;
  len := 0;
  if not FileExists(path) then exit;
  ms := TMemoryStream.Create;
  try
    ms.LoadFromFile(path);
    len := ms.Size;
    if len > 0 then begin
      Result := GetMem(len);
      Move(ms.Memory^, Result^, len);
    end;
  finally
    ms.Free;
  end;
end;

{ ---- Decode-and-compare against a colour or grey PNM ---- }

{ Compare a decoded GIF's first frame against a PNM. The GIF frame is opaque, so
  the decoder reports colCh channels, and desired forces the output width. For a
  P2 (grey) source the expected colour is the grey value in all three channels,
  matching how GIF stores a grey as an r=g=b palette entry. }
procedure CheckImage(const name, gifFile, pnmFile: String;
  desired, nativeChannels: LongInt);
var
  pix: PByte;
  w, h, n, px, c: LongInt;
  src: TPnm;
  r, g, b, want, got: Byte;
begin
  if not LoadPnm(dataDir + pnmFile, src) then begin
    Fail(name, 'cannot read ground truth ' + pnmFile);
    exit;
  end;
  pix := PgifLoad(dataDir + gifFile, w, h, n, desired);
  if pix = nil then begin
    Fail(name, 'load returned nil: ' + PgifFailureReason);
    exit;
  end;
  try
    if (w <> src.width) or (h <> src.height) then begin
      Fail(name, Format('size %dx%d, expected %dx%d',
        [w, h, src.width, src.height]));
      exit;
    end;
    if n <> nativeChannels then begin
      Fail(name, Format('native channels %d, expected %d', [n, nativeChannels]));
      exit;
    end;
    for px := 0 to w * h - 1 do begin
      if src.channels = 1 then begin
        r := Byte(src.samples[px]); g := r; b := r;
      end else begin
        r := Byte(src.samples[px * 3]);
        g := Byte(src.samples[px * 3 + 1]);
        b := Byte(src.samples[px * 3 + 2]);
      end;
      for c := 0 to desired - 1 do begin
        case desired of
          1: want := Luma(r, g, b);
          2: if c = 0 then want := Luma(r, g, b) else want := 255;
          3: if c = 0 then want := r else if c = 1 then want := g else want := b;
        else
          if c = 0 then want := r
          else if c = 1 then want := g
          else if c = 2 then want := b
          else want := 255;
        end;
        got := pix[px * desired + c];
        if got <> want then begin
          Fail(name, Format('pixel %d chan %d: got %d, want %d',
            [px, c, got, want]));
          exit;
        end;
      end;
    end;
    Pass(name);
  finally
    PgifFree(pix);
  end;
end;

{ ---- Interlace: interlaced and non-interlaced decodes must match ---- }

procedure CheckInterlace;
var
  a, b: PByte;
  w, h, n, wf, hf, nf, i: LongInt;
  ok: Boolean;
begin
  { desired 4 forces a four-channel buffer; n returns the native count (3). }
  a := PgifLoad(dataDir + 'big.gif', w, h, n, 4);
  if a = nil then begin Fail('interlace', PgifFailureReason); exit; end;
  b := PgifLoad(dataDir + 'bigi.gif', wf, hf, nf, 4);
  if b = nil then begin PgifFree(a); Fail('interlace', PgifFailureReason); exit; end;
  try
    ok := (w = wf) and (h = hf) and (n = nf);
    if ok then
      for i := 0 to w * h * 4 - 1 do
        if a[i] <> b[i] then ok := False;
    if ok then Pass('interlace')
    else Fail('interlace', 'interlaced decode differs from non-interlaced');
  finally
    PgifFree(a); PgifFree(b);
  end;
end;

{ ---- Transparency ---- }

{ trans.gif marks pure blue transparent. That pixel must come back with alpha 0;
  every other pixel keeps its colour and alpha 255. }
procedure CheckTransparent;
var
  pix: PByte;
  w, h, n, px: LongInt;
  src: TPnm;
  r, g, b: Byte;
  isKey: Boolean;
  ok: Boolean;
begin
  if not LoadPnm(dataDir + 'rgb.ppm', src) then begin
    Fail('transparent', 'no ground truth'); exit;
  end;
  pix := PgifLoad(dataDir + 'trans.gif', w, h, n, 0);
  if pix = nil then begin Fail('transparent', PgifFailureReason); exit; end;
  try
    if n <> 4 then begin
      Fail('transparent', Format('native channels %d, expected 4', [n]));
      exit;
    end;
    ok := True;
    for px := 0 to w * h - 1 do begin
      r := Byte(src.samples[px * 3]);
      g := Byte(src.samples[px * 3 + 1]);
      b := Byte(src.samples[px * 3 + 2]);
      isKey := (r = 0) and (g = 0) and (b = 255);
      if isKey then begin
        if pix[px * 4 + 3] <> 0 then ok := False;
      end else begin
        if (pix[px * 4] <> r) or (pix[px * 4 + 1] <> g)
          or (pix[px * 4 + 2] <> b) or (pix[px * 4 + 3] <> 255) then ok := False;
      end;
    end;
    if ok then Pass('transparent')
    else Fail('transparent', 'transparent or opaque pixel wrong');
  finally
    PgifFree(pix);
  end;
end;

{ ---- Info and animation metadata ---- }

procedure CheckInfo;
var
  w, h, n, fc: LongInt;
begin
  if PgifInfo(dataDir + 'rgb.gif', w, h, n, fc)
    and (w = 4) and (h = 2) and (n = 3) and (fc = 1) then
    Pass('info rgb')
  else
    Fail('info rgb', Format('%dx%d n=%d frames=%d', [w, h, n, fc]));

  if PgifInfo(dataDir + 'anim.gif', w, h, n, fc) and (fc = 3) then
    Pass('info anim frames')
  else
    Fail('info anim frames', Format('frames=%d', [fc]));

  if PgifInfo(dataDir + 'trans.gif', w, h, n, fc) and (n = 4) then
    Pass('info trans channels')
  else
    Fail('info trans channels', Format('n=%d', [n]));
end;

{ anim.gif is rgb, gray, rgb at delay 7 and loop 2. Check the metadata and that
  each composited frame equals its source. }
procedure CheckAnimation;
var
  anim: PPgifAnimation;
  rgb, gray: TPnm;
  fp, px, c: LongInt;
  frame: PByte;
  want, got: Byte;
  ok: Boolean;
begin
  if not LoadPnm(dataDir + 'rgb.ppm', rgb) then begin
    Fail('animation', 'no rgb truth'); exit;
  end;
  if not LoadPnm(dataDir + 'gray.pgm', gray) then begin
    Fail('animation', 'no gray truth'); exit;
  end;
  anim := PgifLoadAnimation(dataDir + 'anim.gif', 3);
  if anim = nil then begin Fail('animation', PgifFailureReason); exit; end;
  try
    if (anim^.frameCount <> 3) or (anim^.width <> 4) or (anim^.height <> 2) then begin
      Fail('animation', Format('frames=%d size %dx%d',
        [anim^.frameCount, anim^.width, anim^.height]));
      exit;
    end;
    { The stored loop count is the encoder's choice, so it is not asserted here;
      the composite test covers a known loop value. }
    ok := True;
    for fp := 0 to 2 do
      if anim^.delays[fp] <> 7 then ok := False;
    if not ok then begin Fail('animation', 'wrong frame delay'); exit; end;

    for fp := 0 to 2 do begin
      frame := anim^.pixels + fp * anim^.width * anim^.height * 3;
      for px := 0 to anim^.width * anim^.height - 1 do
        for c := 0 to 2 do begin
          if fp = 1 then          { gray frame: r=g=b=grey }
            want := Byte(gray.samples[px])
          else
            want := Byte(rgb.samples[px * 3 + c]);
          got := frame[px * 3 + c];
          if got <> want then ok := False;
        end;
    end;
    if ok then Pass('animation')
    else Fail('animation', 'a composited frame does not match its source');
  finally
    PgifFreeAnimation(anim);
  end;
end;

{ ---- GIF87a acceptance ---- }

procedure CheckVersion87;
var
  pix: PByte;
  w, h, n: LongInt;
begin
  pix := PgifLoad(dataDir + 'rgb87.gif', w, h, n, 3);
  if (pix <> nil) and (w = 4) and (h = 2) then begin
    PgifFree(pix); Pass('gif87a');
  end else begin
    if pix <> nil then PgifFree(pix);
    Fail('gif87a', PgifFailureReason);
  end;
end;

{ ---- Vertical flip ---- }

procedure CheckFlip;
var
  a, b: PByte;
  w, h, n, wf, hf, nf, x, y, c: LongInt;
  ok: Boolean;
begin
  a := PgifLoad(dataDir + 'big.gif', w, h, n, 4);
  if a = nil then begin Fail('flip', PgifFailureReason); exit; end;
  PgifSetFlipVertically(True);
  b := PgifLoad(dataDir + 'big.gif', wf, hf, nf, 4);
  PgifSetFlipVertically(False);
  if b = nil then begin PgifFree(a); Fail('flip', PgifFailureReason); exit; end;
  try
    ok := (w = wf) and (h = hf) and (n = nf);
    if ok then
      for y := 0 to h - 1 do
        for x := 0 to w - 1 do
          for c := 0 to 3 do        { the forced buffer has four channels }
            if a[(y * w + x) * 4 + c] <> b[((h - 1 - y) * w + x) * 4 + c] then
              ok := False;
    if ok then Pass('flip vertical')
    else Fail('flip vertical', 'flipped rows do not match the reverse of normal');
  finally
    PgifFree(a); PgifFree(b);
  end;
end;

{ ---- Size limits for untrusted input ---- }

procedure CheckLimits;
var
  pix: PByte;
  w, h, n: LongInt;
begin
  PgifSetLimits(2, 0, 0);          { width limit 2, rgb.gif is 4 wide }
  pix := PgifLoad(dataDir + 'rgb.gif', w, h, n, 0);
  if pix = nil then Pass('limit width')
  else begin PgifFree(pix); Fail('limit width', 'oversized width not rejected'); end;

  PgifSetLimits(0, 0, 4);          { pixel limit 4, rgb.gif has 8 }
  pix := PgifLoad(dataDir + 'rgb.gif', w, h, n, 0);
  if pix = nil then Pass('limit pixels')
  else begin PgifFree(pix); Fail('limit pixels', 'oversized pixels not rejected'); end;

  PgifSetLimits(0, 0, 0);
  pix := PgifLoad(dataDir + 'rgb.gif', w, h, n, 0);
  if pix <> nil then begin PgifFree(pix); Pass('limit cleared'); end
  else Fail('limit cleared', PgifFailureReason);
end;

{ ---- Error handling ---- }

procedure ExpectNil(const name: String; buf: PByte; len: LongInt);
var
  pix: PByte;
  w, h, n: LongInt;
begin
  pix := PgifLoadFromMemory(buf, len, w, h, n, 0);
  if pix = nil then begin
    if PgifFailureReason <> '' then Pass(name)
    else Fail(name, 'nil but no reason string');
  end else begin
    PgifFree(pix);
    Fail(name, 'expected nil, got a buffer');
  end;
end;

procedure CheckErrors;
var
  buf: PByte;
  len, w, h, n: LongInt;
  garbage: array[0..15] of Byte;
  i: LongInt;
  pix: PByte;
begin
  pix := PgifLoad(dataDir + 'does_not_exist.gif', w, h, n, 0);
  if pix = nil then Pass('missing file')
  else begin PgifFree(pix); Fail('missing file', 'got buffer'); end;

  for i := 0 to 15 do garbage[i] := Byte(i);
  ExpectNil('bad signature', @garbage[0], 16);

  buf := ReadWholeFile(dataDir + 'rgb.gif', len);
  if buf <> nil then begin
    ExpectNil('truncated', buf, len div 2);
    FreeMem(buf);
  end;
end;

{ ---- Hand-built animation: compositing, transparency, and disposal ----

  A 2x2 image with a four-colour global table (0 red, 1 green, 2 blue,
  3 white). Pixel index within a 2x2 frame is y*2 + x. Five frames exercise:
    F0  full frame [R,G,B,W]                       keep
    F1  partial 1x1 at (0,0) = green               keep
    F2  partial 1x1 at (1,1), transparent index    keep  (nothing drawn)
    F3  full frame [R,R,R,R]                        restore to background
    F4  partial 1x1 at (0,0) = blue                keep  (over cleared canvas)
  F2 sets the transparent flag, so the decoder reports four channels. }

type
  TBytes = array of Byte;

var
  gif: TBytes;
  gifLen: LongInt;

procedure Emit(b: Byte);
begin
  if gifLen >= Length(gif) then SetLength(gif, (gifLen + 1) * 2);
  gif[gifLen] := b;
  Inc(gifLen);
end;

procedure EmitU16(v: LongInt);
begin
  Emit(Byte(v and $FF));
  Emit(Byte((v shr 8) and $FF));
end;

{ Encode indices as a GIF LZW data stream. Emitting a clear code before every
  pixel keeps each pixel a fresh root literal: no dictionary entries form and
  the code width never grows past minCodeSize+1. The result is valid, if not
  compact. Written as length-prefixed sub-blocks ending with a zero block. }
procedure EmitLzw(const indices: array of LongInt; minCodeSize: LongInt);
var
  clearCode, endCode, codeSize: LongInt;
  bitbuf, bitcnt, i: LongInt;
  block: array[0..255] of Byte;
  blen: LongInt;

  procedure Flush;
  var
    j: LongInt;
  begin
    if blen = 0 then exit;
    Emit(Byte(blen));
    for j := 0 to blen - 1 do Emit(block[j]);
    blen := 0;
  end;

  procedure PutByte(b: Byte);
  begin
    block[blen] := b;
    Inc(blen);
    if blen = 255 then Flush;
  end;

  procedure PutCode(code: LongInt);
  begin
    bitbuf := bitbuf or (code shl bitcnt);
    Inc(bitcnt, codeSize);
    while bitcnt >= 8 do begin
      PutByte(Byte(bitbuf and $FF));
      bitbuf := bitbuf shr 8;
      Dec(bitcnt, 8);
    end;
  end;

begin
  clearCode := 1 shl minCodeSize;
  endCode := clearCode + 1;
  codeSize := minCodeSize + 1;
  bitbuf := 0; bitcnt := 0; blen := 0;
  Emit(Byte(minCodeSize));
  for i := 0 to High(indices) do begin
    PutCode(clearCode);
    PutCode(indices[i]);
  end;
  PutCode(endCode);
  if bitcnt > 0 then PutByte(Byte(bitbuf and $FF));
  Flush;
  Emit(0);                 { block terminator }
end;

{ Image descriptor plus its LZW data. }
procedure EmitImage(left, top, w, h: LongInt; const indices: array of LongInt);
begin
  Emit($2C);
  EmitU16(left); EmitU16(top); EmitU16(w); EmitU16(h);
  Emit(0);                 { no local table, no interlace }
  EmitLzw(indices, 2);
end;

{ The packed size field for a colour table of n entries: f with 2^(f+1) = n. }
function SizeField(n: LongInt): LongInt;
begin
  SizeField := 0;
  while (2 shl SizeField) < n do Inc(SizeField);
end;

{ An image with a local colour table (lct holds n*3 RGB bytes). }
procedure EmitImageLct(left, top, w, h: LongInt; const lct: array of Byte;
  const indices: array of LongInt);
var
  i: LongInt;
begin
  Emit($2C);
  EmitU16(left); EmitU16(top); EmitU16(w); EmitU16(h);
  Emit(Byte($80 or SizeField(Length(lct) div 3)));   { local table present }
  for i := 0 to High(lct) do Emit(lct[i]);
  EmitLzw(indices, 2);
end;

{ Begin a GIF89a with a 2x2 screen and a four-colour global table (red, green,
  blue, white). The caller adds frames and the trailer. }
procedure StartGif2x2;
begin
  SetLength(gif, 64);
  gifLen := 0;
  Emit(Ord('G')); Emit(Ord('I')); Emit(Ord('F'));
  Emit(Ord('8')); Emit(Ord('9')); Emit(Ord('a'));
  EmitU16(2); EmitU16(2);
  Emit($81);               { GCT present, size 2^(1+1)=4 }
  Emit(0); Emit(0);
  Emit(255); Emit(0); Emit(0);
  Emit(0); Emit(255); Emit(0);
  Emit(0); Emit(0); Emit(255);
  Emit(255); Emit(255); Emit(255);
end;

{ Graphic control extension for the next image. }
procedure EmitGce(disposal: LongInt; transparent: Boolean; transIndex, delay: LongInt);
var
  flags: LongInt;
begin
  Emit($21); Emit($F9); Emit($04);
  flags := (disposal shl 2);
  if transparent then flags := flags or 1;
  Emit(Byte(flags));
  EmitU16(delay);
  Emit(Byte(transIndex));
  Emit(0);
end;

{ NETSCAPE looping extension with a known loop count. }
procedure EmitNetscape(loop: LongInt);
const
  id: array[0..10] of Char = ('N','E','T','S','C','A','P','E','2','.','0');
var
  i: LongInt;
begin
  Emit($21); Emit($FF); Emit($0B);
  for i := 0 to 10 do Emit(Byte(id[i]));
  Emit($03); Emit($01);
  EmitU16(loop);
  Emit(0);
end;

procedure BuildGif;
begin
  SetLength(gif, 64);
  gifLen := 0;
  { Header. }
  Emit(Ord('G')); Emit(Ord('I')); Emit(Ord('F'));
  Emit(Ord('8')); Emit(Ord('9')); Emit(Ord('a'));
  { Logical screen: 2x2, global table present, size field 1 (four colours). }
  EmitU16(2); EmitU16(2);
  Emit($81);               { GCT flag + size 2^(1+1)=4 }
  Emit(0); Emit(0);        { background index, aspect }
  { Global colour table: red, green, blue, white. }
  Emit(255); Emit(0); Emit(0);
  Emit(0); Emit(255); Emit(0);
  Emit(0); Emit(0); Emit(255);
  Emit(255); Emit(255); Emit(255);

  EmitNetscape(2);

  EmitGce(1, False, 0, 0);
  EmitImage(0, 0, 2, 2, [0, 1, 2, 3]);           { F0 [R,G,B,W] }
  EmitGce(1, False, 0, 0);
  EmitImage(0, 0, 1, 1, [1]);                     { F1 green at (0,0) }
  EmitGce(1, True, 0, 0);
  EmitImage(1, 1, 1, 1, [0]);                     { F2 transparent at (1,1) }
  EmitGce(2, False, 0, 0);
  EmitImage(0, 0, 2, 2, [0, 0, 0, 0]);            { F3 [R,R,R,R], dispose bg }
  EmitGce(1, False, 0, 0);
  EmitImage(0, 0, 1, 1, [2]);                     { F4 blue at (0,0) }
  Emit($3B);               { trailer }
end;

{ RGBA value expected at frame f, pixel p (0..3). -1 alpha means transparent. }
procedure WantPixel(f, p: LongInt; out r, g, b, a: LongInt);
begin
  { Default fully transparent. }
  r := 0; g := 0; b := 0; a := 0;
  case f of
    0: case p of         { [R,G,B,W] }
         0: begin r:=255; a:=255; end;
         1: begin g:=255; a:=255; end;
         2: begin b:=255; a:=255; end;
         3: begin r:=255; g:=255; b:=255; a:=255; end;
       end;
    1,2: case p of       { [G,G,B,W] (F2 transparent pixel draws nothing) }
         0: begin g:=255; a:=255; end;
         1: begin g:=255; a:=255; end;
         2: begin b:=255; a:=255; end;
         3: begin r:=255; g:=255; b:=255; a:=255; end;
       end;
    3: begin r:=255; a:=255; end;         { [R,R,R,R] }
    4: case p of         { F3 disposed to background, then blue at (0,0) }
         0: begin b:=255; a:=255; end;
         else begin a:=0; end;            { cleared pixels stay transparent }
       end;
  end;
end;

procedure CheckComposite;
var
  anim: PPgifAnimation;
  f, p, r, g, b, a: LongInt;
  frame: PByte;
  ok: Boolean;
begin
  BuildGif;
  anim := PgifLoadAnimationFromMemory(@gif[0], gifLen, 4);
  if anim = nil then begin Fail('composite', PgifFailureReason); exit; end;
  try
    if anim^.frameCount <> 5 then begin
      Fail('composite', Format('frames=%d, expected 5', [anim^.frameCount]));
      exit;
    end;
    if anim^.channels <> 4 then begin
      Fail('composite', Format('channels=%d, expected 4', [anim^.channels]));
      exit;
    end;
    if anim^.loopCount <> 2 then begin
      Fail('composite', Format('loop=%d, expected 2', [anim^.loopCount]));
      exit;
    end;
    ok := True;
    for f := 0 to 4 do begin
      frame := anim^.pixels + f * 2 * 2 * 4;
      for p := 0 to 3 do begin
        WantPixel(f, p, r, g, b, a);
        if frame[p * 4 + 3] <> a then ok := False;
        if a <> 0 then
          if (frame[p * 4] <> r) or (frame[p * 4 + 1] <> g)
            or (frame[p * 4 + 2] <> b) then ok := False;
      end;
    end;
    if ok then Pass('composite')
    else Fail('composite', 'a composited pixel is wrong');
  finally
    PgifFreeAnimation(anim);
  end;
end;

{ Disposal 3 (restore to previous): after a frame drawn with disposal 3 is
  shown, the canvas rolls back to its state before that frame, so the next frame
  composites over the earlier image, not the disposed one. }
procedure CheckDisposePrev;
const
  want: array[0..2, 0..3, 0..2] of Byte = (
    ((255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)),
    ((255, 255, 255), (0, 255, 0), (0, 0, 255), (255, 255, 255)),
    ((255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 0, 0)));
var
  anim: PPgifAnimation;
  f, p, c: LongInt;
  frame: PByte;
  ok: Boolean;
begin
  StartGif2x2;
  EmitGce(1, False, 0, 0); EmitImage(0, 0, 2, 2, [0, 1, 2, 3]);  { R,G,B,W }
  EmitGce(3, False, 0, 0); EmitImage(0, 0, 1, 1, [3]);           { white over (0,0) }
  EmitGce(1, False, 0, 0); EmitImage(1, 1, 1, 1, [0]);           { red over (1,1) }
  Emit($3B);
  anim := PgifLoadAnimationFromMemory(@gif[0], gifLen, 3);
  if anim = nil then begin Fail('dispose-previous', PgifFailureReason); exit; end;
  try
    if (anim^.frameCount <> 3) or (anim^.channels <> 3) then begin
      Fail('dispose-previous',
        Format('frames=%d ch=%d', [anim^.frameCount, anim^.channels]));
      exit;
    end;
    ok := True;
    for f := 0 to 2 do begin
      frame := anim^.pixels + f * 2 * 2 * 3;
      for p := 0 to 3 do
        for c := 0 to 2 do
          if frame[p * 3 + c] <> want[f, p, c] then ok := False;
    end;
    if ok then Pass('dispose-previous')
    else Fail('dispose-previous', 'restore-to-previous frame is wrong');
  finally
    PgifFreeAnimation(anim);
  end;
end;

{ A frame with a local colour table must draw from the LCT, not the GCT. The
  global table maps index 0 to red; the local table maps it to green. }
procedure CheckLocalTable;
var
  pix: PByte;
  w, h, n: LongInt;
begin
  SetLength(gif, 64);
  gifLen := 0;
  Emit(Ord('G')); Emit(Ord('I')); Emit(Ord('F'));
  Emit(Ord('8')); Emit(Ord('9')); Emit(Ord('a'));
  EmitU16(1); EmitU16(1);
  Emit(Byte($80 or SizeField(2)));   { GCT present, two colours }
  Emit(0); Emit(0);
  Emit(255); Emit(0); Emit(0);       { GCT 0 = red }
  Emit(255); Emit(255); Emit(255);   { GCT 1 = white }
  EmitImageLct(0, 0, 1, 1, [0, 255, 0, 0, 0, 255], [0]);  { LCT 0 = green }
  Emit($3B);
  pix := PgifLoadFromMemory(@gif[0], gifLen, w, h, n, 3);
  if pix = nil then begin Fail('local color table', PgifFailureReason); exit; end;
  try
    if (w = 1) and (h = 1) and (pix[0] = 0) and (pix[1] = 255) and (pix[2] = 0) then
      Pass('local color table')
    else
      Fail('local color table',
        Format('got %d,%d,%d, want 0,255,0', [pix[0], pix[1], pix[2]]));
  finally
    PgifFree(pix);
  end;
end;

{ Write an indexed image, load it back, and confirm every pixel matches the
  palette entry its index named. A patterned image builds real LZW dictionary
  entries, so this exercises the encoder past the all-literal path. }
procedure CheckWriteIndexed;
const
  w = 23;
  h = 17;
var
  pal: array[0..17] of Byte =
    (0,0,0,  255,0,0,  0,255,0,  0,0,255,  255,255,0,  255,255,255);
  idx: array[0..w * h - 1] of Byte;
  gifBuf, pix: PByte;
  gifLen, rw, rh, rn, x, y, i, want: LongInt;
  ok: Boolean;
begin
  for y := 0 to h - 1 do
    for x := 0 to w - 1 do
      idx[y * w + x] := Byte((x div 3 + y) mod 6);

  gifBuf := PgifWriteIndexedToMemory(w, h, @idx[0], @pal[0], 6, -1, gifLen);
  if gifBuf = nil then begin Fail('write indexed', PgifFailureReason); exit; end;
  try
    pix := PgifLoadFromMemory(gifBuf, gifLen, rw, rh, rn, 3);
    if pix = nil then begin Fail('write indexed', PgifFailureReason); exit; end;
    try
      if (rw <> w) or (rh <> h) then begin
        Fail('write indexed', Format('size %dx%d want %dx%d', [rw, rh, w, h]));
        exit;
      end;
      ok := True;
      for i := 0 to w * h - 1 do begin
        want := idx[i];
        if (pix[i * 3] <> pal[want * 3])
          or (pix[i * 3 + 1] <> pal[want * 3 + 1])
          or (pix[i * 3 + 2] <> pal[want * 3 + 2]) then begin
          ok := False;
          Fail('write indexed', Format('pixel %d wrong', [i]));
          break;
        end;
      end;
      if ok then Pass('write indexed');
    finally
      PgifFree(pix);
    end;
  finally
    PgifFree(gifBuf);
  end;
end;

{ A written transparent index must come back as an RGBA image whose matching
  pixels have alpha 0. }
procedure CheckWriteTransparent;
var
  pal: array[0..8] of Byte = (255,0,0,  0,255,0,  0,0,255);
  idx: array[0..3] of Byte = (0, 1, 2, 1);   { 2x2, index 2 transparent }
  gifBuf, pix: PByte;
  gifLen, rw, rh, rn: LongInt;
begin
  gifBuf := PgifWriteIndexedToMemory(2, 2, @idx[0], @pal[0], 3, 2, gifLen);
  if gifBuf = nil then begin Fail('write transparent', PgifFailureReason); exit; end;
  try
    pix := PgifLoadFromMemory(gifBuf, gifLen, rw, rh, rn, 4);
    if pix = nil then begin Fail('write transparent', PgifFailureReason); exit; end;
    try
      { Native channel count must report alpha, and the one index-2 pixel (the
        third) must be transparent while an opaque one stays solid. }
      if (rn = 4) and (pix[2 * 4 + 3] = 0) and (pix[0 * 4 + 3] = 255) then
        Pass('write transparent')
      else
        Fail('write transparent',
          Format('channels=%d a[2]=%d a[0]=%d', [rn, pix[2 * 4 + 3], pix[0 * 4 + 3]]));
    finally
      PgifFree(pix);
    end;
  finally
    PgifFree(gifBuf);
  end;
end;

{ An RGB image with few colours must survive a write and reload unchanged: the
  exact-palette path is lossless. }
procedure CheckWriteRgb;
const
  w = 11;
  h = 7;
var
  src: array[0..w * h * 3 - 1] of Byte;
  gifBuf, pix: PByte;
  gifLen, rw, rh, rn, i: LongInt;
  ok: Boolean;
begin
  { Four colours in a pattern. }
  for i := 0 to w * h - 1 do
    case i mod 4 of
      0: begin src[i*3]:=200; src[i*3+1]:=30;  src[i*3+2]:=30;  end;
      1: begin src[i*3]:=30;  src[i*3+1]:=200; src[i*3+2]:=30;  end;
      2: begin src[i*3]:=30;  src[i*3+1]:=30;  src[i*3+2]:=200; end;
    else begin src[i*3]:=240; src[i*3+1]:=240; src[i*3+2]:=240; end;
    end;
  gifBuf := PgifWriteToMemory(w, h, 3, @src[0], gifLen);
  if gifBuf = nil then begin Fail('write rgb', PgifFailureReason); exit; end;
  try
    pix := PgifLoadFromMemory(gifBuf, gifLen, rw, rh, rn, 3);
    if pix = nil then begin Fail('write rgb', PgifFailureReason); exit; end;
    try
      ok := (rw = w) and (rh = h);
      for i := 0 to w * h * 3 - 1 do
        if pix[i] <> src[i] then ok := False;
      if ok then Pass('write rgb')
      else Fail('write rgb', 'reload does not match source');
    finally
      PgifFree(pix);
    end;
  finally
    PgifFree(gifBuf);
  end;
end;

{ RGBA input: alpha below half becomes the one transparent entry, the rest keep
  their colour and come back opaque. }
procedure CheckWriteRgba;
var
  src: array[0..15] of Byte =    { 2x2 RGBA; pixel 1 is transparent }
    (10,20,30,255,  99,99,99,0,  40,50,60,255,  70,80,90,255);
  gifBuf, pix: PByte;
  gifLen, rw, rh, rn: LongInt;
begin
  gifBuf := PgifWriteToMemory(2, 2, 4, @src[0], gifLen);
  if gifBuf = nil then begin Fail('write rgba', PgifFailureReason); exit; end;
  try
    pix := PgifLoadFromMemory(gifBuf, gifLen, rw, rh, rn, 4);
    if pix = nil then begin Fail('write rgba', PgifFailureReason); exit; end;
    try
      if (rn = 4) and (pix[1*4+3] = 0)
        and (pix[0*4] = 10) and (pix[0*4+1] = 20) and (pix[0*4+2] = 30)
        and (pix[0*4+3] = 255)
        and (pix[2*4] = 40) and (pix[3*4] = 70) then
        Pass('write rgba')
      else
        Fail('write rgba', 'colour or transparency wrong after reload');
    finally
      PgifFree(pix);
    end;
  finally
    PgifFree(gifBuf);
  end;
end;

{ A gradient with far more than 256 colours takes the median-cut path. The
  result is approximate, so check the mean error stays small. }
procedure CheckWriteQuantize;
const
  w = 40;
  h = 40;
var
  src: array[0..w * h * 3 - 1] of Byte;
  gifBuf, pix: PByte;
  gifLen, rw, rh, rn, x, y, i: LongInt;
  err: Int64;
begin
  for y := 0 to h - 1 do
    for x := 0 to w - 1 do begin
      i := y * w + x;
      src[i*3]   := Byte(x * 6);
      src[i*3+1] := Byte(y * 6);
      src[i*3+2] := 128;
    end;
  gifBuf := PgifWriteToMemory(w, h, 3, @src[0], gifLen);
  if gifBuf = nil then begin Fail('write quantize', PgifFailureReason); exit; end;
  try
    pix := PgifLoadFromMemory(gifBuf, gifLen, rw, rh, rn, 3);
    if pix = nil then begin Fail('write quantize', PgifFailureReason); exit; end;
    try
      if (rw <> w) or (rh <> h) then begin
        Fail('write quantize', 'size changed'); exit;
      end;
      err := 0;
      for i := 0 to w * h * 3 - 1 do err := err + Abs(LongInt(pix[i]) - src[i]);
      { Mean absolute error per channel, over the whole image. }
      if err div (w * h * 3) <= 16 then Pass('write quantize')
      else Fail('write quantize', Format('mean error %d too high', [err div (w*h*3)]));
    finally
      PgifFree(pix);
    end;
  finally
    PgifFree(gifBuf);
  end;
end;

{ Load the animation corpus, write it back, reload it, and confirm the frame
  count, loop count, delays, and every frame pixel survive the round trip. The
  frames use few colours, so the exact palette keeps them lossless. }
procedure CheckWriteAnimation;
var
  a, b: PPgifAnimation;
  buf: PByte;
  len, f, i, frameLen: LongInt;
  ok: Boolean;
begin
  a := PgifLoadAnimation(dataDir + 'anim.gif', 0);
  if a = nil then begin Fail('write animation', PgifFailureReason); exit; end;
  try
    buf := PgifWriteAnimationToMemory(a, len);
    if buf = nil then begin Fail('write animation', PgifFailureReason); exit; end;
    try
      b := PgifLoadAnimationFromMemory(buf, len, 0);
      if b = nil then begin Fail('write animation', PgifFailureReason); exit; end;
      try
        if (b^.frameCount <> a^.frameCount) or (b^.width <> a^.width)
          or (b^.height <> a^.height) or (b^.channels <> a^.channels)
          or (b^.loopCount <> a^.loopCount) then begin
          Fail('write animation', 'metadata changed'); exit;
        end;
        frameLen := a^.width * a^.height * a^.channels;
        ok := True;
        for f := 0 to a^.frameCount - 1 do begin
          if b^.delays[f] <> a^.delays[f] then ok := False;
          for i := 0 to frameLen - 1 do
            if (b^.pixels + Int64(f) * frameLen)[i]
              <> (a^.pixels + Int64(f) * frameLen)[i] then ok := False;
        end;
        if ok then Pass('write animation')
        else Fail('write animation', 'frames or delays differ');
      finally
        PgifFreeAnimation(b);
      end;
    finally
      PgifFree(buf);
    end;
  finally
    PgifFreeAnimation(a);
  end;
end;

{ ---- Main ---- }

begin
  if ParamCount >= 1 then dataDir := ParamStr(1)
  else dataDir := 'tests/data/';
  if (dataDir <> '') and (dataDir[Length(dataDir)] <> '/') then
    dataDir := dataDir + '/';

  CheckImage('rgb',        'rgb.gif',  'rgb.ppm',  3, 3);
  CheckImage('gray',       'gray.gif', 'gray.pgm', 3, 3);
  CheckImage('rgb->grey',  'rgb.gif',  'rgb.ppm',  1, 3);
  CheckImage('rgb->rgba',  'rgb.gif',  'rgb.ppm',  4, 3);
  CheckImage('gray->rgba', 'gray.gif', 'gray.pgm', 4, 3);

  CheckInterlace;
  CheckTransparent;
  CheckInfo;
  CheckAnimation;
  CheckVersion87;
  CheckFlip;
  CheckLimits;
  CheckErrors;
  CheckComposite;
  CheckDisposePrev;
  CheckLocalTable;
  CheckWriteIndexed;
  CheckWriteTransparent;
  CheckWriteRgb;
  CheckWriteRgba;
  CheckWriteQuantize;
  CheckWriteAnimation;

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
</content>
