/*============================================================================*/
/* INFORMATION                                                                */
/*============================================================================*/

/* Lua binding for the SHA-256 implementation in sha256.c.
 *
 * Usage:
 *   local Context = Library.Sha256New()
 *   Library.Sha256Update(Context, "data-chunk-1")
 *   Library.Sha256Update(Context, "data-chunk-2")
 *   Library.Sha256Update(Context, "data-chunk-3")
 *   local Digest = Library.Sha256Final(Context)
 *   Library.Sha256Free(Context)
 */

/*============================================================================*/
/* HEADERS                                                                    */
/*============================================================================*/

#include <lua.h>     /* lua_pushlightuserdata, lua_touserdata, lua_pushlstring */
#include <lauxlib.h> /* luaL_error, luaL_checklstring */
#include <stdlib.h>  /* malloc, free */

#include "sha256.h"

/*============================================================================*/
/* PRIVATE FUNCTIONS                                                          */
/*============================================================================*/

static void FormatHexDigest (const BYTE Digest[], char Output[])
{
  static const char HexDigits[] = "0123456789abcdef";
  unsigned int      Offset;

  for (Offset = 0; Offset < SHA256_BLOCK_SIZE; Offset++)
  {
    Output[(Offset * 2) + 0] = HexDigits[(Digest[Offset] >> 4) & 0x0F];
    Output[(Offset * 2) + 1] = HexDigits[ Digest[Offset]       & 0x0F];
  }

  Output[SHA256_BLOCK_SIZE * 2] = 0;
}

/*============================================================================*/
/* INTERFACE THIRD-PARTY SHA CODE WITH LUA                                    */
/*============================================================================*/

int Sha256New (lua_State *LuaState)
{
  SHA256_CTX *Context = malloc(sizeof(SHA256_CTX));

  if (Context != NULL)
  {
    sha256_init(Context);
    lua_pushlightuserdata(LuaState, Context);
  }
  else
  {
    luaL_error(LuaState, "cannot allocate SHA-256 context");
  }

  return 1; /* Number of values returned on the stack */
}

int Sha256Update (lua_State *LuaState)
{
  SHA256_CTX *Context = lua_touserdata(LuaState, 1);
  const char *Data;
  size_t      SizeInBytes;

  Data = luaL_checklstring(LuaState, 2, &SizeInBytes);
  
  sha256_update(Context, (const BYTE *)Data, SizeInBytes);

  return 0; /* Number of values returned on the stack */
}

int Sha256Final (lua_State *LuaState)
{
  SHA256_CTX *Context = lua_touserdata(LuaState, 1);
  BYTE        Digest[SHA256_BLOCK_SIZE];
  char        HexBuffer[(SHA256_BLOCK_SIZE * 2) + 1];

  sha256_final(Context, Digest);
  FormatHexDigest(Digest, HexBuffer);
  lua_pushlstring(LuaState, HexBuffer, (SHA256_BLOCK_SIZE * 2));

  return 1; /* Number of values returned on the stack */
}

int Sha256Free (lua_State *LuaState)
{
  SHA256_CTX *Context = lua_touserdata(LuaState, 1);

  free(Context);

  return 0; /* Number of values returned on the stack */
}
