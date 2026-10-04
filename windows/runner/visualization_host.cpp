#include "visualization_host.h"
#include <chrono>
#include <cstring>
#include <vector>
namespace {
std::wstring Directory() {
  wchar_t buffer[32768]{};
  GetModuleFileNameW(nullptr, buffer, 32768);
  std::wstring path(buffer);
  return path.substr(0, path.find_last_of(L"\\/"));
}
std::string Utf8(const wchar_t *text) {
  int size =
      WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1)
    return {};
  std::string result(static_cast<size_t>(size), 0);
  WideCharToMultiByte(CP_UTF8, 0, text, -1, result.data(), size, nullptr,
                      nullptr);
  result.pop_back();
  return result;
}
bool Lock(HANDLE mutex) {
  DWORD result = WaitForSingleObject(mutex, 2);
  return result == WAIT_OBJECT_0 || result == WAIT_ABANDONED;
}
} // namespace
bool VisualizationHost::Open(std::string &error) {
  if (process_ && WaitForSingleObject(process_, 0) == WAIT_TIMEOUT)
    return true;
  Close();
  HMODULE rust = GetModuleHandleW(L"rust_lib_cross_amp.dll");
  readPcm_ = reinterpret_cast<ReadPcm>(
      GetProcAddress(rust, "crossamp_visualization_pcm"));
  enable_ = reinterpret_cast<Enable>(
      GetProcAddress(rust, "crossamp_visualization_enable"));
  if (!readPcm_ || !enable_) {
    error = "A PCM átadás nem érhető el. Építsd újra a natív hangmotort.";
    return false;
  }
  SECURITY_ATTRIBUTES attributes{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  mapping_ =
      CreateFileMappingW(INVALID_HANDLE_VALUE, &attributes, PAGE_READWRITE, 0,
                         sizeof(visualization::Shared), nullptr);
  mutex_ = CreateMutexW(&attributes, FALSE, nullptr);
  if (mapping_)
    shared_ = static_cast<visualization::Shared *>(MapViewOfFile(
        mapping_, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(visualization::Shared)));
  job_ = CreateJobObjectW(nullptr, nullptr);
  if (!shared_ || !mutex_ || !job_) {
    error = "Nem hozható létre a vizualizáció IPC-csatornája.";
    Close();
    return false;
  }
  *shared_ = {};
  shared_->abi = visualization::kAbi;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags =
      JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_PROCESS_MEMORY;
  limits.ProcessMemoryLimit = 512ULL * 1024 * 1024;
  if (!SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &limits,
                               sizeof(limits))) {
    error = "A renderelő életciklus-védelme nem hozható létre.";
    Close();
    return false;
  }
  SIZE_T bytes = 0;
  InitializeProcThreadAttributeList(nullptr, 1, 0, &bytes);
  std::vector<char> storage(bytes);
  auto *list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
  if (!InitializeProcThreadAttributeList(list, 1, 0, &bytes)) {
    error = "A renderelő indítása sikertelen.";
    Close();
    return false;
  }
  HANDLE handles[]{mapping_, mutex_};
  bool attributesOk = UpdateProcThreadAttribute(
                          list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handles,
                          sizeof(handles), nullptr, nullptr) != FALSE;
  STARTUPINFOEXW startup{};
  startup.StartupInfo.cb = sizeof(startup);
  startup.lpAttributeList = list;
  PROCESS_INFORMATION child{};
  auto executable = Directory() + L"\\crossamp_visualizer.exe";
  auto command = L"\"" + executable + L"\" " +
                 std::to_wstring(reinterpret_cast<uintptr_t>(mapping_)) + L" " +
                 std::to_wstring(reinterpret_cast<uintptr_t>(mutex_)) + L" " +
                 std::to_wstring(reinterpret_cast<uintptr_t>(owner_));
  bool created =
      attributesOk &&
      CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr, TRUE,
                     CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT, nullptr,
                     Directory().c_str(), &startup.StartupInfo, &child);
  DeleteProcThreadAttributeList(list);
  if (!created) {
    error =
        "A vizualizációs segédprogram hiányzik vagy nem indítható (Windows " +
        std::to_string(GetLastError()) + ").";
    Close();
    return false;
  }
  process_ = child.hProcess;
  if (!AssignProcessToJobObject(job_, process_)) {
    TerminateProcess(process_, 1);
    CloseHandle(child.hThread);
    error = "A renderelő nem kapcsolható az alkalmazás életciklusához.";
    Close();
    return false;
  }
  ResumeThread(child.hThread);
  CloseHandle(child.hThread);
  stopping_ = false;
  enable_(1);
  pump_ = std::thread([this] {
    visualization::Pcm pcm{};
    while (!stopping_ && WaitForSingleObject(process_, 0) == WAIT_TIMEOUT) {
      if (readPcm_(&pcm) && Lock(mutex_)) {
        shared_->pcm = pcm;
        shared_->updated = GetTickCount64();
        ReleaseMutex(mutex_);
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(4));
    }
  });
  return true;
}
void VisualizationHost::Close() {
  stopping_ = true;
  if (pump_.joinable())
    pump_.join();
  if (enable_)
    enable_(0);
  if (process_) {
    Send(visualization::Op::close, 0, 0, L"");
    if (WaitForSingleObject(process_, 1500) == WAIT_TIMEOUT)
      TerminateProcess(process_, 1);
    CloseHandle(process_);
    process_ = nullptr;
  }
  if (shared_) {
    UnmapViewOfFile(shared_);
    shared_ = nullptr;
  }
  if (mapping_) {
    CloseHandle(mapping_);
    mapping_ = nullptr;
  }
  if (mutex_) {
    CloseHandle(mutex_);
    mutex_ = nullptr;
  }
  if (job_) {
    CloseHandle(job_);
    job_ = nullptr;
  }
}
bool VisualizationHost::Send(visualization::Op op, int a, int b,
                             const std::wstring &path) {
  if (!shared_ || !process_ ||
      WaitForSingleObject(process_, 0) != WAIT_TIMEOUT ||
      path.size() >= 32768 || !Lock(mutex_))
    return false;
  bool available = shared_->write - shared_->read < 4;
  if (available) {
    auto &command = shared_->commands[shared_->write % 4];
    command = {};
    command.op = op;
    command.a = a;
    command.b = b;
    wcscpy_s(command.path, path.c_str());
    ++shared_->write;
  }
  ReleaseMutex(mutex_);
  return available;
}
flutter::EncodableMap VisualizationHost::State() {
  using V = flutter::EncodableValue;
  bool running = process_ && WaitForSingleObject(process_, 0) == WAIT_TIMEOUT;
  visualization::Status status{};
  if (shared_ && Lock(mutex_)) {
    status = shared_->status;
    shared_->status.event = 0;
    ReleaseMutex(mutex_);
  }
  FILETIME creation{}, exit{}, kernel{}, user{};
  uint64_t cpu = 0;
  if (process_ && GetProcessTimes(process_, &creation, &exit, &kernel, &user))
    cpu = (static_cast<uint64_t>(kernel.dwHighDateTime) << 32) +
          kernel.dwLowDateTime +
          (static_cast<uint64_t>(user.dwHighDateTime) << 32) +
          user.dwLowDateTime;
  DWORD exitCode = 0;
  if (process_ && !running)
    GetExitCodeProcess(process_, &exitCode);
  return {
      {V("pid"),
       V(static_cast<int64_t>(process_ ? GetProcessId(process_) : 0))},
      {V("exitCode"), V(static_cast<int64_t>(exitCode))},
      {V("running"), V(running)},
      {V("ready"), V(status.alive != 0 && running)},
      {V("visible"), V(status.visible != 0)},
      {V("fullscreen"), V(status.fullscreen != 0)},
      {V("frames"), V(static_cast<int64_t>(status.frames))},
      {V("pcmFrames"), V(static_cast<int64_t>(status.pcmFrames))},
      {V("hash"), V(static_cast<int64_t>(status.hash & 0x7fffffffffffffffULL))},
      {V("rms"), V(status.rms)},
      {V("fps"), V(status.fps)},
      {V("cpu100ns"), V(static_cast<int64_t>(cpu))},
      {V("width"), V(static_cast<int>(status.width))},
      {V("height"), V(static_cast<int>(status.height))},
      {V("rate"), V(static_cast<int>(status.rate))},
      {V("outerWidth"), V(static_cast<int>(status.outerWidth))},
      {V("outerHeight"), V(static_cast<int>(status.outerHeight))},
      {V("audioActive"), V(status.audioActive != 0)},
      {V("commands"), V(static_cast<int>(status.commands))},
      {V("preset"), V(Utf8(status.preset))},
      {V("event"), V(static_cast<int>(status.event))},
      {V("gpu"), V(Utf8(status.gpu))},
      {V("error"), V(!running && process_ && !status.error[0]
                         ? "A renderelő leállt. A zene tovább szól; "
                           "újranyithatod a vizualizációt."
                         : Utf8(status.error))}};
}
