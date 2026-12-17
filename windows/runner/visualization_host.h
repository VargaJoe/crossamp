// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#pragma once
#include "visualization_ipc.h"
#include <atomic>
#include <flutter/encodable_value.h>
#include <memory>
#include <string>
#include <thread>
#include <windows.h>

namespace crossamp {

class VisualizationHost {
public:
  explicit VisualizationHost(HWND owner) : owner_(owner) {}
  ~VisualizationHost() { Close(); }
  bool Open(std::string &error);
  void Close();
  bool Send(visualization::Op op, int a, int b, const std::wstring &path,
            uint32_t *sequence = nullptr);
  flutter::EncodableMap State();
  bool Bind(HWND surface, int x, int y, int width, int height);

private:
  HWND owner_;
  HANDLE mapping_ = nullptr, mutex_ = nullptr, job_ = nullptr,
         process_ = nullptr;
  visualization::Shared *shared_ = nullptr;
  visualization::Status lastStatus_{};
  std::thread pump_;
  std::atomic<bool> stopping_{false};
  using ReadPcm = uint32_t (*)(visualization::Pcm *);
  using Enable = void (*)(uint32_t);
  ReadPcm readPcm_ = nullptr;
  Enable enable_ = nullptr;
  HWND surface_ = nullptr;
  int x_ = 0, y_ = 0, width_ = 640, height_ = 400;
};

}  // namespace crossamp
