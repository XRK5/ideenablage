#include "file_drop.h"

#include <string.h>

// Pictures that come without a file, best kind first. A name that is only an
// ending gets the rest of the name in Dart.
static const struct {
  const gchar* target;
  const gchar* name;
} kPictures[] = {
    {"image/png", ".png"},
    {"image/jpeg", ".jpg"},
    {"image/webp", ".webp"},
    {"image/gif", ".gif"},
};

static GdkAtom uri_list() { return gdk_atom_intern_static_string("text/uri-list"); }

// Chromium hands over pictures from web pages as
// application/octet-stream;name="castle.jpg".
static gchar* name_in_target(const gchar* target) {
  if (!g_str_has_prefix(target, "application/octet-stream;")) return nullptr;
  const gchar* at = strstr(target, "name=");
  if (at == nullptr) return nullptr;
  at += strlen("name=");
  const gboolean quoted = *at == '"';
  if (quoted) at++;
  GString* name = g_string_new(nullptr);
  for (; *at != '\0' && *at != (quoted ? '"' : ';'); at++) {
    if (*at == '\\' && at[1] != '\0') at++;
    g_string_append_c(name, *at);
  }
  if (name->len == 0) {
    g_string_free(name, TRUE);
    return nullptr;
  }
  return g_string_free(name, FALSE);
}

// The best picture among |targets| and the name for its file, GDK_NONE without one.
static GdkAtom picture_target(GList* targets, gchar** name) {
  for (const auto& kind : kPictures) {
    GdkAtom atom = gdk_atom_intern_static_string(kind.target);
    if (g_list_find(targets, atom) != nullptr) {
      *name = g_strdup(kind.name);
      return atom;
    }
  }
  for (GList* l = targets; l != nullptr; l = l->next) {
    GdkAtom atom = GDK_POINTER_TO_ATOM(l->data);
    g_autofree gchar* target = gdk_atom_name(atom);
    *name = target == nullptr ? nullptr : name_in_target(target);
    if (*name != nullptr) return atom;
  }
  return GDK_NONE;
}

// Paths of the files on this computer among |uris| (web addresses are left out).
static FlValue* local_paths(gchar** uris) {
  FlValue* paths = fl_value_new_list();
  for (gchar** uri = uris; uri != nullptr && *uri != nullptr; uri++) {
    g_autofree gchar* path = g_filename_from_uri(*uri, nullptr, nullptr);
    if (path != nullptr && g_utf8_validate(path, -1, nullptr)) {
      fl_value_append_take(paths, fl_value_new_string(path));
    }
  }
  return paths;
}

// Adds the picture in |data| to |map|. FALSE if there is none.
static gboolean add_picture(FlValue* map, const gchar* name,
                            GtkSelectionData* data) {
  gint length = 0;
  const guchar* bytes = gtk_selection_data_get_data_with_length(data, &length);
  if (bytes == nullptr || length <= 0) return FALSE;
  fl_value_set_string_take(map, "name", fl_value_new_string(name));
  fl_value_set_string_take(map, "data", fl_value_new_uint8_list(bytes, length));
  return TRUE;
}

// ---- Dragging onto the window ----

// Whether Dart takes a drop at the last reported position. The answer arrives a
// moment later, so it counts from the next movement on.
static gboolean drop_welcome = TRUE;
static gboolean dragging = FALSE;

static void drag_over_answered(GObject* channel, GAsyncResult* result, gpointer) {
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(channel), result, nullptr);
  FlValue* value =
      response == nullptr ? nullptr : fl_method_response_get_result(response, nullptr);
  drop_welcome = value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
                 fl_value_get_bool(value);
}

static gboolean drag_motion_cb(GtkWidget*, GdkDragContext* context, gint x, gint y,
                               guint time, gpointer channel) {
  GList* targets = gdk_drag_context_list_targets(context);
  g_autofree gchar* name = nullptr;
  if (g_list_find(targets, uri_list()) == nullptr &&
      picture_target(targets, &name) == GDK_NONE) {
    return FALSE;
  }
  if (!dragging) {
    dragging = TRUE;
    drop_welcome = TRUE;
  }
  // Always a copy: the original stays where it is.
  gdk_drag_status(context, drop_welcome ? GDK_ACTION_COPY : (GdkDragAction)0, time);
  g_autoptr(FlValue) args = fl_value_new_list();
  fl_value_append_take(args, fl_value_new_float(x));
  fl_value_append_take(args, fl_value_new_float(y));
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(channel), "dragOver", args,
                                  nullptr, drag_over_answered, nullptr);
  return TRUE;
}

// Also called right before a drop.
static void drag_leave_cb(GtkWidget*, GdkDragContext*, guint, gpointer channel) {
  dragging = FALSE;
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(channel), "dragLeave", nullptr,
                                  nullptr, nullptr, nullptr);
}

static gboolean drag_drop_cb(GtkWidget* view, GdkDragContext* context, gint, gint,
                             guint time, gpointer) {
  GList* targets = gdk_drag_context_list_targets(context);
  g_autofree gchar* name = nullptr;
  GdkAtom target = g_list_find(targets, uri_list()) != nullptr
                       ? uri_list()
                       : picture_target(targets, &name);
  if (target == GDK_NONE) return FALSE;
  gtk_drag_get_data(view, context, target, time);
  return TRUE;
}

static void drag_data_cb(GtkWidget* view, GdkDragContext* context, gint x, gint y,
                         GtkSelectionData* data, guint, guint time,
                         gpointer channel) {
  g_autofree gchar* name = nullptr;
  GdkAtom picture = picture_target(gdk_drag_context_list_targets(context), &name);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "x", fl_value_new_float(x));
  fl_value_set_string_take(args, "y", fl_value_new_float(y));

  gboolean ok = FALSE;
  if (gtk_selection_data_get_target(data) == uri_list()) {
    g_auto(GStrv) uris = gtk_selection_data_get_uris(data);
    g_autoptr(FlValue) paths = local_paths(uris);
    ok = fl_value_get_length(paths) > 0;
    if (!ok && picture != GDK_NONE) {
      // A picture from a web page: the list only holds its address.
      gtk_drag_get_data(view, context, picture, time);
      return;
    }
    fl_value_set_string(args, "files", paths);
  } else {
    ok = name != nullptr && add_picture(args, name, data);
  }
  gtk_drag_finish(context, ok, FALSE, time);
  // Without anything usable Dart says so.
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(channel), "drop", args, nullptr,
                                  nullptr, nullptr);
}

void file_drop_connect(GtkWidget* view, FlMethodChannel* channel) {
  gtk_drag_dest_set(view, (GtkDestDefaults)0, nullptr, 0, GDK_ACTION_COPY);
  g_signal_connect(view, "drag-motion", G_CALLBACK(drag_motion_cb), channel);
  g_signal_connect(view, "drag-leave", G_CALLBACK(drag_leave_cb), channel);
  g_signal_connect(view, "drag-drop", G_CALLBACK(drag_drop_cb), channel);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(drag_data_cb), channel);
}

// ---- Clipboard ----

static void clipboard_uris_cb(GtkClipboard*, gchar** uris, gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autoptr(FlValue) paths = local_paths(uris);
  fl_method_call_respond_success(call, paths, nullptr);
}

static void clipboard_picture_cb(GtkClipboard*, GtkSelectionData* data,
                                 gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autofree gchar* target = gdk_atom_name(gtk_selection_data_get_target(data));
  g_autoptr(FlValue) result = fl_value_new_map();
  for (const auto& kind : kPictures) {
    if (g_strcmp0(kind.target, target) == 0 && add_picture(result, kind.name, data)) {
      fl_method_call_respond_success(call, result, nullptr);
      return;
    }
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

static void clipboard_targets_cb(GtkClipboard* clipboard, GdkAtom* targets,
                                 gint count, gpointer user_data) {
  for (const auto& kind : kPictures) {
    GdkAtom atom = gdk_atom_intern_static_string(kind.target);
    for (gint i = 0; targets != nullptr && i < count; i++) {
      if (targets[i] != atom) continue;
      gtk_clipboard_request_contents(clipboard, atom, clipboard_picture_cb, user_data);
      return;
    }
  }
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  fl_method_call_respond_success(call, nullptr, nullptr);
}

gboolean file_drop_method_call(FlMethodCall* call) {
  const gchar* name = fl_method_call_get_name(call);
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (strcmp(name, "clipboardFiles") == 0) {
    gtk_clipboard_request_uris(clipboard, clipboard_uris_cb, g_object_ref(call));
  } else if (strcmp(name, "clipboardImage") == 0) {
    gtk_clipboard_request_targets(clipboard, clipboard_targets_cb,
                                  g_object_ref(call));
  } else {
    return FALSE;
  }
  return TRUE;
}
