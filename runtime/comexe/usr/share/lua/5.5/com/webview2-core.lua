--------------------------------------------------------------------------------
-- MODULE                                                                     --
--------------------------------------------------------------------------------

local libffi  = require("com.ffi")
local win32   = require("com.win32")
local easycom = require("com.win32.easycom")
local runtime = require("com.runtime")
local Json    = require("dkjson")

-- For base64 screenshot decoding
local Mbedtls = require("mbedtls")
local Base64  = require("mbedtls.base64")

local append = table.insert
local remove = table.remove
local format = string.format
local match  = string.match

local JsonEncode = Json.encode
local JsonDecode = Json.decode

local utf8to16        = win32.utf8to16
local pointertostring = win32.pointertostring
local NULL            = libffi.NULL
local uint32          = libffi.uint32
local uint64          = libffi.uint64
local sint32          = libffi.sint32
local pointer         = libffi.pointer
local newinstance     = libffi.newinstance
local readvalue       = libffi.readvalue
local derefpointer    = libffi.derefpointer
local stringpointer   = libffi.stringpointer
local noop            = runtime.noop
local newinterface    = easycom.newinterface

--------------------------------------------------------------------------------
-- JSON performances                                                          --
--------------------------------------------------------------------------------

-- Request Json to use lpeg library
Json.use_lpeg()

--------------------------------------------------------------------------------
-- FFI IMPORTS                                                                --
--------------------------------------------------------------------------------

-- @BEGIN FfiHeader("BindWebview", "libffi", "webview2.h")
-- @OUTPUT
-- Constants
local COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC = 0
local E_FAIL = 2147500037
local E_NOINTERFACE = 2147500034
local S_OK = 0
-- Structures
local RECT
local COREWEBVIEW2_COLOR
local POINT
local ICoreWebView2EnvironmentVtbl
local ICoreWebView2ControllerVtbl
local ICoreWebView2Vtbl
local ICoreWebView2SettingsVtbl
local ICoreWebView2WebMessageReceivedEventArgsVtbl
local ICoreWebView2ObjectCollectionViewVtbl
local ICoreWebView2FileVtbl
-- Functions
local CreateCoreWebView2EnvironmentWithOptions
local GetAvailableCoreWebView2BrowserVersionString
-- Binding function
local function BindWebview (Library)
  RECT = libffi.newstructure("RECT",
    libffi.sint32, "left",
    libffi.sint32, "top",
    libffi.sint32, "right",
    libffi.sint32, "bottom"
  )
  COREWEBVIEW2_COLOR = libffi.newstructure("COREWEBVIEW2_COLOR",
    libffi.uint8, "A",
    libffi.uint8, "R",
    libffi.uint8, "G",
    libffi.uint8, "B"
  )
  POINT = libffi.newstructure("POINT",
    libffi.sint32, "x",
    libffi.sint32, "y"
  )
  ICoreWebView2EnvironmentVtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "CreateCoreWebView2Controller", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateWebResourceResponse", libffi.pointer, libffi.pointer, libffi.sint32, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_BrowserVersionString", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_NewBrowserVersionAvailable", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_NewBrowserVersionAvailable", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "CreateWebResourceRequest", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateCoreWebView2CompositionController", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateCoreWebView2PointerInfo", libffi.pointer, libffi.pointer },
    { libffi.uint32, "GetAutomationProviderForWindow", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_BrowserProcessExited", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_BrowserProcessExited", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "CreatePrintSettings", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_UserDataFolder", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_ProcessInfosChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ProcessInfosChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "GetProcessInfos", libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateContextMenuItem", libffi.pointer, libffi.pointer, libffi.pointer, libffi.sint32, libffi.pointer },
    { libffi.uint32, "CreateCoreWebView2ControllerOptions", libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateCoreWebView2ControllerWithOptions", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateCoreWebView2CompositionControllerWithOptions", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_FailureReportFolderPath", libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateSharedBuffer", libffi.pointer, libffi.uint64, libffi.pointer },
    { libffi.uint32, "GetProcessExtendedInfos", libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateWebFileSystemFileHandle", libffi.pointer, libffi.pointer, libffi.sint32, libffi.pointer },
    { libffi.uint32, "CreateWebFileSystemDirectoryHandle", libffi.pointer, libffi.pointer, libffi.sint32, libffi.pointer },
    { libffi.uint32, "CreateObjectCollection", libffi.pointer, libffi.sint32, libffi.pointer, libffi.pointer },
    { libffi.uint32, "CreateFindOptions", libffi.pointer, libffi.pointer },
  }
  ICoreWebView2ControllerVtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "get_IsVisible", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsVisible", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_Bounds", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_Bounds", libffi.pointer, RECT },
    { libffi.uint32, "get_ZoomFactor", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_ZoomFactor", libffi.pointer, libffi.double },
    { libffi.uint32, "add_ZoomFactorChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ZoomFactorChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "SetBoundsAndZoomFactor", libffi.pointer, RECT, libffi.double },
    { libffi.uint32, "MoveFocus", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "add_MoveFocusRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_MoveFocusRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_GotFocus", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_GotFocus", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_LostFocus", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_LostFocus", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_AcceleratorKeyPressed", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_AcceleratorKeyPressed", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_ParentWindow", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_ParentWindow", libffi.pointer, libffi.pointer },
    { libffi.uint32, "NotifyParentWindowPositionChanged", libffi.pointer },
    { libffi.uint32, "Close", libffi.pointer },
    { libffi.uint32, "get_CoreWebView2", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_DefaultBackgroundColor", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_DefaultBackgroundColor", libffi.pointer, COREWEBVIEW2_COLOR },
    { libffi.uint32, "get_RasterizationScale", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_RasterizationScale", libffi.pointer, libffi.double },
    { libffi.uint32, "get_ShouldDetectMonitorScaleChanges", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_ShouldDetectMonitorScaleChanges", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "add_RasterizationScaleChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_RasterizationScaleChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_BoundsMode", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_BoundsMode", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_AllowExternalDrop", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_AllowExternalDrop", libffi.pointer, libffi.sint32 },
  }
  ICoreWebView2Vtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "get_Settings", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_Source", libffi.pointer, libffi.pointer },
    { libffi.uint32, "Navigate", libffi.pointer, libffi.pointer },
    { libffi.uint32, "NavigateToString", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_NavigationStarting", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_NavigationStarting", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_ContentLoading", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ContentLoading", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_SourceChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_SourceChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_HistoryChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_HistoryChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_NavigationCompleted", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_NavigationCompleted", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_FrameNavigationStarting", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_FrameNavigationStarting", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_FrameNavigationCompleted", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_FrameNavigationCompleted", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_ScriptDialogOpening", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ScriptDialogOpening", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_PermissionRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_PermissionRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_ProcessFailed", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ProcessFailed", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "AddScriptToExecuteOnDocumentCreated", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "RemoveScriptToExecuteOnDocumentCreated", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "ExecuteScript", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "CapturePreview", libffi.pointer, libffi.sint32, libffi.pointer, libffi.pointer },
    { libffi.uint32, "Reload", libffi.pointer },
    { libffi.uint32, "PostWebMessageAsJson", libffi.pointer, libffi.pointer },
    { libffi.uint32, "PostWebMessageAsString", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_WebMessageReceived", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_WebMessageReceived", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "CallDevToolsProtocolMethod", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_BrowserProcessId", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_CanGoBack", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_CanGoForward", libffi.pointer, libffi.pointer },
    { libffi.uint32, "GoBack", libffi.pointer },
    { libffi.uint32, "GoForward", libffi.pointer },
    { libffi.uint32, "GetDevToolsProtocolEventReceiver", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "Stop", libffi.pointer },
    { libffi.uint32, "add_NewWindowRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_NewWindowRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_DocumentTitleChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_DocumentTitleChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_DocumentTitle", libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddHostObjectToScript", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "RemoveHostObjectFromScript", libffi.pointer, libffi.pointer },
    { libffi.uint32, "OpenDevToolsWindow", libffi.pointer },
    { libffi.uint32, "add_ContainsFullScreenElementChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ContainsFullScreenElementChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_ContainsFullScreenElement", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_WebResourceRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_WebResourceRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "AddWebResourceRequestedFilter", libffi.pointer, libffi.pointer, libffi.sint32 },
    { libffi.uint32, "RemoveWebResourceRequestedFilter", libffi.pointer, libffi.pointer, libffi.sint32 },
    { libffi.uint32, "add_WindowCloseRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_WindowCloseRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_WebResourceResponseReceived", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_WebResourceResponseReceived", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "NavigateWithWebResourceRequest", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_DOMContentLoaded", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_DOMContentLoaded", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_CookieManager", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_Environment", libffi.pointer, libffi.pointer },
    { libffi.uint32, "TrySuspend", libffi.pointer, libffi.pointer },
    { libffi.uint32, "Resume", libffi.pointer },
    { libffi.uint32, "get_IsSuspended", libffi.pointer, libffi.pointer },
    { libffi.uint32, "SetVirtualHostNameToFolderMapping", libffi.pointer, libffi.pointer, libffi.pointer, libffi.sint32 },
    { libffi.uint32, "ClearVirtualHostNameToFolderMapping", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_FrameCreated", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_FrameCreated", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_DownloadStarting", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_DownloadStarting", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_ClientCertificateRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ClientCertificateRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "OpenTaskManagerWindow", libffi.pointer },
    { libffi.uint32, "PrintToPdf", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_IsMutedChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_IsMutedChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_IsMuted", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsMuted", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "add_IsDocumentPlayingAudioChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_IsDocumentPlayingAudioChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_IsDocumentPlayingAudio", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_IsDefaultDownloadDialogOpenChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_IsDefaultDownloadDialogOpenChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_IsDefaultDownloadDialogOpen", libffi.pointer, libffi.pointer },
    { libffi.uint32, "OpenDefaultDownloadDialog", libffi.pointer },
    { libffi.uint32, "CloseDefaultDownloadDialog", libffi.pointer },
    { libffi.uint32, "get_DefaultDownloadDialogCornerAlignment", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_DefaultDownloadDialogCornerAlignment", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_DefaultDownloadDialogMargin", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_DefaultDownloadDialogMargin", libffi.pointer, POINT },
    { libffi.uint32, "add_BasicAuthenticationRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_BasicAuthenticationRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "CallDevToolsProtocolMethodForSession", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_ContextMenuRequested", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ContextMenuRequested", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_StatusBarTextChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_StatusBarTextChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_StatusBarText", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_Profile", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_ServerCertificateErrorDetected", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ServerCertificateErrorDetected", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "ClearServerCertificateErrorActions", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_FaviconChanged", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_FaviconChanged", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_FaviconUri", libffi.pointer, libffi.pointer },
    { libffi.uint32, "GetFavicon", libffi.pointer, libffi.sint32, libffi.pointer },
    { libffi.uint32, "Print", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "ShowPrintUI", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "PrintToPdfStream", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "PostSharedBufferToScript", libffi.pointer, libffi.pointer, libffi.sint32, libffi.pointer },
    { libffi.uint32, "add_LaunchingExternalUriScheme", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_LaunchingExternalUriScheme", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_MemoryUsageTargetLevel", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_MemoryUsageTargetLevel", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_FrameId", libffi.pointer, libffi.pointer },
    { libffi.uint32, "ExecuteScriptWithResult", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddWebResourceRequestedFilterWithRequestSourceKinds", libffi.pointer, libffi.pointer, libffi.sint32, libffi.sint32 },
    { libffi.uint32, "RemoveWebResourceRequestedFilterWithRequestSourceKinds", libffi.pointer, libffi.pointer, libffi.sint32, libffi.sint32 },
    { libffi.uint32, "PostWebMessageAsJsonWithAdditionalObjects", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_NotificationReceived", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_NotificationReceived", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_SaveAsUIShowing", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_SaveAsUIShowing", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "ShowSaveAsUI", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_SaveFileSecurityCheckStarting", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_SaveFileSecurityCheckStarting", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "add_ScreenCaptureStarting", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_ScreenCaptureStarting", libffi.pointer, libffi.uint64 },
    { libffi.uint32, "get_Find", libffi.pointer, libffi.pointer },
    { libffi.uint32, "add_DedicatedWorkerCreated", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "remove_DedicatedWorkerCreated", libffi.pointer, libffi.uint64 },
  }
  ICoreWebView2SettingsVtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "get_IsScriptEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsScriptEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_IsWebMessageEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsWebMessageEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_AreDefaultScriptDialogsEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_AreDefaultScriptDialogsEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_IsStatusBarEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsStatusBarEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_AreDevToolsEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_AreDevToolsEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_AreDefaultContextMenusEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_AreDefaultContextMenusEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_AreHostObjectsAllowed", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_AreHostObjectsAllowed", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_IsZoomControlEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsZoomControlEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_IsBuiltInErrorPageEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsBuiltInErrorPageEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_UserAgent", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_UserAgent", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_AreBrowserAcceleratorKeysEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_AreBrowserAcceleratorKeysEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_IsPasswordAutosaveEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsPasswordAutosaveEnabled", libffi.pointer, libffi.sint32 },
    { libffi.uint32, "get_IsGeneralAutofillEnabled", libffi.pointer, libffi.pointer },
    { libffi.uint32, "put_IsGeneralAutofillEnabled", libffi.pointer, libffi.sint32 },
  }
  ICoreWebView2WebMessageReceivedEventArgsVtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "get_Source", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_WebMessageAsJson", libffi.pointer, libffi.pointer },
    { libffi.uint32, "TryGetWebMessageAsString", libffi.pointer, libffi.pointer },
    { libffi.uint32, "get_AdditionalObjects", libffi.pointer, libffi.pointer },
  }
  ICoreWebView2ObjectCollectionViewVtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "get_Count", libffi.pointer, libffi.pointer },
    { libffi.uint32, "GetValueAtIndex", libffi.pointer, libffi.uint32, libffi.pointer },
  }
  ICoreWebView2FileVtbl = {
    { libffi.uint32, "QueryInterface", libffi.pointer, libffi.pointer, libffi.pointer },
    { libffi.uint32, "AddRef", libffi.pointer },
    { libffi.uint32, "Release", libffi.pointer },
    { libffi.uint32, "get_Path", libffi.pointer, libffi.pointer },
  }
  CreateCoreWebView2EnvironmentWithOptions = Library:bind(libffi.uint32, "CreateCoreWebView2EnvironmentWithOptions", libffi.pointer, libffi.pointer, libffi.pointer, libffi.pointer)
  GetAvailableCoreWebView2BrowserVersionString = Library:bind(libffi.uint32, "GetAvailableCoreWebView2BrowserVersionString", libffi.pointer, libffi.pointer)
end
-- @END

--------------------------------------------------------------------------------
-- SOFTWARE DESIGN                                                            --
--------------------------------------------------------------------------------

-- IWEBVIEW DOC
--
-- https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/threading-model
--
-- > After you run an event handler and begin a message loop, an event handler
-- > or completion callback cannot be run in a re-entrant manner. If a WebView2
-- > app tries to create a nested message loop or modal UI synchronously within
-- > a WebView2 event handler, this approach leads to attempted reentrancy.
-- > Such reentrancy isn't supported in WebView2 and would leave the event
-- > handler in the stack indefinitely
--
-- STA: Single-Threaded Apartment
--
-- Webview2 is a COM STA object: it must be created and called on the UI
-- thread. WebView methods calls from WebView callbacks are allowed, but a
-- callback must never start a nested message loop or modal UI (like win32
-- dialogs).
--
-- We use WM_APP_FLUSH_EVENTS mecanism to ensure PostWebMessageAsJson runs from
-- the main message loop. To keep it simple, we use the same mecanism for
-- PANE_MethodSend. So, we have a unified mecanism for event/callbacks.
--
--
-- PENDING EVENTS FROM OTHER THREADS
--
-- They are fetched by polling: WM_TIMER. We could immediatly call WebView with
-- WebView:PostWebMessageAsJson. But to keep the design simple, we use the same
-- event management for both IWebView callbacks and other threads: using event
-- queue and posting WM_APP_FLUSH_EVENTS.
--
--
-- WEBVIEW ExecuteScript
--
-- Initially, we did not implement ExecuteScript, because it does not bring much
-- value compared to PostWebMessageAsJson.
--
-- PostWebMessageAsJson (send) vs ExecuteScript:
--
--   WebView:send(table) uses PostWebMessageAsJson internally.
--     Lua table -> JSON -> enqueue -> PostWebMessageAsJson -> JS receives
--     via addEventListener('message'). Bidirectional: JS replies via
--     postMessage() -> WebMessageReceived -> onmessage callback.
--
--   ExecuteScript wrun JS code directly in the page context without a
--     listener. It does not add much benefit over
--     PostWebMessageAsJson. (ExecuteScript does not return complex Javascript
--     values, so one also need the script to send back values with same
--     postMessage mecanism).
--

--------------------------------------------------------------------------------
-- GLOBAL VARIABLES                                                           --
--------------------------------------------------------------------------------

-- Webview2 API use need pointer to pointers
local SharedPointerArray = libffi.newarray(pointer, 1)
local SharedPointer      = SharedPointerArray:getpointer()

-- The structure type RECT is not defined yet, so we can't call
-- newinstance(Type). TempRect will be allocated later by AllocateGlobalObjects
-- and reused multiple times
local TempRect

-- CoreWebView2Environment shared by all the panes
local Environment         = NULL
local EnvironmentCreating = false
local PendingPanes        = {}

-- Those functions are typically FFI Win32 functions, but are already imported
-- in com.webview2, to avoid duplication of FFI imports, we simply have local
-- callbacks
local HOST_RequestFlush
local HOST_FreeString
local HOST_DestroyPane

--------------------------------------------------------------------------------
-- PRIVATE FUNCTIONS                                                          --
--------------------------------------------------------------------------------

-- Example of UiEvent:
--
-- { type = "host.append_block", kind = Kind, text = Text, conversationId = ConvId }
--
-- The pending events will be enqueued until WebView change to non-NULL
local function FlushEventQueue (WebView)
  local WebViewObject = WebView.WebViewObject
  if (WebViewObject ~= NULL) then
    local Queue = WebView.EventQueue
    local Count = #Queue
    for Index = 1, Count do
      local UiEvent = Queue[Index]
      if UiEvent then
        local UiEventJsonString = JsonEncode(UiEvent)
        if UiEventJsonString then
          local JsonUtf16 = utf8to16(UiEventJsonString)
          if JsonUtf16 then
            local JsonUtf16Pointer = stringpointer(JsonUtf16)
            WebViewObject:PostWebMessageAsJson(JsonUtf16Pointer)
          end
        end
      end
      -- Cleanup
      Queue[Index] = nil
    end
  end
end

local function ApplyControllerBounds (WebView)
  local Controller = WebView.Controller
  if (Controller ~= NULL) then
    TempRect:set("left",   WebView.BoundsX)
    TempRect:set("top",    WebView.BoundsY)
    TempRect:set("right",  (WebView.BoundsX + WebView.BoundsWidth))
    TempRect:set("bottom", (WebView.BoundsY + WebView.BoundsHeight))
    Controller:put_Bounds(TempRect)
  end
end

--------------------------------------------------------------------------------
-- WEBVIEW CALLBACKS                                                          --
--------------------------------------------------------------------------------

-- Files drag and drop is implemented with ReadFilePath and
-- ReadAdditionalObjects
--
-- The entry point is JavaScript side:
--
-- zone.addEventListener('drop', function (event) {
--   event.preventDefault()
--   event.stopPropagation()
--   zone.classList.remove('over')
--   const files = Array.from(event.dataTransfer.files || [])
--
-- The given event.dataTransfer.files is a browser-side COM host object. We can
-- access a handful of information from the JS side (name, lastModified, size,
-- type) but unfortunately the file PATH is not available to JS side.
--
-- We need to extract more information from the browser-side COM host object. To
-- do that, we have to use the function postMessageWithAdditionalObjects. That
-- function allows to pass references to File objects back to the C/Lua side.
--
-- This is the only way to retrieve pathnames. The purpose of
-- postMessageWithAdditionalObjects is to send the received File references to
-- deeper SW layers.
--

local function ReadFilePath (ItemPointer)
  local FilePath
  if (ItemPointer ~= NULL) then
    local File = newinterface(ItemPointer, ICoreWebView2FileVtbl, "[out]")
    if (File:get_Path(SharedPointer) == S_OK) then
      local PathPointer = derefpointer(SharedPointer)
      FilePath = pointertostring(PathPointer, "utf16", "utf8")
      HOST_FreeString(PathPointer)
    end
  end
  return FilePath
end

local function ReadAdditionalObjects (ArgsInterface)
  local Files
  local Hresult = ArgsInterface:get_AdditionalObjects(SharedPointer)
  if (Hresult == S_OK) then
    local CollectionPointer = derefpointer(SharedPointer)
    if (CollectionPointer ~= NULL) then
      local Collection  = newinterface(CollectionPointer, ICoreWebView2ObjectCollectionViewVtbl, "[out]")
      local CountResult = Collection:get_Count(SharedPointer)
      if (CountResult == S_OK) then
        local Count = readvalue(SharedPointer, 0, uint32)
        if (Count > 0) then
          Files = {}
          for Offset = 0, (Count - 1) do
            local ItemResult = Collection:GetValueAtIndex(Offset, SharedPointer)
            if (ItemResult == S_OK) then
              local FilePointer = derefpointer(SharedPointer)
              local FilePath    = ReadFilePath(FilePointer)
              if (FilePath) then
                append(Files, FilePath)
              end
            end
          end
        end
      end
    end
  end
  return Files
end

-- API ensure that ArgsPointer is non-NULL
local function CoreMessageReceived (WebView, Sender, ArgsPointer)
  -- local data
  local UiEvent
  local Position
  local DecodeErrorString
  -- Fast way to build a Lua wrapper from COM interface pointer
  local ArgsInterface = newinterface(ArgsPointer, ICoreWebView2WebMessageReceivedEventArgsVtbl, "[in]")
  -- Retrieve WebView2 message, WebView will allocate memory to SharedPointer
  local Result = ArgsInterface:TryGetWebMessageAsString(SharedPointer)
  if (Result == S_OK) then
    -- Dereference pointer
    local WideStringPointer = derefpointer(SharedPointer)
    -- Copy string to Lua side
    local JsonStringUtf8 = pointertostring(WideStringPointer, "utf16", "utf8")
    if JsonStringUtf8 then
      UiEvent, Position, DecodeErrorString = JsonDecode(JsonStringUtf8)
    end
    HOST_FreeString(WideStringPointer)
  end
  -- Transfer to user event handler
  if UiEvent then
    -- Additional objects: essentially the objects dropped into the window (DND)
    local AdditionalObjects = ReadAdditionalObjects(ArgsInterface)
    WebView.OnMessage(WebView, UiEvent, AdditionalObjects)
  end
  return S_OK
end

local function WebviewSetSettings (WebView)
  -- Retrieve data
  local WebViewObject = WebView.WebViewObject
  -- Retrieve settings pointer
  local Hresult = WebViewObject:get_Settings(SharedPointer)
  if (Hresult == S_OK) then
    -- Deference pointer
    local SettingsPointer = derefpointer(SharedPointer)
    -- Configure the settings
    if (SettingsPointer ~= NULL) then
      -- Fast way to build a Lua wrapper from COM interface pointer
      local Settings = newinterface(SettingsPointer, ICoreWebView2SettingsVtbl, "[out]")
      -- Enable window.chrome.webview.postMessage and addEventListener('message')
      Settings:put_IsWebMessageEnabled(1)
      -- Disable the WebView2 default right-click context menu
      Settings:put_AreDefaultContextMenusEnabled(0)
      -- Disable the DevTools (F12, context menu entry, ...)
      Settings:put_AreDevToolsEnabled(0)
      -- Disable the browser accelerator keys (F12, Ctrl+F, Ctrl+P, ...)
      Settings:put_AreBrowserAcceleratorKeysEnabled(0)
    end
  end
end

-- Heuristic: detect URI scheme like "http://", "https://", "file://" (or other)
-- to choose between WebViewObject:Navigate and WebViewObject:NavigateToString at
-- runtime
local function ContentSeemsUri (Content)
  return match(Content, "^[A-Za-z][A-Za-z0-9+.-]*://")
end

local function WebviewStartUi (WebView)
  -- Retrieve data
  local WebViewObject = WebView.WebViewObject
  -- local callback implementation transfer to CoreMessageReceived
  local function OnWebMessageReceived (Sender, ArgsPointer)
    return CoreMessageReceived(WebView, Sender, ArgsPointer)
  end
  -- local callback: update the window title from page title
  local function OnDocumentTitleChanged (Sender, ArgsPointer)
    local DocumentTitle
    if (WebViewObject:get_DocumentTitle(SharedPointer) == S_OK) then
      local DocumentTitlePointer = derefpointer(SharedPointer)
      DocumentTitle = pointertostring(DocumentTitlePointer, "utf16", "utf8")
      HOST_FreeString(DocumentTitlePointer)
    end
    -- Preserve default window title if the document.title is unset (empty string "")
    if DocumentTitle and (DocumentTitle ~= "") and (not WebView.Closed) then
      WebView.TitleChanged(WebView, DocumentTitle)
    end
    return S_OK
  end
  -- local callback: handle JavaScript event element.requestFullscreen
  local function OnContainsFullScreenElementChanged (Sender, ArgsPointer)
    local IsFullScreen
    if (WebViewObject:get_ContainsFullScreenElement(SharedPointer) == S_OK) then
      IsFullScreen = readvalue(SharedPointer, 0, sint32)
    else
      IsFullScreen = 0
    end
    if (not WebView.Closed) then
      WebView.FullScreenChanged(WebView, (IsFullScreen ~= 0))
    end
    return S_OK
  end
  -- Create the COM handler
  local NewMessageHandler = easycom.newhandler(OnWebMessageReceived, { pointer, pointer })
  -- Configure the COM event handler
  local Hresult = WebViewObject:add_WebMessageReceived(NewMessageHandler:getpointer(), SharedPointer)
  if (Hresult == S_OK) then
    -- To unsubscribe later: call remove_WebMessageReceived(EventRegistrationToken)
    -- Not implemented yet, unclear why we would do that.
    local EventRegistrationToken = readvalue(SharedPointer, 0, uint64)
  else
    print(format("[WebView2] add_WebMessageReceived failed: 0x%08X", Hresult))
  end
  -- Create the COM handler
  local NewTitleHandler = easycom.newhandler(OnDocumentTitleChanged, { pointer, pointer })
  -- Configure the COM event handler
  local TitleHresult = WebViewObject:add_DocumentTitleChanged(NewTitleHandler:getpointer(), SharedPointer)
  if (TitleHresult ~= S_OK) then
    print(format("[WebView2] add_DocumentTitleChanged failed: 0x%08X", TitleHresult))
  end
  -- Create the COM handler
  local NewFullScreenHandler = easycom.newhandler(OnContainsFullScreenElementChanged, { pointer, pointer })
  -- Configure the COM event handler
  local FullScreenHresult = WebViewObject:add_ContainsFullScreenElementChanged(NewFullScreenHandler:getpointer(), SharedPointer)
  if (FullScreenHresult ~= S_OK) then
    print(format("[WebView2] add_ContainsFullScreenElementChanged failed: 0x%08X", FullScreenHresult))
  end
  -- Prevent garbage collection of references
  WebView.MessageHandler    = NewMessageHandler
  WebView.TitleHandler      = NewTitleHandler
  WebView.FullScreenHandler = NewFullScreenHandler
  -- Load the UI
  local ContentUtf8  = WebView.Content
  local ContentUtf16 = utf8to16(ContentUtf8)
  if ContentUtf16 then
    local ContentPointer = stringpointer(ContentUtf16)
    if ContentSeemsUri(ContentUtf8) then
      Hresult = WebViewObject:Navigate(ContentPointer)
      if (Hresult == S_OK) then
        WebView.Controller:MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC)
      else
        print(format("[WebView2] Navigate failed: 0x%08X", Hresult))
      end
    else
      Hresult = WebViewObject:NavigateToString(ContentPointer)
      if (Hresult == S_OK) then
        WebView.Controller:MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC)
      else
        print(format("[WebView2] NavigateToString failed: 0x%08X", Hresult))
      end
    end
  end
end

-- API ensure that ControllerPointer is non-NULL
local function ControllerCompleted (WebView, ErrorCode, ControllerPointer)
  local Result
  if (ErrorCode == S_OK) and WebView.Closed then
    -- The pane was closed while its controller was being created: discard it
    local DiscardedController = newinterface(ControllerPointer, ICoreWebView2ControllerVtbl, "[in]")
    DiscardedController:Close()
    Result = S_OK
  elseif (ErrorCode == S_OK) then
    -- Fast way to build a Lua wrapper from COM interface pointer
    local NewController = newinterface(ControllerPointer, ICoreWebView2ControllerVtbl, "[in]")
    -- Save the reference (needed by ApplyControllerBounds)
    WebView.Controller = NewController
    -- At this stage, the widget size is 0, not visible
    ApplyControllerBounds(WebView)
    -- Retrieve the webview
    local Hresult = NewController:get_CoreWebView2(SharedPointer)
    if (Hresult == S_OK) then
      local WebViewPointer = derefpointer(SharedPointer)
      if (WebViewPointer ~= NULL) then
        local NewWebView = newinterface(WebViewPointer, ICoreWebView2Vtbl, "[out]")
        -- Save the reference
        WebView.WebViewObject = NewWebView
        -- Configure the settings & start UI
        WebviewSetSettings(WebView)
        WebviewStartUi(WebView)
        -- Set result
        Result = S_OK
      else
        print("[WebView2] get_CoreWebView2 returned NULL pointer")
        Result = E_NOINTERFACE
      end
    else
      print(format("[WebView2] get_CoreWebView2 failed: 0x%08X", Hresult))
      Result = Hresult
    end
  else
    print(format("[WebView2] Controller creation failed: HRESULT 0x%08X", ErrorCode))
    Result = E_NOINTERFACE
  end
  return Result
end

-- Create the controller of a pane on the shared environment
local function CreateController (Pane)
  -- local callbacks
  local function OnControllerCompleted (ErrorCode, ControllerPointer)
    return ControllerCompleted(Pane, ErrorCode, ControllerPointer)
  end
  -- Handle the controller
  if (not Pane.Closed) then
    local NewHandler = easycom.newhandler(OnControllerCompleted, { sint32, pointer })
    local Hresult    = Environment:CreateCoreWebView2Controller(Pane.Hwnd, NewHandler:getpointer())
    if (Hresult == S_OK) then
      Pane.ControllerHandler = NewHandler
    else
      print(format("[WebView2] CreateCoreWebView2Controller failed: 0x%08X", Hresult))
    end
  end
end

-- API ensure that EnvironmentPointer is non-NULL
local function CoreEnvCompleted (ErrorCode, EnvironmentPointer)
  local Result
  if (ErrorCode == S_OK) then
    -- Fast way to build a Lua wrapper from COM interface pointer
    Environment = newinterface(EnvironmentPointer, ICoreWebView2EnvironmentVtbl, "[in]")
    Result = S_OK
  else
    print(format("[WebView2] Environment creation failed: HRESULT 0x%08X", ErrorCode))
    Result = E_NOINTERFACE
  end
  -- Set flag
  EnvironmentCreating = false
  -- Take the batch and clear the queue: each pane is processed at most once
  local Batch = PendingPanes
  PendingPanes = {}
  -- Create the pending panes, or destroy them when there is no environment
  for Index = 1, #Batch do
    local Pane = Batch[Index]
    if (Environment ~= NULL) then
      CreateController(Pane)
    else
      HOST_DestroyPane(Pane)
    end
  end
  return Result
end

--------------------------------------------------------------------------------
-- WEBVIEW2 INITIALIZATION                                                    --
--------------------------------------------------------------------------------

local function InitializeDlls ()
  -- local data
  local Success
  local ErrorString
  -- Try to load the main DLL
  local NewLib = libffi.loadlib("WebView2Loader.dll")
  -- Load additionnal DLLs, assume no problem with those DLLs
  if NewLib then
    BindWebview(NewLib)
    Success = true
  else
    Success     = false
    ErrorString = "The code execution cannot proceed because WebView2Loader.dll was not found. Reinstalling the program may fix this problem."
  end
  -- Return value
  return Success, ErrorString
end

local function AllocateGlobalObjects ()
  -- Make sure the function is called after BindWebview
  assert(RECT)
  -- Allocate globals
  TempRect = newinstance(RECT)
  -- Return Success
  return true
end

local function DetectWebView2Runtime ()
  -- local data
  local VersionUtf8
  local ErrorString
  -- Request version string
  local Hresult = GetAvailableCoreWebView2BrowserVersionString(NULL, SharedPointer)
  if (Hresult == S_OK) then
    -- Dereference pointer
    local VersionUtf16Pointer = derefpointer(SharedPointer)
    -- Convert to UTF-8
    VersionUtf8 = pointertostring(VersionUtf16Pointer, "utf16", "utf8")
    -- Release the allocated string
    HOST_FreeString(VersionUtf16Pointer)
    if (not VersionUtf8) then
      ErrorString = "Failed to read WebView2 runtime version"
    end
  else
    ErrorString = "Evergreen WebView2 Runtime could not be found"
  end
  -- Return value
  return VersionUtf8, ErrorString
end

-- Some Win32 functions are imported in the parent webview2.lua, instead of
-- duplicating the imports they are provided (through HostInterface)
local function InitializeWebView (HostInterface)
  -- Validate inputs
  assert(HostInterface)
  assert(HostInterface.RequestFlush)
  assert(HostInterface.FreeString)
  assert(HostInterface.DestroyPane)
  -- Install functions
  HOST_RequestFlush = HostInterface.RequestFlush
  HOST_FreeString   = HostInterface.FreeString
  HOST_DestroyPane  = HostInterface.DestroyPane
  -- Load the WebView
  local Success, ErrorString = InitializeDlls()
  if Success then
    local VersionUtf8
    VersionUtf8, ErrorString = DetectWebView2Runtime()
    Success = (VersionUtf8 ~= nil)
  end
  if Success then
    Success, ErrorString = AllocateGlobalObjects()
  end
  -- Return value
  return Success, ErrorString
end

--------------------------------------------------------------------------------
-- WEBVIEW ATTACH                                                             --
--------------------------------------------------------------------------------

local function CreateWebView (WebView, UserDataDirUtf8)
  if (Environment ~= NULL) then
    -- Environment already created: attach immediately
    CreateController(WebView)
  else
    -- Temporary store of pending panes
    append(PendingPanes, WebView)
    -- Create the shared environment if needed
    if (not EnvironmentCreating) then
      -- Set flag
      EnvironmentCreating = true
      -- Convert UserDataDirUtf8
      local DirPointer
      if UserDataDirUtf8 then
        local DirUtf16 = utf8to16(UserDataDirUtf8)
        DirPointer = stringpointer(DirUtf16)
      end
      -- Try to create the handler
      local NewHandler = easycom.newhandler(CoreEnvCompleted, { sint32, pointer })
      local Hresult    = CreateCoreWebView2EnvironmentWithOptions(NULL, DirPointer, NULL, NewHandler:getpointer())
      if (Hresult == S_OK) then
        WebView.EnvironmentHandler = NewHandler
      else
        EnvironmentCreating = false
        print(format("[WebView2] CreateCoreWebView2EnvironmentWithOptions failed: 0x%08X", Hresult))
      end
    end
  end
end

--------------------------------------------------------------------------------
-- WEBVIEW API                                                                --
--------------------------------------------------------------------------------

local function PANE_MethodSetBounds (Pane, PaneX, PaneY, PaneWidth, PageHeight)
  -- Save intermediate values
  Pane.BoundsX      = PaneX
  Pane.BoundsY      = PaneY
  Pane.BoundsWidth  = PaneWidth
  Pane.BoundsHeight = PageHeight
  -- Apply if the pane is ready
  ApplyControllerBounds(Pane)
end

local function PANE_GetHwnd (Pane)
  return Pane.Hwnd
end

local function PANE_GetWindow (Pane)
  return Pane.ParentWindow
end

local function PANE_MethodSend (WebView, Message)
  -- Retrieve data
  local EventQueue = WebView.EventQueue
  -- Enqueue event
  append(EventQueue, Message)
  -- Request queue flush, from the message loop of the host
  HOST_RequestFlush(WebView)
end

-- Screenshot parameters (full page, PNG)
local ScreenshotParamsJson = JsonEncode({ format = "png", captureBeyondViewport = true })

local function ProcessNextRequest (WebView)
  -- Retrieve data
  local Request    = WebView.RequestQueue[1]
  local CanProcess = (Request and (not WebView.Busy))
  if CanProcess then
    -- Start to process the request
    local WebViewObject = WebView.WebViewObject
    assert((WebViewObject ~= NULL), "WebView is not initialized")
    local HandlerPointer = WebView.Handler:getpointer()
    local Hresult
    -- Mark as busy
    WebView.Busy = true
    if (Request.Type == "javascript") then
      local JavaScriptUtf16   = utf8to16(Request.Javascript)
      local JavaScriptPointer = stringpointer(JavaScriptUtf16)
      Hresult = WebViewObject:ExecuteScript(JavaScriptPointer, HandlerPointer)
    elseif (Request.Type == "devtools") then
      local MethodUtf16   = utf8to16(Request.Method)
      local ParamsUtf16   = utf8to16(Request.Params)
      local MethodPointer = stringpointer(MethodUtf16)
      local ParamsPointer = stringpointer(ParamsUtf16)
      Hresult = WebViewObject:CallDevToolsProtocolMethod(MethodPointer, ParamsPointer, HandlerPointer)
    elseif (Request.Type == "screenshot") then
      local ParametersUtf16   = utf8to16(ScreenshotParamsJson)
      local MethodNameUtf16   = utf8to16("Page.captureScreenshot")
      local ParametersPointer = stringpointer(ParametersUtf16)
      local MethodNamePointer = stringpointer(MethodNameUtf16)
      Hresult = WebViewObject:CallDevToolsProtocolMethod(MethodNamePointer, ParametersPointer, HandlerPointer)
    end
    -- Handle failure
    if (Hresult ~= S_OK) then
      local ErrorString = format("[WebView2] %s failed: 0x%08X", Request.Type, Hresult)
      WebView.Busy = false
      remove(WebView.RequestQueue, 1)
      Request.Callback(WebView, nil, ErrorString)
      ProcessNextRequest(WebView)
    end
  end
end

-- Optional feature
local function PANE_MethodExecute (WebView, JavaScript, OptionalCallback)
  -- Handle defaults
  local Callback = (OptionalCallback or noop)
  -- Retrieve data
  local WebViewObject = WebView.WebViewObject
  assert((WebViewObject ~= NULL), "WebView is not initialized")
  assert((type(Callback) == "function"), "callback must be a function")
  -- Enqueue the request
  local NewRequest = {
    Type       = "javascript",
    Javascript = JavaScript,
    Callback   = Callback
  }
  append(WebView.RequestQueue, NewRequest)
  -- Start ASAP
  ProcessNextRequest(WebView)
end

local function PANE_GetUserdata (WebView)
  return WebView.UserData
end

-- Optional feature
local function PANE_MethodDevtools (WebView, Method, OptionalParams, Callback)
  -- Handle defaults
  local Params = (OptionalParams or {})
  -- Retrieve data
  local WebViewObject = WebView.WebViewObject
  assert((WebViewObject ~= NULL), "WebView is not initialized")
  assert((type(Method) == "string"), "method is required")
  assert((type(Callback) == "function"), "callback is required")
  -- Enqueue the request
  local NewRequest = {
    Type     = "devtools",
    Method   = Method,
    Params   = JsonEncode(Params),
    Callback = Callback
  }
  append(WebView.RequestQueue, NewRequest)
  -- Start ASAP
  ProcessNextRequest(WebView)
end

-- Optional feature
-- NOTE: screenshot is a specialized devtools call
local function PANE_MethodScreenshot (WebView, Callback)
  -- Retrieve data
  local WebViewObject = WebView.WebViewObject
  assert((WebViewObject ~= NULL), "WebView is not initialized")
  assert((type(Callback) == "function"), "callback is required")
  -- Enqueue the request
  local NewRequest = {
    Type     = "screenshot",
    Callback = Callback
  }
  append(WebView.RequestQueue, NewRequest)
  -- Start ASAP
  ProcessNextRequest(WebView)
end

local function OnRequestCompleted (WebView, ErrorCode, ResultPointer)
  -- Retrieve the current request
  local Request = WebView.RequestQueue[1]
  assert(Request)
  assert(Request.Type)
  -- Parse the result
  local ReturnValue
  local Position
  local ErrorString
  if (ErrorCode == S_OK) then
    -- Convert result string
    -- ResultPointer is owned by WebView2, do NOT need to call CoTaskMemFree
    local ReturnJson = pointertostring(ResultPointer, "utf16", "utf8")
    if ReturnJson then
      -- Handle JSON result
      if (Request.Type == "javascript") then
        ReturnValue, Position, ErrorString = JsonDecode(ReturnJson)
      elseif (Request.Type == "devtools") then
        ReturnValue, Position, ErrorString = JsonDecode(ReturnJson)
      elseif (Request.Type == "screenshot") then
        local DecodedValue
        DecodedValue, Position, ErrorString = JsonDecode(ReturnJson)
        local Data = (DecodedValue and DecodedValue.data)
        if ErrorString then
          ErrorString = format("Screenshot failed: %s", ErrorString)
        elseif (type(Data) == "string") then
          ReturnValue = Base64.decode(Data)
        else
          ErrorString = "Screenshot failed: no image data in the response"
        end
      end
    else
      ErrorString = "Failed to read the response"
    end
  else
    ErrorString = format("[WebView2] %s failed: 0x%08X", Request.Type, ErrorCode)
  end
  -- Give the result to the user
  Request.Callback(WebView, ReturnValue, ErrorString)
  -- Prepare next request
  remove(WebView.RequestQueue, 1)
  WebView.Busy = false
  ProcessNextRequest(WebView)
end

--------------------------------------------------------------------------------
-- PANES                                                                      --
--------------------------------------------------------------------------------

local function PANE_MethodClose (Pane)
  local ParentWindow = Pane.ParentWindow
  if ParentWindow and (not Pane.Closed) then
    ParentWindow:removepane(Pane)
  end
end

local function PANE_Destroy (Pane)
  -- Validate state
  assert(not Pane.Closed)
  -- Update state
  Pane.Closed = true
  -- Free resources
  local Controller = Pane.Controller
  if (Controller ~= NULL) then
    Controller:Close()
    Pane.Controller = NULL
  end
  -- Release the WebViewObject COM interface
  Pane.WebViewObject = NULL
end


--------------------------------------------------------------------------------
-- PANE OBJECT                                                                --
--------------------------------------------------------------------------------

local PANE_Metatable = {
  -- METATABLE_UserDefinedMethods
  __index = {
    setbounds   = PANE_MethodSetBounds,
    gethwnd     = PANE_GetHwnd,
    getwindow   = PANE_GetWindow,
    send        = PANE_MethodSend,
    execute     = PANE_MethodExecute,
    getuserdata = PANE_GetUserdata,
    devtools    = PANE_MethodDevtools,
    screenshot  = PANE_MethodScreenshot,
    close       = PANE_MethodClose,
  }
}

local function NewPane (Parent, Hwnd, Content, OnMessage, UserData, UserDataDirUtf8)
  -- Validate inputs
  assert(Parent, "parent window is required")
  assert((type(OnMessage) == "function"), "onmessage handler is required")
  -- Create new object, attached to the given window
  local NewObject = {
    UserData           = UserData,
    OnMessage          = OnMessage,
    EventQueue         = {},
    Content            = Content,
    Hwnd               = Hwnd,
    ParentWindow       = Parent,
    BoundsX            = 0,
    BoundsY            = 0,
    BoundsWidth        = 0,
    BoundsHeight       = 0,
    Controller         = NULL,
    WebViewObject      = NULL,
    Environment        = NULL,
    EnvironmentHandler = NULL,
    ControllerHandler  = NULL,
    MessageHandler     = NULL,
    TitleHandler       = NULL,
    FullScreenHandler  = NULL,
    TitleChanged       = noop,
    FullScreenChanged  = noop,
    RequestQueue       = {},
    Busy               = false,
    Closed             = false,
  }
  -- Create local COM callback
  local function OnCompleted (ErrorCode, ResultPointer)
    OnRequestCompleted(NewObject, ErrorCode, ResultPointer)
  end
  NewObject.Handler = easycom.newhandler(OnCompleted, { sint32, pointer })
  -- Attach metatable
  setmetatable(NewObject, PANE_Metatable)
  -- Create the WebView of the pane
  CreateWebView(NewObject, UserDataDirUtf8)
  -- Return value
  return NewObject
end

--------------------------------------------------------------------------------
-- PUBLIC API                                                                 --
--------------------------------------------------------------------------------

local PUBLIC_API = {
  init        = InitializeWebView,
  createpane  = NewPane,
  destroypane = PANE_Destroy,
  flushpane   = FlushEventQueue,
}

return PUBLIC_API
