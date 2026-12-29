#include "file_drop.h"

#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <cstring>
#include <utility>

#include "utils.h"

namespace {

CLIPFORMAT Format(const wchar_t* name) {
  return static_cast<CLIPFORMAT>(::RegisterClipboardFormatW(name));
}

FORMATETC Wanted(CLIPFORMAT format, DWORD medium, LONG index = -1) {
  return FORMATETC{format, nullptr, DVASPECT_CONTENT, index, medium};
}

bool Has(IDataObject* source, CLIPFORMAT format) {
  FORMATETC wanted = Wanted(format, TYMED_HGLOBAL);
  return source->QueryGetData(&wanted) == S_OK;
}

std::vector<uint8_t> ReadBytes(IDataObject* source, CLIPFORMAT format,
                               LONG index = -1) {
  std::vector<uint8_t> bytes;
  FORMATETC wanted = Wanted(format, TYMED_HGLOBAL | TYMED_ISTREAM, index);
  STGMEDIUM medium{};
  if (FAILED(source->GetData(&wanted, &medium))) return bytes;
  if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal != nullptr) {
    const auto* data = static_cast<const uint8_t*>(::GlobalLock(medium.hGlobal));
    if (data != nullptr) {
      bytes.assign(data, data + ::GlobalSize(medium.hGlobal));
      ::GlobalUnlock(medium.hGlobal);
    }
  } else if (medium.tymed == TYMED_ISTREAM && medium.pstm != nullptr) {
    LARGE_INTEGER start{};
    medium.pstm->Seek(start, STREAM_SEEK_SET, nullptr);
    uint8_t part[16384];
    ULONG count = 0;
    while (SUCCEEDED(medium.pstm->Read(part, sizeof(part), &count)) &&
           count > 0) {
      bytes.insert(bytes.end(), part, part + count);
    }
  }
  ::ReleaseStgMedium(&medium);
  return bytes;
}

// Browsers hand over pictures from web pages as a file that only exists in
// their memory.
Picture ReadVirtualFile(IDataObject* source) {
  const std::vector<uint8_t> group =
      ReadBytes(source, Format(CFSTR_FILEDESCRIPTORW));
  if (group.size() < sizeof(FILEGROUPDESCRIPTORW)) return {};
  FILEGROUPDESCRIPTORW list;
  std::memcpy(&list, group.data(), sizeof(list));
  if (list.cItems == 0) return {};
  FILEDESCRIPTORW& file = list.fgd[0];
  file.cFileName[MAX_PATH - 1] = L'\0';
  Picture picture{Utf8FromUtf16(file.cFileName),
                  ReadBytes(source, Format(CFSTR_FILECONTENTS), 0)};
  // Memory blocks are often a little larger than the file.
  if ((file.dwFlags & FD_FILESIZE) != 0 && file.nFileSizeHigh == 0 &&
      file.nFileSizeLow < picture.data.size()) {
    picture.data.resize(file.nFileSizeLow);
  }
  if (picture.name.empty() || picture.data.empty()) return {};
  return picture;
}

// Pictures from most programs: a BMP without its file header.
Picture ReadBitmap(IDataObject* source) {
  const std::vector<uint8_t> dib = ReadBytes(source, CF_DIB);
  if (dib.size() <= sizeof(BITMAPINFOHEADER)) return {};
  BITMAPINFOHEADER info;
  std::memcpy(&info, dib.data(), sizeof(info));
  DWORD colors = info.biClrUsed;
  if (colors == 0 && info.biBitCount <= 8) colors = 1u << info.biBitCount;
  const DWORD masks = info.biSize == sizeof(BITMAPINFOHEADER) &&
                              info.biCompression == BI_BITFIELDS
                          ? 3 * sizeof(DWORD)
                          : 0;
  BITMAPFILEHEADER file{};
  file.bfType = 0x4D42;  // "BM"
  file.bfSize = static_cast<DWORD>(sizeof(file) + dib.size());
  file.bfOffBits = static_cast<DWORD>(sizeof(file) + info.biSize + masks +
                                      colors * sizeof(RGBQUAD));
  Picture picture{".bmp", std::vector<uint8_t>(sizeof(file))};
  std::memcpy(picture.data.data(), &file, sizeof(file));
  picture.data.insert(picture.data.end(), dib.begin(), dib.end());
  return picture;
}

}  // namespace

std::vector<std::string> ReadFiles(IDataObject* source) {
  std::vector<std::string> files;
  FORMATETC wanted = Wanted(CF_HDROP, TYMED_HGLOBAL);
  STGMEDIUM medium{};
  if (FAILED(source->GetData(&wanted, &medium))) return files;
  const HDROP drop = static_cast<HDROP>(medium.hGlobal);
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    std::wstring path(::DragQueryFileW(drop, i, nullptr, 0) + 1, L'\0');
    ::DragQueryFileW(drop, i, path.data(), static_cast<UINT>(path.size()));
    std::string name = Utf8FromUtf16(path.c_str());
    if (!name.empty()) files.push_back(std::move(name));
  }
  ::ReleaseStgMedium(&medium);
  return files;
}

Picture ReadPicture(IDataObject* source) {
  Picture picture = ReadVirtualFile(source);
  if (picture.data.empty()) {
    picture = {".png", ReadBytes(source, Format(L"PNG"))};
  }
  if (picture.data.empty()) picture = ReadBitmap(source);
  return picture;
}

FileDrop::FileDrop(HWND window, Events events)
    : window_(window), events_(std::move(events)) {
  ::CoCreateInstance(CLSID_DragDropHelper, nullptr, CLSCTX_INPROC_SERVER,
                     IID_PPV_ARGS(image_.GetAddressOf()));
  ::RegisterDragDrop(window_, this);
}

void FileDrop::Stop() {
  ::RevokeDragDrop(window_);
  events_ = Events();
}

HRESULT FileDrop::QueryInterface(REFIID iid, void** out) {
  if (out == nullptr) return E_POINTER;
  if (iid == IID_IUnknown || iid == IID_IDropTarget) {
    *out = static_cast<IDropTarget*>(this);
    AddRef();
    return S_OK;
  }
  *out = nullptr;
  return E_NOINTERFACE;
}

ULONG FileDrop::AddRef() { return ++references_; }

ULONG FileDrop::Release() {
  const ULONG left = --references_;
  if (left == 0) delete this;
  return left;
}

void FileDrop::ToWindow(POINTL at, double* x, double* y) const {
  POINT point{at.x, at.y};
  ::ScreenToClient(window_, &point);
  const double scale = ::GetDpiForWindow(window_) / 96.0;
  *x = point.x / scale;
  *y = point.y / scale;
}

DWORD FileDrop::Over(POINTL at, DWORD allowed) {
  if (!usable_) return DROPEFFECT_NONE;
  double x = 0, y = 0;
  ToWindow(at, &x, &y);
  if (events_.over) events_.over(x, y);
  // Always a copy: the original stays where it is.
  return welcome_ ? (allowed & DROPEFFECT_COPY) : DROPEFFECT_NONE;
}

HRESULT FileDrop::DragEnter(IDataObject* source, DWORD, POINTL at,
                            DWORD* effect) {
  usable_ = Has(source, CF_HDROP) || Has(source, Format(L"PNG")) ||
            Has(source, CF_DIB) || Has(source, Format(CFSTR_FILEDESCRIPTORW));
  welcome_ = true;
  *effect = Over(at, *effect);
  POINT point{at.x, at.y};
  if (image_) image_->DragEnter(window_, source, &point, *effect);
  return S_OK;
}

HRESULT FileDrop::DragOver(DWORD, POINTL at, DWORD* effect) {
  *effect = Over(at, *effect);
  POINT point{at.x, at.y};
  if (image_) image_->DragOver(&point, *effect);
  return S_OK;
}

HRESULT FileDrop::DragLeave() {
  if (image_) image_->DragLeave();
  if (usable_ && events_.leave) events_.leave();
  return S_OK;
}

HRESULT FileDrop::Drop(IDataObject* source, DWORD, POINTL at, DWORD* effect) {
  *effect = usable_ ? (*effect & DROPEFFECT_COPY) : DROPEFFECT_NONE;
  POINT point{at.x, at.y};
  if (image_) image_->Drop(source, &point, *effect);
  if (*effect == DROPEFFECT_NONE) {
    if (usable_ && events_.leave) events_.leave();
    return S_OK;
  }
  std::vector<std::string> files = ReadFiles(source);
  Picture picture = files.empty() ? ReadPicture(source) : Picture();
  double x = 0, y = 0;
  ToWindow(at, &x, &y);
  if (events_.drop) events_.drop(x, y, std::move(files), std::move(picture));
  return S_OK;
}
