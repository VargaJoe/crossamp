// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#include "my_application.h"
#include "visualization.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "window_manager/window_manager_plugin.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Keep auxiliary windows on the monitor that contains the player. GTK and
// window_manager both report these bounds in logical (scale-adjusted) units.
static void register_lifecycle(FlView* view, GtkWindow* window) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "crossamp/lifecycle", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel,
      [](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        if (g_strcmp0(fl_method_call_get_name(call), "shutdown") == 0) {
          // Dart has finished saving and stopping playback. End the GTK loop
          // as a unit, without removing individual engines' implicit views.
          auto* app = gtk_window_get_application(GTK_WINDOW(data));
          fl_method_call_respond_success(call, nullptr, nullptr);
          g_application_quit(G_APPLICATION(app));
          return;
        }
        if (g_strcmp0(fl_method_call_get_name(call), "workArea") != 0) {
          fl_method_call_respond_not_implemented(call, nullptr);
          return;
        }
        GdkWindow* surface = gtk_widget_get_window(GTK_WIDGET(data));
        auto* monitor = surface ? gdk_display_get_monitor_at_window(
                                      gdk_window_get_display(surface), surface)
                                : nullptr;
        if (!monitor) {
          fl_method_call_respond_success(call, nullptr, nullptr);
          return;
        }
        GdkRectangle area;
        gdk_monitor_get_workarea(monitor, &area);
        g_autoptr(FlValue) result = fl_value_new_map();
        fl_value_set_string_take(result, "x", fl_value_new_int(area.x));
        fl_value_set_string_take(result, "y", fl_value_new_int(area.y));
        fl_value_set_string_take(result, "w", fl_value_new_int(area.width));
        fl_value_set_string_take(result, "h", fl_value_new_int(area.height));
        fl_method_call_respond_success(call, result, nullptr);
      },
      window, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // The skin provides the title bar and window controls from the first frame.
  gtk_window_set_title(window, "CrossAmp");
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_default_size(window, 275, 116);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  register_lifecycle(view, window);
  register_visualization_host(view);
  desktop_multi_window_plugin_set_window_created_callback([](FlPluginRegistry* registry) {
    // desktop_multi_window registers its own channels with the child ID.
    // contextual_menu has a process-global callback owned by the main window.
    g_autoptr(FlPluginRegistrar) manager = fl_plugin_registry_get_registrar_for_plugin(registry, "WindowManagerPlugin");
    window_manager_plugin_register_with_registrar(manager);
    register_visualization_surface(registry);
  });

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Docking needs global window coordinates. Prefer X11 (including XWayland)
  // when available, while respecting the user's explicit backend selection.
  if (g_getenv("DISPLAY") && !g_getenv("GDK_BACKEND")) {
    gdk_set_allowed_backends("x11,*");
  }
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE,
                                     nullptr));
}
