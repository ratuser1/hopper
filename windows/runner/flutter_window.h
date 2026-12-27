#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

class TrayPopup;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  using Value = flutter::EncodableValue;
  using Channel = flutter::MethodChannel<Value>;
  std::unique_ptr<Channel> channel_;
  Value snapshot_;
  std::unique_ptr<TrayPopup> popup_;
  bool tray_available_ = false;
  bool dark_icon_ = false;
  bool ready_ = false;
  void ConfigureChannel();
  void ShowTray();
  bool TrayIcon(DWORD operation);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
