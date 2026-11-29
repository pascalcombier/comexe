local Tcc = require("com.tcc")

-- Load C code and export C function Sha256
local Library = Tcc.loadresource({ "sha256.c", "sha256-lua.c" }, { "Sha256" })

-- Call the C function
local Digest = Library.Sha256("abc")

-- Print result
print(string.format("sha256('abc') = %s", Digest))

Tcc.unload(Lib)
