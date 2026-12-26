--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- Those functions are used internally by ComEXE project. It provide useful 
-- functions.

--------------------------------------------------------------------------------
-- MODULE IMPORTS                                                             --
--------------------------------------------------------------------------------

local RawRuntime = require("comexe.raw.runtime")
local Pathname   = require("comexe.pathname")
local uv         = require("luv")

local format          = string.format
local find            = string.find
local sub             = string.sub
local match           = string.match
local gmatch          = string.gmatch
local char            = string.char
local append          = table.insert
local remove          = table.remove
local concat          = table.concat
local getparam        = RawRuntime.getparam
local newpathname     = Pathname.newpathname
local new_pipe        = uv.new_pipe
local read_start      = uv.read_start
local run             = uv.run
local write           = uv.write
local shutdown        = uv.shutdown
local spawn           = uv.spawn
local fs_stat         = uv.fs_stat
local fs_open         = uv.fs_open
local fs_write        = uv.fs_write
local fs_close        = uv.fs_close
local fs_scandir      = uv.fs_scandir
local fs_scandir_next = uv.fs_scandir_next
local fs_unlink       = uv.fs_unlink
local fs_mkdir        = uv.fs_mkdir
local fs_rmdir        = uv.fs_rmdir
local NATIVE_DIR_SEP  = getparam("NATIVE-DIR-SEP")

--------------------------------------------------------------------------------
-- STRINGS                                                                    --
--------------------------------------------------------------------------------

local function STRING_HasSuffix (String, Suffix)
  local SuffixLen = #Suffix
  local Result
  local StartPos = (#String - SuffixLen + 1)
  if (StartPos < 1) then
    Result = false
  else
    Result = (find(String, Suffix, StartPos, true) == StartPos)
  end
  return Result
end

local function STRING_RemoveSuffix (String, Suffix)
  local Result
  if (Suffix ~= "") and STRING_HasSuffix(String, Suffix) then
    Result = sub(String, 1, (-#Suffix - 1))
  else
    Result = String
  end
  return Result
end

local function STRING_Contains (String, Substring)
  return find(String, Substring, 1, true)
end

local function STRING_Trim (String, Option)
  -- Handle defaults
  local UsedOption = (Option or "both")
  local Result
  -- Trim according to Option
  if (UsedOption == "both") then
    Result = match(String, "^%s*(.-)%s*$")
  elseif (UsedOption == "left") then
    Result = match(String, "^%s*(.*)$")
  elseif (UsedOption == "right") then
    Result = match(String, "^(.-)%s*$")
  end
  return Result
end

local function STRING_FormatSize (SizeInBytes)
  local Units = { "B", "KiB", "MiB", "GiB", "TiB" }
  local Value = SizeInBytes
  local Index = 1
  while (Value >= 1024) and (Index < #Units) do
    Value = (Value / 1024)
    Index = (Index + 1)
  end
  local Pattern
  if (Index > 1) then
    Pattern = "%.1f %s"
  else
    Pattern = "%d %s"
  end
  local FormattedString = format(Pattern, Value, Units[Index])
  return FormattedString
end

--------------------------------------------------------------------------------
-- HEX FUNCTIONS                                                              --
--------------------------------------------------------------------------------

-- Dict Byte->HexString: 0xAA -> "aa" (or "AA")
local BYTE_TO_HEX_LOWER
local BYTE_TO_HEX_UPPER

-- Lazy initialization
local function InitByteToHexLower ()
  local NewMap = {}
  for Byte = 0, 0xFF do
    local Character = char(Byte)
    local HexString = format("%02x", Byte)
    NewMap[Character] = HexString
  end
  -- Save global
  BYTE_TO_HEX_LOWER = NewMap
  return NewMap
end

-- Lazy initialization
local function InitByteToHexUpper ()
  local NewMap = {}
  for Byte = 0, 0xFF do
    local Character = char(Byte)
    local HexString = format("%02X", Byte)
    NewMap[Character] = HexString
  end
  -- Save global
  BYTE_TO_HEX_UPPER = NewMap
  return NewMap
end

local function STRING_ToHex (Data, OptionalUpperCase)
  local Map
  if OptionalUpperCase then
    Map = (BYTE_TO_HEX_UPPER or InitByteToHexUpper())
  else
    Map = (BYTE_TO_HEX_LOWER or InitByteToHexLower())
  end
  return (Data:gsub(".", Map))
end

-- "aa" -> "\xAA"
local function STRING_HexPairToByte (HexPair)
  return char(tonumber(HexPair, 16))
end

local function STRING_FromHex (HexString)
  local Result
  local ErrorString
  -- gsub replaces each Hex pair by its corresponding byte
  local DecodedString, HexPairCount = HexString:gsub("(%x%x)", STRING_HexPairToByte)
  local ConsumedLength = (HexPairCount * 2)
  if (ConsumedLength == #HexString) then
    Result = DecodedString
  elseif ((ConsumedLength == (#HexString - 1)) and find(HexString, "%x$")) then
    ErrorString = format("odd number of hex digits: %d", #HexString)
  else
    ErrorString = format("invalid hex string: %q", HexString)
  end
  return Result, ErrorString
end

--------------------------------------------------------------------------------
-- FILES                                                                      --
--------------------------------------------------------------------------------

-- Usual POSIX dir mode 0755 is good portable default
local RUNTIME_DIR_DEFAULT_MODE   = tonumber("755", 8)
local RUNTIME_WRITE_DEFAULT_MODE = tonumber("644", 8)

-- behavior like mkdir -p
local function RUNTIME_MakeDirectory (Directory)
  -- Use pathnames
  local Current    = newpathname(Directory)
  local PathStack  = {}
  local Success    = true
  local Collecting = true
  local ErrorString
  -- Collect non-existing directories in a stack
  while Collecting do
    local NativePath = tostring(Current)
    local StatResult = fs_stat(NativePath)
    if StatResult then
      -- Fails if by lack of luck we have a file with the same name
      Collecting = false
      Success    = (StatResult.type == "directory")
    else
      -- Try to create this directory later
      append(PathStack, Current:clone())
      -- Move to parent
      Current = Current:parent()
      -- Calculate depth
      local Depth = Current:depth()
      -- Check if ROOT we can't move upwards anymore
      Collecting = (Depth > 0)
    end
  end
  -- Create missing directories step by step
  while Success and (#PathStack > 0) do
    local PathToCreate = remove(PathStack)
    local NativePath   = tostring(PathToCreate)
    -- Create directory
    local MkdirSuccess, MkdirErrorString = fs_mkdir(NativePath, RUNTIME_DIR_DEFAULT_MODE)
    if MkdirSuccess then
      Success = true
    else
      local FsStatSuccess = fs_stat(NativePath)
      -- Maybe the directory created in the meantime
      if (FsStatSuccess and (FsStatSuccess.type == "directory")) then
        Success = true
      else
        Success     = false
        ErrorString = MkdirErrorString
      end
    end
  end
  -- Return value
  return Success, ErrorString
end

local function RUNTIME_DirectoryExists (Directory)
  local StatResult, ErrorMessage = fs_stat(Directory)
  local Exists = (StatResult and StatResult.type == "directory")
  return Exists
end

local function RUNTIME_FileExists (Filename)
  local StatResult, ErrorMessage = fs_stat(Filename)
  local Exists = (StatResult and StatResult.type == "file")
  return Exists
end

-- Unlike os.open, RUNTIME_WriteFile supports UTF-8 named files on Windows
-- On new file creation, Mode or RUNTIME_WRITE_DEFAULT_MODE will be used
-- On overwriting file
--    POSIX: the previous Mode will be preserved
--  Windows: requested Mode
local function RUNTIME_WriteFile (Filename, Data, OptionalMode)
  -- local data
  local Success
  local ErrorString
  -- Handle defaults
  local FileMode = (OptionalMode or RUNTIME_WRITE_DEFAULT_MODE)
  -- libuv is always binary mode. create if not exists, overwrite contents if exists
  local fd = fs_open(Filename, "w", FileMode)
  if fd then
    -- A single write can store less than the whole buffer, so loop until done:
    -- Success stays nil until the buffer is written or a failure is recorded
    local Offset      = 0
    local SizeInBytes = #Data
    while (Success == nil) and (Offset < SizeInBytes) do
      local Chunk = Data
      -- In case the first write call actually didn't wrote all the needed bytes
      -- We go with an unefficient Data:sub loop
      if (Offset > 0) then
        Chunk = sub(Data, (Offset + 1))
      end
      local BytesWritten, WriteErrorString = fs_write(fd, Chunk, Offset)
      if (BytesWritten == nil) or (BytesWritten == 0) then
        ErrorString = WriteErrorString
        Success     = false
      else
        Offset = (Offset + BytesWritten)
      end
    end
    if (Success == nil) then
      Success = Offset
    end
    fs_close(fd)
  else
    ErrorString = format("Failed to open file for writing: %s", Filename)
    Success     = false
  end
  -- Return value
  return Success, ErrorString
end

local function RUNTIME_DeleteFile (Filename)
  local Success, ErrorMessage = fs_unlink(Filename)
  return Success, ErrorMessage
end

local function RUNTIME_DeleteDirectory (Directory)
  local Success, ErrorMessage = fs_rmdir(Directory)
  return Success, ErrorMessage
end

-- List FILES (and maybe links) recursively
-- Call the Callback on all the found files
-- Callback(Path, FileType)
-- The Path will be relative to the requested Directory
local function RUNTIME_ListFiles (Directory, Callback)
  -- Call file system
  local StatResult, StatErrorString = fs_stat(Directory)
  local ErrorString
  -- Local recursive function
  local function FindRecursive (CurrentDir)
    local ScanResult, ScanErrorString = fs_scandir(CurrentDir)
    -- Iterate
    if ScanResult then
      local Filename, Filetype = fs_scandir_next(ScanResult)
      while Filename do
        local FullPath = format([[%s%s%s]], CurrentDir, NATIVE_DIR_SEP, Filename)
        Callback(FullPath, Filetype)
        if (Filetype == "directory") then
          FindRecursive(FullPath)
        end
        Filename, Filetype = fs_scandir_next(ScanResult)
      end
    else
      print(format("WARNING: Cannot scan directory '%s': %s", CurrentDir, ScanErrorString))
    end
  end
  -- Start the recursive search
  if StatResult then
    if (StatResult.type == "directory") then
      FindRecursive(Directory)
    else
      ErrorString = format("'%s' is not a directory", Directory)
    end
  else
    ErrorString = format("Cannot access directory '%s': %q", Directory, StatErrorString)
  end
  -- Evaluate success and return value
  local Success = (ErrorString == nil)
  return Success, ErrorString
end

-- Non-recursive: list files inside a directory
local function RUNTIME_ListDirectory (Directory, Callback)
  -- Call file system
  local ScanResult, ScanErrorString = fs_scandir(Directory)
  local Success
  -- Error handling
  if ScanResult then
    -- Iterate
    local Filename, Filetype = fs_scandir_next(ScanResult)
    while Filename do
      Callback(Filename, Filetype)
      Filename, Filetype = fs_scandir_next(ScanResult)
    end
    Success = true
  else
    Success = false
  end
  -- Return value
  return Success, ScanErrorString
end

--------------------------------------------------------------------------------
-- LUV-BASED ExecuteCommand                                                   --
--------------------------------------------------------------------------------

-- Define which characters can be escaped
local RUNTIME_EscapableCharacters = {
  [" "] =  true,
  ["'"]  = true,
  ['"']  = true,
  ["\\"] = true,
}

-- split a command-line string into args, handling quotes and backslashes
-- Done for uv.spawn which need to split EXE and arguments
-- So that [["My Program.exe arg1  arg2 etc"]] can be use as:
-- "My Program.exe", { "arg1", "arg2", "etc" }
local function RUNTIME_SplitCommandLine (CommandLine)
  -- Local data
  local Arguments     = {}
  local Buffer        = {}
  local Length        = #CommandLine
  local InSingle      = false
  local InDouble      = false
  local EscapePending = false
  -- Iterate over all the characters
  for Index = 1, Length do
    local Character = sub(CommandLine, Index, Index)
    local IsOutside = ((not InSingle) and (not InDouble))
    -- Handle escaping like [\ ] [\"] [\'] [\\] and store the character verbatim
    -- \t or \n etc are not special here
    -- Example: [my\ program.exe] will give [my program.exe]
    if EscapePending then
      if RUNTIME_EscapableCharacters[Character] then
        append(Buffer, Character)
      else
        append(Buffer, [[\]])
        append(Buffer, Character)
      end
      EscapePending = false
    -- Only escape when we are not in single quote (ie: escape without quotes or inside double)
    elseif (Character == [[\]]) and (not InSingle) then
      EscapePending = true
    -- Toggle double-quote state
    elseif (Character == [["]]) and (not InSingle) then
      InDouble = (not InDouble)
    -- Toggle single-quote state
    elseif (Character == [[']]) and (not InDouble) then
      InSingle = (not InSingle)
    -- Whitespace will commit the current argument
    elseif match(Character, "%s") and IsOutside then
      if (#Buffer > 0) then
        local NewArgument = concat(Buffer)
        append(Arguments, NewArgument)
        Buffer = {}
      end
    -- Default: append the character to the current buffer
    else
      append(Buffer, Character)
    end
  end
  -- Add pending last argument if exists
  if (#Buffer > 0) then
    local LastArgument = concat(Buffer)
    append(Arguments, LastArgument)
  end
  -- Error reporting
  local Result
  local ErrorMessage
  if InSingle then
    ErrorMessage = "unmatched single quote"
  elseif InDouble then
    ErrorMessage = "unmatched double quote"
  elseif EscapePending then
    ErrorMessage = "unfinished escape sequence"
  else
    Result = Arguments
  end
  -- Return values
  return Result, ErrorMessage
end

local function RUNTIME_ExecuteCommand (CommandLine, StdinString, OutputType, UserOptions)
  -- Split EXE and PARAMS for livuv.spawn
  local Args, ErrorString = RUNTIME_SplitCommandLine(CommandLine)
  local Executable        = remove(Args, 1)
  -- Local data
  local StdoutChunks = {}
  local StderrChunks = {}
  local stdout       = new_pipe()
  local stderr       = new_pipe()
  local stdin
  local ExitCode
  local ExitReason
  -- Only provide stdin if we have a string
  if StdinString then
    stdin = new_pipe()
  end
  local StandardInputOutput
  if StdinString then
    StandardInputOutput = { stdin, stdout, stderr }
  else
    StandardInputOutput = {   nil, stdout, stderr }
  end
  local Options = {
    args     = Args,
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
    assert(not Error, Error)
    if DataChunk then
      append(StdoutChunks, DataChunk)
    end
  end
  local function ReadStderrCallback (Error, DataChunk)
    assert(not Error, Error)
    if DataChunk then
      append(StderrChunks, DataChunk)
    end
  end
  -- Enqueue request to spawn process
  local Handle, PID = spawn(Executable, Options, OnProcessExit)
  read_start(stdout, ReadStdoutCallback)
  read_start(stderr, ReadStderrCallback)
  -- Enqueue write stdin
  if StdinString then
    write(stdin, StdinString)
    shutdown(stdin)
  end
  -- Run event loop
  run()
  -- local data
  local ResultStdout
  local ResultStderr
  if (OutputType == nil) or (OutputType == "string") then
    ResultStdout = concat(StdoutChunks)
    ResultStderr = concat(StderrChunks)
  elseif (OutputType == "lines") then
    -- Unefficient transform into lines
    local StdoutString = concat(StdoutChunks)
    local ErrorString  = concat(StderrChunks)
    local StdoutLines  = {}
    local StderrLines  = {}
    for Line in gmatch(StdoutString, "[^\r\n]+") do
      append(StdoutLines, Line)
    end
    for Line in gmatch(ErrorString, "[^\r\n]+") do
      append(StderrLines, Line)
    end
    ResultStdout = StdoutLines
    ResultStderr = StderrLines
  end
  -- Return values
  return ExitCode, ExitReason, ResultStdout, ResultStderr
end

--------------------------------------------------------------------------------
-- MISCELLANEOUS                                                              --
--------------------------------------------------------------------------------

local function RUNTIME_NewIdProvider ()
  -- Local data
  local NextId  = 1
  local FreeIds = {}
  -- Methods
  local function GetNewId (Provider)
    local NewId
    if (#FreeIds > 0) then
      -- Reuse the last id
      NewId = remove(FreeIds)
    else
      NewId  = NextId
      NextId = (NextId + 1)
    end
    return NewId
  end
  local function ReleaseId (Provider, Id)
    append(FreeIds, Id)
  end
  -- New object
  local NewProvider = {
    new     = GetNewId,
    release = ReleaseId
  }
  -- Return value
  return NewProvider
end

-- Default: Lua data, empty environment
local function RUNTIME_LoadLua (Code, ChunkName, OptionalEnvironment)
  -- Handle defaults
  local Environment = (OptionalEnvironment or {})
  local Name        = (ChunkName or "=(loadlua)")
  -- Load source string as Lua chunk
  local Chunk, LoadErrorString = load(Code, Name, "t", Environment)
  if (not Chunk) then
    error(LoadErrorString)
  end
  -- Execute chunk
  local Success, ChunkResult = pcall(Chunk)
  if (not Success) then
    local ErrorValue = ChunkResult
    error(format("error in %s: %s", Name, ErrorValue))
  end
  -- Return value
  return ChunkResult
end

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  -- Strings
  hassuffix    = STRING_HasSuffix,
  removesuffix = STRING_RemoveSuffix,
  contains     = STRING_Contains,
  stringtrim   = STRING_Trim,
  formatsize   = STRING_FormatSize,
  tohex        = STRING_ToHex,
  fromhex      = STRING_FromHex,
  -- Files & directories
  makedirectory   = RUNTIME_MakeDirectory,
  directoryexists = RUNTIME_DirectoryExists,
  fileexists      = RUNTIME_FileExists,
  writefile       = RUNTIME_WriteFile,
  listfiles       = RUNTIME_ListFiles,
  listdir         = RUNTIME_ListDirectory,
  deletefile      = RUNTIME_DeleteFile,
  deletedirectory = RUNTIME_DeleteDirectory,
  -- Miscellaneous
  splitcommandline = RUNTIME_SplitCommandLine,
  executecommand   = RUNTIME_ExecuteCommand,
  newidprovider    = RUNTIME_NewIdProvider,
  loadlua          = RUNTIME_LoadLua,
  sleepms          = uv.sleep,
}

-- Inherits everything from RawRuntime
for Key, Value in pairs(RawRuntime) do
  assert((PUBLIC_API[Key] == nil), format("Key '%s' already exists in PUBLIC_API", Key))
  PUBLIC_API[Key] = Value
end

return PUBLIC_API
