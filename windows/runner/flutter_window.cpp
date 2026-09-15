#include "flutter_window.h"

#include <dwmapi.h>
#include <optional>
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
constexpr UINT kShutdownWindows = WM_APP + 51;
void ConfigureClassicWindow(HWND window) {
  // A hidden caption still imposes the system minimum caption height. Remove
  // the native frame so a classic 14-pixel windowshade can have its real size.
  const LONG_PTR style = GetWindowLongPtr(window, GWL_STYLE);
  SetWindowLongPtr(window, GWL_STYLE, style & ~(WS_CAPTION | WS_THICKFRAME));
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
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
  lifecycle_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "crossamp/lifecycle",
      &flutter::StandardMethodCodec::GetInstance());
  lifecycle_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "shutdown") {
      result->Success();
      PostMessage(GetHandle(), kShutdownWindows, 0, 0);
    } else {
      result->NotImplemented();
    }
  });
  DesktopMultiWindowSetWindowCreatedCallback([](void* controller) {
    auto* view = reinterpret_cast<flutter::FlutterViewController*>(controller);
    // Register only services used by auxiliary engines. Native menus are
    // dispatched through main because contextual_menu owns a process-global channel.
    auto* engine = view->engine();
    DesktopMultiWindowPluginRegisterWithRegistrar(engine->GetRegistrarForPlugin("DesktopMultiWindowPlugin"));
    WindowManagerPluginRegisterWithRegistrar(engine->GetRegistrarForPlugin("WindowManagerPlugin"));
    DWORD squareCorners = DWMWCP_DONOTROUND;
    HWND window = GetAncestor(view->view()->GetNativeWindow(), GA_ROOT);
    ConfigureClassicWindow(window);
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
    TerminateProcess(GetCurrentProcess(), EXIT_SUCCESS);
    return 0;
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
