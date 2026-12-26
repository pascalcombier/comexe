--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Stopwatch: measure elapsed time
--
-- local Stopwatch = require("comexe.test.stopwatch")
-- local Timer     = Stopwatch.new()
-- Timer:start()
-- Work()
-- Timer:stop()
-- print(Timer:elapsed())
--

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local clock = os.clock

--------------------------------------------------------------------------------
-- STOPWATCH UTILITY                                                          --
--------------------------------------------------------------------------------

local function STOPWATCH_MethodStart (Stopwatch)
  if (not Stopwatch.Running) then
    Stopwatch.StartTime = clock()
    Stopwatch.Running   = true
  end
  return Stopwatch
end

local function STOPWATCH_MethodStop (Stopwatch)
  if Stopwatch.Running then
    Stopwatch.Seconds   = Stopwatch.Seconds + (clock() - Stopwatch.StartTime)
    Stopwatch.Running   = false
    Stopwatch.StartTime = false
  end
  return Stopwatch
end

local function STOPWATCH_MethodElapsed (Stopwatch)
  local ElapsedSeconds
  if Stopwatch.Running then
    ElapsedSeconds = Stopwatch.Seconds + (clock() - Stopwatch.StartTime)
  else
    ElapsedSeconds = Stopwatch.Seconds
  end
  return ElapsedSeconds
end

local function STOPWATCH_MethodReset (Stopwatch)
  Stopwatch.Seconds   = 0
  Stopwatch.Running   = false
  Stopwatch.StartTime = false
  STOPWATCH_MethodStart(Stopwatch)
end

local STOPWATCH_Metatable = {
  -- Custom methods
  __index = {
    start   = STOPWATCH_MethodStart,
    stop    = STOPWATCH_MethodStop,
    elapsed = STOPWATCH_MethodElapsed,
    reset   = STOPWATCH_MethodReset
  }
}

local function STOPWATCH_New ()
  -- Create a new object
  local NewStopwatch = {
    Seconds   = 0,
    Running   = false,
    StartTime = false
  }
  -- Attach methods
  setmetatable(NewStopwatch, STOPWATCH_Metatable)
  -- Return new stopwatch
  return NewStopwatch
end

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  new = STOPWATCH_New
}

return PUBLIC_API
