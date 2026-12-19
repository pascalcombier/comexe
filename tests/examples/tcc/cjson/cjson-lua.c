/*============================================================================*/
/* INFORMATION                                                                */
/*============================================================================*/

/* Lua binding for cJSON.c from Dave Gamble (MIT)
 *
 * Usage:
 *   Library.CjsonInit()
 *   local JsonInputString  = [[{"items": [1, 2, 3]}]]
 *   local LuaValue         = Library.CjsonDecode(JsonInputString)
 *   local JsonOutputString = Library.CjsonEncode(LuaValue)
 *
 * A parse error returns nil and an error message.
 */

/*============================================================================*/
/* HEADERS                                                                    */
/*============================================================================*/

#include <lua.h>     /* lua_pushnil, lua_createtable, lua_rawset, lua_rawseti */
#include <lauxlib.h> /* luaL_checkstring, luaL_error */

#include "cJSON.h"

/*============================================================================*/
/* DECLARATIONS                                                               */
/*============================================================================*/

/* Need to be pre-declared */
static cJSON *ToCjsonValue (lua_State *LuaState, int Index);

/* Automatically provided by tcc.lua */
extern void *mi_malloc (size_t SizeInBytes);
extern void  mi_free   (void *Pointer);

/*============================================================================*/
/* PRIVATE FUNCTIONS                                                          */
/*============================================================================*/

static void PushCjsonValue (lua_State *LuaState, const cJSON *Item)
{
  const cJSON *Child;
  int          Index;
  int          BaseType;

  if (Item == NULL)
  {
    lua_pushnil(LuaState);
  }
  else
  {
    BaseType = (Item->type & 0xFF); /* base type byte[0], flags in byte[1] */

    switch (BaseType)
    {
    case cJSON_NULL:
      lua_pushnil(LuaState);
      break;
    case cJSON_False:
      lua_pushboolean(LuaState, 0);
      break;
    case cJSON_True:
      lua_pushboolean(LuaState, 1);
      break;
    case cJSON_Number:
      lua_pushnumber(LuaState, Item->valuedouble);
      break;
    case cJSON_String:
    case cJSON_Raw:
      lua_pushstring(LuaState, Item->valuestring);
      break;
    case cJSON_Array:
      Index = 1;
      lua_createtable(LuaState, cJSON_GetArraySize(Item), 0);
      cJSON_ArrayForEach(Child, Item)
      {
        PushCjsonValue(LuaState, Child);
        lua_rawseti(LuaState, -2, Index);
        Index = (Index + 1);
      }
      break;
    case cJSON_Object:
      lua_createtable(LuaState, 0, cJSON_GetArraySize(Item));
      cJSON_ArrayForEach(Child, Item)
      {
        lua_pushstring(LuaState, Child->string);
        PushCjsonValue(LuaState, Child);
        lua_rawset(LuaState, -3);
      }
      break;
    default:
      lua_pushnil(LuaState);
      break;
    }
  }
}

static cJSON *ToCjsonTable (lua_State *LuaState, int Index, lua_Integer Length)
{
  cJSON_bool  IsArray = (Length > 0);
  int         AbsoluteIndex;
  cJSON      *Item;

  /* Handle both positive and negative indexes */
  if (Index >= 0)
  {
    AbsoluteIndex = Index;
  }
  else
  {
    AbsoluteIndex = (lua_gettop(LuaState) + Index + 1);
  }

  /* Create array or object */
  if (IsArray)
  {
    Item = cJSON_CreateArray();
  }
  else
  {
    Item = cJSON_CreateObject();
  }

  /* Copy values */
  if (Item != NULL)
  {
    lua_pushnil(LuaState);
    while (lua_next(LuaState, AbsoluteIndex) != 0)
    {
      if (IsArray)
      {
        cJSON_AddItemToArray(Item,
                             ToCjsonValue(LuaState, -1));
      }
      else
      {
        cJSON_AddItemToObject(Item,
                              lua_tostring(LuaState, -2),
                              ToCjsonValue(LuaState, -1));
      }
      lua_pop(LuaState, 1);
    }
  }

  return Item;
}

static cJSON *ToCjsonValue (lua_State *LuaState, int Index)
{
  int         Type = lua_type(LuaState, Index);
  lua_Integer Length;
  cJSON      *Item;

  switch (Type)
  {
  case LUA_TNIL:
    Item = cJSON_CreateNull();
    break;
  case LUA_TBOOLEAN:
    Item = cJSON_CreateBool(lua_toboolean(LuaState, Index));
    break;
  case LUA_TNUMBER:
    Item = cJSON_CreateNumber(lua_tonumber(LuaState, Index));
    break;
  case LUA_TSTRING:
    Item = cJSON_CreateString(lua_tostring(LuaState, Index));
    break;
  case LUA_TTABLE:
    lua_len(LuaState, Index);
    Length = lua_tointeger(LuaState, -1);
    lua_pop(LuaState, 1);
    Item = ToCjsonTable(LuaState, Index, Length);
    break;
  default:
    Item = cJSON_CreateNull();
    break;
  }

  return Item;
}

/*============================================================================*/
/* INTERFACE THIRD-PARTY CJSON WITH LUA                                       */
/*============================================================================*/

/* Optional: activate the mimalloc */
int CjsonInit (lua_State *LuaState)
{
  cJSON_Hooks Hooks;

  Hooks.malloc_fn = mi_malloc;
  Hooks.free_fn   = mi_free;

  cJSON_InitHooks(&Hooks);

  return 0; /* Number of values returned on the stack */
}

int CjsonDecode (lua_State *LuaState)
{
  const char *JsonString = luaL_checkstring(LuaState, 1);
  cJSON      *Root       = cJSON_Parse(JsonString);

  if (Root != NULL)
  {
    PushCjsonValue(LuaState, Root);
    lua_pushnil(LuaState);
    cJSON_Delete(Root);
  }
  else
  {
    lua_pushnil(LuaState);
    lua_pushstring(LuaState, "invalid JSON");
  }

  return 2; /* Number of values returned on the stack */
}

int CjsonEncode (lua_State *LuaState)
{
  cJSON *Item       = ToCjsonValue(LuaState, 1);
  char  *JsonString = NULL;

  if (Item != NULL)
  {
    JsonString = cJSON_PrintUnformatted(Item);
    cJSON_Delete(Item);
  }

  if (JsonString != NULL)
  {
    lua_pushstring(LuaState, JsonString);
    cJSON_free(JsonString);
  }
  else
  {
    luaL_error(LuaState, "cannot encode value");
  }

  return 1; /* Number of values returned on the stack */
}
