{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 27, 2026 }
unit phash;
{** SHA-256 and MD5, streaming, with buffer and file helpers.

  Self-contained so a project needs no external crypto library. These are for
  fingerprinting content, verifying a download against a published checksum, or
  move detection, not for any security purpose. Both follow their specifications
  (FIPS 180-4 for SHA-256, RFC 1321 for MD5) and are verified against the
  standard test vectors.

  Use a streaming class (TSha256, TMd5) to hash data in pieces, or a free
  function for a buffer or a whole file in one call. The file helpers return the
  empty string when the file cannot be read, so no call raises. }

{$mode objfpc}{$H+}
{$Q-}{$R-}  { the hashes rely on 32-bit wraparound; no overflow/range checks }

interface

uses
  Classes, SysUtils;

type
  TSha256Digest = array[0..31] of Byte;

  {** Streaming SHA-256. Create one, Update with data any number of times, then
    Final to read the digest. Reuse after Init. }
  TSha256 = class
  private
    FState: array[0..7] of Cardinal;
    FBuffer: array[0..63] of Byte;
    FBufLen: LongInt;
    FTotalBits: QWord;
    procedure ProcessBlock(const block);
  public
    constructor Create;
    procedure Init;
    procedure Update(const data; len: LongInt);
    procedure Final(out digest: TSha256Digest);
  end;

  TMd5Digest = array[0..15] of Byte;

  {** Streaming MD5, same shape as TSha256. }
  TMd5 = class
  private
    FState: array[0..3] of Cardinal;
    FBuffer: array[0..63] of Byte;
    FBufLen: LongInt;
    FTotalBits: QWord;
    procedure ProcessBlock(const block);
  public
    constructor Create;
    procedure Init;
    procedure Update(const data; len: LongInt);
    procedure Final(out digest: TMd5Digest);
  end;

{** Lowercase hex of a SHA-256 digest. }
function PhashSha256Hex(const digest: TSha256Digest): String;
{** Lowercase hex SHA-256 of a memory buffer. }
function PhashSha256Buf(const data; len: LongInt): String;
{** Lowercase hex SHA-256 of a whole file, streamed in chunks, or '' when the
  file cannot be read. }
function PhashSha256File(const path: String): String;

{** Lowercase hex of an MD5 digest. }
function PhashMd5Hex(const digest: TMd5Digest): String;
{** Lowercase hex MD5 of a memory buffer. }
function PhashMd5Buf(const data; len: LongInt): String;
{** Lowercase hex MD5 of a whole file, or '' when the file cannot be read. }
function PhashMd5File(const path: String): String;

{** Hex hash of a file by algorithm name, 'sha256' or 'md5' (case-insensitive).
  Returns '' for an unknown algorithm or an unreadable file. }
function PhashFile(const algo, path: String): String;

implementation

{ ---- SHA-256 ---- }

const
  K: array[0..63] of Cardinal = (
    $428a2f98, $71374491, $b5c0fbcf, $e9b5dba5, $3956c25b, $59f111f1,
    $923f82a4, $ab1c5ed5, $d807aa98, $12835b01, $243185be, $550c7dc3,
    $72be5d74, $80deb1fe, $9bdc06a7, $c19bf174, $e49b69c1, $efbe4786,
    $0fc19dc6, $240ca1cc, $2de92c6f, $4a7484aa, $5cb0a9dc, $76f988da,
    $983e5152, $a831c66d, $b00327c8, $bf597fc7, $c6e00bf3, $d5a79147,
    $06ca6351, $14292967, $27b70a85, $2e1b2138, $4d2c6dfc, $53380d13,
    $650a7354, $766a0abb, $81c2c92e, $92722c85, $a2bfe8a1, $a81a664b,
    $c24b8b70, $c76c51a3, $d192e819, $d6990624, $f40e3585, $106aa070,
    $19a4c116, $1e376c08, $2748774c, $34b0bcb5, $391c0cb3, $4ed8aa4a,
    $5b9cca4f, $682e6ff3, $748f82ee, $78a5636f, $84c87814, $8cc70208,
    $90befffa, $a4506ceb, $bef9a3f7, $c67178f2);

function Ror(x: Cardinal; n: Byte): Cardinal; inline;
begin
  Ror := (x shr n) or (x shl (32 - n));
end;

constructor TSha256.Create;
begin
  inherited Create;
  Init;
end;

procedure TSha256.Init;
begin
  FState[0] := $6a09e667;
  FState[1] := $bb67ae85;
  FState[2] := $3c6ef372;
  FState[3] := $a54ff53a;
  FState[4] := $510e527f;
  FState[5] := $9b05688c;
  FState[6] := $1f83d9ab;
  FState[7] := $5be0cd19;
  FBufLen := 0;
  FTotalBits := 0;
end;

procedure TSha256.ProcessBlock(const block);
var
  b: array[0..63] of Byte absolute block;
  w: array[0..63] of Cardinal;
  a, c, d, e, f, g, h, bb, t1, t2, s0, s1, ch, maj: Cardinal;
  i: LongInt;
begin
  for i := 0 to 15 do
    w[i] := (Cardinal(b[i * 4]) shl 24) or (Cardinal(b[i * 4 + 1]) shl 16)
         or (Cardinal(b[i * 4 + 2]) shl 8) or Cardinal(b[i * 4 + 3]);
  for i := 16 to 63 do begin
    s0 := Ror(w[i - 15], 7) xor Ror(w[i - 15], 18) xor (w[i - 15] shr 3);
    s1 := Ror(w[i - 2], 17) xor Ror(w[i - 2], 19) xor (w[i - 2] shr 10);
    w[i] := w[i - 16] + s0 + w[i - 7] + s1;
  end;

  a := FState[0]; bb := FState[1]; c := FState[2]; d := FState[3];
  e := FState[4]; f := FState[5]; g := FState[6]; h := FState[7];

  for i := 0 to 63 do begin
    s1 := Ror(e, 6) xor Ror(e, 11) xor Ror(e, 25);
    ch := (e and f) xor ((not e) and g);
    t1 := h + s1 + ch + K[i] + w[i];
    s0 := Ror(a, 2) xor Ror(a, 13) xor Ror(a, 22);
    maj := (a and bb) xor (a and c) xor (bb and c);
    t2 := s0 + maj;
    h := g; g := f; f := e; e := d + t1;
    d := c; c := bb; bb := a; a := t1 + t2;
  end;

  Inc(FState[0], a); Inc(FState[1], bb); Inc(FState[2], c); Inc(FState[3], d);
  Inc(FState[4], e); Inc(FState[5], f); Inc(FState[6], g); Inc(FState[7], h);
end;

procedure TSha256.Update(const data; len: LongInt);
var
  src: PByte;
  take: LongInt;
begin
  src := @data;
  Inc(FTotalBits, QWord(len) * 8);
  while len > 0 do begin
    take := 64 - FBufLen;
    if take > len then
      take := len;
    Move(src^, FBuffer[FBufLen], take);
    Inc(FBufLen, take);
    Inc(src, take);
    Dec(len, take);
    if FBufLen = 64 then begin
      ProcessBlock(FBuffer);
      FBufLen := 0;
    end;
  end;
end;

procedure TSha256.Final(out digest: TSha256Digest);
var
  pad: array[0..63] of Byte;
  padLen, i: LongInt;
  bits: QWord;
begin
  bits := FTotalBits;
  FillChar(pad, SizeOf(pad), 0);
  pad[0] := $80;
  { Pad so the length lands in the final 8 bytes of a block. }
  if FBufLen < 56 then
    padLen := 56 - FBufLen
  else
    padLen := 120 - FBufLen;
  Update(pad, padLen);

  for i := 0 to 7 do
    pad[i] := Byte(bits shr ((7 - i) * 8));
  Update(pad, 8);

  for i := 0 to 7 do begin
    digest[i * 4]     := Byte(FState[i] shr 24);
    digest[i * 4 + 1] := Byte(FState[i] shr 16);
    digest[i * 4 + 2] := Byte(FState[i] shr 8);
    digest[i * 4 + 3] := Byte(FState[i]);
  end;
end;

{ ---- MD5 ---- }

const
  Md5K: array[0..63] of Cardinal = (
    $d76aa478, $e8c7b756, $242070db, $c1bdceee, $f57c0faf, $4787c62a,
    $a8304613, $fd469501, $698098d8, $8b44f7af, $ffff5bb1, $895cd7be,
    $6b901122, $fd987193, $a679438e, $49b40821, $f61e2562, $c040b340,
    $265e5a51, $e9b6c7aa, $d62f105d, $02441453, $d8a1e681, $e7d3fbc8,
    $21e1cde6, $c33707d6, $f4d50d87, $455a14ed, $a9e3e905, $fcefa3f8,
    $676f02d9, $8d2a4c8a, $fffa3942, $8771f681, $6d9d6122, $fde5380c,
    $a4beea44, $4bdecfa9, $f6bb4b60, $bebfbc70, $289b7ec6, $eaa127fa,
    $d4ef3085, $04881d05, $d9d4d039, $e6db99e5, $1fa27cf8, $c4ac5665,
    $f4292244, $432aff97, $ab9423a7, $fc93a039, $655b59c3, $8f0ccc92,
    $ffeff47d, $85845dd1, $6fa87e4f, $fe2ce6e0, $a3014314, $4e0811a1,
    $f7537e82, $bd3af235, $2ad7d2bb, $eb86d391);
  Md5S: array[0..63] of Byte = (
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21);

function Rol(x: Cardinal; n: Byte): Cardinal; inline;
begin
  Rol := (x shl n) or (x shr (32 - n));
end;

constructor TMd5.Create;
begin
  inherited Create;
  Init;
end;

procedure TMd5.Init;
begin
  FState[0] := $67452301;
  FState[1] := $efcdab89;
  FState[2] := $98badcfe;
  FState[3] := $10325476;
  FBufLen := 0;
  FTotalBits := 0;
end;

procedure TMd5.ProcessBlock(const block);
var
  p: array[0..63] of Byte absolute block;
  m: array[0..15] of Cardinal;
  a, b, c, d, f: Cardinal;
  i, g: LongInt;
begin
  for i := 0 to 15 do
    m[i] := Cardinal(p[i * 4]) or (Cardinal(p[i * 4 + 1]) shl 8)
         or (Cardinal(p[i * 4 + 2]) shl 16) or (Cardinal(p[i * 4 + 3]) shl 24);

  a := FState[0]; b := FState[1]; c := FState[2]; d := FState[3];
  for i := 0 to 63 do begin
    if i < 16 then begin
      f := (b and c) or ((not b) and d); g := i;
    end
    else if i < 32 then begin
      f := (d and b) or ((not d) and c); g := (5 * i + 1) and 15;
    end
    else if i < 48 then begin
      f := b xor c xor d; g := (3 * i + 5) and 15;
    end
    else begin
      f := c xor (b or (not d)); g := (7 * i) and 15;
    end;
    f := f + a + Md5K[i] + m[g];
    a := d; d := c; c := b;
    b := b + Rol(f, Md5S[i]);
  end;
  Inc(FState[0], a); Inc(FState[1], b); Inc(FState[2], c); Inc(FState[3], d);
end;

procedure TMd5.Update(const data; len: LongInt);
var
  src: PByte;
  take: LongInt;
begin
  src := @data;
  Inc(FTotalBits, QWord(len) * 8);
  while len > 0 do begin
    take := 64 - FBufLen;
    if take > len then
      take := len;
    Move(src^, FBuffer[FBufLen], take);
    Inc(FBufLen, take);
    Inc(src, take);
    Dec(len, take);
    if FBufLen = 64 then begin
      ProcessBlock(FBuffer);
      FBufLen := 0;
    end;
  end;
end;

procedure TMd5.Final(out digest: TMd5Digest);
var
  pad: array[0..63] of Byte;
  padLen, i: LongInt;
  bits: QWord;
begin
  bits := FTotalBits;
  FillChar(pad, SizeOf(pad), 0);
  pad[0] := $80;
  if FBufLen < 56 then
    padLen := 56 - FBufLen
  else
    padLen := 120 - FBufLen;
  Update(pad, padLen);

  { 64-bit length, little-endian. }
  for i := 0 to 7 do
    pad[i] := Byte(bits shr (i * 8));
  Update(pad, 8);

  for i := 0 to 3 do begin
    digest[i * 4]     := Byte(FState[i]);
    digest[i * 4 + 1] := Byte(FState[i] shr 8);
    digest[i * 4 + 2] := Byte(FState[i] shr 16);
    digest[i * 4 + 3] := Byte(FState[i] shr 24);
  end;
end;

{ ---- Hex and buffer helpers ---- }

const
  HEX = '0123456789abcdef';

function PhashSha256Hex(const digest: TSha256Digest): String;
var
  i: LongInt;
begin
  SetLength(Result, 64);
  for i := 0 to 31 do begin
    Result[i * 2 + 1] := HEX[(digest[i] shr 4) + 1];
    Result[i * 2 + 2] := HEX[(digest[i] and $0F) + 1];
  end;
end;

function PhashMd5Hex(const digest: TMd5Digest): String;
var
  i: LongInt;
begin
  SetLength(Result, 32);
  for i := 0 to 15 do begin
    Result[i * 2 + 1] := HEX[(digest[i] shr 4) + 1];
    Result[i * 2 + 2] := HEX[(digest[i] and $0F) + 1];
  end;
end;

function PhashSha256Buf(const data; len: LongInt): String;
var
  h: TSha256;
  digest: TSha256Digest;
begin
  h := TSha256.Create;
  try
    h.Update(data, len);
    h.Final(digest);
    Result := PhashSha256Hex(digest);
  finally
    h.Free;
  end;
end;

function PhashMd5Buf(const data; len: LongInt): String;
var
  h: TMd5;
  digest: TMd5Digest;
begin
  h := TMd5.Create;
  try
    h.Update(data, len);
    h.Final(digest);
    Result := PhashMd5Hex(digest);
  finally
    h.Free;
  end;
end;

{ ---- File helpers ---- }

const
  CHUNK = 65536;

function PhashSha256File(const path: String): String;
var
  fs: TFileStream;
  h: TSha256;
  buf: array of Byte;
  got: LongInt;
  digest: TSha256Digest;
begin
  Result := '';
  try
    fs := TFileStream.Create(path, fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;
  h := TSha256.Create;
  SetLength(buf, CHUNK);
  try
    repeat
      got := fs.Read(buf[0], CHUNK);
      if got > 0 then
        h.Update(buf[0], got);
    until got <= 0;
    h.Final(digest);
    Result := PhashSha256Hex(digest);
  finally
    fs.Free;
    h.Free;
  end;
end;

function PhashMd5File(const path: String): String;
var
  fs: TFileStream;
  h: TMd5;
  buf: array of Byte;
  got: LongInt;
  digest: TMd5Digest;
begin
  Result := '';
  try
    fs := TFileStream.Create(path, fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;
  h := TMd5.Create;
  SetLength(buf, CHUNK);
  try
    repeat
      got := fs.Read(buf[0], CHUNK);
      if got > 0 then
        h.Update(buf[0], got);
    until got <= 0;
    h.Final(digest);
    Result := PhashMd5Hex(digest);
  finally
    fs.Free;
    h.Free;
  end;
end;

function PhashFile(const algo, path: String): String;
begin
  if SameText(algo, 'sha256') then
    Result := PhashSha256File(path)
  else if SameText(algo, 'md5') then
    Result := PhashMd5File(path)
  else
    Result := '';
end;

end.
