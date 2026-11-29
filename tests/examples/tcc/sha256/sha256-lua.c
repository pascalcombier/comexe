/*============================================================================*/
/* INFORMATION                                                                */
/*============================================================================*/

/* Lua binding for the SHA-256 implementation in sha256.c. */

/*============================================================================*/
/* IMPLEMENTATION HEADERS                                                     */
/*============================================================================*/

#include <lua.h>
#include <lauxlib.h>
#include "sha256.h"

/*============================================================================*/
/* INTERFACE THIRD-PARTY SHA CODE WITH LUA                                    */
/*============================================================================*/

int Sha256 (lua_State *LuaState)
{
  SHA256_CTX         Context;
  BYTE               Digest[SHA256_BLOCK_SIZE];
  char               HexBuffer[65];
  static const char  HexDigits[] = "0123456789abcdef";
  size_t             SizeInBytes;
  const char        *Data;
  unsigned int       Offset;

  Data = luaL_checklstring(LuaState, 1, &SizeInBytes);

  /* Compute sha256 */
  sha256_init(&Context);
  sha256_update(&Context, (const BYTE *)Data, SizeInBytes);
  sha256_final(&Context, Digest);

  /* Convert to hex string */
  for (Offset = 0; Offset < SHA256_BLOCK_SIZE; Offset++)
  {
    HexBuffer[(Offset * 2) + 0] = HexDigits[(Digest[Offset] >> 4) & 0x0F];
    HexBuffer[(Offset * 2) + 1] = HexDigits[ Digest[Offset]       & 0x0F];
  }

  /* Final NUL */
  HexBuffer[64] = 0;

  lua_pushlstring(LuaState, HexBuffer, 64);

  return 1; /* Number of values returned on the stack */
}
