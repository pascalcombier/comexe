--------------------------------------------------------------------------------
-- INFO                                                                       --
--------------------------------------------------------------------------------

-- Test cases are just Lua files with the name prefixed by "test-" present in
-- the directory tests:
--
-- This file will iterate over all the files recursively and will spawn a new
-- process similar to "cd tests\function\dir && lua55ce test-function.lua"
--
-- The process return code 0 means success. This file will simply count the all
-- the testfiles and how many process returned 0.
--
-- os.execute and io.open does not work with UTF-8 pathnames, so we use
-- com.runtime functions and luv.
-- 

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local Pathname  = require("com.pathname")
local Runtime   = require("com.runtime")
local Stopwatch = require("com.test.stopwatch")
local uv        = require("luv")

local format           = string.format
local newpathname      = Pathname.newpathname
local append           = Runtime.append
local getparam         = Runtime.getparam
local contains         = Runtime.contains
local hasprefix        = Runtime.hasprefix
local splitcommandline = Runtime.splitcommandline
local listfiles        = Runtime.listfiles

local OS      = getparam("OS")
local LuaExe  = getparam("LUA-EXE")
local RootDir = getparam("ROOT-DIR")
local FAST    = (arg[1] == "--fast")

--------------------------------------------------------------------------------
-- REWORKED FROM RUNTIME_ExecuteCommand                                       --
--------------------------------------------------------------------------------

local new_pipe   = uv.new_pipe
local read_start = uv.read_start
local run        = uv.run
local spawn      = uv.spawn

-- Evolved from runtime\comexe\usr\share\lua\5.5\com\runtime.lua
-- Differences:
-- output to stdout/stderr instead of collecting the output into table
-- No stdin support
local function ExecuteCommandVariant (Executable, CommandLine, UserOptions)
  -- Split EXE and PARAMS for livuv.spawn
  local Arguments, ErrorString = splitcommandline(CommandLine)
  assert(Arguments, ErrorString)
  -- Local data
  local stdout = new_pipe()
  local stderr = new_pipe()
  local ExitCode
  local ExitReason
  local StandardInputOutput = {  nil, stdout, stderr }
  local Options = {
    args     = Arguments,
    verbatim = false,
    stdio    = StandardInputOutput,
    detached = false,
  }
  if UserOptions then
    for Key, Value in pairs(UserOptions) do
      Options[Key] = Value
    end
  end
  -- local callbacks
  local function OnProcessExit (Code, Signal)
    ExitCode   = Code
    ExitReason = Signal
  end
  local function ReadStdoutCallback (Error, DataChunk)
    if DataChunk then
      io.stdout:write(DataChunk)
      io.stdout:flush()
    end
  end
  local function ReadStderrCallback (Error, DataChunk)
    if DataChunk then
      io.stderr:write(DataChunk)
      io.stderr:flush()
    end
  end
  -- Enqueue request to spawn process
  local Handle, PID = spawn(Executable, Options, OnProcessExit)
  read_start(stdout, ReadStdoutCallback)
  read_start(stderr, ReadStderrCallback)
  -- Run event loop
  run()
  -- Return values
  return ExitCode, ExitReason
end

--------------------------------------------------------------------------------
-- TEST RUNNER                                                                --
--------------------------------------------------------------------------------

local function ProcessTest (Pathname)
  local DirName  = Pathname:getdirectory()
  local TestName = Pathname:getname()
  local Command  = format([[%s]], TestName)
  local Options  = { cwd = DirName }
  local ExitCode, ExitReason = ExecuteCommandVariant(LuaExe, Command, Options)
  -- Return value
  return (ExitCode == 0), Command
end

local function ShouldSkipTest (Pathname)
  local Skip
  if (OS == "linux") then
    Skip = contains(Pathname, "win32")
  elseif (OS == "windows") then
    Skip = contains(Pathname, "linux")
  else
    Skip = false
  end
  return Skip
end

local function FindAndExecuteTestFiles ()
  -- local data
  local TestResults = {}
  local TestTimer   = Stopwatch.new()
  -- Find callback
  local function FindAndExecute (FullPath, Filetype)
    if (Filetype == "file") then
      local Pathname = newpathname(FullPath)
      local Name, Basename, Extension = Pathname:getname()
      -- Check if file is a test
      if hasprefix(Name, "test-") and (Extension == "lua")
        and (not ShouldSkipTest(FullPath))
      then
        if (FAST and contains(Name, "-perf")) then
          append(TestResults, {
            Skipped     = true,
            Line        = FullPath,
            ElapsedTime = 0,
          })
          print("SKIPPED", FullPath)
        else
          print("PROCESS", FullPath)
          TestTimer:start()
          local Success, Command = ProcessTest(Pathname)
          TestTimer:stop()
          local ElapsedTime = TestTimer:elapsed()
          TestTimer:reset()
          -- Result
          local NewTestResult = {
            Passed      = Success,
            Line        = FullPath,
            Command     = Command,
            ElapsedTime = ElapsedTime,
          }
          append(TestResults, NewTestResult)
          if Success then
            print("PASSED", FullPath)
          else
            print("FAILED", FullPath)
          end
        end
      end
    end
  end
  -- Start the find command
  listfiles(RootDir, FindAndExecute)
  -- Return result
  return TestResults
end

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

local Results        = FindAndExecuteTestFiles()
local Success        = 0
local Skipped        = 0
local Count          = 0
local ElapsedTimeSec = 0

print("== NON-REGRESSION SUMMARY ==")
for Index, Result in ipairs(Results) do
  ElapsedTimeSec = (ElapsedTimeSec + Result.ElapsedTime)
  if Result.Skipped then
    print(format("SKIPPED %s", Result.Line))
    Skipped = (Skipped + 1)
  elseif Result.Passed then
    print(format("PASSED %8.4fs %s", Result.ElapsedTime, Result.Command))
    Success = (Success + 1)
  else
    print(format("FAILED %8.4fs %s", Result.ElapsedTime, Result.Line))
  end
  Count = (Count + 1)
end

print(format("%d/%d PASS (%8.4f seconds)", Success, Count, ElapsedTimeSec))

print("== STARTUP MEASUREMENT ==")

local StartupFile = newpathname(RootDir, "measure-startup-time.lua")

local StartupSuccess, StartupCommand = ProcessTest(StartupFile)
assert(StartupSuccess)

if ((Success + Skipped) < Count) then
  os.exit(1)
else
  os.exit(0)
end
