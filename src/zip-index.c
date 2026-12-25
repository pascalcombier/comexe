/*----------------------------------------------------------------------------*
 * PROJECT  ComEXE                                                            *
 * FILENAME zip-index.c                                                       *
 * CONTENT  Cached archive index and entry reader for the executable ZIP      *
 *----------------------------------------------------------------------------*
 * Copyright (c) 2020-2026 Pascal COMBIER                                     *
 * This source code is licensed under the MIT license (see the LICENSE file). *
 * SPDX-License-Identifier: MIT                                               *
 *----------------------------------------------------------------------------*
 *
 * The performance of ZIP entry access is important because typical Lua programs
 * will call `require("my-lib")` that will trigger plenty of additional
 * `require` calls for their dependancies. Naive implementations make startup of
 * Lua programs slower than needed.
 *
 * zip-index.c implements an in-memory CACHE to access the embedded ZIP entries
 * in a fast way. We used to naively use Minizip functions to find ZIP entries
 * in init.lua. We now iterate over all the ZIP entries once at startup in
 * zip-index.c. We implement that cache in C and not in Lua because we want that
 * CACHE to be shared among all the lua_State (threads).
 *
 * ComEXE build system don't create archives with duplicated ZIP entry
 * names. But if the user creates ZIP archives with a custom tool, it might
 * happen and so we need to support that. If this happen we will only consider
 * the last entry in the ZIP central directory (the other will be omited by
 * INDEX_RemoveDuplicates).
 *
 * Naive Lua implementation was used until 0.0.16:
 * lua55ce.exe tests\measure-startup-time.lua
 * runs=50 dur=65036 min=1245 mean=1301 median=1272 max=1438 ms
 *
 * C implementation introducing zip-index.c from 0.0.17:
 * lua55ce.exe tests\measure-startup-time.lua
 * runs=50 dur=1937 min=36 mean=39 median=38 max=46 ms
 *
 * To be optimal INDEX_ENTRIES_INITIAL_CAPACITY shall match the number of
 * entries in the ZIP file. It will double size at runtime if needed.
 */

/*============================================================================*/
/* MAKEHEADERS PUBLIC INTERFACE                                               */
/*============================================================================*/

#if MKH_INTERFACE

/*---------*/
/* HEADERS */
/*---------*/

#include <stddef.h>  /* size_t  */
#include <stdbool.h> /* bool    */
#include <stdint.h>  /* uint8_t */

#endif

/*============================================================================*/
/* IMPLEMENTATION HEADERS                                                     */
/*============================================================================*/

#include <stdint.h> /* int32_t */
#include <stdlib.h> /* qsort   */
#include <string.h> /* memcpy  */

/* minizip-ng headers, mz.h must come first */
#include <mz.h>
#include <mz_strm.h>
#include <mz_strm_os.h>
#include <mz_strm_buf.h>
#include <mz_zip.h>

#include "comexe.h"

/*============================================================================*/
/* CONFIGURATION                                                              */
/*============================================================================*/

/* Number of entries in ZIP file, capacity will double if needed. For 0.0.17 the
 * initial ZIP contains around 400 entries */
#define INDEX_ENTRIES_INITIAL_CAPACITY 512

/* Size of the single buffer to read ZIP entry content, reused. Size doubled
 * when needed. */
#define INDEX_READ_BUFFER_INITIAL_SIZE 4096

/* Size of the buffer that contains all the ZIP entry names strings,separated by
 * NULL character. For 0.0.17 the initial needed size is around 22 KiB */
#define INDEX_STRINGS_BUFFER_INITIAL_SIZE 32768

/* Maximum number of bytes mz_zip_entry_read chunk read call */
#define INDEX_MAX_READ_CHUNK_SIZE (32 * 1024 * 1024)

/*============================================================================*/
/* PRIVATE MACROS                                                             */
/*============================================================================*/

#define INDEX_MIN(a, b) ((a) < (b) ? (a) : (b))

/*============================================================================*/
/* PRIVATE TYPES                                                              */
/*============================================================================*/

struct INDEX_Entry
{
  const char *Name;
  size_t      NameOffset;
  int64_t     Position; /* Absolute position in the central directory */
};

struct INDEX_EntryList
{
  struct INDEX_Entry *Entries;
  size_t              Count;
  size_t              Capacity;
  struct GB_Buffer   *StringsBuffer; /* Single memory block for entry names */
  size_t              StringsSizeInBytes;
};

struct INDEX_Reader
{
  void             *FileStream;   /* mz_stream_os_create()         */
  void             *Stream;       /* mz_stream_buffered_create()   */
  void             *Zip;          /* mz_zip_create()               */
  struct GB_Buffer *Buffer;       /* To extract ZIP entry contents */
  bool              StreamOpened; /* mz_stream_open() succeed      */
  bool              ZipOpened;    /* mz_zip_open() succeed         */
};

/*============================================================================*/
/* PRIVATE DATA                                                               */
/*============================================================================*/

/* Shared by all the threads, created at startup by INDEX_Initialize */
static const char             *INDEX_ArchivePath;
static struct INDEX_EntryList  INDEX_Entries;

static struct GB_Allocator INDEX_BufferAllocator =
{
  PLAT_SafeAlloc0,
  PLAT_Free,
  PLAT_SafeRealloc
};

/*============================================================================*/
/* ZIPINDEX STRINGS                                                           */
/*============================================================================*/

static size_t INDEX_StringAlloc (struct INDEX_EntryList *List,
                                 const char             *String,
                                 size_t                  StringLength)
{
  size_t  NeededCapacity = (List->StringsSizeInBytes + StringLength + 1);
  size_t  StringOffset   = List->StringsSizeInBytes;
  char   *Data;

  List->StringsBuffer = GB_EnsureCapacity(List->StringsBuffer, NeededCapacity);

  /* The memory address might have changed by GB_EnsureCapacity */
  Data = GB_GetData(List->StringsBuffer);

  /* Copy the string */
  memcpy(&Data[StringOffset], String, StringLength);
  Data[StringOffset + StringLength] = '\0';

  /* Update state */
  List->StringsSizeInBytes = (StringOffset + StringLength + 1);

  return StringOffset;
}

static const char *INDEX_StringGet (struct INDEX_EntryList *List,
                                    size_t                  StringOffset)
{
  const char *Data = GB_GetData(List->StringsBuffer);

  return &Data[StringOffset];
}

static void INDEX_FreeStrings (struct INDEX_EntryList *List)
{
  if (List->StringsBuffer != NULL)
  {
    GB_FreeBuffer(List->StringsBuffer);
    List->StringsBuffer      = NULL;
    List->StringsSizeInBytes = 0;
  }
}

/* Must be called when entries are no longer appened, and before the call the
 * qsort */
static void INDEX_ResolveEntryNames (struct INDEX_EntryList *List)
{
  size_t Offset;
  size_t NameOffset;

  for (Offset = 0; Offset < List->Count; Offset++)
  {
    /* NameOffset is the offset if the string in StringsBuffer */
    NameOffset = List->Entries[Offset].NameOffset;

    /* Just set the pointer, which is stable because no new entries */
    List->Entries[Offset].Name = INDEX_StringGet(List, NameOffset);
  }
}

/*============================================================================*/
/* PRIVATE HELPERS                                                            */
/*============================================================================*/

static bool STRING_Equals (const char *StringLeft, const char *StringRight)
{
  return (strcmp(StringLeft, StringRight) == 0);
}

/* Initial Capacity is 0, so all the allocations are centralized here */
static void INDEX_GrowEntries (struct INDEX_EntryList *List)
{
  size_t NewSizeInBytes;
  
  if (List->Capacity == 0)
  {
    List->Capacity = INDEX_ENTRIES_INITIAL_CAPACITY;
  }
  else
  {
    List->Capacity = (List->Capacity * 2);
  }

  NewSizeInBytes = (List->Capacity * sizeof(struct INDEX_Entry));
  List->Entries  = PLAT_SafeRealloc(List->Entries, NewSizeInBytes);
}

static void INDEX_AppendEntry (struct INDEX_EntryList *List,
                               const char             *Name,
                               size_t                  NameLength,
                               int64_t                 Position)
{
  size_t StringOffset;

  /* Resize if needed */
  if (List->Count >= List->Capacity)
  {
    INDEX_GrowEntries(List);
  }

  /* Allocate new string */
  StringOffset = INDEX_StringAlloc(List, Name, NameLength);

  /* Record the new entry */
  List->Entries[List->Count].NameOffset = StringOffset;
  List->Entries[List->Count].Position   = Position;
  List->Count++;
}

static void INDEX_FreeEntries (struct INDEX_EntryList *List)
{
  PLAT_Free(List->Entries);
  INDEX_FreeStrings(List);
}

/* Used for sorting using qsort */
static int INDEX_CompareEntries (const void *Left, const void *Right)
{
  const struct INDEX_Entry *LeftEntry  = Left;
  const struct INDEX_Entry *RightEntry = Right;
  
  int Result = strcmp(LeftEntry->Name, RightEntry->Name);

  if (Result == 0)
  {
    if (LeftEntry->Position > RightEntry->Position)
    {
      Result = -1;
    }
    else if (LeftEntry->Position < RightEntry->Position)
    {
      Result = 1;
    }
  }

  return Result;
}

static int INDEX_CompareByName (const void *Key, const void *Element)
{
  const char               *Name  = Key;
  const struct INDEX_Entry *Entry = Element;

  return strcmp(Name, Entry->Name);
}

static const struct INDEX_Entry *INDEX_FindEntry (const struct INDEX_EntryList *List,
                                                  const char                   *Name)
{
  return bsearch(Name,
                 List->Entries,
                 List->Count,
                 sizeof(struct INDEX_Entry),
                 INDEX_CompareByName);
}

static struct GB_Buffer *INDEX_NewBuffer (size_t SizeInBytes)
{
  return GB_NewBuffer(&INDEX_BufferAllocator, SizeInBytes, NULL);
}

static bool INDEX_OpenArchive (struct INDEX_Reader *Reader,
                               const char          *ArchivePath)
{
  bool Success;

  /* Create objects */
  Reader->Buffer     = INDEX_NewBuffer(INDEX_READ_BUFFER_INITIAL_SIZE);
  Reader->FileStream = mz_stream_os_create();
  Reader->Stream     = mz_stream_buffered_create();
  Reader->Zip        = mz_zip_create();

  mz_stream_set_base(Reader->Stream, Reader->FileStream);

  /* Try to open the ZIP */
  if (mz_stream_open(Reader->Stream, ArchivePath, MZ_OPEN_MODE_READ) == MZ_OK)
  {
    Reader->StreamOpened = true;
    Success = (mz_zip_open(Reader->Zip, Reader->Stream, MZ_OPEN_MODE_READ) == MZ_OK);
    Reader->ZipOpened = Success;
  }
  else
  {
    Success = false;
  }

  return Success;
}

static void INDEX_CloseArchive (struct INDEX_Reader *Reader)
{
  if (Reader->ZipOpened)
  {
    mz_zip_close(Reader->Zip);
    Reader->ZipOpened = false;
  }
  
  mz_zip_delete(&Reader->Zip);
  
  if (Reader->StreamOpened)
  {
    mz_stream_close(Reader->Stream);
    Reader->StreamOpened = false;
  }
  
  mz_stream_buffered_delete(&Reader->Stream);
  mz_stream_os_delete(&Reader->FileStream);
  
  if (Reader->Buffer != NULL)
  {
    GB_FreeBuffer(Reader->Buffer);
    Reader->Buffer = NULL;
  }
}

static bool INDEX_CollectEntries (struct INDEX_Reader    *Reader,
                                  struct INDEX_EntryList *List)
{
  int32_t      Result  = mz_zip_goto_first_entry(Reader->Zip);
  bool         Success = (Result == MZ_OK);
  mz_zip_file *FileInfo;
  int64_t      Position;

  while (Success && (Result == MZ_OK))
  {
    if (mz_zip_entry_get_info(Reader->Zip, &FileInfo) == MZ_OK)
    {
      /* Retrieve the absolute offset of the ZIP entry */
      Position = mz_zip_get_entry(Reader->Zip);
      
      INDEX_AppendEntry(List,
                        FileInfo->filename,
                        FileInfo->filename_size,
                        Position);
      
      Result = mz_zip_goto_next_entry(Reader->Zip);
    }
    else
    {
      Success = false;
    }
  }
  
  if (Success && (Result != MZ_END_OF_LIST))
  {
    Success = false;
  }

  return Success;
}

static const char *INDEX_ExtractEntry (struct INDEX_Reader      *Reader,
                                       const struct INDEX_Entry *Entry,
                                       size_t                   *ResultSize)
{
  char        *Content = NULL;
  int64_t      BytesRead;
  char        *Output;
  mz_zip_file *FileInfo;
  int64_t      SizeInBytes;
  int32_t      ReadSize;
  int32_t      Chunk;
  
  bool Success = ((mz_zip_goto_entry(Reader->Zip, Entry->Position) == MZ_OK)
                  && (mz_zip_entry_get_info(Reader->Zip, &FileInfo) == MZ_OK)
                  && (mz_zip_entry_read_open(Reader->Zip, 0, NULL) == MZ_OK));
  
  if (Success)
  {
    BytesRead   = 0;
    SizeInBytes = FileInfo->uncompressed_size;
    Success     = (SizeInBytes >= 0);
    
    if (Success && (SizeInBytes > 0))
    {
      /* Ensure buffer can read the entry contents */
      Reader->Buffer = GB_EnsureCapacity(Reader->Buffer, SizeInBytes);

      /* Pointer might have changed */
      Output = GB_GetData(Reader->Buffer);

      /* Read chunks */
      while (Success && (BytesRead < SizeInBytes))
      {
        ReadSize = INDEX_MIN((SizeInBytes - BytesRead), INDEX_MAX_READ_CHUNK_SIZE);
        Chunk    = mz_zip_entry_read(Reader->Zip, &Output[BytesRead], ReadSize);
        
        if (Chunk > 0)
        {
          BytesRead += Chunk;
        }
        else
        {
          Success = false;
        }
      }
    }
    
    if (mz_zip_entry_close(Reader->Zip) != MZ_OK)
    {
      Success = false;
    }
    
    if (Success)
    {
      *ResultSize = BytesRead;
      Content     = GB_GetData(Reader->Buffer);
    }
  }

  return Content;
}

/* A ZIP might have duplicated entry names. To remove the duplicates, we chosed
 * to keep only the first entry (highest offset, likely the last version of a
 * given ZIP entry). This function assumes that the List is sorted (1) by name
 * and (2) by decreasing offset */
static void INDEX_RemoveDuplicates (struct INDEX_EntryList *List)
{
  struct INDEX_Entry *Entries     = List->Entries;
  size_t              WriteOffset = 0;
  size_t              ReadOffset  = 0;
  const char         *EntryName;

  /* Remove duplicates: keep the first entry of each group of entries */
  while (ReadOffset < List->Count)
  {
    /* Copy current name */
    EntryName = Entries[ReadOffset].Name;

    /* Move to next entry */
    Entries[WriteOffset] = Entries[ReadOffset];
    WriteOffset++;
    ReadOffset++;

    /* Skip potential duplicated entries */
    while ((ReadOffset < List->Count)
           && STRING_Equals(Entries[ReadOffset].Name, EntryName))
    {
      ReadOffset++;
    }
  }

  /* Update count */
  List->Count = WriteOffset;
}

/* Build the sorted and de-duplicated entry list */
static bool INDEX_BuildEntryList (struct INDEX_Reader    *Reader,
                                  struct INDEX_EntryList *List)
{
  uint64_t EntryCount;
  bool     Success;

  Success = (mz_zip_get_number_entry(Reader->Zip, &EntryCount) == MZ_OK);

  if (Success)
  {
    Success = (EntryCount > 0);
  }

  if (Success)
  {
    List->StringsBuffer = INDEX_NewBuffer(INDEX_STRINGS_BUFFER_INITIAL_SIZE);
    Success = INDEX_CollectEntries(Reader, List);
  }

  if (Success)
  {
    /* Convert the offset to string pointers */
    INDEX_ResolveEntryNames(List);
    
    if (List->Count > 1)
    {
      qsort(List->Entries, List->Count, sizeof(struct INDEX_Entry), INDEX_CompareEntries);
      INDEX_RemoveDuplicates(List);
    }
  }

  return Success;
}

/*============================================================================*/
/* PUBLIC INTERFACE                                                           */
/*============================================================================*/

bool INDEX_Initialize (const char  *ArchivePath,
                       const char  *InitialEntryName,
                       uint8_t    **InitialBuffer,
                       size_t      *InitialSizeInBytes)
{
  struct INDEX_Reader       Reader  = {0};
  struct INDEX_EntryList    List    = {0};
  bool                      Success = INDEX_OpenArchive(&Reader, ArchivePath);
  const struct INDEX_Entry *Entry;
  const char               *Content;

  /* Build entry list and extract init.lua */
  if (Success)
  {
    Success = INDEX_BuildEntryList(&Reader, &List);
  }

  if (Success)
  {
    Entry   = INDEX_FindEntry(&List, InitialEntryName);
    Success = (Entry != NULL);
  }

  if (Success)
  {
    Content = INDEX_ExtractEntry(&Reader, Entry, InitialSizeInBytes);
    Success = (Content != NULL);
  }

  /* Here, we don't use strdup because the Content might not be NULL terminated
   * (binary files) */
  if (Success)
  {
    *InitialBuffer = PLAT_SafeAlloc0(1, *InitialSizeInBytes);
    memcpy(*InitialBuffer, Content, *InitialSizeInBytes);
  }

  INDEX_CloseArchive(&Reader);

  if (Success)
  {
    INDEX_ArchivePath = ArchivePath;
    INDEX_Entries     = List;
  }
  else
  {
    INDEX_FreeEntries(&List);
  }

  return Success;
}

struct INDEX_Reader *INDEX_OpenReader ()
{
  struct INDEX_Reader *Reader = PLAT_SafeAlloc0(1, sizeof(struct INDEX_Reader));
  bool                 Success;

  if (INDEX_ArchivePath != NULL)
  {
    Success = INDEX_OpenArchive(Reader, INDEX_ArchivePath);
  }
  else
  {
    Success = false;
  }

  if (!Success)
  {
    INDEX_CloseArchive(Reader);
    PLAT_Free(Reader);
    Reader = NULL;
  }

  return Reader;
}

const char *INDEX_ReadEntry (struct INDEX_Reader *Reader,
                             const char          *EntryName,
                             size_t              *ResultSize)
{
  const struct INDEX_Entry *Entry = INDEX_FindEntry(&INDEX_Entries, EntryName);
  const char               *Content;

  if (Entry != NULL)
  {
    Content = INDEX_ExtractEntry(Reader, Entry, ResultSize);
  }
  else
  {
    Content = NULL;
  }

  return Content;
}

void INDEX_CloseReader (struct INDEX_Reader *Reader)
{
  INDEX_CloseArchive(Reader);
  PLAT_Free(Reader);
}
