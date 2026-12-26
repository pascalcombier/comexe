--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Non-regression test for runner.lua
-- Spawn lua55ce sha256/example-sha256.lua file.dat

--------------------------------------------------------------------------------
-- IMPORTS                                                                    --
--------------------------------------------------------------------------------

local Runtime = require("comexe.runtime")
local uv      = require("luv")

local format = string.format

--------------------------------------------------------------------------------
-- RUN THE EXAMPLES                                                           --
--------------------------------------------------------------------------------

local Interpreter = arg[-1]
local Script      = Runtime.getrelativepath("sha256/example-sha256.lua")
local DataFile    = Runtime.getrelativepath("file.dat")

local ExitCode
local ExitSignal

local function OnExit (Code, Signal)
  ExitCode   = Code
  ExitSignal = Signal
end

local SpawnOptions = {
  args  = { Script, DataFile },
  stdio = { 0, 1, 2 },
}

print(format("SPAWN %s %s", Script, DataFile))

local Process, SpawnErrorString = uv.spawn(Interpreter, SpawnOptions, OnExit)

if (not Process) then
  error(format("cannot start the example: %s", SpawnErrorString))
end

uv.run()

if (ExitCode ~= 0) then
  error(format("example failed: exit %q, signal %q", ExitCode, ExitSignal))
end
