#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "mini_settings.h"
#include "utils.h"

namespace {

// Window classes and single-instance names of the main app and the mini
// calendar. Each of them runs only once; both may run next to each other.
constexpr const wchar_t kMainClass[] = L"IDEENABLAGE_WINDOW";
constexpr const wchar_t kMiniClass[] = L"IDEENABLAGE_MINIKALENDER";
constexpr const wchar_t kMainMutex[] = L"Local\\de.ideenablage.ideenablage";
constexpr const wchar_t kMiniMutex[] = L"Local\\de.ideenablage.widget";

// Brings the window of an already running instance to the front.
void ActivateExisting(const wchar_t* window_class) {
  HWND existing = nullptr;
  // The other instance may still be starting: wait a moment for its window.
  for (int i = 0; i < 20 && existing == nullptr; i++) {
    existing = FindWindowW(window_class, nullptr);
    if (existing == nullptr) Sleep(100);
  }
  if (existing == nullptr) return;
  if (IsIconic(existing)) ShowWindow(existing, SW_RESTORE);
  // A pinned mini calendar is a tool window: it stays behind everything.
  if (GetWindowLongPtr(existing, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return;
  SetForegroundWindow(existing);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  const bool widget =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--widget") != command_line_arguments.end();

  // Already open? Then show that window instead of opening a second one.
  HANDLE mutex =
      ::CreateMutexW(nullptr, FALSE, widget ? kMiniMutex : kMainMutex);
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    ActivateExisting(widget ? kMiniClass : kMainClass);
    if (mutex != nullptr) ::CloseHandle(mutex);
    return EXIT_SUCCESS;
  }

  // Same ID as the notifications (lib/notifications.dart) and the start menu
  // entry of the installer, so Windows groups them as one app.
  ::SetCurrentProcessExplicitAppUserModelID(L"Ideenablage.Ideenablage");

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  Win32Window::SetWindowClassName(widget ? kMiniClass : kMainClass);

  const MiniSettings mini = widget ? LoadMiniSettings() : MiniSettings();
  FlutterWindow window(project, widget, mini.pinned);
  if (widget) {
    window.SetWindowStyle(FlutterWindow::StyleFor(mini.pinned),
                          FlutterWindow::ExStyleFor(mini.pinned));
    if (mini.pinned) window.SetShowCommand(SW_SHOWNOACTIVATE);
  }
  Win32Window::Point origin(widget ? 60 : 10, widget ? 60 : 10);
  Win32Window::Size size(widget ? 380 : 1280, widget ? 560 : 720);
  if (!window.Create(widget ? L"Ideenablage Mini-Kalender" : L"Ideenablage",
                     origin, size)) {
    return EXIT_FAILURE;
  }
  // The mini calendar opens where it was last time (physical pixels).
  if (widget && mini.has_rect) {
    ::SetWindowPos(window.GetHandle(), nullptr, mini.rect.left, mini.rect.top,
                   mini.rect.right - mini.rect.left,
                   mini.rect.bottom - mini.rect.top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (mutex != nullptr) ::CloseHandle(mutex);
  return EXIT_SUCCESS;
}
