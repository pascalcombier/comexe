local Runtime = require("com.runtime")

local ElapsedMs = Runtime.getelapsedms()
print(string.format("Startup time: %.3f ms", ElapsedMs))
