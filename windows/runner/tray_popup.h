#ifndef RUNNER_TRAY_POPUP_H_
#define RUNNER_TRAY_POPUP_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include "win32_window.h"

namespace Gdiplus {
class PrivateFontCollection;
}

// A CPU-drawn popup keeps the tray independent of Flutter's GPU surface.
// Only the main window owns a Flutter engine.
class TrayPopup final : public Win32Window {
 public:
  TrayPopup(flutter::MethodChannel<>& owner,
            const flutter::EncodableValue& snapshot,
            std::function<void()> restore);
  ~TrayPopup() override;

  void Sync();
  void Open();

 protected:
  bool OnCreate() override;
  LRESULT MessageHandler(HWND w, UINT msg, WPARAM wp,
                         LPARAM lp) noexcept override;

 private:
  void Paint(HDC dc);
  int Count() const;
  int HitTest(LPARAM pos);
  void Activate(int item);
  void ScrollTo(int first);
  void Highlight(int item);

  flutter::MethodChannel<>& owner_;
  const flutter::EncodableValue& snapshot_;
  std::function<void()> restore_;
  ULONG_PTR gdiplus_ = 0;
  std::unique_ptr<Gdiplus::PrivateFontCollection> fonts_;
  int first_ = 0;
  int count_ = 0;
  // 0 is the switch, 1..Count() are profiles, then Open and Quit.
  int highlighted_ = -1;
  int pressed_ = -1;
  int wheel_ = 0;
};

#endif  // RUNNER_TRAY_POPUP_H_
