--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Small TUI example using luv (libuv)
-- lua55ce tests/examples/tui/example-tui.lua
--
-- Keys:
--   Up/Down and Enter
--   q or Ctrl-C quits
--
-- https://github.com/luvit/luv/blob/master/docs/docs.md

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local uv = require("luv")

local format = string.format
local max    = math.max
local min    = math.min

--------------------------------------------------------------------------------
-- CONSTANTS                                                                  --
--------------------------------------------------------------------------------

-- uv.new_tty(STDIN, readable:true) for read keys and raw mode
local STDIN = 0

-- uv.new_tty(STDOUT, readable:false) for window size and output setup
--   Linux: get_winsize works from STDIN or STDOUT
-- Windows: get_winsize can only work from STDOUT
-- For portability, always use get_winsize from STDOUT
local STDOUT = 1

-- Output escape sequences
local ESC        = "\x1b"
local ALT_ON     = format("%s[?1049h%s[?25l", ESC, ESC)
local ALT_OFF    = format("%s[?25h%s[?1049l", ESC, ESC)
local BACKGROUND = format("%s[48;2;0;0;170m%s[38;2;230;230;230m", ESC, ESC)
local HIGHLIGHT  = format("%s[48;2;170;170;170m%s[38;2;0;0;170m", ESC, ESC)
local RESET      = format("%s[0m", ESC)
local CLEAR      = format("%s[2J%s[H", ESC, ESC)

-- Raw byte values for parsing inputs
local ESCAPE     = ESC:byte()
local CONTROL_C  = 3
local QUIT       = string.byte("q")
local ENTER      = string.byte("\r")
local CSI        = string.byte("[")
local UP         = string.byte("A")
local DOWN       = string.byte("B")

local MENU_ITEMS = {
  "Menu item 1",
  "Menu item 2",
  "Menu item 3",
  "Exit (q)",
}

-- Row positions
local MENU_START_ROW = 3
local COUNTDOWN_ROW  = (MENU_START_ROW + #MENU_ITEMS + 1)

-- Auto-exit timer
local TIMER_MS   = 100
local ELAPSED_MS = 5000

--------------------------------------------------------------------------------
-- GLOBAL VARIABLES                                                           --
--------------------------------------------------------------------------------

-- The TUI engine
local Stopped = false
local ErrorString
local InputTty
local OutputTty
local Width
local Height
local Timer

-- State for the example
local ElapsedMs    = 0
local SelectedItem = 1

--------------------------------------------------------------------------------
-- PRIVATE FUNCTIONS                                                          --
--------------------------------------------------------------------------------

local function SetTtyMode (ModeString)
  -- tty:set_mode returns 0 or raise an error
  return InputTty:set_mode(ModeString)
end

local function StopEventLoop ()
  if (not Stopped) then
    Stopped = true
    pcall(SetTtyMode, "normal")
    io.write(ALT_OFF)
    io.write(RESET)
    io.flush()
    Timer:stop()
    uv.close(Timer)
    uv.read_stop(InputTty)
    uv.close(InputTty)
    uv.close(OutputTty)
    uv.stop()
  end
end

-- |Text***********|
--  ^^^^^^^^^^^^^^^
-- Format the string between the borders
local function FitRow (Text, ScreenAvailWidth, FillCharacter)
  local AvailWidth   = max(0, (ScreenAvailWidth - 2))
  local StrippedText = Text:sub(1, AvailWidth)
  local Remaining    = (AvailWidth - #StrippedText)
  local FilledText   = string.rep(FillCharacter, Remaining)
  local RowText      = format("%s%s", StrippedText, FilledText)
  return RowText
end

-- Draw a complete row on the screen
local function DrawRow (Row, Text, Style)
  local BorderCharacter
  local FillCharacter
  if (Row == 1) or (Row == Height) then
    BorderCharacter = "+"
    FillCharacter   = "-"
  else
    BorderCharacter = "|"
    FillCharacter   = " "
  end
  local RowText = FitRow(Text, Width, FillCharacter)
  if (Style == BACKGROUND) then
    io.write(format("%s[%d;1H%s%s%s%s", ESC, Row, Style, BorderCharacter, RowText, BorderCharacter))
  else
    io.write(format("%s[%d;1H%s%s%s%s%s%s", ESC, Row, BACKGROUND, BorderCharacter, Style, RowText, BACKGROUND, BorderCharacter))
  end
end

local function RenderMenu ()
  -- Process menu items
  for Index = 1, #MENU_ITEMS do
    local Offset = (Index - 1)
    local Row    = (MENU_START_ROW + Offset)
    local Prefix
    local Style
    if (Index == SelectedItem) then
      Prefix = " > "
      Style  = HIGHLIGHT
    else
      Prefix = "   "
      Style  = BACKGROUND
    end
    -- Draw the row
    local Text = format("%s%s", Prefix, MENU_ITEMS[Index])
    DrawRow(Row, Text, Style)
  end
end

local function Render ()
  -- Retrieve window size
  local NewWidth, NewHeight = OutputTty:get_winsize()
  if (not NewWidth) then
    StopEventLoop()
    return
  end
  -- Evaluate state
  local Resized = ((NewWidth ~= Width) or (NewHeight ~= Height))
  -- Update values
  Width  = NewWidth
  Height = NewHeight
  -- Format strings
  local TitleContent   = format(" ComEXE TUI example (%dx%d) ", Width, Height)
  local CountDownValue = ((ELAPSED_MS - ElapsedMs) // 1000)
  local CountdownText  = format(" Program will exit in %ds...", CountDownValue)
  -- Fill the all screen + border at startup and resize
  io.write(BACKGROUND)
  if Resized then
    io.write(CLEAR)
    for Row = 2, Height do
      DrawRow(Row, "", BACKGROUND)
    end
  end
  -- Draw on the screen
  DrawRow(1, TitleContent, BACKGROUND)
  RenderMenu()
  DrawRow(COUNTDOWN_ROW, CountdownText, BACKGROUND)
  io.flush()
end

local function InputTtyReadCallback (Error, Data)
  -- Early stop
  if (Stopped) then
    return
  end
  -- Reset the auto-close timer
  ElapsedMs = 0
  -- Handle inputs
  if Error or (not Data) or (Data == "") then
    StopEventLoop()
  elseif (Data:byte(1) == QUIT) or (Data:byte(1) == CONTROL_C) then
    StopEventLoop()
  elseif (Data:byte(1) == ENTER) then
    if (SelectedItem == #MENU_ITEMS) then
      StopEventLoop()
    end
  elseif (Data:byte(1) == ESCAPE) and (Data:byte(2) == CSI) then
    local Key = Data:byte(3)
    if (Key == UP) then
      SelectedItem = max(1, (SelectedItem - 1))
    elseif (Key == DOWN) then
      SelectedItem = min(#MENU_ITEMS, (SelectedItem + 1))
    end
  end
  -- Prevent render after stop
  if (not Stopped) then
    Render()
  end
end

-- SIGWINCH is used for resize events on Linux but it's not working on
-- Windows. Polling the window size is simple and cross-platform.
local function TimerCallback ()
  if (not Stopped) then
    ElapsedMs = (ElapsedMs + TIMER_MS)
    if (ElapsedMs >= ELAPSED_MS) then
      StopEventLoop()
    else
      Render()
    end
  end
end

local function RunEventLoop ()
  -- Render immediately
  io.write(ALT_ON)
  Render()
  -- Render might fail and stop the loop
  if (not Stopped) then
    -- Schedule future rendering after and every TIMER_MS
    Timer:start(TIMER_MS, TIMER_MS, TimerCallback)
    -- Call blocking event loop
    uv.read_start(InputTty, InputTtyReadCallback)
    uv.run()
  end
end

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

-- Validate terminal state

if (uv.guess_handle(STDIN) ~= "tty") then
  error("stdin is not a TTY")
end

if (uv.guess_handle(STDOUT) ~= "tty") then
  error("stdout is not a TTY")
end

-- new_tty(Integer, readable:true/false)
--
-- The readable parameter is likely not that important on recent versions of
-- libuv, but luv still need that parameter.
--
-- > Changed in version 1.23.1:: the readable parameter is now unused and
-- > ignored. The correct value will now be auto-detected from the kernel.

InputTty, ErrorString = uv.new_tty(STDIN, true)
if (not InputTty) then
  error(format("cannot initialize stdin TTY: %s", ErrorString))
end

OutputTty, ErrorString = uv.new_tty(STDOUT, false)
if (not OutputTty) then
  error(format("cannot initialize stdout TTY: %s", ErrorString))
end

Timer = uv.new_timer()

local SetModeResult = SetTtyMode("raw_vt")
if (not SetModeResult) then
  error("cannot set terminal mode")
end

RunEventLoop()
