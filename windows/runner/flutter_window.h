#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "file_drop.h"
#include "win32_window.h"

// A window that hosts a Flutter view: the main app or the mini calendar.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |widget|: this is the mini calendar, |pinned|: it starts pinned to the
  // desktop (frameless, behind all other windows, not in the taskbar).
  FlutterWindow(const flutter::DartProject& project, bool widget, bool pinned);
  virtual ~FlutterWindow();

  // Window styles for a normal and for a pinned mini calendar.
  static DWORD StyleFor(bool pinned);
  static DWORD ExStyleFor(bool pinned);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // Calls from Dart on the "ideenablage/window" channel.
  void HandleWindowCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Pins the mini calendar to the desktop or releases it, right away.
  void SetPinned(bool pinned);

  // The project to run.
  flutter::DartProject project_;

  bool widget_;
  bool pinned_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Main window only: files and pictures dragged onto it.
  void ConnectFileDrop();
  Microsoft::WRL::ComPtr<FileDrop> file_drop_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
