--------------------------------------------------------------------------------
-- DOCUMENTATION                                                              --
--------------------------------------------------------------------------------

-- NOTE
--
-- This file is the first Lua file loaded by the C engine for each thread. It
-- setup the package searchers and loader functions.
--
-- STANDARD LUA REQUIRE BEHAVIOUR
--
-- require() need package.path
--
-- By default, package.path behaviour is platform depdendant, defined in:
-- third-party\src\lua\src\loadlib.c
--
-- On Linux, it's trivial, absolute paths are defined at build-time LUA_ROOT
-- defaulted as "/usr/local/" in third-party\src\lua\src\luaconf.h This can be
-- overriden at runtime with environment variables LUA_PATH or LUA_CPATH
--
-- On Windows, the function setprogdir is implemented and use
-- GetModuleFileNameA() to determine the directory where is located
-- lua54.exe. That directory is used as a dynamically-build LUA_ROOT.
--
-- Printing package.path at runtime should look like:
-- (LUA54.EXE)DIR\lua\?.lua;
-- (LUA54.EXE)DIR\lua\?\init.lua;
-- (LUA54.EXE)DIR\?.lua;
-- (LUA54.EXE)DIR\?\init.lua;
-- (LUA54.EXE)DIR\..\share\lua\5.5\?.lua;
-- (LUA54.EXE)DIR\..\share\lua\5.5\?\init.lua;
-- .\?.lua;     << this is relative to the current directory (%CD%) NOTE-3
-- .\?\init.lua << this is relative to the current directory (%CD%) NOTE-3
--
-- NOTE-1 the use of GetModuleFileNameA() probably brings issues with files
-- named using UTF characters.
--
-- NOTE-2 the Lua-defined dependancy directory (share\lua\5.5\?.lua) will be
-- relative to the executable directory, which could make sense, for example you
-- install Lua in C:\Program Files\Lua and manually manage your dependancies
-- from here.
-- 
-- But the point of ComEXE is to build self-contained executables. And in the
-- same time we want to have a fast edit/run iterations without re-generating
-- executable files. So we want lua54.exe package.path to be relative to the
-- main lua script location:
--
-- my-app\main.lua
-- my-app\share\lua\5.5\<DEPS>.lua
--
-- And in the same time we want to keep compatibility with original
-- lua54.exe. So we want to support both.
--
-- NOTE-3 this behaviour is also not what we want. It make the loading of the
-- files relative to current directory instead of relative to main script file
-- location, it does not work well in that case: > lua54 my-app\main.lua which
-- would require my-app\lib.lua
--
-- CONCLUSION: in the default behaviour of "require" with default package.path,
-- no entry from package.path is satisfactory.
--
--
-- LUA STANDARD package.searchers
--
-- 1) looks for a loader in the package.preload table
-- 2) looks for a loader as a Lua library, using the path stored at package.path.
-- 3) looks for a loader as a C library, using the path given by the variable package.cpath. (.so, .dll)
-- 4) Similar to 3
--
-- For the time being, we only focus on 1) and 2) because while we could include
-- a DLL inside the ZIP, it would be hard to load that one dynamically.
--
--
-- ComEXE REQUIRE BEHAVIOUR
--
-- The loader behaviour must be configurable at runtime. Because we want to
-- provide lua54ce.exe with behaviour as close as possible as lua54.exe. That
-- lua54ce.exe is an application build with ComEXE framework, it embbeds a
-- main.lua file.
--
-- So we need to be careful when loading ZIP-ROOT/main.lua or LUA-APP/main.lua.
--
--
-- 
-- 
--
--
-- FILE ORGANIZATION
--
-- This project comes with some batteries. One example is LuaSocket. LuaSocket
-- comes with both C files and Lua files. We already had to store tcc files in a
-- dedicated "comexe" directory in the root of the ZIP archive.
--
-- ZIP-ROOT/comexe/init.lua
-- ZIP-ROOT/comexe/usr/include
-- ZIP-ROOT/comexe/usr/lib
-- ZIP-ROOT/comexe/usr/share
--
-- Naturally, we added:
-- ZIP-ROOT/comexe/usr/share/lua/5.5
--
-- We want to be close to Lua default behavior
-- ZIP-ROOT\lua\?.lua
-- ZIP-ROOT\lua\?\init.lua
-- ZIP-ROOT\?.lua;
-- ZIP-ROOT\?\init.lua;
-- ZIP-ROOT\..\share\lua\5.5\?.lua;
-- ZIP-ROOT\..\share\lua\5.5\?\init.lua
-- ZIP-ROOT\.\?.lua
-- ZIP-ROOT\.\?\init.lua
--
--
-- IMPLEMENTATION
--
-- LoaderConfiguration is a global setting from ComEXE application. It return a
-- string representing an ordered list of Lua "Searchers".
--
-- One letter correspond to one Searcher:
-- Z: ZIP Searcher, try to locate a module inside the embedded ZIP archive
-- F: File system, try to locate a module inside the file system
--
-- TCC third-party\src\tcc-vio\src\config.h defines the following:
-- #define CONFIG_TCCDIR "COMEXE-RUNTIME-V2/"
-- If a TCC event is refereing to "COMEXE-RUNTIME-V2/XXX" we want to find TCC files
-- from runtime files in ZIP.
--

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local Runtime = require("comexe.raw.runtime")
local uv      = require("luv")

local format             = string.format
local find               = string.find
local sub                = string.sub
local match              = string.match
local gmatch             = string.gmatch
local gsub               = string.gsub
local append             = table.insert
local concat             = table.concat
local searchpath         = package.searchpath
local LoadZipEntry       = Runtime.zipload
local getloaderconfig    = Runtime.getloaderconfiguration
local setloaderconfig    = Runtime.setloaderconfiguration
local setwarningfunction = Runtime.setwarningfunction
local UvCurrentDirectory = uv.cwd
local fs_open            = uv.fs_open
local fs_fstat           = uv.fs_fstat
local fs_read            = uv.fs_read
local fs_close           = uv.fs_close

-- We need to keep a reference to original arg for INIT_GetArgs. This file will
-- override global arg to make command line parsing compatible between
-- MODE-STANDALONE and MODE-INTERPRETER: we adopt Lua "Standalone Mode" rules.
local INIT_Arg = arg

--------------------------------------------------------------------------------
-- EARLY RUNTIME FUNCTIONS                                                    --
--------------------------------------------------------------------------------

-- Those functions should typically be implemented in com.runtime but since the
-- functions are also used here in init.lua we implement them early.

local function STRING_HasPrefix (String, Prefix)
  return (find(String, Prefix, 1, true) == 1)
end

local function STRING_RemovePrefix (String, Prefix)
  local Result
  if (Prefix ~= "") and STRING_HasPrefix(String, Prefix) then
    Result = sub(String, (#Prefix + 1))
  else
    Result = String
  end
  return Result
end

local function INIT_ArraySlice (Array, IndexStart, IndexEnd)
  local NewArray = {}
  for Index = IndexStart, IndexEnd do
    append(NewArray, Array[Index])
  end
  return NewArray
end

-- Unlike os.open, INIT_ReadFile supports UTF-8 named files on Windows
local function INIT_ReadFile (Filename, OutputType)
  -- local data
  local FileContents
  local ErrorString
  -- libuv is always binary mode
  local fd = fs_open(Filename, "r", 0)
  if fd then
    local StatInfo, ErrorStringStat = fs_fstat(fd)
    if StatInfo then
      local SizeInBytes = StatInfo.size
      local Offset      = 0
      FileContents, ErrorString = fs_read(fd, SizeInBytes, Offset)
    else
      ErrorString = ErrorStringStat
    end
    fs_close(fd)
  else
    ErrorString = format("Failed to open file for reading: %s", Filename)
  end
  -- Convenient but slow post processing
  local Result
  if (OutputType == nil) or (OutputType == "string") then
    Result = FileContents
  elseif FileContents and (OutputType == "lines") then
    local Lines = {}
    for Line in gmatch(FileContents, "([^\r\n]*)\r?\n?") do
      append(Lines, Line)
    end
    Result = Lines
  end
  -- Return value
  return Result, ErrorString
end

--------------------------------------------------------------------------------
-- PATHNAME HELPERS                                                           --
--------------------------------------------------------------------------------

local PATH_NativeSeparator   = sub(package.config, 1, 1)
local PATH_InternalSeparator = "/"

local INIT_ARCH = "x86_64" -- Only support that for now
local INIT_OS

-- Pathname features:
-- Detect absolute path
-- Get directory of script/exe
-- Convert the internal search path template (COMEXE_FS_PATH_Table)
local PATH_IsAbsolute
local PATH_GetDirectory
local PATH_ToNative

if (PATH_NativeSeparator == "/") then
  INIT_OS = "linux"
  PATH_IsAbsolute = function (Pathname)
    return (find(Pathname, "/", 1, true) == 1)
  end
  -- Can return nil
  PATH_GetDirectory = function (Pathname)
    -- Find xxx/yyy/zzz/filename, keep xxx/yyy/zzz drop filename
    local Directory = match(Pathname, "^(.*)/[^/]*$")
    -- Directory "" means we matched "/filename"
    if (Directory == "") then
      Directory = "/"
    end
    return Directory
  end
  PATH_ToNative = function (Pathname)
    return Pathname
  end
else
  INIT_OS = "windows"
  PATH_IsAbsolute = function (Pathname)
    -- Path starting with \ are relative to the current drive root
    -- Windows also support "/" (so \Windows and /Windows are the same thing)
    -- Drive letter followed by a separator
    return ((find(Pathname, "\\", 1, true) == 1)
      or (find(Pathname, "/", 1, true) == 1)
      or (match(Pathname, "^[A-Za-z]:[/\\]") ~= nil))
  end
  -- Can return nil
  PATH_GetDirectory = function (Pathname)
    -- Essentially the same as Linux but supporting \ as well
    -- Find xxx\yyy\zzz\filename, keep xxx\yyy\zzz drop filename
    local Directory = match(Pathname, "^(.*)[/\\][^/\\]*$")
    -- Directory "" means we matched "\filename"
    if (Directory == "") then
      Directory = PATH_NativeSeparator
    -- Drive root without separator like "C:" or "D:"
    elseif (Directory and (match(Directory, "^[A-Za-z]:$"))) then
      Directory = format("%s%s", Directory, PATH_NativeSeparator)
    end
    return Directory
  end
  PATH_ToNative = function (Pathname)
    return gsub(Pathname, PATH_InternalSeparator, PATH_NativeSeparator)
  end
end

--------------------------------------------------------------------------------
-- LUA-STANDALONE COMPATIBLE ARGUMENT PARSING                                 --
--------------------------------------------------------------------------------

-- Lua standalone:
--     -e stat: execute string stat;
--     -i: enter interactive mode after running script;
--     -l mod: "require" mod and assign the result to global mod;
--     -l g=mod: "require" mod and assign the result to global g;
--     -v: print version information;
--     -E: ignore environment variables;
--     -W: turn warnings on;
--     --: stop handling options;
--     -: execute stdin as a file and stop handling options.
-- 
-- (The form -l g=mod was introduced in release 5.4.4.)

local INIT_ParserEatRules = {
  ["-e"] =  2,
  ["-i"] =  1,
  ["-l"] =  2,
  ["-v"] =  1,
  ["-E"] =  1,
  ["-W"] =  1,
  ["--"] = -1,
  ["-"]  = -1,
}

-- Following LuaStandalone, when the script name is missing, the OPTIONS part
-- will be empty, and everything will be considered as ARGUMENT. At that stage
-- (lua54ce) will need to parse those arguments following the same
-- INIT_ParserEatCount rules. To avoid double-implementation, we provide that
-- function.
local function INIT_ParseOptions (Arguments, EatRules)
  -- Initialize all return values
  local Success      = true
  local ErrorOption  = nil
  local NewOptions   = {}
  local ScriptIndex  = nil
  -- Build a easy to iterate structure to avoiding parsing 2 times
  local OptionValues = {}
  -- Iterate data
  local ArgCount = #Arguments
  local Index    = 2
  local Continue = true
  -- Main iteration
  while Continue and (Index <= ArgCount) do
    local Argument = Arguments[Index]
    local EatCount = EatRules[Argument]
    if (EatCount == nil) then
      if STRING_HasPrefix(Argument, "-") then
        -- Unrecognized option that looks like an option
        Success     = false
        ErrorOption = Argument
        Continue    = false
      else
        -- Not an option, treat as script
        Continue    = false
        ScriptIndex = Index
      end
    elseif (EatCount == -1) then
      append(NewOptions, Argument)
      append(OptionValues, { Argument })
      -- When '--' or '-' , next argument is script
      if (Argument == "--") or (Argument == "-") then
        local PotentialScriptIndex = (Index + 1)
        if (PotentialScriptIndex <= ArgCount) then
          ScriptIndex = PotentialScriptIndex
        end
      end
      Continue = false
      Index    = (Index + 1)
    else
      append(NewOptions, Argument)
      local OptionIndex     = Index
      local LastValueIndex  = (Index + (EatCount - 1))
      local FirstValueIndex = (OptionIndex + 1)
      local OptionEntry     = { Argument }
      if (FirstValueIndex == LastValueIndex) then
        -- Single value
        append(OptionEntry, Arguments[FirstValueIndex])
        append(NewOptions, Arguments[FirstValueIndex])
      elseif (FirstValueIndex < LastValueIndex) then
        -- Multiple values
        for ValueIndex = FirstValueIndex, LastValueIndex do
          append(OptionEntry, Arguments[ValueIndex])
          append(NewOptions, Arguments[ValueIndex])
        end
      end
      append(OptionValues, OptionEntry)
      Index = (LastValueIndex + 1)
    end
  end
  -- Return all values in a single statement
  return Success, ErrorOption, NewOptions, ScriptIndex, OptionValues
end

local function INIT_ParseArguments (Arguments, RunMode)
  -- Parse the options part
  local Success, ErrorOption, NewOptions, ScriptIndex, OptionValues = INIT_ParseOptions(Arguments, INIT_ParserEatRules)
  -- Collect arguments after script
  local ArgCount     = #Arguments
  local ExeFilename  = Arguments[1]
  local NewArguments = {}
  local HasLuaScript = (RunMode == "INTERPRETER")
  local Script
  if HasLuaScript and Success and ScriptIndex then
    Script       = Arguments[ScriptIndex]
    NewArguments = INIT_ArraySlice(Arguments, (ScriptIndex + 1), ArgCount)
  else
    NewOptions   = {}
    NewArguments = INIT_ArraySlice(Arguments, 2, ArgCount)
  end
  -- Return values
  return ExeFilename, NewOptions, Script, NewArguments, OptionValues
end

-- We had to ParseArguments() to determine if we have a script or not. The
-- behaviour of LuaStandalone varies: without script, LuaStandalone all the
-- options are positive index, while with a script, there are negative index for
-- OPTIONS.
--
-- > lua54-static -i -v dist\bin\print-arg.lua
-- Lua 5.4.7  Copyright (C) 1994-2024 Lua.org, PUC-Rio
-- -1      -v
-- -3      lua54-static
-- -2      -i
-- 0       dist\bin\print-arg.lua
-- > for Key, Value in pairs(arg) do print(Key, Value) end
-- -1      -v
-- -3      lua54-static
-- -2      -i
-- 0       dist\bin\print-arg.lua
-- > #arg
-- 0
--
-- > lua54-static -i -v
-- Lua 5.4.7  Copyright (C) 1994-2024 Lua.org, PUC-Rio
-- > for Key, Value in pairs(arg) do print(Key, Value) end
-- 1       -i
-- 2       -v
-- 0       lua54-static
-- > #arg
-- 2
--
-- The role of INIT_BuildLuaArguments is to bring back that negativity.
--
local function INIT_BuildLuaArguments (ExeFilename, NewOptions, Script, NewArguments)
  local LuaArguments = {}
  if Script then
    local Executable  = ExeFilename
    local Options     = NewOptions
    local Args        = NewArguments
    local OptionCount = #Options
    local ArgCount    = #Args
    local ExeIndex    = (0 - OptionCount - 1) -- most-left
    LuaArguments[ExeIndex] = Executable
    for OptionIndex = 1, OptionCount do
      local NegativeIndex = (ExeIndex + OptionIndex)
      LuaArguments[NegativeIndex] = Options[OptionIndex]
    end
    LuaArguments[0] = Script
    for ArgIndex = 1, ArgCount do
      LuaArguments[ArgIndex] = Args[ArgIndex]
    end
  else
    -- The EXE is at arg[0]
    for ArgIndex = 1, #INIT_Arg do
      local Offset = (ArgIndex - 1)
      LuaArguments[Offset] = INIT_Arg[ArgIndex]
    end
  end
  return LuaArguments
end

--------------------------------------------------------------------------------
-- CONVENIENT RESOURCE MANAGEMENT: ZIP VS FILE-SYSTEM                         --
--------------------------------------------------------------------------------

-- loadresource(Filename): load either from ZIP either from FILE-SYSTEM
--
-- At this stage, we already have "arg" setup by lua-application.c
-- There are 2 modes: RUN_FROM_INTERPRETER or EMBEDDED-EXE
--
-- RUN_FROM_INTERPRETER command-line example:
-- arg[-1] = lua54ce.exe
-- arg[ 0] = main
-- arg[ 1] = printer-service\main.lua
-- arg[ 2] = --console
--
-- Here we assume that the arguments are following Lua Standalone
-- specifications. We want to search for the Lua filename to determine the ROOT
-- directory. Here ROOT will be CurrentDir\printer-service\
--
-- Unfortunately, we duplicate some behaviour present in lua54ce source code.
--
-- EMBEDDED-EXE
-- We don't care about command-line, the ROOT is simply CurrentDirectory
--
-- Never provide final SEPARATOR
local function INIT_DetermineRootDirectory (RunMode, Script)
  local CurrentDirectory = UvCurrentDirectory()
  local RootDir
  -- Assume we are using "LuaStandalone" arguments
  if (RunMode == "INTERPRETER") then
    -- In some cases, script is not provided:
    -- > lua54ce.exe -e "print('Hello World')"
    -- > lua54ce.exe -i
    -- > lua54ce.exe -v
    -- > lua54ce.exe -x EXTENDED-COMMAND
    if Script then
      local ScriptDirectory = PATH_GetDirectory(Script)
      if PATH_IsAbsolute(Script) then
        RootDir = ScriptDirectory
      elseif ScriptDirectory then
        RootDir = format("%s%s%s", CurrentDirectory, PATH_NativeSeparator, ScriptDirectory)
      end
    end
  end
  -- Default: ROOT is CurrentDirectory
  if (RootDir == nil) then
    RootDir = CurrentDirectory
  end
  -- Return value
  return RootDir
end

-- Executables built with the compiler set the "INIT_AppEntryPoint" variable
-- Based on this we know if we expect a SCRIPT-NAME or not
local INIT_RunMode
if INIT_AppEntryPoint then
  INIT_RunMode = "EMBEDDED"
else
  INIT_RunMode = "INTERPRETER"
end

-- Global variables for simplicity, used by INIT_LoadResource
local ExeFilename, NewOptions, NewScript, NewArguments, NewOptionValues = INIT_ParseArguments(arg, INIT_RunMode)

-- Determine root directory based on given script
local INIT_RootDir = INIT_DetermineRootDirectory(INIT_RunMode, NewScript)

-- Methods:
-- AUTO  find resource in either ZIP or FILE-SYSTEM depending on the RunMode
-- AUTO+ same as AUTO, but fallback to the other source if not found
-- FS    only search in FILE-SYSTEM
-- ZIP   only search in ZIP archive
local function INIT_LoadResource (Filename, Method)
  -- Default: AUTO
  Method = (Method or "AUTO")
  -- Variables
  local Content
  local SearchOrder
  -- Determine search order
  if (Method == "ZIP") then
    SearchOrder = { "ZIP" }
  elseif (Method == "FS") then
    SearchOrder = { "FS" }
  elseif (INIT_RunMode == "INTERPRETER") then
    if (Method == "AUTO+") then
      SearchOrder = { "FS", "ZIP" }
    elseif (Method == "AUTO") then
      SearchOrder = { "FS" }
    end
  elseif (INIT_RunMode == "EMBEDDED") then
    if (Method == "AUTO+") then
      SearchOrder = { "ZIP", "FS" }
    elseif (Method == "AUTO") then
      SearchOrder = { "ZIP" }
    end
  end
  -- Search for resource
  local MethodCount = #SearchOrder
  local Index       = 1
  while (Content == nil) and (Index <= MethodCount) do
    local Source = SearchOrder[Index]
    if (Source == "FS") then
      local Fullname = format("%s%s%s", INIT_RootDir, PATH_NativeSeparator, Filename)
      Content = INIT_ReadFile(Fullname)
    elseif (Source == "ZIP") then
      Content = LoadZipEntry(Filename)
    end
    Index = (Index + 1)
  end
  -- Return value
  return Content
end

local function INIT_GetRelativePath (RelativePath)
  local RootDirectory = INIT_RootDir
  local NativePath    = format("%s%s%s", RootDirectory, PATH_NativeSeparator, RelativePath)
  return NativePath
end

--------------------------------------------------------------------------------
-- LUA PACKAGE.SEARCHERS                                                      --
--------------------------------------------------------------------------------

local INIT_BinarySuffix = format("-%s-%s.bin", INIT_ARCH, INIT_OS)

local COMEXE_FS_PATH_Table = {
  format([[%s/lua/?%s]],                  INIT_RootDir, INIT_BinarySuffix),
  format([[%s/lua/?.lua]],                INIT_RootDir),
  format([[%s/lua/?/init%s]],             INIT_RootDir, INIT_BinarySuffix),
  format([[%s/lua/?/init.lua]],           INIT_RootDir),
  format([[%s/?%s]],                      INIT_RootDir, INIT_BinarySuffix),
  format([[%s/?.lua]],                    INIT_RootDir),
  format([[%s/?/init%s]],                 INIT_RootDir, INIT_BinarySuffix),
  format([[%s/?/init.lua]],               INIT_RootDir),
  format([[%s/share/lua/5.5/?%s]],        INIT_RootDir, INIT_BinarySuffix),
  format([[%s/share/lua/5.5/?.lua]],      INIT_RootDir), -- slightly different from Lua Standard
  format([[%s/share/lua/5.5/?/init%s]],   INIT_RootDir, INIT_BinarySuffix),
  format([[%s/share/lua/5.5/?/init.lua]], INIT_RootDir), -- slightly different from Lua Standard
}

local COMEXE_FS_PATH_Internal = concat(COMEXE_FS_PATH_Table, ";")
local COMEXE_FS_PATH_String   = PATH_ToNative(COMEXE_FS_PATH_Internal)

-- ComEXE runtime
local COMEXE_ZIP_PATH_RUNTIME = {
  format([[comexe/usr/share/lua/5.5/?%s]],      INIT_BinarySuffix),
  [[comexe/usr/share/lua/5.5/?.lua]],
  format([[comexe/usr/share/lua/5.5/?/init%s]], INIT_BinarySuffix),
  [[comexe/usr/share/lua/5.5/?/init.lua]],
}

local COMEXE_ZIP_PATH = {
  format([[lua/?%s]],                INIT_BinarySuffix),
  [[lua/?.lua]],                -- Close to Lua defaults
  format([[lua/?/init%s]],           INIT_BinarySuffix),
  [[lua/?/init.lua]],           -- Close to Lua defaults
  format([[?%s]],                    INIT_BinarySuffix),
  [[?.lua]],                    -- Close to Lua defaults
  format([[?/init%s]],               INIT_BinarySuffix),
  [[?/init.lua]],               -- Close to Lua defaults
  format([[share/lua/5.5/?%s]],      INIT_BinarySuffix),
  [[share/lua/5.5/?.lua]],      -- Different from Lua Standard
  format([[share/lua/5.5/?/init%s]], INIT_BinarySuffix),
  [[share/lua/5.5/?/init.lua]], -- Different from Lua Standard
}

local function ZIP_SearchLuaModule (PathList, ModuleName)
  local RealModuleName = gsub(ModuleName, "%.", "/")
  local Index          = 1
  local Content
  -- Iterate
  while (Content == nil) and (Index <= #PathList) do
    local Path     = PathList[Index]
    local ZipEntry = gsub(Path, "%?", RealModuleName)
    Content = LoadZipEntry(ZipEntry)
    Index  = (Index + 1)
  end
  -- Return value
  return Content
end

--------------------------------------------------------------------------------
-- COMEXE SEARCHER                                                            --
--------------------------------------------------------------------------------

local function INIT_LoadChunk (FileContent, ChunkName, ErrorContext)
  -- Load the FileContent into a chunk
  local AtChunkName = format("@%s", ChunkName)
  local Chunk, ErrorString = load(FileContent, AtChunkName)
  if Chunk then
    return Chunk
  else
    -- Syntax error, stop immediately
    print(format("ComEXE Loader [%s] (%s) from ZIP", AtChunkName, ErrorContext))
    print(ErrorString)
    os.exit(1)
  end
end

local function INIT_SearcherZipRuntime (ModuleName)
  local FileContent = ZIP_SearchLuaModule(COMEXE_ZIP_PATH_RUNTIME, ModuleName)
  if FileContent then
    return INIT_LoadChunk(FileContent, ModuleName, "ZIP")
  end
  -- Return no error: continue to next searcher
end

local function INIT_SearcherZip (ModuleName)
  local FileContent = ZIP_SearchLuaModule(COMEXE_ZIP_PATH, ModuleName)
  if FileContent then
    return INIT_LoadChunk(FileContent, ModuleName, "ZIP")
  end
  -- Return no error: continue to next searcher
end

local function INIT_SearcherFileSystem (ModuleName)
  local Filename = searchpath(ModuleName, COMEXE_FS_PATH_String)
  if Filename then
    local FileContent = INIT_ReadFile(Filename)
    if FileContent then
      return INIT_LoadChunk(FileContent, ModuleName, "FS")
    end
  end
  -- Return no error: continue to next searcher
end

--------------------------------------------------------------------------------
-- SEARCHERS API                                                              --
--------------------------------------------------------------------------------

-- Save initial Lua searchers
local LUA_SEARCHER_1_PRELOAD = package.searchers[1]
local LUA_SEARCHER_2_SRC     = package.searchers[2]
local LUA_SEARCHER_3_BIN_A   = package.searchers[3]
local LUA_SEARCHER_4_BIN_B   = package.searchers[4]

local function INIT_GetSearcher (Name)
  local Searcher
  if (Name == "1") then
    Searcher = LUA_SEARCHER_1_PRELOAD
  elseif (Name == "2") then
    Searcher = LUA_SEARCHER_2_SRC
  elseif (Name == "3") then
    Searcher = LUA_SEARCHER_3_BIN_A
  elseif (Name == "4") then
    Searcher = LUA_SEARCHER_4_BIN_B
  elseif (Name == "R") then
    Searcher = INIT_SearcherZipRuntime
  elseif (Name == "Z") then
     Searcher = INIT_SearcherZip
  elseif (Name == "F") then
    Searcher = INIT_SearcherFileSystem
  end
  return Searcher
end

local function INIT_SetSearcher (ConfigurationString)
  local NewSearcher = {}
  for SearcherName in gmatch(ConfigurationString, ".") do
    local SearcherFunction = INIT_GetSearcher(SearcherName)
    if SearcherFunction then
      append(NewSearcher, SearcherFunction)
    else
      error(format("Invalid searcher name: %s", SearcherName))
    end
  end
  -- Update LOCAL searchers *AND* GLOBAL configuration
  -- Following NewThread() will be impacted
  -- Existing other threads will not be impacted
  setloaderconfig(ConfigurationString)
  package.searchers = NewSearcher
end

--------------------------------------------------------------------------------
-- COMEXE SEARCHER DLL                                                        --
--------------------------------------------------------------------------------

-- Priority: find the DLL nearby the executable
-- PATH_GetDirectory can return nil
local ExeDirectory = (PATH_GetDirectory(ExeFilename) or "")
local DllExtension

if (INIT_OS == "windows") then
  DllExtension = "dll"
else
  DllExtension = "so"
end

-- Prepend the EXE directory for DLL search
-- Allow to provide libtcc.so/libtcc.dll in the same directory
package.cpath = format("%s%s?.%s;%s", ExeDirectory, PATH_NativeSeparator, DllExtension, package.cpath)

--------------------------------------------------------------------------------
-- ENVIRONMENT                                                                --
--------------------------------------------------------------------------------

local GLOBAL_Environment = {
  ["INTERNAL-DIR-SEP"]  = PATH_InternalSeparator,
  ["NATIVE-DIR-SEP"]    = PATH_NativeSeparator,
  ["ARCH"]              = INIT_ARCH,
  ["OS"]                = INIT_OS,
  ["RUN-MODE"]          = INIT_RunMode,
  ["ROOT-DIR"]          = INIT_RootDir,
  ["ARG-RAW"]           = INIT_Arg,
  ["LUA-EXE"]           = ExeFilename,
  ["LUA-SCRIPT"]        = NewScript,
  ["LUA-OPTION-VALUES"] = NewOptionValues,
}

if NewScript then
  GLOBAL_Environment["LUA-ARG"]     = NewArguments
  GLOBAL_Environment["LUA-OPTIONS"] = NewOptions
else
  GLOBAL_Environment["LUA-ARG"]     = INIT_Arg
  GLOBAL_Environment["LUA-OPTIONS"] = {}
end

local function INIT_GetParameter (Key)
  local Result
  if STRING_HasPrefix(Key, "SEARCHER_") then
    local SearcherName = STRING_RemovePrefix(Key, "SEARCHER_")
    Result = INIT_GetSearcher(SearcherName)
  else
    Result = GLOBAL_Environment[Key]
  end
  return Result
end

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

local function INIT_DoNothing ()
end

-- Note that searchers are local to one Lua instance, it's hard to share between
-- instances. The current "loader-configuration" is more like a "default" value
-- for current thread and future threads.

-- Complete Runtime with Lua-implemented functions
Runtime.noop            = INIT_DoNothing
Runtime.append          = append
Runtime.slice           = INIT_ArraySlice
Runtime.hasprefix       = STRING_HasPrefix
Runtime.removeprefix    = STRING_RemovePrefix
Runtime.readfile        = INIT_ReadFile
Runtime.setsearcher     = INIT_SetSearcher
Runtime.loadresource    = INIT_LoadResource
Runtime.getrelativepath = INIT_GetRelativePath
Runtime.parseoptions    = INIT_ParseOptions
Runtime.getparam        = INIT_GetParameter

-- Register the functions
setwarningfunction(INIT_DoNothing)

-- Default: take the default configuration from lua-application.c
local LoaderConfiguration = getloaderconfig()
INIT_SetSearcher(LoaderConfiguration)

-- Update the "arg" to follow "Lua Standalone" rules and "Lua Standalone" actual
-- behaviour. We keep provide INIT_GetArgs API because it's much easier to
-- process.

arg = INIT_BuildLuaArguments(ExeFilename, NewOptions, NewScript, NewArguments)

--------------------------------------------------------------------------------
-- RUN THREAD MAIN CODE                                                       --
--------------------------------------------------------------------------------

local Thread   = require("comexe.thread")
local ThreadId = Thread.getid()

-- When loading a new/thread instance, lua-application.c set the module name in
-- the variable thread.getname(). If the user thread.create("test") then
-- thread.getname() will return "test".
--
-- For the very first thread/instance, lua-application.c provide "main" as
-- Thread.getname(). Here, we could simply require(Thread.getname()). It would
-- work properly but it will restrict the name of the APPLICATION ENTRY POINT to
-- "main" (main.lua).
--
-- To allow user to name the ENTRY POINT, we added "INIT_AppEntryPoint" (it is
-- prepend to init.lua at compile time in extended-commands.lua).
--
-- We still have a special case: lua55ce, in that case, we just use the plain
-- unmodified init.lua without "INIT_AppEntryPoint", so we need to specify
-- "main" manually.
--
local ModuleToLoad
if (ThreadId == 1) then
  ModuleToLoad = (INIT_AppEntryPoint or "main")
else
  ModuleToLoad = Thread.getname()
end

-- Standard Lua: hide ComEXE modules
if INIT_StandardLua then
  local StandardModules = {
    _G        = true,
    package   = true,
    coroutine = true,
    string    = true,
    table     = true,
    math      = true,
    io        = true,
    os        = true,
    utf8      = true,
    debug     = true,
  }
  for Name in pairs(package.preload) do
    package.preload[Name] = nil
  end
  for Name in pairs(package.loaded) do
    if (not StandardModules[Name]) then
      package.loaded[Name] = nil
    end
  end
end

-- Restart gc as it was stopped by C side
collectgarbage("restart")

require(ModuleToLoad)
