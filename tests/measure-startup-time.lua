--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local Runtime = require("comexe.runtime")

local format         = string.format
local sort           = table.sort
local getparam       = Runtime.getparam
local append         = Runtime.append
local executecommand = Runtime.executecommand
local getelapsedms   = Runtime.getelapsedms

--------------------------------------------------------------------------------
-- CONFIGURATION                                                              --
--------------------------------------------------------------------------------

local RUN_COUNT    = 50
local WARMUP_COUNT = 5

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

local Command = arg[1]

if ((Command ~= "--single") and (Command ~= nil)) then
  print(format("usage: %s [--single]", arg[0]))
  os.exit(1)
end

if (Command == "--single") then
  local Trivial = getelapsedms() -- just do something
else
  -- Retrieve data
  local LuaExe      = getparam("LUA-EXE")
  local ScriptPath  = arg[0]
  local CommandLine = format('"%s" "%s" --single', LuaExe, ScriptPath)
  -- Single pass
  local function MeasureStartupOnce ()
    -- Spawn child process and measure time
    local StartTimeMs = getelapsedms()
    local ExitCode, ExitReason, ResultStdout, ResultStderr = executecommand(CommandLine, nil, "string")
    local EndTimeMs = getelapsedms()
    -- Validate
    assert(ExitCode == 0)
    -- Evaluate result
    local DurationMs = (EndTimeMs - StartTimeMs)
    return DurationMs
  end
  -- Warm-up
  for Index = 1, WARMUP_COUNT do
    MeasureStartupOnce()
  end
  -- Run passes
  local Durations = {}
  for Index = 1, RUN_COUNT do
    local DurationMs = MeasureStartupOnce()
    append(Durations, DurationMs)
  end
  -- Collect min in Durations[1] and max in Durations[#Durations]
  sort(Durations)
  -- Evaluate the mean and median
  local Sum = 0
  for Index = 1, #Durations do
    local DurationMs = Durations[Index]
    Sum = (Sum + DurationMs)
  end
  local Mean   = (Sum / RUN_COUNT)
  local Median = Durations[((RUN_COUNT + 1) // 2)]
  print(format("runs=%d dur=%.0f min=%.0f mean=%.0f median=%.0f max=%.0f ms",
               RUN_COUNT, Sum, Durations[1], Mean, Median, Durations[RUN_COUNT]))
end
