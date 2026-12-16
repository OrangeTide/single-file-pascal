{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program fuzz_ppng;
{** Mutation fuzzer for the ppng decoder.
  Loads the PNG corpus as seeds, then repeatedly mutates copies and feeds them
  to PpngLoadFromMemory, freeing any result. It never asserts on the decode
  outcome: the point is that no input, however malformed, causes a crash, an
  out-of-bounds access, a hang, or a leak. Run it under valgrind (make
  fuzz-valgrind) to catch invalid reads and writes that do not crash on their
  own.

  Because the decoder verifies every chunk CRC, one strategy mutates a chunk's
  data and then repairs that chunk's CRC, so the corruption reaches inflate,
  defiltering, and pixel extraction instead of being rejected up front.

  The run is deterministic: a given (seed, iterations) pair always produces the
  same sequence, so a failure finds reproduces by rerunning with the same
  arguments.

  Usage: fuzz_ppng [seed] [iterations] [datadir] }

{$mode objfpc}{$H+}

uses SysUtils, Classes, ppng;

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

{ ---- CRC32 (same polynomial as PNG and the decoder) ---- }

var
  crcTable: array[0..255] of LongWord;

procedure InitCrcTable;
var
  n, k: LongInt;
  c: LongWord;
begin
  for n := 0 to 255 do begin
    c := LongWord(n);
    for k := 0 to 7 do
      if (c and 1) <> 0 then c := $EDB88320 xor (c shr 1) else c := c shr 1;
    crcTable[n] := c;
  end;
end;

function Crc32(p: PByte; off, len: LongInt): LongWord;
var
  c: LongWord;
  i: LongInt;
begin
  c := $FFFFFFFF;
  for i := 0 to len - 1 do
    c := crcTable[(c xor p[off + i]) and $FF] xor (c shr 8);
  Crc32 := c xor $FFFFFFFF;
end;

function Be32(p: PByte; off: LongInt): LongWord;
begin
  Be32 := (LongWord(p[off]) shl 24) or (LongWord(p[off + 1]) shl 16)
       or (LongWord(p[off + 2]) shl 8) or LongWord(p[off + 3]);
end;

procedure PutBe32(p: PByte; off: LongInt; v: LongWord);
begin
  p[off] := Byte(v shr 24);
  p[off + 1] := Byte(v shr 16);
  p[off + 2] := Byte(v shr 8);
  p[off + 3] := Byte(v);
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
  if FindFirst(dir + '*.png', faAnyFile, rec) = 0 then begin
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

{ ---- Mutation ---- }

{ Mutate a chunk's data and repair that chunk's CRC, so the corrupt bytes pass
  the decoder's CRC check and reach the deeper decode stages. }
procedure MutateChunkData(buf: PByte; len: LongInt);
type
  TChunk = record off, dataOff, dataLen, crcOff: LongInt; end;
var
  chunks: array of TChunk;
  pos, clen, dataOff, crcOff, pick, muts, k, p: LongInt;
  ch: TChunk;
begin
  SetLength(chunks, 0);
  pos := 8;
  while pos + 12 <= len do begin
    clen := LongInt(Be32(buf, pos));
    if (clen < 0) or (clen > len) then break;
    dataOff := pos + 8;
    crcOff := dataOff + clen;
    if crcOff + 4 > len then break;
    ch.off := pos; ch.dataOff := dataOff; ch.dataLen := clen; ch.crcOff := crcOff;
    SetLength(chunks, Length(chunks) + 1);
    chunks[High(chunks)] := ch;
    pos := crcOff + 4;
  end;
  if Length(chunks) = 0 then exit;

  pick := RndMod(Length(chunks));
  ch := chunks[pick];
  if ch.dataLen > 0 then begin
    muts := 1 + RndMod(6);
    for k := 1 to muts do begin
      p := ch.dataOff + RndMod(ch.dataLen);
      buf[p] := Byte(Rnd);
    end;
  end;
  { Repair the CRC over the chunk's type and (mutated) data. }
  PutBe32(buf, ch.crcOff, Crc32(buf, ch.off + 4, 4 + ch.dataLen));
end;

{ ---- Main ---- }

var
  seed0, iter, i, k, nmut, op, pos: LongInt;
  work: PByte;
  workLen: LongInt;
  w, h, n, req: LongInt;
  pix: PByte;
  pix16: PWord;
  dir: String;
begin
  seed0 := 1;
  iter := 200000;
  dir := 'tests/data/';
  if ParamCount >= 1 then seed0 := StrToIntDef(ParamStr(1), 1);
  if ParamCount >= 2 then iter := StrToIntDef(ParamStr(2), 200000);
  if ParamCount >= 3 then dir := ParamStr(3);
  if (dir <> '') and (dir[Length(dir)] <> '/') then dir := dir + '/';

  InitCrcTable;
  LoadSeeds(dir);
  if Length(seeds) = 0 then begin
    WriteLn(StdErr, 'fuzz: no seed PNGs in ', dir);
    Halt(2);
  end;

  { Bound memory: a mutated IHDR could claim huge dimensions. }
  PpngSetLimits(2048, 2048, 2048 * 2048);

  rngState := QWord(seed0);
  if rngState = 0 then rngState := QWord($9E3779B97F4A7C15);
  WriteLn('fuzz: ', Length(seeds), ' seeds, seed=', seed0, ', iterations=', iter);
  Flush(Output);

  work := GetMem(maxLen);
  for i := 1 to iter do begin
    k := RndMod(Length(seeds));
    workLen := seeds[k].len;
    Move(seeds[k].data^, work^, workLen);

    if (Rnd and 1 = 1) and (workLen > 16) then
      MutateChunkData(work, workLen)
    else begin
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
    end;

    { Exercise the flip and premultiply options on both output paths. }
    PpngSetFlipVertically(Rnd and 1 = 1);
    PpngSetPremultiplyAlpha(Rnd and 1 = 1);

    req := RndMod(5);
    if Rnd and 1 = 0 then begin
      pix := PpngLoadFromMemory(work, workLen, w, h, n, req);
      if pix <> nil then PpngFree(pix);
    end else begin
      pix16 := PpngLoadFromMemory16(work, workLen, w, h, n, req);
      if pix16 <> nil then PpngFree16(pix16);
    end;

    if (i mod 100000) = 0 then begin
      WriteLn(StdErr, 'fuzz: ', i, ' / ', iter);
      Flush(StdErr);
    end;
  end;

  FreeMem(work);
  FreeSeeds;
  WriteLn('fuzz: completed ', iter, ' iterations with no crash');
end.
