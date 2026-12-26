# WebView2 reference

* [Overview](#overview)
* [Initialization](#initialization)
* [Module API](#module-api)
  * [new](#new)
  * [runloop](#runloop)
* [Window objects](#window-objects)
* [Pane objects](#pane-objects)
* [Layout](#layout)
* [Event management](#event-management)
  * [JavaScript to Lua](#javascript-to-lua)
  * [Lua to JavaScript](#lua-to-javascript)
* [Window title](#window-title)
* [Drag and drop files](#drag-and-drop-files)
  * [Capturing the dropped files](#capturing-the-dropped-files)
  * [Reading the paths in Lua](#reading-the-paths-in-lua)
* [Advanced features](#advanced-features)
  * [JavaScript execution](#javascript-execution)
  * [DevTools Protocol access](#devtools-protocol-access)
  * [Recording screenshots](#recording-screenshots)

# Overview

This module provides an interface to [Microsoft's WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) for building **Windows GUI applications**.

**Features**

- Display Web pages
   - From HTML/CSS/JavaScript code
   - From an HTTP server
- Window management
   - Multiple windows, multiple WebView2 objects per window, user-defined layout
   - Window title mirrors the page's `document.title`
   - Drag and drop files
   - Fullscreen
- Advanced features
   - JavaScript execution
   - DevTools Protocol access
   - Recording screenshots

**Requirements**

- [WebView2 Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) must be installed
- `WebView2Loader.dll` must be resolvable (in the executable directory or in `PATH`)

# Initialization

`webview.init` must be called first:

```lua
local webview = require("comexe.webview2")
local win32   = require("comexe.win32")

local Success, ErrorString = webview.init("C:\\MyAppUserDataFolder")
if (not Success) then
  win32.messagebox(nil, ErrorString, "Application Error", "OK", "ERROR")
  os.exit(1)
end
```

The parameter is optional. When omitted, WebView2 stores [its data](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/user-data-folder) (sessions, cookies, etc) in a default location.

```lua
local Success, ErrorString = webview.init() -- data folder is created automatically: "program.exe.WebView2"
```

It is recommended to specify a writable directory, such as `%USERPROFILE%`. The default location is created next to the executable and can fail in write-protected directories such as `Program Files`.

# Module API

| Function            | Description                                       |
|---------------------|---------------------------------------------------|
| `webview.new()`     | Create a hidden empty **window object**           |
| `webview.runloop()` | Run the message loop until all windows are closed |
| `webview.cleanup()` | Unregister the window class after `runloop`       |

## new

Create a hidden empty window with `webview.new()`. The returned value is a [window object](#window-objects). Add panes with `Window:addpane(Content, OnMessage, UserData)`:

```lua
local Window = webview.new()
local Pane   = Window:addpane(Html, OnMessage, UserData)
Window:show()
```

## runloop

`webview.runloop()` runs the message loop until all windows are closed, then returns the exit code.

# Window objects

The value returned by `webview.new` is a window that can host one or more panes:

| Method                                  | Description                                                                           |
|-----------------------------------------|---------------------------------------------------------------------------------------|
| `show()`                                | Show the window (created hidden by `webview.new`)                                     |
| `close()`                               | Close the window and all its panes                                                    |
| `addpane(Content, OnMessage, UserData)` | Add a [pane](#pane-objects) to the window and return it                               |
| `removepane(Pane)`                      | Remove and destroy a pane                                                             |
| `setmainpane(Pane)`                     | Set the main pane: the window caption mirrors its `document.title`                    |
| `getclientsize()`                       | Return the width and height of the client area                                        |
| `setonresize(Callback)`                 | Set the function called when the window is resized: `Callback(Window, Width, Height)` |
| `setfullscreen(Enabled)`                | Enable or disable fullscreen                                                          |
| `isfullscreen()`                        | Return `true` when the window is fullscreen                                           |
| `gethwnd()`                             | Return the Win32 `HWND`                                                               |

`addpane(Content, OnMessage, UserData)`:

- `Content`
  - Standalone HTML/CSS/JS string (handwritten or output of [Node.js](https://nodejs.org/) or [bun](https://bun.sh))
  - A URI starting with `http://`, `https://` or `file://`
- `OnMessage`
  - Event handler, called with `OnMessage(Pane, UiEvent, AdditionalObjects)`
  - `UiEvent` is the JSON value posted by JavaScript
  - `AdditionalObjects` is `nil` or an array of pathnames, see [Drag and drop files](#drag-and-drop-files)
- `UserData`
  - Optional user value, retrievable with `Pane:getuserdata()`

Closing a window closes all its panes. Removing a pane never closes the window.

The page can enter or leave fullscreen with the [JavaScript Fullscreen API](https://developer.mozilla.org/en-US/docs/Web/API/Fullscreen_API). `Window:isfullscreen()` returns `true` when the window is fullscreen.

# Pane objects

A pane is a WebView2 created by `Window:addpane`:

| Method                               | Description                                                                                |
|--------------------------------------|--------------------------------------------------------------------------------------------|
| `setbounds(X, Y, Width, Height)`     | Move or resize                                                                             |
| `getwindow()`                        | Return the [window](#window-objects) hosting the pane                                      |
| `gethwnd()`                          | Return the Win32 `HWND` hosting the pane                                                   |
| `send(Message)`                      | Send a Lua object to the JavaScript side, see [Event management](#event-management)        |
| `execute(JavaScript, Callback)`      | Execute JavaScript in the page, see [JavaScript execution](#javascript-execution)          |
| `getuserdata()`                      | Return the `UserData` value passed to `addpane`                                            |
| `devtools(Method, Params, Callback)` | Call a DevTools Protocol method, see [DevTools Protocol access](#devtools-protocol-access) |
| `screenshot(Callback)`               | Capture the full page as a PNG, see [Recording screenshots](#recording-screenshots)        |

# Layout

A window with a single pane fills the client area automatically. A window with several panes needs its own layout:

```lua
local Window  = webview.new()
local Content = Window:addpane(ContentHtml, OnMessage)
local Toolbar = Window:addpane(ToolbarHtml, OnMessage)

local function Layout (Window, Width, Height)
  Toolbar:setbounds(0, 0, Width, 40)
  Content:setbounds(0, 40, Width, (Height - 40))
end

Window:setonresize(Layout)
Window:show()
```

The handler also runs when the window enters or leaves fullscreen. Use `Window:isfullscreen()` to adapt the layout. See [test-win32-webview2-panes.lua](../tests/examples/test-win32-webview2-panes.lua).

# Event management

## JavaScript to Lua

JavaScript posts an event with:

```javascript
window.chrome.webview.postMessage(JSON.stringify(Value))
```

Example:

```html
<button onclick="window.chrome.webview.postMessage(JSON.stringify('hello'))">Hello</button>
```

On the Lua side, the `OnMessage` handler receives the decoded value:

```lua
local function OnMessage (Pane, UiEvent)
  if (UiEvent == "hello") then
    print("The button was pressed")
  end
end
```

## Lua to JavaScript

The Lua side posts an event with:

```lua
Pane:send(Message)
```

`Message` is any Lua value (string, table, number). It is serialized to JSON with [dkjson](https://dkolf.de/dkjson-lua).

Example:

```lua
Pane:send({ type = "alert", text = "Hello from Lua!" })
```

On the JavaScript side, the page receives it through the `message` listener:

```javascript
window.chrome.webview.addEventListener('message', function (Event) {
  if (Event.data.type === 'alert') alert(Event.data.text)
})
```

The page reads the value from `Event.data`.

# Window title

The window caption mirrors the `document.title` of its main pane. The main pane is the first pane added, or the pane chosen with `Window:setmainpane(Pane)`.

To change it:

```lua
Pane:execute("document.title = 'New title'")
```

# Drag and drop files

The process starts in JavaScript with the `drop` event listener.

## Capturing the dropped files

JavaScript exposes only `name`, `size`, `type` and `lastModified`. To retrieve the pathname, post the file objects to the host with `postMessageWithAdditionalObjects`:

```javascript
zone.addEventListener('drop', function (Event) {
  // Do not open the dropped file in the page
  Event.preventDefault()
  // Like postMessage, but also carries File objects, so Lua can read their pathnames
  window.chrome.webview.postMessageWithAdditionalObjects(
    JSON.stringify({ type: "drop" }), Event.dataTransfer.files)
})
```

## Reading the paths in Lua

`OnMessage` receives an array of absolute pathnames in `AdditionalObjects`:

```lua
local function OnMessage (Pane, UiEvent, AdditionalObjects)
  if (AdditionalObjects) then
    print(AdditionalObjects[1]) -- for example: "C:\docs\README.md"
  end
end
```

`AdditionalObjects` is `nil` when no file was passed with the message.

# Advanced features

`Pane:send` and `OnMessage` are sufficient to build a GUI application.

Optional features:

- **JavaScript execution** - runs JavaScript in the page and returns the result, for example to read the DOM state
- **DevTools Protocol access** - calls Chrome DevTools Protocol methods
- **Recording screenshots** - captures the page content as an image

## JavaScript execution

`Pane:execute(JavaScript, Callback)` runs JavaScript in the page. `Callback` is optional.

Callback signature:

```
Callback(Pane, Result, ErrorString)
```

Example:

```lua
local function OnTitleResult (Pane, Result, ErrorString)
  if Result then
    print(Result) -- for example: "WebView2 Example"
  else
    print(ErrorString)
  end
end

Pane:execute("document.title", OnTitleResult)
```

## DevTools Protocol access

`Pane:devtools(Method, Params, Callback)` calls a [Chrome DevTools Protocol](https://chromedevtools.github.io/devtools-protocol/) method:

- `Method` is the CDP method name, for example `"Runtime.evaluate"`
- `Params` is an optional Lua table with the method parameters (default `{}`)

Callback signature:

```
Callback(Pane, Result, ErrorString)
```

Example:

```lua
local function OnEvaluateResult (Pane, Result, ErrorString)
  if Result then
    print(Result.result.value)
  else
    print(ErrorString)
  end
end

local EvalParameters = { expression = "document.title", returnByValue = true }

Pane:devtools("Runtime.evaluate", EvalParameters, OnEvaluateResult)
```

## Recording screenshots

`screenshot` is a specific use of [DevTools Protocol access](#devtools-protocol-access): it calls the [`Page.captureScreenshot`](https://chromedevtools.github.io/devtools-protocol/tot/Page/#method-captureScreenshot) method to capture the full page as a PNG image.

`Pane:screenshot(Callback)` captures the full page as PNG data, ready to be written to a file.

Callback signature:

```
Callback(Pane, PngImageData, ErrorString)
```

Example:

```lua
local function OnScreenshot (Pane, PngImageData, ErrorString)
  if PngImageData then
    local File = io.open("screenshot.png", "wb")
    if File then
      File:write(PngImageData)
      File:close()
    end
  else
    print(ErrorString)
  end
end

Pane:screenshot(OnScreenshot)
```
