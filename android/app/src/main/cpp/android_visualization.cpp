// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#include "community_pcm.h"
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <android/native_window_jni.h>
#include <jni.h>
#include <projectM-4/projectM.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <dlfcn.h>
#include <exception>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <string>

namespace {
using Clock = std::chrono::steady_clock;
std::string Quote(const std::string &value) {
  std::ostringstream output;
  output << '"';
  for (unsigned char c : value) {
    if (c == '"' || c == '\\') output << '\\' << c;
    else if (c < 32) output << "\\u" << std::hex << std::setw(4)
                            << std::setfill('0') << static_cast<unsigned>(c);
    else output << c;
  }
  output << '"';
  return output.str();
}
std::string Utf8(JNIEnv *env, jstring input) {
  if (!input) return {};
  // GetStringUTFChars uses modified UTF-8, which breaks supplementary Unicode
  // filesystem names. Encode Java's UTF-16 explicitly to filesystem UTF-8.
  const auto length = env->GetStringLength(input);
  const jchar *chars = env->GetStringChars(input, nullptr);
  if (!chars) throw std::runtime_error("Cannot read preset path");
  std::string result;
  for (jsize i = 0; i < length; ++i) {
    uint32_t c = chars[i];
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < length &&
        chars[i + 1] >= 0xdc00 && chars[i + 1] <= 0xdfff) {
      c = 0x10000 + ((c - 0xd800) << 10) + (chars[++i] - 0xdc00);
    }
    if (c < 0x80) result += static_cast<char>(c);
    else if (c < 0x800) {
      result += static_cast<char>(0xc0 | (c >> 6));
      result += static_cast<char>(0x80 | (c & 0x3f));
    } else if (c < 0x10000) {
      result += static_cast<char>(0xe0 | (c >> 12));
      result += static_cast<char>(0x80 | ((c >> 6) & 0x3f));
      result += static_cast<char>(0x80 | (c & 0x3f));
    } else {
      result += static_cast<char>(0xf0 | (c >> 18));
      result += static_cast<char>(0x80 | ((c >> 12) & 0x3f));
      result += static_cast<char>(0x80 | ((c >> 6) & 0x3f));
      result += static_cast<char>(0x80 | (c & 0x3f));
    }
  }
  env->ReleaseStringChars(input, chars);
  return result;
}
jstring JavaString(JNIEnv *env, const std::string &input) {
  // Snapshot JSON escapes all non-ASCII bytes using UTF-16-safe JSON escapes.
  // This keeps NewStringUTF away from ordinary UTF-8 supplementary sequences.
  std::string ascii;
  for (size_t i = 0; i < input.size();) {
    auto c = static_cast<unsigned char>(input[i++]);
    if (c < 0x80) { ascii += static_cast<char>(c); continue; }
    unsigned count = c >= 0xf0 ? 3 : c >= 0xe0 ? 2 : 1;
    uint32_t point = c & (count == 3 ? 7 : count == 2 ? 15 : 31);
    while (count-- && i < input.size())
      point = (point << 6) | (static_cast<unsigned char>(input[i++]) & 63);
    const auto escaped = [&](uint32_t code) {
      std::ostringstream output;
      output << "\\u" << std::hex << std::setw(4) << std::setfill('0') << code;
      ascii += output.str();
    };
    if (point > 0xffff) {
      point -= 0x10000;
      escaped(0xd800 | (point >> 10)); escaped(0xdc00 | (point & 1023));
    } else escaped(point);
  }
  return env->NewStringUTF(ascii.c_str());
}

class Renderer {
public:
  ANativeWindow *window = nullptr;
  EGLDisplay display = EGL_NO_DISPLAY;
  EGLContext context = EGL_NO_CONTEXT;
  EGLSurface surface = EGL_NO_SURFACE;
  EGLConfig config = nullptr;
  projectm_handle engine = nullptr;
  void *rust = nullptr;
  using Enable = void (*)(uint32_t);
  using Read = uint32_t (*)(crossamp::CommunityPcm *);
  Enable enable = nullptr;
  Read read = nullptr;
  bool running = false, ready = false, requestedVisible = false;
  bool foreground = true, fullscreen = false, audioActive = false;
  bool pcmEnabled = false, forceHash = true;
  uint32_t commands = 0, width = 800, height = 600;
  uint32_t renderWidth = 800, renderHeight = 600, rate = 0;
  int maxWidth = 4096, maxHeight = 4096, targetFps = 30;
  uint64_t frames = 0, pcmFrames = 0, hash = 0, lastSerial = 0, fpsFrames = 0;
  double rms = 0, fps = 0;
  std::string preset, attemptedPreset, error, gpu, loadError, revision = "unknown", phase = "startup";
  Clock::time_point fpsStart = Clock::now(), hashTime = Clock::now();

  bool Visible() const { return running && ready && requestedVisible && foreground; }
  void AudioLane() {
    const bool next = Visible();
    if (enable && next != pcmEnabled) {
      enable(next ? 1 : 0);
      pcmEnabled = next;
    }
    if (!next) { audioActive = false; rms = 0; fps = 0; }
  }
  void Fail(const std::string &reason) {
    error = phase + ": " + reason + "; output=" + std::to_string(width) + "x" +
            std::to_string(height) + "; render=" + std::to_string(renderWidth) +
            "x" + std::to_string(renderHeight) + "; preset=" + attemptedPreset;
    running = ready = false;
    AudioLane();
  }
  bool Gl(const char *operation) {
    phase = operation;
    GLenum code = glGetError();
    if (code == GL_NO_ERROR) return true;
    std::ostringstream reason;
    reason << "GLES 0x" << std::hex << code;
    for (int i = 0; i < 15 && (code = glGetError()) != GL_NO_ERROR; ++i)
      reason << ", 0x" << code;
    Fail(reason.str());
    return false;
  }
  void Egl(const char *operation) {
    std::ostringstream reason;
    reason << operation << ": EGL 0x" << std::hex << eglGetError();
    throw std::runtime_error(reason.str());
  }
  static void Failed(const char *, const char *message, void *owner) {
    static_cast<Renderer *>(owner)->loadError = message ? message : "Preset load failed";
  }
  void BoundSize() {
    constexpr double budget = 1920.0 * 1080.0;
    const double scale = std::min({1.0, std::sqrt(budget / (double(width) * height)),
                                  double(maxWidth) / width, double(maxHeight) / height});
    renderWidth = static_cast<uint32_t>(std::max(1.0, std::floor(width * scale)));
    renderHeight = static_cast<uint32_t>(std::max(1.0, std::floor(height * scale)));
  }
  void WindowSurface() {
    if (surface != EGL_NO_SURFACE) {
      if (!eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT))
        Egl("detach window");
      if (!eglDestroySurface(display, surface)) Egl("destroy window surface");
      surface = EGL_NO_SURFACE;
    }
    const int geometry = ANativeWindow_setBuffersGeometry(window, renderWidth, renderHeight, 0);
    if (geometry != 0) throw std::runtime_error("Surface buffer resize failed: " + std::to_string(geometry));
    surface = eglCreateWindowSurface(display, config, window, nullptr);
    if (surface == EGL_NO_SURFACE) Egl("create window surface");
    if (!eglMakeCurrent(display, surface, surface, context)) Egl("make current");
    if (!eglSwapInterval(display, 0)) Egl("swap interval");
  }
  void Initialize(JNIEnv *env, jobject output) {
    phase = "EGL initialization";
    window = ANativeWindow_fromSurface(env, output);
    if (!window) throw std::runtime_error("Flutter texture Surface is unavailable");
    display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (display == EGL_NO_DISPLAY || !eglInitialize(display, nullptr, nullptr)) Egl("initialize display");
    if (!eglBindAPI(EGL_OPENGL_ES_API)) Egl("bind GLES");
    constexpr EGLint options[]{EGL_SURFACE_TYPE, EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE,
        EGL_OPENGL_ES3_BIT, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8,
        EGL_ALPHA_SIZE, 8, EGL_DEPTH_SIZE, 0, EGL_STENCIL_SIZE, 0, EGL_NONE};
    EGLint count = 0;
    if (!eglChooseConfig(display, options, &config, 1, &count) || count != 1)
      Egl("choose GLES 3 config");
    constexpr EGLint contextOptions[]{EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
    context = eglCreateContext(display, config, EGL_NO_CONTEXT, contextOptions);
    if (context == EGL_NO_CONTEXT) Egl("create GLES 3 context");
    WindowSurface();
    const auto renderer = reinterpret_cast<const char *>(glGetString(GL_RENDERER));
    const auto version = reinterpret_cast<const char *>(glGetString(GL_VERSION));
    if (!renderer || !version) throw std::runtime_error("GPU identity is unavailable");
    gpu = std::string(renderer) + " / " + version;
    GLint texture = 0, buffer = 0, viewport[2]{};
    glGetIntegerv(GL_MAX_TEXTURE_SIZE, &texture);
    glGetIntegerv(GL_MAX_RENDERBUFFER_SIZE, &buffer);
    glGetIntegerv(GL_MAX_VIEWPORT_DIMS, viewport);
    maxWidth = std::min({texture, buffer, viewport[0], 4096});
    maxHeight = std::min({texture, buffer, viewport[1], 4096});
    if (!Gl("GLES limits")) return;
    if (maxWidth < 1 || maxHeight < 1) throw std::runtime_error("Invalid GPU render limits");
    BoundSize(); WindowSurface();

    phase = "native decoded PCM bridge";
    rust = dlopen("librust_lib_cross_amp.so", RTLD_NOW | RTLD_LOCAL);
    if (!rust) throw std::runtime_error(dlerror());
    enable = reinterpret_cast<Enable>(dlsym(rust, "crossamp_visualization_enable"));
    read = reinterpret_cast<Read>(dlsym(rust, "crossamp_visualization_pcm"));
    if (!enable || !read) throw std::runtime_error("Missing versioned visualization PCM exports");
    enable(0);

    phase = "projectM interface";
    int major = 0, minor = 0, patch = 0;
    projectm_get_version_components(&major, &minor, &patch);
    char *identity = projectm_get_vcs_version_string();
    revision = identity ? identity : "unknown";
    projectm_free_string(identity);
    // Qualification pins are checked at build/package time. Do not reject an
    // interface-compatible user modification based on its version/VCS label.
    if (major != 4 || projectm_pcm_get_max_samples() < 576)
      throw std::runtime_error("Incompatible projectM C API / PCM capacity");
    phase = "projectM creation";
    engine = projectm_create();
    if (!engine) throw std::runtime_error("projectM could not initialize GLES 3");
    if (!Gl("projectM creation")) return;
    projectm_set_preset_locked(engine, true);
    projectm_set_hard_cut_enabled(engine, false);
    projectm_set_fps(engine, targetFps);
    projectm_set_mesh_size(engine, 32, 24);
    projectm_set_preset_switch_failed_event_callback(engine, Failed, this);
    projectm_set_window_size(engine, renderWidth, renderHeight);
    if (!Gl("projectM configuration")) return;
    running = true;
    // No default/idle projectM preset is presented. A validated .milk command
    // must succeed before rendering becomes ready.
  }
  void Load(const std::string &pathString) {
    phase = "preset validation";
    attemptedPreset = pathString;
    ready = false; AudioLane();
    const std::filesystem::path path(pathString);
    std::error_code ec;
    const auto size = std::filesystem::file_size(path, ec);
    if (!path.is_absolute() || ec || size > 1048576 || path.extension() != ".milk") {
      error = "Missing or invalid .milk preset (maximum 1 MiB): " + pathString;
      return;
    }
    std::ifstream input(path, std::ios::binary);
    std::string data(static_cast<size_t>(size), '\0');
    input.read(data.data(), static_cast<std::streamsize>(size));
    if (!input || data.find("[preset00]") == std::string::npos || data.find('\0') != std::string::npos) {
      error = "Invalid MilkDrop preset: missing [preset00] section: " + pathString;
      return;
    }
    const auto textures = (path.parent_path() / "textures").string();
    const char *paths[]{textures.c_str()};
    phase = "preset textures";
    projectm_set_texture_search_paths(engine, paths, 1);
    projectm_reset_textures(engine);
    if (!Gl("preset textures")) return;
    loadError.clear();
    phase = "preset load";
    projectm_load_preset_data(engine, data.c_str(), false);
    if (!Gl("preset load")) return;
    if (!loadError.empty()) {
      error = "Unsupported preset: " + loadError + "; preset=" + pathString;
      return;
    }
    preset = pathString; error.clear(); ready = true; forceHash = true;
    AudioLane();
  }
  void Command(uint32_t sequence, int op, int a, int b, const std::string &path) {
    if (running) {
      switch (op) {
      case 1: Load(path); break;
      case 2: fullscreen = a < 0 ? !fullscreen : a != 0; break;
      case 3:
        phase = "projectM resize";
        width = std::clamp(a, 1, 4096); height = std::clamp(b, 1, 4096);
        BoundSize(); WindowSurface();
        projectm_set_window_size(engine, renderWidth, renderHeight);
        Gl("projectM resize"); forceHash = true; break;
      case 4:
        requestedVisible = a != 0; forceHash = true;
        fpsFrames = 0; fpsStart = Clock::now(); AudioLane(); break;
      case 5:
        targetFps = std::clamp(a, 15, 60);
        projectm_set_fps(engine, targetFps); break;
      case 7: running = ready = false; AudioLane(); break;
      default: error = "Unsupported Android visualization command"; break;
      }
    }
    // Acknowledgement is published after validation/load, including its error.
    commands = sequence;
  }
  void Foreground(bool value) {
    foreground = value; forceHash = true;
    fpsFrames = 0; fpsStart = Clock::now(); AudioLane();
  }
  void Frame() {
    if (!Visible()) return;
    phase = "decoded PCM read";
    crossamp::CommunityPcm pcm{};
    if (!read(&pcm) || pcm.abi != 1 || pcm.count > 1024)
      throw std::runtime_error("Decoded PCM ABI is invalid");
    const auto slice = crossamp::LatestPcm(pcm, lastSerial);
    audioActive = slice.active;
    if (slice.count) {
      double sum = 0;
      for (unsigned i = 0; i < slice.count * 2; ++i) {
        if (!std::isfinite(slice.samples[i])) throw std::runtime_error("Decoded PCM contains non-finite samples");
        sum += double(slice.samples[i]) * slice.samples[i];
      }
      projectm_pcm_add_float(engine, slice.samples, slice.count, PROJECTM_STEREO);
      lastSerial = pcm.serial; pcmFrames += slice.count; rate = pcm.rate;
      rms = std::sqrt(sum / (slice.count * 2));
    } else if (!audioActive) {
      const std::array<float, 1152> silence{};
      projectm_pcm_add_float(engine, silence.data(), 576, PROJECTM_STEREO);
      rms = 0;
    }
    phase = "projectM frame";
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glViewport(0, 0, renderWidth, renderHeight);
    projectm_opengl_render_frame(engine);
    if (!Gl("projectM frame")) return;
    const auto now = Clock::now();
    if (forceHash || now - hashTime >= std::chrono::milliseconds(250)) {
      std::array<uint8_t, 64 * 64 * 4> pixels{};
      glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
      glReadBuffer(GL_BACK);
      glReadPixels(std::max(0, int(renderWidth) / 2 - 32),
          std::max(0, int(renderHeight) / 2 - 32),
          std::min(renderWidth, 64U), std::min(renderHeight, 64U),
          GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
      if (!Gl("frame hash readback")) return;
      hash = 1469598103934665603ULL;
      for (const auto pixel : pixels) hash = (hash ^ pixel) * 1099511628211ULL;
      hashTime = now; forceHash = false;
    }
    phase = "EGL presentation";
    if (!eglSwapBuffers(display, surface)) Egl("swap buffers");
    ++frames; ++fpsFrames;
    const auto seconds = std::chrono::duration<double>(now - fpsStart).count();
    if (seconds >= 1) { fps = fpsFrames / seconds; fpsFrames = 0; fpsStart = now; }
  }
  std::string Snapshot() const {
    std::ostringstream state;
    state << std::boolalpha << std::setprecision(9)
          << "{\"running\":" << running << ",\"ready\":" << (running && ready)
          << ",\"visible\":" << Visible() << ",\"foreground\":" << foreground
          << ",\"fullscreen\":" << fullscreen << ",\"embedded\":true"
          << ",\"statusFresh\":true,\"event\":0,\"commands\":" << commands
          << ",\"width\":" << width << ",\"height\":" << height
          << ",\"renderWidth\":" << renderWidth << ",\"renderHeight\":" << renderHeight
          << ",\"frames\":" << frames << ",\"pcmFrames\":" << pcmFrames
          << ",\"pcmSerial\":" << lastSerial
          << ",\"hash\":" << (hash & 0x7fffffffffffffffULL)
          << ",\"frameHash\":" << (hash & 0x7fffffffffffffffULL)
          << ",\"rate\":" << rate << ",\"rms\":" << rms << ",\"fps\":" << fps
          << ",\"audioActive\":" << audioActive << ",\"preset\":" << Quote(preset)
          << ",\"attemptedPreset\":" << Quote(attemptedPreset)
          << ",\"gpu\":" << Quote(gpu) << ",\"error\":" << Quote(error)
          << ",\"backend\":\"projectM GLES 3\",\"revision\":" << Quote(revision) << '}';
    return state.str();
  }
  ~Renderer() {
    if (enable) enable(0);
    if (display != EGL_NO_DISPLAY && context != EGL_NO_CONTEXT && surface != EGL_NO_SURFACE)
      eglMakeCurrent(display, surface, surface, context);
    if (engine) { try { projectm_destroy(engine); } catch (...) {} }
    if (display != EGL_NO_DISPLAY) {
      eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
      if (surface != EGL_NO_SURFACE) eglDestroySurface(display, surface);
      if (context != EGL_NO_CONTEXT) eglDestroyContext(display, context);
      // EGL_DEFAULT_DISPLAY is shared with Flutter. Never eglTerminate it.
      eglReleaseThread();
    }
    if (window) ANativeWindow_release(window);
    if (rust) dlclose(rust);
  }
};
Renderer *From(jlong handle) { return reinterpret_cast<Renderer *>(handle); }
template <class Action> void Guard(Renderer *renderer, Action action) {
  if (!renderer) return;
  try { action(); }
  catch (const std::exception &exception) {
    try { renderer->Fail(exception.what()); }
    catch (...) { renderer->running = renderer->ready = false; renderer->AudioLane(); }
  }
  catch (...) {
    try { renderer->Fail("Unknown native exception"); }
    catch (...) { renderer->running = renderer->ready = false; renderer->AudioLane(); }
  }
}
} // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_app_crossamp_player_AndroidVisualizationNative_create(JNIEnv *env, jobject, jobject surface) {
  auto *renderer = new (std::nothrow) Renderer;
  if (!renderer) return 0;
  Guard(renderer, [&] { renderer->Initialize(env, surface); });
  return reinterpret_cast<jlong>(renderer);
}
extern "C" JNIEXPORT void JNICALL
Java_app_crossamp_player_AndroidVisualizationNative_command(JNIEnv *env, jobject,
    jlong handle, jlong sequence, jint op, jint a, jint b, jstring path) {
  auto *renderer = From(handle);
  Guard(renderer, [&] { renderer->Command(static_cast<uint32_t>(sequence), op, a, b, Utf8(env, path)); });
  if (renderer) renderer->commands = static_cast<uint32_t>(sequence);
}
extern "C" JNIEXPORT void JNICALL
Java_app_crossamp_player_AndroidVisualizationNative_foreground(JNIEnv *, jobject, jlong handle, jboolean value) {
  auto *renderer = From(handle);
  Guard(renderer, [&] { renderer->Foreground(value); });
}
extern "C" JNIEXPORT void JNICALL
Java_app_crossamp_player_AndroidVisualizationNative_frame(JNIEnv *, jobject, jlong handle) {
  auto *renderer = From(handle);
  Guard(renderer, [&] { renderer->Frame(); });
}
extern "C" JNIEXPORT jstring JNICALL
Java_app_crossamp_player_AndroidVisualizationNative_state(JNIEnv *env, jobject, jlong handle) {
  try { return JavaString(env, From(handle)->Snapshot()); }
  catch (...) { return env->NewStringUTF("{\"running\":false,\"ready\":false,\"error\":\"State snapshot failed\"}"); }
}
extern "C" JNIEXPORT void JNICALL
Java_app_crossamp_player_AndroidVisualizationNative_destroy(JNIEnv *, jobject, jlong handle) {
  delete From(handle);
}
