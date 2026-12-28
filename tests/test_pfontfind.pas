{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_pfontfind;
{** Test runner for the pfontfind system-font locator.
  Most of pfontfind depends on the host's installed fonts, so the suite checks
  what it can make deterministic: the environment override wins and names the
  given file, a missing override is ignored, the result is always '' or a
  readable file, and a family carrying shell metacharacters cannot run a command
  (the fc-match injection fix). Exits non-zero if any check fails. }

{$mode objfpc}{$H+}

uses SysUtils, pfontfind;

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

{$ifdef unix}
function setenv(n, v: PChar; o: LongInt): LongInt; cdecl;
  external 'c' name 'setenv';
function unsetenv(n: PChar): LongInt; cdecl; external 'c' name 'unsetenv';
{$endif}

{ A temp path that does not exist: make a unique name, then delete the file. }
function MissingPath: String;
var
  p: String;
begin
  p := GetTempFileName('', 'pff');
  DeleteFile(p);
  MissingPath := p;
end;

{ A fresh empty file that exists, so IfFile accepts it as a font path. }
function TouchPath: String;
var
  p: String;
  h: THandle;
begin
  p := GetTempFileName('', 'pff');
  h := FileCreate(p);
  if h <> THandle(-1) then FileClose(h);
  TouchPath := p;
end;

var
  r, existing, custom, miss, sentinel: String;
begin
{$ifdef unix}
  { The override variable wins and returns exactly the named existing file. }
  existing := TouchPath;
  setenv('PFONT', PChar(existing), 1);
  Eq('env override', PfontFindFile(''), existing);

  { A caller-named override variable works the same way. }
  custom := TouchPath;
  setenv('MYFONT', PChar(custom), 1);
  Eq('custom env var', PfontFindFile('', 'MYFONT'), custom);
  unsetenv('MYFONT');

  { An override naming a missing file is ignored, not returned. }
  miss := MissingPath;
  setenv('PFONT', PChar(miss), 1);
  Ok('missing override ignored', PfontFindFile('') <> miss);
  unsetenv('PFONT');

  { A family carrying a shell command must not run it: with the fc-match
    argument quoted, the sentinel file is never created. }
  sentinel := MissingPath;
  PfontFindFile('sans; touch ' + sentinel);
  Ok('no injection via semicolon', not FileExists(sentinel));

  sentinel := MissingPath;
  PfontFindFile('sans`touch ' + sentinel + '`');
  Ok('no injection via backticks', not FileExists(sentinel));

  sentinel := MissingPath;
  PfontFindFile('$(touch ' + sentinel + ')');
  Ok('no injection via command substitution', not FileExists(sentinel));

  DeleteFile(existing);
  DeleteFile(custom);
{$endif}

  { Whatever the host has, the result is always '' or a readable file. }
  r := PfontFindFile('');
  Ok('default empty or file', (r = '') or FileExists(r));
  r := PfontFindFile('monospace');
  Ok('monospace empty or file', (r = '') or FileExists(r));
  r := PfontFindFile('serif');
  Ok('serif empty or file', (r = '') or FileExists(r));

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
