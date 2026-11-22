local Runtime = require("com.runtime")
local webview = require("com.webview2")
local win32   = require("com.win32")

-- Try to load WebView2Loader.dll
local InitSuccess, InitErrorString = webview.init()
if (not InitSuccess) then
  win32.messagebox(nil, InitErrorString, "Application Error", "OK", "ERROR")
  os.exit(1)
end

-- Read the HTML code from file (dev) or from executable (production)
local Html = Runtime.loadresource("test-win32-webview2-gl.html")
if (not Html) then
  win32.messagebox(nil, "Failed to load test-win32-webview2-gl.html", "Application Error", "OK", "ERROR")
  os.exit(1)
end

local Javascript = Runtime.loadresource("test-win32-webview2-gl.js")
if (not Javascript) then
  win32.messagebox(nil, "Failed to load test-win32-webview2-gl.js", "Application Error", "OK", "ERROR")
  os.exit(1)
end

local Fullscreen = false

-- WebView event callback
local function WebViewEventHandler (WebView, UiEvent)
  if (UiEvent == "ready") then
    -- The page is ready: run the WebGL script
    WebView:execute(Javascript)
  elseif (UiEvent == "toggle") then
    Fullscreen = (not Fullscreen)
    WebView:setfullscreen(Fullscreen)
  elseif (UiEvent == "exit") then
    WebView:close()
  end
end

-- New webview window
local WebView = webview.new(Html, WebViewEventHandler)
WebView:show()

-- Wait for all the windows to be closed by the user
webview.runloop()
webview.cleanup()
