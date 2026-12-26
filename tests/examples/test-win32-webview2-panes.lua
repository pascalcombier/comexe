--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local webview = require("comexe.webview2")
local win32   = require("comexe.win32")

local format = string.format

--------------------------------------------------------------------------------
-- PANE CONTENT                                                               --
--------------------------------------------------------------------------------

local ToolbarHtml = [[
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>
  body {
    margin: 0;
    box-sizing: border-box;
    width: 100vw;
    height: 100vh;
    background: lightgray;
    border: 1px solid blue;
  }
  textarea {
    display: block;
    width: 100%;
    height: 100%;
    box-sizing: border-box;
    resize: none;
    border: none;
    outline: none;
  }
</style>
<script>
  <!-- JavaScript to Lua -->
  function PostEvent (Name) {
    window.chrome.webview.postMessage(JSON.stringify(Name))
  }
  <!-- Toggle fullscreen with the f key -->
  function OnKeyDown (Event) {
    if (Event.key === 'f') PostEvent('toggle')
  }
  document.addEventListener('keydown', OnKeyDown)
  <!-- Auto-exit after 10 seconds -->
  setTimeout(function () { PostEvent('exit') }, 10000)
</script>
</head>
<body>
  <textarea>toolbar</textarea>
</body>
</html>
]]

local ContentHtml = [[
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
  <title>ComEXE Browser - Phase 0</title>
<style>
  body {
    margin: 0;
    box-sizing: border-box;
    width: 100vw;
    height: 100vh;
    background: lightgray;
    border: 1px solid green;
  }
  textarea {
    display: block;
    width: 100%;
    height: 100%;
    box-sizing: border-box;
    resize: none;
    border: none;
    outline: none;
  }
</style>
</head>
<body>
  <textarea id="size">main size</textarea>
  <script>
    <!-- JavaScript to Lua -->
    function PostEvent (Name) {
      window.chrome.webview.postMessage(JSON.stringify(Name))
    }
    function OnKeyDown (Event) {
      if (Event.key === 'f') PostEvent('toggle')
    }
    document.addEventListener('keydown', OnKeyDown)
    function UpdateSize () {
      document.getElementById('size').value =
        `main size ${window.innerWidth} x ${window.innerHeight}\nPress f to fullscreen`
    }
    window.onresize = UpdateSize
    UpdateSize()
  </script>
</body>
</html>
]]

--------------------------------------------------------------------------------
-- MAIN                                                                       --
--------------------------------------------------------------------------------

local InitSuccess, InitErrorString = webview.init()
assert(InitSuccess, InitErrorString)

local function OnMessage (Pane, UiEvent)
  if (UiEvent == "exit") then
    Pane:getwindow():close()
  elseif (UiEvent == "toggle") then
    local ParentWindow = Pane:getwindow()
    local Enabled      = (not ParentWindow:isfullscreen())
    ParentWindow:setfullscreen(Enabled)
  else
    print(format("[pane] %s", UiEvent))
  end
end

local Window  = webview.new()
local Content = Window:addpane(ContentHtml, OnMessage) -- added first for mainpane
local Toolbar = Window:addpane(ToolbarHtml, OnMessage)

local function Layout (Window, Width, Height)
  Toolbar:setbounds(0, 0, Width, 40)
  Content:setbounds(0, 40, Width, (Height - 40))
end

Window:setonresize(Layout)
Window:show()

webview.runloop()
webview.cleanup()
