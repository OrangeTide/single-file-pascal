{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_plzw;
{** Test runner for the plzw LZW codec.
  Checks a hand-computed GIF bit-packing vector, then round-trips many buffers
  through encode and decode for both the GIF (LSB, no early change) and TIFF
  (MSB, early change) conventions, across code sizes and sizes large enough to
  force a full-table clear. Exits non-zero if any check fails. }

{$mode objfpc}{$H+}

uses SysUtils, plzw;

var
  passCount: LongInt = 0;
  failCount: LongInt = 0;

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

{ Encode then decode a buffer and confirm it comes back unchanged. }
procedure RoundTrip(const name: String; const cfg: TLzwConfig;
  data: PByte; len: LongInt);
var
  enc, dec: PByte;
  encLen, i: LongInt;
  ok: Boolean;
begin
  enc := PlzwEncode(cfg, data, len, encLen);
  if enc = nil then begin Fail(name, 'encode: ' + PlzwFailureReason); exit; end;
  if len = 0 then dec := nil else dec := GetMem(len);
  if len > 0 then FillChar(dec^, len, $AA);
  try
    if not PlzwDecode(cfg, enc, encLen, dec, len) then begin
      Fail(name, 'decode: ' + PlzwFailureReason);
      exit;
    end;
    ok := True;
    for i := 0 to len - 1 do
      if dec[i] <> data[i] then begin
        ok := False;
        Fail(name, Format('byte %d: got %d want %d', [i, dec[i], data[i]]));
        break;
      end;
    if ok then Pass(name);
  finally
    PlzwFree(enc);
    if dec <> nil then FreeMem(dec);
  end;
end;

{ Fill buf with a repeatable pseudo-random sequence in 0..modulus-1. }
procedure FillRandom(buf: PByte; len, modulus: LongInt; seed: LongWord);
var
  i: LongInt;
  s: QWord;
begin
  s := seed;
  for i := 0 to len - 1 do begin
    s := (s * 1103515245 + 12345) and $FFFFFFFF;
    buf[i] := Byte((LongWord(s) shr 16) mod LongWord(modulus));
  end;
end;

{ ---- Hand-computed GIF packing vector ---- }

procedure CheckVector;
const
  input: array[0..3] of Byte = (1, 1, 1, 1);
  want: array[0..1] of Byte = ($8C, $53);
var
  enc, dec: PByte;
  encLen, i: LongInt;
  ok: Boolean;
begin
  enc := PlzwEncode(LzwGifConfig(2), @input[0], 4, encLen);
  if enc = nil then begin Fail('gif vector', PlzwFailureReason); exit; end;
  try
    if encLen <> 2 then begin
      Fail('gif vector', Format('length %d want 2', [encLen]));
      exit;
    end;
    ok := True;
    for i := 0 to 1 do
      if enc[i] <> want[i] then begin
        ok := False;
        Fail('gif vector', Format('byte %d: got $%.2x want $%.2x',
          [i, enc[i], want[i]]));
        break;
      end;
    if not ok then exit;

    dec := GetMem(4);
    try
      if not PlzwDecode(LzwGifConfig(2), enc, encLen, dec, 4) then begin
        Fail('gif vector', 'decode: ' + PlzwFailureReason);
        exit;
      end;
      for i := 0 to 3 do
        if dec[i] <> 1 then begin
          Fail('gif vector', Format('decoded byte %d = %d want 1', [i, dec[i]]));
          exit;
        end;
      Pass('gif vector');
    finally
      FreeMem(dec);
    end;
  finally
    PlzwFree(enc);
  end;
end;

{ ---- Error handling ---- }

procedure CheckErrors;
var
  enc: PByte;
  encLen: LongInt;
  small: Byte;
begin
  small := 0;
  { A bad minimum code size is rejected by both ends. }
  if PlzwEncode(LzwGifConfig(1), @small, 1, encLen) = nil then
    Pass('reject min code size 1 (encode)')
  else
    Fail('reject min code size 1 (encode)', 'returned a buffer');
  if not PlzwDecode(LzwGifConfig(12), @small, 1, @small, 1) then
    Pass('reject min code size 12 (decode)')
  else
    Fail('reject min code size 12 (decode)', 'returned True');

  { A code out of range is caught: byte stream of all 0xFF under min size 2
    pulls codes far past the table. }
  enc := GetMem(8);
  try
    FillChar(enc^, 8, $FF);
    if not PlzwDecode(LzwGifConfig(2), enc, 8, @small, 1) then
      Pass('reject out-of-range code')
    else
      Fail('reject out-of-range code', 'returned True');
  finally
    FreeMem(enc);
  end;
end;

{ ---- Round-trip battery ---- }

procedure Battery(const tag: String; const cfg: TLzwConfig; modulus: LongInt);
var
  buf: PByte;
  n, i: LongInt;
begin
  { Empty input. }
  RoundTrip(tag + ' empty', cfg, nil, 0);

  { A single byte. }
  n := 1;
  buf := GetMem(1); buf[0] := Byte(modulus - 1);
  RoundTrip(tag + ' one byte', cfg, buf, n);
  FreeMem(buf);

  { A run of one value (best-case compression). }
  n := 5000;
  buf := GetMem(n);
  FillChar(buf^, n, Byte((modulus - 1) and $FF));
  RoundTrip(tag + ' run', cfg, buf, n);
  FreeMem(buf);

  { An incrementing ramp. }
  n := 4096;
  buf := GetMem(n);
  for i := 0 to n - 1 do buf[i] := Byte(i mod modulus);
  RoundTrip(tag + ' ramp', cfg, buf, n);
  FreeMem(buf);

  { Pseudo-random, large enough to overflow the dictionary and force a clear. }
  n := 40000;
  buf := GetMem(n);
  FillRandom(buf, n, modulus, 12345);
  RoundTrip(tag + ' random large', cfg, buf, n);
  FreeMem(buf);

  { A short random buffer. }
  n := 37;
  buf := GetMem(n);
  FillRandom(buf, n, modulus, 99);
  RoundTrip(tag + ' random small', cfg, buf, n);
  FreeMem(buf);
end;

{ ---- Main ---- }

begin
  CheckVector;
  CheckErrors;

  { GIF convention across the code sizes a GIF palette can use. }
  Battery('gif min2', LzwGifConfig(2), 4);
  Battery('gif min4', LzwGifConfig(4), 16);
  Battery('gif min8', LzwGifConfig(8), 256);

  { TIFF convention exercises MSB packing and early change. }
  Battery('tiff min8', LzwTiffConfig(8), 256);
  Battery('tiff min4', LzwTiffConfig(4), 16);

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
