// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#include <GL/glew.h>
#include <GL/glx.h>
#include <projectM-4/projectM.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <csignal>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <string>

#include "visualization_ipc.h"

namespace {
using namespace visualization;

// Keep OpenGL and third-party preset evaluation outside the player process.
class Renderer {
 public:
  bool Init(const Frame& frame) {
    display_ = XOpenDisplay(nullptr);
    if (!display_) return false;
    int attributes[] = {GLX_RGBA,
                        GLX_DOUBLEBUFFER,
                        GLX_RED_SIZE,
                        8,
                        GLX_GREEN_SIZE,
                        8,
                        GLX_BLUE_SIZE,
                        8,
                        None};
    XVisualInfo* visual =
        glXChooseVisual(display_, DefaultScreen(display_), attributes);
    if (!visual) return false;
    XSetWindowAttributes settings{};
    settings.colormap =
        XCreateColormap(display_, frame.parent, visual->visual, AllocNone);
    window_ =
        XCreateWindow(display_, frame.parent, frame.x, frame.y, frame.width,
                      frame.height, 0, visual->depth, InputOutput,
                      visual->visual, CWColormap | CWBorderPixel, &settings);
    context_ = glXCreateContext(display_, visual, nullptr, True);
    XFree(visual);
    if (!context_ || !glXMakeCurrent(display_, window_, context_)) return false;
    glewExperimental = GL_TRUE;
    if (glewInit() != GLEW_OK || !GLEW_VERSION_3_3) return false;
    glGetError();  // Clear the extension probe's error on core profiles.
    engine_ = projectm_create();
    if (!engine_) return false;
    projectm_set_preset_locked(engine_, true);
    projectm_set_hard_cut_enabled(engine_, false);
    projectm_set_mesh_size(engine_, 32, 24);
    projectm_set_preset_switch_failed_event_callback(
        engine_,
        [](const char*, const char* message, void* context) {
          static_cast<Renderer*>(context)->Error(
              message ? message : "Preset load failed");
        },
        this);
    return true;
  }

  ~Renderer() {
    if (engine_) projectm_destroy(engine_);
    if (context_) {
      glXMakeCurrent(display_, None, nullptr);
      glXDestroyContext(display_, context_);
    }
    if (display_) XCloseDisplay(display_);
  }

  void Render(const Frame& frame) {
    if (x_ != frame.x || y_ != frame.y || width_ != frame.width ||
        height_ != frame.height) {
      x_ = frame.x;
      y_ = frame.y;
      width_ = frame.width;
      height_ = frame.height;
      XMoveResizeWindow(display_, window_, x_, y_, width_, height_);
      glViewport(0, 0, width_, height_);
      projectm_set_window_size(engine_, width_, height_);
    }
    if (fps_ != frame.fps) {
      fps_ = frame.fps;
      projectm_set_fps(engine_, fps_);
    }
    if (preset_ != frame.preset_id) {
      preset_ = frame.preset_id;
      status_.error[0] = 0;
      Load(frame.path);
      if (!status_.error[0]) status_.preset_id = preset_;
    }
    status_.sequence = frame.sequence;
    status_.audio_active = false;
    if (status_.visible != frame.visible) {
      if (frame.visible) {
        XMapRaised(display_, window_);
      } else {
        XUnmapWindow(display_, window_);
        XFlush(display_);
      }
      status_.visible = frame.visible;
    }
    if (!frame.visible) return;

    const Pcm& pcm = frame.pcm;
    unsigned limit = std::min(1024u, projectm_pcm_get_max_samples());
    if (pcm.abi == 1 && pcm.playing && pcm.count && pcm.count <= 1024 &&
        pcm.serial != last_serial_) {
      const auto count = std::min(limit, pcm.count);
      projectm_pcm_add_float(engine_, pcm.samples + 2 * (pcm.count - count),
                             count, PROJECTM_STEREO);
      last_serial_ = pcm.serial;
      status_.pcm_frames += count;
      status_.audio_active = true;
    } else {
      // Continue animating at rest without repeating stale audio samples.
      static const float silence[2048]{};
      projectm_pcm_add_float(engine_, silence, limit, PROJECTM_STEREO);
    }
    projectm_opengl_render_frame(engine_);
    glXSwapBuffers(display_, window_);
    ++status_.frames;
  }

  bool Reply() const {
    return send(kRendererFd, &status_, sizeof(status_), MSG_NOSIGNAL) ==
           sizeof(status_);
  }

 private:
  void Error(const char* message) {
    std::snprintf(status_.error, sizeof(status_.error), "%s", message);
  }

  void Load(const std::filesystem::path& path) {
    std::error_code ec;
    const auto length = std::filesystem::file_size(path, ec);
    if (ec || length > 1024 * 1024 || path.extension() != ".milk" ||
        !std::filesystem::is_regular_file(path, ec)) {
      return Error("Missing or invalid MilkDrop preset");
    }
    std::ifstream input(path, std::ios::binary);
    std::string source(length, '\0');
    if (!input.read(source.data(), length) ||
        source.find('\0') != std::string::npos ||
        source.find("[preset00]") == std::string::npos) {
      return Error("Invalid MilkDrop preset data");
    }
    const auto textures = path.parent_path() / "textures";
    const char* paths[] = {textures.c_str()};
    projectm_set_texture_search_paths(engine_, paths, 1);
    projectm_reset_textures(engine_);
    projectm_load_preset_data(engine_, source.c_str(), false);
  }

  Display* display_ = nullptr;
  Window window_ = 0;
  GLXContext context_ = nullptr;
  projectm_handle engine_ = nullptr;
  int x_ = 0, y_ = 0, width_ = 0, height_ = 0;
  uint32_t fps_ = 0, preset_ = 0;
  uint64_t last_serial_ = 0;
  RendererStatus status_{};
};
}  // namespace

int main() {
  using namespace visualization;
  if (prctl(PR_SET_PDEATHSIG, SIGTERM) != 0) return 1;
  Frame frame{};
  Renderer renderer;
  bool initialized = false;
  while (recv(kRendererFd, &frame, sizeof(frame), 0) == sizeof(frame)) {
    if (!initialized) {
      if (!renderer.Init(frame)) {
        std::fprintf(stderr,
                     "CrossAmp requires GLX and OpenGL 3.3 for MilkDrop\n");
        return 1;
      }
      initialized = true;
    }
    renderer.Render(frame);
    if (!renderer.Reply()) break;
  }
  return 0;
}
