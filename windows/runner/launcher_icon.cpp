#include "launcher_icon.h"

#include <shlobj.h>
#include <wrl/client.h>

#include <filesystem>

#include "resource.h"

namespace {
int IconId(bool dark) { return dark ? IDI_APP_ICON_DARK : IDI_APP_ICON; }
constexpr auto kDescription = L"Hopper — прокси-клиент";
}  // namespace

HICON HopperIcon(bool dark, int pixels) {
  return static_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr),
      MAKEINTRESOURCEW(IconId(dark)), IMAGE_ICON, pixels, pixels, LR_SHARED));
}

ShortcutResult DesktopShortcut(bool dark, bool create) {
  using Microsoft::WRL::ComPtr;
  PWSTR desktop = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Desktop, 0, nullptr, &desktop)))
    return ShortcutResult::failed;
  const auto path = std::filesystem::path(desktop) / L"Hopper.lnk";
  CoTaskMemFree(desktop);
  const DWORD attributes = GetFileAttributesW(path.c_str());
  const bool exists = attributes != INVALID_FILE_ATTRIBUTES;
  if (!exists && GetLastError() != ERROR_FILE_NOT_FOUND)
    return ShortcutResult::failed;
  if (!exists && !create) return ShortcutResult::ok;
  if (exists && (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)))
    return ShortcutResult::conflict;

  wchar_t exe[MAX_PATH];
  const DWORD length = GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (!length || length >= MAX_PATH) return ShortcutResult::failed;
  ComPtr<IShellLinkW> link;
  ComPtr<IPersistFile> file;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&link))) || FAILED(link.As(&file)))
    return ShortcutResult::failed;

  // Never claim a user-created shortcut. Only an explicit click may point a
  // shortcut created by a previous Hopper installation at the new executable.
  if (exists) {
    wchar_t description[MAX_PATH]{}, target[MAX_PATH]{};
    if (FAILED(file->Load(path.c_str(), STGM_READ)) ||
        FAILED(link->GetDescription(description, MAX_PATH)) ||
        wcscmp(description, kDescription) != 0 ||
        FAILED(link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH)))
      return ShortcutResult::conflict;
    if (!create && _wcsicmp(target, exe) != 0) return ShortcutResult::conflict;
  }

  const auto folder = std::filesystem::path(exe).parent_path();
  if (FAILED(link->SetPath(exe)) ||
      FAILED(link->SetWorkingDirectory(folder.c_str())) ||
      FAILED(link->SetDescription(kDescription)) ||
      FAILED(link->SetIconLocation(exe, -IconId(dark))) ||
      FAILED(file->Save(path.c_str(), TRUE)))
    return ShortcutResult::failed;
  SHChangeNotify(exists ? SHCNE_UPDATEITEM : SHCNE_CREATE, SHCNF_PATHW,
                 path.c_str(), nullptr);
  return ShortcutResult::ok;
}
