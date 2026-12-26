--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local RawBuffer = require("comexe.raw.buffer")

local RawNewBuffer      = RawBuffer.newbuffer
local RawGetCapacity    = RawBuffer.getcapacity
local RawEnsureCapacity = RawBuffer.ensurecapacity
local RawFreeBuffer     = RawBuffer.freebuffer
local RawGetBufferData  = RawBuffer.getbufferdata
local RawReadBuffer     = RawBuffer.read
local RawWriteBuffer    = RawBuffer.write

--------------------------------------------------------------------------------
-- METHODS                                                                    --
--------------------------------------------------------------------------------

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
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  newbuffer = NewBuffer,
}

return PUBLIC_API
