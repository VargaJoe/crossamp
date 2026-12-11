#include "visualization_ipc.h"
#include <GL/glew.h>
#include <projectM-4/projectM.h>
#include <psapi.h>
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using namespace crossamp::visualization;
void Require(bool value, const std::string& message) {
  if (!value) throw std::runtime_error(message + " (Win32 " + std::to_string(GetLastError()) + ")");
}
// Context below is an unchanged extracted copy of the existing WGL test context.
#include "wgl_probe.hpp"

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return {};
  int size = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  std::string result(size, 0);
  WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), result.data(), size, nullptr, nullptr);
  return result;
}
std::string Json(const std::string& value) {
  std::string result = "\"";
  for (unsigned char ch : value) {
    if (ch == '\\' || ch == '"') { result += '\\'; result += ch; }
    else if (ch < 32) {
      const char* digits = "0123456789abcdef";
      result += "\\u00"; result += digits[ch >> 4]; result += digits[ch & 15];
    } else result += ch;
  }
  return result + "\"";
}
std::wstring LoadedDll(HANDLE process) {
  HMODULE modules[1024]{};
  DWORD bytes = 0;
  Require(EnumProcessModulesEx(process, modules, sizeof(modules), &bytes, LIST_MODULES_64BIT) != 0 && bytes <= sizeof(modules), "Cannot enumerate owned renderer modules");
  for (DWORD i = 0; i < bytes / sizeof(HMODULE); ++i) {
    wchar_t path[32768]{};
    if (GetModuleFileNameExW(process, modules[i], path, static_cast<DWORD>(std::size(path)))) {
      if (_wcsicmp(fs::path(path).filename().c_str(), L"projectM-4.dll") == 0) return path;
    }
  }
  throw std::runtime_error("Owned process has no loaded projectM-4.dll");
}
struct Probe {
  std::string path, revision;
  double initial{}, changed{};
};
Probe BehaviorProbe() {
  Probe result;
  result.path = Utf8(LoadedDll(GetCurrentProcess()));
  char* revision = projectm_get_vcs_version_string();
  Require(revision != nullptr, "Missing VCS revision");
  result.revision = revision;
  projectm_free_string(revision);
  Context context;
  context.Create();
  projectm_handle engine = projectm_create();
  Require(engine != nullptr, "Behavior probe projectM create failed");
  result.initial = projectm_get_preset_duration(engine);
  projectm_set_preset_duration(engine, 42.0);
  result.changed = projectm_get_preset_duration(engine);
  projectm_destroy(engine);
  Require(result.changed == 42.0, "Existing duration setter/getter contract changed");
  Require(glGetError() == GL_NO_ERROR, "Behavior probe OpenGL error");
  return result;
}
void PrintProbe(const Probe& probe) {
  std::cout << "\"behaviorProbe\":{\"loadedDllPath\":" << Json(probe.path)
    << ",\"actualRevision\":" << Json(probe.revision)
    << ",\"initialPresetDurationSeconds\":" << probe.initial
    << ",\"setterRoundTripSeconds\":" << probe.changed << "}";
}
struct Child {
  HANDLE mapping{}, mutex{}, job{}, process{};
  Shared* shared{};
  HWND owner{};
  DWORD id{};
  ~Child() {
    if (job) CloseHandle(job); // Own child only; kill-on-job-close also covers exceptions.
    if (process) { WaitForSingleObject(process, 5000); CloseHandle(process); }
    if (shared) UnmapViewOfFile(shared);
    if (mapping) CloseHandle(mapping);
    if (mutex) CloseHandle(mutex);
    if (owner) DestroyWindow(owner);
  }
  void Create(const fs::path& helper) {
    WNDCLASSW klass{};
    klass.lpfnWndProc = DefWindowProcW;
    klass.hInstance = GetModuleHandleW(nullptr);
    klass.lpszClassName = L"CrossAmpUserLibraryProofOwner";
    Require(RegisterClassW(&klass) != 0, "Owner registration failed");
    owner = CreateWindowW(klass.lpszClassName, L"Isolated user library proof", WS_OVERLAPPEDWINDOW, 0, 0, 400, 300, nullptr, nullptr, klass.hInstance, nullptr);
    Require(owner != nullptr, "Hidden owner window failed");
    SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
    mapping = CreateFileMappingW(INVALID_HANDLE_VALUE, &security, PAGE_READWRITE, 0, sizeof(Shared), nullptr);
    mutex = CreateMutexW(&security, FALSE, nullptr);
    Require(mapping && mutex, "IPC objects failed");
    shared = static_cast<Shared*>(MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(Shared)));
    Require(shared != nullptr, "IPC mapping failed");
    *shared = {};
    shared->abi = kAbi;
    job = CreateJobObjectW(nullptr, nullptr);
    Require(job != nullptr, "Child job failed");
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_PROCESS_MEMORY;
    limits.ProcessMemoryLimit = 512ULL * 1024 * 1024;
    Require(SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits)) != 0, "Child job limits failed");
    SIZE_T bytes = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &bytes);
    std::vector<char> storage(bytes);
    auto* list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
    Require(InitializeProcThreadAttributeList(list, 1, 0, &bytes) != 0, "Child attributes failed");
    HANDLE handles[]{mapping, mutex};
    bool attributesOk = UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handles, sizeof(handles), nullptr, nullptr) != FALSE;
    STARTUPINFOEXW startup{};
    startup.StartupInfo.cb = sizeof(startup);
    startup.StartupInfo.dwFlags = STARTF_USESHOWWINDOW;
    startup.StartupInfo.wShowWindow = SW_HIDE;
    startup.lpAttributeList = list;
    PROCESS_INFORMATION child{};
    auto command = L"\"" + helper.wstring() + L"\" " + std::to_wstring(reinterpret_cast<uintptr_t>(mapping)) + L" " + std::to_wstring(reinterpret_cast<uintptr_t>(mutex)) + L" " + std::to_wstring(reinterpret_cast<uintptr_t>(owner));
    bool created = attributesOk && CreateProcessW(helper.c_str(), command.data(), nullptr, nullptr, TRUE, CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT, nullptr, helper.parent_path().c_str(), &startup.StartupInfo, &child);
    DeleteProcThreadAttributeList(list);
    Require(created, "Isolated helper launch failed");
    process = child.hProcess;
    id = child.dwProcessId;
    if (!AssignProcessToJobObject(job, process)) {
      TerminateProcess(process, 1);
      CloseHandle(child.hThread);
      throw std::runtime_error("Cannot own helper lifecycle");
    }
    ResumeThread(child.hThread);
    CloseHandle(child.hThread);
  }
  void Lock() { Require(WaitForSingleObject(mutex, 1000) == WAIT_OBJECT_0, "IPC mutex failed"); }
  Status Snapshot() {
    Lock();
    Status value = shared->status;
    ReleaseMutex(mutex);
    return value;
  }
  void Send(Op operation, int a = 0, int b = 0, const fs::path& path = {}) {
    for (int attempt = 0; attempt < 100; ++attempt) {
      Lock();
      if (shared->write - shared->read < 4) {
        Command command{};
        command.op = operation; command.a = a; command.b = b;
        if (!path.empty()) wcscpy_s(command.path, path.c_str());
        shared->commands[shared->write % 4] = command;
        ++shared->write;
        ReleaseMutex(mutex);
        return;
      }
      ReleaseMutex(mutex);
      Sleep(10);
    }
    throw std::runtime_error("IPC command queue stayed full");
  }
  void PcmBlock(const float* samples, unsigned frames, uint64_t serial) {
    Lock();
    shared->pcm = {};
    shared->pcm.abi = kAbi;
    shared->pcm.count = frames;
    shared->pcm.rate = 48000;
    shared->pcm.playing = 1;
    shared->pcm.serial = serial;
    std::copy_n(samples, frames * 2, shared->pcm.samples);
    shared->updated = GetTickCount64();
    ReleaseMutex(mutex);
  }
};
void Pump() {
  MSG message{};
  while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
    TranslateMessage(&message); DispatchMessageW(&message);
  }
}
int wmain(int argc, wchar_t** argv) {
  try {
    std::cout << std::setprecision(16);
    Probe probe = BehaviorProbe();
    if (argc == 2 && std::wstring(argv[1]) == L"--probe-only") {
      std::cout << "{"; PrintProbe(probe); std::cout << "}\n";
      return 0;
    }
    Require(argc == 4, "Pass preset.milk decoded.f32le output directory");
    Require(probe.initial == 37.0, "Modified DLL default duration is not 37 seconds");
    const fs::path preset(argv[1]), pcmPath(argv[2]), output(argv[3]);
    fs::create_directories(output);
    auto bytes = fs::file_size(pcmPath);
    Require(bytes > 48000 * 8 * 6 && bytes % 8 == 0, "Decoded stereo PCM fixture too short/invalid");
    std::vector<float> decoded(static_cast<size_t>(bytes / sizeof(float)));
    std::ifstream input(pcmPath, std::ios::binary);
    input.read(reinterpret_cast<char*>(decoded.data()), static_cast<std::streamsize>(bytes));
    Require(input.good(), "Decoded PCM fixture read failed");
    double energy = 0;
    for (float sample : decoded) { Require(std::isfinite(sample), "Non-finite decoded sample"); energy += sample * sample; }
    Require(energy > 1.0, "Decoded PCM fixture is silent");
    Child child;
    auto helper = fs::path(probe.path).parent_path() / "isolated_renderer.exe";
    child.Create(helper);
    auto startup = GetTickCount64();
    Status status{};
    while (GetTickCount64() - startup < 20000) {
      Pump(); status = child.Snapshot();
      Require(WaitForSingleObject(child.process, 0) == WAIT_TIMEOUT, "Renderer exited during startup");
      Require(!status.error[0], "Renderer startup: " + Utf8(status.error));
      if (status.alive) break;
      Sleep(20);
    }
    Require(status.alive != 0, "Renderer startup timed out");
    auto childDll = LoadedDll(child.process);
    Require(_wcsicmp(childDll.c_str(), fs::path(probe.path).c_str()) == 0, "Renderer loaded a different DLL path");
    child.Send(Op::resize, 400, 300);
    child.Send(Op::preset, 0, 0, preset);
    child.Send(Op::visible, 1);
    struct Sample { uint64_t elapsed; Status status; };
    std::vector<Sample> observations;
    std::set<uint64_t> hashes;
    uint64_t serial = 0, framesSent = 0;
    const auto start = GetTickCount64();
    uint64_t nextSample = 0;
    bool firstCapture = false, secondCapture = false;
    while (GetTickCount64() - start < 6500) {
      const auto now = GetTickCount64();
      const auto elapsed = now - start;
      const auto offset = static_cast<size_t>(elapsed * 48);
      Require(offset + 960 <= decoded.size() / 2, "Decoded input exhausted");
      child.PcmBlock(decoded.data() + offset * 2, 960, ++serial);
      framesSent += 960;
      Pump();
      status = child.Snapshot();
      Require(WaitForSingleObject(child.process, 0) == WAIT_TIMEOUT, "Renderer exited during PCM rendering");
      Require(!status.error[0], "Renderer error: " + Utf8(status.error));
      if (elapsed >= nextSample) {
        observations.push_back({elapsed, status});
        if (status.hash) hashes.insert(status.hash);
        nextSample += 500;
      }
      if (!firstCapture && elapsed >= 2000) { child.Send(Op::capture, 0, 0, output / "frame-a.bmp"); firstCapture = true; }
      if (!secondCapture && elapsed >= 5000) { child.Send(Op::capture, 0, 0, output / "frame-b.bmp"); secondCapture = true; }
      Sleep(20);
    }
    status = child.Snapshot();
    Require(status.frames > 60 && status.pcmFrames > 20000 && status.audioActive && status.rms > 0.001, "PCM/render progression missing");
    Require(hashes.size() >= 3, "Framebuffer hash did not change across render observations");
    Require(fs::exists(output / "frame-a.bmp") && fs::exists(output / "frame-b.bmp"), "Framebuffer captures missing");
    child.Send(Op::close);
    Require(WaitForSingleObject(child.process, 5000) == WAIT_OBJECT_0, "Owned helper did not close cleanly");
    DWORD exit = 1;
    Require(GetExitCodeProcess(child.process, &exit) != 0 && exit == 0, "Owned helper exit failed");
    std::cout << "{"; PrintProbe(probe);
    std::cout << ",\"renderer\":{\"pid\":" << child.id << ",\"helperPath\":" << Json(Utf8(helper.wstring()))
      << ",\"loadedDllPath\":" << Json(Utf8(childDll)) << ",\"exitCode\":" << exit
      << ",\"finalFrames\":" << status.frames << ",\"finalPcmFrames\":" << status.pcmFrames
      << ",\"finalRms\":" << status.rms << ",\"distinctFramebufferHashes\":" << hashes.size()
      << ",\"gpu\":" << Json(Utf8(status.gpu)) << "},\"pcm\":{\"decodedFile\":" << Json(Utf8(pcmPath.wstring()))
      << ",\"sampleRate\":48000,\"channels\":2,\"encoding\":\"f32le\",\"inputFrames\":" << decoded.size() / 2
      << ",\"publishedSnapshotFrames\":" << framesSent << ",\"fixtureRms\":" << std::sqrt(energy / decoded.size()) << "},\"observations\":[";
    for (size_t i = 0; i < observations.size(); ++i) {
      if (i) std::cout << ',';
      auto& value = observations[i];
      std::cout << "{\"elapsedMs\":" << value.elapsed << ",\"frames\":" << value.status.frames
        << ",\"pcmFrames\":" << value.status.pcmFrames << ",\"framebufferHash\":\"" << value.status.hash
        << "\",\"rms\":" << value.status.rms << ",\"audioActive\":" << value.status.audioActive << "}";
    }
    std::cout << "],\"qualification\":\"isolated unchanged renderer plus real FFmpeg-decoded WAV PCM replacement proof\"}\n";
    return 0;
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
  }
}
