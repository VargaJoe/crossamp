#include "visualization_ipc.h"
#include <GL/glew.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <exception>
#include <filesystem>
#include <fstream>
#include <limits>
#include <projectM-4/projectM.h>
#include <string>
#include <thread>
#include <vector>
namespace {
using namespace visualization;
Shared *shared = nullptr;
HANDLE mutex = nullptr;
HWND window = nullptr, owner = nullptr;
HWND surface = nullptr;
RECT viewport{};
Status status{};
bool quit = false, fullscreen = false;
bool previewPending = true;
RECT saved{};
int targetFps = 30;
int exitCode = 0;
int maxRenderWidth = 4096, maxRenderHeight = 4096;
const wchar_t *phase = L"startup";
wchar_t diagnosticPreset[256]{};
std::wstring loadError;
void Publish();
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
void Fail(const wchar_t *operation, const std::wstring &reason) {
  phase = operation;
  Error(std::wstring(operation) + L": " + reason + L"; output=" +
        std::to_wstring(status.width) + L"x" + std::to_wstring(status.height) +
        L"; render=" + std::to_wstring(status.renderWidth) + L"x" +
        std::to_wstring(status.renderHeight) + L"; preset=" + diagnosticPreset);
  exitCode = 6;
  quit = true;
}
void ReportException(const char *reason) noexcept {
  // Reporting allocation failures must not itself allocate another string.
  wchar_t detail[256]{};
  if (!reason || !MultiByteToWideChar(CP_UTF8, 0, reason, -1, detail,
                                      static_cast<int>(_countof(detail))))
    wcscpy_s(detail, L"Unknown C++ exception");
  swprintf_s(status.error,
             L"Renderer exception: %.255ls; phase=%ls; output=%ux%u; "
             L"render=%ux%u; preset=%.255ls",
             detail, phase, status.width, status.height, status.renderWidth,
             status.renderHeight, diagnosticPreset);
  exitCode = 6;
  quit = true;
}
LONG WINAPI Unhandled(EXCEPTION_POINTERS *exception) {
  wchar_t message[1024]{};
  swprintf_s(message,
             L"Renderer exception 0x%08lX; phase=%ls; output=%ux%u; "
             L"render=%ux%u; preset=%.255ls",
             exception->ExceptionRecord->ExceptionCode, phase, status.width,
             status.height, status.renderWidth, status.renderHeight,
             diagnosticPreset);
  wcsncpy_s(status.error, message, _TRUNCATE);
  status.alive = status.visible = 0;
  if (shared && mutex)
    Publish();
  return EXCEPTION_EXECUTE_HANDLER;
}
bool CheckGl(const wchar_t *operation) {
  auto error = glGetError();
  if (error == GL_NO_ERROR)
    return true;
  wchar_t code[32]{};
  swprintf_s(code, L"OpenGL 0x%04X", error);
  std::wstring errors(code);
  // Preserve every pending code; none of the preset/render errors are ignored.
  for (int i = 0; i < 15 && (error = glGetError()) != GL_NO_ERROR; ++i) {
    swprintf_s(code, L", 0x%04X", error);
    errors += code;
  }
  Fail(operation, errors);
  return false;
}
bool Win32Result(bool success, const wchar_t *operation) {
  if (success)
    return true;
  Fail(operation, L"Win32 error " + std::to_wstring(GetLastError()));
  return false;
}
bool SetStyle(DWORD style) {
  SetLastError(ERROR_SUCCESS);
  auto previous = SetWindowLongPtrW(window, GWL_STYLE, style);
  return Win32Result(previous || GetLastError() == ERROR_SUCCESS,
                     L"window style");
}
bool Parent(HWND parent) {
  SetLastError(ERROR_SUCCESS);
  auto previous = SetParent(window, parent);
  return Win32Result(previous || GetLastError() == ERROR_SUCCESS, L"SetParent");
}
bool Owner(HWND ownerWindow) {
  SetLastError(ERROR_SUCCESS);
  auto previous = SetWindowLongPtrW(window, GWLP_HWNDPARENT,
                                    reinterpret_cast<LONG_PTR>(ownerWindow));
  return Win32Result(previous || GetLastError() == ERROR_SUCCESS,
                     L"window owner");
}
bool CompatibleDpi(HWND parent) {
  using WindowContext = HANDLE(WINAPI *)(HWND);
  using ThreadContext = HANDLE(WINAPI *)();
  using EqualContexts = BOOL(WINAPI *)(HANDLE, HANDLE);
  auto user32 = GetModuleHandleW(L"user32.dll");
  auto windowContext = reinterpret_cast<WindowContext>(
      GetProcAddress(user32, "GetWindowDpiAwarenessContext"));
  auto threadContext = reinterpret_cast<ThreadContext>(
      GetProcAddress(user32, "GetThreadDpiAwarenessContext"));
  auto equal = reinterpret_cast<EqualContexts>(
      GetProcAddress(user32, "AreDpiAwarenessContextsEqual"));
  if (windowContext && threadContext && equal &&
      !equal(windowContext(parent),
             window ? windowContext(window) : threadContext())) {
    Fail(L"embedding", L"The panel and renderer have different DPI awareness.");
    return false;
  }
  return true;
}
bool ValidSurface(HWND candidate) {
  if (!candidate)
    return true;
  DWORD candidatePid = 0, ownerPid = 0;
  GetWindowThreadProcessId(candidate, &candidatePid);
  GetWindowThreadProcessId(owner, &ownerPid);
  if (!IsWindow(candidate) || !candidatePid || candidatePid != ownerPid) {
    Fail(L"embedding", L"The visualization panel is no longer available.");
    return false;
  }
  return CompatibleDpi(candidate);
}
bool PositionSurface() {
  return Win32Result(
      SetWindowPos(window, nullptr, viewport.left, viewport.top,
                   viewport.right - viewport.left,
                   viewport.bottom - viewport.top,
                   SWP_NOZORDER | SWP_FRAMECHANGED | SWP_NOACTIVATE) != FALSE,
      L"panel viewport");
}
bool UpdateSurface(HWND candidate, int x, int y, int width, int height) {
  if (!ValidSurface(candidate))
    return false;
  if (candidate &&
      (x < 0 || y < 0 || width < 1 || height < 1 || width > 8192 ||
       height > 8192 ||
       static_cast<int64_t>(x) + width > std::numeric_limits<LONG>::max() ||
       static_cast<int64_t>(y) + height > std::numeric_limits<LONG>::max())) {
    Fail(L"embedding", L"Invalid visualization panel viewport.");
    return false;
  }
  const auto previous = surface;
  const RECT nextViewport =
      candidate ? RECT{x, y, x + width, y + height} : RECT{};
  const bool changed = surface != candidate ||
                       viewport.left != nextViewport.left ||
                       viewport.top != nextViewport.top ||
                       viewport.right != nextViewport.right ||
                       viewport.bottom != nextViewport.bottom;
  surface = candidate;
  viewport = nextViewport;
  if (changed)
    previewPending = true;
  // Keep the latest panel rectangle while fullscreen. It is applied when the
  // same OpenGL window is reparented back into the panel.
  if (!window || fullscreen)
    return true;
  if (surface != previous) {
    const DWORD visibleStyle = IsWindowVisible(window) ? WS_VISIBLE : 0;
    if (surface) {
      if ((!previous && !Owner(nullptr)) ||
          !SetStyle(WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN |
                    visibleStyle) ||
          !Parent(surface))
        return false;
    } else {
      if (!Parent(nullptr) || !SetStyle(WS_OVERLAPPEDWINDOW | visibleStyle) ||
          !Owner(owner))
        return false;
    }
  }
  return !surface || PositionSurface();
}
void UpdateSize() {
  RECT rect{}, outer{};
  if (!Win32Result(GetClientRect(window, &rect) != FALSE, L"client size"))
    return;
  if (!Win32Result(GetWindowRect(window, &outer) != FALSE, L"window size"))
    return;
  status.width = static_cast<uint32_t>(std::max<LONG>(1, rect.right));
  status.height = static_cast<uint32_t>(std::max<LONG>(1, rect.bottom));
  status.outerWidth = static_cast<uint32_t>(outer.right - outer.left);
  status.outerHeight = static_cast<uint32_t>(outer.bottom - outer.top);
  // A single pixel budget bounds projectM's several full-resolution textures.
  // Keep the client unchanged; Present() upscales a bounded render afterwards.
  constexpr double pixelBudget = 1920.0 * 1080.0;
  const auto scale =
      std::min({1.0,
                std::sqrt(pixelBudget /
                          (static_cast<double>(status.width) * status.height)),
                static_cast<double>(maxRenderWidth) / status.width,
                static_cast<double>(maxRenderHeight) / status.height});
  status.renderWidth =
      static_cast<uint32_t>(std::max(1.0, std::floor(status.width * scale)));
  status.renderHeight =
      static_cast<uint32_t>(std::max(1.0, std::floor(status.height * scale)));
}
struct Presentation {
  GLuint framebuffer = 0, texture = 0;
  uint32_t width = 0, height = 0;
  bool Present() {
    if (status.width == status.renderWidth &&
        status.height == status.renderHeight)
      return true;
    phase = L"presentation allocation";
    if (!framebuffer)
      glGenFramebuffers(1, &framebuffer);
    if (!texture)
      glGenTextures(1, &texture);
    if (width != status.renderWidth || height != status.renderHeight) {
      GLint previousUnit = 0, previousTexture = 0;
      glGetIntegerv(GL_ACTIVE_TEXTURE, &previousUnit);
      glActiveTexture(GL_TEXTURE0);
      glGetIntegerv(GL_TEXTURE_BINDING_2D, &previousTexture);
      glBindTexture(GL_TEXTURE_2D, texture);
      glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, status.renderWidth,
                   status.renderHeight, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
      glBindTexture(GL_TEXTURE_2D, previousTexture);
      glActiveTexture(previousUnit);
      glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
      glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                             GL_TEXTURE_2D, texture, 0);
      glDrawBuffer(GL_COLOR_ATTACHMENT0);
      auto complete = glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER);
      glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
      glDrawBuffer(GL_BACK);
      if (!CheckGl(L"presentation allocation"))
        return false;
      if (complete != GL_FRAMEBUFFER_COMPLETE) {
        wchar_t code[64]{};
        swprintf_s(code, L"Incomplete framebuffer 0x%04X", complete);
        Fail(L"presentation allocation", code);
        return false;
      }
      width = status.renderWidth;
      height = status.renderHeight;
    }
    phase = L"presentation blit";
    auto scissor = glIsEnabled(GL_SCISSOR_TEST);
    glDisable(GL_SCISSOR_TEST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
    glReadBuffer(GL_BACK);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
    glDrawBuffer(GL_COLOR_ATTACHMENT0);
    glBlitFramebuffer(0, 0, width, height, 0, 0, width, height,
                      GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, framebuffer);
    glReadBuffer(GL_COLOR_ATTACHMENT0);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, 0);
    glDrawBuffer(GL_BACK);
    glBlitFramebuffer(0, 0, width, height, 0, 0, status.width, status.height,
                      GL_COLOR_BUFFER_BIT, GL_LINEAR);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
    glReadBuffer(GL_BACK);
    if (scissor)
      glEnable(GL_SCISSOR_TEST);
    return CheckGl(L"presentation blit");
  }
  void Destroy() {
    if (texture)
      glDeleteTextures(1, &texture);
    if (framebuffer)
      glDeleteFramebuffers(1, &framebuffer);
    texture = framebuffer = 0;
    width = height = 0;
  }
};
void Failed(const char *, const char *message, void *) {
  loadError = Widen(message);
}
void Fullscreen(bool value) {
  if (value == fullscreen)
    return;
  const DWORD visibleStyle = IsWindowVisible(window) ? WS_VISIBLE : 0;
  if (value) {
    if (!Win32Result(GetWindowRect(window, &saved) != FALSE,
                     L"fullscreen previous size"))
      return;
    MONITORINFO monitor{sizeof(MONITORINFO)};
    if (!Win32Result(
            GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                            &monitor) != FALSE,
            L"fullscreen monitor"))
      return;
    if (surface) {
      if (!Parent(nullptr))
        return;
    }
    // GWLP_HWNDPARENT changes the owner only after WS_CHILD has been cleared.
    if (!SetStyle(WS_POPUP | WS_CLIPSIBLINGS | visibleStyle) || !Owner(owner) ||
        !Win32Result(
            SetWindowPos(window, HWND_TOP, monitor.rcMonitor.left,
                         monitor.rcMonitor.top,
                         monitor.rcMonitor.right - monitor.rcMonitor.left,
                         monitor.rcMonitor.bottom - monitor.rcMonitor.top,
                         SWP_FRAMECHANGED) != FALSE,
            L"fullscreen size"))
      return;
    SetForegroundWindow(window);
    SetActiveWindow(window);
    SetFocus(window);
  } else {
    if (surface) {
      if (!ValidSurface(surface) || !Owner(nullptr) ||
          !SetStyle(WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN |
                    visibleStyle) ||
          !Parent(surface) || !PositionSurface())
        return;
    } else {
      if (!SetStyle(WS_OVERLAPPEDWINDOW | visibleStyle) ||
          !Win32Result(
              SetWindowPos(window, nullptr, saved.left, saved.top,
                           saved.right - saved.left, saved.bottom - saved.top,
                           SWP_NOZORDER | SWP_FRAMECHANGED | SWP_NOACTIVATE) !=
                  FALSE,
              L"window restore"))
        return;
    }
  }
  fullscreen = value;
  status.fullscreen = value;
  previewPending = true;
}
LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam,
                            LPARAM lparam) {
  if (message == WM_CLOSE) {
    quit = true;
    return 0;
  }
  if (message == WM_DESTROY) {
    quit = true;
    return 0;
  }
  if (message == WM_LBUTTONDOWN) {
    SetFocus(hwnd);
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
  status.threadFocused = window && GetFocus() == window;
  status.foreground =
      window && GetForegroundWindow() == GetAncestor(window, GA_ROOT);
  status.keyboardFocused =
      window && GetFocus() == window &&
      GetForegroundWindow() == GetAncestor(window, GA_ROOT);
  if (Lock()) {
    if (!status.event)
      status.event = shared->status.event;
    shared->status = status;
    status.event = 0;
    ReleaseMutex(mutex);
  }
}
bool HashFrame(GLenum buffer) {
  uint8_t pixels[64 * 64 * 4]{};
  phase = L"frame hash readback";
  glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
  glReadBuffer(buffer);
  glReadPixels(std::max(0, static_cast<int>(status.width) / 2 - 32),
               std::max(0, static_cast<int>(status.height) / 2 - 32),
               std::min(status.width, 64U), std::min(status.height, 64U),
               GL_RGBA, GL_UNSIGNED_BYTE, pixels);
  glReadBuffer(GL_BACK);
  if (!CheckGl(L"frame hash readback"))
    return false;
  uint64_t hash = 1469598103934665603ULL;
  for (auto pixel : pixels)
    hash = (hash ^ pixel) * 1099511628211ULL;
  status.hash = hash;
  return true;
}
void Capture(const std::wstring &path, int width, int height, GLenum buffer) {
  if (width < 1 || height < 1 ||
      static_cast<uint64_t>(width) * height > 16777216) {
    Error(L"A képkocka mérete túl nagy.");
    return;
  }
  std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
  glReadBuffer(buffer);
  glReadPixels(0, 0, width, height, 0x80E1, GL_UNSIGNED_BYTE, pixels.data());
  glReadBuffer(GL_BACK);
  if (!CheckGl(L"capture readback"))
    return;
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
struct Runtime {
  HDC dc = nullptr;
  HGLRC context = nullptr;
  projectm_handle engine = nullptr;
  HANDLE frameTimer = nullptr;
  Presentation presentation;

  void Cleanup() noexcept {
    if (frameTimer) {
      CancelWaitableTimer(frameTimer);
      CloseHandle(frameTimer);
      frameTimer = nullptr;
    }
    if (context) {
      const bool current = wglMakeCurrent(dc, context) != FALSE;
      if (engine && current) {
        phase = L"projectM shutdown";
        try {
          projectm_destroy(engine);
        } catch (const std::exception &exception) {
          if (!exitCode)
            ReportException(exception.what());
        } catch (...) {
          if (!exitCode)
            ReportException("Unknown engine shutdown exception");
        }
      }
      engine = nullptr;
      if (current)
        presentation.Destroy();
      else if (!exitCode) {
        phase = L"OpenGL shutdown";
        swprintf_s(status.error, L"OpenGL shutdown: Win32 error %lu",
                   GetLastError());
        exitCode = 6;
      }
      wglMakeCurrent(nullptr, nullptr);
      wglDeleteContext(context);
      context = nullptr;
    }
    if (dc && window)
      ReleaseDC(window, dc);
    dc = nullptr;
    if (window)
      DestroyWindow(window);
    window = nullptr;
  }
};
int Run(HINSTANCE instance, Runtime &runtime) {
  if (shared->abi != kAbi || !IsWindow(owner)) {
    Error(L"A vizualizáció vezérlője nem érhető el.");
    return 3;
  }
  if (!Lock()) {
    Error(L"A vizualizáció induló állapota nem olvasható.");
    return 3;
  }
  auto initialSurface =
      reinterpret_cast<HWND>(static_cast<uintptr_t>(shared->surface));
  int initialX = shared->surfaceX, initialY = shared->surfaceY;
  int initialWidth = shared->surfaceWidth,
      initialHeight = shared->surfaceHeight;
  uint32_t surfaceRevision = shared->surfaceRevision;
  ReleaseMutex(mutex);
  if (!UpdateSurface(initialSurface, initialX, initialY, initialWidth,
                     initialHeight))
    return exitCode;
  WNDCLASSW klass{};
  klass.style = CS_OWNDC;
  klass.lpfnWndProc = WindowProc;
  klass.hInstance = instance;
  klass.lpszClassName = L"CrossAmpVisualization";
  klass.hCursor = LoadCursor(nullptr, IDC_ARROW);
  if (!Win32Result(RegisterClassW(&klass) != 0, L"window registration"))
    return exitCode;
  window =
      CreateWindowW(klass.lpszClassName,
                    L"CrossAmp · Vizualizációk | F: teljes képernyő · N/P: "
                    L"preset · R: véletlen · L: rögzítés · S: kedvenc",
                    surface ? (WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN)
                            : WS_OVERLAPPEDWINDOW,
                    surface ? viewport.left : CW_USEDEFAULT,
                    surface ? viewport.top : CW_USEDEFAULT,
                    surface ? viewport.right - viewport.left : 800,
                    surface ? viewport.bottom - viewport.top : 600,
                    surface ? surface : owner, nullptr, instance, nullptr);
  auto &dc = runtime.dc;
  auto &context = runtime.context;
  auto &engine = runtime.engine;
  dc = window ? GetDC(window) : nullptr;
  phase = L"OpenGL context creation";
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
    return 4;
  }
  using CreateContext = HGLRC(WINAPI *)(HDC, HGLRC, const int *);
  auto create = reinterpret_cast<CreateContext>(
      wglGetProcAddress("wglCreateContextAttribsARB"));
  if (create) {
    int attributes[]{0x2091, 3, 0x2092, 3, 0x9126, 1, 0};
    auto modern = create(dc, nullptr, attributes);
    if (modern) {
      if (!Win32Result(wglMakeCurrent(dc, modern) != FALSE,
                       L"OpenGL 3.3 context activation")) {
        wglDeleteContext(modern);
        return exitCode;
      }
      wglDeleteContext(context);
      context = modern;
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
    return 5;
  }
  // GLEW's extension probe can leave one GL_INVALID_ENUM in a core context.
  // Clear only that known startup artifact, before any projectM calls.
  const auto glewError = glGetError();
  if (glewError != GL_NO_ERROR && glewError != GL_INVALID_ENUM) {
    wchar_t code[64]{};
    swprintf_s(code, L"OpenGL 0x%04X", glewError);
    Fail(L"OpenGL initialization", code);
    return exitCode;
  }
  if (!CheckGl(L"OpenGL initialization"))
    return exitCode;
  GLint textureLimit = 0, framebufferLimit = 0, viewportLimits[2]{};
  glGetIntegerv(GL_MAX_TEXTURE_SIZE, &textureLimit);
  glGetIntegerv(GL_MAX_RENDERBUFFER_SIZE, &framebufferLimit);
  glGetIntegerv(GL_MAX_VIEWPORT_DIMS, viewportLimits);
  if (!CheckGl(L"OpenGL render limits"))
    return exitCode;
  maxRenderWidth =
      std::min({textureLimit, framebufferLimit, viewportLimits[0]});
  maxRenderHeight =
      std::min({textureLimit, framebufferLimit, viewportLimits[1]});
  if (maxRenderWidth < 1 || maxRenderHeight < 1) {
    Fail(L"OpenGL render limits", L"The GPU reported an invalid render size.");
    return exitCode;
  }
  UpdateSize();
  if (quit)
    return exitCode;
  Publish();
  phase = L"projectM creation";
  engine = projectm_create();
  if (!engine) {
    Error(L"A projectM motor nem indítható (OpenGL 3.3 szükséges).");
    Publish();
    return 6;
  } else {
    if (!CheckGl(L"projectM creation"))
      return exitCode;
    phase = L"projectM configuration";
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
    projectm_set_window_size(engine, status.renderWidth, status.renderHeight);
    if (!CheckGl(L"projectM configuration"))
      return exitCode;
    auto renderWidth = status.renderWidth, renderHeight = status.renderHeight;
    status.alive = 1;
    ShowWindow(window, SW_HIDE);
    uint64_t lastSerial = 0, fpsFrames = 0;
    Pcm pcm{};
    uint64_t updated = 0;
    auto fpsStart = std::chrono::steady_clock::now();
    auto hashTime = fpsStart;
    std::wstring capturePath;
    bool active = false;
    bool previousAudioActive = false, previousVisible = false;
    // A process-local high-resolution wait avoids the default 15.6 ms timer
    // rounding without spinning or changing the system-wide timer resolution.
    runtime.frameTimer =
        CreateWaitableTimerExW(nullptr, nullptr, 0x2, TIMER_ALL_ACCESS);
    while (!quit && IsWindow(owner) && IsWindow(window)) {
      auto frameStart = std::chrono::steady_clock::now();
      phase = L"window messages";
      MSG message{};
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
      }
      Command command{};
      HWND nextSurface = surface;
      int nextX = viewport.left, nextY = viewport.top;
      int nextWidth = viewport.right - viewport.left;
      int nextHeight = viewport.bottom - viewport.top;
      auto nextSurfaceRevision = surfaceRevision;
      if (Lock()) {
        // Retain the last complete mailbox snapshot when the producer holds the
        // mutex. Its timestamp still expires normally; lock contention alone
        // must not manufacture a pause and a quiet frame.
        pcm = shared->pcm;
        updated = shared->updated;
        nextSurfaceRevision = shared->surfaceRevision;
        if (nextSurfaceRevision != surfaceRevision) {
          nextSurface =
              reinterpret_cast<HWND>(static_cast<uintptr_t>(shared->surface));
          nextX = shared->surfaceX;
          nextY = shared->surfaceY;
          nextWidth = shared->surfaceWidth;
          nextHeight = shared->surfaceHeight;
        }
        if (shared->read != shared->write) {
          command = shared->commands[shared->read % 4];
          ++shared->read;
        }
        ReleaseMutex(mutex);
      }
      if (nextSurfaceRevision != surfaceRevision) {
        if (!UpdateSurface(nextSurface, nextX, nextY, nextWidth, nextHeight))
          break;
        surfaceRevision = nextSurfaceRevision;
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
      if (command.op == Op::resize && !fullscreen && !surface)
        Win32Result(SetWindowPos(
                        window, nullptr, 0, 0, std::clamp(command.a, 160, 4096),
                        std::clamp(command.b, 120, 4096),
                        SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE) != FALSE,
                    L"window resize");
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
            wcsncpy_s(diagnosticPreset, command.path, _TRUNCATE);
            auto textures = Utf8((path.parent_path() / L"textures").wstring());
            const char *paths[]{textures.c_str()};
            phase = L"preset textures";
            projectm_set_texture_search_paths(engine, paths, 1);
            projectm_reset_textures(engine);
            if (!CheckGl(L"preset textures"))
              break;
            loadError.clear();
            phase = L"preset load";
            projectm_load_preset_data(engine, data.c_str(), false);
            if (!CheckGl(L"preset load"))
              break;
            if (!loadError.empty())
              Error(L"Nem támogatott preset: " + loadError);
            else {
              wcsncpy_s(status.preset, command.path, _TRUNCATE);
              status.error[0] = 0;
              previewPending = true;
              SetWindowTextW(window,
                             (L"CrossAmp · " + path.stem().wstring() +
                              L" | F: teljes képernyő · N/P: preset · R/L/S")
                                 .c_str());
            }
          }
        }
      }
      if (quit)
        break;
      phase = L"client size";
      const auto previousWidth = status.width, previousHeight = status.height;
      UpdateSize();
      if (previousWidth != status.width || previousHeight != status.height)
        previewPending = true;
      const auto audioNow = GetTickCount64();
      status.audioActive = pcm.playing && pcm.abi == kAbi && pcm.count &&
                           pcm.count <= 1024 && updated &&
                           audioNow - updated <= 100;
      status.visible = active && IsWindowVisible(window) && !IsIconic(window) &&
                       !IsIconic(owner);
      if ((previousAudioActive && !status.audioActive) ||
          (status.visible && !previousVisible))
        previewPending = true;
      previousAudioActive = status.audioActive != 0;
      previousVisible = status.visible != 0;
      if (!status.audioActive)
        status.rms = 0;
      if (quit)
        break;
      if (status.visible && (status.audioActive || previewPending)) {
        const bool forceHash = previewPending;
        phase = L"PCM delivery";
        // Never replay an old mailbox frame. Pause/Stop/buffering deliver one
        // quiet frame, then leave the displayed image and projectM frozen.
        if (status.audioActive && pcm.serial != lastSerial) {
          unsigned count = std::min(pcm.count, projectm_pcm_get_max_samples());
          projectm_pcm_add_float(engine, pcm.samples + (pcm.count - count) * 2,
                                 count, PROJECTM_STEREO);
          lastSerial = pcm.serial;
          status.pcmFrames += count;
          status.rate = pcm.rate;
          double sum = 0;
          for (unsigned i = 0; i < pcm.count * 2; ++i)
            sum += static_cast<double>(pcm.samples[i]) * pcm.samples[i];
          status.rms = std::sqrt(sum / (pcm.count * 2));
        } else if (!status.audioActive) {
          const auto count = projectm_pcm_get_max_samples();
          std::vector<float> silence(static_cast<size_t>(count) * 2, 0);
          projectm_pcm_add_float(engine, silence.data(), count,
                                 PROJECTM_STEREO);
        }
        if (renderWidth != status.renderWidth ||
            renderHeight != status.renderHeight) {
          phase = L"projectM resize";
          projectm_set_window_size(engine, status.renderWidth,
                                   status.renderHeight);
          if (!CheckGl(L"projectM resize"))
            break;
          renderWidth = status.renderWidth;
          renderHeight = status.renderHeight;
        }
        phase = L"projectM frame";
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDrawBuffer(GL_BACK);
        glViewport(0, 0, status.renderWidth, status.renderHeight);
        projectm_opengl_render_frame(engine);
        if (!CheckGl(L"projectM frame") || !runtime.presentation.Present())
          break;
        // Quiet and preview frames must publish their actual hash even inside
        // the normal readback throttle: there may be no subsequent frame.
        if (forceHash ||
            frameStart - hashTime > std::chrono::milliseconds(250) ||
            !capturePath.empty()) {
          if (!HashFrame(GL_BACK))
            break;
          hashTime = frameStart;
        }
        if (!capturePath.empty()) {
          phase = L"frame capture";
          Capture(capturePath, status.width, status.height, GL_BACK);
          capturePath.clear();
        }
        if (quit)
          break;
        phase = L"presentation swap";
        if (!Win32Result(SwapBuffers(dc) != FALSE, L"presentation swap"))
          break;
        previewPending = false;
        ++status.frames;
        ++fpsFrames;
      } else if (status.visible && !capturePath.empty()) {
        // With no swap since the last frame, GL_FRONT is the displayed image.
        // Capturing an idle visualizer must not advance the preset's animation.
        if (!HashFrame(GL_FRONT))
          break;
        hashTime = frameStart;
        phase = L"frame capture";
        Capture(capturePath, status.width, status.height, GL_FRONT);
        capturePath.clear();
        if (quit)
          break;
      }
      auto elapsed =
          std::chrono::duration<double>(frameStart - fpsStart).count();
      if (elapsed >= 1) {
        status.fps = static_cast<double>(fpsFrames) / elapsed;
        fpsFrames = 0;
        fpsStart = frameStart;
      }
      Publish();
      const auto period =
          std::chrono::microseconds(status.visible && status.audioActive
                                        ? (1000000 + targetFps - 1) / targetFps
                                        : 100000);
      phase = L"frame pacing";
      Pace(runtime.frameTimer, frameStart + period);
    }
  }
  return exitCode;
}
} // namespace
int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR args, int) {
  SetUnhandledExceptionFilter(Unhandled);
  unsigned long long mappingValue = 0, mutexValue = 0, ownerValue = 0;
  if (swscanf_s(args, L"%llu %llu %llu", &mappingValue, &mutexValue,
                &ownerValue) != 3)
    return 2;
  auto mapping = reinterpret_cast<HANDLE>(static_cast<uintptr_t>(mappingValue));
  mutex = reinterpret_cast<HANDLE>(static_cast<uintptr_t>(mutexValue));
  owner = reinterpret_cast<HWND>(static_cast<uintptr_t>(ownerValue));
  shared = static_cast<Shared *>(
      MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(Shared)));
  if (!shared) {
    CloseHandle(mapping);
    CloseHandle(mutex);
    mutex = nullptr;
    return 3;
  }
  Runtime runtime;
  try {
    exitCode = Run(instance, runtime);
  } catch (const std::exception &exception) {
    ReportException(exception.what());
  } catch (...) {
    ReportException("Unknown C++ exception");
  }
  runtime.Cleanup();
  status.alive = 0;
  status.visible = 0;
  Publish();
  UnmapViewOfFile(shared);
  shared = nullptr;
  CloseHandle(mapping);
  CloseHandle(mutex);
  mutex = nullptr;
  return exitCode;
}
