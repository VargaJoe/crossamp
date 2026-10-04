#pragma once
#include "visualization_ipc.h"
#include <atomic>
#include <flutter/encodable_value.h>
#include <memory>
#include <string>
#include <thread>
#include <windows.h>
class VisualizationHost {
public:
  explicit VisualizationHost(HWND owner) : owner_(owner) {}
  ~VisualizationHost() { Close(); }
  bool Open(std::string &error);
  void Close();
  bool Send(visualization::Op op, int a, int b, const std::wstring &path);
  flutter::EncodableMap State();

private:
  HWND owner_;
  HANDLE mapping_ = nullptr, mutex_ = nullptr, job_ = nullptr,
         process_ = nullptr;
  visualization::Shared *shared_ = nullptr;
  std::thread pump_;
  std::atomic<bool> stopping_{false};
  using ReadPcm = uint32_t (*)(visualization::Pcm *);
  using Enable = void (*)(uint32_t);
  ReadPcm readPcm_ = nullptr;
  Enable enable_ = nullptr;
};
