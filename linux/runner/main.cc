#include <string.h>

#include "my_application.h"

int main(int argc, char** argv) {
  gboolean widget = FALSE;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--widget") == 0) widget = TRUE;
  }
  g_autoptr(MyApplication) app = my_application_new(widget);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
