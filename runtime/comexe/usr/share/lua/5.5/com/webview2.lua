--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- The purpose of webview2-core is to create a COM WebView component
-- (essentially: a child HWND), those components are named PANE below.
--
-- The webview2 (this file) implement the window container, we name that
-- SHELL. A shell can have one PANE or multiple PANES. PANES can be added or
-- removed dynamically. The constants MODE_MULTIPLE and MODE_SINGLE refer to
-- that.
--
-- A small application implemented in JavaScript can simply use MODE_SINGLE, it
-- will have a PANE extending on all the available client area. But if one need
-- to write a small browser-like APP, things start to be more complex. To
-- implement that, one can use MODE_MULTIPLE with a address-bar top-level
-- webview and and a larger expanding main webview. By doing so, the main
-- webview contents can be refreshed while the top-level component remains.
--
-- MODE_MULTIPLE give more control, it allows to create and remove PANES
-- dynamically. But it's harder to implement, the sizing of the PANES is the
-- responsability of the user (callback OnSize). The SHELL is closed manually by
-- the user as well.
--
-- In this mode, there is a concept of "main" PANE. The window title will match
-- the DOM document.title of the main pane. By default, the main PANE is the
-- first added PANE. It can be changed with window:setmainpane().
--
-- MODE_SINGLE is simplier to use. The sizing of the PANE is automatic, it take
-- all the available size. If the PANE is closed, the SHELL will be closed
-- automatically. The window title match the DOM document.title.
--
--
-- INIT
--
-- local webview = require("com.webview2")
-- webview.init()
--
--
-- MODE_MULTIPLE: WINDOW WITH MULTIPLE PANES (multiple webview in 1 window)
--
-- local Window = webview.new()
-- local Main   = Window:addpane(MainHtml, OnMainMessage)
-- local Side   = Window:addpane(SideHtml, OnSideMessage)
-- Window:show()
--
--
-- WINDOW WITH A SINGLE PANE (1 window = 1 webview)
--
-- local Window = webview.new(Html, OnMessage)
-- Window:show()
--
-- webview.runloop()
-- webview.cleanup()

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local libffi  = require("com.ffi")
local win32   = require("com.win32")
local event   = require("com.event")
local runtime = require("com.runtime")
local Core    = require("com.webview2-core")

local utf8to16       = win32.utf8to16
local stringpointer  = libffi.stringpointer
local exportcallback = libffi.exportcallback
local newinstance    = libffi.newinstance
local newpointer     = libffi.newpointer
local sizeof         = libffi.sizeof
local luaref         = runtime.ref
local noop           = runtime.noop
local runonce        = event.runonce
local NULL           = libffi.NULL
local pointer        = libffi.pointer
local uint32         = libffi.uint32
local uint64         = libffi.uint64
local sint32         = libffi.sint32
local sint64         = libffi.sint64

local CoreInit        = Core.init
local CoreCreatePane  = Core.createpane
local CoreDestroyPane = Core.destroypane
local CoreFlushPane   = Core.flushpane

--------------------------------------------------------------------------------
-- FFI IMPORTS                                                                --
--------------------------------------------------------------------------------

-- @BEGIN FfiHeader("BindWin32Base", "libffi", "win32-base.h")
-- @OUTPUT
-- Constants
local COLOR_WINDOW = 5
local CS_HREDRAW = 2
local CS_VREDRAW = 1
local CW_USEDEFAULT = 2147483648
local DT_CENTER = 1
local DT_SINGLELINE = 32
local DT_VCENTER = 4
local EXIT_SUCCESS = 0
local GWL_STYLE = -16
local IDC_ARROW = 32512
local IDI_APPLICATION = 32512
local MONITOR_DEFAULTTONEAREST = 2
local SW_SHOWDEFAULT = 10
local SWP_FRAMECHANGED = 32
local SWP_NOACTIVATE = 16
local SWP_NOZORDER = 4
local WM_CLOSE = 16
local WM_DESTROY = 2
local WM_PAINT = 15
local WM_SIZE = 5
local WM_TIMER = 275
local WS_CLIPCHILDREN = 33554432
local WS_CLIPSIBLINGS = 67108864
local WS_OVERLAPPEDWINDOW = 13565952
local WS_POPUP = 2147483648
local WS_VISIBLE = 268435456
-- Structures
local RECT
local MONITORINFO
local WNDCLASSEX
local MSG
local PAINTSTRUCT
-- Functions
local BeginPaint
local CoTaskMemFree
local CreateWindowExW
local DefWindowProcW
local DestroyWindow
local DispatchMessageW
local DrawTextW
local EndPaint
local GetClientRect
local GetMessageW
local GetModuleHandleA
local GetMonitorInfoW
local GetWindowLongPtrW
local GetWindowRect
local KillTimer
local LoadCursorA
local LoadIconA
local MonitorFromWindow
local PostMessageW
local PostQuitMessage
local RegisterClassExW
local SetTimer
local SetWindowLongPtrW
local SetWindowPos
local SetWindowTextW
local ShowWindow
local TranslateMessage
local UnregisterClassW
local UpdateWindow
-- Binding function
local function BindWin32Base (Library)
  RECT = libffi.newstructure("RECT",
    libffi.sint32, "left",
    libffi.sint32, "top",
    libffi.sint32, "right",
    libffi.sint32, "bottom"
  )
  MONITORINFO = libffi.newstructure("MONITORINFO",
    libffi.uint32, "cbSize",
    RECT, "rcMonitor",
    RECT, "rcWork",
    libffi.uint32, "dwFlags"
  )
  WNDCLASSEX = libffi.newstructure("WNDCLASSEX",
    libffi.uint32, "cbSize",
    libffi.uint32, "style",
    libffi.pointer, "lpfnWndProc",
    libffi.sint32, "cbClsExtra",
    libffi.sint32, "cbWndExtra",
    libffi.pointer, "hInstance",
    libffi.pointer, "hIcon",
    libffi.pointer, "hCursor",
    libffi.pointer, "hbrBackground",
    libffi.cstring, "lpszMenuName",
    libffi.cstring, "lpszClassName",
    libffi.pointer, "hIconSm"
  )
  MSG = libffi.newstructure("MSG",
    libffi.pointer, "hwnd",
    libffi.uint32, "message",
    libffi.uint64, "wParam",
    libffi.sint64, "lParam",
    libffi.uint32, "time",
    libffi.sint32, "pt_x",
    libffi.sint32, "pt_y",
    libffi.uint32, "lPrivate"
  )
  PAINTSTRUCT = libffi.newstructure("PAINTSTRUCT",
    libffi.pointer, "hdc",
    libffi.sint32, "fErase",
    RECT, "rcPaint",
    libffi.sint32, "fRestore",
    libffi.sint32, "fIncUpdate",
    libffi.sint64, "reserved01",
    libffi.sint64, "reserved02",
    libffi.sint64, "reserved03",
    libffi.sint64, "reserved04"
  )
  BeginPaint = Library:bind(libffi.pointer, "BeginPaint", libffi.pointer, libffi.pointer)
  CoTaskMemFree = Library:bind(libffi.void, "CoTaskMemFree", libffi.pointer)
  CreateWindowExW = Library:bind(libffi.pointer, "CreateWindowExW", libffi.uint32, libffi.pointer, libffi.pointer, libffi.uint32, libffi.sint32, libffi.sint32, libffi.sint32, libffi.sint32, libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer)
  DefWindowProcW = Library:bind(libffi.sint64, "DefWindowProcW", libffi.pointer, libffi.uint32, libffi.uint64, libffi.sint64)
  DestroyWindow = Library:bind(libffi.sint32, "DestroyWindow", libffi.pointer)
  DispatchMessageW = Library:bind(libffi.sint64, "DispatchMessageW", libffi.pointer)
  DrawTextW = Library:bind(libffi.sint32, "DrawTextW", libffi.pointer, libffi.pointer, libffi.sint32, libffi.pointer, libffi.uint32)
  EndPaint = Library:bind(libffi.sint32, "EndPaint", libffi.pointer, libffi.pointer)
  GetClientRect = Library:bind(libffi.sint32, "GetClientRect", libffi.pointer, libffi.pointer)
  GetMessageW = Library:bind(libffi.sint32, "GetMessageW", libffi.pointer, libffi.pointer, libffi.uint32, libffi.uint32)
  GetModuleHandleA = Library:bind(libffi.pointer, "GetModuleHandleA", libffi.pointer)
  GetMonitorInfoW = Library:bind(libffi.sint32, "GetMonitorInfoW", libffi.pointer, libffi.pointer)
  GetWindowLongPtrW = Library:bind(libffi.sint64, "GetWindowLongPtrW", libffi.pointer, libffi.sint32)
  GetWindowRect = Library:bind(libffi.sint32, "GetWindowRect", libffi.pointer, libffi.pointer)
  KillTimer = Library:bind(libffi.sint32, "KillTimer", libffi.pointer, libffi.uint64)
  LoadCursorA = Library:bind(libffi.pointer, "LoadCursorA", libffi.pointer, libffi.pointer)
  LoadIconA = Library:bind(libffi.pointer, "LoadIconA", libffi.pointer, libffi.pointer)
  MonitorFromWindow = Library:bind(libffi.pointer, "MonitorFromWindow", libffi.pointer, libffi.uint32)
  PostMessageW = Library:bind(libffi.sint32, "PostMessageW", libffi.pointer, libffi.uint32, libffi.uint64, libffi.sint64)
  PostQuitMessage = Library:bind(libffi.void, "PostQuitMessage", libffi.sint32)
  RegisterClassExW = Library:bind(libffi.uint16, "RegisterClassExW", libffi.pointer)
  SetTimer = Library:bind(libffi.uint64, "SetTimer", libffi.pointer, libffi.uint64, libffi.uint32, libffi.pointer)
  SetWindowLongPtrW = Library:bind(libffi.sint64, "SetWindowLongPtrW", libffi.pointer, libffi.sint32, libffi.sint64)
  SetWindowPos = Library:bind(libffi.sint32, "SetWindowPos", libffi.pointer, libffi.pointer, libffi.sint32, libffi.sint32, libffi.sint32, libffi.sint32, libffi.uint32)
  SetWindowTextW = Library:bind(libffi.sint32, "SetWindowTextW", libffi.pointer, libffi.pointer)
  ShowWindow = Library:bind(libffi.sint32, "ShowWindow", libffi.pointer, libffi.sint32)
  TranslateMessage = Library:bind(libffi.sint32, "TranslateMessage", libffi.pointer)
  UnregisterClassW = Library:bind(libffi.sint32, "UnregisterClassW", libffi.pointer, libffi.pointer)
  UpdateWindow = Library:bind(libffi.sint32, "UpdateWindow", libffi.pointer)
end
-- @END

--------------------------------------------------------------------------------
-- CUSTOM WIN32 MESSAGES                                                      --
--------------------------------------------------------------------------------

local WM_POLL_TIMER_ID    = 1
local WM_APP_FLUSH_EVENTS = (0x8000 + 1)

--------------------------------------------------------------------------------
-- WIN32 BINDING (user32 + kernel32 + ole32)                                  --
--------------------------------------------------------------------------------

local function BindHostWin32 ()
  local Success
  local ErrorString
  local NewLib = libffi.loadlib("user32.dll")
  if NewLib then
    NewLib:addlibrary("kernel32.dll")
    NewLib:addlibrary("ole32.dll")
    BindWin32Base(NewLib)
  else
    ErrorString = "The code execution cannot proceed because user32.dll was not found."
  end
  -- Evaluate success
  local Success = (ErrorString == nil)
  -- Return value
  return Success, ErrorString
end

--------------------------------------------------------------------------------
-- GLOBAL VARIABLES                                                           --
--------------------------------------------------------------------------------

-- Window management
local ShellByHwnd = {}
local WindowCount = 0
local HInstance

-- By design, the user data directory is shared by all the Webview (panes)
local UserDataDirUtf8

-- The structure types RECT, MONITORINFO and PAINTSTRUCT are not defined yet, so
-- we can't call newinstance(Type). They will be allocated later by
-- AllocateGlobalObjects and reused multiple times
local TempRect
local TempRectPointer
local MonitorInfo
local MonitorInfoPointer
local PaintStructInstance
local PaintStructPointer

--------------------------------------------------------------------------------
-- STATIC STRINGS                                                             --
--------------------------------------------------------------------------------

local LoadingUtf16       = utf8to16("Loading...")
local LoadingTextPointer = stringpointer(LoadingUtf16)
local ClassNameUtf16     = utf8to16("ComExeAgentWebViewClass")
local ClassNamePointer   = stringpointer(ClassNameUtf16)

-- Prevent from garbage-collection, ensure pointers remain valid
luaref(LoadingUtf16)
luaref(ClassNameUtf16)

-- WebView windowing modes
local MODE_MULTIPLE = "multiple" -- 1 window = multiple panes, manual
local MODE_SINGLE   = "single"   -- 1 window = 1 pane, some automatic behavior

--------------------------------------------------------------------------------
-- PRIVATE FUNCTIONS                                                          --
--------------------------------------------------------------------------------

local function AllocateGlobalObjects ()
  -- Make sure the function is called after BindHostWin32
  assert(RECT)
  assert(MONITORINFO)
  assert(PAINTSTRUCT)
  -- Allocate globals
  TempRect            = newinstance(RECT)
  TempRectPointer     = TempRect:getpointer()
  MonitorInfo         = newinstance(MONITORINFO)
  MonitorInfoPointer  = MonitorInfo:getpointer()
  PaintStructInstance = newinstance(PAINTSTRUCT)
  PaintStructPointer  = PaintStructInstance:getpointer()
  -- Initialize
  MonitorInfo:set("cbSize", sizeof(MONITORINFO))
  -- Prevent runtime from releasing (only the pointer is used by WM_PAINT,
  -- PaintStructInstance is not referenced)
  luaref(PaintStructInstance)
  -- Return value
  return true
end

local function RectValues (Rect)
  local Left   = Rect:get("left")
  local Top    = Rect:get("top")
  local Right  = Rect:get("right")
  local Bottom = Rect:get("bottom")
  return Left, Top, (Right - Left), (Bottom - Top)
end

local function GetWindowClientSize (Window)
  local Width  = 0
  local Height = 0
  if (Window ~= NULL) then
    -- Retrive the client area
    GetClientRect(Window, TempRectPointer)
    -- Compute the width/height
    local Left, Top, ClientWidth, ClientHeight = RectValues(TempRect)
    Width  = ClientWidth
    Height = ClientHeight
  end
  return Width, Height
end

local function RemovePane (Shell, Pane)
  -- Retrieve data
  local Panes = Shell.Panes
  -- Remove the reference
  if Panes[Pane] then
    Panes[Pane] = nil
    Shell.PaneCount = (Shell.PaneCount - 1)
  end
end

local function ShellIsLoading (Shell)
  -- Retrieve data
  local Panes = Shell.Panes
  -- Search for the first created WebView object
  local Loading     = true
  local CurrentPane = next(Panes)
  while Loading and (CurrentPane ~= nil) do
    if (CurrentPane.WebViewObject ~= NULL) then
      Loading = false
    else
      CurrentPane = next(Panes, CurrentPane)
    end
  end
  -- Return value
  return Loading
end

--------------------------------------------------------------------------------
-- HOST INTERFACE                                                             --
--------------------------------------------------------------------------------

-- Special functions called by webview2-core. In this design, webview2-core has
-- access to Win32 COM API and the WebView API. But webview2-core don't have
-- access to other win32 functions (win32-base.h).
--
-- So to avoid duplicate import in multiple places, those functions below are
-- existing to allow webview2-core to call a handful of Win32 functions.

local function HOST_RequestFlush (Pane)
  local ParentWindow = Pane.ParentWindow
  if ParentWindow then
    PostMessageW(ParentWindow:gethwnd(), WM_APP_FLUSH_EVENTS, 0, 0)
  end
end

local function HOST_FreeString (Pointer)
  CoTaskMemFree(Pointer)
end

local function HOST_DestroyPane (Pane)
  CoreDestroyPane(Pane)
  RemovePane(Pane.ParentWindow, Pane)
end

local HOST_INTERFACE = {
  RequestFlush = HOST_RequestFlush,
  FreeString   = HOST_FreeString,
  DestroyPane  = HOST_DestroyPane,
}

--------------------------------------------------------------------------------
-- MAIN WINDOW PROCEDURE                                                      --
--------------------------------------------------------------------------------

-- WindowProcedure(hwnd, uMsg, wParam, lParam)
local function WindowProcedure (Window, Message, WParam, LParam)
  local Shell = ShellByHwnd[Window]
  local Result
  if (not Shell) then
    Result = DefWindowProcW(Window, Message, WParam, LParam)
  elseif (Message == WM_SIZE) then
    -- Width and height are the low and high words of LParam
    local Width  = (LParam & 0xFFFF)
    local Height = ((LParam >> 16) & 0xFFFF)
    Shell.OnSize(Shell, Width, Height)
    Result = 0
  elseif (Message == WM_PAINT) then
    if ShellIsLoading(Shell) then
      local Hdc   = BeginPaint(Window, PaintStructPointer)
      local Flags = (DT_CENTER | DT_VCENTER | DT_SINGLELINE)
      GetClientRect(Window, TempRectPointer)
      DrawTextW(Hdc, LoadingTextPointer, -1, TempRectPointer, Flags)
      EndPaint(Window, PaintStructPointer)
      Result = 0
    else
      Result = DefWindowProcW(Window, Message, WParam, LParam)
    end
  elseif (Message == WM_TIMER) then
    runonce()
    Result = 0
  elseif (Message == WM_APP_FLUSH_EVENTS) then
    for CurrentPane in pairs(Shell.Panes) do
      CoreFlushPane(CurrentPane)
    end
    Result = 0
  elseif (Message == WM_CLOSE) then
    KillTimer(Window, WM_POLL_TIMER_ID)
    -- Store reference
    local Panes = Shell.Panes
    -- Remove the references
    Shell.Panes     = {}
    Shell.PaneCount = 0
    -- Destroy the panes
    for CurrentPane in pairs(Panes) do
      CoreDestroyPane(CurrentPane)
    end
    DestroyWindow(Window)
    Shell.Window = NULL
    ShellByHwnd[Window] = nil
    Result = 0
  elseif (Message == WM_DESTROY) then
    WindowCount = (WindowCount - 1)
    if (WindowCount == 0) then
      PostQuitMessage(EXIT_SUCCESS)
    end
    Result = 0
  else
    Result = DefWindowProcW(Window, Message, WParam, LParam)
  end
  return Result
end

-- Window procedure closure (created once, prevent GC)
local WindowProcClosure = exportcallback(WindowProcedure, sint64, pointer, uint32, uint64, sint64)
local WindowProcPointer = WindowProcClosure:getpointer()

luaref(WindowProcClosure) -- prevent runtime from releasing

--------------------------------------------------------------------------------
-- WINDOW CLASS (registered once)                                             --
--------------------------------------------------------------------------------

local function RegisterWindowClass ()
  -- Retrieve HInstance
  HInstance = GetModuleHandleA(NULL)
  -- Create the cursor
  local IconResId          = newpointer(0, 2)
  local CursorResourceId   = newpointer(0, IDC_ARROW)
  local WindowColorBrushId = newpointer(0, (COLOR_WINDOW + 1))
  local HIcon              = LoadIconA(HInstance, IconResId)
  if (HIcon == NULL) then
    local DefaultIconId = newpointer(0, IDI_APPLICATION)
    HIcon = LoadIconA(NULL, DefaultIconId)
  end
  local HCursor = LoadCursorA(NULL, CursorResourceId)
  -- Create the window class
  local WndClassSize = sizeof(WNDCLASSEX)
  local WndClass     = newinstance(WNDCLASSEX)
  WndClass:set("cbSize",        WndClassSize)
  WndClass:set("style",         (CS_HREDRAW | CS_VREDRAW))
  WndClass:set("lpfnWndProc",   WindowProcPointer)
  WndClass:set("cbClsExtra",    0)
  WndClass:set("cbWndExtra",    0)
  WndClass:set("hInstance",     HInstance)
  WndClass:set("hIcon",         HIcon)
  WndClass:set("hCursor",       HCursor)
  WndClass:set("hbrBackground", WindowColorBrushId)
  WndClass:set("lpszMenuName",  nil)
  WndClass:set("lpszClassName", ClassNameUtf16)
  WndClass:set("hIconSm",       HIcon)
  -- Register the class
  local Success
  local ErrorString
  local ClassAtom = RegisterClassExW(WndClass:getpointer())
  if (ClassAtom ~= 0) then
    Success = true
  else
    Success     = false
    ErrorString = "Failed to register window class"
  end
  -- Return value
  return Success, ErrorString
end

local function Cleanup ()
  if (ClassNamePointer ~= NULL) then
    UnregisterClassW(ClassNamePointer, HInstance)
    ClassNamePointer = NULL
  end
end

--------------------------------------------------------------------------------
-- WIN32 INIT                                                                 --
--------------------------------------------------------------------------------

local function CreateNativeWindow ()
  -- Default title
  local TitleUtf16   = utf8to16("WebView2")
  local TitlePointer = stringpointer(TitleUtf16)
  -- Compute style
  local Style = (WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN | WS_CLIPSIBLINGS)
  -- Create the window (we provide UTF-16 ClassNamePointer directly to avoid
  -- issues)
  local HWND = CreateWindowExW(
    0,                -- dwExStyle
    ClassNamePointer, -- lpClassName
    TitlePointer,     -- lpWindowName
    Style,            -- dwStyle
    CW_USEDEFAULT,    -- X
    CW_USEDEFAULT,    -- Y
    900,              -- nWidth
    640,              -- nHeight
    nil,              -- hWndParent
    nil,              -- hMenu
    HInstance,        -- hInstance
    nil)              -- lpParam
  -- Register the window, the window stays hidden until show() is called
  if (HWND ~= NULL) then
    WindowCount = (WindowCount + 1)
    SetTimer(HWND, WM_POLL_TIMER_ID, 20, NULL)
  end
  -- Return value
  return HWND
end

--------------------------------------------------------------------------------
-- WEBVIEW API                                                                --
--------------------------------------------------------------------------------

local function SetWindowTitle (Shell, Title)
  local Window = Shell.Window
  if (Window ~= NULL) then
    -- Convert the string
    local TitleUtf16   = utf8to16(Title)
    local TitlePointer = stringpointer(TitleUtf16)
    -- Note that SetWindowTextW will copy the string on its own buffer
    SetWindowTextW(Window, TitlePointer)
  end
end

local function PaneTitleChanged (Pane, Title)
  local ParentWindow = Pane.ParentWindow
  if ParentWindow and (ParentWindow.MainPane == Pane) then
    SetWindowTitle(ParentWindow, Title)
  end
end

local function PaneFullScreenChanged (Pane, IsFullScreen)
  local ParentWindow = Pane.ParentWindow
  if ParentWindow and (ParentWindow.MainPane == Pane) then
    ParentWindow:setfullscreen(IsFullScreen)
  end
end

local function SHELL_MethodShow (Shell)
  local Window = Shell.Window
  if (Window ~= NULL) then
    ShowWindow(Window, SW_SHOWDEFAULT)
    UpdateWindow(Window) -- Process WM_PAINT
  end
end

local function GetScreenRect (Shell)
  -- Retrieve the monitor that holds the window
  local Monitor = MonitorFromWindow(Shell.Window, MONITOR_DEFAULTTONEAREST)
  -- Retrieve monitor information
  GetMonitorInfoW(Monitor, MonitorInfoPointer)
  local MonitorRect = MonitorInfo:get("rcMonitor")
  -- Extract rectangle values to Lua
  local Left, Top, Width, Height = RectValues(MonitorRect)
  return Left, Top, Width, Height
end

local function EnterFullscreen (Shell)
  -- Retrieve data
  local Window = Shell.Window
  -- Collect current bounds
  GetWindowRect(Window, TempRectPointer)
  local WindowX, WindowY, WindowWidth, WindowHeight = RectValues(TempRect)
  local ScreenX, ScreenY, ScreenWidth, ScreenHeight = GetScreenRect(Shell)
  -- Save the state
  Shell.FullscreenState = {
    Style        = GetWindowLongPtrW(Window, GWL_STYLE),
    WindowX      = WindowX,
    WindowY      = WindowY,
    WindowWidth  = WindowWidth,
    WindowHeight = WindowHeight,
  }
  -- Apply the borderless style
  SetWindowLongPtrW(Window, GWL_STYLE, (WS_POPUP | WS_VISIBLE))
  -- Set fullscreen
  SetWindowPos(Window,
               NULL,
               ScreenX,
               ScreenY,
               ScreenWidth,
               ScreenHeight,
               (SWP_FRAMECHANGED | SWP_NOZORDER | SWP_NOACTIVATE))
end

local function LeaveFullscreen (Shell)
  -- Retrieve data
  local Window          = Shell.Window
  local FullscreenState = Shell.FullscreenState
  -- Restore the saved style
  SetWindowLongPtrW(Window, GWL_STYLE, FullscreenState.Style)
  -- Restore the window location
  SetWindowPos(Window,
               NULL,
               FullscreenState.WindowX,
               FullscreenState.WindowY,
               FullscreenState.WindowWidth,
               FullscreenState.WindowHeight,
               (SWP_FRAMECHANGED | SWP_NOZORDER | SWP_NOACTIVATE))
  -- Clear fullscreen state
  Shell.FullscreenState = nil
end

local function SHELL_MethodSetFullscreen (Shell, Enabled)
  local Window = Shell.Window
  if (Window ~= NULL) then
    local IsFullscreen        = (Shell.FullscreenState ~= nil)
    local FullscreenRequested = Enabled
    if (not IsFullscreen) and FullscreenRequested then
      EnterFullscreen(Shell)
    elseif IsFullscreen and (not FullscreenRequested) then
      LeaveFullscreen(Shell)
    end
  end
end

local function SHELL_MethodIsFullscreen (Shell)
  return (Shell.FullscreenState ~= nil)
end

local function SHELL_MethodGetClientSize (Shell)
  return GetWindowClientSize(Shell.Window)
end

local function SHELL_MethodOnSize (Shell, Callback)
  Shell.OnSize = Callback
end

local function SHELL_MethodAddPane (Shell, Content, OnMessage, UserData)
  -- Retrieve data
  local Window = Shell.Window
  -- Validate inputs
  assert((Window ~= NULL), "shell is closed")
  -- The new pane is location 0x0 size 0x0, need to call setbounds
  local NewPane = CoreCreatePane(Shell, Window, Content, OnMessage, UserData, UserDataDirUtf8)
  -- Save the pane reference
  Shell.Panes[NewPane] = true
  Shell.PaneCount      = (Shell.PaneCount + 1)
  -- The first pane is the main pane: DOM document.title will be mirrored
  if (not Shell.MainPane) then
    Shell.MainPane = NewPane
  end
  -- Register the callbacks
  NewPane.TitleChanged      = PaneTitleChanged
  NewPane.FullScreenChanged = PaneFullScreenChanged
  -- Return value
  return NewPane
end

local function SHELL_MethodSetMainPane (Shell, Pane)
  -- Validate inputs
  assert(Pane, "pane is required")
  assert(Shell.Panes[Pane], "pane does not belong to this window")
  -- The main pane provides the window title
  Shell.MainPane = Pane
end

local function SHELL_MethodRemovePane (Shell, Pane)
  -- Destroy and remove the pane
  CoreDestroyPane(Pane)
  RemovePane(Shell, Pane)
  -- The main pane is removed, need to be reset with SHELL_MethodSetMainPane
  if (Shell.MainPane == Pane) then
    Shell.MainPane = nil
  end
  -- Automatic window closure for MODE_SINGLE
  if (Shell.PaneCount == 0) and (Shell.Mode == MODE_SINGLE) then
    Shell:close()
  end
end

local function SHELL_GetHwnd (Shell)
  return Shell.Window
end

local function SHELL_MethodClose (Shell)
  local Window = Shell.Window
  if (Window ~= NULL) then
    PostMessageW(Window, WM_CLOSE, 0, 0)
  end
end

local SHELL_Metatable = {
  -- METATABLE_UserDefinedMethods
  __index = {
    show          = SHELL_MethodShow,
    setfullscreen = SHELL_MethodSetFullscreen,
    isfullscreen  = SHELL_MethodIsFullscreen,
    getclientsize = SHELL_MethodGetClientSize,
    onsize        = SHELL_MethodOnSize,
    addpane       = SHELL_MethodAddPane,
    setmainpane   = SHELL_MethodSetMainPane,
    removepane    = SHELL_MethodRemovePane,
    gethwnd       = SHELL_GetHwnd,
    close         = SHELL_MethodClose,
  }
}

local function SHELL_NewEmpty ()
  -- Create a window without any pane
  local Window = CreateNativeWindow()
  assert((Window ~= NULL), "shell window creation failed, webview.init() must be called first")
  local NewShell = {
    Window    = Window,
    Panes     = {},
    PaneCount = 0,
    OnSize    = noop,
    Mode      = MODE_MULTIPLE,
  }
  -- Register the window for global WindowProcedure
  ShellByHwnd[Window] = NewShell
  -- Attach metatable
  setmetatable(NewShell, SHELL_Metatable)
  -- Return value
  return NewShell
end

--------------------------------------------------------------------------------
-- WIN32 MESSAGE LOOP                                                         --
--------------------------------------------------------------------------------

local function RunLoop ()
  -- Standard loop with GetMessageW (blocking in the kernel)
  local Continue    = true
  local ReturnValue = EXIT_SUCCESS
  local Msg         = newinstance(MSG)
  local MsgPointer  = Msg:getpointer()
  while Continue do
    local GetResult = GetMessageW(MsgPointer, NULL, 0, 0)
    if (GetResult == 0) then
      ReturnValue = Msg:get("wParam")
      Continue    = false
    elseif (GetResult == -1) then
      ReturnValue = 1 -- (not EXIT_SUCCESS)
      Continue    = false
    else
      TranslateMessage(MsgPointer)
      DispatchMessageW(MsgPointer)
    end
  end
  -- Return value
  return ReturnValue
end

--------------------------------------------------------------------------------
-- CONVENIENT SINGLE_MODE                                                     --
--------------------------------------------------------------------------------

local function SHELL_NewPage (Content, OnMessage, UserData)
  -- Validate inputs
  assert((type(Content)   == "string"),   "content is required")
  assert((type(OnMessage) == "function"), "onmessage handler is required")
  -- Create the window and its pane
  local NewShell = SHELL_NewEmpty()
  local Pane     = NewShell:addpane(Content, OnMessage, UserData)
  -- Keep the pane on the client area
  local function Layout ()
    local Width, Height = NewShell:getclientsize()
    Pane:setbounds(0, 0, Width, Height)
  end
  NewShell:onsize(Layout)
  Layout()
  -- Set the mode
  NewShell.Mode = MODE_SINGLE
  -- Return value
  return NewShell
end

-- Public constructors: MODE_MULTIPLE or MODE_SINGLE
local function SHELL_New (Content, OnMessage, UserData)
  local NewShell
  if Content then
    NewShell = SHELL_NewPage(Content, OnMessage, UserData)
  else
    NewShell = SHELL_NewEmpty()
  end
  return NewShell
end

--------------------------------------------------------------------------------
-- PUBLIC API                                                                 --
--------------------------------------------------------------------------------

local function Initialize (UserDataDir)
  -- Set global variable
  UserDataDirUtf8 = UserDataDir
  -- Initialize the elements
  local Success, ErrorString = BindHostWin32()
  if Success then
    Success, ErrorString = CoreInit(HOST_INTERFACE)
  end
  if Success then
    Success, ErrorString = AllocateGlobalObjects()
  end
  if Success then
    Success, ErrorString = RegisterWindowClass()
  end
  -- Return value
  return Success, ErrorString
end

local PUBLIC_API = {
  init    = Initialize,
  new     = SHELL_New,
  runloop = RunLoop,
  cleanup = Cleanup,
}

return PUBLIC_API
