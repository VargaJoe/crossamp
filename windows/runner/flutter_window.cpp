// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

#include "flutter_window.h"
#include "visualization_host.h"
#include "system_controls_host.h"

#include <dwmapi.h>
#include <dpapi.h>
#pragma comment(lib, "crypt32.lib")
#include <optional>
#include <map>
#include <string>
#include <vector>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "window_manager/window_manager_plugin.h"

// DWMWA_WINDOW_CORNER_PREFERENCE is only defined in Windows SDK >= 10.0.22000
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_DONOTROUND
#define DWMWCP_DONOTROUND 1
#endif

namespace {
struct KaraokeDisplay { std::string id; RECT work; bool primary; };
BOOL CALLBACK CollectKaraokeDisplay(HMONITOR handle, HDC, LPRECT, LPARAM data) {
  MONITORINFOEXA info{};
  info.cbSize = sizeof(info);
  if (GetMonitorInfoA(handle, &info)) {
    reinterpret_cast<std::vector<KaraokeDisplay>*>(data)->push_back(
        {info.szDevice, info.rcWork, (info.dwFlags & MONITORINFOF_PRIMARY) != 0});
  }
  return TRUE;
}
std::vector<KaraokeDisplay> KaraokeDisplays() {
  std::vector<KaraokeDisplay> displays;
  EnumDisplayMonitors(nullptr, nullptr, CollectKaraokeDisplay,
                      reinterpret_cast<LPARAM>(&displays));
  return displays;
}
struct KaraokeWindowSearch { std::wstring title; HWND window = nullptr; };
struct KaraokeFullscreenFrame { RECT bounds; LONG_PTR style; };
std::map<HWND, KaraokeFullscreenFrame> karaokeFullscreenFrames;
BOOL CALLBACK FindKaraokeStage(HWND window, LPARAM data) {
  auto* search = reinterpret_cast<KaraokeWindowSearch*>(data);
  DWORD process = 0;
  GetWindowThreadProcessId(window, &process);
  wchar_t title[256]{};
  GetWindowTextW(window, title, 256);
  if (process == GetCurrentProcessId() &&
      std::wstring(title) == search->title) {
    search->window = window;
    return FALSE;
  }
  return TRUE;
}
HWND KaraokeWindow(const std::wstring& kind) {
  KaraokeWindowSearch search{L"CrossAmp - " + kind};
  EnumWindows(FindKaraokeStage, reinterpret_cast<LPARAM>(&search));
  return search.window;
}
HWND KaraokeStageWindow() { return KaraokeWindow(L"karaokeStage"); }
constexpr UINT kShutdownWindows = WM_APP + 51;
HWND classicOwner = nullptr;
std::vector<std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>> surfaceChannels;
struct OwnedWindowCounts { HWND owner; int total = 0; int visible = 0; };
bool IsClassicPanel(HWND window, HWND owner) {
  if (GetWindow(window, GW_OWNER) != owner) return false;
  wchar_t class_name[128]{};
  GetClassNameW(window, class_name, 128);
  // Native menus/IME can also own hidden HWNDs; they are not classic panels.
  return std::wstring(class_name) == L"FLUTTER_MULTI_WINDOW_WIN32_WINDOW" ||
         std::wstring(class_name) == L"CrossAmpVisualization";
}
BOOL CALLBACK CountOwnedWindow(HWND window, LPARAM context) {
  auto* counts = reinterpret_cast<OwnedWindowCounts*>(context);
  if (IsClassicPanel(window, counts->owner)) {
    ++counts->total;
    if (IsWindowVisible(window)) ++counts->visible;
  }
  return TRUE;
}
void ConfigureClassicWindow(HWND window) {
  // A hidden caption still imposes the system minimum caption height. Remove
  // the native frame so a classic 14-pixel windowshade can have its real size.
  const LONG_PTR style = GetWindowLongPtr(window, GWL_STYLE);
  SetWindowLongPtr(window, GWL_STYLE, style & ~(WS_CAPTION | WS_THICKFRAME));
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
}
BOOL CALLBACK RaiseOwnedWindow(HWND window, LPARAM owner) {
  if (IsClassicPanel(window, reinterpret_cast<HWND>(owner)) && IsWindowVisible(window)) {
    SetWindowPos(window, HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    RedrawWindow(window, nullptr, nullptr, RDW_INVALIDATE | RDW_ALLCHILDREN);
  }
  return TRUE;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  ConfigureClassicWindow(GetHandle());
  RegisterPlugins(flutter_controller_->engine());
  system_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "crossamp/system",
      &flutter::StandardMethodCodec::GetInstance());
  system_controls_ = std::make_unique<crossamp::SystemControlsHost>(GetHandle(), [this](const char* op) {
    if (system_channel_)
      system_channel_->InvokeMethod("command", std::make_unique<flutter::EncodableValue>(
          flutter::EncodableMap{{flutter::EncodableValue("op"), flutter::EncodableValue(op)}}));
  });
  system_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    using V = flutter::EncodableValue;
    if (call.method_name() == "sealTrust" || call.method_name() == "unsealTrust") {
      const auto* bytes = call.arguments() ? std::get_if<std::vector<uint8_t>>(call.arguments()) : nullptr;
      if (!bytes || bytes->empty() || bytes->size() > 65536) {
        result->Error("arguments", "Invalid device record");
        return;
      }
      DATA_BLOB input{static_cast<DWORD>(bytes->size()), const_cast<BYTE*>(bytes->data())};
      DATA_BLOB output{};
      const BOOL ok = call.method_name() == "sealTrust"
          ? CryptProtectData(&input, L"CrossAmp paired devices", nullptr, nullptr,
                             nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output)
          : CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                               CRYPTPROTECT_UI_FORBIDDEN, &output);
      if (!ok) {
        result->Error("storage", "Cannot access saved devices for this Windows user");
        return;
      }
      result->Success(V(std::vector<uint8_t>(output.pbData, output.pbData + output.cbData)));
      SecureZeroMemory(output.pbData, output.cbData);
      LocalFree(output.pbData);
      return;
    }
    if (call.method_name() == "initialize" || call.method_name() == "configure") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if (!args) { result->Error("arguments", "Expected a hotkeys boolean"); return; }
      const auto found = args->find(V("hotkeys"));
      const auto* enabled = found == args->end() ? nullptr : std::get_if<bool>(&found->second);
      if (!enabled) { result->Error("arguments", "Expected a hotkeys boolean"); return; }
      const auto state = system_controls_->Configure(*enabled);
      flutter::EncodableList errors;
      for (const auto& error : state.hotkey_errors) errors.emplace_back(error);
      flutter::EncodableList bindings;
      for (const auto& binding : state.registered_hotkeys) bindings.emplace_back(binding);
      result->Success(V(flutter::EncodableMap{
          {V("requestedHotkeys"), V(state.requested_hotkeys)},
          {V("hotkeys"), V(state.hotkeys)},
          {V("hotkeyErrors"), V(errors)},
          {V("registeredHotkeys"), V(bindings)},
          {V("trayAvailable"), V(state.tray_available)}}));
    } else if (call.method_name() == "hide") {
      if (system_controls_->HideToTray()) result->Success();
      else result->Error("tray_unavailable", "The notification icon is unavailable; the player remains visible");
    } else if (call.method_name() == "show") {
      system_controls_->Show();
      result->Success();
    } else if (call.method_name() == "dispose") {
      system_controls_->Dispose(false);
      result->Success();
    } else result->NotImplemented();
  });
  lifecycle_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "crossamp/lifecycle",
      &flutter::StandardMethodCodec::GetInstance());
  lifecycle_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "shutdown") {
      result->Success();
      PostMessage(GetHandle(), kShutdownWindows, 0, 0);
    } else if (call.method_name() == "raiseOwnedWindows") {
      EnumWindows(RaiseOwnedWindow, reinterpret_cast<LPARAM>(GetHandle()));
      result->Success();
    } else if (call.method_name() == "karaokeDisplays") {
      using V = flutter::EncodableValue;
      flutter::EncodableList values;
      for (const auto& display : KaraokeDisplays()) {
        values.emplace_back(flutter::EncodableMap{
            {V("id"), V(display.id)}, {V("primary"), V(display.primary)}});
      }
      result->Success(V(values));
    } else if (call.method_name() == "moveKaraokeStage") {
      const auto* id = std::get_if<std::string>(call.arguments());
      const auto displays = KaraokeDisplays();
      const auto stage = KaraokeStageWindow();
      bool moved = false;
      for (const auto& display : displays) {
        if (!stage || !id || display.id != *id) continue;
        RECT old{};
        GetWindowRect(stage, &old);
        const auto& work = display.work;
        moved = SetWindowPos(stage, nullptr, work.left, work.top,
            (std::min)(old.right - old.left, work.right - work.left),
            (std::min)(old.bottom - old.top, work.bottom - work.top),
            SWP_NOZORDER | SWP_NOACTIVATE) != FALSE;
      }
      if (moved) result->Success();
      else result->Error("display_unavailable", "The selected display is unavailable; choose a connected display");
    } else if (call.method_name() == "karaokeFullscreen") {
      using V = flutter::EncodableValue;
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      const auto* kind = args && args->count(V("kind"))
          ? std::get_if<std::string>(&args->at(V("kind"))) : nullptr;
      const auto* active = args && args->count(V("active"))
          ? std::get_if<bool>(&args->at(V("active"))) : nullptr;
      if (!kind || !active || (*kind != "karaoke" && *kind != "karaokeStage")) {
        result->Error("karaoke_window", "Invalid karaoke window request");
        return;
      }
      const auto stage = KaraokeWindow(*kind == "karaoke" ? L"karaoke" : L"karaokeStage");
      if (!stage) { result->Error("karaoke_window", "Karaoke window is unavailable"); return; }
      MONITORINFO monitor{sizeof(MONITORINFO)};
      if (!GetMonitorInfoW(MonitorFromWindow(stage, MONITOR_DEFAULTTONEAREST), &monitor)) {
        result->Error("monitor", "Cannot read the karaoke monitor"); return;
      }
      if (*active && !karaokeFullscreenFrames.count(stage)) {
        RECT saved{};
        GetWindowRect(stage, &saved);
        karaokeFullscreenFrames.emplace(stage, KaraokeFullscreenFrame{saved, GetWindowLongPtr(stage, GWL_STYLE)});
      }
      RECT target{};
      if (*active) {
        target = monitor.rcMonitor;
        SetWindowLongPtr(stage, GWL_STYLE,
            GetWindowLongPtr(stage, GWL_STYLE) & ~(WS_CAPTION | WS_THICKFRAME));
      } else if (karaokeFullscreenFrames.count(stage)) {
        const auto saved = karaokeFullscreenFrames.at(stage);
        target = saved.bounds;
        SetWindowLongPtr(stage, GWL_STYLE, saved.style);
        if (!MonitorFromRect(&target, MONITOR_DEFAULTTONULL)) {
          target = monitor.rcWork;
        }
      } else {
        GetWindowRect(stage, &target);
      }
      if (!SetWindowPos(stage, HWND_TOP, target.left, target.top,
          target.right - target.left, target.bottom - target.top,
          SWP_NOOWNERZORDER | SWP_FRAMECHANGED)) {
        result->Error("karaoke_window", "Cannot resize the karaoke window"); return;
      }
      if (!*active) karaokeFullscreenFrames.erase(stage);
      RECT actual{};
      GetWindowRect(stage, &actual);
      result->Success(V(flutter::EncodableMap{
          {V("fullscreen"), V(*active)},
          {V("width"), V(static_cast<int>(actual.right - actual.left))},
          {V("height"), V(static_cast<int>(actual.bottom - actual.top))},
          {V("monitorWidth"), V(static_cast<int>(monitor.rcMonitor.right - monitor.rcMonitor.left))},
          {V("monitorHeight"), V(static_cast<int>(monitor.rcMonitor.bottom - monitor.rcMonitor.top))}}));
    } else if (call.method_name() == "workArea") {
      MONITORINFO monitor{sizeof(MONITORINFO)};
      if (!GetMonitorInfoW(MonitorFromWindow(GetHandle(), MONITOR_DEFAULTTONEAREST), &monitor)) {
        result->Error("monitor", "Could not read monitor work area");
        return;
      }
      const double ratio = static_cast<double>(GetDpiForWindow(GetHandle())) / 96.0;
      result->Success(flutter::EncodableMap{
          {flutter::EncodableValue("x"), flutter::EncodableValue(monitor.rcWork.left / ratio)},
          {flutter::EncodableValue("y"), flutter::EncodableValue(monitor.rcWork.top / ratio)},
          {flutter::EncodableValue("w"), flutter::EncodableValue((monitor.rcWork.right - monitor.rcWork.left) / ratio)},
          {flutter::EncodableValue("h"), flutter::EncodableValue((monitor.rcWork.bottom - monitor.rcWork.top) / ratio)}});
    } else if (call.method_name() == "ownedWindowInfo") {
      OwnedWindowCounts counts{GetHandle()};
      EnumWindows(CountOwnedWindow, reinterpret_cast<LPARAM>(&counts));
      result->Success(flutter::EncodableMap{
          {flutter::EncodableValue("total"), flutter::EncodableValue(counts.total)},
          {flutter::EncodableValue("visible"), flutter::EncodableValue(counts.visible)}});
    } else {
      result->NotImplemented();
    }
  });
  visualization_ = std::make_unique<crossamp::VisualizationHost>(GetHandle());
  visualization_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "crossamp/visualizations",
      &flutter::StandardMethodCodec::GetInstance());
  visualization_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    using V = flutter::EncodableValue;
    if(call.method_name() == "open") { std::string error; if(visualization_->Open(error)) result->Success(); else result->Error("visualization",error); }
    else if(call.method_name() == "close") { visualization_->Close(); result->Success(); }
    else if(call.method_name() == "state") result->Success(V(visualization_->State()));
    else if(call.method_name() == "bind") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if (!args) { result->Error("arguments", "Invalid visualization surface"); return; }
      auto number = [&](const char* key) -> int64_t {
        auto found = args->find(V(key));
        if (found != args->end()) {
          if (auto value = std::get_if<int64_t>(&found->second)) return *value;
          if (auto value = std::get_if<int32_t>(&found->second)) return *value;
        }
        return 0;
      };
      if (visualization_->Bind(reinterpret_cast<HWND>(static_cast<uintptr_t>(number("handle"))),
          static_cast<int>(number("x")), static_cast<int>(number("y")),
          static_cast<int>(number("width")), static_cast<int>(number("height")))) result->Success();
      else result->Error("surface", "The visualization panel is unavailable.");
    }
    else if(call.method_name() == "command") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if(!args) { result->Error("arguments","Invalid visualization command"); return; }
      auto number=[&](const char* key,int fallback) { auto found=args->find(V(key)); if(found != args->end()) { if(auto value=std::get_if<int32_t>(&found->second)) return *value; } return fallback; };
      std::wstring path; auto found=args->find(V("path"));
      if(found != args->end()) { if(auto value=std::get_if<std::string>(&found->second)) { int size=MultiByteToWideChar(CP_UTF8,0,value->c_str(),-1,nullptr,0); if(size > 0 && size <= 32768) { path.resize(static_cast<size_t>(size)); MultiByteToWideChar(CP_UTF8,0,value->c_str(),-1,path.data(),size); path.pop_back(); } } }
      int op=number("op",0);
      uint32_t sequence = 0;
      if(op < 1 || op > 8 || !visualization_->Send(static_cast<crossamp::visualization::Op>(op),number("a",0),number("b",0),path,&sequence)) result->Error("busy","The visualization is unavailable or busy. Try again.");
      else result->Success(V(static_cast<int64_t>(sequence)));
    } else result->NotImplemented();
  });
  classicOwner = GetHandle();
  DesktopMultiWindowSetWindowCreatedCallback([](void* controller) {
    auto* view = reinterpret_cast<flutter::FlutterViewController*>(controller);
    // Register only services used by auxiliary engines. Native menus are
    // dispatched through main because contextual_menu owns a process-global channel.
    auto* engine = view->engine();
    DesktopMultiWindowPluginRegisterWithRegistrar(engine->GetRegistrarForPlugin("DesktopMultiWindowPlugin"));
    WindowManagerPluginRegisterWithRegistrar(engine->GetRegistrarForPlugin("WindowManagerPlugin"));
    DWORD squareCorners = DWMWCP_DONOTROUND;
    HWND window = GetAncestor(view->view()->GetNativeWindow(), GA_ROOT);
    auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
        engine->messenger(), "crossamp/surface", &flutter::StandardMethodCodec::GetInstance());
    const HWND surface = view->view()->GetNativeWindow();
    channel->SetMethodCallHandler([surface](const auto& call, auto result) {
      if (call.method_name() == "handle")
        result->Success(flutter::EncodableValue(static_cast<int64_t>(reinterpret_cast<uintptr_t>(surface))));
      else result->NotImplemented();
    });
    surfaceChannels.push_back(std::move(channel));
    ConfigureClassicWindow(window);
    // Owned top-level windows follow the player through Alt+Tab/minimize and
    // stay in its z-order group without becoming globally always-on-top.
    SetWindowLongPtr(window, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(classicOwner));
    DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE,
                         &squareCorners, sizeof(squareCorners));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Disable Windows 11 rounded corners so the skin renders pixel-accurate.
  DWORD cornerPref = DWMWCP_DONOTROUND;
  DwmSetWindowAttribute(GetHandle(), DWMWA_WINDOW_CORNER_PREFERENCE,
                        &cornerPref, sizeof(cornerPref));

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  system_channel_.reset();
  system_controls_.reset();
  visualization_channel_.reset();
  visualization_.reset();
  lifecycle_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kShutdownWindows) {
    // Only the main Dart owner requests this after stopping audio and flushing
    // preferences. Multi-engine teardown stalls for 6-7 seconds even when all
    // child HWNDs are destroyed first. End our own process without running the
    // problematic plugin/engine destructors; Windows releases its resources.
    if (system_controls_) system_controls_->Dispose(false);
    if (visualization_) visualization_->Close();
    TerminateProcess(GetCurrentProcess(), EXIT_SUCCESS);
    return 0;
  }
  if (system_controls_) {
    const auto result = system_controls_->HandleMessage(message, wparam, lparam);
    if (result) return *result;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_DISPLAYCHANGE: {
      const auto stage = KaraokeStageWindow();
      if (stage && !MonitorFromWindow(stage, MONITOR_DEFAULTTONULL)) {
        MONITORINFO monitor{sizeof(MONITORINFO)};
        if (GetMonitorInfoW(MonitorFromWindow(stage, MONITOR_DEFAULTTONEAREST), &monitor)) {
          const auto& work = karaokeFullscreenFrames.count(stage) ? monitor.rcMonitor : monitor.rcWork;
          SetWindowPos(stage, nullptr, work.left, work.top,
              work.right - work.left, work.bottom - work.top, SWP_NOZORDER | SWP_NOACTIVATE);
        }
      }
      break;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
