#ifndef RUNNER_FILE_DROP_H_
#define RUNNER_FILE_DROP_H_

#include <windows.h>

#include <oleidl.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

// Files and pictures from other programs: dragged onto the window or taken from
// the clipboard. Dart side: lib/ui/file_drop.dart.

// A picture that comes without a file. If the name is only an ending, Dart adds
// the rest.
struct Picture {
  std::string name;
  std::vector<uint8_t> data;
};

// Paths of the files in |source| (UTF-8).
std::vector<std::string> ReadFiles(IDataObject* source);

// The picture in |source|, empty if there is none.
Picture ReadPicture(IDataObject* source);

// Reports what is dragged over a window. Positions are logical pixels.
class FileDrop : public IDropTarget {
 public:
  struct Events {
    std::function<void(double x, double y)> over;
    std::function<void()> leave;
    std::function<void(double x, double y, std::vector<std::string> files,
                       Picture picture)>
        drop;
  };

  FileDrop(HWND window, Events events);
  virtual ~FileDrop() = default;

  // No more reports, the window is going away.
  void Stop();

  // Whether something may be dropped at the last reported position. The answer
  // comes a moment later, so it counts from the next movement on.
  void SetWelcome(bool welcome) { welcome_ = welcome; }

  // IUnknown:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override;
  ULONG STDMETHODCALLTYPE AddRef() override;
  ULONG STDMETHODCALLTYPE Release() override;

  // IDropTarget:
  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* source, DWORD keys,
                                      POINTL at, DWORD* effect) override;
  HRESULT STDMETHODCALLTYPE DragOver(DWORD keys, POINTL at,
                                     DWORD* effect) override;
  HRESULT STDMETHODCALLTYPE DragLeave() override;
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* source, DWORD keys, POINTL at,
                                 DWORD* effect) override;

 private:
  // Reports the position and says what a drop would do there.
  DWORD Over(POINTL at, DWORD allowed);
  void ToWindow(POINTL at, double* x, double* y) const;

  std::atomic<ULONG> references_{1};
  HWND window_;
  Events events_;
  // Keeps the picture of the dragged files visible over our window.
  Microsoft::WRL::ComPtr<IDropTargetHelper> image_;
  bool usable_ = false;
  bool welcome_ = true;
};

#endif  // RUNNER_FILE_DROP_H_
