#ifndef RUNNER_APP_ICON_H_
#define RUNNER_APP_ICON_H_

#include <windows.h>

#include <string>

// Puts the picture in |ico| on the window (so on the taskbar) and on Serene's
// shortcuts: Start menu, desktop, and pinned to the taskbar. Empty: Serene's
// own. Returns how many shortcuts were changed, or -1 when |ico| is no icon.
int SetAppIcon(HWND window, const std::wstring& ico);

#endif  // RUNNER_APP_ICON_H_
