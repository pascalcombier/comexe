--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Build bin/app/lua55ce-runtime.zip from project-index.lua

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local Runtime = require("comexe.runtime")

local append   = table.insert
local readfile = Runtime.readfile
local loadlua  = Runtime.loadlua

--------------------------------------------------------------------------------
-- CONSTANTS                                                                  --
--------------------------------------------------------------------------------

local ManifestFilename  = "build-manifest-app-runtime.lua"
local BuildToolFilename = "bin/tools/buildtool.exe"

--------------------------------------------------------------------------------
-- HELPER                                                                     --
--------------------------------------------------------------------------------

local function ReadManifestFiles (ManifestFilename)
  -- Read file to string
  local ManifestContent, ReadErrorString = readfile(ManifestFilename, "string")
  if (not ManifestContent) then
    error(format("cannot load %s: %s", ManifestFilename, ReadErrorString))
  end
  -- Execute Lua chunk
  local ChunkName = format("@%s", ManifestFilename)
  local Entries   = loadlua(ManifestContent, ChunkName)
  -- Validate result
  assert((type(Entries) == "table"), format("invalid format: %s", ManifestFilename))
  -- Collect files from manifest
  local Files = {}
  for Index = 1, #Entries do
    local Entry = Entries[Index]
    if Entry.File then
      append(Files, Entry.File)
    end
  end
  -- Return value
  return Files
end

--------------------------------------------------------------------------------
-- BUILD RENDERER                                                             --
--------------------------------------------------------------------------------

local function Render (Environment)
  -- Prerequisites are from:
  -- "runtime" and "tccvio" from project-index.lua
  -- build outputs (bin), listed in ManifestFilename
  local ManifestFiles = ReadManifestFiles(ManifestFilename)
  -- Format command
  local CommandLine = format("$P%s pack $P%s $OUT 9", BuildToolFilename, ManifestFilename)
  -- Zip rule ("runtime" and "tccvio" comes from the project-index.lua file)
  local ZipRule = {
    Ins    = merge({ ManifestFilename, BuildToolFilename }, ManifestFiles),
    Groups = { "runtime", "tccvio" },
    Run    = { CommandLine },
    Out    = "bin/app/lua55ce-runtime.zip",
  }
  -- Finalize rule
  local Result = {
    Rules     = { ZipRule     },
    Artifacts = { ZipRule.Out },
  }
  return Result
end

return Render
