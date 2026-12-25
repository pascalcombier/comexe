--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local format = string.format
local find   = string.find
local sub    = string.sub
local match  = string.match
local gmatch = string.gmatch
local gsub   = string.gsub
local append = table.insert
local remove = table.remove
local concat = table.concat

--------------------------------------------------------------------------------
-- LOCAL DATA                                                                 --
--------------------------------------------------------------------------------

local PATH_NativeSeparator   = sub(package.config, 1, 1)
local PATH_InternalSeparator = "/"

local PATH_TARGET_SEPARATORS = {
  native   = PATH_NativeSeparator,
  internal = PATH_InternalSeparator,
  linux    = PATH_InternalSeparator,
  windows  = "\\",
}

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local function STRING_HasPrefix (String, Prefix)
  return (find(String, Prefix, 1, true) == 1)
end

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

-- Internal pathnames always use "/"
-- On Windows both "/" and "\" are valid path separators
local PATH_InternalPathname
local PATH_NativePathname

if (PATH_NativeSeparator == "/") then
  local function IdentityFunction (Pathname)
    return Pathname
  end
  PATH_InternalPathname = IdentityFunction
  PATH_NativePathname   = IdentityFunction
else
  PATH_InternalPathname = function (Pathname)
    return gsub(Pathname, PATH_NativeSeparator, PATH_InternalSeparator)
  end
  PATH_NativePathname = function (Pathname)
    return gsub(Pathname, PATH_InternalSeparator, PATH_NativeSeparator)
  end
end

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
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  newpathname = PATH_NewPathname,
}

return PUBLIC_API
