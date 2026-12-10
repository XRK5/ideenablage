#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication,
                     my_application,
                     MY,
                     APPLICATION,
                     GtkApplication)

/**
 * my_application_new:
 *
 * Creates a new Flutter-based application.
 * @widget: TRUE for the small desktop calendar ("--widget"), which gets its
 * own window class so that KDE window rules can pin it to the desktop.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new(gboolean widget);

#endif  // FLUTTER_MY_APPLICATION_H_
