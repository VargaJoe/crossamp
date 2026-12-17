// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#include "system_controls_host.h"

#include <shellapi.h>
#include <windowsx.h>

#include <utility>

#include "resource.h"

namespace crossamp {
namespace {
constexpr UINT kTrayCallback = WM_APP + 52;
constexpr UINT kTrayId = 1;
constexpr int kHotkeyBase = 0x0CA0;

struct Hotkey {
  UINT modifiers;
  UINT key;
  const char* name;
  const char* command;
  int app_command;
};
constexpr std::array<Hotkey, 8> kHotkeys{{
    {0, VK_MEDIA_PLAY_PAUSE, "Media Play/Pause", "playPause", APPCOMMAND_MEDIA_PLAY_PAUSE},
    {0, VK_MEDIA_NEXT_TRACK, "Media Next", "next", APPCOMMAND_MEDIA_NEXTTRACK},
    {0, VK_MEDIA_PREV_TRACK, "Media Previous", "previous", APPCOMMAND_MEDIA_PREVIOUSTRACK},
    {0, VK_MEDIA_STOP, "Media Stop", "stop", APPCOMMAND_MEDIA_STOP},
    {MOD_CONTROL | MOD_ALT, VK_SPACE, "Ctrl+Alt+Space", "playPause", 0},
    {MOD_CONTROL | MOD_ALT, VK_RIGHT, "Ctrl+Alt+Right", "next", 0},
    {MOD_CONTROL | MOD_ALT, VK_LEFT, "Ctrl+Alt+Left", "previous", 0},
    {MOD_CONTROL | MOD_ALT, 'S', "Ctrl+Alt+S", "stop", 0},
}};

NOTIFYICONDATAW IconData(HWND owner) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = owner;
  data.uID = kTrayId;
  return data;
}
}  // namespace

SystemControlsHost::SystemControlsHost(HWND owner, CommandHandler on_command)
    : owner_(owner), on_command_(std::move(on_command)),
      taskbar_created_(RegisterWindowMessageW(L"TaskbarCreated")) {}

SystemControlsHost::~SystemControlsHost() { Dispose(false); }

SystemControlsHost::Configuration SystemControlsHost::Configure(bool hotkeys) {
  active_ = true;
  Configuration result;
  result.requested_hotkeys = hotkeys;
  if (!hotkeys) UnregisterHotkeys();
  for (size_t i = 0; i < kHotkeys.size(); ++i) {
    const auto& binding = kHotkeys[i];
    if (hotkeys && !registered_[i]) {
      registered_[i] = RegisterHotKey(owner_, kHotkeyBase + static_cast<int>(i),
          binding.modifiers | MOD_NOREPEAT, binding.key) != FALSE;
      if (!registered_[i]) {
        const DWORD error = GetLastError();
        result.hotkey_errors.push_back(std::string(binding.name) +
            ": Windows error " + std::to_string(error));
      }
    }
    if (registered_[i]) result.registered_hotkeys.emplace_back(binding.name);
  }
  result.hotkeys = hotkeys && result.hotkey_errors.empty();
  result.tray_available = EnsureTray();
  return result;
}

bool SystemControlsHost::EnsureTray() {
  if (tray_available_) return true;
  auto data = IconData(owner_);
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayCallback;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  if (!data.hIcon) data.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
  wcscpy_s(data.szTip, L"CrossAmp");
  if (!Shell_NotifyIconW(NIM_ADD, &data)) return false;
  data.uVersion = NOTIFYICON_VERSION_4;
  if (!Shell_NotifyIconW(NIM_SETVERSION, &data)) {
    Shell_NotifyIconW(NIM_DELETE, &data);
    return false;
  }
  tray_available_ = true;
  return true;
}

void SystemControlsHost::RemoveTray() {
  if (!tray_available_) return;
  auto data = IconData(owner_);
  Shell_NotifyIconW(NIM_DELETE, &data);
  tray_available_ = false;
}

BOOL CALLBACK SystemControlsHost::SnapshotPanel(HWND window, LPARAM context) {
  auto* snapshot = reinterpret_cast<SnapshotContext*>(context);
  if (GetWindow(window, GW_OWNER) != snapshot->owner) return TRUE;
  wchar_t class_name[128]{};
  GetClassNameW(window, class_name, 128);
  // Exclude temporary menus, IME and plugin utility HWNDs from the panel set.
  const std::wstring name(class_name);
  if (name != L"FLUTTER_MULTI_WINDOW_WIN32_WINDOW" &&
      name != L"CrossAmpVisualization") return TRUE;
  SavedWindow saved{window, IsWindowVisible(window) != FALSE, {}};
  saved.placement.length = sizeof(WINDOWPLACEMENT);
  if (GetWindowPlacement(window, &saved.placement))
    snapshot->windows->push_back(saved);
  return TRUE;
}

bool SystemControlsHost::HideToTray() {
  if (!active_ || !EnsureTray()) return false;
  if (hidden_) return true;  // Never replace the original visibility snapshot.
  owner_placement_.length = sizeof(WINDOWPLACEMENT);
  if (!GetWindowPlacement(owner_, &owner_placement_)) return false;
  owner_was_minimized_ = IsIconic(owner_) != FALSE;
  panels_.clear();
  SnapshotContext snapshot{owner_, &panels_};
  EnumWindows(SnapshotPanel, reinterpret_cast<LPARAM>(&snapshot));
  hidden_ = true;
  // Hide the panels first: hiding an owner can change its popup visibility.
  for (const auto& panel : panels_) {
    // Calling SW_HIDE on an automatically hidden popup clears the system's
    // restore-on-owner-open flag. Leave those popups for Windows to restore.
    if (panel.visible) ShowWindow(panel.handle, SW_HIDE);
  }
  ShowWindow(owner_, SW_HIDE);
  return true;
}

void SystemControlsHost::Show() {
  if (hidden_) {
    auto placement = owner_placement_;
    // Explicit Open means bring the player back, even if Hide was invoked while
    // minimized. Its restored size/position (including maximized state) survive.
    if (placement.showCmd == SW_SHOWMINIMIZED ||
        placement.showCmd == SW_MINIMIZE ||
        placement.showCmd == SW_SHOWMINNOACTIVE) {
      placement.showCmd = (placement.flags & WPF_RESTORETOMAXIMIZED)
          ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
    }
    SetWindowPlacement(owner_, &placement);
    ShowWindow(owner_, placement.showCmd);
    for (const auto& panel : panels_) {
      // An engine may close a panel while hidden. Do not resurrect/reuse HWNDs
      // that no longer belong to this player.
      if (!IsWindow(panel.handle) || GetWindow(panel.handle, GW_OWNER) != owner_)
        continue;
      if (owner_was_minimized_ && !panel.visible) continue;
      auto saved = panel.placement;
      saved.showCmd = panel.visible ? SW_SHOWNOACTIVATE : SW_HIDE;
      SetWindowPlacement(panel.handle, &saved);
      ShowWindow(panel.handle, saved.showCmd);
    }
    panels_.clear();
    hidden_ = false;
  } else {
    ShowWindow(owner_, IsIconic(owner_) ? SW_RESTORE : SW_SHOW);
  }
  SetForegroundWindow(owner_);
}

void SystemControlsHost::UnregisterHotkeys() {
  for (size_t i = 0; i < registered_.size(); ++i) {
    if (registered_[i]) {
      UnregisterHotKey(owner_, kHotkeyBase + static_cast<int>(i));
      registered_[i] = false;
    }
  }
}

void SystemControlsHost::Dispose(bool restore_window) {
  active_ = false;
  UnregisterHotkeys();
  if (restore_window && hidden_) Show();
  RemoveTray();
  panels_.clear();
  hidden_ = false;
}

void SystemControlsHost::Dispatch(const char* command) {
  if (active_ && on_command_) on_command_(command);
}

void SystemControlsHost::OpenTrayMenu(POINT position) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenuW(menu, MF_STRING, 1, L"Open CrossAmp");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 2, L"Play / Pause");
  AppendMenuW(menu, MF_STRING, 3, L"Next");
  AppendMenuW(menu, MF_STRING, 4, L"Previous");
  AppendMenuW(menu, MF_STRING, 5, L"Stop");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 6, L"Quit CrossAmp");
  SetMenuDefaultItem(menu, 1, FALSE);
  // Required by the shell for dismissing a notification-area context menu.
  SetForegroundWindow(owner_);
  const UINT selected = TrackPopupMenuEx(menu,
      TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
      position.x, position.y, owner_, nullptr);
  DestroyMenu(menu);
  PostMessageW(owner_, WM_NULL, 0, 0);
  switch (selected) {
    case 1: Show(); Dispatch("show"); break;
    case 2: Dispatch("playPause"); break;
    case 3: Dispatch("next"); break;
    case 4: Dispatch("previous"); break;
    case 5: Dispatch("stop"); break;
    case 6: Dispatch("quit"); break;
  }
}

std::optional<LRESULT> SystemControlsHost::HandleMessage(
    UINT message, WPARAM wparam, LPARAM lparam) {
  if (!active_) return std::nullopt;
  if (taskbar_created_ && message == taskbar_created_) {
    tray_available_ = false;
    // Explorer discarded its icons. If re-adding fails, keep the app reachable.
    if (!EnsureTray() && hidden_) { Show(); Dispatch("show"); }
    return 0;
  }
  if (message == WM_HOTKEY) {
    const auto index = static_cast<size_t>(wparam - kHotkeyBase);
    if (index < registered_.size() && registered_[index]) {
      Dispatch(kHotkeys[index].command);
      return 0;
    }
  }
  if (message == WM_APPCOMMAND) {
    const int command = GET_APPCOMMAND_LPARAM(lparam);
    for (size_t i = 0; i < 4; ++i) {
      if (command == kHotkeys[i].app_command) {
        // A registered media key is delivered through WM_HOTKEY. Consume its
        // application-command echo rather than sending a second toggle/skip.
        // Unregistered keys still work while the player has foreground focus.
        if (!registered_[i]) Dispatch(kHotkeys[i].command);
        return TRUE;
      }
    }
  }
  if (message == kTrayCallback && HIWORD(lparam) == kTrayId) {
    const UINT notification = LOWORD(lparam);
    if (notification == NIN_SELECT || notification == NIN_KEYSELECT ||
        notification == WM_LBUTTONDBLCLK) {
      Show();
      Dispatch("show");
    } else if (notification == WM_CONTEXTMENU) {
      POINT position{GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)};
      if (position.x == -1 && position.y == -1) GetCursorPos(&position);
      OpenTrayMenu(position);
    }
    return 0;
  }
  return std::nullopt;
}

}  // namespace crossamp
