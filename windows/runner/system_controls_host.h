// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#ifndef RUNNER_SYSTEM_CONTROLS_HOST_H_
#define RUNNER_SYSTEM_CONTROLS_HOST_H_

#include <windows.h>

#include <array>
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace crossamp {

// The main engine owns this host. Its callback only forwards commands to Dart;
// playback and application shutdown stay on the existing owner command path.
class SystemControlsHost {
 public:
  struct Configuration {
    bool requested_hotkeys = false;
    bool hotkeys = false;
    bool tray_available = false;
    std::vector<std::string> hotkey_errors;
    std::vector<std::string> registered_hotkeys;
  };

  using CommandHandler = std::function<void(const char*)>;
  SystemControlsHost(HWND owner, CommandHandler on_command);
  ~SystemControlsHost();
  SystemControlsHost(const SystemControlsHost&) = delete;
  SystemControlsHost& operator=(const SystemControlsHost&) = delete;

  Configuration Configure(bool hotkeys);
  bool HideToTray();
  void Show();
  void Dispose(bool restore_window = true);
  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  struct SavedWindow {
    HWND handle;
    bool visible;
    WINDOWPLACEMENT placement;
  };
  struct SnapshotContext {
    HWND owner;
    std::vector<SavedWindow>* windows;
  };
  static BOOL CALLBACK SnapshotPanel(HWND window, LPARAM context);
  bool EnsureTray();
  void RemoveTray();
  void UnregisterHotkeys();
  void OpenTrayMenu(POINT position);
  void Dispatch(const char* command);

  HWND owner_;
  CommandHandler on_command_;
  UINT taskbar_created_ = 0;
  bool active_ = false;
  bool tray_available_ = false;
  bool hidden_ = false;
  bool owner_was_minimized_ = false;
  std::array<bool, 8> registered_{};
  WINDOWPLACEMENT owner_placement_{sizeof(WINDOWPLACEMENT)};
  std::vector<SavedWindow> panels_;
};

}  // namespace crossamp

#endif  // RUNNER_SYSTEM_CONTROLS_HOST_H_
