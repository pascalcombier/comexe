local Runtime = require("comexe.runtime")
local webview = require("comexe.webview2")
local win32   = require("comexe.win32")

-- Try to load WebView2Loader.dll
local InitSuccess, InitErrorString = webview.init()
if (not InitSuccess) then
  win32.messagebox(nil, InitErrorString, "Application Error", "OK", "ERROR")
  os.exit(1)
end

-- Read the HTML code from file (dev) or from executable (production)
local Html = Runtime.loadresource("test-win32-webview2.html")
if (not Html) then
  win32.messagebox(nil, "Failed to load test-win32-webview2.html", "Application Error", "OK", "ERROR")
  os.exit(1)
end

local WindowCount = 1

local function PaneEventHandler (Pane, UiEvent)
  if (UiEvent == "hello") then
    local NewEvent = { type = "alert", text = "Hello from Lua!" }
    Pane:send(NewEvent)
  elseif (UiEvent == "new") then
    WindowCount = (WindowCount + 1)
    local Child = webview.new()
    Child:addpane(Html, PaneEventHandler, WindowCount)
    Child:show()
  elseif (UiEvent == "ready") then
    -- Update title (we could have use Pane:send instead of Pane:execute)
    local Count  = Pane:getuserdata()
    local JsCode = string.format("document.title = 'WebView2 Hello - %d'", Count)
    Pane:execute(JsCode)
  elseif (UiEvent == "exit") then
    Pane:getwindow():close()
  end
end

-- New window with its main pane
local Window = webview.new()
Window:addpane(Html, PaneEventHandler, WindowCount)
Window:show()

-- Wait for all the windows to be closed by the user
webview.runloop()
webview.cleanup()
