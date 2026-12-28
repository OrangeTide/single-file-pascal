{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program test_pconfig;
{** Test runner for the pconfig gitconfig-style reader.
  Parses config text held in memory and checks each lookup against the expected
  result, so the suite needs no data files. A few checks write a temporary file
  to exercise Load from disk and the missing-file path. Exits non-zero if any
  check fails. }

{$mode objfpc}{$H+}

uses SysUtils, pconfig;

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

{ Compare two strings, printing both on a mismatch. }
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

{ ---- Sample config ---- }

{ Build the sample as one string. Line ends are plain #10; TStringList accepts
  that. The \t and \n inside the quoted value are literal backslash escapes for
  the parser to resolve, not Pascal escapes. }
function Sample: String;
  procedure Add(var s: String; const line: String);
  begin
    s := s + line + #10;
  end;
var
  s: String;
begin
  s := '';
  Add(s, '# a full-line comment');
  Add(s, '; another comment');
  Add(s, '[core]');
  Add(s, '  name = ppng');
  Add(s, '  count = 3');
  Add(s, '  size = 640 480');
  Add(s, '  ratio = not-a-number');
  Add(s, '[core]');
  Add(s, '  name = second      # repeated section, repeated key');
  Add(s, '[colors]');
  Add(s, '  fg = #ff8800        # a marker value survives whole');
  Add(s, '  bg = "#102030"      ; quoted value, quotes drop');
  Add(s, '  label = hello ; not part of the value');
  Add(s, '  quoted = "a # b"    # hash inside quotes is kept');
  Add(s, '  escaped = "a\tb\nc"');
  Add(s, '[remote "origin"]');
  Add(s, '  url = git@example.com');
  Add(s, '[remote "backup"]');
  Add(s, '  url = host:/path');
  Add(s, '[broken');
  Add(s, '  orphan = should-not-bind-to-broken');
  Sample := s;
end;

{ ---- Checks ---- }

procedure CheckParsing;
var
  cfg: TConfig;
  vals: TStrArr;
  subs: TStrArr;
  keys: TStrArr;
  a, b: LongInt;
begin
  cfg := TConfig.Create;
  try
    Ok('loadfromstring', cfg.LoadFromString(Sample) and cfg.Loaded);

    { First value, and the default when absent. }
    Eq('get first value', cfg.Get('core', '', 'name', 'x'), 'ppng');
    Eq('get missing -> default', cfg.Get('core', '', 'nope', 'def'), 'def');
    Eq('get missing section', cfg.Get('nosuch', '', 'name', 'def'), 'def');

    { Case-insensitive section and key, exact subsection. }
    Eq('case-insensitive', cfg.Get('CORE', '', 'NAME', 'x'), 'ppng');
    Eq('subsection exact-match', cfg.Get('remote', 'Origin', 'url', 'def'), 'def');

    { Multi-valued key across repeated sections, in file order. }
    vals := cfg.GetValues('core', '', 'name');
    Ok('multi-value count', Length(vals) = 2);
    if Length(vals) = 2 then begin
      Eq('multi-value [0]', vals[0], 'ppng');
      Eq('multi-value [1]', vals[1], 'second');
    end;

    { Integers. }
    Ok('getint', cfg.GetInt('core', '', 'count', 0) = 3);
    Ok('getint non-number -> default', cfg.GetInt('core', '', 'ratio', 7) = 7);
    Ok('getint missing -> default', cfg.GetInt('core', '', 'nope', 9) = 9);

    a := 111; b := 222;
    Ok('getint2 pair', cfg.GetInt2('core', '', 'size', a, b) and (a = 640) and (b = 480));
    a := 111; b := 222;
    Ok('getint2 missing keeps args',
      (not cfg.GetInt2('core', '', 'nope', a, b)) and (a = 111) and (b = 222));

    { Value quoting and inline-comment rules. }
    Eq('marker value survives', cfg.Get('colors', '', 'fg', 'x'), '#ff8800');
    Eq('quoted value', cfg.Get('colors', '', 'bg', 'x'), '#102030');
    Eq('inline comment trimmed', cfg.Get('colors', '', 'label', 'x'), 'hello');
    Eq('hash inside quotes kept', cfg.Get('colors', '', 'quoted', 'x'), 'a # b');
    Eq('escapes resolved', cfg.Get('colors', '', 'escaped', 'x'), 'a' + #9 + 'b' + #10 + 'c');

    { Subsections and fallback. }
    subs := cfg.Subsections('remote');
    Ok('subsections count', Length(subs) = 2);
    if Length(subs) = 2 then begin
      Eq('subsection order [0]', subs[0], 'origin');
      Eq('subsection order [1]', subs[1], 'backup');
    end;
    Eq('fallback to bare section',
      cfg.GetFallback('colors', 'missing', 'fg', 'def'), '#ff8800');
    Eq('fallback finds subsection',
      cfg.GetFallback('remote', 'origin', 'url', 'def'), 'git@example.com');

    { Distinct keys of a section, in file order, each once despite the repeat. }
    keys := cfg.Keys('core', '');
    Ok('keys count distinct', Length(keys) = 4);
    if Length(keys) = 4 then begin
      Eq('keys order [0]', keys[0], 'name');
      Eq('keys order [1]', keys[1], 'count');
      Eq('keys order [2]', keys[2], 'size');
      Eq('keys order [3]', keys[3], 'ratio');
    end;

    { A malformed header clears the section, so its keys are not bound to it. }
    Eq('malformed header clears section',
      cfg.Get('broken', '', 'orphan', 'def'), 'def');
  finally
    cfg.Free;
  end;
end;

{ A UTF-8 BOM before the first header must not hide that header. }
procedure CheckBom;
var
  cfg: TConfig;
begin
  cfg := TConfig.Create;
  try
    cfg.LoadFromString(#$EF#$BB#$BF + '[a]'#10'  k = v'#10);
    Eq('bom stripped', cfg.Get('a', '', 'k', 'x'), 'v');
  finally
    cfg.Free;
  end;
end;

{ Load from a real file, and the missing-file path. }
procedure CheckLoadFile;
var
  cfg: TConfig;
  path: String;
  f: Text;
begin
  path := GetTempFileName('', 'pcfg');
  AssignFile(f, path);
  Rewrite(f);
  WriteLn(f, '[s]');
  WriteLn(f, '  k = fromfile');
  CloseFile(f);

  cfg := TConfig.Create;
  try
    Ok('load file', cfg.Load(path) and cfg.Loaded);
    Eq('value from file', cfg.Get('s', '', 'k', 'x'), 'fromfile');
  finally
    cfg.Free;
    DeleteFile(path);
  end;

  cfg := TConfig.Create;
  try
    Ok('load missing -> False', not cfg.Load('/no/such/pconfig/file'));
    Ok('missing leaves Loaded False', not cfg.Loaded);
    Eq('missing lookup -> default', cfg.Get('s', '', 'k', 'def'), 'def');
  finally
    cfg.Free;
  end;
end;

{ Path expansion of ~ and $VAR. }
procedure CheckExpand;
var
  home: String;
begin
  home := GetEnvironmentVariable('HOME');
  Eq('expand bare tilde done elsewhere', PconfigExpandPath('plain'), 'plain');
  if home <> '' then begin
    Eq('expand ~/', PconfigExpandPath('~/x'), IncludeTrailingPathDelimiter(home) + 'x');
    Eq('expand $HOME', PconfigExpandPath('$HOME/x'), home + '/x');
    Eq('expand ${HOME}', PconfigExpandPath('${HOME}/x'), home + '/x');
  end;
  Eq('lone dollar kept', PconfigExpandPath('a$'), 'a$');
end;

{ Compute the expected writable per-user config directory with the same platform
  logic the unit uses, so this check holds on every target. }
function WantUserDir(const app: String): String;
var
  base, home: String;
begin
  home := GetEnvironmentVariable('HOME');
  if home = '' then home := ExcludeTrailingPathDelimiter(GetUserDir);
{$IFDEF WINDOWS}
  base := GetEnvironmentVariable('APPDATA');
  if base = '' then base := home;
{$ELSE}
{$IFDEF DARWIN}
  base := IncludeTrailingPathDelimiter(home) + 'Library/Application Support';
{$ELSE}
  base := GetEnvironmentVariable('XDG_CONFIG_HOME');
  if base = '' then base := IncludeTrailingPathDelimiter(home) + '.config';
{$ENDIF}
{$ENDIF}
  WantUserDir := IncludeTrailingPathDelimiter(base) + app;
end;

function WantSystemDir(const app: String): String;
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
  base := GetEnvironmentVariable('XDG_CONFIG_DIRS');
  if base = '' then base := '/etc/xdg'
  else begin
    p := Pos(':', base);
    if p > 0 then base := Copy(base, 1, p - 1);
  end;
{$ENDIF}
{$ENDIF}
  WantSystemDir := IncludeTrailingPathDelimiter(base) + app;
end;

function WantBundledDir: String;
var
  dir: String;
begin
  dir := ExcludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
{$IFDEF DARWIN}
  if (ExtractFileName(dir) = 'MacOS')
     and (ExtractFileName(ExtractFileDir(dir)) = 'Contents') then
    dir := IncludeTrailingPathDelimiter(ExtractFileDir(dir)) + 'Resources';
{$ENDIF}
  WantBundledDir := dir;
end;

{ The portable location primitives, the read-path ordering, and the app name. }
procedure CheckLocations;
var
  userDir: String;
  paths: TStrArr;
  cfg: TConfig;
begin
  Eq('appname explicit', PconfigAppName('myapp'), 'myapp');
  Eq('appname from exe', PconfigAppName(''),
    ChangeFileExt(ExtractFileName(ParamStr(0)), ''));

  userDir := WantUserDir('demo');
  Eq('user dir', PconfigUserDir('demo'), userDir);
  Eq('user file default name', PconfigUserFile('demo'),
    IncludeTrailingPathDelimiter(userDir) + 'config');
  Eq('user file named', PconfigUserFile('demo', 'settings.ini'),
    IncludeTrailingPathDelimiter(userDir) + 'settings.ini');

  Eq('system dir', PconfigSystemDir('demo'), WantSystemDir('demo'));
  Eq('bundled dir', PconfigBundledDir, WantBundledDir);

  { Read paths: user, then system, then bundled, each with the file name. }
  paths := PconfigReadPaths('demo', 'config');
  Ok('read paths count', Length(paths) = 3);
  if Length(paths) = 3 then begin
    Eq('read path [0] user', paths[0],
      IncludeTrailingPathDelimiter(WantUserDir('demo')) + 'config');
    Eq('read path [1] system', paths[1],
      IncludeTrailingPathDelimiter(WantSystemDir('demo')) + 'config');
    Eq('read path [2] bundled', paths[2],
      IncludeTrailingPathDelimiter(WantBundledDir) + 'config');
  end;

  { LoadApp on an app with no config anywhere is not an error. }
  cfg := TConfig.Create;
  try
    Ok('loadapp missing not an error',
      (not cfg.LoadApp('pconfig-no-such-app-xyz')) and (not cfg.Loaded));
  finally
    cfg.Free;
  end;
end;

{ Write a config holding one value into a fresh temp file; return its path. }
function WriteTemp(const val: String): String;
var
  f: Text;
begin
  WriteTemp := GetTempFileName('', 'pcfg');
  AssignFile(f, WriteTemp);
  Rewrite(f);
  WriteLn(f, '[s]');
  WriteLn(f, '  k = ', val);
  CloseFile(f);
end;

{ LoadFirst keeps the first file in the list that exists, in order. }
procedure CheckLoadFirst;
var
  cfg: TConfig;
  a, b: String;
begin
  a := WriteTemp('from-a');
  b := WriteTemp('from-b');
  cfg := TConfig.Create;
  try
    Ok('loadfirst skips missing', cfg.LoadFirst(['/no/such/pcfg/x', a, b]));
    Eq('loadfirst picks first present', cfg.Get('s', '', 'k', 'x'), 'from-a');

    Ok('loadfirst respects order', cfg.LoadFirst([b, a]));
    Eq('loadfirst order value', cfg.Get('s', '', 'k', 'x'), 'from-b');

    Ok('loadfirst none present',
      (not cfg.LoadFirst(['/no/such/1', '/no/such/2'])) and (not cfg.Loaded));
  finally
    cfg.Free;
    DeleteFile(a);
    DeleteFile(b);
  end;
end;

{ Header forms: quoted, tab-separated, and unquoted subsections; a trailing
  comment after the closing bracket; and an empty header that clears the
  section so stray keys do not bind to it. }
procedure CheckHeaders;
var
  cfg: TConfig;
begin
  cfg := TConfig.Create;
  try
    cfg.LoadFromString(
      '[remote "origin"]'#10 + '  url = a'#10 +
      '[remote'#9'"tabbed"]'#10 + '  url = b'#10 +
      '[window main]'#10 + '  k = c'#10 +
      '[core] # trailing comment'#10 + '  k = d'#10 +
      '[good]'#10 + '  x = 1'#10 +
      '[]'#10 + '  y = 2'#10);
    Eq('header quoted sub', cfg.Get('remote', 'origin', 'url', 'z'), 'a');
    Eq('header tab sub', cfg.Get('remote', 'tabbed', 'url', 'z'), 'b');
    Eq('header unquoted sub', cfg.Get('window', 'main', 'k', 'z'), 'c');
    Eq('header trailing comment', cfg.Get('core', '', 'k', 'z'), 'd');
    Eq('empty header unbinds key', cfg.Get('good', '', 'y', 'def'), 'def');
    Eq('key under empty section', cfg.Get('', '', 'y', 'z'), '2');
  finally
    cfg.Free;
  end;
end;

{ The \" and \\ escapes inside a quoted value. }
procedure CheckEscapes;
var
  cfg: TConfig;
begin
  cfg := TConfig.Create;
  try
    cfg.LoadFromString('[q]'#10 + '  a = "x\"y"'#10 + '  b = "p\\q"'#10);
    Eq('escaped quote', cfg.Get('q', '', 'a', 'z'), 'x"y');
    Eq('escaped backslash', cfg.Get('q', '', 'b', 'z'), 'p\q');
  finally
    cfg.Free;
  end;
end;

{ GetPath (the method) expands ~ and $VAR in a value and in the default. }
procedure CheckGetPath;
var
  cfg: TConfig;
  home: String;
begin
  home := GetEnvironmentVariable('HOME');
  cfg := TConfig.Create;
  try
    cfg.LoadFromString('[paths]'#10 + '  home = $HOME/x'#10 + '  t = ~/y'#10);
    if home <> '' then begin
      Eq('getpath $VAR', cfg.GetPath('paths', '', 'home', ''), home + '/x');
      Eq('getpath tilde', cfg.GetPath('paths', '', 't', ''),
        IncludeTrailingPathDelimiter(home) + 'y');
      Eq('getpath default expands', cfg.GetPath('paths', '', 'missing', '~'), home);
    end;
  finally
    cfg.Free;
  end;
end;

{ Degenerate inputs must parse without error and leave sensible results. }
procedure CheckDegenerate;
var
  cfg: TConfig;
begin
  cfg := TConfig.Create;
  try
    Ok('empty loads', cfg.LoadFromString('') and cfg.Loaded);
    Eq('empty get default', cfg.Get('a', '', 'k', 'def'), 'def');

    cfg.LoadFromString('   '#10 + '# comment'#10 + #9'  '#10);
    Eq('blank and comment only', cfg.Get('a', '', 'k', 'def'), 'def');

    { A key before any section header binds to the empty section. }
    cfg.LoadFromString('k = v'#10 + '[a]'#10 + '  x = 1'#10);
    Eq('preamble key not in section', cfg.Get('a', '', 'k', 'def'), 'def');
    Eq('section key after preamble', cfg.Get('a', '', 'x', 'z'), '1');
    Eq('preamble key in empty section', cfg.Get('', '', 'k', 'z'), 'v');

    { An unterminated quote keeps what it has rather than crashing. }
    cfg.LoadFromString('[a]'#10 + '  k = "abc'#10);
    Eq('unterminated quote kept', cfg.Get('a', '', 'k', 'z'), 'abc');
  finally
    cfg.Free;
  end;
end;

{ Build a config with the writer, serialize it, parse it back, and check every
  value survives: plain values, an integer, a multi-valued key, subsections, and
  values that force quoting (empty, leading space, embedded comment marker, a
  quote and a tab). Also check a bare #rrggbb colour stays unquoted. }
procedure CheckWriting;
var
  cfg, back: TConfig;
  text: String;
  vals: TStrArr;
begin
  cfg := TConfig.Create;
  back := TConfig.Create;
  try
    cfg.Clear;
    cfg.SetValue('core', '', 'name', 'noidsprite');
    cfg.SetInt('core', '', 'count', 3);
    cfg.SetValue('core', '', 'count', '5');         { replaces, not appends }
    cfg.SetValue('colors', '', 'fg', '#ff8800');    { bare marker, unquoted }
    cfg.SetValue('colors', '', 'label', 'a # b');   { space-then-# forces quote }
    cfg.SetValue('colors', '', 'empty', '');        { empty forces quote }
    cfg.SetValue('colors', '', 'spaced', ' lead');  { leading space forces quote }
    cfg.SetValue('colors', '', 'tabbed', 'a'#9'b'); { tab forces quote }
    cfg.SetValue('colors', '', 'quote', 'say "hi"');
    cfg.AddValue('frame', 'f1', 'dur', '100');
    cfg.AddValue('frame', 'f1', 'dur', '200');      { multi-valued }
    cfg.SetValue('frame', 'f2', 'dur', '150');

    text := cfg.SaveToString;
    Ok('bare colour left unquoted', Pos('fg = #ff8800', text) > 0);

    Ok('reparse written text', back.LoadFromString(text) and back.Loaded);
    Eq('round-trip name', back.Get('core', '', 'name', 'x'), 'noidsprite');
    Ok('round-trip replaced int', back.GetInt('core', '', 'count', -1) = 5);
    Eq('round-trip bare colour', back.Get('colors', '', 'fg', 'x'), '#ff8800');
    Eq('round-trip comment marker', back.Get('colors', '', 'label', 'x'), 'a # b');
    Eq('round-trip empty value', back.Get('colors', '', 'empty', 'x'), '');
    Eq('round-trip leading space', back.Get('colors', '', 'spaced', 'x'), ' lead');
    Eq('round-trip tab', back.Get('colors', '', 'tabbed', 'x'), 'a'#9'b');
    Eq('round-trip embedded quote', back.Get('colors', '', 'quote', 'x'), 'say "hi"');
    Eq('round-trip subsection f2', back.Get('frame', 'f2', 'dur', 'x'), '150');
    vals := back.GetValues('frame', 'f1', 'dur');
    Ok('round-trip multi-value count', Length(vals) = 2);
    if Length(vals) = 2 then begin
      Eq('round-trip multi [0]', vals[0], '100');
      Eq('round-trip multi [1]', vals[1], '200');
    end;

    cfg.DeleteKey('colors', '', 'empty');
    Eq('delete removes key', cfg.Get('colors', '', 'empty', 'gone'), 'gone');
  finally
    cfg.Free;
    back.Free;
  end;
end;

{ Git-style booleans: the true and false tokens in every case, the default
  fallback for a missing or unrecognised value, and a SetBool round-trip. }
procedure CheckBool;
var
  cfg, back: TConfig;
  text: String;
begin
  cfg := TConfig.Create;
  try
    cfg.LoadFromString(
      '[b]'#10 +
      '  t1 = true'#10 + '  t2 = yes'#10 + '  t3 = on'#10 + '  t4 = 1'#10 +
      '  t5 = TRUE'#10 + '  t6 = Yes'#10 +
      '  f1 = false'#10 + '  f2 = no'#10 + '  f3 = off'#10 + '  f4 = 0'#10 +
      '  f5 = Off'#10 +
      '  junk = maybe'#10 + '  blank ='#10 +
      '  bare'#10 + '  bare2 ; trailing comment'#10);
    Ok('bool true', cfg.GetBool('b', '', 't1', False));
    Ok('bool yes', cfg.GetBool('b', '', 't2', False));
    Ok('bool on', cfg.GetBool('b', '', 't3', False));
    Ok('bool 1', cfg.GetBool('b', '', 't4', False));
    Ok('bool TRUE case', cfg.GetBool('b', '', 't5', False));
    Ok('bool Yes case', cfg.GetBool('b', '', 't6', False));
    Ok('bool false', not cfg.GetBool('b', '', 'f1', True));
    Ok('bool no', not cfg.GetBool('b', '', 'f2', True));
    Ok('bool off', not cfg.GetBool('b', '', 'f3', True));
    Ok('bool 0', not cfg.GetBool('b', '', 'f4', True));
    Ok('bool Off case', not cfg.GetBool('b', '', 'f5', True));
    Ok('bool unrecognised -> default', cfg.GetBool('b', '', 'junk', True));
    Ok('bool empty -> default', cfg.GetBool('b', '', 'blank', True));
    Ok('bool missing -> default', cfg.GetBool('b', '', 'nope', True));

    { A valueless key is boolean true, even with a default of False, and its
      inline comment is dropped from the key name. }
    Ok('bool valueless key true', cfg.GetBool('b', '', 'bare', False));
    Ok('bool valueless key w/ comment true', cfg.GetBool('b', '', 'bare2', False));
    Eq('valueless key present, empty string', cfg.Get('b', '', 'bare', 'def'), '');
    Ok('valueless key listed', Length(cfg.Keys('b', '')) = 15);

    { A valueless key round-trips through the writer as a bare name. }
    back := TConfig.Create;
    try
      text := cfg.SaveToString;
      Ok('valueless key saved bare', Pos(#9'bare'#10, text) > 0);
      Ok('reparse valueless', back.LoadFromString(text));
      Ok('valueless survives round-trip', back.GetBool('b', '', 'bare', False));
    finally
      back.Free;
    end;

    cfg.Clear;
    cfg.SetBool('s', '', 'on', True);
    cfg.SetBool('s', '', 'off', False);
    Eq('setbool true writes true', cfg.Get('s', '', 'on', 'x'), 'true');
    Eq('setbool false writes false', cfg.Get('s', '', 'off', 'x'), 'false');
    Ok('setbool round-trips true', cfg.GetBool('s', '', 'on', False));
    Ok('setbool round-trips false', not cfg.GetBool('s', '', 'off', True));

    { SetFlag writes a valueless key: it reads back true, serializes as a bare
      name, and replaces a prior valued line for the same key. }
    cfg.SetFlag('s', '', 'flag');
    Ok('setflag reads true', cfg.GetBool('s', '', 'flag', False));
    text := cfg.SaveToString;
    Ok('setflag saved bare', Pos(#9'flag'#10, text) > 0);
    Ok('setflag has no equals', Pos('flag =', text) = 0);

    cfg.SetValue('s', '', 'conv', 'x');       { a valued key ... }
    cfg.SetFlag('s', '', 'conv');             { ... becomes valueless }
    Eq('setflag clears old value', cfg.Get('s', '', 'conv', 'def'), '');
    Ok('setflag over value reads true', cfg.GetBool('s', '', 'conv', False));
  finally
    cfg.Free;
  end;
end;

{ ---- Main ---- }

begin
  CheckParsing;
  CheckBom;
  CheckLoadFile;
  CheckExpand;
  CheckLocations;
  CheckLoadFirst;
  CheckHeaders;
  CheckEscapes;
  CheckGetPath;
  CheckDegenerate;
  CheckWriting;
  CheckBool;

  WriteLn;
  WriteLn(Format('%d passed, %d failed', [passCount, failCount]));
  if failCount > 0 then Halt(1);
end.
</content>
