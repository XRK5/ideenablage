#include "my_application.h"

#include <string.h>

#include <flutter_linux/flutter_linux.h>

#include "file_drop.h"
#include "flutter/generated_plugin_registrant.h"

// Die AppImage wird auf Ubuntu 22.04 (GLib 2.72) gebaut, damit sie auch auf älteren Systemen läuft.
#if !GLIB_CHECK_VERSION(2, 74, 0)
#define G_APPLICATION_DEFAULT_FLAGS G_APPLICATION_FLAGS_NONE
#endif

// Window class of the small desktop calendar (used by the KDE window rule).
#define WIDGET_CLASS "de.ideenablage.widget"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  gboolean widget;
  GtkWindow* window;
  FlMethodChannel* window_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// ---- Graphics output (setting in the app, ~/.config/ideenablage/grafik.ini) ----
// Impeller is the default: Skia left the window black at certain window heights
// on a real graphics card under KDE (v1.23.0). Skia needs less CPU without a
// graphics card (software rendering with llvmpipe), so it stays selectable.
// IDEENABLAGE_IMPELLER=1/0 overrides the setting.
static gboolean use_impeller() {
  const gchar* env = g_getenv("IDEENABLAGE_IMPELLER");
  if (env != nullptr && (g_strcmp0(env, "0") == 0 || g_strcmp0(env, "1") == 0)) {
    return g_strcmp0(env, "1") == 0;
  }
  g_autofree gchar* path = g_build_filename(g_get_user_config_dir(), "ideenablage",
                                            "grafik.ini", nullptr);
  g_autoptr(GKeyFile) kf = g_key_file_new();
  if (!g_key_file_load_from_file(kf, path, G_KEY_FILE_NONE, nullptr)) return TRUE;
  g_autofree gchar* value = g_key_file_get_string(kf, "Grafik", "Ausgabe", nullptr);
  return g_strcmp0(value, "skia") != 0;
}

// ---- Size of the mini calendar ----
// The mini calendar remembers its own size (also while pinned to the desktop,
// where it has no border): ~/.config/ideenablage/minikalender.ini
static gchar* widget_size_file() {
  return g_build_filename(g_get_user_config_dir(), "ideenablage",
                          "minikalender.ini", nullptr);
}

static void load_widget_size(gint* width, gint* height) {
  g_autofree gchar* path = widget_size_file();
  g_autoptr(GKeyFile) kf = g_key_file_new();
  if (!g_key_file_load_from_file(kf, path, G_KEY_FILE_NONE, nullptr)) return;
  g_autoptr(GError) e1 = nullptr;
  g_autoptr(GError) e2 = nullptr;
  gint w = g_key_file_get_integer(kf, "Fenster", "Breite", &e1);
  gint h = g_key_file_get_integer(kf, "Fenster", "Hoehe", &e2);
  if (e1 == nullptr && e2 == nullptr && w >= 260 && h >= 300 && w <= 4000 &&
      h <= 4000) {
    *width = w;
    *height = h;
  }
}

static guint save_size_source = 0;
static gint pending_width = 0, pending_height = 0;

static gboolean save_widget_size(gpointer) {
  save_size_source = 0;
  g_autofree gchar* path = widget_size_file();
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0700);
  g_autoptr(GKeyFile) kf = g_key_file_new();
  g_key_file_set_integer(kf, "Fenster", "Breite", pending_width);
  g_key_file_set_integer(kf, "Fenster", "Hoehe", pending_height);
  g_key_file_save_to_file(kf, path, nullptr);
  return G_SOURCE_REMOVE;
}

// Window was resized: save the new size shortly afterwards (not on every pixel).
static gboolean widget_configure_cb(GtkWidget* widget, GdkEventConfigure*,
                                    gpointer) {
  gint w = 0, h = 0;
  gtk_window_get_size(GTK_WINDOW(widget), &w, &h);
  if (w < 260 || h < 300 || (w == pending_width && h == pending_height)) {
    return FALSE;
  }
  pending_width = w;
  pending_height = h;
  if (save_size_source != 0) g_source_remove(save_size_source);
  save_size_source = g_timeout_add(600, save_widget_size, nullptr);
  return FALSE;
}

static void pointer_position(GtkWindow* window, gint* x, gint* y) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkSeat* seat = gdk_display_get_default_seat(display);
  if (seat != nullptr) {
    gdk_device_get_position(gdk_seat_get_pointer(seat), nullptr, x, y);
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  GtkWidget* toplevel = gtk_widget_get_toplevel(GTK_WIDGET(view));
  gtk_widget_show(toplevel);
  // Come to the front (uses the activation token we were started with, if any).
  if (GTK_IS_WINDOW(toplevel)) gtk_window_present(GTK_WINDOW(toplevel));
}

// Handles calls from Dart on the "ideenablage/window" channel.
static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* name = fl_method_call_get_name(call);
  // Files and pictures from the clipboard.
  if (file_drop_method_call(call)) return;
  if (strcmp(name, "startMove") == 0 && self->window != nullptr) {
    // Lets the user move the frameless mini calendar by dragging its header.
    gint x = 0, y = 0;
    pointer_position(self->window, &x, &y);
    gtk_window_begin_move_drag(self->window, 1, x, y, GDK_CURRENT_TIME);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "startResize") == 0 && self->window != nullptr) {
    // Resize grip in the corner of the frameless mini calendar.
    gint x = 0, y = 0;
    pointer_position(self->window, &x, &y);
    gtk_window_begin_resize_drag(self->window, GDK_WINDOW_EDGE_SOUTH_EAST, 1,
                                 x, y, GDK_CURRENT_TIME);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (strcmp(name, "launch") == 0 && self->window != nullptr) {
    // Starts the other window (mini calendar or main app) through the desktop's
    // launch context. That hands over an activation token (XDG activation on
    // Wayland, startup notification on X11), so KWin lets the new window come to
    // the front instead of opening it behind the current one.
    FlValue* args = fl_method_call_get_args(call);
    gboolean ok = FALSE;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_LIST &&
        fl_value_get_length(args) > 0) {
      GString* cmd = g_string_new(nullptr);
      for (size_t i = 0; i < fl_value_get_length(args); i++) {
        FlValue* v = fl_value_get_list_value(args, i);
        if (fl_value_get_type(v) != FL_VALUE_TYPE_STRING) continue;
        g_autofree gchar* quoted = g_shell_quote(fl_value_get_string(v));
        if (cmd->len > 0) g_string_append_c(cmd, ' ');
        g_string_append(cmd, quoted);
      }
      g_autofree gchar* line = g_string_free(cmd, FALSE);
      g_autoptr(GError) error = nullptr;
      g_autoptr(GAppInfo) info = g_app_info_create_from_commandline(
          line, "Ideenablage",
          G_APP_INFO_CREATE_SUPPORTS_STARTUP_NOTIFICATION, &error);
      if (info != nullptr) {
        GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->window));
        g_autoptr(GdkAppLaunchContext) context =
            gdk_display_get_app_launch_context(display);
        gdk_app_launch_context_set_timestamp(context, GDK_CURRENT_TIME);
        ok = g_app_info_launch(info, nullptr, G_APP_LAUNCH_CONTEXT(context),
                               &error);
      }
      if (!ok && error != nullptr) {
        g_warning("Start failed: %s", error->message);
      }
    }
    g_autoptr(FlValue) result = fl_value_new_bool(ok);
    fl_method_call_respond_success(call, result, nullptr);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // App is already open (started a second time, e.g. from the mini calendar):
  // bring the existing window to the front instead of opening another one.
  if (self->window != nullptr) {
    gtk_window_present(self->window);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  if (self->widget) {
    gint w = 380, h = 560;
    load_widget_size(&w, &h);
    pending_width = w;
    pending_height = h;
    gtk_window_set_default_size(window, w, h);
    g_signal_connect(window, "configure-event",
                     G_CALLBACK(widget_configure_cb), nullptr);
  } else {
    gtk_window_set_default_size(window, 1280, 720);
  }

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, self->widget ? "Ideenablage Mini-Kalender"
                                             : "Ideenablage");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  fl_dart_project_set_enable_impeller(project, use_impeller());

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "ideenablage/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            window_method_cb, self, nullptr);
  if (!self->widget) file_drop_connect(GTK_WIDGET(view), self->window_channel);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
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
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->window_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new(gboolean widget) {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  // The mini calendar gets its own name, so KDE can tell its window apart.
  g_set_prgname(widget ? WIDGET_CLASS : APPLICATION_ID);

  // The main app and the mini calendar each run only once: starting one of
  // them again brings its open window to the front. Both have their own
  // application ID, so the mini calendar can run next to the main app.
  MyApplication* app = MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id",
      widget ? WIDGET_CLASS : APPLICATION_ID, "flags",
      G_APPLICATION_DEFAULT_FLAGS, nullptr));
  app->widget = widget;
  return app;
}
