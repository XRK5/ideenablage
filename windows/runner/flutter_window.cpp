#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "mini_settings.h"

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

EncodableValue Encode(const std::vector<std::string>& files) {
  EncodableList list;
  for (const std::string& file : files) list.push_back(EncodableValue(file));
  return EncodableValue(list);
}

void Add(EncodableMap* map, Picture picture) {
  (*map)[EncodableValue("name")] = EncodableValue(std::move(picture.name));
  (*map)[EncodableValue("data")] = EncodableValue(std::move(picture.data));
}

}  // namespace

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

  if (!widget_) ConnectFileDrop();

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

void FlutterWindow::ConnectFileDrop() {
  if (FAILED(::OleInitialize(nullptr))) return;
  FileDrop::Events events;
  events.over = [this](double x, double y) {
    const Microsoft::WRL::ComPtr<FileDrop> target = file_drop_;
    if (!target) return;
    window_channel_->InvokeMethod(
        "dragOver",
        std::make_unique<EncodableValue>(
            EncodableList{EncodableValue(x), EncodableValue(y)}),
        std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
            [target](const EncodableValue* answer) {
              const bool* yes =
                  answer == nullptr ? nullptr : std::get_if<bool>(answer);
              target->SetWelcome(yes != nullptr && *yes);
            },
            nullptr, nullptr));
  };
  events.leave = [this]() {
    window_channel_->InvokeMethod("dragLeave", nullptr);
  };
  events.drop = [this](double x, double y, std::vector<std::string> files,
                       Picture picture) {
    EncodableMap map;
    map[EncodableValue("x")] = EncodableValue(x);
    map[EncodableValue("y")] = EncodableValue(y);
    map[EncodableValue("files")] = Encode(files);
    if (!picture.data.empty()) Add(&map, std::move(picture));
    window_channel_->InvokeMethod("drop",
                                  std::make_unique<EncodableValue>(map));
  };
  file_drop_.Attach(new FileDrop(
      flutter_controller_->view()->GetNativeWindow(), std::move(events)));
}

void FlutterWindow::OnDestroy() {
  if (file_drop_) {
    file_drop_->Stop();
    file_drop_ = nullptr;
    ::OleUninitialize();
  }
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
  } else if (name == "clipboardFiles" || name == "clipboardImage") {
    Microsoft::WRL::ComPtr<IDataObject> source;
    if (!file_drop_ || FAILED(::OleGetClipboard(source.GetAddressOf()))) {
      result->Success();
    } else if (name == "clipboardFiles") {
      result->Success(Encode(ReadFiles(source.Get())));
    } else {
      Picture picture = ReadPicture(source.Get());
      if (picture.data.empty()) {
        result->Success();
      } else {
        EncodableMap map;
        Add(&map, std::move(picture));
        result->Success(EncodableValue(map));
      }
    }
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
