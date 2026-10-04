#include "visualization_ipc.h"
#include <GL/glew.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <projectM-4/projectM.h>
#include <string>
#include <thread>
#include <vector>
namespace {
using namespace visualization;
Shared *shared = nullptr;
HANDLE mutex = nullptr;
HWND window = nullptr, owner = nullptr;
Status status{};
bool quit = false, fullscreen = false;
RECT saved{};
int targetFps = 30;
std::wstring loadError;
std::wstring Widen(const char *input) {
  int count = MultiByteToWideChar(CP_UTF8, 0, input, -1, nullptr, 0);
  if (count <= 0)
    return L"Ismeretlen motorhiba";
  std::wstring output(static_cast<size_t>(count), 0);
  MultiByteToWideChar(CP_UTF8, 0, input, -1, output.data(), count);
  output.pop_back();
  return output;
}
std::string Utf8(const std::wstring &input) {
  int count = WideCharToMultiByte(CP_UTF8, 0, input.c_str(), -1, nullptr, 0,
                                  nullptr, nullptr);
  std::string output(static_cast<size_t>(count), 0);
  WideCharToMultiByte(CP_UTF8, 0, input.c_str(), -1, output.data(), count,
                      nullptr, nullptr);
  if (count)
    output.pop_back();
  return output;
}
void Error(const std::wstring &value) {
  wcsncpy_s(status.error, value.c_str(), _TRUNCATE);
}
void Failed(const char *, const char *message, void *) {
  loadError = Widen(message);
}
void Fullscreen(bool value) {
  if (value == fullscreen)
    return;
  fullscreen = value;
  const DWORD visibleStyle = IsWindowVisible(window) ? WS_VISIBLE : 0;
  if (value) {
    GetWindowRect(window, &saved);
    MONITORINFO monitor{sizeof(MONITORINFO)};
    GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                    &monitor);
    SetWindowLongPtrW(window, GWL_STYLE, WS_POPUP | visibleStyle);
    SetWindowPos(window, HWND_TOP, monitor.rcMonitor.left,
                 monitor.rcMonitor.top,
                 monitor.rcMonitor.right - monitor.rcMonitor.left,
                 monitor.rcMonitor.bottom - monitor.rcMonitor.top,
                 SWP_FRAMECHANGED | SWP_NOACTIVATE);
  } else {
    SetWindowLongPtrW(window, GWL_STYLE, WS_OVERLAPPEDWINDOW | visibleStyle);
    SetWindowPos(window, nullptr, saved.left, saved.top,
                 saved.right - saved.left, saved.bottom - saved.top,
                 SWP_NOZORDER | SWP_FRAMECHANGED);
  }
  status.fullscreen = value;
}
LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam,
                            LPARAM lparam) {
  if (message == WM_CLOSE) {
    quit = true;
    return 0;
  }
  if (message == WM_KEYDOWN) {
    if (wparam == VK_ESCAPE && fullscreen)
      Fullscreen(false);
    else if (wparam == 'F' || wparam == VK_F11)
      Fullscreen(!fullscreen);
    else if (wparam == VK_RIGHT || wparam == 'N')
      status.event = 1;
    else if (wparam == VK_LEFT || wparam == 'P')
      status.event = 2;
    else if (wparam == 'R')
      status.event = 3;
    else if (wparam == 'L')
      status.event = 4;
    else if (wparam == 'S')
      status.event = 5;
    return 0;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}
bool Lock() {
  DWORD value = WaitForSingleObject(mutex, 2);
  return value == WAIT_OBJECT_0 || value == WAIT_ABANDONED;
}
void Pace(HANDLE timer, std::chrono::steady_clock::time_point deadline) {
  const auto remaining = deadline - std::chrono::steady_clock::now();
  if (remaining <= std::chrono::steady_clock::duration::zero())
    return;
  if (timer) {
    LARGE_INTEGER due{};
    due.QuadPart = -std::max<int64_t>(
        1, std::chrono::duration_cast<std::chrono::nanoseconds>(remaining)
                   .count() /
               100);
    if (SetWaitableTimer(timer, &due, 0, nullptr, nullptr, FALSE)) {
      WaitForSingleObject(timer, 250);
      return;
    }
  }
  std::this_thread::sleep_until(deadline);
}
void Publish() {
  if (Lock()) {
    if (!status.event)
      status.event = shared->status.event;
    shared->status = status;
    status.event = 0;
    ReleaseMutex(mutex);
  }
}
void Capture(const std::wstring &path, int width, int height) {
  if (width < 1 || height < 1 ||
      static_cast<uint64_t>(width) * height > 16777216) {
    Error(L"A képkocka mérete túl nagy.");
    return;
  }
  std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4);
  glReadPixels(0, 0, width, height, 0x80E1, GL_UNSIGNED_BYTE, pixels.data());
  BITMAPFILEHEADER file{};
  file.bfType = 0x4d42;
  file.bfOffBits = sizeof(file) + sizeof(BITMAPINFOHEADER);
  file.bfSize = file.bfOffBits + static_cast<DWORD>(pixels.size());
  BITMAPINFOHEADER info{};
  info.biSize = sizeof(info);
  info.biWidth = width;
  info.biHeight = height;
  info.biPlanes = 1;
  info.biBitCount = 32;
  info.biCompression = BI_RGB;
  std::ofstream output(std::filesystem::path(path), std::ios::binary);
  output.write(reinterpret_cast<const char *>(&file), sizeof(file));
  output.write(reinterpret_cast<const char *>(&info), sizeof(info));
  output.write(reinterpret_cast<const char *>(pixels.data()),
               static_cast<std::streamsize>(pixels.size()));
  if (!output)
    Error(L"A képkocka nem menthető.");
}
} // namespace
int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR args, int) {
  unsigned long long mappingValue = 0, mutexValue = 0, ownerValue = 0;
  if (swscanf_s(args, L"%llu %llu %llu", &mappingValue, &mutexValue,
                &ownerValue) != 3)
    return 2;
  auto mapping = reinterpret_cast<HANDLE>(static_cast<uintptr_t>(mappingValue));
  mutex = reinterpret_cast<HANDLE>(static_cast<uintptr_t>(mutexValue));
  owner = reinterpret_cast<HWND>(static_cast<uintptr_t>(ownerValue));
  shared = static_cast<Shared *>(
      MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(Shared)));
  if (!shared || shared->abi != kAbi || !IsWindow(owner))
    return 3;
  WNDCLASSW klass{};
  klass.style = CS_OWNDC;
  klass.lpfnWndProc = WindowProc;
  klass.hInstance = instance;
  klass.lpszClassName = L"CrossAmpVisualization";
  klass.hCursor = LoadCursor(nullptr, IDC_ARROW);
  RegisterClassW(&klass);
  window =
      CreateWindowW(klass.lpszClassName,
                    L"CrossAmp · Vizualizációk | F: teljes képernyő · N/P: "
                    L"preset · R: véletlen · L: rögzítés · S: kedvenc",
                    WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 800, 600,
                    owner, nullptr, instance, nullptr);
  HDC dc = window ? GetDC(window) : nullptr;
  HGLRC context = nullptr;
  projectm_handle engine = nullptr;
  if (dc) {
    PIXELFORMATDESCRIPTOR format{};
    format.nSize = sizeof(format);
    format.nVersion = 1;
    format.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
    format.iPixelType = PFD_TYPE_RGBA;
    format.cColorBits = 32;
    format.cDepthBits = 24;
    int index = ChoosePixelFormat(dc, &format);
    if (index && SetPixelFormat(dc, index, &format))
      context = wglCreateContext(dc);
  }
  if (!context || !wglMakeCurrent(dc, context)) {
    Error(L"Nem hozható létre OpenGL-context. A zenelejátszás használható "
          L"marad.");
    Publish();
    if (context)
      wglDeleteContext(context);
    if (dc)
      ReleaseDC(window, dc);
    if (window)
      DestroyWindow(window);
    return 4;
  }
  using CreateContext = HGLRC(WINAPI *)(HDC, HGLRC, const int *);
  auto create = reinterpret_cast<CreateContext>(
      wglGetProcAddress("wglCreateContextAttribsARB"));
  if (create) {
    int attributes[]{0x2091, 3, 0x2092, 3, 0x9126, 1, 0};
    auto modern = create(dc, nullptr, attributes);
    if (modern) {
      wglMakeCurrent(nullptr, nullptr);
      wglDeleteContext(context);
      context = modern;
      wglMakeCurrent(dc, context);
    }
  }
  auto version = reinterpret_cast<const char *>(glGetString(GL_VERSION));
  auto renderer = reinterpret_cast<const char *>(glGetString(GL_RENDERER));
  if (version && renderer)
    wcsncpy_s(status.gpu,
              (Widen(renderer) + L" / OpenGL " + Widen(version)).c_str(),
              _TRUNCATE);
  glewExperimental = GL_TRUE;
  GLenum glewResult = glewInit();
  if (glewResult != GLEW_OK || !GLEW_VERSION_3_3) {
    Error(L"OpenGL 3.3 nem érhető el. A hangmotor tovább működik.");
    Publish();
    wglMakeCurrent(nullptr, nullptr);
    wglDeleteContext(context);
    ReleaseDC(window, dc);
    DestroyWindow(window);
    return 5;
  }
  while (glGetError() != GL_NO_ERROR) {
  }
  Publish();
  engine = projectm_create();
  if (!engine) {
    Error(L"A projectM motor nem indítható (OpenGL 3.3 szükséges).");
    Publish();
  } else {
    projectm_set_preset_locked(engine, true);
    projectm_set_hard_cut_enabled(engine, false);
    projectm_set_fps(engine, targetFps);
    projectm_set_mesh_size(engine, 32, 24);
    projectm_set_preset_switch_failed_event_callback(engine, Failed, nullptr);
    using SwapInterval = BOOL(WINAPI *)(int);
    auto swapInterval =
        reinterpret_cast<SwapInterval>(wglGetProcAddress("wglSwapIntervalEXT"));
    if (swapInterval)
      swapInterval(0);
    RECT initial{};
    GetClientRect(window, &initial);
    projectm_set_window_size(engine, static_cast<size_t>(initial.right),
                             static_cast<size_t>(initial.bottom));
    status.alive = 1;
    ShowWindow(window, SW_HIDE);
    uint64_t lastSerial = 0, fpsFrames = 0, lastAudioTick = 0;
    auto fpsStart = std::chrono::steady_clock::now();
    auto hashTime = fpsStart;
    std::wstring capturePath;
    bool active = false;
    // A process-local high-resolution wait avoids the default 15.6 ms timer
    // rounding without spinning or changing the system-wide timer resolution.
    HANDLE frameTimer =
        CreateWaitableTimerExW(nullptr, nullptr, 0x2, TIMER_ALL_ACCESS);
    while (!quit && IsWindow(owner)) {
      auto frameStart = std::chrono::steady_clock::now();
      MSG message{};
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
      }
      Command command{};
      Pcm pcm{};
      uint64_t updated = 0;
      if (Lock()) {
        pcm = shared->pcm;
        updated = shared->updated;
        if (shared->read != shared->write) {
          command = shared->commands[shared->read % 4];
          ++shared->read;
        }
        ReleaseMutex(mutex);
      }
      if (command.op != Op::none)
        ++status.commands;
      if (command.op == Op::close)
        quit = true;
      if (command.op == Op::key) {
        if (command.a < 0)
          ShowWindow(window, SW_MINIMIZE);
        else
          PostMessageW(window, WM_KEYDOWN, static_cast<WPARAM>(command.a), 0);
      }
      if (command.op == Op::visible) {
        active = command.a != 0;
        ShowWindow(window,
                   active ? (IsIconic(window) ? SW_SHOWNOACTIVATE : SW_SHOWNA)
                          : SW_HIDE);
      }
      if (command.op == Op::fullscreen)
        Fullscreen(command.a < 0 ? !fullscreen : command.a != 0);
      if (command.op == Op::resize && !fullscreen)
        SetWindowPos(window, nullptr, 0, 0, std::clamp(command.a, 160, 4096),
                     std::clamp(command.b, 120, 4096),
                     SWP_NOMOVE | SWP_NOZORDER);
      if (command.op == Op::fps) {
        targetFps = std::clamp(command.a, 15, 60);
        projectm_set_fps(engine, targetFps);
      }
      if (command.op == Op::capture)
        capturePath = command.path;
      if (command.op == Op::preset) {
        std::filesystem::path path(command.path);
        std::error_code ec;
        auto size = std::filesystem::file_size(path, ec);
        if (ec || size > 1048576 || path.extension() != L".milk")
          Error(L"Hiányzó vagy túl nagy .milk preset (legfeljebb 1 MiB).");
        else {
          std::ifstream input(path, std::ios::binary);
          std::string data(static_cast<size_t>(size), '\0');
          input.read(data.data(), static_cast<std::streamsize>(size));
          if (!input || data.find("[preset00]") == std::string::npos ||
              data.find('\0') != std::string::npos)
            Error(L"Hibás MilkDrop preset: hiányzó [preset00] szakasz.");
          else {
            auto textures = Utf8((path.parent_path() / L"textures").wstring());
            const char *paths[]{textures.c_str()};
            projectm_set_texture_search_paths(engine, paths, 1);
            projectm_reset_textures(engine);
            loadError.clear();
            projectm_load_preset_data(engine, data.c_str(), false);
            if (!loadError.empty())
              Error(L"Nem támogatott preset: " + loadError);
            else {
              wcsncpy_s(status.preset, command.path, _TRUNCATE);
              status.error[0] = 0;
              SetWindowTextW(window,
                             (L"CrossAmp · " + path.stem().wstring() +
                              L" | F: teljes képernyő · N/P: preset · R/L/S")
                                 .c_str());
            }
          }
        }
      }
      RECT rect{};
      GetClientRect(window, &rect);
      int width = std::clamp(static_cast<int>(rect.right), 1, 4096),
          height = std::clamp(static_cast<int>(rect.bottom), 1, 4096);
      RECT outer{};
      GetWindowRect(window, &outer);
      status.outerWidth = static_cast<uint32_t>(outer.right - outer.left);
      status.outerHeight = static_cast<uint32_t>(outer.bottom - outer.top);
      status.audioActive =
          pcm.playing && pcm.count && GetTickCount64() - updated <= 100;
      status.width = static_cast<uint32_t>(width);
      status.height = static_cast<uint32_t>(height);
      status.visible = active && IsWindowVisible(window) && !IsIconic(window) &&
                       !IsIconic(owner);
      if (quit)
        break;
      if (status.visible) {
        // Never replay an old mailbox frame. Pause/Stop/buffering get real zero
        // PCM.
        bool fresh = pcm.playing && pcm.abi == kAbi && pcm.count <= 1024 &&
                     GetTickCount64() - updated <= 100 &&
                     pcm.serial != lastSerial;
        if (fresh && pcm.count) {
          unsigned count = std::min(pcm.count, projectm_pcm_get_max_samples());
          projectm_pcm_add_float(engine, pcm.samples + (pcm.count - count) * 2,
                                 count, PROJECTM_STEREO);
          lastSerial = pcm.serial;
          lastAudioTick = GetTickCount64();
          status.pcmFrames += count;
          status.rate = pcm.rate;
          double sum = 0;
          for (unsigned i = 0; i < pcm.count * 2; ++i)
            sum += static_cast<double>(pcm.samples[i]) * pcm.samples[i];
          status.rms = std::sqrt(sum / (pcm.count * 2));
        } else if (!pcm.playing || !pcm.count ||
                   GetTickCount64() - updated > 100) {
          float silence[1152]{};
          projectm_pcm_add_float(
              engine, silence, projectm_pcm_get_max_samples(), PROJECTM_STEREO);
          status.rms = 0;
        }
        projectm_set_window_size(engine, static_cast<size_t>(width),
                                 static_cast<size_t>(height));
        projectm_opengl_render_frame(engine);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
        glReadBuffer(GL_BACK);
        if (frameStart - hashTime > std::chrono::milliseconds(250) ||
            !capturePath.empty()) {
          uint8_t pixels[64 * 64 * 4]{};
          glReadPixels(std::max(0, width / 2 - 32),
                       std::max(0, height / 2 - 32), std::min(width, 64),
                       std::min(height, 64), GL_RGBA, GL_UNSIGNED_BYTE, pixels);
          uint64_t hash = 1469598103934665603ULL;
          for (auto pixel : pixels)
            hash = (hash ^ pixel) * 1099511628211ULL;
          status.hash = hash;
          hashTime = frameStart;
        }
        if (!capturePath.empty()) {
          Capture(capturePath, width, height);
          capturePath.clear();
        }
        if (glGetError() != GL_NO_ERROR) {
          Error(L"OpenGL renderelési hiba. Zárd be és nyisd újra a "
                L"vizualizációt.");
          quit = true;
        }
        SwapBuffers(dc);
        ++status.frames;
        ++fpsFrames;
      }
      auto elapsed =
          std::chrono::duration<double>(frameStart - fpsStart).count();
      if (elapsed >= 1) {
        status.fps = static_cast<double>(fpsFrames) / elapsed;
        fpsFrames = 0;
        fpsStart = frameStart;
      }
      Publish();
      const auto period = std::chrono::microseconds(
          status.visible
              ? (pcm.playing && GetTickCount64() - lastAudioTick < 500
                     ? (1000000 + targetFps - 1) / targetFps
                     : 200000)
              : 100000);
      Pace(frameTimer, frameStart + period);
    }
    if (frameTimer)
      CloseHandle(frameTimer);
    projectm_destroy(engine);
  }
  status.alive = 0;
  status.visible = 0;
  Publish();
  wglMakeCurrent(nullptr, nullptr);
  wglDeleteContext(context);
  ReleaseDC(window, dc);
  DestroyWindow(window);
  UnmapViewOfFile(shared);
  CloseHandle(mapping);
  CloseHandle(mutex);
  return 0;
}
