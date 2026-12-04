local Tcc = require("com.tcc")
local uv  = require("luv")

local InputFile = arg[1]
if (not InputFile) then
  print("usage: lua55ce test-example-sha256.lua <file>")
  os.exit(1)
end

-- Load C code and export the SHA-256 API
local Library = Tcc.loadresource({ "sha256.c", "sha256-lua.c" },
  { "Sha256New", "Sha256Init", "Sha256Update", "Sha256Final", "Sha256Free" })

local ShaContext = Library.Sha256New()

local function FatalError (...)
  local ErrorString = string.format(...)
  print(ErrorString)
  Library.Sha256Free(ShaContext)
  Tcc.unload(Library)
  os.exit(1)
end

local File, OpenErrorString = uv.fs_open(InputFile, "r", 0)
if (not File) then
  FatalError("cannot open '%s': %s", InputFile, OpenErrorString)
end

local CHUNK_SIZE = (1024 * 1024)
local EOF        = false

Library.Sha256Init(ShaContext)

while (not EOF) do
  local Data, ReadErrorString = uv.fs_read(File, CHUNK_SIZE)
  if Data then
    if (Data == "") then
      EOF = true
    else
      Library.Sha256Update(ShaContext, Data)
    end
  else
    uv.fs_close(File)
    FatalError("cannot read '%s': %s", InputFile, ReadErrorString)
  end
end

uv.fs_close(File)

-- Print the digest like sha256sum
local Digest = Library.Sha256Final(ShaContext)
print(string.format("%s  %s", Digest, InputFile))

Library.Sha256Free(ShaContext)
Tcc.unload(Library)
