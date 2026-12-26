--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Benchmark
-- MIT dkjson, shipped with the ComEXE runtime
-- MIT cJSON from Dave Gamble, compiled with libtcc

--------------------------------------------------------------------------------
-- IMPORTS                                                                    --
--------------------------------------------------------------------------------

local Tcc       = require("comexe.tcc")
local Stopwatch = require("comexe.test.stopwatch")
local DkJson    = require("dkjson")

local format = string.format
local min    = math.min
local max    = math.max

--------------------------------------------------------------------------------
-- GLOBAL VARIABLES                                                           --
--------------------------------------------------------------------------------

local TARGET_DURATION_S = 1.0
local MIN_ROUNDS        = 10
local MAX_ROUNDS        = 1000000
local WARMUP_PASSES     = 1

local Timer = Stopwatch.new()

--------------------------------------------------------------------------------
-- LOAD cJSON                                                                 --
--------------------------------------------------------------------------------

local CJSON_API = {
  "CjsonInit",
  "CjsonDecode",
  "CjsonEncode"
}

local Library = Tcc.loadresource({ "cJSON.c", "cjson-lua.c" }, CJSON_API)

-- Use mimalloc for cJSON allocations
Library.CjsonInit()

--------------------------------------------------------------------------------
-- PRIVATE FUNCTIONS                                                          --
--------------------------------------------------------------------------------

local function Clamp (Value, Minimum, Maximum)
  return max(Minimum, min(Maximum, Value))
end

local function Measure (Function, UserData, Rounds)
  Timer:reset()
  for Index = 1, Rounds do
    Function(UserData)
  end
  Timer:stop()
  return Timer:elapsed()
end

local function MeasureThroughput (Function, UserData, SizeInBytes)
  -- Find how many rounds make the measurement longer than 10 ms
  local Rounds          = 1
  local DurationSeconds = Measure(Function, UserData, Rounds)
  while (DurationSeconds < 0.01) and (Rounds < MAX_ROUNDS) do
    Rounds          = (Rounds * 10)
    DurationSeconds = Measure(Function, UserData, Rounds)
  end
  -- Evaluate rounds for 1 second benchmark duration
  local DurationPerCall = (DurationSeconds / Rounds)
  local TargetRounds    = Clamp((TARGET_DURATION_S // DurationPerCall), MIN_ROUNDS, MAX_ROUNDS)
  -- Measure benchmark
  local BenchmarkDurationSeconds = Measure(Function, UserData, TargetRounds)
  -- Compute MiB per seconds
  local MiB        = ((SizeInBytes * TargetRounds) / (1024 * 1024))
  local Throughput = (MiB / BenchmarkDurationSeconds)
  -- Return value
  return Throughput
end

local function Benchmark (Name, Function, UserData, SizeInBytes)
  -- Warm up passes
  for Index = 1, WARMUP_PASSES do
    MeasureThroughput(Function, UserData, SizeInBytes)
  end
  -- Final pass
  local Throughput = MeasureThroughput(Function, UserData, SizeInBytes)
  print(format("%12s %8.2f MiB/s", Name, Throughput))
end

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

local LuaEncode   = DkJson.encode
local LuaDecode   = DkJson.decode
local CjsonEncode = Library.CjsonEncode
local CjsonDecode = Library.CjsonDecode

-- TEST RESULT VALIDATION

local Count   = 1000
local Records = {}

for Index = 1, Count do
  Records[Index] = {
    id    = Index,
    name  = "item",
    value = (Index * 1.5),
    tags  = { "a", "b" },
  }
end

local Payload    = { items = Records }
local JsonString = DkJson.encode(Payload)
local LuaValue   = CjsonDecode(JsonString)

assert(type(LuaValue) == "table")
assert(#LuaValue.items == Count)
assert(LuaValue.items[1].id == 1)
assert(LuaValue.items[1].tags[1] == "a")
assert(LuaValue.items[1].tags[2] == "b")
assert(LuaValue.items[Count].id == Count)
assert(LuaValue.items[Count].tags[1] == "a")
assert(LuaValue.items[Count].tags[2] == "b")

local RoundTrip = CjsonDecode(CjsonEncode(LuaValue))
assert(RoundTrip.items[Count].name == "item")
assert(#RoundTrip.items == Count)

-- TEST PERFORMANCE 1

print("Lua vs TCC")
Benchmark("lua encode", LuaEncode,   Payload,    #JsonString)
Benchmark("tcc encode", CjsonEncode, Payload,    #JsonString)
Benchmark("lua decode", LuaDecode,   JsonString, #JsonString)
Benchmark("tcc decode", CjsonDecode, JsonString, #JsonString)

-- TEST PERFORMANCE 2

print("Lua+LPEG vs TCC")

local LpegJson = DkJson.use_lpeg()

local LpegEncode = LpegJson.encode
local LpegDecode = LpegJson.decode

Benchmark("lpeg encode", LpegEncode,  Payload,    #JsonString)
Benchmark("tcc encode",  CjsonEncode, Payload,    #JsonString)
Benchmark("lpeg decode", LpegDecode,  JsonString, #JsonString)
Benchmark("tcc decode",  CjsonDecode, JsonString, #JsonString)

Tcc.unload(Library)
