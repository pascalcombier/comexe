/*----------------------------------------------------------------------------*
 * PROJECT  ComEXE                                                            *
 * FILENAME platform.c                                                        *
 * CONTENT  platform-dependant + malloc/realloc/calloc routines               *
 *----------------------------------------------------------------------------*
 * Copyright (c) 2020-2026 Pascal COMBIER                                     *
 * This source code is licensed under the MIT license (see the LICENSE file). *
 * SPDX-License-Identifier: MIT                                               *
 *----------------------------------------------------------------------------*/

/*============================================================================*/
/* MAKEHEADERS PUBLIC INTERFACE                                               */
/*============================================================================*/

#if MKH_INTERFACE

/*---------*/
/* HEADERS */
/*---------*/

#include <stddef.h>  /* size_t */
#include <stdbool.h> /* bool   */

#endif

/*============================================================================*/
/* IMPLEMENTATION HEADERS                                                     */
/*============================================================================*/

#include <stdio.h>   /* fprintf */
#include <stdlib.h>  /* exit    */
#include <stdbool.h> /* bool    */
#include <mimalloc.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>         /* _isatty */
#include <combaseapi.h> /* CoInitializeEx, CoUninitialize */
#else
#include <unistd.h>
#include <sys/mman.h>
#endif

/*============================================================================*/
/* PLATFORM DEPENDANT                                                         */
/*============================================================================*/

size_t PLAT_GetPageSizeInBytes ()
{
#ifdef _WIN32
  SYSTEM_INFO SystemInfo;
  GetSystemInfo(&SystemInfo);
  return SystemInfo.dwPageSize;
#else
  long PageSizeInBytes = sysconf(_SC_PAGESIZE);
  return PageSizeInBytes;
#endif
}

int PLAT_IsAtty (int FileDescriptor)
{
#ifdef _WIN32
  return _isatty(FileDescriptor);
#else
  return isatty(FileDescriptor);
#endif
}

void PLAT_ThreadInitalize ()
{
#ifdef _WIN32
  /* COINIT_APARTMENTTHREADED is important to have both IUP and COM working
   * properly when together in the same thread
   *
   * COINIT_DISABLE_OLE1DDE is recommended in Microsoft ShellExecute
   * documentation (disable OLE1 DDE)
   */
  CoInitializeEx(NULL, (COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE));
#endif
}

void PLAT_ThreadDeinitialize ()
{
#ifdef _WIN32
  CoUninitialize();
#endif
}

/*============================================================================*/
/* SUPPORT FOR JIT                                                            */
/*============================================================================*/

void *PLAT_VirtualAlloc (size_t SizeInBytes)
{
#ifdef _WIN32
  void *Pointer = VirtualAlloc(NULL,
                               SizeInBytes,
                               (MEM_COMMIT | MEM_RESERVE),
                               PAGE_READWRITE);
#else
  void *Pointer = mmap(NULL,
                       SizeInBytes,
                       (PROT_READ | PROT_WRITE),
                       (MAP_PRIVATE | MAP_ANONYMOUS),
                       -1,
                       0);
  if (Pointer == MAP_FAILED)
  {
    Pointer = NULL;
  }
#endif
  return Pointer;
}

bool PLAT_VirtualProtect (void *Pointer, size_t SizeInBytes)
{
#ifdef _WIN32
  DWORD OldProtect; /* VirtualProtect's parameter can't be NULL */
  bool  Success = (VirtualProtect(Pointer, SizeInBytes, PAGE_EXECUTE_READ, &OldProtect) != 0);
#else
  bool Success = (mprotect(Pointer, SizeInBytes, (PROT_READ | PROT_EXEC)) == 0);
#endif
  return Success;
}

void PLAT_VirtualFlush (void *Pointer, size_t SizeInBytes)
{
#ifdef _WIN32
  FlushInstructionCache(GetCurrentProcess(), Pointer, SizeInBytes);
#else
  (void)Pointer;     /* unused parameter */
  (void)SizeInBytes; /* unused parameter */
#endif
}

void PLAT_VirtualFree (void *Pointer, size_t SizeInBytes)
{
#ifdef _WIN32
  (void)SizeInBytes; /* unused parameter */
  VirtualFree(Pointer, 0, MEM_RELEASE);
#else
  munmap(Pointer, SizeInBytes);
#endif
}

/*============================================================================*/
/* MIMALLOC ALLOCATOR                                                         */
/*============================================================================*/

void *PLAT_SafeAlloc0 (size_t Count, size_t ObjectSizeInBytes)
{
  void *Buffer = mi_calloc(Count, ObjectSizeInBytes);

  if (Buffer == NULL)
  {
    fprintf(stderr, "memory allocation failed (%zu bytes)\n", ObjectSizeInBytes);
    exit(1);
  }

  return Buffer;
}

void *PLAT_SafeRealloc (void *Object, size_t ObjectSizeInBytes)
{
  void *NewBlock = mi_realloc(Object, ObjectSizeInBytes);

  if (NewBlock == NULL)
  {
    fprintf(stderr, "memory reallocation failed (%zu bytes)\n", ObjectSizeInBytes);
    exit(1);
  }

  return NewBlock;
}

void PLAT_Free (void *Object)
{
  mi_free(Object);
}

char *PLAT_StrDup (const char *String)
{
  return mi_strdup(String);
}
