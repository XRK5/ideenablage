#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "mini_settings.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool widget,
                             bool pinned)
    : project_(project), widget_(widget), pinned_(widget && pinned) {}

FlutterWindow::~FlutterWindow() {}

// static
DWORD FlutterWindow::StyleFor(bool pinned) {
  // Pinned: no visible frame. WS_THICKFRAME stays, so the resize grip of the
  // mini calendar still works (the frame itself is hidden in WM_NCCALCSIZE).
  return pinned ? (WS_POPUP | WS_THICKFRAME) : WS_OVERLAPPEDWINDOW;
}

// static
DWORD FlutterWindow::ExStyleFor(bool pinned) {
  // Tool window: not in the taskbar and not in Alt+Tab.
  return pinned ? WS_EX_TOOLWINDOW : 0;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "ideenablage/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleWindowCall(call, std::move(result));
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    if (pinned_) {
      SetWindowPos(GetHandle(), HWND_BOTTOM, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    } else {
      SetForegroundWindow(GetHandle());
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::HandleWindowCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& name = call.method_name();
  const auto* on = std::get_if<bool>(call.arguments());
  HWND hwnd = GetHandle();

  if (name == "startMove" || name == "startResize") {
    // Dragging the header moves the window, the grip in the corner resizes it.
    // Answer first: Windows runs its own loop while the mouse is held down.
    result->Success();
    if (hwnd == nullptr) return;
    POINT pt;
    GetCursorPos(&pt);
    ReleaseCapture();
    PostMessage(hwnd, WM_NCLBUTTONDOWN,
                name == "startMove" ? HTCAPTION : HTBOTTOMRIGHT,
                MAKELPARAM(pt.x, pt.y));
  } else if (name == "isPinned") {
    result->Success(flutter::EncodableValue(pinned_));
  } else if (name == "setPinned" && on != nullptr) {
    SetPinned(*on);
    result->Success();
  } else if (name == "getAutostart") {
    result->Success(flutter::EncodableValue(GetAutostart()));
  } else if (name == "setAutostart" && on != nullptr) {
    result->Success(flutter::EncodableValue(SetAutostart(*on)));
  } else if (name == "allowForeground") {
    // The app we start next (main app or mini calendar) may come to the front.
    AllowSetForegroundWindow(ASFW_ANY);
    result->Success();
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::SetPinned(bool pinned) {
  HWND hwnd = GetHandle();
  if (!widget_ || hwnd == nullptr || pinned == pinned_) return;
  pinned_ = pinned;
  SaveMiniPinned(pinned);
  // Hide while changing the styles, so the taskbar notices the change.
  ShowWindow(hwnd, SW_HIDE);
  SetWindowLongPtr(hwnd, GWL_STYLE, StyleFor(pinned));
  SetWindowLongPtr(hwnd, GWL_EXSTYLE, ExStyleFor(pinned));
  SetWindowPos(hwnd, pinned ? HWND_BOTTOM : HWND_TOP, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED | SWP_NOACTIVATE);
  ShowWindow(hwnd, pinned ? SW_SHOWNOACTIVATE : SW_SHOW);
  if (!pinned) SetForegroundWindow(hwnd);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (widget_) {
    switch (message) {
      case WM_NCCALCSIZE:
        // Pinned: the whole window is content, no visible frame.
        if (pinned_ && wparam == TRUE) return 0;
        break;
      case WM_WINDOWPOSCHANGING:
        // Pinned: always stay behind all other windows, also when clicked.
        if (pinned_) {
          auto* pos = reinterpret_cast<WINDOWPOS*>(lparam);
          if (!(pos->flags & SWP_NOZORDER)) pos->hwndInsertAfter = HWND_BOTTOM;
        }
        break;
      case WM_EXITSIZEMOVE: {
        // Moved or resized: remember the place for the next start.
        RECT rect;
        if (GetWindowRect(hwnd, &rect)) SaveMiniRect(rect);
        break;
      }
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
