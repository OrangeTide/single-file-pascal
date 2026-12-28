{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 27, 2026 }
unit pdata;
{** Locate an application's read-only data directory, for assets an app ships
  rather than files a user edits.

  A program that loads bundled assets (images, fonts, sounds, binaries) cannot
  assume its working directory. A launcher sets none, an install puts the data
  under a prefix, and a macOS bundle hides it inside Contents/Resources. This
  unit finds the data root once, relative to the running executable, and
  resolves asset paths against it.

  A valid root holds a marker subdirectory (default "assets"), which tells a
  real data root apart from an unrelated directory. Search order, first whose
  marker exists wins:

    1. $<APPID>_DATA, if set: an explicit override naming the root.
    2. the directory holding the executable (a portable copy).
    3. <exedir>/../share/<appid>: the Unix install layout.
    4. <exedir>/../Resources: the macOS bundle layout.
    5. the working directory: running from the source tree (root is '', so
       paths pass through unchanged and a loader reports its own missing file).

  The app id defaults to the executable's base name and drives both the env
  override name and the share subdirectory; set it with PdataSetAppId. An app
  that already knows its root can skip the search with PdataSetRoot. }

{$mode objfpc}{$H+}

interface

type
  TDataBytes = array of Byte;

{** The app identity used for the env override and the share subdirectory: the
  explicit name when given, else the executable's base name without extension. }
function PdataAppId(const explicit: String = ''): String;

{** Set the app id, replacing the derived one. Invalidates any cached root. }
procedure PdataSetAppId(const id: String);

{** Set the marker subdirectory that identifies a valid data root (default
  "assets"). Invalidates any cached root. }
procedure PdataSetMarker(const name: String);

{** Force the data root to dir, skipping the search. Pass '' to clear it and
  return to searching. Useful when the host app already knows its data path. }
procedure PdataSetRoot(const dir: String);

{** Forget the cached root and any forced root, so the next lookup searches
  again. Leaves the app id and marker as set. }
procedure PdataReset;

{** The resolved data root with a trailing delimiter, or '' when none was found
  and paths resolve against the working directory. }
function PdataRoot: String;

{** Resolve a relative asset path (for example 'assets/font.ttf') against the
  data root. }
function PdataPath(const rel: String): String;

{** True when the asset at rel exists, as a file or a directory. }
function PdataExists(const rel: String): Boolean;

{** Read the whole asset at rel into bytes. Returns False, with bytes empty,
  when the file cannot be opened or is larger than a dynamic array can hold. An
  empty file reads as True with no bytes. }
function PdataReadFile(const rel: String; out bytes: TDataBytes): Boolean;

implementation

uses SysUtils, Classes {$ifdef unix}, BaseUnix{$endif};

var
  gRoot: String;              { chosen root, trailing delimiter, or '' for cwd }
  gResolved: Boolean = False;
  gAppId: String = '';        { explicit app id, or '' to derive from the exe }
  gMarker: String = 'assets';
  gForced: String = '';       { forced root from PdataSetRoot, or '' }

function PdataAppId(const explicit: String): String;
begin
  if explicit <> '' then
    PdataAppId := explicit
  else if gAppId <> '' then
    PdataAppId := gAppId
  else
    PdataAppId := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
end;

procedure PdataSetAppId(const id: String);
begin
  gAppId := id;
  gResolved := False;
end;

procedure PdataSetMarker(const name: String);
begin
  if name <> '' then gMarker := name;
  gResolved := False;
end;

procedure PdataSetRoot(const dir: String);
begin
  gForced := dir;
  gResolved := False;
end;

procedure PdataReset;
begin
  gForced := '';
  gResolved := False;
end;

{ The environment variable name for an app id: the id uppercased with every
  character outside A..Z, 0..9 mapped to '_', plus a _DATA suffix. }
function EnvName(const id: String): String;
var
  i: LongInt;
  c: Char;
begin
  EnvName := '';
  for i := 1 to Length(id) do begin
    c := UpCase(id[i]);
    if not (c in ['A'..'Z', '0'..'9']) then c := '_';
    EnvName := EnvName + c;
  end;
  EnvName := EnvName + '_DATA';
end;

{ The directory holding the running executable, with a trailing delimiter. On
  Linux /proc/self/exe is the real path even when launched by a bare name
  through PATH, which argv[0] is not. }
function ExeDir: String;
{$ifdef linux}
var
  link: String;
{$endif}
begin
{$ifdef linux}
  link := fpReadLink('/proc/self/exe');
  if link <> '' then
    Exit(IncludeTrailingPathDelimiter(ExtractFileDir(link)));
{$endif}
  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

{ True when base (trailing delimiter included) holds the marker directory. }
function HasMarker(const base: String): Boolean;
begin
  HasMarker := DirectoryExists(base + gMarker);
end;

procedure Resolve;
var
  env, exe, cand, id: String;
begin
  gResolved := True;
  gRoot := '';

  if gForced <> '' then begin
    gRoot := IncludeTrailingPathDelimiter(gForced);
    Exit;
  end;

  id := PdataAppId;

  env := GetEnvironmentVariable(EnvName(id));
  if env <> '' then begin
    env := IncludeTrailingPathDelimiter(env);
    if HasMarker(env) then begin gRoot := env; Exit; end;
  end;

  exe := ExeDir;
  if HasMarker(exe) then begin gRoot := exe; Exit; end;

  cand := IncludeTrailingPathDelimiter(
            ExpandFileName(exe + '..' + PathDelim + 'share' + PathDelim + id));
  if HasMarker(cand) then begin gRoot := cand; Exit; end;

  cand := IncludeTrailingPathDelimiter(
            ExpandFileName(exe + '..' + PathDelim + 'Resources'));
  if HasMarker(cand) then begin gRoot := cand; Exit; end;

  { None found: gRoot stays '' and paths resolve against the cwd. }
end;

function PdataRoot: String;
begin
  if not gResolved then Resolve;
  PdataRoot := gRoot;
end;

function PdataPath(const rel: String): String;
begin
  PdataPath := PdataRoot + rel;
end;

function PdataExists(const rel: String): Boolean;
var
  p: String;
begin
  p := PdataPath(rel);
  PdataExists := FileExists(p) or DirectoryExists(p);
end;

function PdataReadFile(const rel: String; out bytes: TDataBytes): Boolean;
var
  fs: TFileStream;
  n: Int64;
begin
  SetLength(bytes, 0);
  PdataReadFile := False;
  try
    fs := TFileStream.Create(PdataPath(rel), fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;
  try
    n := fs.Size;
    if n > MaxInt then Exit;        { too large for a dynamic array index }
    if n > 0 then begin
      SetLength(bytes, n);
      fs.ReadBuffer(bytes[0], n);
    end;
    PdataReadFile := True;
  finally
    fs.Free;
  end;
end;

end.
