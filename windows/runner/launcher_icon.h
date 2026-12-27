#ifndef RUNNER_LAUNCHER_ICON_H_
#define RUNNER_LAUNCHER_ICON_H_

#include <windows.h>

HICON HopperIcon(bool dark, int pixels);

enum class ShortcutResult { ok, conflict, failed };
ShortcutResult DesktopShortcut(bool dark, bool create);

#endif  // RUNNER_LAUNCHER_ICON_H_
