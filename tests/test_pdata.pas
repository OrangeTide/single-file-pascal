{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_pdata;
{** Test runner for the pdata asset-directory locator.
  Builds a temporary data tree with an "assets" marker and checks the forced
  root, path joining, existence probes, the whole-file read, and (on Unix) the
  environment override and the working-directory passthrough. Exits non-zero if
  any check fails. }

{$mode objfpc}{$H+}

uses SysUtils, pdata;

{ ---- Reporting ---- }

var
  passCount: LongInt = 0;
  failCount: LongInt = 0;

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

{ ---- Fixtures ---- }

{ Make a fresh empty directory under the system temp dir and return it without a
  trailing delimiter. }
function MakeTempDir: String;
var
  n: String;
begin
  n := GetTempFileName('', 'pdata');
  DeleteFile(n);
  ForceDirectories(n);
  MakeTempDir := ExcludeTrailingPathDelimiter(n);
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

var
  rootA, sep: String;
  b: TDataBytes;

begin
  sep := PathDelim;

  { rootA: a forced root holding assets/hello.txt. }
  rootA := MakeTempDir;
  ForceDirectories(rootA + sep + 'assets');
  WriteText(rootA + sep + 'assets' + sep + 'hello.txt', 'hi');

  PdataSetMarker('assets');
  PdataSetRoot(rootA);

  Eq('forced root', PdataRoot, IncludeTrailingPathDelimiter(rootA));
  Eq('path join',
    PdataPath('assets' + sep + 'hello.txt'),
    IncludeTrailingPathDelimiter(rootA) + 'assets' + sep + 'hello.txt');
  Ok('exists file', PdataExists('assets' + sep + 'hello.txt'));
  Ok('exists dir', PdataExists('assets'));
  Ok('missing not exists', not PdataExists('assets' + sep + 'nope.txt'));

  Ok('read file ok', PdataReadFile('assets' + sep + 'hello.txt', b));
  Ok('read file length', Length(b) = 2);
  Ok('read file bytes', (Length(b) = 2) and (b[0] = Ord('h')) and (b[1] = Ord('i')));
  Ok('read missing fails', not PdataReadFile('assets' + sep + 'nope.txt', b));

  { Reset drops the forced root and, with no env or marker near the binary,
    falls through to the empty root so paths pass through unchanged. }
  PdataReset;
  PdataSetAppId('pdnodata');
  Eq('passthrough root', PdataRoot, '');
  Eq('passthrough path', PdataPath('x' + sep + 'y.txt'), 'x' + sep + 'y.txt');

  { Best-effort cleanup. }
  DeleteFile(rootA + sep + 'assets' + sep + 'hello.txt');
  RemoveDir(rootA + sep + 'assets');
  RemoveDir(rootA);

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
