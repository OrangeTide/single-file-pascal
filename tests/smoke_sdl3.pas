{ SPDX-License-Identifier: Unlicense OR CC0-1.0 }
program smoke_sdl3;
{** Smoke test for the sdl3 runtime binding and its sdl3util companion.
  The rectangle builders need no library, so they are always checked. Then it
  tries to load libSDL3: if the library is absent (as on a CI runner with no
  SDL3), it reports a skip and exits 0; if present, it resolves the entry points,
  inits with no subsystem so no display is needed, and exits 0. Exits non-zero
  only on a real failure. }

{$mode objfpc}{$H+}

uses sdl3, sdl3util;

var
  r: TSDL_Rect;
  fr: TSDL_FRect;
begin
  { Pure helpers, no library needed: always exercised. }
  r := SdlRect(1, 2, 3, 4);
  if (r.X <> 1) or (r.Y <> 2) or (r.W <> 3) or (r.H <> 4) then begin
    WriteLn('FAIL rect builder'); Halt(1);
  end;
  fr := SdlFRect(5, 6, 7, 8);
  if (fr.X <> 5) or (fr.Y <> 6) or (fr.W <> 7) or (fr.H <> 8) then begin
    WriteLn('FAIL frect builder'); Halt(1);
  end;
  WriteLn('ok   rect builders');

  { The rest needs the shared library. Skip cleanly when it is absent. }
  if not Sdl3Load then begin
    WriteLn('skip: libSDL3 not present (', Sdl3Error, ')');
    Halt(0);
  end;
  WriteLn('ok   sdl3 loaded and symbols resolved');

  { Init no subsystem, so no display or audio device is required. }
  if not SDL_Init(0) then begin
    WriteLn('FAIL SDL_Init: ', SdlError);
    Sdl3Unload;
    Halt(1);
  end;
  WriteLn('ok   SDL_Init(0), ticks=', SDL_GetTicks());
  SDL_Quit();
  Sdl3Unload;
  WriteLn('ok   sdl3 smoke');
end.
