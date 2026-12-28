{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program fuzz_pgif;
{** Mutation fuzzer for the pgif decoder, plus a writer round-trip.
  Loads the GIF corpus as seeds, then repeatedly mutates copies and feeds them
  to the memory load entry points, freeing any result. It never asserts on the
  decode outcome: the point is that no input, however malformed, causes a crash,
  an out-of-bounds access, a hang, or a leak. Every so often it also encodes a
  random image and loads it back, to exercise the quantiser and encoder on
  well-formed input. Run it under valgrind (make fuzz-valgrind) to catch invalid
  reads and writes that do not crash on their own.

  GIF carries no chunk checksums, so plain byte mutations reach the LZW and
  compositing stages directly, with no repair step needed.

  The run is deterministic: a given (seed, iterations) pair always produces the
  same sequence, so a failure reproduces by rerunning with the same arguments.

  Usage: fuzz_pgif [seed] [iterations] [datadir] }

{$mode objfpc}{$H+}

uses SysUtils, Classes, pgif;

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

type
  TSeed = record
    data: PByte;
    len: LongInt;
  end;

var
  seeds: array of TSeed;
  maxLen: LongInt = 0;

procedure LoadSeeds(const dir: String);
var
  rec: TSearchRec;
  ms: TMemoryStream;
  path: String;
  s: TSeed;
begin
  SetLength(seeds, 0);
  if FindFirst(dir + '*.gif', faAnyFile, rec) = 0 then begin
    repeat
      path := dir + rec.Name;
      ms := TMemoryStream.Create;
      try
        ms.LoadFromFile(path);
        s.len := ms.Size;
        if s.len > 0 then begin
          s.data := GetMem(s.len);
          Move(ms.Memory^, s.data^, s.len);
          SetLength(seeds, Length(seeds) + 1);
          seeds[High(seeds)] := s;
          if s.len > maxLen then maxLen := s.len;
        end;
      finally
        ms.Free;
      end;
    until FindNext(rec) <> 0;
    FindClose(rec);
  end;
end;

procedure FreeSeeds;
var
  i: LongInt;
begin
  for i := 0 to High(seeds) do FreeMem(seeds[i].data);
  SetLength(seeds, 0);
end;

{ ---- Main ---- }

const
  WMaxW = 48;
  WMaxH = 48;
var
  seed0, iter, i, k, nmut, op, pos: LongInt;
  work: PByte;
  workLen: LongInt;
  w, h, n, req: LongInt;
  pix: PByte;
  anim: PPgifAnimation;
  dir: String;
  img, gifBuf: PByte;
  iw, ih, ch, gifLen, j: LongInt;
begin
  seed0 := 1;
  iter := 200000;
  dir := 'tests/data/';
  if ParamCount >= 1 then seed0 := StrToIntDef(ParamStr(1), 1);
  if ParamCount >= 2 then iter := StrToIntDef(ParamStr(2), 200000);
  if ParamCount >= 3 then dir := ParamStr(3);
  if (dir <> '') and (dir[Length(dir)] <> '/') then dir := dir + '/';

  LoadSeeds(dir);
  if Length(seeds) = 0 then begin
    WriteLn(StdErr, 'fuzz: no seed GIFs in ', dir);
    Halt(2);
  end;

  { Bound memory: a mutated screen descriptor could claim huge dimensions. }
  PgifSetLimits(2048, 2048, 2048 * 2048);

  rngState := QWord(seed0);
  if rngState = 0 then rngState := QWord($9E3779B97F4A7C15);
  WriteLn('fuzz: ', Length(seeds), ' seeds, seed=', seed0, ', iterations=', iter);
  Flush(Output);

  work := GetMem(maxLen);
  img := GetMem(WMaxW * WMaxH * 4);
  for i := 1 to iter do begin
    k := RndMod(Length(seeds));
    workLen := seeds[k].len;
    Move(seeds[k].data^, work^, workLen);

    nmut := 1 + RndMod(8);
    for k := 1 to nmut do begin
      if workLen <= 0 then break;
      op := RndMod(3);
      case op of
        0: begin pos := RndMod(workLen); work[pos] := work[pos] xor Byte(1 shl RndMod(8)); end;
        1: work[RndMod(workLen)] := Byte(Rnd);
        2: workLen := RndMod(workLen + 1);
      end;
    end;

    { Exercise the flip and premultiply options. }
    PgifSetFlipVertically(Rnd and 1 = 1);
    PgifSetPremultiplyAlpha(Rnd and 1 = 1);

    req := RndMod(5);
    if Rnd and 1 = 0 then begin
      pix := PgifLoadFromMemory(work, workLen, w, h, n, req);
      if pix <> nil then PgifFree(pix);
    end else begin
      anim := PgifLoadAnimationFromMemory(work, workLen, req);
      if anim <> nil then PgifFreeAnimation(anim);
    end;

    { Writer round-trip: encode a random image, then load it back. Exercises the
      quantiser (exact and median-cut paths), the encoder, and the decoder on
      well-formed input the mutation path rarely produces. The median-cut path
      allocates a fixed-size histogram, so run this only now and then to keep a
      long fuzz run quick. }
    if (i and 15) = 0 then begin
      iw := 1 + RndMod(WMaxW);
      ih := 1 + RndMod(WMaxH);
      ch := 1 + RndMod(4);
      for j := 0 to iw * ih * ch - 1 do img[j] := Byte(Rnd);
      gifBuf := PgifWriteToMemory(iw, ih, ch, img, gifLen);
      if gifBuf <> nil then begin
        pix := PgifLoadFromMemory(gifBuf, gifLen, w, h, n, RndMod(5));
        if pix <> nil then PgifFree(pix);
        PgifFree(gifBuf);
      end;
    end;

    if (i mod 100000) = 0 then begin
      WriteLn(StdErr, 'fuzz: ', i, ' / ', iter);
      Flush(StdErr);
    end;
  end;

  FreeMem(work);
  FreeMem(img);
  FreeSeeds;
  WriteLn('fuzz: completed ', iter, ' iterations with no crash');
end.
</content>
