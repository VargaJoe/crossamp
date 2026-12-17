#include "system_controls_host.h"

#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <iostream>
#include <string>
#include <vector>

namespace {
crossamp::SystemControlsHost* host = nullptr;
int failures = 0;
void Check(bool valid, const char* name) {
  std::cout << (valid ? "PASS " : "FAIL ") << name << '\n';
  if (!valid) ++failures;
}
LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wp, LPARAM lp) {
  if (host) {
    const auto handled = host->HandleMessage(message, wp, lp);
    if (handled) return *handled;
  }
  return DefWindowProcW(window, message, wp, lp);
}
void Pump() {
  MSG message{};
  while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
}
void PumpInput() {
  const auto deadline = GetTickCount64() + 250;
  do {
    Pump();
    MsgWaitForMultipleObjectsEx(0, nullptr, 10, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
  } while (GetTickCount64() < deadline);
  Pump();
}
HWND MakeWindow(const wchar_t* name, HWND owner = nullptr) {
  return CreateWindowExW(0, name, L"CrossAmp system host proof",
      owner ? WS_POPUP : WS_OVERLAPPEDWINDOW, 80, 80, 280, 100,
      owner, nullptr, GetModuleHandleW(nullptr), nullptr);
}
bool Has(const std::vector<std::string>& values, const std::string& value) {
  return std::find(values.begin(), values.end(), value) != values.end();
}
}  // namespace

int main() {
  const auto instance = GetModuleHandleW(nullptr);
  WNDCLASSW cls{};
  cls.lpfnWndProc = WindowProc;
  cls.hInstance = instance;
  cls.lpszClassName = L"CrossAmpSystemProof";
  RegisterClassW(&cls);
  cls.lpszClassName = L"FLUTTER_MULTI_WINDOW_WIN32_WINDOW";
  RegisterClassW(&cls);
  HWND owner = MakeWindow(L"CrossAmpSystemProof");
  HWND visible = MakeWindow(L"FLUTTER_MULTI_WINDOW_WIN32_WINDOW", owner);
  HWND hidden = MakeWindow(L"FLUTTER_MULTI_WINDOW_WIN32_WINDOW", owner);
  HWND competitor = MakeWindow(L"CrossAmpSystemProof");
  Check(owner && visible && hidden && competitor, "native owner/panel windows created");
  ShowWindow(owner, SW_SHOWNOACTIVATE);
  ShowWindow(visible, SW_SHOWNOACTIVATE);
  std::vector<std::string> commands;
  crossamp::SystemControlsHost controls(owner, [&](const char* command) { commands.emplace_back(command); });
  host = &controls;
  auto state = controls.Configure(false);
  Check(!state.hotkeys && !state.requested_hotkeys && state.registered_hotkeys.empty(),
      "disabled configuration owns no global keys");
  Check(state.tray_available, "real shell notification icon added");
  if (state.tray_available) {
    Check(controls.HideToTray() && !IsWindowVisible(owner) && !IsWindowVisible(visible),
        "hide removes owner and visible panels");
    Check(controls.HideToTray(), "repeated hide keeps original snapshot");
    controls.Show();
    Check(IsWindowVisible(owner) && IsWindowVisible(visible) && !IsWindowVisible(hidden),
        "show restores precisely the prior visible panel set");
    ShowWindow(owner, SW_MINIMIZE);
    Check(IsIconic(owner), "normal minimize remains available");
    Check(controls.HideToTray(), "hide from minimized succeeds");
    controls.Show();
    Check(!IsIconic(owner) && IsWindowVisible(owner) && IsWindowVisible(visible) && !IsWindowVisible(hidden),
        "open restores minimized player and original panels");
  }

  // Reserve an actual system-wide key on another HWND to prove collision
  // reporting rather than relying on a mocked RegisterHotKey return value.
  const bool reserved = RegisterHotKey(competitor, 1, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'S') != FALSE;
  Check(reserved, "proof reserves Ctrl+Alt+S on a competing native owner");
  state = controls.Configure(true);
  Check(state.requested_hotkeys && !state.hotkeys && !state.hotkey_errors.empty() &&
      !Has(state.registered_hotkeys, "Ctrl+Alt+S"), "real hotkey collision is reported without claiming the binding");
  const auto repeated = controls.Configure(true);
  Check(state.registered_hotkeys == repeated.registered_hotkeys, "reconfigure does not duplicate owned registrations");

  if (Has(state.registered_hotkeys, "Ctrl+Alt+Space")) {
    const auto before = commands.size();
    SendMessageW(owner, WM_HOTKEY, 0x0CA4, MAKELPARAM(MOD_CONTROL | MOD_ALT, VK_SPACE));
    Check(commands.size() == before + 1 && commands.back() == "playPause",
        "native WM_HOTKEY routes to one owner command");
    // Deliver real keyboard input, including repeated keydown events, so the
    // proof covers the system registration and MOD_NOREPEAT behavior as well.
    INPUT input[9]{};
    const WORD keys[] = {VK_CONTROL, VK_MENU, VK_SPACE, VK_SPACE, VK_SPACE,
        VK_SPACE, VK_SPACE, VK_MENU, VK_CONTROL};
    for (size_t i = 0; i < 9; ++i) {
      input[i].type = INPUT_KEYBOARD;
      input[i].ki.wVk = keys[i];
      if (i >= 6) input[i].ki.dwFlags = KEYEVENTF_KEYUP;
    }
    SetForegroundWindow(owner);
    const auto before_input = commands.size();
    const UINT sent = SendInput(9, input, sizeof(INPUT));
    PumpInput();
    Check(sent == 9 && commands.size() == before_input + 1 &&
        commands.back() == "playPause", "real repeated keyboard input dispatches one global command");
  }
  if (Has(state.registered_hotkeys, "Media Play/Pause")) {
    const auto before = commands.size();
    SendMessageW(owner, WM_HOTKEY, 0x0CA0, MAKELPARAM(0, VK_MEDIA_PLAY_PAUSE));
    SendMessageW(owner, WM_APPCOMMAND, reinterpret_cast<WPARAM>(owner),
        MAKELPARAM(0, APPCOMMAND_MEDIA_PLAY_PAUSE));
    Check(commands.size() == before + 1 && commands.back() == "playPause",
        "registered media key and application-command echo dispatch once");
  }
  controls.Configure(false);
  {
    const auto before = commands.size();
    SendMessageW(owner, WM_APPCOMMAND, reinterpret_cast<WPARAM>(owner),
        MAKELPARAM(0, APPCOMMAND_MEDIA_NEXTTRACK));
    Check(commands.size() == before + 1 && commands.back() == "next",
        "foreground media commands work with global registration disabled");
  }
  if (reserved) UnregisterHotKey(competitor, 1);
  state = controls.Configure(true);
  Check(Has(state.registered_hotkeys, "Ctrl+Alt+S"), "released collision is recovered by reconfigure");

  if (state.tray_available) {
    controls.HideToTray();
    SendMessageW(owner, WM_APP + 52, 0, MAKELPARAM(NIN_KEYSELECT, 1));
    Check(IsWindowVisible(owner) && !commands.empty() && commands.back() == "show",
        "keyboard tray activation opens player through the owner callback");
    // Simulate Explorer's documented restart broadcast after deleting the icon
    // as Explorer would. Do not restart the user's shell.
    NOTIFYICONDATAW icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = owner;
    icon.uID = 1;
    Shell_NotifyIconW(NIM_DELETE, &icon);
    SendMessageW(owner, RegisterWindowMessageW(L"TaskbarCreated"), 0, 0);
    const auto restored = controls.Configure(true);
    Check(restored.tray_available, "TaskbarCreated re-adds the real shell icon");
    controls.HideToTray();
  }
  controls.Dispose();
  Check(IsWindowVisible(owner) && IsWindowVisible(visible) && !IsWindowVisible(hidden),
      "dispose restores a hidden player before removing its icon");
  const auto before = commands.size();
  SendMessageW(owner, WM_HOTKEY, 0x0CA0, 0);
  Check(commands.size() == before, "disposed callbacks cannot control playback");
  const bool released = RegisterHotKey(competitor, 2, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'S') != FALSE;
  Check(released, "dispose releases the actual global key");
  if (released) UnregisterHotKey(competitor, 2);
  controls.Dispose();
  host = nullptr;
  DestroyWindow(visible);
  DestroyWindow(hidden);
  DestroyWindow(owner);
  DestroyWindow(competitor);
  Pump();
  std::cout << "System host proof failures: " << failures << '\n';
  return failures ? 1 : 0;
}
