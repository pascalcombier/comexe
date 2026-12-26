# Calling C from Lua with libtcc

* [Introduction](#introduction)
* [Preparation](#preparation)
  * [Requirements](#requirements)
  * [Example files](#example-files)
* [Running the example](#running-the-example)
* [Writing the C binding](#writing-the-c-binding)
  * [Headers](#headers)
  * [Function signature](#function-signature)
  * [Creating the context](#creating-the-context)
  * [Feeding data](#feeding-data)
  * [Finalizing](#finalizing)
  * [Freeing](#freeing)
* [Writing the Lua code](#writing-the-lua-code)
  * [Initialization](#initialization)
  * [Handling arguments](#handling-arguments)
  * [Loading the C code](#loading-the-c-code)
  * [Opening the input file](#opening-the-input-file)
  * [Hashing](#hashing)
  * [Cleanup](#cleanup)
* [Performance](#performance)
* [Going further](#going-further)

# Introduction

The example compiles C code at run time and calls it from Lua. TCC does not need to be installed: `comexe.tcc` loads TCC through `libtcc`, and the only requirement on the target machine is `libtcc.dll` on Windows, `libtcc.so` on Linux. No headers or build step are needed.

It shows how to integrate an existing C library into a Lua program. The [SHA-256 C implementation by Brad Conte](https://github.com/B-Con/crypto-algorithms) is used unchanged.

# Preparation

## Requirements

`libtcc` must be next to the executable:

| OS      | Files                        |
|---------|------------------------------|
| Windows | `lua55ce.exe` + `libtcc.dll` |
| Linux   | `lua55ce` + `libtcc.so`      |

## Example files

| File                                                                        | Author       | License       | Role                   |
|-----------------------------------------------------------------------------|--------------|---------------|------------------------|
| [sha256.c](https://github.com/B-Con/crypto-algorithms/blob/master/sha256.c) | Brad Conte   | Public domain | SHA-256 implementation |
| [sha256.h](https://github.com/B-Con/crypto-algorithms/blob/master/sha256.h) | Brad Conte   | Public domain | SHA-256 interface      |
| [sha256-lua.c](../tests/examples/tcc/sha256/sha256-lua.c)                   | ComEXE       | MIT           | C binding              |
| [example-sha256.lua](../tests/examples/tcc/sha256/example-sha256.lua)       | ComEXE       | MIT           | Lua code               |

# Running the example

Run the example from `tests/examples/tcc/sha256`:

```sh
> lua55ce example-sha256.lua ..\file.dat
3a6eb0790f39ac87c94f3856b2dd2c5d110e6811602261a9a923d3bb23adc8b7  ..\file.dat
```

# Writing the C binding

The binding `sha256-lua.c` makes the functions of `sha256.c` callable from Lua, using the standard [Lua C API](https://www.lua.org/manual/5.5/manual.html#4). It is an ordinary Lua C module.

The example uses three functions from the C library:

* `sha256_init` prepares the context
* `sha256_update` hashes a chunk of data
* `sha256_final` writes the digest

The binding defines one function for each, plus one to release the context.

## Headers

```c
#include <lua.h>     /* lua_pushlightuserdata, lua_touserdata, lua_pushlstring */
#include <lauxlib.h> /* luaL_error, luaL_checklstring */
#include <stdlib.h>  /* malloc, free */
```

The SHA-256 header:

```c
#include "sha256.h"
```

## Function signature

Each C function exported to Lua must be a [lua_CFunction](https://www.lua.org/manual/5.5/manual.html#lua_CFunction):

```c
typedef int (*lua_CFunction) (lua_State *L);
```

Exported functions cannot be `static` because `tcc_get_symbol` can only access external symbols.

For simplicity, the example skips the check on the value returned by `lua_touserdata`. Real code would raise an error when it is `NULL`.

## Creating the context

```c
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
```

## Feeding data

```c
int Sha256Update (lua_State *LuaState)
{
  SHA256_CTX *Context = lua_touserdata(LuaState, 1);
  const char *Data;
  size_t      SizeInBytes;

  Data = luaL_checklstring(LuaState, 2, &SizeInBytes);

  sha256_update(Context, (const BYTE *)Data, SizeInBytes);

  return 0; /* Number of values returned on the stack */
}
```

## Finalizing

`Sha256Final` returns the digest as a hexadecimal string:

```c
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
```

## Freeing

`Sha256Free` releases the context allocated by `Sha256New`:

```c
int Sha256Free (lua_State *LuaState)
{
  SHA256_CTX *Context = lua_touserdata(LuaState, 1);

  free(Context);

  return 0; /* Number of values returned on the stack */
}
```

The SHA-256 sources are untouched. The functions above are implemented in `sha256-lua.c`.

# Writing the Lua code

## Initialization

The code uses `comexe.tcc` to compile the C code, and `luv` to read the file in chunks:

```lua
local Tcc = require("comexe.tcc")
local uv  = require("luv")
```

## Handling arguments

For simplicity, the example takes a single file as its argument:

```lua
local InputFile = arg[1]
if (not InputFile) then
  print("usage: lua55ce example-sha256.lua <file>")
  os.exit(1)
end
```

## Loading the C code

```lua
local Library = Tcc.loadresource({ "sha256.c", "sha256-lua.c" },
  { "Sha256New", "Sha256Update", "Sha256Final", "Sha256Free" })

local ShaContext = Library.Sha256New()
```

`Tcc.loadresource` takes two arguments:

* the C resources to compile, in that order
* the names of functions to export

`Library` is a table of the exported functions:

| C function     | Lua field              |
|----------------|------------------------|
| `Sha256New`    | `Library.Sha256New`    |
| `Sha256Update` | `Library.Sha256Update` |
| `Sha256Final`  | `Library.Sha256Final`  |
| `Sha256Free`   | `Library.Sha256Free`   |

## Opening the input file

```lua
local File, OpenErrorString = uv.fs_open(InputFile, "r", 0)
if (not File) then
  FatalError("cannot open '%s': %s", InputFile, OpenErrorString)
end
```

## Hashing

```lua
while (not EOF) do
  local Data, ReadErrorString = uv.fs_read(File, CHUNK_SIZE)
  if Data then
    if (Data == "") then
      EOF = true
    else
      Library.Sha256Update(ShaContext, Data)
    end
  else
    uv.fs_close(File)
    FatalError("cannot read '%s': %s", InputFile, ReadErrorString)
  end
end

uv.fs_close(File)

local Digest = Library.Sha256Final(ShaContext)
```

## Cleanup

```lua
Library.Sha256Free(ShaContext)
```

Real code likely uses a [`metatable`](https://www.lua.org/manual/5.5/manual.html#2.4) with a `__gc` metamethod to call `Sha256Free` automatically.

The compiled code can also be unloaded:

```lua
Tcc.unload(Library)
```

After `Tcc.unload`, the functions in `Library` must not be used.

# Performance

Run the benchmark from the repository root:

```text
> lua55ce tests\examples\tcc\sha256\test-benchmark-sha256.lua
    lua     7.68 MiB/s
    tcc    66.52 MiB/s
mbedtls   259.76 MiB/s
```

| Implementation | Execution              | Source                                                                      | Author                | License                        |
|----------------|------------------------|-----------------------------------------------------------------------------|-----------------------|--------------------------------|
| `lua`          | interpreted            | [sha2.lua](https://github.com/Egor-Skriptunoff/pure_lua_SHA)                | Egor Skriptunoff      | MIT                            |
| `tcc`          | compiled at run time   | [sha256.c](https://github.com/B-Con/crypto-algorithms/blob/master/sha256.c) | Brad Conte            | Public domain                  |
| `mbedtls`      | compiled ahead of time | [mbedtls](https://github.com/Mbed-TLS/mbedtls)                              | Mbed TLS contributors | Apache-2.0 or GPL-2.0-or-later |

| Implementation | Throughput | vs Lua | Note                        |
|----------------|------------|--------|-----------------------------|
| `lua`          | 8 MiB/s    | 1x     | Pure-Lua SHA-2              |
| `tcc`          | 67 MiB/s   | 9x     | `sha256.c`, no optimization |
| `mbedtls`      | 260 MiB/s  | 34x    | compiled with optimizations |

# Going further

A second example applies the same technique to [cJSON](https://github.com/DaveGamble/cJSON):

| File                                                                             | Author      | License | Role                     |
|----------------------------------------------------------------------------------|-------------|---------|--------------------------|
| [cJSON.c](https://github.com/DaveGamble/cJSON/blob/master/cJSON.c)               | Dave Gamble | MIT     | JSON parser              |
| [cJSON.h](https://github.com/DaveGamble/cJSON/blob/master/cJSON.h)               | Dave Gamble | MIT     | JSON interface           |
| [dkjson.lua](https://dkolf.de/dkjson-lua/)                                       | David Kolf  | MIT     | JSON encoder and decoder |
| [cjson-lua.c](../tests/examples/tcc/cjson/cjson-lua.c)                           | ComEXE      | MIT     | C binding for cJSON      |
| [test-benchmark-cjson.lua](../tests/examples/tcc/cjson/test-benchmark-cjson.lua) | ComEXE      | MIT     | Benchmark and validation |

Similar benchmark on JSON:

```text
> lua55ce tests\examples\tcc\cjson\test-benchmark-cjson.lua
Lua vs TCC
  lua encode     7.98 MiB/s
  tcc encode    13.14 MiB/s
  lua decode     5.78 MiB/s
  tcc decode    32.64 MiB/s
Lua+LPEG vs TCC
 lpeg encode     8.03 MiB/s
  tcc encode    12.76 MiB/s
 lpeg decode    12.56 MiB/s
  tcc decode    33.55 MiB/s
```
