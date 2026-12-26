--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local ffi = require("comexe.ffi")

local NULL           = ffi.NULL
local int32_t        = ffi.int32_t
local virtualalloc   = ffi.virtualalloc
local virtualprotect = ffi.virtualprotect
local virtualflush   = ffi.virtualflush
local virtualfree    = ffi.virtualfree
local writememory    = ffi.writememory
local importfunction = ffi.importfunction

--------------------------------------------------------------------------------
-- TEST                                                                       --
--------------------------------------------------------------------------------

-- x86-64: mov eax, 0xCAFE ; ret
local PAGE_SIZE = 4096
local CODE      = "\xB8\xFE\xCA\x00\x00\xC3"

local Memory = virtualalloc(PAGE_SIZE)
assert(Memory ~= NULL)
writememory(Memory, 0, CODE)

local ProtectSuccess = virtualprotect(Memory, PAGE_SIZE)
assert(ProtectSuccess)

virtualflush(Memory, PAGE_SIZE)

local Function = importfunction(Memory, int32_t)
local Result   = Function()

assert(Result == 0xCAFE)

virtualfree(Memory, PAGE_SIZE)
