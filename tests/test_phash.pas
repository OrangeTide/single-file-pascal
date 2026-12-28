{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_phash;
{** Test runner for the phash SHA-256 and MD5 unit.
  Checks both hashes against the standard test vectors, confirms that streaming
  in one-byte pieces matches a one-shot buffer hash, and that the file helpers
  agree with the buffer helpers and return '' for a missing file. Exits non-zero
  if any check fails. }

{$mode objfpc}{$H+}

uses SysUtils, phash;

var
  passCount: LongInt = 0;
  failCount: LongInt = 0;

procedure Eq(const name, got, want: String);
begin
  if got = want then begin
    Inc(passCount);
    WriteLn('ok   ', name);
  end else begin
    Inc(failCount);
    WriteLn('FAIL ', name, ': got "', got, '", want "', want, '"');
  end;
end;

procedure Ok(const name: String; cond: Boolean);
begin
  if cond then begin
    Inc(passCount);
    WriteLn('ok   ', name);
  end else begin
    Inc(failCount);
    WriteLn('FAIL ', name);
  end;
end;

{ Buffer hash of a string, handling the empty case (no valid s[1]). }
function Sha(const s: String): String;
var
  dummy: Byte = 0;   { a valid address for the len-0 case; never read }
begin
  if s = '' then Sha := PhashSha256Buf(dummy, 0)
  else Sha := PhashSha256Buf(s[1], Length(s));
end;

function Md5(const s: String): String;
var
  dummy: Byte = 0;   { a valid address for the len-0 case; never read }
begin
  if s = '' then Md5 := PhashMd5Buf(dummy, 0)
  else Md5 := PhashMd5Buf(s[1], Length(s));
end;

{ SHA-256 of s fed one byte at a time, to exercise the streaming path. }
function ShaStreamed(const s: String): String;
var
  h: TSha256;
  d: TSha256Digest;
  i: LongInt;
begin
  h := TSha256.Create;
  try
    for i := 1 to Length(s) do
      h.Update(s[i], 1);
    h.Final(d);
    ShaStreamed := PhashSha256Hex(d);
  finally
    h.Free;
  end;
end;

procedure WriteText(const path, text: String);
var
  f: TextFile;
begin
  AssignFile(f, path);
  Rewrite(f);
  Write(f, text);
  CloseFile(f);
end;

const
  FOX = 'The quick brown fox jumps over the lazy dog';
var
  million, tmp: String;
begin
  million := StringOfChar('a', 1000000);

  { SHA-256 standard vectors. }
  Eq('sha256 empty', Sha(''),
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
  Eq('sha256 abc', Sha('abc'),
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  Eq('sha256 fox', Sha(FOX),
    'd7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592');
  Eq('sha256 million a', Sha(million),
    'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');

  { MD5 standard vectors. }
  Eq('md5 empty', Md5(''), 'd41d8cd98f00b204e9800998ecf8427e');
  Eq('md5 abc', Md5('abc'), '900150983cd24fb0d6963f7d28e17f72');
  Eq('md5 fox', Md5(FOX), '9e107d9d372bb6826bd81d3542a419d6');
  Eq('md5 million a', Md5(million), '7707d6ae4e027c70eea2a935c2296f21');

  { Streaming one byte at a time matches the one-shot result. }
  Eq('sha256 streamed fox', ShaStreamed(FOX), Sha(FOX));
  Eq('sha256 streamed million', ShaStreamed(million), Sha(million));

  { File helpers agree with buffer helpers. }
  tmp := GetTempFileName('', 'phash');
  WriteText(tmp, FOX);
  Eq('sha256 file', PhashSha256File(tmp), Sha(FOX));
  Eq('md5 file', PhashMd5File(tmp), Md5(FOX));
  Eq('hashfile sha256', PhashFile('sha256', tmp), Sha(FOX));
  Eq('hashfile case-insensitive', PhashFile('SHA256', tmp), Sha(FOX));
  Eq('hashfile md5', PhashFile('md5', tmp), Md5(FOX));
  Eq('hashfile unknown algo', PhashFile('crc32', tmp), '');
  DeleteFile(tmp);

  Eq('sha256 missing file', PhashSha256File(tmp + '.nope'), '');
  Eq('md5 missing file', PhashMd5File(tmp + '.nope'), '');

  { An empty file hashes as the empty input. }
  tmp := GetTempFileName('', 'phash');
  WriteText(tmp, '');
  Eq('sha256 empty file', PhashSha256File(tmp), Sha(''));
  DeleteFile(tmp);

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
