{ SPDX-License-Identifier: Unlicense OR CC0-1.0
  Copyright 2026 Jon Mayo
  Created: December 28, 2026 }
unit sdl3;
{** A thin SDL3 binding, loaded at run time.

  This declares the SDL3 entry points a small game or tool needs: video and
  windows, the 2D renderer, textures, surfaces, events and text input, the
  clipboard, a device audio stream, and the OpenGL context calls. Each routine
  maps one to one onto a C symbol, with no wrapper logic and no state. The
  friendlier Pascal-string and record-builder helpers live in the companion unit
  sdl3util.

  Unlike a build-time binding, this unit links nothing: it loads libSDL3 at run
  time through the RTL dynlibs unit, so a program compiles and ships with no SDL3
  present and resolves the library when it starts. Call Sdl3Load once before any
  SDL_ call and check the result; calling an entry point before a successful load
  dereferences a nil pointer. Sdl3Error reports why a load failed.

  Because the entry points are function-pointer variables, a call that passes no
  argument needs empty parentheses, such as SDL_Quit() and SDL_GetTicks(), so the
  compiler calls through the pointer rather than reading it.

  Constants and struct layouts follow the SDL3 headers, verified against SDL 3.4.
  SDL3 returns C bool, a single byte, which maps to Pascal ByteBool. }

{$mode objfpc}{$H+}
{$packrecords c}

interface

uses
  ctypes;

type
  { Opaque SDL object pointers. A C caller never inspects these. }
  PSDL_Window   = Pointer;
  PSDL_Renderer = Pointer;
  PSDL_Texture  = Pointer;
  PSDL_Surface  = Pointer;

  TSDL_WindowID = cuint32;

  { SDL_Rect and SDL_FRect: the integer and float rectangles. The renderer draws
    in float coordinates; the clip rectangle is integer. }
  TSDL_Rect = record
    X, Y, W, H: cint;
  end;
  PSDL_Rect = ^TSDL_Rect;

  TSDL_FRect = record
    X, Y, W, H: cfloat;
  end;
  PSDL_FRect = ^TSDL_FRect;

  TSDL_Point = record
    X, Y: cint;
  end;
  PSDL_Point = ^TSDL_Point;

  { SDL_Event is a 128-byte union. Read the leading type word and, per event, the
    fields you need. Each member is laid out to match its SDL3 struct up to the
    last field read here. }
  TSDL_CommonEvent = packed record
    Etype:     cuint32;
    Reserved:  cuint32;
    Timestamp: cuint64;
  end;

  TSDL_WindowEvent = packed record
    Etype:     cuint32;
    Reserved:  cuint32;
    Timestamp: cuint64;
    WindowID:  TSDL_WindowID;
    Data1:     cint32;        { RESIZED/MOVED: width or x }
    Data2:     cint32;        { RESIZED/MOVED: height or y }
  end;

  TSDL_KeyboardEvent = packed record
    Etype:     cuint32;
    Reserved:  cuint32;
    Timestamp: cuint64;
    WindowID:  TSDL_WindowID;
    Which:     cuint32;
    Scancode:  cuint32;
    Key:       cuint32;       { SDL_Keycode }
    Mods:      cuint16;
    Raw:       cuint16;
    Down:      cuint8;
    Repeated:  cuint8;
  end;

  TSDL_TextInputEvent = packed record
    Etype:     cuint32;
    Reserved:  cuint32;
    Timestamp: cuint64;
    WindowID:  TSDL_WindowID;
    Text:      PAnsiChar;     { UTF-8, owned by SDL, valid until the next pump }
  end;

  { SDL3 reports mouse positions as floats in window coordinates. }
  TSDL_MouseButtonEvent = packed record
    Etype:     cuint32;
    Reserved:  cuint32;
    Timestamp: cuint64;
    WindowID:  TSDL_WindowID;
    Which:     cuint32;
    Button:    cuint8;
    Down:      cuint8;
    Clicks:    cuint8;
    Padding:   cuint8;
    X, Y:      cfloat;
  end;

  TSDL_MouseMotionEvent = packed record
    Etype:      cuint32;
    Reserved:   cuint32;
    Timestamp:  cuint64;
    WindowID:   TSDL_WindowID;
    Which:      cuint32;
    State:      cuint32;
    X, Y:       cfloat;
    Xrel, Yrel: cfloat;
  end;

  TSDL_MouseWheelEvent = packed record
    Etype:          cuint32;
    Reserved:       cuint32;
    Timestamp:      cuint64;
    WindowID:       TSDL_WindowID;
    Which:          cuint32;
    X, Y:           cfloat;   { scroll deltas; precede Direction to match SDL3 }
    Direction:      cuint32;
    MouseX, MouseY: cfloat;
  end;

  TSDL_Event = record
    case LongInt of
      0: (Etype:   cuint32);
      1: (Common:  TSDL_CommonEvent);
      2: (Window:  TSDL_WindowEvent);
      3: (Key:     TSDL_KeyboardEvent);
      4: (Text:    TSDL_TextInputEvent);
      5: (Button:  TSDL_MouseButtonEvent);
      6: (Motion:  TSDL_MouseMotionEvent);
      7: (Wheel:   TSDL_MouseWheelEvent);
      8: (Padding: array[0..127] of Byte);
  end;
  PSDL_Event = ^TSDL_Event;

  { SDL_HitTest: SDL calls this back to ask what a point in a borderless window
    means. Return one of the SDL_HITTEST_ results below, so the OS can move and
    resize a window whose chrome the program draws itself. }
  TSDL_HitTest = function(win: PSDL_Window; const area: PSDL_Point;
    data: Pointer): cint; cdecl;

  { ---- audio ----
    A device stream the sound engine feeds. SDL mixes and resamples the queued
    data to whatever the device wants, so a program fills a buffer at its own
    rate and pushes it each frame. On a headless host with no device the open
    returns nil; render without pushing in that case. }
  TSDL_AudioDeviceID = cuint32;
  PSDL_AudioStream   = Pointer;   { opaque }

  { SDL_AudioSpec: the format of a stream's data. SDL_AudioFormat is a C enum (an
    int), so Format is a 4-byte signed value, not a 16-bit word. }
  TSDL_AudioSpec = record
    Format:   cint;       { an SDL_AUDIO_* format }
    Channels: cint;
    Freq:     cint;
  end;
  PSDL_AudioSpec = ^TSDL_AudioSpec;

  { ---- OpenGL contexts ----
    A program that drives its own OpenGL (rather than the SDL 2D renderer) opens
    its window with SDL_WINDOW_OPENGL, makes a context here, and loads GL entry
    points through SDL_GL_GetProcAddress. This unit names no GL symbol itself. }
  SDL_GLContext = Pointer;   { opaque; a C caller never inspects it }
  SDL_GLattr    = cint;

const
  { ---- subsystem flags ---- }
  SDL_INIT_AUDIO = cuint32($00000010);
  SDL_INIT_VIDEO = cuint32($00000020);

  { ---- window flags ---- }
  SDL_WINDOW_FULLSCREEN         = cuint64($0000000000000001);
  SDL_WINDOW_OPENGL             = cuint64($0000000000000002);
  SDL_WINDOW_HIDDEN             = cuint64($0000000000000008);
  SDL_WINDOW_BORDERLESS         = cuint64($0000000000000010);
  SDL_WINDOW_RESIZABLE          = cuint64($0000000000000020);
  SDL_WINDOW_HIGH_PIXEL_DENSITY = cuint64($0000000000002000);
  SDL_WINDOW_ALWAYS_ON_TOP      = cuint64($0000000000010000);
  SDL_WINDOW_UTILITY            = cuint64($0000000000020000);

  { ---- event types ---- }
  SDL_EVENT_QUIT = $100;

  SDL_EVENT_WINDOW_SHOWN              = $202;
  SDL_EVENT_WINDOW_HIDDEN             = $203;
  SDL_EVENT_WINDOW_EXPOSED            = $204;
  SDL_EVENT_WINDOW_MOVED              = $205;
  SDL_EVENT_WINDOW_RESIZED            = $206;
  SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED = $207;
  SDL_EVENT_WINDOW_FOCUS_GAINED       = $20E;
  SDL_EVENT_WINDOW_FOCUS_LOST         = $20F;
  SDL_EVENT_WINDOW_CLOSE_REQUESTED    = $210;

  SDL_EVENT_KEY_DOWN   = $300;
  SDL_EVENT_KEY_UP     = $301;
  SDL_EVENT_TEXT_INPUT = $303;

  SDL_EVENT_MOUSE_MOTION      = $400;
  SDL_EVENT_MOUSE_BUTTON_DOWN = $401;
  SDL_EVENT_MOUSE_BUTTON_UP   = $402;
  SDL_EVENT_MOUSE_WHEEL       = $403;

  { ---- mouse buttons ---- }
  SDL_BUTTON_LEFT   = 1;
  SDL_BUTTON_MIDDLE = 2;
  SDL_BUTTON_RIGHT  = 3;

  { ---- SDL_HitTestResult ---- }
  SDL_HITTEST_NORMAL             = 0;
  SDL_HITTEST_DRAGGABLE          = 1;
  SDL_HITTEST_RESIZE_TOPLEFT     = 2;
  SDL_HITTEST_RESIZE_TOP         = 3;
  SDL_HITTEST_RESIZE_TOPRIGHT    = 4;
  SDL_HITTEST_RESIZE_RIGHT       = 5;
  SDL_HITTEST_RESIZE_BOTTOMRIGHT = 6;
  SDL_HITTEST_RESIZE_BOTTOM      = 7;
  SDL_HITTEST_RESIZE_BOTTOMLEFT  = 8;
  SDL_HITTEST_RESIZE_LEFT        = 9;

  { ---- pixel formats (for textures) ---- }
  SDL_PIXELFORMAT_RGBA8888 = cuint32($16462004);
  SDL_PIXELFORMAT_ARGB8888 = cuint32($16362004);   { logical 0xAARRGGBB }
  SDL_PIXELFORMAT_ABGR8888 = cuint32($16762004);

  { ---- SDL_TextureAccess ---- }
  SDL_TEXTUREACCESS_STATIC    = 0;
  SDL_TEXTUREACCESS_STREAMING = 1;
  SDL_TEXTUREACCESS_TARGET    = 2;

  { ---- SDL_ScaleMode ---- }
  SDL_SCALEMODE_NEAREST = 0;
  SDL_SCALEMODE_LINEAR  = 1;

  { ---- SDL_BlendMode ---- }
  SDL_BLENDMODE_NONE  = cuint32($00000000);
  SDL_BLENDMODE_BLEND = cuint32($00000001);

  { ---- a few standard scancodes (USB HID usage ids) ---- }
  SDL_SCANCODE_UNKNOWN   = 0;
  SDL_SCANCODE_A         = 4;
  SDL_SCANCODE_Z         = 29;
  SDL_SCANCODE_1         = 30;
  SDL_SCANCODE_0         = 39;
  SDL_SCANCODE_RETURN    = 40;
  SDL_SCANCODE_ESCAPE    = 41;
  SDL_SCANCODE_BACKSPACE = 42;
  SDL_SCANCODE_TAB       = 43;
  SDL_SCANCODE_SPACE     = 44;
  SDL_SCANCODE_F1        = 58;
  SDL_SCANCODE_F10       = 67;
  SDL_SCANCODE_F12       = 69;
  SDL_SCANCODE_HOME      = 74;
  SDL_SCANCODE_PAGEUP    = 75;
  SDL_SCANCODE_DELETE    = 76;
  SDL_SCANCODE_END       = 77;
  SDL_SCANCODE_PAGEDOWN  = 78;
  SDL_SCANCODE_RIGHT     = 79;
  SDL_SCANCODE_LEFT      = 80;
  SDL_SCANCODE_DOWN      = 81;
  SDL_SCANCODE_UP        = 82;

  { key modifier mask bits, as reported in a keyboard event's Mods }
  SDL_KMOD_LSHIFT = $0001;
  SDL_KMOD_RSHIFT = $0002;
  SDL_KMOD_SHIFT  = SDL_KMOD_LSHIFT or SDL_KMOD_RSHIFT;
  SDL_KMOD_LCTRL  = $0040;
  SDL_KMOD_RCTRL  = $0080;
  SDL_KMOD_CTRL   = SDL_KMOD_LCTRL or SDL_KMOD_RCTRL;

  SDL_SCANCODE_LCTRL  = 224;
  SDL_SCANCODE_LSHIFT = 225;
  SDL_SCANCODE_LALT   = 226;
  SDL_SCANCODE_LGUI   = 227;
  SDL_SCANCODE_RCTRL  = 228;
  SDL_SCANCODE_RSHIFT = 229;
  SDL_SCANCODE_RALT   = 230;
  SDL_SCANCODE_RGUI   = 231;

  { ---- audio formats and the default device ---- }
  SDL_AUDIO_S16 = cint($8010);   { signed 16-bit, little-endian }
  SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK = TSDL_AudioDeviceID($FFFFFFFF);

  { ---- OpenGL attributes ---- }
  SDL_GL_RED_SIZE              = 0;
  SDL_GL_GREEN_SIZE            = 1;
  SDL_GL_BLUE_SIZE             = 2;
  SDL_GL_DOUBLEBUFFER          = 5;
  SDL_GL_DEPTH_SIZE            = 6;
  SDL_GL_CONTEXT_MAJOR_VERSION = 17;
  SDL_GL_CONTEXT_MINOR_VERSION = 18;
  SDL_GL_CONTEXT_PROFILE_MASK  = 21;

  SDL_GL_CONTEXT_PROFILE_CORE          = $0001;
  SDL_GL_CONTEXT_PROFILE_COMPATIBILITY = $0002;
  SDL_GL_CONTEXT_PROFILE_ES            = $0004;

var
  { ---- lifetime and timing ---- }
  SDL_Init: function(flags: cuint32): ByteBool; cdecl;
  SDL_InitSubSystem: function(flags: cuint32): ByteBool; cdecl;
  SDL_Quit: procedure; cdecl;
  SDL_GetError: function: PAnsiChar; cdecl;
  SDL_GetTicks: function: cuint64; cdecl;
  SDL_Delay: procedure(ms: cuint32); cdecl;

  { ---- windows ---- }
  SDL_CreateWindow: function(const title: PAnsiChar; w, h: cint;
    flags: cuint64): PSDL_Window; cdecl;
  SDL_DestroyWindow: procedure(window: PSDL_Window); cdecl;
  SDL_ShowWindow: function(window: PSDL_Window): ByteBool; cdecl;
  SDL_HideWindow: function(window: PSDL_Window): ByteBool; cdecl;
  SDL_RaiseWindow: function(window: PSDL_Window): ByteBool; cdecl;
  SDL_SetWindowTitle: function(window: PSDL_Window; const title: PAnsiChar): ByteBool; cdecl;
  SDL_GetWindowTitle: function(window: PSDL_Window): PAnsiChar; cdecl;
  SDL_SetWindowPosition: function(window: PSDL_Window; x, y: cint): ByteBool; cdecl;
  SDL_GetWindowPosition: function(window: PSDL_Window; x, y: pcint): ByteBool; cdecl;
  SDL_SetWindowSize: function(window: PSDL_Window; w, h: cint): ByteBool; cdecl;
  SDL_GetWindowSize: function(window: PSDL_Window; w, h: pcint): ByteBool; cdecl;
  SDL_GetWindowSizeInPixels: function(window: PSDL_Window; w, h: pcint): ByteBool; cdecl;
  SDL_SetWindowMinimumSize: function(window: PSDL_Window; minW, minH: cint): ByteBool; cdecl;
  SDL_SetWindowBordered: function(window: PSDL_Window; bordered: ByteBool): ByteBool; cdecl;
  SDL_SetWindowResizable: function(window: PSDL_Window; resizable: ByteBool): ByteBool; cdecl;
  SDL_GetWindowID: function(window: PSDL_Window): TSDL_WindowID; cdecl;
  SDL_GetWindowFromID: function(id: TSDL_WindowID): PSDL_Window; cdecl;
  SDL_SetWindowHitTest: function(window: PSDL_Window; callback: TSDL_HitTest;
    callbackData: Pointer): ByteBool; cdecl;

  { ---- renderer ---- }
  SDL_CreateRenderer: function(window: PSDL_Window; const name: PAnsiChar): PSDL_Renderer; cdecl;
  SDL_DestroyRenderer: procedure(renderer: PSDL_Renderer); cdecl;
  SDL_SetRenderVSync: function(renderer: PSDL_Renderer; vsync: cint): ByteBool; cdecl;
  SDL_SetRenderDrawColor: function(renderer: PSDL_Renderer; r, g, b, a: cuint8): ByteBool; cdecl;
  SDL_SetRenderDrawBlendMode: function(renderer: PSDL_Renderer; blendMode: cuint32): ByteBool; cdecl;
  SDL_RenderClear: function(renderer: PSDL_Renderer): ByteBool; cdecl;
  SDL_RenderFillRect: function(renderer: PSDL_Renderer; const rect: PSDL_FRect): ByteBool; cdecl;
  SDL_RenderRect: function(renderer: PSDL_Renderer; const rect: PSDL_FRect): ByteBool; cdecl;
  SDL_RenderLine: function(renderer: PSDL_Renderer; x1, y1, x2, y2: cfloat): ByteBool; cdecl;
  SDL_SetRenderClipRect: function(renderer: PSDL_Renderer; const rect: PSDL_Rect): ByteBool; cdecl;
  SDL_SetRenderTarget: function(renderer: PSDL_Renderer; texture: PSDL_Texture): ByteBool; cdecl;
  SDL_GetCurrentRenderOutputSize: function(renderer: PSDL_Renderer; w, h: pcint): ByteBool; cdecl;
  SDL_RenderPresent: function(renderer: PSDL_Renderer): ByteBool; cdecl;

  { ---- textures ---- }
  SDL_CreateTexture: function(renderer: PSDL_Renderer; format: cuint32;
    access, w, h: cint): PSDL_Texture; cdecl;
  SDL_DestroyTexture: procedure(texture: PSDL_Texture); cdecl;
  SDL_UpdateTexture: function(texture: PSDL_Texture; const rect: PSDL_Rect;
    const pixels: Pointer; pitch: cint): ByteBool; cdecl;
  SDL_SetTextureBlendMode: function(texture: PSDL_Texture; blendMode: cuint32): ByteBool; cdecl;
  SDL_SetTextureScaleMode: function(texture: PSDL_Texture; scaleMode: cint): ByteBool; cdecl;
  SDL_SetTextureColorMod: function(texture: PSDL_Texture; r, g, b: cuint8): ByteBool; cdecl;
  SDL_SetTextureAlphaMod: function(texture: PSDL_Texture; alpha: cuint8): ByteBool; cdecl;
  SDL_RenderTexture: function(renderer: PSDL_Renderer; texture: PSDL_Texture;
    const srcrect, dstrect: PSDL_FRect): ByteBool; cdecl;

  { ---- surfaces and screenshots ---- }
  SDL_RenderReadPixels: function(renderer: PSDL_Renderer; const rect: PSDL_Rect): PSDL_Surface; cdecl;
  SDL_ReadSurfacePixel: function(surface: PSDL_Surface; x, y: cint;
    r, g, b, a: pcuint8): ByteBool; cdecl;
  SDL_SaveBMP: function(surface: PSDL_Surface; const fileName: PAnsiChar): ByteBool; cdecl;
  SDL_DestroySurface: procedure(surface: PSDL_Surface); cdecl;

  { ---- events and text input ---- }
  SDL_PumpEvents: procedure; cdecl;
  SDL_PollEvent: function(event: PSDL_Event): ByteBool; cdecl;
  SDL_PushEvent: function(event: PSDL_Event): ByteBool; cdecl;
  SDL_StartTextInput: function(window: PSDL_Window): ByteBool; cdecl;
  SDL_StopTextInput: function(window: PSDL_Window): ByteBool; cdecl;

  { ---- clipboard ----
    SDL_GetClipboardText returns a freshly allocated UTF-8 string; free it with
    SDL_free. }
  SDL_GetClipboardText: function: PAnsiChar; cdecl;
  SDL_SetClipboardText: function(const text: PAnsiChar): ByteBool; cdecl;
  SDL_free: procedure(mem: Pointer); cdecl;

  { ---- audio ---- }
  SDL_OpenAudioDeviceStream: function(devid: TSDL_AudioDeviceID;
    const spec: PSDL_AudioSpec; callback, userdata: Pointer): PSDL_AudioStream; cdecl;
  SDL_ResumeAudioStreamDevice: function(stream: PSDL_AudioStream): ByteBool; cdecl;
  SDL_PauseAudioStreamDevice: function(stream: PSDL_AudioStream): ByteBool; cdecl;
  SDL_PutAudioStreamData: function(stream: PSDL_AudioStream; const buf: Pointer;
    len: cint): ByteBool; cdecl;
  SDL_GetAudioStreamQueued: function(stream: PSDL_AudioStream): cint; cdecl;
  SDL_DestroyAudioStream: procedure(stream: PSDL_AudioStream); cdecl;

  { ---- OpenGL contexts ---- }
  SDL_GL_SetAttribute: function(attr: SDL_GLattr; value: cint): ByteBool; cdecl;
  SDL_GL_CreateContext: function(window: PSDL_Window): SDL_GLContext; cdecl;
  SDL_GL_MakeCurrent: function(window: PSDL_Window; context: SDL_GLContext): ByteBool; cdecl;
  SDL_GL_SwapWindow: function(window: PSDL_Window): ByteBool; cdecl;
  SDL_GL_DestroyContext: function(context: SDL_GLContext): ByteBool; cdecl;
  SDL_GL_GetProcAddress: function(const proc: PAnsiChar): Pointer; cdecl;
  SDL_GL_SetSwapInterval: function(interval: cint): ByteBool; cdecl;

{** Load libSDL3 and resolve every entry point above. Pass a library name to
  override the platform default (libSDL3.so.0 on Linux, libSDL3.dylib on macOS,
  SDL3.dll on Windows). Returns True on success; on failure the library is left
  unloaded and Sdl3Error says why. A second call after a successful load is a
  no-op that returns True. }
function Sdl3Load(const libName: String = ''): Boolean;

{** True when the library is loaded and the entry points are resolved. }
function Sdl3Loaded: Boolean;

{** Unload the library. The entry points must not be called afterwards. }
procedure Sdl3Unload;

{** Why the most recent Sdl3Load failed, or '' after a success. }
function Sdl3Error: String;

implementation

uses
  dynlibs;

var
  gLib: TLibHandle = NilHandle;
  gError: String = '';

function Sdl3Loaded: Boolean;
begin
  Sdl3Loaded := gLib <> NilHandle;
end;

function Sdl3Error: String;
begin
  Sdl3Error := gError;
end;

{ Resolve a symbol into gLib, recording the first missing one in gError. }
function Sym(const name: AnsiString): Pointer;
begin
  Sym := GetProcedureAddress(gLib, name);
  if (Sym = nil) and (gError = '') then
    gError := 'missing SDL3 symbol ' + name;
end;

function Sdl3Load(const libName: String): Boolean;
{$ifdef windows}
const defaults: array[0..0] of String = ('SDL3.dll');
{$else}
  {$ifdef darwin}
const defaults: array[0..1] of String = ('libSDL3.dylib', 'libSDL3.0.dylib');
  {$else}
const defaults: array[0..1] of String = ('libSDL3.so.0', 'libSDL3.so');
  {$endif}
{$endif}
var
  i: LongInt;
begin
  Sdl3Load := False;
  if gLib <> NilHandle then begin Sdl3Load := True; Exit; end;
  gError := '';

  if libName <> '' then
    gLib := LoadLibrary(libName)
  else
    for i := 0 to High(defaults) do begin
      gLib := LoadLibrary(defaults[i]);
      if gLib <> NilHandle then Break;
    end;
  if gLib = NilHandle then begin
    gError := 'cannot load the SDL3 shared library';
    Exit;
  end;

  Pointer(SDL_Init) := Sym('SDL_Init');
  Pointer(SDL_InitSubSystem) := Sym('SDL_InitSubSystem');
  Pointer(SDL_Quit) := Sym('SDL_Quit');
  Pointer(SDL_GetError) := Sym('SDL_GetError');
  Pointer(SDL_GetTicks) := Sym('SDL_GetTicks');
  Pointer(SDL_Delay) := Sym('SDL_Delay');

  Pointer(SDL_CreateWindow) := Sym('SDL_CreateWindow');
  Pointer(SDL_DestroyWindow) := Sym('SDL_DestroyWindow');
  Pointer(SDL_ShowWindow) := Sym('SDL_ShowWindow');
  Pointer(SDL_HideWindow) := Sym('SDL_HideWindow');
  Pointer(SDL_RaiseWindow) := Sym('SDL_RaiseWindow');
  Pointer(SDL_SetWindowTitle) := Sym('SDL_SetWindowTitle');
  Pointer(SDL_GetWindowTitle) := Sym('SDL_GetWindowTitle');
  Pointer(SDL_SetWindowPosition) := Sym('SDL_SetWindowPosition');
  Pointer(SDL_GetWindowPosition) := Sym('SDL_GetWindowPosition');
  Pointer(SDL_SetWindowSize) := Sym('SDL_SetWindowSize');
  Pointer(SDL_GetWindowSize) := Sym('SDL_GetWindowSize');
  Pointer(SDL_GetWindowSizeInPixels) := Sym('SDL_GetWindowSizeInPixels');
  Pointer(SDL_SetWindowMinimumSize) := Sym('SDL_SetWindowMinimumSize');
  Pointer(SDL_SetWindowBordered) := Sym('SDL_SetWindowBordered');
  Pointer(SDL_SetWindowResizable) := Sym('SDL_SetWindowResizable');
  Pointer(SDL_GetWindowID) := Sym('SDL_GetWindowID');
  Pointer(SDL_GetWindowFromID) := Sym('SDL_GetWindowFromID');
  Pointer(SDL_SetWindowHitTest) := Sym('SDL_SetWindowHitTest');

  Pointer(SDL_CreateRenderer) := Sym('SDL_CreateRenderer');
  Pointer(SDL_DestroyRenderer) := Sym('SDL_DestroyRenderer');
  Pointer(SDL_SetRenderVSync) := Sym('SDL_SetRenderVSync');
  Pointer(SDL_SetRenderDrawColor) := Sym('SDL_SetRenderDrawColor');
  Pointer(SDL_SetRenderDrawBlendMode) := Sym('SDL_SetRenderDrawBlendMode');
  Pointer(SDL_RenderClear) := Sym('SDL_RenderClear');
  Pointer(SDL_RenderFillRect) := Sym('SDL_RenderFillRect');
  Pointer(SDL_RenderRect) := Sym('SDL_RenderRect');
  Pointer(SDL_RenderLine) := Sym('SDL_RenderLine');
  Pointer(SDL_SetRenderClipRect) := Sym('SDL_SetRenderClipRect');
  Pointer(SDL_SetRenderTarget) := Sym('SDL_SetRenderTarget');
  Pointer(SDL_GetCurrentRenderOutputSize) := Sym('SDL_GetCurrentRenderOutputSize');
  Pointer(SDL_RenderPresent) := Sym('SDL_RenderPresent');

  Pointer(SDL_CreateTexture) := Sym('SDL_CreateTexture');
  Pointer(SDL_DestroyTexture) := Sym('SDL_DestroyTexture');
  Pointer(SDL_UpdateTexture) := Sym('SDL_UpdateTexture');
  Pointer(SDL_SetTextureBlendMode) := Sym('SDL_SetTextureBlendMode');
  Pointer(SDL_SetTextureScaleMode) := Sym('SDL_SetTextureScaleMode');
  Pointer(SDL_SetTextureColorMod) := Sym('SDL_SetTextureColorMod');
  Pointer(SDL_SetTextureAlphaMod) := Sym('SDL_SetTextureAlphaMod');
  Pointer(SDL_RenderTexture) := Sym('SDL_RenderTexture');

  Pointer(SDL_RenderReadPixels) := Sym('SDL_RenderReadPixels');
  Pointer(SDL_ReadSurfacePixel) := Sym('SDL_ReadSurfacePixel');
  Pointer(SDL_SaveBMP) := Sym('SDL_SaveBMP');
  Pointer(SDL_DestroySurface) := Sym('SDL_DestroySurface');

  Pointer(SDL_PumpEvents) := Sym('SDL_PumpEvents');
  Pointer(SDL_PollEvent) := Sym('SDL_PollEvent');
  Pointer(SDL_PushEvent) := Sym('SDL_PushEvent');
  Pointer(SDL_StartTextInput) := Sym('SDL_StartTextInput');
  Pointer(SDL_StopTextInput) := Sym('SDL_StopTextInput');

  Pointer(SDL_GetClipboardText) := Sym('SDL_GetClipboardText');
  Pointer(SDL_SetClipboardText) := Sym('SDL_SetClipboardText');
  Pointer(SDL_free) := Sym('SDL_free');

  Pointer(SDL_OpenAudioDeviceStream) := Sym('SDL_OpenAudioDeviceStream');
  Pointer(SDL_ResumeAudioStreamDevice) := Sym('SDL_ResumeAudioStreamDevice');
  Pointer(SDL_PauseAudioStreamDevice) := Sym('SDL_PauseAudioStreamDevice');
  Pointer(SDL_PutAudioStreamData) := Sym('SDL_PutAudioStreamData');
  Pointer(SDL_GetAudioStreamQueued) := Sym('SDL_GetAudioStreamQueued');
  Pointer(SDL_DestroyAudioStream) := Sym('SDL_DestroyAudioStream');

  Pointer(SDL_GL_SetAttribute) := Sym('SDL_GL_SetAttribute');
  Pointer(SDL_GL_CreateContext) := Sym('SDL_GL_CreateContext');
  Pointer(SDL_GL_MakeCurrent) := Sym('SDL_GL_MakeCurrent');
  Pointer(SDL_GL_SwapWindow) := Sym('SDL_GL_SwapWindow');
  Pointer(SDL_GL_DestroyContext) := Sym('SDL_GL_DestroyContext');
  Pointer(SDL_GL_GetProcAddress) := Sym('SDL_GL_GetProcAddress');
  Pointer(SDL_GL_SetSwapInterval) := Sym('SDL_GL_SetSwapInterval');

  if gError <> '' then begin
    UnloadLibrary(gLib);
    gLib := NilHandle;
    Exit;
  end;
  Sdl3Load := True;
end;

procedure Sdl3Unload;
begin
  if gLib <> NilHandle then begin
    UnloadLibrary(gLib);
    gLib := NilHandle;
  end;
  gError := '';
end;

end.
