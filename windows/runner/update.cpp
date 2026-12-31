#include <windows.h>
#include <exdisp.h>
#include <shlobj.h>
#include <shlguid.h>
#include <shldisp.h>
#include <wrl/client.h>

#include <filesystem>
#include <string>

using Microsoft::WRL::ComPtr;

namespace {
// The desktop shell owns the interactive user's normal token, even if Hopper
// is running as administrator for TUN. Never pass elevation on to a download.
bool OpenFromDesktop(const wchar_t* file) {
  ComPtr<IShellWindows> windows;
  if (FAILED(CoCreateInstance(CLSID_ShellWindows, nullptr, CLSCTX_LOCAL_SERVER,
                              IID_PPV_ARGS(&windows)))) return false;
  VARIANT desktop{}, empty{};
  desktop.vt = VT_I4;
  desktop.lVal = CSIDL_DESKTOP;
  long hwnd = 0;
  ComPtr<IDispatch> dispatch;
  if (windows->FindWindowSW(&desktop, &empty, SWC_DESKTOP, &hwnd,
                            SWFO_NEEDDISPATCH, &dispatch) != S_OK || !dispatch)
    return false;

  ComPtr<IServiceProvider> provider;
  ComPtr<IShellBrowser> browser;
  ComPtr<IShellView> view;
  ComPtr<IDispatch> item;
  ComPtr<IShellFolderViewDual> background;
  ComPtr<IDispatch> app;
  ComPtr<IShellDispatch2> shell;
  if (FAILED(dispatch.As(&provider)) ||
      FAILED(provider->QueryService(SID_STopLevelBrowser, IID_PPV_ARGS(&browser))) ||
      FAILED(browser->QueryActiveShellView(&view)) ||
      FAILED(view->GetItemObject(SVGIO_BACKGROUND, IID_PPV_ARGS(&item))) ||
      FAILED(item.As(&background)) ||
      FAILED(background->get_Application(&app)) || !app ||
      FAILED(app.As(&shell))) return false;

  BSTR name = SysAllocString(file);
  if (!name) return false;
  const HRESULT status = shell->ShellExecute(name, empty, empty, empty, empty);
  SysFreeString(name);
  return status == S_OK;
}
}  // namespace

bool OpenHopperUpdate(const std::string& path) {
  if (path.empty() || path.find('\0') != std::string::npos) return false;
  const auto file = std::filesystem::u8path(path);
  const auto dir = file.parent_path();
  if (file.filename() != L"Hopper-Windows-x64-Setup.exe" ||
      dir.filename().native().find(L"Hopper-update-") != 0) return false;
  wchar_t temp[MAX_PATH + 1]{};
  const auto size = GetTempPathW(ARRAYSIZE(temp), temp);
  if (!size || size >= ARRAYSIZE(temp)) return false;
  std::error_code error;
  if (!std::filesystem::equivalent(dir.parent_path(), temp, error) ||
      (GetFileAttributesW(dir.c_str()) & FILE_ATTRIBUTE_REPARSE_POINT) ||
      (GetFileAttributesW(file.c_str()) &
       (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))) return false;
  if (IsUserAnAdmin()) return OpenFromDesktop(file.c_str());
  return reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open",
      file.c_str(), nullptr, dir.c_str(), SW_SHOWNORMAL)) > 32;
}
