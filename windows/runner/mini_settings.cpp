#include "mini_settings.h"

#include <shlobj.h>

#include <climits>

namespace {

constexpr const wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunValue[] = L"Ideenablage Mini-Kalender";
constexpr const wchar_t kSection[] = L"Fenster";

std::wstring IniPath() {
  PWSTR roaming = nullptr;
  std::wstring path;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr,
                                     &roaming))) {
    path = roaming;
  }
  CoTaskMemFree(roaming);
  if (path.empty()) return L"";
  path += L"\\Ideenablage";
  CreateDirectoryW(path.c_str(), nullptr);
  return path + L"\\minikalender.ini";
}

int ReadInt(const std::wstring& ini, const wchar_t* key, int fallback) {
  return static_cast<int>(
      GetPrivateProfileIntW(kSection, key, fallback, ini.c_str()));
}

void WriteInt(const std::wstring& ini, const wchar_t* key, int value) {
  WritePrivateProfileStringW(kSection, key, std::to_wstring(value).c_str(),
                             ini.c_str());
}

}  // namespace

MiniSettings LoadMiniSettings() {
  MiniSettings s;
  const std::wstring ini = IniPath();
  if (ini.empty()) return s;
  s.pinned = ReadInt(ini, L"Festgemacht", 0) != 0;
  const int x = ReadInt(ini, L"X", INT_MIN);
  const int y = ReadInt(ini, L"Y", INT_MIN);
  const int w = ReadInt(ini, L"Breite", 0);
  const int h = ReadInt(ini, L"Hoehe", 0);
  if (x == INT_MIN || y == INT_MIN || w < 200 || h < 200 || w > 6000 ||
      h > 6000) {
    return s;
  }
  RECT r{x, y, x + w, y + h};
  // Only use the old place if it is still on a screen (monitor unplugged?).
  if (MonitorFromRect(&r, MONITOR_DEFAULTTONULL) == nullptr) return s;
  s.rect = r;
  s.has_rect = true;
  return s;
}

void SaveMiniRect(const RECT& rect) {
  const std::wstring ini = IniPath();
  if (ini.empty()) return;
  WriteInt(ini, L"X", rect.left);
  WriteInt(ini, L"Y", rect.top);
  WriteInt(ini, L"Breite", rect.right - rect.left);
  WriteInt(ini, L"Hoehe", rect.bottom - rect.top);
}

void SaveMiniPinned(bool pinned) {
  const std::wstring ini = IniPath();
  if (ini.empty()) return;
  WriteInt(ini, L"Festgemacht", pinned ? 1 : 0);
}

std::wstring ExecutablePath() {
  wchar_t buffer[MAX_PATH * 4];
  const DWORD n = GetModuleFileNameW(nullptr, buffer, MAX_PATH * 4);
  return std::wstring(buffer, n);
}

bool GetAutostart() {
  DWORD size = 0;
  return RegGetValueW(HKEY_CURRENT_USER, kRunKey, kRunValue, RRF_RT_REG_SZ,
                      nullptr, nullptr, &size) == ERROR_SUCCESS;
}

bool SetAutostart(bool on) {
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, nullptr, 0, KEY_SET_VALUE,
                      nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  LSTATUS status;
  if (on) {
    const std::wstring command = L"\"" + ExecutablePath() + L"\" --widget";
    status = RegSetValueExW(
        key, kRunValue, 0, REG_SZ,
        reinterpret_cast<const BYTE*>(command.c_str()),
        static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  } else {
    status = RegDeleteValueW(key, kRunValue);
    if (status == ERROR_FILE_NOT_FOUND) status = ERROR_SUCCESS;
  }
  RegCloseKey(key);
  return status == ERROR_SUCCESS;
}
