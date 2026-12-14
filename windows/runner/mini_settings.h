#ifndef RUNNER_MINI_SETTINGS_H_
#define RUNNER_MINI_SETTINGS_H_

#include <windows.h>

#include <string>

// Settings of the mini calendar window: position, size and whether it is
// pinned to the desktop. Kept in %APPDATA%\Ideenablage\minikalender.ini.
struct MiniSettings {
  bool has_rect = false;
  RECT rect{};
  bool pinned = false;
};

MiniSettings LoadMiniSettings();
void SaveMiniRect(const RECT& rect);
void SaveMiniPinned(bool pinned);

// Start the mini calendar when the user signs in (HKCU ...\Run).
bool GetAutostart();
bool SetAutostart(bool on);

// Full path of the running program.
std::wstring ExecutablePath();

#endif  // RUNNER_MINI_SETTINGS_H_
