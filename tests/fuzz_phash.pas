{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program fuzz_phash;
{** Consistency fuzzer for the phash SHA-256 and MD5 unit.
  Hashes random buffers two ways, in one call and streamed in random-sized
  chunks, and checks the two digests match. It also checks each hex result is
  the right length and uses only hex characters. A mismatch means the streaming
  buffer logic is wrong for some split, which a fixed set of test vectors would
  miss. Run under valgrind (make fuzz-valgrind) for memory errors.

  The run is deterministic: a given (seed, iterations) pair always reproduces.

  Usage: fuzz_phash [seed] [iterations] [datadir-ignored] }

{$mode objfpc}{$H+}

uses SysUtils, phash;

{ ---- Deterministic PRNG (xorshift64) ---- }

var
  rngState: QWord;

function Rnd: LongWord;
begin
  rngState := rngState xor (rngState shl 13);
  rngState := rngState xor (rngState shr 7);
  rngState := rngState xor (rngState shl 17);
  Rnd := LongWord(rngState shr 32) xor LongWord(rngState and $FFFFFFFF);
end;

function RndMod(n: LongInt): LongInt;
begin
  if n <= 0 then RndMod := 0 else RndMod := LongInt(Rnd mod LongWord(n));
end;

{ ---- Checks ---- }

function HexOk(const s: String; want: LongInt): Boolean;
var
  i: LongInt;
begin
  HexOk := False;
  if Length(s) <> want then Exit;
  for i := 1 to Length(s) do
    if not (s[i] in ['0'..'9', 'a'..'f']) then Exit;
  HexOk := True;
end;

function ShaStreamed(const buf: array of Byte; len: LongInt): String;
var
  h: TSha256;
  d: TSha256Digest;
  pos, chunk: LongInt;
begin
  h := TSha256.Create;
  try
    pos := 0;
    while pos < len do begin
      chunk := 1 + RndMod(64);
      if chunk > len - pos then chunk := len - pos;
      h.Update(buf[pos], chunk);
      Inc(pos, chunk);
    end;
    h.Final(d);
    ShaStreamed := PhashSha256Hex(d);
  finally
    h.Free;
  end;
end;

function Md5Streamed(const buf: array of Byte; len: LongInt): String;
var
  h: TMd5;
  d: TMd5Digest;
  pos, chunk: LongInt;
begin
  h := TMd5.Create;
  try
    pos := 0;
    while pos < len do begin
      chunk := 1 + RndMod(64);
      if chunk > len - pos then chunk := len - pos;
      h.Update(buf[pos], chunk);
      Inc(pos, chunk);
    end;
    h.Final(d);
    Md5Streamed := PhashMd5Hex(d);
  finally
    h.Free;
  end;
end;

procedure Fail(const what: String; len: LongInt);
begin
  WriteLn(StdErr, 'fuzz: MISMATCH (', what, ') at len ', len);
  Halt(1);
end;

{ ---- Main ---- }

const
  MAXLEN = 320;   { crosses several 64-byte blocks and the padding edge }
var
  seed0, iter, i, len, j: LongInt;
  buf: array of Byte;
  oneSha, strSha, oneMd5, strMd5: String;
begin
  seed0 := 1;
  iter := 200000;
  if ParamCount >= 1 then seed0 := StrToIntDef(ParamStr(1), 1);
  if ParamCount >= 2 then iter := StrToIntDef(ParamStr(2), 200000);

  rngState := QWord(seed0);
  if rngState = 0 then rngState := QWord($9E3779B97F4A7C15);
  WriteLn('fuzz: seed=', seed0, ', iterations=', iter);
  Flush(Output);

  SetLength(buf, MAXLEN);
  for i := 1 to iter do begin
    len := RndMod(MAXLEN + 1);
    for j := 0 to len - 1 do
      buf[j] := Byte(Rnd and $FF);

    oneSha := PhashSha256Buf(buf[0], len);
    strSha := ShaStreamed(buf, len);
    if oneSha <> strSha then Fail('sha256', len);
    if not HexOk(oneSha, 64) then Fail('sha256 hex', len);

    oneMd5 := PhashMd5Buf(buf[0], len);
    strMd5 := Md5Streamed(buf, len);
    if oneMd5 <> strMd5 then Fail('md5', len);
    if not HexOk(oneMd5, 32) then Fail('md5 hex', len);

    if (i mod 100000) = 0 then begin
      WriteLn(StdErr, 'fuzz: ', i, ' / ', iter);
      Flush(StdErr);
    end;
  end;
  WriteLn('fuzz: completed ', iter, ' iterations, all digests consistent');
end.
