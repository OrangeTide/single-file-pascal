{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_ppng;
{** Test runner for the ppng PNG loader.
  Decodes each PNG in tests/data and checks the result against the committed
  PNM source that the PNG was generated from. The PNM files are the ground
  truth; the encoders that made the PNGs only tag and compress, they do not
  change sample values. Exits non-zero if any check fails. }

{$mode objfpc}{$H+}

uses SysUtils, Classes, ppng;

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
  { Read the whole file and split on whitespace, dropping # comments. }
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

{ Reduce a ground-truth sample to the 8-bit value the loader must produce. }
function Expected8(sample, maxval: LongInt): Byte;
begin
  if maxval = 255 then
    Result := Byte(sample)
  else if maxval = 65535 then
    Result := Byte(sample shr 8)
  else
    Result := Byte((sample * 255) div maxval);
end;

{ Rec. 601 luma, the same integer approximation the loader uses. }
function Luma(r, g, b: Byte): Byte;
begin
  Result := Byte((LongInt(r) * 77 + LongInt(g) * 150 + LongInt(b) * 29) shr 8);
end;

{ Expand a ground-truth sample to the 16-bit value the loader must produce. }
function Expected16(sample, maxval: LongInt): Word;
begin
  if maxval = 255 then Result := Word((sample shl 8) or sample)
  else if maxval = 65535 then Result := Word(sample)
  else Result := Word(sample * (65535 div maxval));
end;

function Luma16(r, g, b: LongInt): Word;
begin
  Result := Word((r * 77 + g * 150 + b * 29) shr 8);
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

{ ---- Table-driven decode-and-compare ---- }

{ Compare a decoded PNG against a colour PNM plus an optional alpha PNM.
  colourPnm supplies (desired - hasAlpha) channels with no colour conversion;
  alpha, when present, fills the last channel. }
procedure CheckImage(const name, pngFile, colourPnm, alphaPnm: String;
  desired, nativeChannels: LongInt);
var
  pix: PByte;
  w, h, n: LongInt;
  col, alp: TPnm;
  haveAlpha: Boolean;
  colCh, px, c, idx: LongInt;
  got, want: Byte;
begin
  if not LoadPnm(dataDir + colourPnm, col) then begin
    Fail(name, 'cannot read ground truth ' + colourPnm);
    exit;
  end;
  haveAlpha := alphaPnm <> '';
  if haveAlpha and not LoadPnm(dataDir + alphaPnm, alp) then begin
    Fail(name, 'cannot read alpha ground truth ' + alphaPnm);
    exit;
  end;

  colCh := desired;
  if haveAlpha then Dec(colCh);
  if col.channels <> colCh then begin
    Fail(name, 'ground truth channel mismatch');
    exit;
  end;

  pix := PpngLoad(dataDir + pngFile, w, h, n, desired);
  if pix = nil then begin
    Fail(name, 'load returned nil: ' + PpngFailureReason);
    exit;
  end;
  try
    if (w <> col.width) or (h <> col.height) then begin
      Fail(name, Format('size %dx%d, expected %dx%d',
        [w, h, col.width, col.height]));
      exit;
    end;
    if n <> nativeChannels then begin
      Fail(name, Format('native channels %d, expected %d', [n, nativeChannels]));
      exit;
    end;
    for px := 0 to w * h - 1 do begin
      { A fully transparent pixel has no defined colour: some encoders (notably
        palette + tRNS) discard the RGB under alpha 0, so only check colour
        where the pixel is at least partly opaque. }
      if not (haveAlpha and (alp.samples[px] = 0)) then
        for c := 0 to colCh - 1 do begin
          want := Expected8(col.samples[px * colCh + c], col.maxval);
          got := pix[px * desired + c];
          if got <> want then begin
            Fail(name, Format('pixel %d chan %d: got %d, want %d',
              [px, c, got, want]));
            exit;
          end;
        end;
      if haveAlpha then begin
        want := Expected8(alp.samples[px], alp.maxval);
        got := pix[px * desired + (desired - 1)];
        if got <> want then begin
          Fail(name, Format('pixel %d alpha: got %d, want %d', [px, got, want]));
          exit;
        end;
      end;
    end;
    idx := 0; { silence unused-variable warning path }
    if idx <> 0 then ;
    Pass(name);
  finally
    PpngFree(pix);
  end;
end;

{ Like CheckImage, but for the 16-bit output path (PpngLoad16). }
procedure CheckImage16(const name, pngFile, colourPnm, alphaPnm: String;
  desired, nativeChannels: LongInt);
var
  pix: PWord;
  w, h, n: LongInt;
  col, alp: TPnm;
  haveAlpha: Boolean;
  colCh, px, c: LongInt;
  got, want: Word;
begin
  if not LoadPnm(dataDir + colourPnm, col) then begin
    Fail(name, 'cannot read ground truth ' + colourPnm); exit;
  end;
  haveAlpha := alphaPnm <> '';
  if haveAlpha and not LoadPnm(dataDir + alphaPnm, alp) then begin
    Fail(name, 'cannot read alpha ground truth ' + alphaPnm); exit;
  end;
  colCh := desired;
  if haveAlpha then Dec(colCh);
  if col.channels <> colCh then begin
    Fail(name, 'ground truth channel mismatch'); exit;
  end;

  pix := PpngLoad16(dataDir + pngFile, w, h, n, desired);
  if pix = nil then begin
    Fail(name, 'load16 returned nil: ' + PpngFailureReason); exit;
  end;
  try
    if (w <> col.width) or (h <> col.height) then begin
      Fail(name, Format('size %dx%d, expected %dx%d',
        [w, h, col.width, col.height])); exit;
    end;
    if n <> nativeChannels then begin
      Fail(name, Format('native channels %d, expected %d', [n, nativeChannels]));
      exit;
    end;
    for px := 0 to w * h - 1 do begin
      if not (haveAlpha and (alp.samples[px] = 0)) then
        for c := 0 to colCh - 1 do begin
          want := Expected16(col.samples[px * colCh + c], col.maxval);
          got := pix[px * desired + c];
          if got <> want then begin
            Fail(name, Format('pixel %d chan %d: got %d, want %d',
              [px, c, got, want]));
            exit;
          end;
        end;
      if haveAlpha then begin
        want := Expected16(alp.samples[px], alp.maxval);
        got := pix[px * desired + (desired - 1)];
        if got <> want then begin
          Fail(name, Format('pixel %d alpha: got %d, want %d', [px, got, want]));
          exit;
        end;
      end;
    end;
    Pass(name);
  finally
    PpngFree16(pix);
  end;
end;

{ ---- Channel-conversion checks (desired differs from the file) ---- }

procedure CheckRgbToGrey;
var
  pix: PByte;
  w, h, n, px: LongInt;
  col: TPnm;
  want, got: Byte;
begin
  if not LoadPnm(dataDir + 'rgb.ppm', col) then begin
    Fail('rgb8->grey', 'no ground truth'); exit;
  end;
  pix := PpngLoad(dataDir + 'rgb8.png', w, h, n, 1);
  if pix = nil then begin Fail('rgb8->grey', PpngFailureReason); exit; end;
  try
    for px := 0 to w * h - 1 do begin
      want := Luma(col.samples[px*3], col.samples[px*3+1], col.samples[px*3+2]);
      got := pix[px];
      if got <> want then begin
        Fail('rgb8->grey', Format('pixel %d: got %d, want %d', [px, got, want]));
        exit;
      end;
    end;
    Pass('rgb8->grey');
  finally
    PpngFree(pix);
  end;
end;

procedure CheckGreyToRgba;
var
  pix: PByte;
  w, h, n, px: LongInt;
  col: TPnm;
  g: Byte;
begin
  if not LoadPnm(dataDir + 'gray.pgm', col) then begin
    Fail('gray8->rgba', 'no ground truth'); exit;
  end;
  pix := PpngLoad(dataDir + 'gray8.png', w, h, n, 4);
  if pix = nil then begin Fail('gray8->rgba', PpngFailureReason); exit; end;
  try
    for px := 0 to w * h - 1 do begin
      g := Byte(col.samples[px]);
      if (pix[px*4] <> g) or (pix[px*4+1] <> g) or (pix[px*4+2] <> g)
        or (pix[px*4+3] <> 255) then begin
        Fail('gray8->rgba', Format('pixel %d wrong', [px]));
        exit;
      end;
    end;
    Pass('gray8->rgba');
  finally
    PpngFree(pix);
  end;
end;

procedure CheckRgb16ToGrey16;
var
  pix: PWord;
  w, h, n, px: LongInt;
  col: TPnm;
  want, got: Word;
begin
  if not LoadPnm(dataDir + 'rgb16.ppm', col) then begin
    Fail('rgb16->grey16', 'no ground truth'); exit;
  end;
  pix := PpngLoad16(dataDir + 'rgb16.png', w, h, n, 1);
  if pix = nil then begin Fail('rgb16->grey16', PpngFailureReason); exit; end;
  try
    for px := 0 to w * h - 1 do begin
      want := Luma16(col.samples[px*3], col.samples[px*3+1], col.samples[px*3+2]);
      got := pix[px];
      if got <> want then begin
        Fail('rgb16->grey16', Format('pixel %d: got %d, want %d',
          [px, got, want]));
        exit;
      end;
    end;
    Pass('rgb16->grey16');
  finally
    PpngFree16(pix);
  end;
end;

procedure CheckGray8ToRgba16;
var
  pix: PWord;
  w, h, n, px: LongInt;
  col: TPnm;
  g: Word;
begin
  if not LoadPnm(dataDir + 'gray.pgm', col) then begin
    Fail('gray8->rgba16', 'no ground truth'); exit;
  end;
  pix := PpngLoad16(dataDir + 'gray8.png', w, h, n, 4);
  if pix = nil then begin Fail('gray8->rgba16', PpngFailureReason); exit; end;
  try
    for px := 0 to w * h - 1 do begin
      g := Expected16(col.samples[px], 255);
      if (pix[px*4] <> g) or (pix[px*4+1] <> g) or (pix[px*4+2] <> g)
        or (pix[px*4+3] <> 65535) then begin
        Fail('gray8->rgba16', Format('pixel %d wrong', [px]));
        exit;
      end;
    end;
    Pass('gray8->rgba16');
  finally
    PpngFree16(pix);
  end;
end;

{ ---- Info without decode ---- }

procedure CheckInfo;
var
  w, h, n: LongInt;
begin
  if PpngInfo(dataDir + 'rgb8.png', w, h, n)
    and (w = 4) and (h = 2) and (n = 3) then
    Pass('info rgb8')
  else
    Fail('info rgb8', Format('%dx%d n=%d', [w, h, n]));

  if PpngInfo(dataDir + 'rgba8.png', w, h, n) and (n = 4) then
    Pass('info rgba8')
  else
    Fail('info rgba8', Format('n=%d', [n]));
end;

{ ---- Memory-buffer entry point ---- }

procedure CheckFromMemory;
var
  buf, pix: PByte;
  len, w, h, n: LongInt;
  col: TPnm;
  px, c: LongInt;
begin
  LoadPnm(dataDir + 'rgb.ppm', col);
  buf := ReadWholeFile(dataDir + 'rgb8.png', len);
  if buf = nil then begin Fail('from-memory', 'cannot read file'); exit; end;
  try
    pix := PpngLoadFromMemory(buf, len, w, h, n, 3);
    if pix = nil then begin Fail('from-memory', PpngFailureReason); exit; end;
    try
      for px := 0 to w * h - 1 do
        for c := 0 to 2 do
          if pix[px*3+c] <> Byte(col.samples[px*3+c]) then begin
            Fail('from-memory', Format('pixel %d chan %d', [px, c]));
            exit;
          end;
      Pass('from-memory');
    finally
      PpngFree(pix);
    end;
  finally
    FreeMem(buf);
  end;
end;

{ ---- Dimension limits for untrusted input ---- }

procedure CheckLimits;
var
  pix: PByte;
  w, h, n: LongInt;
begin
  { rgb8.png is 4x2 = 8 pixels. }
  PpngSetLimits(2, 0, 0);          { width limit 2, image is 4 wide }
  pix := PpngLoad(dataDir + 'rgb8.png', w, h, n, 0);
  if (pix = nil) and (PpngFailureReason <> '') then Pass('limit width')
  else begin
    if pix <> nil then PpngFree(pix);
    Fail('limit width', 'oversized width not rejected');
  end;

  PpngSetLimits(0, 0, 4);          { pixel limit 4, image has 8 }
  pix := PpngLoad(dataDir + 'rgb8.png', w, h, n, 0);
  if pix = nil then Pass('limit pixels')
  else begin PpngFree(pix); Fail('limit pixels', 'oversized pixels not rejected'); end;

  { Info still reports the dimensions of an over-limit image. }
  if PpngInfo(dataDir + 'rgb8.png', w, h, n) and (w = 4) and (h = 2) then
    Pass('limit info unaffected')
  else
    Fail('limit info unaffected', 'info failed under limit');

  { Clearing the limits lets the same image load again. }
  PpngSetLimits(0, 0, 0);
  pix := PpngLoad(dataDir + 'rgb8.png', w, h, n, 0);
  if pix <> nil then begin PpngFree(pix); Pass('limit cleared'); end
  else Fail('limit cleared', PpngFailureReason);
end;

{ ---- Error handling ---- }

procedure ExpectNil(const name: String; buf: PByte; len: LongInt);
var
  pix: PByte;
  w, h, n: LongInt;
begin
  pix := PpngLoadFromMemory(buf, len, w, h, n, 0);
  if pix = nil then begin
    if PpngFailureReason <> '' then
      Pass(name)
    else
      Fail(name, 'nil but no reason string');
  end else begin
    PpngFree(pix);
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
  { Missing file. }
  pix := PpngLoad(dataDir + 'does_not_exist.png', w, h, n, 0);
  if pix = nil then Pass('missing file') else begin PpngFree(pix); Fail('missing file', 'got buffer'); end;

  { Not a PNG. }
  for i := 0 to 15 do garbage[i] := Byte(i);
  ExpectNil('bad signature', @garbage[0], 16);

  { Truncated file: drop the last 20 bytes of a valid PNG. }
  buf := ReadWholeFile(dataDir + 'rgb8.png', len);
  if buf <> nil then begin
    ExpectNil('truncated', buf, len - 20);
    { Corrupt a byte inside the IDAT payload to break the zlib/CRC check. }
    if len > 60 then buf[len - 10] := buf[len - 10] xor $FF;
    ExpectNil('corrupt data', buf, len);
    FreeMem(buf);
  end;
end;

{ ---- Vertical flip ---- }

{ A flipped decode must equal the normal decode with its rows reversed. }
procedure CheckFlip;
var
  a, b: PByte;
  w, h, n, wf, hf, nf, x, y, c: LongInt;
  ok: Boolean;
begin
  a := PpngLoad(dataDir + 'rgb8.png', w, h, n, 3);
  if a = nil then begin Fail('flip vertical', PpngFailureReason); exit; end;
  PpngSetFlipVertically(True);
  b := PpngLoad(dataDir + 'rgb8.png', wf, hf, nf, 3);
  PpngSetFlipVertically(False);
  if b = nil then begin PpngFree(a); Fail('flip vertical', PpngFailureReason); exit; end;
  try
    ok := (w = wf) and (h = hf) and (n = nf);
    if ok then
      for y := 0 to h - 1 do
        for x := 0 to w - 1 do
          for c := 0 to n - 1 do
            if a[(y * w + x) * n + c] <> b[((h - 1 - y) * w + x) * n + c] then
              ok := False;
    if ok then Pass('flip vertical')
    else Fail('flip vertical', 'flipped rows do not match the reverse of normal');
  finally
    PpngFree(a); PpngFree(b);
  end;
end;

{ Flip must also work on an interlaced image and on the 16-bit path. }
procedure CheckFlipInterlaced16;
var
  a, b: PWord;
  w, h, n, wf, hf, nf, x, y, c: LongInt;
  ok: Boolean;
begin
  a := PpngLoad16(dataDir + 'interlaced.png', w, h, n, 3);
  if a = nil then begin Fail('flip interlaced16', PpngFailureReason); exit; end;
  PpngSetFlipVertically(True);
  b := PpngLoad16(dataDir + 'interlaced.png', wf, hf, nf, 3);
  PpngSetFlipVertically(False);
  if b = nil then begin PpngFree16(a); Fail('flip interlaced16', PpngFailureReason); exit; end;
  try
    ok := (w = wf) and (h = hf) and (n = nf);
    if ok then
      for y := 0 to h - 1 do
        for x := 0 to w - 1 do
          for c := 0 to n - 1 do
            if a[(y * w + x) * n + c] <> b[((h - 1 - y) * w + x) * n + c] then
              ok := False;
    if ok then Pass('flip interlaced16')
    else Fail('flip interlaced16', 'flipped rows do not match');
  finally
    PpngFree16(a); PpngFree16(b);
  end;
end;

{ ---- Premultiplied alpha ---- }

procedure CheckPremultiply;
var
  pix: PByte;
  w, h, n, px, c, a, want, got: LongInt;
  col, alp: TPnm;
  ok: Boolean;
begin
  if not LoadPnm(dataDir + 'rgb.ppm', col) then begin
    Fail('premultiply', 'no colour truth'); exit;
  end;
  if not LoadPnm(dataDir + 'alpha.pgm', alp) then begin
    Fail('premultiply', 'no alpha truth'); exit;
  end;
  PpngSetPremultiplyAlpha(True);
  pix := PpngLoad(dataDir + 'rgba8.png', w, h, n, 4);
  PpngSetPremultiplyAlpha(False);
  if pix = nil then begin Fail('premultiply', PpngFailureReason); exit; end;
  try
    ok := True;
    for px := 0 to w * h - 1 do begin
      a := Expected8(alp.samples[px], alp.maxval);
      for c := 0 to 2 do begin
        want := (LongInt(Expected8(col.samples[px * 3 + c], col.maxval)) * a + 127) div 255;
        got := pix[px * 4 + c];
        if got <> want then ok := False;
      end;
      if pix[px * 4 + 3] <> a then ok := False;  { alpha itself is unchanged }
    end;
    if ok then Pass('premultiply alpha')
    else Fail('premultiply alpha', 'wrong premultiplied value');
  finally
    PpngFree(pix);
  end;
end;

procedure CheckPremultiply16;
var
  pix: PWord;
  w, h, n, px, c: LongInt;
  col, alp: TPnm;
  a: Int64;
  want, got: Word;
  ok: Boolean;
begin
  if not LoadPnm(dataDir + 'rgb.ppm', col) then begin
    Fail('premultiply16', 'no colour truth'); exit;
  end;
  if not LoadPnm(dataDir + 'alpha.pgm', alp) then begin
    Fail('premultiply16', 'no alpha truth'); exit;
  end;
  PpngSetPremultiplyAlpha(True);
  pix := PpngLoad16(dataDir + 'rgba8.png', w, h, n, 4);
  PpngSetPremultiplyAlpha(False);
  if pix = nil then begin Fail('premultiply16', PpngFailureReason); exit; end;
  try
    ok := True;
    for px := 0 to w * h - 1 do begin
      a := Expected16(alp.samples[px], alp.maxval);
      for c := 0 to 2 do begin
        want := Word((Int64(Expected16(col.samples[px * 3 + c], col.maxval)) * a
          + 32767) div 65535);
        got := pix[px * 4 + c];
        if got <> want then ok := False;
      end;
      if pix[px * 4 + 3] <> Expected16(alp.samples[px], alp.maxval) then ok := False;
    end;
    if ok then Pass('premultiply16 alpha')
    else Fail('premultiply16 alpha', 'wrong premultiplied value');
  finally
    PpngFree16(pix);
  end;
end;

{ ---- Main ---- }

begin
  if ParamCount >= 1 then
    dataDir := ParamStr(1)
  else
    dataDir := 'tests/data/';
  if (dataDir <> '') and (dataDir[Length(dataDir)] <> '/') then
    dataDir := dataDir + '/';

  CheckImage('gray8',      'gray8.png',      'gray.pgm',   '', 1, 1);
  CheckImage('rgb8',       'rgb8.png',       'rgb.ppm',    '', 3, 3);
  CheckImage('pal8',       'pal8.png',       'rgb.ppm',    '', 3, 3);
  CheckImage('rgba8',      'rgba8.png',      'rgb.ppm',    'alpha.pgm', 4, 4);
  CheckImage('paltrns',    'paltrns.png',    'rgb.ppm',    'atrns.pgm', 4, 4);
  CheckImage('ct2trns',    'ct2trns.png',    'rgb.ppm',    'ct2a.pgm', 4, 4);
  CheckImage('gtrns',      'gtrns.png',      'gray.pgm',   'gtrnsa.pgm', 2, 2);
  CheckImage('gray1',      'gray1.png',      'gray1.pgm',  '', 1, 1);
  CheckImage('gray2',      'gray2.png',      'gray2.pgm',  '', 1, 1);
  CheckImage('gray4',      'gray4.png',      'gray4.pgm',  '', 1, 1);
  CheckImage('gray16',     'gray16.png',     'gray16.pgm', '', 1, 1);
  CheckImage('rgb16',      'rgb16.png',      'rgb16.ppm',  '', 3, 3);
  CheckImage('interlaced', 'interlaced.png', 'rgb.ppm',    '', 3, 3);
  CheckImage('stored',     'stored.png',     'rgb.ppm',    '', 3, 3);
  CheckImage('filt0', 'filt0.png', 'rgb.ppm', '', 3, 3);
  CheckImage('filt1', 'filt1.png', 'rgb.ppm', '', 3, 3);
  CheckImage('filt2', 'filt2.png', 'rgb.ppm', '', 3, 3);
  CheckImage('filt3', 'filt3.png', 'rgb.ppm', '', 3, 3);
  CheckImage('filt4', 'filt4.png', 'rgb.ppm', '', 3, 3);
  CheckImage('pnm_rgb8',  'pnm_rgb8.png',  'rgb.ppm',  '', 3, 3);
  CheckImage('pnm_gray8', 'pnm_gray8.png', 'gray.pgm', '', 1, 3);

  CheckRgbToGrey;
  CheckGreyToRgba;

  { 16-bit output path. gray16 and rgb16 must come back as exact 16-bit values;
    the 8-bit sources must be expanded to the full 16-bit range. }
  CheckImage16('16:gray16', 'gray16.png', 'gray16.pgm', '', 1, 1);
  CheckImage16('16:rgb16',  'rgb16.png',  'rgb16.ppm',  '', 3, 3);
  CheckImage16('16:gray8',  'gray8.png',  'gray.pgm',   '', 1, 1);
  CheckImage16('16:rgb8',   'rgb8.png',   'rgb.ppm',    '', 3, 3);
  CheckImage16('16:rgba8',  'rgba8.png',  'rgb.ppm', 'alpha.pgm', 4, 4);
  CheckImage16('16:gray4',  'gray4.png',  'gray4.pgm',  '', 1, 1);
  CheckImage16('16:pal8',   'pal8.png',   'rgb.ppm',    '', 3, 3);
  CheckImage16('16:paltrns','paltrns.png','rgb.ppm', 'atrns.pgm', 4, 4);
  CheckImage16('16:gtrns',  'gtrns.png',  'gray.pgm', 'gtrnsa.pgm', 2, 2);
  CheckImage16('16:interlaced', 'interlaced.png', 'rgb.ppm', '', 3, 3);
  CheckRgb16ToGrey16;
  CheckGray8ToRgba16;

  CheckFlip;
  CheckFlipInterlaced16;
  CheckPremultiply;
  CheckPremultiply16;

  CheckInfo;
  CheckFromMemory;
  CheckLimits;
  CheckErrors;

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
