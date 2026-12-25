--------------------------------------------------------------------------------
-- INFORMATION                                                                --
--------------------------------------------------------------------------------

-- This module provide a kind of "overlay" for the classic C functions
-- open/read/write/close. This is used by lua-libtcc-module.c. By design tcc
-- simply use the standard functions that use the file system.
--
-- But in ComEXE, the tcc resources like header or object files are stored in
-- the embedded ZIP that is appened to the executable. This UIO is designed to
-- allow tcc (patched tcc) to use embedded resources.

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local Runtime  = require("com.runtime")
local Pathname = require("com.pathname")
local uv       = require("luv")

local format = string.format
local sub    = string.sub
local append = table.insert
local remove = table.remove
local min    = math.min
local max    = math.max

local zipload      = Runtime.zipload
local hasprefix    = Runtime.hasprefix
local removeprefix = Runtime.removeprefix
local contains     = Runtime.contains
local newpathname  = Pathname.newpathname
local fs_open      = uv.fs_open
local fs_read      = uv.fs_read
local fs_write     = uv.fs_write
local fs_lseek     = uv.fs_lseek
local fs_close     = uv.fs_close
local fs_dup       = uv.fs_dup

--------------------------------------------------------------------------------
-- GLOBALS AND CONSTANTS                                                      --
--------------------------------------------------------------------------------

local INIT_DEFAULT_MODE      = tonumber("600", 8)
local COMEXE_RUNTIME_PREFIX  = "COMRAD-RUNTIME-V2/"
local COMEXE_RESOURCE_PREFIX = "COMEXE-RESOURCE/"

local ENOENT =  2
local EIO    =  5
local EBADF  =  9
local EACCES = 13
local ESPIPE = 29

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

--------------------------------------------------------------------------------
-- ID PROVIDER                                                                --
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
    if hasprefix(Filename, COMEXE_RUNTIME_PREFIX) then
      local WantedFilename = removeprefix(Filename, COMEXE_RUNTIME_PREFIX)
      -- Support relative paths like "../math.h"
      local LooksRelative = contains(WantedFilename, "/../")
        or contains(WantedFilename, "/./")
        or hasprefix(WantedFilename, "../")
        or hasprefix(WantedFilename, "./")
      local UsedFilename
      if LooksRelative then
        UsedFilename = newpathname(WantedFilename):convert("internal")
      else
        UsedFilename = WantedFilename
      end
      FileName    = Filename
      FileContent = zipload(format("comexe/%s", UsedFilename))
      -- Resources: user files requested by TCC (like headers)
    elseif hasprefix(Filename, COMEXE_RESOURCE_PREFIX) then
      -- Warning: INIT_LoadResource not available here
      FileName    = removeprefix(Filename, COMEXE_RESOURCE_PREFIX)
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

--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  open  = UIO_Open,
  write = UIO_Write,
  read  = UIO_Read,
  close = UIO_Close,
  lseek = UIO_Lseek,
  dup   = UIO_Dup,
}

return PUBLIC_API
