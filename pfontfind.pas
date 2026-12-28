{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 27, 2026 }
unit pfontfind;
{** Find a usable system font at run time, so an app needs no hardcoded path.

  PfontFindFile returns a readable TrueType file, or '' when it finds none. It looks
  in order: an override environment variable (PFONT by default), then a
  platform-specific pick, then a short list of common system locations. On Linux
  the platform step asks fontconfig (fc-match) for a family; macOS maps the
  family to a shipped system font, and also tries fontconfig in case it was
  installed; Windows scans the system Fonts directory. No font path is baked into
  the source, and every candidate is checked before it is returned.

  This keeps a machine's font layout out of the code and out of the build, so a
  program built anywhere can still open a window with text. An app that ships its
  own font should locate it first (for example with pdata) and fall back to
  PfontFindFile only when the bundled file is missing. }

{$mode objfpc}{$H+}

interface

{** A readable TrueType path, or '' if none is found. prefer names a fontconfig
  family to try first, for example 'monospace'; '' means a default sans. envVar
  names the override environment variable checked first; '' skips it. On Windows
  prefer is ignored, since there is no fontconfig. }
function PfontFindFile(const prefer: String = ''; const envVar: String = 'PFONT'): String;

implementation

uses
  SysUtils {$IFDEF UNIX}, Unix{$ENDIF};

{$IFDEF UNIX}
{ Read the environment through libc, so a value the process set itself (not only
  one inherited at startup) is seen too. }
function getenv(name: PChar): PChar; cdecl; external 'c' name 'getenv';

function ReadEnv(const name: String): String;
var
  p: PChar;
begin
  if name = '' then begin ReadEnv := ''; Exit; end;
  p := getenv(PChar(name));
  if p = nil then ReadEnv := '' else ReadEnv := String(p);
end;
{$ELSE}
function ReadEnv(const name: String): String;
begin
  if name = '' then begin ReadEnv := ''; Exit; end;
  { Qualify it: the Windows unit also exports a three-argument
    GetEnvironmentVariable. }
  ReadEnv := SysUtils.GetEnvironmentVariable(name);
end;
{$ENDIF}

{ Return path if it names an existing file, else ''. }
function IfFile(const path: String): String;
begin
  if (path <> '') and FileExists(path) then IfFile := path else IfFile := '';
end;

{$IFDEF UNIX}
{ Wrap s in single quotes for /bin/sh, so shell metacharacters in it are passed
  literally as one argument and never interpreted. A single quote in s is
  emitted as the sequence '\'' (close, escaped quote, reopen). }
function ShellQuote(const s: String): String;
const
  Q = #39;   { a single quote }
var
  i: LongInt;
begin
  ShellQuote := Q;
  for i := 1 to Length(s) do
    if s[i] = Q then ShellQuote := ShellQuote + Q + '\' + Q + Q
    else ShellQuote := ShellQuote + s[i];
  ShellQuote := ShellQuote + Q;
end;

{ Ask fontconfig for a family's file through fc-match. Returns '' if fc-match is
  absent, fails, or names no readable file. The family is shell-quoted, so a
  value with spaces or shell metacharacters is safe. }
function FcMatch(const family: String): String;
var
  f: Text;
  line, fam, cmd: String;
begin
  FcMatch := '';
  if family = '' then fam := 'sans-serif' else fam := family;
  cmd := 'fc-match --format=%{file} ' + ShellQuote(fam) + ' 2>/dev/null';
  line := '';
  { POpen forks; flush first so the child does not reprint our buffered stdout. }
  Flush(Output);
  try
    POpen(f, cmd, 'r');
    if not Eof(f) then ReadLn(f, line);
    PClose(f);
  except
    Exit;
  end;
  FcMatch := IfFile(Trim(line));
end;
{$ENDIF}

{ The platform's own pick: fontconfig on Unix, the Windows Fonts directory on
  Windows. Returns '' when the platform offers nothing. }
function PlatformFont(const prefer: String): String;
{$IFDEF WINDOWS}
var
  winDir, fontDir, r: String;
  i: LongInt;
const
  { Common fonts shipped with Windows, a sans first. }
  winFonts: array[0..4] of String = (
    'segoeui.ttf', 'arial.ttf', 'tahoma.ttf', 'verdana.ttf', 'calibri.ttf'
  );
begin
  PlatformFont := '';
  winDir := ReadEnv('WINDIR');
  if winDir = '' then winDir := ReadEnv('SystemRoot');
  if winDir = '' then winDir := 'C:\Windows';
  fontDir := IncludeTrailingPathDelimiter(winDir) + 'Fonts\';
  for i := 0 to High(winFonts) do begin
    r := IfFile(fontDir + winFonts[i]);
    if r <> '' then Exit(r);
  end;
end;
{$ELSE}
  {$IFDEF DARWIN}
var
  r, lp: String;
  i: LongInt;
const
  { macOS has no fontconfig, so map the requested family to a shipped system
    font. Plain .ttf files come first; FreeType reads a .ttc collection too, but
    a single face is the safer default. Geneva is the classic Mac UI face. }
  macSans: array[0..3] of String = (
    '/System/Library/Fonts/Supplemental/Arial.ttf',
    '/System/Library/Fonts/Geneva.ttf',
    '/System/Library/Fonts/Helvetica.ttc',
    '/System/Library/Fonts/SFNS.ttf'
  );
  macMono: array[0..2] of String = (
    '/System/Library/Fonts/Monaco.ttf',
    '/System/Library/Fonts/Menlo.ttc',
    '/System/Library/Fonts/Supplemental/Courier New.ttf'
  );
begin
  PlatformFont := '';
  { fontconfig is not part of macOS; try it in case it was installed, then fall
    back to the system font folders. }
  r := FcMatch(prefer);
  if r <> '' then Exit(r);
  lp := LowerCase(prefer);
  if (Pos('mono', lp) > 0) or (Pos('courier', lp) > 0) then
    for i := 0 to High(macMono) do begin
      r := IfFile(macMono[i]);
      if r <> '' then Exit(r);
    end;
  for i := 0 to High(macSans) do begin
    r := IfFile(macSans[i]);
    if r <> '' then Exit(r);
  end;
end;
  {$ELSE}
begin
  PlatformFont := FcMatch(prefer);
end;
  {$ENDIF}
{$ENDIF}

function PfontFindFile(const prefer: String; const envVar: String): String;
var
  r: String;
  i: LongInt;
const
  common: array[0..5] of String = (
{$IFDEF WINDOWS}
    'C:\Windows\Fonts\segoeui.ttf',
    'C:\Windows\Fonts\arial.ttf',
    'C:\Windows\Fonts\tahoma.ttf',
    'C:\Windows\Fonts\verdana.ttf',
    'C:\Windows\Fonts\calibri.ttf',
    'C:\Windows\Fonts\cour.ttf'
{$ELSE}
  {$IFDEF DARWIN}
    '/System/Library/Fonts/Supplemental/Arial.ttf',
    '/System/Library/Fonts/Geneva.ttf',
    '/System/Library/Fonts/Helvetica.ttc',
    '/System/Library/Fonts/Monaco.ttf',
    '/System/Library/Fonts/SFNS.ttf',
    '/System/Library/Fonts/Supplemental/Verdana.ttf'
  {$ELSE}
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/TTF/DejaVuSans.ttf',
    '/usr/share/fonts/dejavu/DejaVuSans.ttf',
    '/usr/local/share/fonts/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/freefont/FreeSans.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf'
  {$ENDIF}
{$ENDIF}
  );
begin
  { 1. an explicit choice from the environment wins }
  r := IfFile(ReadEnv(envVar));
  if r <> '' then Exit(r);

  { 2. the platform's own pick (fontconfig on Unix, the Fonts dir on Windows) }
  r := PlatformFont(prefer);
  if r <> '' then Exit(r);

  { 3. common system locations }
  for i := 0 to High(common) do begin
    r := IfFile(common[i]);
    if r <> '' then Exit(r);
  end;

  PfontFindFile := '';
end;

end.
