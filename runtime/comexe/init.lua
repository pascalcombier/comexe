--------------------------------------------------------------------------------
-- DOCUMENTATION                                                              --
--------------------------------------------------------------------------------

-- NOTE
--
-- This file is the first Lua file loaded by the C engine for each thread. It
-- basically setup the searchers/loaders function. That's why it cannot
-- require() other files from the embeded ZIP. This is why the buffer NewBuffer
-- is not implemented in its own buffer.lua but here.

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

local Runtime   = require("com.raw.runtime")
local RawBuffer = require("com.raw.buffer")
local MiniZip   = require("com.raw.minizipng")
local libffi    = require("com.raw.libffi")
local uv        = require("luv")

local format             = string.format
local find               = string.find
local sub                = string.sub
local match              = string.match
local gmatch             = string.gmatch
local gsub               = string.gsub
local append             = table.insert
local remove             = table.remove
local concat             = table.concat
local min                = math.min
local max                = math.max
local searchpath         = package.searchpath
local getloaderconfig    = Runtime.getloaderconfiguration
local setloaderconfig    = Runtime.setloaderconfiguration
local setwarningfunction = Runtime.setwarningfunction
local UvCurrentDirectory = uv.cwd
local fs_open            = uv.fs_open
local fs_fstat           = uv.fs_fstat
local fs_read            = uv.fs_read
local fs_write           = uv.fs_write
local fs_lseek           = uv.fs_lseek
local fs_close           = uv.fs_close
local fs_dup             = uv.fs_dup

-- Minizip-ng
local mz_stream_os_create               = MiniZip.mz_stream_os_create
local mz_stream_os_open                 = MiniZip.mz_stream_os_open
local mz_stream_os_close                = MiniZip.mz_stream_os_close
local mz_stream_os_delete               = MiniZip.mz_stream_os_delete
local mz_zip_create                     = MiniZip.mz_zip_create
local mz_zip_delete                     = MiniZip.mz_zip_delete
local mz_zip_open                       = MiniZip.mz_zip_open
local mz_zip_close                      = MiniZip.mz_zip_close
local mz_zip_goto_first_entry           = MiniZip.mz_zip_goto_first_entry
local mz_zip_goto_next_entry            = MiniZip.mz_zip_goto_next_entry
local mz_zip_entry_get_info             = MiniZip.mz_zip_entry_get_info
local mz_zip_entry_read_open            = MiniZip.mz_zip_entry_read_open
local mz_zip_entry_read                 = MiniZip.mz_zip_entry_read
local mz_zip_entry_close                = MiniZip.mz_zip_entry_close
local mz_zip_file_get_filename          = MiniZip.mz_zip_file_get_filename
local mz_zip_file_get_uncompressed_size = MiniZip.mz_zip_file_get_uncompressed_size
local MZ_OK                             = MiniZip.MZ_OK
local MZ_END_OF_LIST                    = MiniZip.MZ_END_OF_LIST
local MZ_OPEN_MODE_READ                 = MiniZip.MZ_OPEN_MODE_READ

-- Standard errno constants for error handling
local ENOENT =  2 -- No such file or directory
local EIO    =  5 -- I/O error
local EBADF  =  9 -- Bad file descriptor
local EACCES = 13 -- Permission denied
local ESPIPE = 29 -- Illegal seek

-- Error number to name lookup table
local STDIO_ERROR_NAMES = {
  [ENOENT] = "ENOENT",
  [EIO]    = "EIO",
  [EBADF]  = "EBADF",
  [EACCES] = "EACCES",
  [ESPIPE] = "ESPIPE"
}

-- This prefix allow TCC to find system headers, libraries, object files
-- But not program-specific C files or header
-- Prefix must match TCC CONFIG_SYSROOT defined at build time
local COMEXE_RUNTIME_PREFIX = "COMRAD-RUNTIME-V2/"

-- This prefix allows TCC to find C files and files #included in C files
-- Support tcc.lua to find C source with from tcc.loadresource()
-- Must match tcc.lua:RESOURCE_PREFIX. UIO redirects COMEXE-RESOURCE/dir/foo.c
-- to the resource dir/foo.c through loadresource().
local COMEXE_RESOURCE_PREFIX = "COMEXE-RESOURCE/"

-- We need to keep a reference to original arg for INIT_GetArgs. This file will
-- override global arg to make command line parsing compatible between
-- MODE-STANDALONE and MODE-INTERPRETER: we adopt Lua "Standalone Mode" rules.
local INIT_Arg = arg

-- Mode rw-rw-rw-
local INIT_WRITE_MODE = tonumber("644", 8)

-- Mode rw------- (UIO)
local INIT_DEFAULT_MODE = tonumber("600", 8)

--------------------------------------------------------------------------------
-- RUNTIME FUNCTIONS                                                          --
--------------------------------------------------------------------------------

-- Those functions should typically be implemented in com.runtime but since the
-- functions are also used here in init.lua we implement them early.

local function STRING_HasPrefix (String, Prefix)
  return (find(String, Prefix, 1, true) == 1)
end

local function STRING_Contains (String, Substring)
  return find(String, Substring, 1, true)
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

-- Unlike os.open, INIT_WriteFile supports UTF-8 named files on Windows
-- On new file creation, Mode or INIT_WRITE_MODE will be used
-- On overwriting file
--    POSIX: the previous Mode will be preserved 
--  Windows: requested Mode
local function INIT_WriteFile (Filename, Data, OptionalMode)
  -- local data
  local Success
  local ErrorString
  -- Handle defaults
  local FileMode = (OptionalMode or INIT_WRITE_MODE)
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

--------------------------------------------------------------------------------
-- PATHNAME COMPATIBILITY COMPONENT                                           --
--------------------------------------------------------------------------------

-- This was initially implementated in com/pathname.lua but we actually need
-- part of the implementation in init.lua, so we moved it here.

local PATH_NativeSeparator   = sub(package.config, 1, 1)
local PATH_InternalSeparator = "/"

local PATH_TARGET_SEPARATORS = {
  native   = PATH_NativeSeparator,
  internal = PATH_InternalSeparator,
  linux    = PATH_InternalSeparator,
  windows  = "\\",
}

local function PATH_TargetSeparator (OptionalTarget)
  -- Handle defaults
  local Target = (OptionalTarget or "native")
  -- Retrieve separator
  local Separator = PATH_TARGET_SEPARATORS[Target]
  -- Validate
  assert(Separator, format("unknown pathname target: %q", OptionalTarget))
  -- Return value
  return Separator
end

local INIT_ARCH = "x86_64" -- Only support that for now
local INIT_OS
local PATH_InternalPathname
local PATH_NativePathname

if (PATH_NativeSeparator == "/") then
  local function IdentityFunction (Pathname)
    return Pathname
  end
  INIT_OS               = "linux"
  PATH_InternalPathname = IdentityFunction
  PATH_NativePathname   = IdentityFunction
else
  INIT_OS               = "windows"
  PATH_InternalPathname = function (Pathname)
    return gsub(Pathname, PATH_NativeSeparator, PATH_InternalSeparator)
  end
  PATH_NativePathname = function (Pathname)
    return gsub(Pathname, PATH_InternalSeparator, PATH_NativeSeparator)
  end
end

local INIT_BinarySuffix = format("-%s-%s.bin", INIT_ARCH, INIT_OS)

local PATH_ROOT = { "ROOT" }

-- Windows DRIVE C: D: E: etc
local function PATH_MakeDrive (DriveLetter)
  local Result = { "DRIVE", DriveLetter }
  return Result
end

-- Windows UNC
local function PATH_MakeUNC (Server, Share)
  local Result = { "UNC", Server, Share }
  return Result
end

-- Either PATH_ROOT or {"DRIVE", Letter} or {"UNC", Server, Share}
local function PATH_IsSpecial (Element)
  local Result = (type(Element) == "table")
  return Result
end

-- Note: cross-platform UNC support (e.g. //server/share)
-- This might be an issue on Linux, "//home/user/file" will not reolve to
-- "/home/user/file" but to "//home/user/file"
--
-- Based on pathnames created by internalpathname
-- Split path into parts and detect root/drive
local function PATH_SplitPathString (Pathname)
  -- local data
  local Elements     = {}
  local InternalPath = Pathname
  local IsAbsolute   = false
  local DriveLetter  = match(InternalPath, "^([A-Za-z]):")
  -- Parse
  if DriveLetter then
    -- Perform 2 things after Windows drive letter is found:
    -- remove the "C:"
    -- Remove all the slashes immediatly after C://///////directory
    InternalPath = gsub(InternalPath, "^%a:/*", "")
    -- Save the drive
    append(Elements, PATH_MakeDrive(DriveLetter))
    IsAbsolute = true
  elseif STRING_HasPrefix(InternalPath, "//") then
    local Server, Share, Remaining = match(InternalPath, "^//+([^/]+)/+([^/]+)(.*)")
    if (Server and Share) then
      append(Elements, PATH_MakeUNC(Server, Share))
      InternalPath = gsub(Remaining, "^/*", "")
      IsAbsolute   = true
    else
      -- Fallback if malformed UNC
      if STRING_HasPrefix(InternalPath, "/") then
        -- Remove multiple leading slashes like ///////directory
        InternalPath = gsub(InternalPath, "^/+", "")
        -- Save the root
        append(Elements, PATH_ROOT)
        IsAbsolute = true
      end
    end
  else
    -- No drive letter: check for a Linux absolute path "/"
    if STRING_HasPrefix(InternalPath, "/") then
      -- Remove multiple leading slashes like ///////directory
      InternalPath = gsub(InternalPath, "^/+", "")
      -- Save the root
      append(Elements, PATH_ROOT)
      IsAbsolute = true
    end
  end
  -- At this point, InternalPath has no drive and no leading slash
  for Part in gmatch(InternalPath, "[^/]+") do
    if (Part ~= ".") then
      append(Elements, Part)
    end
  end
  -- Return values
  return Elements, IsAbsolute
end

-- Simpify elements by processing ".."
local function PATH_ResolveElements (Elements, IsAbsolute)
  -- local data
  local Relative = (not IsAbsolute)
  local Resolved = {}
  -- Process elements
  for Index = 1, #Elements do
    local Element = Elements[Index]
    if (Element == "..") then
      local LastIndex   = #Resolved
      local LastElement = Resolved[LastIndex]
      -- Avoid case { "..", "..", "DIR" }
      local HasRoot      = (type(LastElement) == "table")
      local HasRemovable = (LastElement and (not HasRoot) and (LastElement ~= ".."))
      if HasRemovable then
        remove(Resolved, LastIndex)
      else
        if Relative then
          append(Resolved, "..")
        -- else we are in the case where
        -- Absolute + not removable: just ignore ".."
        end
      end
    else
      append(Resolved, Element)
    end
  end
  -- Return value
  return Resolved
end

--------------------------------------------------------------------------------
-- PATH HELPERS                                                                --
--------------------------------------------------------------------------------

local function PATH_AppendSpecialElements (Parts, Element)
  if (Element[1] == "ROOT") then
    -- Tricky: by adding "", concat will see { "", "dir" } and will insert a "/"
    -- between "" and "dir", making it "/dir" (and not "//dir" if we used { "/",
    -- "dir" })
    append(Parts, "")
  elseif (Element[1] == "UNC") then
    -- UNC: //Server/Share
    append(Parts, "") -- Same trick as above for ROOT: add a /
    append(Parts, "") -- Same trick as above for ROOT: add a /
    append(Parts, Element[2])
    append(Parts, Element[3])
  else
    local DriveLetter = Element[2]
    append(Parts, format("%s:", DriveLetter))
  end
end

local function PATH_BuildStringFromElements (Elements, StartIndex, EndIndex, Separator)
  -- local data
  local Parts        = {}
  local FirstElement = Elements[1]
  -- Handle ROOT
  local ActualStartIndex
  if (StartIndex == 1) and PATH_IsSpecial(FirstElement) then
    PATH_AppendSpecialElements(Parts, FirstElement)
    -- Skip the first element as already handled
    ActualStartIndex = 2
  else
    ActualStartIndex = StartIndex
  end
  -- Collect the remaining parts
  for Index = ActualStartIndex, EndIndex do
    local Element = Elements[Index]
    append(Parts, Element)
  end
  -- Join parts
  local Result
  if (#Parts == 1) then
    if (StartIndex == 1) and PATH_IsSpecial(FirstElement) then
      if (FirstElement[1] == "ROOT") then
        Result = Separator
      else
        -- Special case to make "C:" become "C:/"
        Result = format("%s%s", Parts[1], Separator)
      end
    else
      Result = Parts[1]
    end
  else
    Result = concat(Parts, Separator)
  end
  -- Return result
  return Result
end

--------------------------------------------------------------------------------
-- PATHNAME METHODS                                                           --
--------------------------------------------------------------------------------

-- Pre-declaration
local PATH_Metatable

local function PATH_MethodConvert (Pathname, OptionalTarget)
  -- Retrieve data
  local Separator  = PATH_TargetSeparator(OptionalTarget)
  local Elements   = Pathname
  local StartIndex = 1
  local EndIndex   = #Elements
  -- Build result
  local Result
  if (EndIndex == 0) then
    Result = "."
  else
    Result = PATH_BuildStringFromElements(Elements, StartIndex, EndIndex, Separator)
  end
  return Result
end

local function PATH_MethodGetDirectory (Pathname, OptionalTarget)
  -- Retrieve data
  local Separator  = PATH_TargetSeparator(OptionalTarget)
  local Elements   = Pathname
  local StartIndex = 1
  local EndIndex   = (#Elements - 1)
  -- Build result
  local Result = PATH_BuildStringFromElements(Elements, StartIndex, EndIndex, Separator)
  return Result
end

-- parent() and child() return pathname to allow chaining
local function PATH_MethodParent (Pathname)
  -- Retrieve data
  local Elements     = Pathname
  local LastIndex    = #Elements
  local LastElement  = Elements[LastIndex]
  local FirstElement = Elements[1]
  -- Determine if path is relative or absolute
  local IsAbsolute = PATH_IsSpecial(FirstElement)
  -- Process
  if IsAbsolute then
    -- Absolute: can't go above root/drive
    -- Because if we put ".." it means relative, which is dangerous
    if (LastIndex >= 1) and (type(LastElement) == "string") then
      remove(Elements, LastIndex)
    end
  else
    -- Relative: empty path or already at ".." means we append another ".."
    if (LastIndex == 0) or (LastElement == "..") then
      append(Elements, "..")
    else
      -- Something like "dir/file" becomes "dir"
      remove(Elements, LastIndex)
    end
  end
  -- Return value and allow chaining
  return Pathname
end

-- parent() and child() return pathname to allow chaining
local function PATH_MethodChild (Pathname, Name)
  -- Retrieve data
  local Elements = Pathname
  -- Append
  append(Elements, Name)
  -- Return value and allow chaining
  return Pathname
end

-- setname() replaces the last element, return pathname to allow chaining
local function PATH_MethodSetName (Pathname, Name)
  -- local data
  local Elements    = Pathname
  local LastIndex   = #Elements
  -- Replace the last element
  if (LastIndex >= 1) then
    Elements[LastIndex] = Name
  else
    -- Empty path: equivalent to "." so we add the name
    append(Elements, Name)
  end
  -- Return value and allow chaining
  return Pathname
end

local function PATH_MethodRemoveElement (Pathname, StartIndex, EndIndex)
  -- Remove one or multiple elements
  local LastIndex = (EndIndex or StartIndex)
  local Index     = StartIndex
  while (Index <= LastIndex) do
    remove(Pathname, StartIndex)
    Index = (Index + 1)
  end
  -- Return value and allow chaining
  return Pathname
end

local function PATH_MethodGetName (Pathname)
  -- Retrieve data
  local Elements    = Pathname
  local LastIndex   = #Elements
  local LastElement = Elements[LastIndex]
  local Name
  -- Handle root
  if PATH_IsSpecial(LastElement) then
    if (LastElement[1] == "UNC") then
      Name = format("%s/%s", LastElement[2], LastElement[3])
    else
      Name = LastElement[2] -- drive letter or nil for Linux's root
    end
  else
    Name = LastElement
  end
  -- Extract basename and extension
  local Basename
  local Extension
  if Name then
    Basename  = (match(Name, "^(.+)%.[^%.]+$") or Name)
    Extension = match(Name, "^.+(%.[^%.]+)$")
    if Extension then
      Extension = sub(Extension, 2) -- drop the "." of ".txt"
    end
  end
  -- Return value
  return Name, Basename, Extension
end

local function PATH_MethodClone (Pathname)
  local NewPathname = {}
  for Index = 1, #Pathname do
    append(NewPathname, Pathname[Index])
  end
  setmetatable(NewPathname, PATH_Metatable)
  -- Return value and allow chaining
  return NewPathname
end

local function PATH_MethodIsAbsolute (Pathname)
  local FirstElement = Pathname[1]
  local Result       = PATH_IsSpecial(FirstElement)
  return Result
end

local function PATH_MethodIsRelative (Pathname)
  local Result = (not PATH_MethodIsAbsolute(Pathname))
  return Result
end

local function PATH_MethodDepth (Pathname)
  return #Pathname
end

local function PATH_MethodToString (Pathname)
  local Result = PATH_MethodConvert(Pathname, "native")
  return Result
end

local function PATH_MethodConcat (LeftPath, RightPath)
  -- local data
  local LeftMetatable  = getmetatable(LeftPath)
  local RightMetatable = getmetatable(RightPath)
  -- Validate inputs
  assert((LeftMetatable  == PATH_Metatable), format("Wrong type: got %s expected pathname", type(LeftMetatable)))
  assert((RightMetatable == PATH_Metatable), format("Wrong type: got %s expected pathname", type(RightMetatable)))
  -- Merge elements
  local MergedElements = {}
  local LeftElements   = LeftPath
  local RightElements  = RightPath
  for Index = 1, #LeftElements do
    append(MergedElements, LeftElements[Index])
  end
  for Index = 1, #RightElements do
    append(MergedElements, RightElements[Index])
  end
  -- Attach metatable
  setmetatable(MergedElements, PATH_Metatable)
  -- Return value
  return MergedElements
end

local PATH_MetatableImpl = {
  -- METATABLE_LuaDefinedMethods
  __tostring = PATH_MethodToString,
  __concat   = PATH_MethodConcat,
  -- METATABLE_UserDefinedMethods
  __index = {
    parent       = PATH_MethodParent,
    child        = PATH_MethodChild,
    setname      = PATH_MethodSetName,
    remove       = PATH_MethodRemoveElement,
    getdirectory = PATH_MethodGetDirectory,
    getname      = PATH_MethodGetName,
    clone        = PATH_MethodClone,
    convert      = PATH_MethodConvert,
    isabsolute   = PATH_MethodIsAbsolute,
    isrelative   = PATH_MethodIsRelative,
    depth        = PATH_MethodDepth
  }
}
PATH_Metatable = PATH_MetatableImpl

-- Simple constructor: create pathname from string
-- Don't support multiple strings/pathnames
local function PATH_NewPathnameObject (Pathname)
  -- Normalize path: use Linux forward slashes not Windows backslashes
  local NormalizedPath = PATH_InternalPathname(Pathname)
  -- Parse pathname
  local Elements, Absolute = PATH_SplitPathString(NormalizedPath)
  local ResolvedElements   = PATH_ResolveElements(Elements, Absolute)
  -- Attach metatable
  setmetatable(ResolvedElements, PATH_Metatable)
  -- Return value
  return ResolvedElements
end

-- Versatile constructor: can create pathname from string
-- Or from list of strings/pathname that would be appened together
-- Note that it does not care about multiple ROOT
-- An empty string is ignored: newpathname("", "a.lua") is "a.lua"
local function PATH_NewPathname (...)
  -- local data
  local Count = select("#", ...)
  local Parts = {}
  -- Iterate over arguments
  for Index = 1, Count do
    local Argument = select(Index, ...)
    local Type     = type(Argument)
    if (Type == "string") and (Argument ~= "") then
      append(Parts, Argument)
    elseif (Type == "table") then
      local Metatable = getmetatable(Argument)
      if (Metatable == PATH_Metatable) then
        -- Append all elements from the existing pathname
        for ElementIndex = 1, #Argument do
          local Element = Argument[ElementIndex]
          if PATH_IsSpecial(Element) then
            PATH_AppendSpecialElements(Parts, Element)
          else
            append(Parts, Element)
          end
        end
      end
    end
  end
  -- Join parts
  local FullPath = concat(Parts, PATH_InternalSeparator)
  -- Create pathname object
  local Result = PATH_NewPathnameObject(FullPath)
  -- Return value
  return Result
end

--------------------------------------------------------------------------------
-- HIGH LEVEL BUFFER IMPLEMENTATION                                           --
--------------------------------------------------------------------------------

-- This buffer is hard to implement in its own file "buffer.lua" because ZIP
-- extraction needs NewBuffer and at this stage PACKAGE.SEARCHERS function is
-- not yet available.

local GetPageSize       = libffi.getpagesize
local RawNewBuffer      = RawBuffer.newbuffer
local RawGetCapacity    = RawBuffer.getcapacity
local RawEnsureCapacity = RawBuffer.ensurecapacity
local RawFreeBuffer     = RawBuffer.freebuffer
local RawGetBufferData  = RawBuffer.getbufferdata
local RawReadBuffer     = RawBuffer.read
local RawWriteBuffer    = RawBuffer.write

local function BUFFER_MethodGarbage (Buffer)
  -- Retrieve data
  local RawBuffer = Buffer.RawBuffer
  -- Call C API
  RawFreeBuffer(RawBuffer)
end

-- It's important to provide a GetCapacity so that the API users could double
-- the size of the underlying buffer
local function BUFFER_GetCapacity (Buffer)
  -- Retrieve data
  local RawBuffer = Buffer.RawBuffer
  -- Call C API
  local BufferCapacity = RawGetCapacity(RawBuffer)
  -- Return value
  return BufferCapacity
end

local function BUFFER_MethodEnsureCapacity (Buffer, SizeInBytes)
  -- Retrieve data
  local RawBuffer = Buffer.RawBuffer
  -- Call C API
  local NewRawBuffer = RawEnsureCapacity(RawBuffer, SizeInBytes)
  -- Update pointer
  Buffer.RawBuffer = NewRawBuffer
end

local function BUFFER_GetData (Buffer, Offset)
  -- Retrieve data
  local RawBuffer  = Buffer.RawBuffer
  local NewPointer = RawGetBufferData(RawBuffer, Offset)
  -- Return value
  return NewPointer
end

local function BUFFER_MethodRead (BufferObject, IndexStart, IndexEnd)
  -- Call raw C binding
  local RawBuf = BufferObject.RawBuffer
  local Result = RawReadBuffer(RawBuf, IndexStart, IndexEnd)
  return Result
end

local function BUFFER_MethodWrite (BufferObject, Data, Index)
  -- Handle default values
  local RealIndex = (Index or 1)
  -- Write the buffer
  local RawBuf = BufferObject.RawBuffer
  local Result = RawWriteBuffer(RawBuf, Data, RealIndex)
  -- Return value
  return Result
end

local BUFFER_Metatable = {
  -- METATABLE_LuaDefinedMethods
  __gc = BUFFER_MethodGarbage,
  -- METATABLE_UserDefinedMethods
  __index = {
    getcapacity    = BUFFER_GetCapacity,
    ensurecapacity = BUFFER_MethodEnsureCapacity,
    getpointer     = BUFFER_GetData,
    read           = BUFFER_MethodRead,
    write          = BUFFER_MethodWrite,
  }
}

-- Buffer is lightuserdata, allowing to be shared accross threads if needed
-- Cons: need manual memory management
local function NewBuffer (Capacity)
  -- Create the buffer on the C side
  local BufferPointer = RawNewBuffer(Capacity)
  -- Create a new Lua object
  local NewBufferObject = {
    RawBuffer = BufferPointer
  }
  -- Attach methods
  setmetatable(NewBufferObject, BUFFER_Metatable)
  -- Return value
  return NewBufferObject
end

--------------------------------------------------------------------------------
-- MINIZIP HANDLING                                                           --
--------------------------------------------------------------------------------

-- For simplicity we store ZIP_File as a global variable

-- Reuse buffer for reading ZIP file contents
local ZIP_Filename = INIT_Arg[1] -- the executable always embed a ZIP file
local PAGE_SIZE    = GetPageSize()
local ZIP_Buffer   = NewBuffer(PAGE_SIZE)
local ZIP_Stream   = mz_stream_os_create()
local ZIP_File     = mz_zip_create()
local ZIP_OpenCode = mz_stream_os_open(ZIP_Stream, ZIP_Filename, MZ_OPEN_MODE_READ)

if (ZIP_OpenCode == MZ_OK) then
  ZIP_OpenCode = mz_zip_open(ZIP_File, ZIP_Stream, MZ_OPEN_MODE_READ)
end

assert((ZIP_OpenCode == MZ_OK), format("Failed to open ZIP file: %s (mz error %d)", ZIP_Filename, ZIP_OpenCode))

local function ZIP_ExtractFile (FileInfo)
  -- local data
  local Result = mz_zip_entry_read_open(ZIP_File)
  local FileContent
  -- Extract file content
  if (Result == MZ_OK) then
    local SizeInBytes = mz_zip_file_get_uncompressed_size(FileInfo)
    -- Read the entire file content
    if (SizeInBytes > 0) then
      -- Ensure our buffer has enough capacity for the entire file
      ZIP_Buffer:ensurecapacity(SizeInBytes)
      -- The buffer might have moved in memory
      local BufferData = ZIP_Buffer:getpointer()
      -- Read the entire file
      local BytesRead = mz_zip_entry_read(ZIP_File, BufferData, SizeInBytes)
      if (BytesRead == SizeInBytes) then
        FileContent = ZIP_Buffer:read(1, BytesRead)
      end
    elseif (SizeInBytes == 0) then
      FileContent = ""
    end
    -- Close entry
    mz_zip_entry_close(ZIP_File)
  end
  -- Return value
  return FileContent
end

local function INIT_ZipLoadFile (ZipEntryName)
  -- local data
  local Result    = mz_zip_goto_first_entry(ZIP_File)
  local Continue  = (Result == MZ_OK)
  local FileFound = false
  local FileContent
  -- Process files while we have more files and haven't found our target
  while Continue and (not FileFound) do
    -- Get current file information
    local FileInfo, ErrorString = mz_zip_entry_get_info(ZIP_File)
    -- Check entry
    if FileInfo and (mz_zip_file_get_filename(FileInfo) == ZipEntryName) then
      FileContent = ZIP_ExtractFile(FileInfo)
      FileFound   = true
    else
      -- Move to next file
      Result = mz_zip_goto_next_entry(ZIP_File)
      -- Error handling
      if (Result == MZ_END_OF_LIST) then
        Continue = false -- Normal end of file list
      elseif (Result ~= MZ_OK) then
        Continue = false -- Error occurred
      end
    end
  end
  -- Return the file content
  return FileContent
end

--------------------------------------------------------------------------------
-- PROVIDE ID (1,2,3,..) AND REUSE THEM FOR TCC VIRTUAL FILE DESCRIPTORS      --
--------------------------------------------------------------------------------

local NextId  = 1
local FreeIds = {}

local function GetNewId ()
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

local function ReleaseId (Id)
  append(FreeIds, Id)
end

--------------------------------------------------------------------------------
-- UNIFIED I/O LAYER                                                          --
--------------------------------------------------------------------------------

-- Unified I/O: handle both ZIP and FileSystem

-- Global table to store file information for TCC virtual I/O
local UioFiles = {}

-- File open flags constants
local O_RDONLY = 0
local O_WRONLY = 1
local O_RDWR   = 2
local O_APPEND = 8
local O_CREAT  = 64
local O_TRUNC  = 512   -- Needed by tcc_write_elf_file
local O_BINARY = 32768 -- Needed by tcc_write_elf_file

local function UIO_Open (Filename, Flags, Mode)
  -- local variables
  local Result
  -- Handle defaults
  local FileMode
  if (Mode == nil) or (Mode == 0) then
    FileMode = INIT_DEFAULT_MODE
  else
    FileMode = Mode
  end
  -- Check if writing
  local CanWrite = (((Flags & O_WRONLY) ~= 0) or ((Flags & O_RDWR) ~= 0))
  -- Virtual paths: tcc data and embedded ZIP resources (readonly)
  if (not CanWrite) then
    local FileContent
    local FileName
    -- Map the filesystem path to ZIP entry path
    -- COMEXE-RUNTIME/include/<path> -> comexe/include/<path>
    -- COMEXE-RUNTIME/lib/<path>     -> comexe/lib/<path>
    -- The filenames coming from TCC typically use / even on Windows
    if STRING_HasPrefix(Filename, COMEXE_RUNTIME_PREFIX) then
      local WantedFilename = STRING_RemovePrefix(Filename, COMEXE_RUNTIME_PREFIX)
      -- Support relative paths like "../math.h"
      local LooksRelative = STRING_Contains(WantedFilename, "/../")
        or STRING_Contains(WantedFilename, "/./")
        or STRING_HasPrefix(WantedFilename, "../")
        or STRING_HasPrefix(WantedFilename, "./")
      local UsedFilename
      if LooksRelative then
        UsedFilename = PATH_NewPathname(WantedFilename):convert("internal")
      else
        UsedFilename = WantedFilename
      end
      FileName    = Filename
      FileContent = INIT_ZipLoadFile(format("comexe/%s", UsedFilename))
      -- Resources: user files requested by TCC (like headers)
    elseif STRING_HasPrefix(Filename, COMEXE_RESOURCE_PREFIX) then
      -- Warning: INIT_LoadResource not available here
      FileName    = STRING_RemovePrefix(Filename, COMEXE_RESOURCE_PREFIX)
      FileContent = Runtime.loadresource(FileName, "AUTO")
    end
    -- Register the virtual file
    if FileContent then
      -- File found in ZIP, create file descriptor
      local NewFd = GetNewId()
      UioFiles[NewFd] = {
        FileType = "ZIP", -- Read-only
        Filename = FileName,
        Contents = FileContent,
        Position = 1,
        Flags    = Flags
      }
      Result = NewFd
    elseif FileName then
      Result = -ENOENT -- A virtual path that does not exist
    end
  end
  -- If not found, try filesystem
  if (Result == nil) then
    local fd = fs_open(Filename, Flags, FileMode)
    if fd then
      -- Native file descriptor
      local NewFd = GetNewId()
      UioFiles[NewFd] = {
        FileType  = "FILESYSTEM",
        Filename  = Filename,
        RealFd    = fd,
        Flags     = Flags
      }
      Result = NewFd
    else
      Result = -ENOENT -- No such file or directory
    end
  end
  -- Return value
  return Result
end

local function UIO_Read (fd, SizeInBytes)
  local File = UioFiles[fd]
  local Result
  if File then
    -- ZIP
    local FileType = File.FileType
    if (FileType == "ZIP") then
      if (SizeInBytes == 0) then
        Result = ""
      else
        local FileContents   = File.Contents
        local Position       = File.Position
        local RemainingBytes = ((#FileContents - Position) + 1)
        if (RemainingBytes <= 0) then
          Result = ""
        else
          local ActualReadCount = min(SizeInBytes, RemainingBytes)
          local IndexStart      = Position
          local IndexEnd        = (IndexStart + ActualReadCount - 1)
          local ReadData        = sub(FileContents, IndexStart, IndexEnd)
          -- Update position
          File.Position = (Position + ActualReadCount)
          -- Result
          Result = ReadData
        end
      end
    -- Filesystem
    elseif (FileType == "FILESYSTEM") then
      local FsFileDescriptor  = File.RealFd
      local Data, ErrorString = fs_read(FsFileDescriptor, SizeInBytes, -1)
      if Data then
        Result = Data
      else
        Result = -EIO -- ERROR INPUT/OUTPUT
      end
    else
      Result = -EBADF -- Should not happen
    end
  else
    Result = -EBADF -- Bad file descriptor
  end
  -- Return value
  return Result
end

local function UIO_Write (fd, Data)
  local File = UioFiles[fd]
  local Result
  if File then
    -- ZIP
    local FileType = File.FileType
    if (FileType == "ZIP") then
      Result = -EACCES -- Permission denied: ZIP files are read-only
    elseif (FileType == "FILESYSTEM") then
      -- Filesystem
      local FsFileDescriptor          = File.RealFd
      local BytesWritten, ErrorString = fs_write(FsFileDescriptor, Data, -1)
      if BytesWritten then
        Result = BytesWritten
      else
        Result = -EIO -- ERROR INPUT/OUTPUT
      end
    else
      Result = -EBADF -- Should not happen
    end
  else
    Result = -EBADF -- Bad file descriptor
  end
  -- Return value
  return Result
end

local function UIO_Lseek (fd, offset, whence)
  local File = UioFiles[fd]
  local Result
  if File then
    local FileType = File.FileType
    -- ZIP
    if (FileType == "ZIP") then
      local OldPosition = File.Position
      local NewPosition
      if (whence == 0) then -- SEEK_SET
        NewPosition = (offset + 1)
      elseif (whence == 1) then -- SEEK_CUR
        NewPosition = (OldPosition + offset)
      elseif (whence == 2) then -- SEEK_END
        NewPosition = (#File.Contents + offset + 1)
      else
        Result = -ESPIPE -- Illegal seek (invalid whence)
      end
      if (Result ~= -ESPIPE) then
        -- Set new position to valid range [1:FileSize]
        File.Position = max(1, min(NewPosition, (#File.Contents + 1)))
        Result = (File.Position - 1)
      end
    -- Filesystem
    elseif (FileType == "FILESYSTEM") then
      local FsFileDescriptor         = File.RealFd
      local NewPosition, ErrorString = fs_lseek(FsFileDescriptor, offset, whence)
      if NewPosition then
        Result = NewPosition
      else
        Result = -ESPIPE -- Illegal seek (invalid whence)
      end
    else
      Result = -EBADF -- Bad file descriptor
    end
  else
    Result = -EBADF -- Bad file descriptor
  end
  -- Return value
  return Result
end

local function UIO_Close (fd)
  local File = UioFiles[fd]
  local Result
  if File then
    -- Filesystem
    if (File.FileType == "FILESYSTEM") then
      local FsFileDescriptor = File.RealFd
      local Success          = fs_close(FsFileDescriptor)
      if Success then
        Result = 0
      else
        Result = -EBADF -- Bad file descriptor
      end
      -- Handle ZIP FD
    else
      Result = 0
    end
    -- Clean up
    UioFiles[fd] = nil
    ReleaseId(fd)
  else
    Result = -EBADF -- Bad file descriptor
  end
  -- Return value
  return Result
end

local function UIO_Dup (fd)
  local File = UioFiles[fd]
  local Result
  if File then
    -- New file
    local NewFile = {
      Contents = File.Contents, -- Share the same content (if ZIP)
      Position = File.Position, -- Copy current position
      Flags    = File.Flags,    -- Copy flags
      Filename = File.Filename, -- Copy filename for reference
      FileType = File.FileType  -- Copy file type
    }
    -- Duplicate OS file descriptor if present
    local Success  = true
    local FileType = File.FileType
    if (FileType == "FILESYSTEM") then
      local FsFileDescriptor = File.RealFd
      local DupFd            = fs_dup(FsFileDescriptor)
      if DupFd then
        NewFile.RealFd = DupFd
      else
        Success = false
      end
    end
    if Success then
      -- Duplicate the file entry
      local NewFd = GetNewId()
      UioFiles[NewFd] = NewFile
      Result = NewFd
    else
      Result = -EBADF -- Bad file descriptor
    end
  else
    Result = -EBADF -- Bad file descriptor
  end
  -- Return value
  return Result
end

local UIO_PUBLIC_API = {
  open  = UIO_Open,
  write = UIO_Write,
  read  = UIO_Read,
  close = UIO_Close,
  lseek = UIO_Lseek,
  dup   = UIO_Dup,
}

-- UIO functions available from require("com.uio")
-- Mainly for TCC
package.preload["com.uio"] = function () return UIO_PUBLIC_API end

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
      local ScriptPath = PATH_NewPathname(Script)
      if ScriptPath:isabsolute() then
        RootDir = ScriptPath:getdirectory("native")
      else
        local ScriptDir = ScriptPath:getdirectory("internal")
        if (ScriptDir ~= "") then
          local Directory = format("%s%s%s", CurrentDirectory, PATH_InternalSeparator, ScriptDir)
          RootDir = PATH_NativePathname(Directory)
        end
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
      Content = INIT_ZipLoadFile(Filename)
    end
    Index = (Index + 1)
  end
  -- Return value
  return Content
end

local function INIT_GetRelativePath (RelativePath)
  local RootDirectory = INIT_RootDir
  local AbsolutePath  = format("%s%s%s", RootDirectory, PATH_InternalSeparator, RelativePath)
  local NativePath    = PATH_NativePathname(AbsolutePath)
  return NativePath
end

--------------------------------------------------------------------------------
-- LUA PACKAGE.SEARCHERS                                                      --
--------------------------------------------------------------------------------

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
local COMEXE_FS_PATH_String   = PATH_NativePathname(COMEXE_FS_PATH_Internal)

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
    Content = INIT_ZipLoadFile(ZipEntry)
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
local ExePathname  = PATH_NewPathnameObject(ExeFilename)
local ExeDirectory = ExePathname:getdirectory("native")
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
Runtime.newpathname     = PATH_NewPathname
Runtime.newbuffer       = NewBuffer
Runtime.slice           = INIT_ArraySlice
Runtime.hasprefix       = STRING_HasPrefix
Runtime.removeprefix    = STRING_RemovePrefix
Runtime.contains        = STRING_Contains
Runtime.readfile        = INIT_ReadFile
Runtime.writefile       = INIT_WriteFile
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

-- Start gc as it was stopped by C side while building state
collectgarbage("restart")

--------------------------------------------------------------------------------
-- RUN THREAD MAIN CODE                                                       --
--------------------------------------------------------------------------------

local Thread   = require("com.thread")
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

require(ModuleToLoad)

if ZIP_File then
  mz_zip_close(ZIP_File)
  mz_zip_delete(ZIP_File)
  ZIP_File = nil
end

if ZIP_Stream then
  mz_stream_os_close(ZIP_Stream)
  mz_stream_os_delete(ZIP_Stream)
  ZIP_Stream = nil
end
