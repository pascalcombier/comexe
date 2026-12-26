--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

-- Compile C code at runtime and import C Lua bindings to Lua. The imported
-- functions follow that signature:
--
-- Signature: int FunctionName (lua_State *LuaState);
--
-- This file is exclusively for that special use, for general purpose, just use
-- libtcc.
--
-- Compile multiple files
-- local Lib = tcc.loadresource({ "sha256.c", "sha256-lua.c" }, { "Sha256" })
-- Compile single file
-- local Lib = tcc.loadresource("demo.c", { LuaAdd = "Add" })
--
-- Use library
-- Lib.Sha256("abc")
--
-- Functions must be extern because get_symbol() cannot see a static function.
--
-- tcc.unload(Lib) to release the resources

--------------------------------------------------------------------------------
-- IMPORTS                                                                    --
--------------------------------------------------------------------------------

local LibTcc = require("libtcc")
local Ffi    = require("comexe.ffi")

local format = string.format

local add_file        = LibTcc.tcc_add_file
local compile_string  = LibTcc.tcc_compile_string
local get_symbol      = LibTcc.tcc_get_symbol
local relocate        = LibTcc.tcc_relocate
local delete_state    = LibTcc.tcc_delete
local importcfunction = Ffi.importcfunction
local getfunction     = Ffi.getfunction
local NULL            = Ffi.NULL

--------------------------------------------------------------------------------
-- SETUP MIMALLOC                                                             --
--------------------------------------------------------------------------------

local ReallocFunction = getfunction("mi_realloc")
local FreeFunction    = getfunction("mi_free")

if (ReallocFunction and FreeFunction) then
  LibTcc.tcc_set_allocator(ReallocFunction, FreeFunction)
end

--------------------------------------------------------------------------------
-- LOCAL DATA                                                                 --
--------------------------------------------------------------------------------

-- TCC state of each library created by tcc.loadresource or tcc.loadtext
local Libraries = {}

--------------------------------------------------------------------------------
-- INTEGRATION                                                                --
--------------------------------------------------------------------------------

-- Must match init.lua:COMEXE_RESOURCE_PREFIX to redirect to UIO
local RESOURCE_PREFIX = "COMEXE-RESOURCE/"

-- Put a special prefix so that it's intercepted by init.lua
local function MakeResourcePath (ResourceName)
  local UioResourcePath = format("%s%s", RESOURCE_PREFIX, ResourceName)
  return UioResourcePath
end

--------------------------------------------------------------------------------
-- PRIVATE FUNCTIONS                                                          --
--------------------------------------------------------------------------------

local function IsEmptyTable (Table)
  return (next(Table) == nil)
end

local function ValidateMapping (Mapping, FunctionName)
  assert((type(Mapping) == "table"),
    format("%s: mapping table expected", FunctionName))
  assert((not IsEmptyTable(Mapping)),
    format("%s: non-empty mapping table expected", FunctionName))
end

local MIMALLOC_FUNCTIONS = {
  "mi_malloc",
  "mi_free",
  "mi_realloc"
}

-- Create a TCC state with Lua API
local function CreateState ()
  -- Create objects
  local NewTccState = LibTcc.tcc_new()
  assert((NewTccState ~= NULL), "failed to create the TCC state")
  -- Compile to memory
  LibTcc.tcc_set_output_type(NewTccState, "memory")
  -- Import Lua API into NewTccState
  for SymbolName, SymbolAddress in pairs(LibTcc.tcc_get_lualib()) do
    LibTcc.tcc_add_symbol(NewTccState, SymbolName, SymbolAddress)
  end
  -- Import mimalloc into NewTccState
  for Index, FunctionName in ipairs(MIMALLOC_FUNCTIONS) do
    local SymbolAddress = getfunction(FunctionName)
    if SymbolAddress then
      LibTcc.tcc_add_symbol(NewTccState, FunctionName, SymbolAddress)
    end
  end
  -- Return value
  return NewTccState
end

local function NormalizeMapping (Mapping)
  local NewMapping = {}
  for Key, Value in pairs(Mapping) do
    if (type(Key) == "number") then
      -- Array-part: "Add" -> "Add"
      NewMapping[Value] = Value
    else
      -- Dict-part: "LuaAdd" -> "Add"
      NewMapping[Key] = Value
    end
  end
  return NewMapping
end

local function EnsureList (SingleValueOrList)
  -- Retrieve type name
  local InputType = type(SingleValueOrList)
  -- Validate inputs
  assert(((InputType == "string") or (InputType == "table")),
    "expected a resource name or a list of names")
  -- Transform inputs if needed
  local Result
  if (InputType == "table") then
    Result = SingleValueOrList
  else
    Result = { SingleValueOrList }
  end
  -- Validate inputs
  assert((#Result > 0), "expected at least one element")
  -- Return value
  return Result
end

-- Bind each C symbol into the library table
local function BindSymbols (Library, TccState, Mapping)
  local ErrorString
  local LuaName, CName = next(Mapping)
  while (LuaName ~= nil) and (ErrorString == nil) do
    -- Collect the pointer to the wanted C function
    local SymbolPointer = get_symbol(TccState, CName)
    if (SymbolPointer == NULL) then
      ErrorString = format("symbol not found: %s", CName)
    else
      -- Export the imported lua_CFunction
      Library[LuaName] = importcfunction(SymbolPointer)
      LuaName, CName = next(Mapping, LuaName)
    end
  end
  -- Evaluate success
  local Success = (ErrorString == nil)
  return Success, ErrorString
end

local function FinishLibrary (TccState, Mapping)
  -- Link
  local RelocateResult = relocate(TccState)
  if (RelocateResult ~= 0) then
    delete_state(TccState)
    error("link failed", 0)
  end
  -- Build the library object
  local NewLibrary = {}
  local NewMapping = NormalizeMapping(Mapping)
  -- Try to map the C symbols to Lua functions
  local Success, ErrorString = BindSymbols(NewLibrary, TccState, NewMapping)
  if (not Success) then
    delete_state(TccState)
    error(ErrorString, 0)
  end
  -- Make sure the library is not garbage-collected
  Libraries[NewLibrary] = TccState
  -- Return value
  return NewLibrary
end

--------------------------------------------------------------------------------
-- MAIN FUNCTIONS                                                             --
--------------------------------------------------------------------------------

-- Mapping between C names and Lua names
-- Array-part: { "Add" }          -> Add    = "Add"
-- Dict-part:  { LuaAdd = "Add" } -> LuaAdd = "Add"
local function LoadResource (ResourceName, Mapping)
  -- Validate inputs
  ValidateMapping(Mapping, "loadresource")
  -- Make sure we have a list of resources
  local ResourceNames = EnsureList(ResourceName)
  -- Create a new state
  local NewTccState = CreateState()
  -- Compile each resource
  for Index = 1, #ResourceNames do
    local Name   = ResourceNames[Index]
    local Path   = MakeResourcePath(Name)
    local Result = add_file(NewTccState, Path)
    if (Result ~= 0) then
      delete_state(NewTccState)
      error(format("compilation failed: %s", Name), 0)
    end
  end
  -- Link and bind
  local NewLibrary = FinishLibrary(NewTccState, Mapping)
  return NewLibrary
end

-- Same as loadresource, but C code as a Lua string
local function LoadText (Chunk, Mapping)
  -- Validate inputs
  ValidateMapping(Mapping, "loadtext")
  -- Make sure we have a list of chunks
  local ChunkList = EnsureList(Chunk)
  -- Create a new state
  local NewTccState = CreateState()
  -- Compile each chunk
  for Index = 1, #ChunkList do
    local Result = compile_string(NewTccState, ChunkList[Index])
    if (Result ~= 0) then
      delete_state(NewTccState)
      error(format("compilation failed for chunk %d", Index), 0)
    end
  end
  -- Link and bind
  local NewLibrary = FinishLibrary(NewTccState, Mapping)
  return NewLibrary
end

-- Unload will also delete the functions from the library
-- MyLib.MyFunction()
-- tcc.unload(MyLib)
-- MyLib.MyFunction is nil
--
-- Likely crash the program:
-- local F = MyLib.MyFunction
-- tcc.unload(MyLib)
-- F() -- jumps into deleted code
local function Unload (Library)
  local TccState = Libraries[Library]
  if TccState then
    -- Allow garbage collection
    Libraries[Library] = nil
    -- Remove all the mapped functions
    for LuaName in pairs(Library) do
      Library[LuaName] = nil
    end
    -- Release state
    delete_state(TccState)
  end
end

--------------------------------------------------------------------------------
-- PUBLIC API                                                                 --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  loadresource = LoadResource, -- compile C code from runtime.loadresource
  loadtext     = LoadText,     -- compile C code from a Lua string
  unload       = Unload,       -- Release created library
}

return PUBLIC_API
