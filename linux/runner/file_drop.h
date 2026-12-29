#ifndef FILE_DROP_H_
#define FILE_DROP_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Files and pictures from other programs: dragged onto the window or taken from
// the clipboard. Dart side: lib/ui/file_drop.dart.

// Reports drags over |view| on |channel|: "dragOver" [x, y] (answered with
// whether something may be dropped there), "dragLeave" and "drop"
// {x, y, files} or {x, y, name, data}.
void file_drop_connect(GtkWidget* view, FlMethodChannel* channel);

// Answers "clipboardFiles" (paths) and "clipboardImage" ({name, data} or null).
// Returns FALSE for all other calls.
gboolean file_drop_method_call(FlMethodCall* call);

#endif  // FILE_DROP_H_
