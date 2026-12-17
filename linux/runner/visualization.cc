// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#include "visualization.h"

#include <dlfcn.h>
#include <gdk/gdkx.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>

#include "visualization_ipc.h"

namespace {
using namespace visualization;

int64_t number(FlValue* args, const char* key) {
  FlValue* value = fl_value_lookup_string(args, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_INT
             ? fl_value_get_int(value)
             : 0;
}

class Host {
 public:
  Host() { frame_.fps = 30; }
  ~Host() {
    Stop();
    if (rust_) dlclose(rust_);
  }

  void Handle(FlMethodCall* call) {
    const char* method = fl_method_call_get_name(call);
    FlValue* args = fl_method_call_get_args(call);
    g_autoptr(FlValue) result = nullptr;
    if (!strcmp(method, "bind")) {
      frame_.parent = number(args, "handle");
      frame_.x = number(args, "x");
      frame_.y = number(args, "y");
      frame_.width = std::clamp<int>(number(args, "width"), 1, 8192);
      frame_.height = std::clamp<int>(number(args, "height"), 1, 8192);
    } else if (!strcmp(method, "open")) {
      if (!Start()) {
        fl_method_call_respond_error(call, "renderer", status_.error, nullptr,
                                     nullptr);
        return;
      }
    } else if (!strcmp(method, "close")) {
      Stop();
    } else if (!strcmp(method, "command")) {
      const auto a = number(args, "a");
      switch (number(args, "op")) {
        case 1: {
          FlValue* value = fl_value_lookup_string(args, "path");
          const char* path = value ? fl_value_get_string(value) : nullptr;
          if (!path || !g_path_is_absolute(path) ||
              strlen(path) >= sizeof(frame_.path)) {
            fl_method_call_respond_error(call, "preset", "Invalid preset path",
                                         nullptr, nullptr);
            return;
          }
          g_strlcpy(frame_.path, path, sizeof(frame_.path));
          ++frame_.preset_id;
          break;
        }
        case 3:  // Embedded surface dimensions are supplied by bind.
          break;
        case 4:
          frame_.visible = a != 0;
          break;
        case 5:
          frame_.fps = a == 15 || a == 60 ? a : 30;
          if (process_) Schedule();
          break;
        default:
          fl_method_call_respond_not_implemented(call, nullptr);
          return;
      }
      result = fl_value_new_int(++frame_.sequence);
    } else if (!strcmp(method, "state")) {
      result = fl_value_new_map();
      fl_value_set_string_take(result, "running",
                               fl_value_new_bool(process_ != nullptr));
      fl_value_set_string_take(result, "ready",
                               fl_value_new_bool(status_.frames > 0));
      fl_value_set_string_take(result, "embedded", fl_value_new_bool(true));
      fl_value_set_string_take(result, "visible",
                               fl_value_new_bool(status_.visible));
      fl_value_set_string_take(result, "commands",
                               fl_value_new_int(status_.sequence));
      fl_value_set_string_take(result, "frames",
                               fl_value_new_int(status_.frames));
      fl_value_set_string_take(result, "pcmFrames",
                               fl_value_new_int(status_.pcm_frames));
      fl_value_set_string_take(result, "audioActive",
                               fl_value_new_bool(status_.audio_active));
      status_.error[sizeof(status_.error) - 1] = 0;
      g_autofree char* message = g_utf8_make_valid(status_.error, -1);
      fl_value_set_string_take(result, "error", fl_value_new_string(message));
      if (frame_.preset_id == status_.preset_id) {
        fl_value_set_string_take(result, "preset",
                                 fl_value_new_string(frame_.path));
      }
    } else {
      fl_method_call_respond_not_implemented(call, nullptr);
      return;
    }
    fl_method_call_respond_success(call, result, nullptr);
  }

 private:
  bool Start() {
    Stop();
    status_ = {};
    if (!frame_.parent) return Fail("An X11 visualization surface is required");
    if (!rust_) {
      rust_ = dlopen("librust_lib_cross_amp.so", RTLD_NOW | RTLD_LOCAL);
      if (!rust_) return Fail(dlerror());
      enable_ = reinterpret_cast<Enable>(
          dlsym(rust_, "crossamp_visualization_enable"));
      read_ =
          reinterpret_cast<Read>(dlsym(rust_, "crossamp_visualization_pcm"));
    }
    if (!enable_ || !read_)
      return Fail("Missing audio visualization interface");
    g_autofree char* exe = g_file_read_link("/proc/self/exe", nullptr);
    if (!exe) return Fail("Cannot locate CrossAmp");
    g_autofree char* dir = g_path_get_dirname(exe);
    g_autofree char* helper =
        g_build_filename(dir, "crossamp_visualizer", nullptr);
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, pair) != 0) {
      return Fail("Cannot open renderer connection");
    }
    socket_ = pair[0];
    g_autoptr(GSubprocessLauncher) launcher =
        g_subprocess_launcher_new(G_SUBPROCESS_FLAGS_NONE);
    g_subprocess_launcher_take_fd(launcher, pair[1], kRendererFd);
    g_autoptr(GError) error = nullptr;
    process_ = g_subprocess_launcher_spawn(launcher, &error, helper, nullptr);
    if (!process_) return Fail(error->message);
    enable_(1);
    Schedule();
    return true;
  }

  void Schedule() {
    if (timer_) g_source_remove(timer_);
    timer_ = g_timeout_add(
        1000 / frame_.fps,
        [](gpointer data) -> gboolean {
          return static_cast<Host*>(data)->Tick();
        },
        this);
  }

  bool Tick() {
    if (pending_) {
      const auto previous_pcm = status_.pcm_frames;
      const auto previous_preset = status_.preset_id;
      auto bytes = recv(socket_, &status_, sizeof(status_), MSG_DONTWAIT);
      if (bytes < 0 && (errno == EAGAIN || errno == EINTR)) {
        if (g_get_monotonic_time() - sent_ < 10 * G_TIME_SPAN_SECOND)
          return true;
        return Fail("Visualization renderer timed out");
      }
      if (bytes != sizeof(status_))
        return Fail("Visualization renderer exited");
      if (previous_preset != status_.preset_id)
        g_debug("MilkDrop preset loaded");
      if (!previous_pcm && status_.pcm_frames) g_debug("MilkDrop received PCM");
      pending_ = false;
    }
    if (!frame_.visible && status_.sequence == frame_.sequence) return true;
    frame_.pcm = {};
    if (frame_.visible) read_(&frame_.pcm);
    if (send(socket_, &frame_, sizeof(frame_), MSG_DONTWAIT | MSG_NOSIGNAL) !=
        sizeof(frame_)) {
      return Fail("Visualization renderer disconnected");
    }
    sent_ = g_get_monotonic_time();
    pending_ = true;
    return true;
  }

  bool Fail(const char* message) {
    g_strlcpy(status_.error, message, sizeof(status_.error));
    Stop();
    return false;
  }

  void Stop() {
    if (timer_) g_source_remove(timer_);
    timer_ = 0;
    if (socket_ >= 0) close(socket_);
    socket_ = -1;
    if (process_) {
      enable_(0);
      g_subprocess_force_exit(process_);
      g_clear_object(&process_);
    }
    pending_ = false;
    frame_.visible = false;
  }

  using Enable = void (*)(uint32_t);
  using Read = uint32_t (*)(Pcm*);
  void* rust_ = nullptr;
  Enable enable_ = nullptr;
  Read read_ = nullptr;
  GSubprocess* process_ = nullptr;
  int socket_ = -1;
  guint timer_ = 0;
  bool pending_ = false;
  gint64 sent_ = 0;
  Frame frame_{};
  RendererStatus status_{};
};
}  // namespace

void register_visualization_host(FlView* view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "crossamp/visualizations", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel,
      [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        static_cast<Host*>(data)->Handle(call);
      },
      new Host(), [](gpointer data) { delete static_cast<Host*>(data); });
}

void register_visualization_surface(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "CrossAmpSurface");
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel =
      fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                            "crossamp/surface", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel,
      [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        FlView* view = fl_plugin_registrar_get_view(FL_PLUGIN_REGISTRAR(data));
        auto* window = view ? gtk_widget_get_window(
                                  gtk_widget_get_toplevel(GTK_WIDGET(view)))
                            : nullptr;
        if (!window || !GDK_IS_X11_WINDOW(window)) {
          fl_method_call_respond_error(call, "surface",
                                       "Use X11 or XWayland for MilkDrop",
                                       nullptr, nullptr);
          return;
        }
        g_autoptr(FlValue) id =
            fl_value_new_int(gdk_x11_window_get_xid(window));
        fl_method_call_respond_success(call, id, nullptr);
      },
      g_object_ref(registrar), g_object_unref);
}
