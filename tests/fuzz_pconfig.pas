{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program fuzz_pconfig;
{** Mutation fuzzer for the pconfig parser.
  Starts from a handful of representative config texts, mutates copies, parses
  each with LoadFromString, and runs a battery of lookups over the result. It
  never asserts on the outcome: the point is that no input, however malformed,
  causes a crash, an out-of-bounds access, a hang, or a leak. Run it under
  valgrind (make fuzz-valgrind) to catch invalid reads and writes that do not
  crash on their own.

  The run is deterministic: a given (seed, iterations) pair always produces the
  same sequence, so a failure reproduces by rerunning with the same arguments.

  Usage: fuzz_pconfig [seed] [iterations] [datadir-ignored] }

{$mode objfpc}{$H+}

uses SysUtils, pconfig;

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

{ ---- Seed corpus ---- }

const
  NSEED = 5;

function Seed(i: LongInt): String;
begin
  case i of
    0: Seed :=
      '[core]'#10 + '  name = ppng'#10 + '  size = 640 480'#10 +
      '  color = #ff8800'#10 + '[core]'#10 + '  name = second'#10;
    1: Seed :=
      '# comment'#10 + '[remote "origin"]'#10 + '  url = git@host:/p'#10 +
      '[remote "backup"]'#10 + '  url = "a # b"'#10;
    2: Seed :=
      '[a]'#10 + '  k = "x\"y\\z"'#10 + '  n = 42'#10 +
      '  p = $HOME/cfg'#10 + '  t = ~/data'#10;
    3: Seed :=
      #$EF#$BB#$BF'[win main]'#10 + '  w = 800'#10 + '  h = 600'#10 +
      '[flags]'#10 + '  one = 1'#10 + '  two = 1'#10;
    4: Seed :=
      '[broken'#10 + '  orphan = x'#10 + '[ok] ; trailing'#10 +
      '  v = 1 ; inline'#10;
  else
    Seed := '';
  end;
end;

{ ---- A battery of lookups over whatever parsed ---- }

const
  Names: array[0..5] of String = ('core', 'remote', 'a', 'win', 'flags', 'nope');
  Subs:  array[0..3] of String = ('', 'origin', 'main', 'x');
  Keys:  array[0..6] of String =
    ('name', 'url', 'k', 'n', 'w', 'size', 'missing');

procedure Query(cfg: TConfig);
var
  sec, sub, key: String;
  a, b: LongInt;
  vals: TStrArr;
begin
  sec := Names[RndMod(Length(Names))];
  sub := Subs[RndMod(Length(Subs))];
  key := Keys[RndMod(Length(Keys))];
  cfg.Get(sec, sub, key, 'def');
  cfg.GetInt(sec, sub, key, -1);
  cfg.GetBool(sec, sub, key, False);
  a := 0; b := 0;
  cfg.GetInt2(sec, sub, key, a, b);
  cfg.GetFallback(sec, sub, key, 'def');
  cfg.GetPath(sec, sub, key, '~/d');
  vals := cfg.GetValues(sec, sub, key);
  if Length(vals) > 0 then { touch it } vals[0] := vals[High(vals)];
  cfg.Subsections(sec);
  cfg.Keys(sec, sub);
end;

{ ---- Main ---- }

var
  seed0, iter, i, k, nmut, op, pos: LongInt;
  work: String;
  cfg: TConfig;
begin
  seed0 := 1;
  iter := 200000;
  if ParamCount >= 1 then seed0 := StrToIntDef(ParamStr(1), 1);
  if ParamCount >= 2 then iter := StrToIntDef(ParamStr(2), 200000);

  rngState := QWord(seed0);
  if rngState = 0 then rngState := QWord($9E3779B97F4A7C15);
  WriteLn('fuzz: ', NSEED, ' seeds, seed=', seed0, ', iterations=', iter);
  Flush(Output);

  cfg := TConfig.Create;
  try
    for i := 1 to iter do begin
      work := Seed(RndMod(NSEED));
      nmut := 1 + RndMod(8);
      for k := 1 to nmut do begin
        if Length(work) = 0 then break;
        op := RndMod(3);
        case op of
          0: begin
            pos := 1 + RndMod(Length(work));
            work[pos] := Chr(Ord(work[pos]) xor (1 shl RndMod(8)));
          end;
          1: begin
            pos := 1 + RndMod(Length(work));
            work[pos] := Chr(Rnd and $FF);
          end;
          2: SetLength(work, RndMod(Length(work) + 1));
        end;
      end;
      cfg.LoadFromString(work);
      Query(cfg);
      if (i mod 100000) = 0 then begin
        WriteLn(StdErr, 'fuzz: ', i, ' / ', iter);
        Flush(StdErr);
      end;
    end;
  finally
    cfg.Free;
  end;
  WriteLn('fuzz: completed ', iter, ' iterations with no crash');
end.
