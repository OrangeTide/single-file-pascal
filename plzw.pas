{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 28, 2026 }
unit plzw;
{** Single file variable-width LZW codec, the kind GIF and TIFF use.
  One engine encodes and decodes the classic Lempel-Ziv-Welch stream with a
  dictionary that grows from a minimum code size up to 12 bits, a clear code
  that resets it, and an end-of-information code that stops it. Two conventions
  differ between formats, so both are parameters: the bit packing order (GIF
  packs the low bit of a code first, TIFF the high bit first) and the "early
  change" quirk (TIFF widens the code one step sooner than GIF). The API is
  flat and buffer based: it returns nil or False on failure rather than raising,
  and a per-thread reason string explains the last failure. GIF framing (the
  image descriptor and the one-byte-length sub-blocks) is the caller's job; this
  unit handles only the packed code stream. }

{$mode objfpc}{$H+}

interface

type
  { Bit packing order within each output byte. lzwLsbFirst puts the least
    significant bit of a code at the lowest free bit of the current byte, as
    GIF does. lzwMsbFirst puts the most significant bit first, as TIFF does. }
  TLzwBitOrder = (lzwLsbFirst, lzwMsbFirst);

  { Stream parameters shared by the encoder and decoder. minCodeSize is the
    literal code width in bits (2..11); the clear code is 1 shl minCodeSize, the
    end code one past it, and the first dictionary entry two past it. bitOrder
    selects the packing order. earlyChange widens the code size one entry sooner
    when True (the TIFF rule); GIF leaves it False. The same record must be
    passed to decode a stream that encode produced. }
  TLzwConfig = record
    minCodeSize: LongInt;
    bitOrder: TLzwBitOrder;
    earlyChange: Boolean;
  end;

{ Build a config for the GIF convention (LSB first, no early change). }
function LzwGifConfig(minCodeSize: LongInt): TLzwConfig;

{ Build a config for the TIFF convention (MSB first, early change). }
function LzwTiffConfig(minCodeSize: LongInt): TLzwConfig;

{ Compress len bytes at data into a freshly allocated code stream. Returns the
  buffer and its length through outLen; free it with PlzwFree. Returns nil on a
  bad config or an allocation failure; see PlzwFailureReason. A zero length
  input yields a stream that is just a clear code and an end code. }
function PlzwEncode(const cfg: TLzwConfig; data: PByte; len: LongInt;
  out outLen: LongInt): PByte;

{ Decode a code stream (data .. data+len) into the caller's buffer outBuf, which
  holds outCount bytes. Writes at most outCount bytes; codes that would write
  past the buffer are decoded and dropped, and a stream that ends early leaves
  the tail of outBuf untouched, so the caller clears it first if that matters.
  Returns False only on a corrupt stream (a bad config, a code out of range, or
  a non-literal first code after a clear); see PlzwFailureReason. A truncated
  stream is tolerated and returns True. }
function PlzwDecode(const cfg: TLzwConfig; data: PByte; len: LongInt;
  outBuf: PByte; outCount: LongInt): Boolean;

{ Free a buffer returned by PlzwEncode. nil is allowed. }
procedure PlzwFree(p: PByte);

{ The reason for the most recent failure on the calling thread. }
function PlzwFailureReason: String;

implementation

{ ---- Constants ---- }

const
  CodeMax = 4096;   { 12-bit ceiling: codes run 0..4095 }
  MaxBits = 12;
  EndLink = -1;     { empty chain / no child, in the encoder dictionary }

{ ---- Globals ---- }

threadvar
  gReason: String;

{ ---- Config helpers ---- }

function LzwGifConfig(minCodeSize: LongInt): TLzwConfig;
begin
  LzwGifConfig.minCodeSize := minCodeSize;
  LzwGifConfig.bitOrder := lzwLsbFirst;
  LzwGifConfig.earlyChange := False;
end;

function LzwTiffConfig(minCodeSize: LongInt): TLzwConfig;
begin
  LzwTiffConfig.minCodeSize := minCodeSize;
  LzwTiffConfig.bitOrder := lzwMsbFirst;
  LzwTiffConfig.earlyChange := True;
end;

function PlzwFailureReason: String;
begin
  PlzwFailureReason := gReason;
end;

procedure PlzwFree(p: PByte);
begin
  if p <> nil then FreeMem(p);
end;

{ ---- Bit writer ---- }

{ A growable byte sink with a code packer. The packer holds up to a few pending
  bits in acc; EmitCode appends a code's bits in the configured order and spills
  whole bytes as they fill. }
type
  TBitWriter = record
    buf: PByte;
    cap: LongInt;
    len: LongInt;
    acc: LongWord;    { pending bits }
    nbits: LongInt;   { count of pending bits in acc }
    msb: Boolean;     { pack most significant bit first }
    failed: Boolean;
  end;

procedure BwInit(out w: TBitWriter; capHint: LongInt; msb: Boolean);
begin
  if capHint < 64 then capHint := 64;
  w.buf := GetMem(capHint);
  w.cap := capHint;
  w.len := 0;
  w.acc := 0;
  w.nbits := 0;
  w.msb := msb;
  w.failed := w.buf = nil;
end;

procedure BwByte(var w: TBitWriter; b: Byte);
var
  p: PByte;
  newCap: LongInt;
begin
  if w.failed then exit;
  if w.len >= w.cap then begin
    newCap := w.cap * 2;
    p := GetMem(newCap);
    if p = nil then begin w.failed := True; exit; end;
    Move(w.buf^, p^, w.len);
    FreeMem(w.buf);
    w.buf := p;
    w.cap := newCap;
  end;
  w.buf[w.len] := b;
  Inc(w.len);
end;

procedure BwEmitCode(var w: TBitWriter; code, codeSize: LongInt);
begin
  if w.msb then begin
    { Shift the accumulator up and drop the code into the low bits; spill from
      the top so the code's high bit lands first in the stream. }
    w.acc := (w.acc shl codeSize) or (LongWord(code) and ((LongWord(1) shl codeSize) - 1));
    Inc(w.nbits, codeSize);
    while w.nbits >= 8 do begin
      Dec(w.nbits, 8);
      BwByte(w, Byte((w.acc shr w.nbits) and $FF));
    end;
    { Keep only the pending bits so the accumulator cannot grow without bound. }
    w.acc := w.acc and ((LongWord(1) shl w.nbits) - 1);
  end else begin
    { Place the code above the pending bits; spill from the bottom so the code's
      low bit lands first in the stream. }
    w.acc := w.acc or (LongWord(code) shl w.nbits);
    Inc(w.nbits, codeSize);
    while w.nbits >= 8 do begin
      BwByte(w, Byte(w.acc and $FF));
      w.acc := w.acc shr 8;
      Dec(w.nbits, 8);
    end;
  end;
end;

procedure BwFlush(var w: TBitWriter);
begin
  if w.nbits > 0 then begin
    if w.msb then
      BwByte(w, Byte((w.acc shl (8 - w.nbits)) and $FF))
    else
      BwByte(w, Byte(w.acc and $FF));
    w.nbits := 0;
    w.acc := 0;
  end;
end;

{ ---- Encoder ---- }

function PlzwEncode(const cfg: TLzwConfig; data: PByte; len: LongInt;
  out outLen: LongInt): PByte;
var
  w: TBitWriter;
  { Dictionary as prefix-keyed child chains, after REF/lzw.c: first[c] is the
    head child of prefix code c, chainNext links siblings, and appendChar is the
    byte a child adds to its parent. dictNext is the next code to assign. }
  first, chainNext: array[0..CodeMax - 1] of LongInt;
  appendChar: array[0..CodeMax - 1] of Byte;
  clearCode, endCode, firstFree, dictNext, growAt: LongInt;
  prefix, ch, i, child, prevChild: LongInt;
  { The code width and dictionary size tracked from the DECODER's point of view.
    The decoder builds its table one code behind the encoder and adds an entry
    for each code it reads except the clear and the first literal after it, so
    the width it uses to read a code cannot be derived from the encoder's own
    dictionary growth. shadowCode mirrors the decoder exactly: it grows after a
    data code only once two or more data codes have followed the last clear, and
    that is the width every code is emitted at. }
  shadowSize, shadowCode, dataSinceClear: LongInt;

  procedure ResetDict;
  var
    k: LongInt;
  begin
    for k := 0 to clearCode - 1 do first[k] := EndLink;
    dictNext := firstFree;
    shadowSize := cfg.minCodeSize + 1;
    shadowCode := firstFree;
    dataSinceClear := 0;
  end;

  { Emit one data (non-clear, non-end) code, then advance the shadow table the
    way the decoder will when it reads this code. }
  procedure EmitData(code: LongInt);
  begin
    BwEmitCode(w, code, shadowSize);
    Inc(dataSinceClear);
    if (dataSinceClear >= 2) and (shadowCode < CodeMax) then begin
      Inc(shadowCode);
      if (shadowSize < MaxBits) and (shadowCode >= (1 shl shadowSize) + growAt) then
        Inc(shadowSize);
    end;
  end;

begin
  outLen := 0;
  PlzwEncode := nil;
  gReason := '';
  if (cfg.minCodeSize < 2) or (cfg.minCodeSize > 11) then begin
    gReason := 'plzw: bad minimum code size';
    exit;
  end;

  clearCode := 1 shl cfg.minCodeSize;
  endCode := clearCode + 1;
  firstFree := clearCode + 2;
  { GIF widens when the table reaches 1 shl codeSize; TIFF one entry sooner. }
  if cfg.earlyChange then growAt := -1 else growAt := 0;

  BwInit(w, 2 * len + 16, cfg.bitOrder = lzwMsbFirst);
  if w.failed then begin
    gReason := 'plzw: out of memory';
    exit;
  end;

  FillChar(chainNext, SizeOf(chainNext), 0);
  FillChar(appendChar, SizeOf(appendChar), 0);
  ResetDict;
  BwEmitCode(w, clearCode, shadowSize);

  if len > 0 then begin
    prefix := data[0];
    i := 1;
    while i < len do begin
      ch := data[i];
      Inc(i);
      { Search prefix's child chain for one that appends ch. }
      child := first[prefix];
      prevChild := EndLink;
      while child <> EndLink do begin
        if appendChar[child] = ch then break;
        prevChild := child;
        child := chainNext[child];
      end;
      if child <> EndLink then
        prefix := child
      else begin
        EmitData(prefix);
        if dictNext < CodeMax then begin
          { Add prefix+ch as the next code, linked into prefix's chain. }
          if prevChild = EndLink then first[prefix] := dictNext
          else chainNext[prevChild] := dictNext;
          first[dictNext] := EndLink;
          chainNext[dictNext] := EndLink;
          appendChar[dictNext] := Byte(ch);
          Inc(dictNext);
          prefix := ch;
        end else begin
          { Table full: emit a clear so the decoder resets with us. }
          BwEmitCode(w, clearCode, shadowSize);
          ResetDict;
          prefix := ch;
        end;
      end;
    end;
    EmitData(prefix);
  end;

  BwEmitCode(w, endCode, shadowSize);
  BwFlush(w);

  if w.failed then begin
    gReason := 'plzw: out of memory';
    if w.buf <> nil then FreeMem(w.buf);
    exit;
  end;
  outLen := w.len;
  PlzwEncode := w.buf;
end;

{ ---- Decoder ---- }

function PlzwDecode(const cfg: TLzwConfig; data: PByte; len: LongInt;
  outBuf: PByte; outCount: LongInt): Boolean;
var
  prefix: array[0..CodeMax - 1] of LongInt;
  suffix: array[0..CodeMax - 1] of LongInt;
  stack: array[0..CodeMax - 1] of LongInt;
  clearCode, endCode, firstFree, codeSize, nextCode: LongInt;
  code, prevCode, first, sp, written, curr, growAt, i: LongInt;
  bitPos, bitCnt: LongInt;
  acc: LongWord;

  { Read one code in the configured order, or -1 at end of input. }
  function GetCode: LongInt;
  begin
    if cfg.bitOrder = lzwMsbFirst then begin
      while bitCnt < codeSize do begin
        if bitPos >= len then begin GetCode := -1; exit; end;
        acc := (acc shl 8) or data[bitPos];
        Inc(bitPos);
        Inc(bitCnt, 8);
      end;
      Dec(bitCnt, codeSize);
      GetCode := LongInt((acc shr bitCnt) and ((LongWord(1) shl codeSize) - 1));
      { Drop the consumed high bits so the accumulator stays bounded. }
      acc := acc and ((LongWord(1) shl bitCnt) - 1);
    end else begin
      while bitCnt < codeSize do begin
        if bitPos >= len then begin GetCode := -1; exit; end;
        acc := acc or (LongWord(data[bitPos]) shl bitCnt);
        Inc(bitPos);
        Inc(bitCnt, 8);
      end;
      GetCode := LongInt(acc and ((LongWord(1) shl codeSize) - 1));
      acc := acc shr codeSize;
      Dec(bitCnt, codeSize);
    end;
  end;

  procedure ResetTable;
  begin
    codeSize := cfg.minCodeSize + 1;
    nextCode := firstFree;
    prevCode := -1;
  end;

begin
  PlzwDecode := False;
  gReason := '';
  if (cfg.minCodeSize < 2) or (cfg.minCodeSize > 11) then begin
    gReason := 'plzw: bad minimum code size';
    exit;
  end;

  clearCode := 1 shl cfg.minCodeSize;
  endCode := clearCode + 1;
  firstFree := clearCode + 2;
  if cfg.earlyChange then growAt := -1 else growAt := 0;

  for i := 0 to clearCode - 1 do begin
    prefix[i] := -1;
    suffix[i] := i;
  end;

  bitPos := 0;
  acc := 0;
  bitCnt := 0;
  first := 0;
  written := 0;
  ResetTable;

  while True do begin
    code := GetCode;
    if (code < 0) or (code = endCode) then break;
    if code = clearCode then begin
      ResetTable;
      continue;
    end;

    if prevCode = -1 then begin
      { The first code after a clear must be a literal root. }
      if code >= clearCode then begin
        gReason := 'plzw: corrupt stream';
        exit;
      end;
      if written < outCount then begin
        outBuf[written] := Byte(code);
        Inc(written);
      end;
      first := code;
      prevCode := code;
      continue;
    end;

    if code > nextCode then begin
      gReason := 'plzw: code out of range';
      exit;
    end;

    { Expand the string for code onto the stack, reversed. The special case
      code = nextCode is prevCode's string plus its own first byte. }
    sp := 0;
    if code = nextCode then begin
      stack[sp] := first;
      Inc(sp);
      curr := prevCode;
    end else
      curr := code;
    while curr >= clearCode do begin
      stack[sp] := suffix[curr];
      Inc(sp);
      curr := prefix[curr];
    end;
    stack[sp] := suffix[curr];
    Inc(sp);
    first := curr;

    while sp > 0 do begin
      Dec(sp);
      if written < outCount then begin
        outBuf[written] := Byte(stack[sp]);
        Inc(written);
      end;
    end;

    { Add prevString + firstByte(current) as the next entry. }
    if nextCode < CodeMax then begin
      prefix[nextCode] := prevCode;
      suffix[nextCode] := first;
      Inc(nextCode);
      if (codeSize < MaxBits) and (nextCode >= (1 shl codeSize) + growAt) then
        Inc(codeSize);
    end;
    prevCode := code;
  end;

  PlzwDecode := True;
end;

end.
