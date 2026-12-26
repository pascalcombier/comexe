--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Benchmark
-- MIT sha2.lua "standard" lib from Egor Skriptunoff
-- Public Domain sha256.c from Brad Conte, compiled with libtcc
-- Apache 2.0 mbedtls hashing, compiled AOT with GCC + optimizations

--------------------------------------------------------------------------------
-- IMPORTS                                                                    --
--------------------------------------------------------------------------------

local Runtime   = require("comexe.runtime")
local Mbedtls   = require("comexe.mbedtls")
local Tcc       = require("comexe.tcc")
local Stopwatch = require("comexe.test.stopwatch")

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
-- LOAD sha2.lua                                                              --
--------------------------------------------------------------------------------

-- sha2-patched.lua is same as sha2.lua but fixed for lua 5.5

local Sha2LuaContents = Runtime.loadresource("sha2-patched.lua")
assert(Sha2LuaContents, "missing sha2-patched.lua")

local Sha2Chunk = load(Sha2LuaContents, "@sha2-patched.lua")
assert(Sha2Chunk, "cannot compile sha2-patched.lua")

local LuaSha2 = Sha2Chunk()

--------------------------------------------------------------------------------
-- LOAD sha256-lua.c                                                          --
--------------------------------------------------------------------------------

-- Load C code and export the SHA-256 streaming API
local Library = Tcc.loadresource({ "sha256.c", "sha256-lua.c" },
  { "Sha256New", "Sha256Update", "Sha256Final", "Sha256Free" })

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

local function MeasureThroughput (Function, UserData)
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
  local MiB        = ((#UserData * TargetRounds) / (1024 * 1024))
  local Throughput = (MiB / BenchmarkDurationSeconds)
  -- Return value
  return Throughput
end

local function Benchmark (Name, Function, UserData)
  -- Warm up passes
  for Index = 1, WARMUP_PASSES do
    MeasureThroughput(Function, UserData)
  end
  -- Final pass
  local Throughput = MeasureThroughput(Function, UserData)
  print(format("%7s %8.2f MiB/s", Name, Throughput))
end

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

local function LuaSha256 (Data)
  return LuaSha2.sha256(Data)
end

local function MbedtlsSha256 (Data)
  return Mbedtls.hashstring(Data, "SHA256")
end

local function TccSha256 (Data)
  local ShaContext = Library.Sha256New()
  Library.Sha256Update(ShaContext, Data)
  local Digest = Library.Sha256Final(ShaContext)
  Library.Sha256Free(ShaContext)
  return Digest
end

-- TEST RESULT VALIDATION

local TEST_DATA = {
  "",
  "abc",
  "The quick brown fox jumps over the lazy dog",
  string.rep("x", 1000),
  string.rep("0123456789", 10000),
  string.rep("The quick brown fox jumps over the lazy dog. ", 256)
}

for Index = 1, #TEST_DATA do
  local Text     = TEST_DATA[Index]
  local Expected = LuaSha256(Text)
  local TccText  = TccSha256(Text)
  local MbedText = MbedtlsSha256(Text)
  assert((TccText == Expected),  format("TCC mismatch at TEST_DATA %d", Index))
  assert((MbedText == Expected), format("mbedtls mismatch at TEST_DATA %d", Index))
end

-- TEST PERFORMANCE

-- Take the last example
local Data = TEST_DATA[#TEST_DATA]

Benchmark("lua",     LuaSha256,     Data)
Benchmark("tcc",     TccSha256,     Data)
Benchmark("mbedtls", MbedtlsSha256, Data)

Tcc.unload(Library)
