#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "launcher_icon.h"
#include "tray_popup.h"

bool OpenHopperUpdate(const std::string& path);

namespace {

constexpr UINT kTray = WM_APP + 1;
constexpr UINT kQuit = WM_APP + 2;
const UINT kTaskbarCreated = RegisterWindowMessage(L"TaskbarCreated");
using Value = flutter::EncodableValue;
using Channel = flutter::MethodChannel<Value>;
using Controller = flutter::FlutterViewController;

int Scale(HWND w, int size) {
  return MulDiv(size, static_cast<int>(GetDpiForWindow(w)), 96);
}

LRESULT Border(HWND w, LPARAM param) {
  if (IsZoomed(w)) return HTCLIENT;
  RECT r;
  GetWindowRect(w, &r);
  const int edge = Scale(w, 5);
  const int x = GET_X_LPARAM(param);
  const int y = GET_Y_LPARAM(param);
  const bool left = x < r.left + edge, right = x >= r.right - edge;
  if (y < r.top + edge) return left ? HTTOPLEFT : right ? HTTOPRIGHT : HTTOP;
  if (y >= r.bottom - edge)
    return left ? HTBOTTOMLEFT : right ? HTBOTTOMRIGHT : HTBOTTOM;
  return left ? HTLEFT : right ? HTRIGHT : HTCLIENT;
}

LRESULT CALLBACK ViewProc(HWND view, UINT msg, WPARAM wp, LPARAM lp,
                          UINT_PTR, DWORD_PTR) {
  if (msg == WM_NCHITTEST && Border(GetParent(view), lp) != HTCLIENT)
    return HTTRANSPARENT;
  return DefSubclassProc(view, msg, wp, lp);
}

std::unique_ptr<Channel> WindowChannel(Controller* controller) {
  return std::make_unique<Channel>(controller->engine()->messenger(),
                                  "hopper/window",
                                  &flutter::StandardMethodCodec::GetInstance());
}

void Restore(HWND window) {
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project) : project_(project) {}
FlutterWindow::~FlutterWindow() = default;

bool FlutterWindow::TrayIcon(DWORD operation) {
  NOTIFYICONDATA data{};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = 1;
  data.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  data.uCallbackMessage = kTray;
  data.hIcon = HopperIcon(dark_icon_, Scale(data.hWnd, 16));
  wcscpy_s(data.szTip, L"Hopper");
  return Shell_NotifyIcon(operation, &data) != FALSE;
}

void FlutterWindow::ShowTray() {
  if (!ready_) {
    Restore(GetHandle());
    return;
  }
  if (!popup_) {
    popup_ = std::make_unique<TrayPopup>(*channel_, snapshot_, [this]() {
      Restore(GetHandle());
    });
    if (!popup_->Create(L"Hopper Tray", {0, 0}, {320, 420})) {
      popup_.reset();
      Restore(GetHandle());
      return;
    }
  }
  popup_->Open();
}

void FlutterWindow::ConfigureChannel() {
  channel_ = WindowChannel(flutter_controller_.get());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    auto w = GetHandle();
    const auto& method = call.method_name();
    if (method == "snapshot" && call.arguments()) {
      snapshot_ = *call.arguments();
      if (const auto* data = std::get_if<flutter::EncodableMap>(&snapshot_)) {
        const auto it = data->find(Value("darkIcon"));
        const auto* dark = it == data->end() ? nullptr : std::get_if<bool>(&it->second);
        if (dark && (!ready_ || *dark != dark_icon_)) {
          dark_icon_ = *dark;
          SendMessage(w, WM_SETICON, ICON_SMALL,
                      reinterpret_cast<LPARAM>(HopperIcon(dark_icon_, Scale(w, 16))));
          SendMessage(w, WM_SETICON, ICON_BIG,
                      reinterpret_cast<LPARAM>(HopperIcon(dark_icon_, Scale(w, 32))));
          if (tray_available_) TrayIcon(NIM_MODIFY);
          if (ready_) DesktopShortcut(dark_icon_, false);
        }
      }
      ready_ = true;
      if (popup_) popup_->Sync();
    } else if (method == "createShortcut") {
      const auto status = DesktopShortcut(dark_icon_, true);
      if (status != ShortcutResult::ok) {
        result->Error(status == ShortcutResult::conflict ? "conflict" : "shortcut");
        return;
      }
    } else if (method == "installUpdate" && call.arguments()) {
      const auto* path = std::get_if<std::string>(call.arguments());
      const bool launched = path && OpenHopperUpdate(*path);
      result->Success(Value(launched));
      if (launched) channel_->InvokeMethod("quit", nullptr);
      return;
    } else if (method == "restartElevated") {
      // Only relaunch our own binary. Windows handles consent and cancellation.
      wchar_t exe[32768];
      const DWORD n = GetModuleFileNameW(nullptr, exe, ARRAYSIZE(exe));
      const bool launched = n && n < ARRAYSIZE(exe) &&
          reinterpret_cast<INT_PTR>(ShellExecuteW(w, L"runas", exe,
              L"--elevated-restart", nullptr, SW_SHOWNORMAL)) > 32;
      result->Success(Value(launched));
      if (launched) channel_->InvokeMethod("quit", nullptr);
      return;
    } else if (method == "drag") {
      ReleaseCapture();
      PostMessage(w, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos());
    } else if (method == "minimize") {
      ShowWindow(w, SW_MINIMIZE);
    } else if (method == "maximize") {
      ShowWindow(w, IsZoomed(w) ? SW_RESTORE : SW_MAXIMIZE);
    } else if (method == "show") {
      Restore(w);
    } else if (method == "hide") {
      if (tray_available_) ShowWindow(w, SW_HIDE);
      result->Success(Value(tray_available_));
      return;
    } else if (method == "close") {
      PostMessage(w, WM_CLOSE, 0, 0);
    } else if (method == "quit") {
      PostMessage(w, kQuit, 0, 0);
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  auto w = GetHandle();
  auto rect = GetClientArea();
  MONITORINFO monitor{sizeof(monitor)};
  GetMonitorInfo(MonitorFromWindow(w, MONITOR_DEFAULTTONEAREST), &monitor);
  auto area = monitor.rcWork;
  auto width = std::min(rect.right, area.right - area.left);
  auto height = std::min(rect.bottom, area.bottom - area.top);
  SetWindowPos(w, nullptr, (area.left + area.right - width) / 2,
               (area.top + area.bottom - height) / 2, width, height,
               SWP_NOZORDER | SWP_FRAMECHANGED);
  const MARGINS margins{1, 1, 1, 1};
  DwmExtendFrameIntoClientArea(w, &margins);
  // Keep the main window on Skia. Impeller crashed in ANGLE's D3D11 path.
  project_.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  flutter_controller_ = std::make_unique<Controller>(width, height, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) return false;
  RegisterPlugins(flutter_controller_->engine());
  auto view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(view);
  SetWindowSubclass(view, ViewProc, 1, 0);
  ConfigureChannel();
  tray_available_ = TrayIcon(NIM_ADD);
  const auto& args = project_.dart_entrypoint_arguments();
  if (!tray_available_ || std::find(args.begin(), args.end(), "--tray") == args.end()) {
    flutter_controller_->engine()->SetNextFrameCallback([this]() { Show(); });
  }
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  ready_ = false;
  if (tray_available_) TrayIcon(NIM_DELETE);
  tray_available_ = false;
  popup_.reset();
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  channel_.reset();
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND w, UINT msg, WPARAM wp, LPARAM lp) noexcept {
  if (msg == kTaskbarCreated && channel_) {
    tray_available_ = TrayIcon(NIM_ADD);
    if (!tray_available_ && !IsWindowVisible(w)) Restore(w);
    return 0;
  }
  switch (msg) {
    case WM_NCCALCSIZE:
      if (wp && IsZoomed(w)) {
        MONITORINFO info{sizeof(info)};
        GetMonitorInfo(MonitorFromWindow(w, MONITOR_DEFAULTTONEAREST), &info);
        reinterpret_cast<NCCALCSIZE_PARAMS*>(lp)->rgrc[0] = info.rcWork;
      }
      return 0;
    case WM_GETMINMAXINFO:
      reinterpret_cast<MINMAXINFO*>(lp)->ptMinTrackSize = {Scale(w, 860), Scale(w, 550)};
      return 0;
    case WM_NCHITTEST:
      return Border(w, lp);
    case WM_CLOSE:
      if (ready_) {
        channel_->InvokeMethod("close", nullptr);
        return 0;
      }
      break;
    case kQuit:
      if (tray_available_) TrayIcon(NIM_DELETE);
      tray_available_ = false;
      DestroyWindow(w);
      return 0;
    case kTray:
      if (lp == WM_LBUTTONUP) Restore(w);
      if (lp == WM_RBUTTONUP) ShowTray();
      return 0;
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }
  if (flutter_controller_) {
    auto result = flutter_controller_->HandleTopLevelWindowProc(w, msg, wp, lp);
    if (result) return *result;
  }
  return Win32Window::MessageHandler(w, msg, wp, lp);
}
