{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 27, 2026
  Updated: December 28, 2026 }
unit pconfig;
{** A gitconfig-style settings reader.

  The format is git's config format, not INI. A file is a list of sections, each
  a [section] or [section "subsection"] header followed by key = value lines. A
  key may repeat, giving a multi-valued key. A bare key with no = is a valueless
  key, which git reads as the boolean true (see GetBool). A line whose first non-blank
  character is # or ; is a comment; a # or ; later on a line begins a comment
  only when whitespace precedes it, so a value such as a #rrggbb colour survives
  whole. Section and key names compare case-insensitively; a subsection compares
  exactly, as in git.

  Sections and keys keep their file order, so a caller that lists the subsections
  of a section reads them in the order written, and a section whose key names are
  themselves data reads back in order too.

  Every lookup takes a default and returns it when the source, the section, or
  the key is absent, so a missing file is not an error: Load returns False and
  each lookup falls back to its default. Load reads a path; LoadFromString parses
  text already held in memory. }

{$mode objfpc}{$H+}

interface

type
  TStrArr = array of String;

  {** One parsed key = value line, tagged with the section and subsection it fell
    under. HasValue is False for a valueless key, a bare name with no "=", which
    git reads as the boolean true; its Val is then empty. }
  TConfigLine = record
    Sec, Sub, Key, Val: String;
    HasValue: Boolean;
  end;

  {** A loaded gitconfig-style file. Create one, Load a path or LoadFromString,
    then query. Safe to query with nothing loaded: every lookup returns its
    default. }
  TConfig = class
  private
    FLines:  array of TConfigLine;
    FLoaded: Boolean;
    procedure ParseText(const text: String);
    function FindLine(const section, subsection, key: String): LongInt;
  public
    constructor Create;

    {** Read a file into the table, replacing any previous contents. Returns False
      when the file cannot be read, leaving the table empty. }
    function Load(const path: String): Boolean;
    {** Parse text already in memory into the table, replacing any previous
      contents. Always returns True. }
    function LoadFromString(const text: String): Boolean;
    {** Load the first file in paths that exists and reads, in the given order.
      Returns False, leaving the table empty, when none do. }
    function LoadFirst(const paths: array of String): Boolean;
    {** Load an app's config from the standard locations, the simple policy: try
      the per-user file, then the system-wide file, then the read-only default
      shipped with the program, and keep the first that exists (see
      PconfigReadPaths). So a user's own file overrides a packaged default, and a
      program ships a default that works even with no user file. Returns False
      when none is present, which is not an error: lookups fall back to their
      defaults. }
    function LoadApp(const app: String; const name: String = 'config'): Boolean;

    {** The first value of a key, or default when it is absent. An empty
      subsection names the bare [section]. }
    function Get(const section, subsection, key, default: String): String;
    {** The first value read as an integer, or default when it is absent or not a
      whole number. }
    function GetInt(const section, subsection, key: String; default: LongInt): LongInt;
    {** The first value read as a git-style boolean, or default when it is absent
      or not a recognised boolean. True is any of true, yes, on, 1; False is any
      of false, no, off, 0; the word is compared without regard to case. }
    function GetBool(const section, subsection, key: String; default: Boolean): Boolean;
    {** A "a b" pair read as two integers. Returns False, and leaves a and b as
      the caller set them, when the key is absent or malformed. }
    function GetInt2(const section, subsection, key: String; var a, b: LongInt): Boolean;
    {** Like Get, but falls back from [section "subsection"] to the bare [section]
      before the default. }
    function GetFallback(const section, subsection, key, default: String): String;
    {** A path value with a leading ~ (home) and any $VAR expanded. }
    function GetPath(const section, subsection, key, default: String): String;
    {** Every value of a repeated key, in file order. }
    function GetValues(const section, subsection, key: String): TStrArr;
    {** The distinct subsections present under a section, in file order. }
    function Subsections(const section: String): TStrArr;
    {** The distinct keys present under a section and subsection, in file order. }
    function Keys(const section, subsection: String): TStrArr;

    {** Empty the table and mark it loaded, ready to build a config from scratch
      and write it out. }
    procedure Clear;
    {** Set a key's value, replacing the first existing line for that section,
      subsection and key, or appending one when none exists. Use for a
      single-valued key. }
    procedure SetValue(const section, subsection, key, value: String);
    {** Like SetValue, with the value given as an integer. }
    procedure SetInt(const section, subsection, key: String; value: LongInt);
    {** Like SetValue, with the value written as the boolean true or false. }
    procedure SetBool(const section, subsection, key: String; value: Boolean);
    {** Set a valueless key: a bare name written with no = value, which GetBool
      reads back as the boolean true, as in git. Replaces the first existing line
      for the key, or appends one when none exists. }
    procedure SetFlag(const section, subsection, key: String);
    {** Append a value for a key without disturbing any existing line, so a key
      can carry several values (read back with GetValues). }
    procedure AddValue(const section, subsection, key, value: String);
    {** Remove every line for a section, subsection and key. }
    procedure DeleteKey(const section, subsection, key: String);
    {** Serialize the table to gitconfig-style text. Lines keep their stored
      order; a section header is written whenever the section or subsection
      changes, and a value is quoted only when it would not otherwise read back
      unchanged. }
    function SaveToString: String;
    {** Write SaveToString to a file, creating its directory if it is absent.
      Returns False when the directory cannot be made or the file cannot be
      written. }
    function Save(const path: String): Boolean;

    property Loaded: Boolean read FLoaded;
  end;

{** Expand a leading ~ (home) and $VAR references, bare or brace-wrapped. }
function PconfigExpandPath(const p: String): String;

{** An app identity for config paths: the explicit name when given, else the
  executable's base name without its extension. }
function PconfigAppName(const explicit: String = ''): String;

{** The writable per-user config directory for an app, following each platform's
  convention: on Windows %APPDATA%\app; on macOS ~/Library/Application Support/
  app; elsewhere the XDG path $XDG_CONFIG_HOME/app, or ~/.config/app when that
  variable is unset. This is where a program saves a user's settings. }
function PconfigUserDir(const app: String): String;
{** A file inside the per-user config directory. name defaults to "config". This
  is the path to write; use PconfigReadPaths to find one to read. }
function PconfigUserFile(const app: String; const name: String = 'config'): String;

{** The system-wide, read-only config directory for an app: on Windows
  %PROGRAMDATA%\app; on macOS /Library/Application Support/app; elsewhere the
  first of $XDG_CONFIG_DIRS, or /etc/xdg, with /app appended. }
function PconfigSystemDir(const app: String): String;

{** The directory of read-only defaults shipped with the program. On macOS, when
  the program runs from an .app bundle, this is its Contents/Resources; otherwise
  it is the directory holding the executable. }
function PconfigBundledDir: String;

{** The config files to try when reading, most preferred first: the per-user
  file, then the system-wide file, then the bundled default. LoadApp reads the
  first of these that exists. }
function PconfigReadPaths(const app: String; const name: String = 'config'): TStrArr;

implementation

uses
  SysUtils, Classes;

{ ---- Expansion ---- }

{ The home directory, from HOME, falling back to the RTL's notion of it, which
  also covers Windows. }
function HomeDir: String;
begin
  HomeDir := GetEnvironmentVariable('HOME');
  if HomeDir = '' then
    HomeDir := ExcludeTrailingPathDelimiter(GetUserDir);
end;

function PconfigAppName(const explicit: String): String;
begin
  if explicit <> '' then
    PconfigAppName := explicit
  else
    PconfigAppName := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
end;

function PconfigUserDir(const app: String): String;
var
  base: String;
begin
{$IFDEF WINDOWS}
  { Roaming per-user application data, the usual home for a config file. }
  base := GetEnvironmentVariable('APPDATA');
  if base = '' then base := HomeDir;
{$ELSE}
{$IFDEF DARWIN}
  base := IncludeTrailingPathDelimiter(HomeDir) + 'Library/Application Support';
{$ELSE}
  base := GetEnvironmentVariable('XDG_CONFIG_HOME');
  if base = '' then
    base := IncludeTrailingPathDelimiter(HomeDir) + '.config';
{$ENDIF}
{$ENDIF}
  PconfigUserDir := IncludeTrailingPathDelimiter(base) + app;
end;

function PconfigUserFile(const app: String; const name: String): String;
begin
  PconfigUserFile := IncludeTrailingPathDelimiter(PconfigUserDir(app)) + name;
end;

function PconfigSystemDir(const app: String): String;
var
  base: String;
{$IFNDEF WINDOWS}{$IFNDEF DARWIN}
  p: LongInt;
{$ENDIF}{$ENDIF}
begin
{$IFDEF WINDOWS}
  base := GetEnvironmentVariable('PROGRAMDATA');
  if base = '' then base := 'C:\ProgramData';
{$ELSE}
{$IFDEF DARWIN}
  base := '/Library/Application Support';
{$ELSE}
  { The first entry of XDG_CONFIG_DIRS, ':'-separated, default /etc/xdg. }
  base := GetEnvironmentVariable('XDG_CONFIG_DIRS');
  if base = '' then
    base := '/etc/xdg'
  else begin
    p := Pos(':', base);
    if p > 0 then base := Copy(base, 1, p - 1);
  end;
{$ENDIF}
{$ENDIF}
  PconfigSystemDir := IncludeTrailingPathDelimiter(base) + app;
end;

{ The directory holding the running executable, as an absolute path. }
function ExeDir: String;
begin
  ExeDir := ExcludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function PconfigBundledDir: String;
{$IFDEF DARWIN}
var
  dir, parent: String;
{$ENDIF}
begin
{$IFDEF DARWIN}
  { Inside Foo.app/Contents/MacOS, the read-only resources are in
    Foo.app/Contents/Resources; otherwise fall back to the executable dir. }
  dir := ExeDir;
  parent := ExtractFileDir(dir);
  if (ExtractFileName(dir) = 'MacOS') and (ExtractFileName(parent) = 'Contents') then
    PconfigBundledDir := IncludeTrailingPathDelimiter(parent) + 'Resources'
  else
    PconfigBundledDir := dir;
{$ELSE}
  PconfigBundledDir := ExeDir;
{$ENDIF}
end;

function PconfigReadPaths(const app: String; const name: String): TStrArr;
var
  r: TStrArr;
begin
  SetLength(r, 3);
  r[0] := PconfigUserFile(app, name);
  r[1] := IncludeTrailingPathDelimiter(PconfigSystemDir(app)) + name;
  r[2] := IncludeTrailingPathDelimiter(PconfigBundledDir) + name;
  PconfigReadPaths := r;
end;

function PconfigExpandPath(const p: String): String;
var
  s, name, res: String;
  i, j: LongInt;
begin
  s := p;
  if s = '~' then
    s := HomeDir
  else if (Length(s) >= 2) and (s[1] = '~') and (s[2] = '/') then
    s := IncludeTrailingPathDelimiter(HomeDir) + Copy(s, 3, MaxInt);

  res := '';
  i := 1;
  while i <= Length(s) do begin
    if (s[i] = '$') and (i < Length(s)) then begin
      name := '';
      if s[i + 1] = '{' then begin
        j := i + 2;
        while (j <= Length(s)) and (s[j] <> '}') do begin
          name := name + s[j];
          Inc(j);
        end;
        res := res + GetEnvironmentVariable(name);
        i := j + 1;                  { skip the closing brace }
      end else begin
        j := i + 1;
        while (j <= Length(s))
              and (s[j] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do begin
          name := name + s[j];
          Inc(j);
        end;
        if name <> '' then begin
          res := res + GetEnvironmentVariable(name);
          i := j;
        end else begin
          res := res + s[i];         { a lone $ }
          Inc(i);
        end;
      end;
    end else begin
      res := res + s[i];
      Inc(i);
    end;
  end;
  PconfigExpandPath := res;
end;

{ ---- Parsing ---- }

{ Parse a raw value (the text after '='), git style. A double-quoted span keeps
  its spaces and its # or ; literally, with \" \\ \n \t escapes; the quotes
  themselves drop out. Outside quotes a # or ; begins an inline comment only when
  whitespace precedes it, so a value that is itself a marked token, such as a
  #rrggbb colour, is kept whole. Leading and trailing unquoted whitespace is
  dropped; whitespace inside quotes and between tokens is kept. }
function ParseValue(const raw: String): String;
var
  i, keep: LongInt;
  c: Char;
  inQ, prevSp: Boolean;
  res: String;
begin
  res := '';
  keep := 0;
  inQ := False;
  prevSp := False;
  i := 1;
  while (i <= Length(raw)) and ((raw[i] = ' ') or (raw[i] = #9)) do Inc(i);
  while i <= Length(raw) do begin
    c := raw[i];
    if inQ then begin
      if c = '"' then begin inQ := False; Inc(i); end
      else begin
        if (c = '\') and (i < Length(raw)) then begin
          Inc(i);
          case raw[i] of
            'n': c := #10;
            't': c := #9;
          else c := raw[i];       { \" \\ and any other: the literal next char }
          end;
        end;
        res := res + c; keep := Length(res); Inc(i);
      end;
    end else if c = '"' then begin
      inQ := True; prevSp := False; Inc(i);
    end else if ((c = '#') or (c = ';')) and prevSp then
      Break                       { an inline comment starts here }
    else begin
      res := res + c;
      if (c = ' ') or (c = #9) then prevSp := True
      else begin prevSp := False; keep := Length(res); end;
      Inc(i);
    end;
  end;
  ParseValue := Copy(res, 1, keep);
end;

{ Strip a trailing inline comment from a bare line, by the same rule ParseValue
  uses: a # or ; begins a comment only when whitespace precedes it, so a token
  such as a #rrggbb colour is kept whole. Used for a valueless key line, which
  carries no quoted span. }
function StripComment(const line: String): String;
var
  i: LongInt;
  prevSp: Boolean;
begin
  prevSp := False;
  for i := 1 to Length(line) do begin
    if ((line[i] = '#') or (line[i] = ';')) and prevSp then begin
      StripComment := Copy(line, 1, i - 1);
      exit;
    end;
    prevSp := (line[i] = ' ') or (line[i] = #9);
  end;
  StripComment := line;
end;

{ Split a header's inside (between the brackets) into a section and an optional
  subsection. Handles [sec], [sec "sub"], and the unquoted [sec sub], with either
  a space or a tab between the two parts. Returns False for an empty section. }
function ParseHeader(const inside: String; out sec, sub: String): Boolean;
var
  sp, q1, q2, i: LongInt;
  s: String;
begin
  s := Trim(inside);
  sub := '';
  sp := 0;
  for i := 1 to Length(s) do
    if (s[i] = ' ') or (s[i] = #9) then begin sp := i; Break; end;
  if sp = 0 then begin
    sec := s;
    ParseHeader := sec <> '';
    exit;
  end;
  sec := Trim(Copy(s, 1, sp - 1));
  q1 := Pos('"', s);
  if q1 > 0 then begin
    q2 := Pos('"', Copy(s, q1 + 1, Length(s)));
    if q2 > 0 then sub := Copy(s, q1 + 1, q2 - 1)
    else sub := Trim(Copy(s, sp + 1, Length(s)));
  end else
    sub := Trim(Copy(s, sp + 1, Length(s)));
  ParseHeader := sec <> '';
end;

{ ---- Construction ---- }

constructor TConfig.Create;
begin
  inherited Create;
  FLoaded := False;
end;

{ Parse text into FLines, which the caller has already cleared. }
procedure TConfig.ParseText(const text: String);
var
  sl: TStringList;
  i, eq, n, rb: LongInt;
  line, curSec, curSub, k, v: String;
begin
  curSec := '';
  curSub := '';
  sl := TStringList.Create;
  try
    sl.Text := text;
    { drop a leading UTF-8 BOM, so a file saved with one does not lose its first
      header to the stray bytes }
    if (sl.Count > 0) and (Length(sl[0]) >= 3)
       and (sl[0][1] = #$EF) and (sl[0][2] = #$BB) and (sl[0][3] = #$BF) then
      sl[0] := Copy(sl[0], 4, Length(sl[0]));
    for i := 0 to sl.Count - 1 do begin
      line := Trim(sl[i]);
      if (line = '') or (line[1] = '#') or (line[1] = ';') then Continue;
      if line[1] = '[' then begin
        { take the name between the brackets wherever the closing one sits, so a
          trailing comment after ] still lets the header be recognised. A header
          with no closing ] or an empty name is malformed: clear the section, so
          the keys below it are not silently bound to the previous section. }
        rb := Pos(']', line);
        if (rb <= 2) or not ParseHeader(Copy(line, 2, rb - 2), curSec, curSub) then
        begin
          curSec := '';
          curSub := '';
        end;
        Continue;
      end;
      eq := Pos('=', line);
      n := Length(FLines);
      SetLength(FLines, n + 1);
      FLines[n].Sec := curSec;
      FLines[n].Sub := curSub;
      if eq = 0 then begin
        { A bare key with no '=' is a valueless key: git reads it as boolean
          true. Take the name up to any inline comment, so "bare ; note" keeps
          just "bare". }
        FLines[n].Key := Trim(StripComment(line));
        FLines[n].Val := '';
        FLines[n].HasValue := False;
      end else begin
        k := Trim(Copy(line, 1, eq - 1));
        v := ParseValue(Copy(line, eq + 1, Length(line)));
        FLines[n].Key := k;
        FLines[n].Val := v;
        FLines[n].HasValue := True;
      end;
    end;
  finally
    sl.Free;
  end;
end;

function TConfig.Load(const path: String): Boolean;
var
  sl: TStringList;
begin
  SetLength(FLines, 0);
  FLoaded := False;
  if not FileExists(path) then begin
    Load := False;
    exit;
  end;
  sl := TStringList.Create;
  try
    try
      sl.LoadFromFile(path);
    except
      Load := False;
      exit;
    end;
    ParseText(sl.Text);
    FLoaded := True;
    Load := True;
  finally
    sl.Free;
  end;
end;

function TConfig.LoadFromString(const text: String): Boolean;
begin
  SetLength(FLines, 0);
  FLoaded := False;
  ParseText(text);
  FLoaded := True;
  LoadFromString := True;
end;

function TConfig.LoadFirst(const paths: array of String): Boolean;
var
  i: LongInt;
begin
  for i := 0 to High(paths) do
    if (paths[i] <> '') and Load(paths[i]) then begin
      LoadFirst := True;
      exit;
    end;
  { Load left the table empty on the last failed attempt; make sure of it. }
  SetLength(FLines, 0);
  FLoaded := False;
  LoadFirst := False;
end;

function TConfig.LoadApp(const app: String; const name: String): Boolean;
begin
  LoadApp := LoadFirst(PconfigReadPaths(app, name));
end;

{ ---- Lookup ---- }

function TConfig.GetValues(const section, subsection, key: String): TStrArr;
var
  i, n: LongInt;
  r: TStrArr;
begin
  SetLength(r, 0);
  for i := 0 to High(FLines) do
    if SameText(FLines[i].Sec, section) and (FLines[i].Sub = subsection)
       and SameText(FLines[i].Key, key) then begin
      n := Length(r);
      SetLength(r, n + 1);
      r[n] := FLines[i].Val;
    end;
  GetValues := r;
end;

function TConfig.Get(const section, subsection, key, default: String): String;
var
  a: TStrArr;
begin
  a := GetValues(section, subsection, key);
  if Length(a) > 0 then Get := a[0]
  else Get := default;
end;

function TConfig.GetInt(const section, subsection, key: String;
  default: LongInt): LongInt;
var
  s: String;
  n, e: LongInt;
begin
  s := Trim(Get(section, subsection, key, ''));
  if s = '' then begin GetInt := default; exit; end;
  Val(s, n, e);
  if e = 0 then GetInt := n
  else GetInt := default;
end;

function TConfig.GetBool(const section, subsection, key: String;
  default: Boolean): Boolean;
var
  i: LongInt;
  s: String;
begin
  i := FindLine(section, subsection, key);
  if i < 0 then begin GetBool := default; exit; end;
  { A valueless key is boolean true, as in git. }
  if not FLines[i].HasValue then begin GetBool := True; exit; end;
  s := LowerCase(Trim(FLines[i].Val));
  if (s = 'true') or (s = 'yes') or (s = 'on') or (s = '1') then
    GetBool := True
  else if (s = 'false') or (s = 'no') or (s = 'off') or (s = '0') then
    GetBool := False
  else
    GetBool := default;
end;

function TConfig.GetInt2(const section, subsection, key: String;
  var a, b: LongInt): Boolean;
var
  s: String;
  ta, tb, p, ea, eb: LongInt;
begin
  GetInt2 := False;
  s := Trim(Get(section, subsection, key, ''));
  if s = '' then exit;
  p := 1;
  while (p <= Length(s)) and (s[p] <> ' ') and (s[p] <> #9) do Inc(p);
  if p > Length(s) then exit;              { only one token }
  Val(Trim(Copy(s, 1, p - 1)), ta, ea);
  Val(Trim(Copy(s, p + 1, Length(s))), tb, eb);
  if (ea <> 0) or (eb <> 0) then exit;
  a := ta;
  b := tb;
  GetInt2 := True;
end;

function TConfig.GetFallback(const section, subsection, key, default: String): String;
var
  v: String;
begin
  if subsection <> '' then begin
    v := Get(section, subsection, key, #0);
    if v <> #0 then begin
      GetFallback := v;
      exit;
    end;
  end;
  GetFallback := Get(section, '', key, default);
end;

function TConfig.GetPath(const section, subsection, key, default: String): String;
begin
  GetPath := PconfigExpandPath(Get(section, subsection, key, default));
end;

function TConfig.Keys(const section, subsection: String): TStrArr;
var
  i, j, n: LongInt;
  r: TStrArr;
  seen: Boolean;
begin
  SetLength(r, 0);
  for i := 0 to High(FLines) do
    if SameText(FLines[i].Sec, section) and (FLines[i].Sub = subsection) then begin
      seen := False;
      for j := 0 to High(r) do
        if SameText(r[j], FLines[i].Key) then begin seen := True; Break; end;
      if not seen then begin
        n := Length(r);
        SetLength(r, n + 1);
        r[n] := FLines[i].Key;
      end;
    end;
  Keys := r;
end;

function TConfig.Subsections(const section: String): TStrArr;
var
  i, j, n: LongInt;
  r: TStrArr;
  seen: Boolean;
begin
  SetLength(r, 0);
  for i := 0 to High(FLines) do
    if SameText(FLines[i].Sec, section) and (FLines[i].Sub <> '') then begin
      seen := False;
      for j := 0 to High(r) do
        if r[j] = FLines[i].Sub then begin seen := True; Break; end;
      if not seen then begin
        n := Length(r);
        SetLength(r, n + 1);
        r[n] := FLines[i].Sub;
      end;
    end;
  Subsections := r;
end;

{ ---- Writing ---- }

procedure TConfig.Clear;
begin
  SetLength(FLines, 0);
  FLoaded := True;
end;

{ Find the first line matching section, subsection and key, or -1. }
function TConfig.FindLine(const section, subsection, key: String): LongInt;
var
  i: LongInt;
begin
  for i := 0 to High(FLines) do
    if SameText(FLines[i].Sec, section) and (FLines[i].Sub = subsection)
       and SameText(FLines[i].Key, key) then begin
      FindLine := i;
      exit;
    end;
  FindLine := -1;
end;

procedure TConfig.AddValue(const section, subsection, key, value: String);
var
  n: LongInt;
begin
  n := Length(FLines);
  SetLength(FLines, n + 1);
  FLines[n].Sec := section;
  FLines[n].Sub := subsection;
  FLines[n].Key := key;
  FLines[n].Val := value;
  FLines[n].HasValue := True;
  FLoaded := True;
end;

procedure TConfig.SetValue(const section, subsection, key, value: String);
var
  i: LongInt;
begin
  i := FindLine(section, subsection, key);
  if i >= 0 then begin
    FLines[i].Val := value;
    FLines[i].HasValue := True;
  end else
    AddValue(section, subsection, key, value);
end;

procedure TConfig.SetInt(const section, subsection, key: String; value: LongInt);
begin
  SetValue(section, subsection, key, IntToStr(value));
end;

procedure TConfig.SetBool(const section, subsection, key: String; value: Boolean);
begin
  if value then
    SetValue(section, subsection, key, 'true')
  else
    SetValue(section, subsection, key, 'false');
end;

procedure TConfig.SetFlag(const section, subsection, key: String);
var
  i, n: LongInt;
begin
  i := FindLine(section, subsection, key);
  if i >= 0 then begin
    FLines[i].Val := '';
    FLines[i].HasValue := False;
  end else begin
    n := Length(FLines);
    SetLength(FLines, n + 1);
    FLines[n].Sec := section;
    FLines[n].Sub := subsection;
    FLines[n].Key := key;
    FLines[n].Val := '';
    FLines[n].HasValue := False;
    FLoaded := True;
  end;
end;

procedure TConfig.DeleteKey(const section, subsection, key: String);
var
  i, j: LongInt;
begin
  j := 0;
  for i := 0 to High(FLines) do
    if not (SameText(FLines[i].Sec, section) and (FLines[i].Sub = subsection)
            and SameText(FLines[i].Key, key)) then begin
      if j <> i then FLines[j] := FLines[i];
      Inc(j);
    end;
  SetLength(FLines, j);
end;

{ Does val need quoting to read back unchanged? Yes when it is empty, has
  leading or trailing whitespace, holds a quote, backslash, newline or tab, or
  holds a # or ; with whitespace before it (which would start an inline
  comment). A bare marker such as a #rrggbb colour, with no space before the #,
  is left unquoted. }
function ValueNeedsQuote(const val: String): Boolean;
var
  i: LongInt;
  prevSp: Boolean;
begin
  ValueNeedsQuote := True;
  if val = '' then exit;
  if (val[1] = ' ') or (val[1] = #9) then exit;
  if (val[Length(val)] = ' ') or (val[Length(val)] = #9) then exit;
  prevSp := False;
  for i := 1 to Length(val) do begin
    case val[i] of
      '"', '\', #10, #13, #9: exit;
      '#', ';': if prevSp then exit;
    end;
    prevSp := (val[i] = ' ') or (val[i] = #9);
  end;
  ValueNeedsQuote := False;
end;

{ Wrap val in double quotes, escaping ", \, newline and tab the way ParseValue
  reads them back. }
function QuoteValue(const val: String): String;
var
  i: LongInt;
  r: String;
begin
  r := '"';
  for i := 1 to Length(val) do
    case val[i] of
      '"':  r := r + '\"';
      '\':  r := r + '\\';
      #10:  r := r + '\n';
      #9:   r := r + '\t';
      #13:  ;                 { drop a stray CR; line ends are added by the writer }
    else
      r := r + val[i];
    end;
  QuoteValue := r + '"';
end;

function TConfig.SaveToString: String;
var
  i: LongInt;
  curSec, curSub, v: String;
  started: Boolean;
begin
  SaveToString := '';
  curSec := #0;              { a sentinel no real section equals }
  curSub := #0;
  started := False;
  for i := 0 to High(FLines) do begin
    if (FLines[i].Sec <> curSec) or (FLines[i].Sub <> curSub) then begin
      curSec := FLines[i].Sec;
      curSub := FLines[i].Sub;
      if started then SaveToString := SaveToString + #10;
      if curSub = '' then
        SaveToString := SaveToString + '[' + curSec + ']' + #10
      else
        SaveToString := SaveToString + '[' + curSec + ' "' + curSub + '"]' + #10;
      started := True;
    end;
    if not FLines[i].HasValue then
      { a valueless key: write the bare name, which reads back as boolean true }
      SaveToString := SaveToString + #9 + FLines[i].Key + #10
    else begin
      v := FLines[i].Val;
      if ValueNeedsQuote(v) then v := QuoteValue(v);
      SaveToString := SaveToString + #9 + FLines[i].Key + ' = ' + v + #10;
    end;
  end;
end;

function TConfig.Save(const path: String): Boolean;
var
  sl: TStringList;
  dir: String;
begin
  Save := False;
  dir := ExtractFileDir(path);
  if (dir <> '') and not DirectoryExists(dir) then
    if not ForceDirectories(dir) then exit;
  sl := TStringList.Create;
  try
    sl.Text := SaveToString;
    try
      sl.SaveToFile(path);
      Save := True;
    except
      Save := False;
    end;
  finally
    sl.Free;
  end;
end;

end.
</content>
