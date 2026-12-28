{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program fuzz_plzw;
{** Round-trip and robustness fuzzer for the plzw LZW codec.
  Two checks run each iteration. The round-trip check builds a random buffer
  under a random config, encodes it, decodes it, and asserts the bytes come back
  unchanged: the codec's core invariant. The robustness check feeds random bytes
  straight to the decoder, which must never crash, read out of bounds, or leak on
  any input, however malformed.

  The run is deterministic: a given (seed, iterations) pair always produces the
  same sequence, so a failure reproduces by rerunning with the same arguments.

  Usage: fuzz_plzw [seed] [iterations] }

{$mode objfpc}{$H+}

uses SysUtils, plzw;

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

{ Build a config from random bits. }
function RandomConfig: TLzwConfig;
begin
  RandomConfig.minCodeSize := 2 + RndMod(7);   { 2..8 }
  if Rnd and 1 = 0 then RandomConfig.bitOrder := lzwLsbFirst
  else RandomConfig.bitOrder := lzwMsbFirst;
  RandomConfig.earlyChange := Rnd and 1 = 1;
end;

var
  seed0, iter, i, n, modulus, encLen, j: LongInt;
  cfg: TLzwConfig;
  data, enc, dec: PByte;
begin
  seed0 := 1;
  iter := 200000;
  if ParamCount >= 1 then seed0 := StrToIntDef(ParamStr(1), 1);
  if ParamCount >= 2 then iter := StrToIntDef(ParamStr(2), 200000);

  rngState := QWord(seed0);
  if rngState = 0 then rngState := QWord($9E3779B97F4A7C15);
  WriteLn('fuzz: plzw round-trip, seed=', seed0, ', iterations=', iter);
  Flush(Output);

  for i := 1 to iter do begin
    cfg := RandomConfig;

    { ---- Round-trip ---- }
    n := RndMod(6000);
    modulus := 1 shl cfg.minCodeSize;
    if n = 0 then data := nil else begin
      data := GetMem(n);
      for j := 0 to n - 1 do data[j] := Byte(RndMod(modulus));
    end;
    enc := PlzwEncode(cfg, data, n, encLen);
    if enc = nil then begin
      WriteLn(StdErr, 'fuzz: encode failed at iter ', i, ': ', PlzwFailureReason);
      Halt(1);
    end;
    if n > 0 then begin
      dec := GetMem(n);
      FillChar(dec^, n, $AA);
      if not PlzwDecode(cfg, enc, encLen, dec, n) then begin
        WriteLn(StdErr, 'fuzz: decode failed at iter ', i, ': ', PlzwFailureReason);
        Halt(1);
      end;
      for j := 0 to n - 1 do
        if dec[j] <> data[j] then begin
          WriteLn(StdErr, 'fuzz: mismatch at iter ', i, ', byte ', j);
          Halt(1);
        end;
      FreeMem(dec);
    end;
    PlzwFree(enc);
    if data <> nil then FreeMem(data);

    { ---- Robustness: decode random bytes ---- }
    n := RndMod(512);
    if n > 0 then begin
      data := GetMem(n);
      for j := 0 to n - 1 do data[j] := Byte(Rnd);
      modulus := 1 + RndMod(4096);
      dec := GetMem(modulus);
      FillChar(dec^, modulus, 0);
      PlzwDecode(RandomConfig, data, n, dec, modulus);
      FreeMem(dec);
      FreeMem(data);
    end;

    if (i mod 100000) = 0 then begin
      WriteLn(StdErr, 'fuzz: ', i, ' / ', iter);
      Flush(StdErr);
    end;
  end;

  WriteLn('fuzz: completed ', iter, ' iterations with no crash');
end.
