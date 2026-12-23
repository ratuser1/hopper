#include "tray_popup.h"

#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>
#include <filesystem>
#include <utility>

// Older Windows SDK versions use min/max unqualified in GDI+ headers.
using std::max;
using std::min;
#include <gdiplus.h>

namespace {
using namespace Gdiplus;
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;

constexpr int kWidth = 320, kHeight = 420;
constexpr int kListTop = 105, kRowHeight = 49, kRows = 4;
constexpr int kActions = 315, kActionHeight = 44;

// The wire format is defined by DesktopWindow.traySnapshot.
const Value& Field(const Map& data, const char* key) {
  static const Value empty;
  const auto it = data.find(Value(key));
  return it == data.end() ? empty : it->second;
}

const List& Proxies(const Value& snapshot) {
  static const List empty;
  const auto* data = std::get_if<Map>(&snapshot);
  if (!data) return empty;
  const auto* rows = std::get_if<List>(&Field(*data, "proxies"));
  return rows ? *rows : empty;
}

bool Flag(const Map& data, const char* name) {
  const auto* flag = std::get_if<bool>(&Field(data, name));
  return flag && *flag;
}

std::wstring Text(const Map& data, const char* name) {
  const auto* text = std::get_if<std::string>(&Field(data, name));
  if (!text || text->empty()) return {};
  const int length =
      MultiByteToWideChar(CP_UTF8, 0, text->c_str(), -1, nullptr, 0);
  if (!length) return {};
  std::wstring result(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text->c_str(), -1, result.data(), length);
  result.pop_back();
  return result;
}

void RoundRectPath(GraphicsPath& path, int x, int y, int w, int h, int r) {
  const int d = r * 2;
  path.AddArc(x, y, d, d, 180, 90);
  path.AddArc(x + w - d, y, d, d, 270, 90);
  path.AddArc(x + w - d, y + h - d, d, d, 0, 90);
  path.AddArc(x, y + h - d, d, d, 90, 90);
  path.CloseFigure();
}
}  // namespace

TrayPopup::TrayPopup(flutter::MethodChannel<>& owner, const Value& snapshot,
                     std::function<void()> restore)
    : owner_(owner), snapshot_(snapshot), restore_(std::move(restore)) {}

TrayPopup::~TrayPopup() {
  Destroy();
  fonts_.reset();
  if (gdiplus_) Gdiplus::GdiplusShutdown(gdiplus_);
}

bool TrayPopup::OnCreate() {
  Gdiplus::GdiplusStartupInput input;
  if (Gdiplus::GdiplusStartup(&gdiplus_, &input, nullptr) != Gdiplus::Ok)
    return false;
  fonts_ = std::make_unique<Gdiplus::PrivateFontCollection>();
  wchar_t exe[MAX_PATH];
  const DWORD len = GetModuleFileName(nullptr, exe, MAX_PATH);
  if (len && len < MAX_PATH) {
    const auto dir = std::filesystem::path(exe).parent_path() /
                     L"data/flutter_assets/assets/google_fonts";
    fonts_->AddFontFile((dir / L"Nunito-SemiBold.ttf").c_str());
    fonts_->AddFontFile((dir / L"Nunito-ExtraBold.ttf").c_str());
  }
  HWND w = GetHandle();
  SetWindowLongPtr(w, GWL_STYLE, WS_POPUP);
  SetWindowLongPtr(w, GWL_EXSTYLE, WS_EX_TOOLWINDOW);
  return true;
}

int TrayPopup::Count() const {
  return static_cast<int>(Proxies(snapshot_).size());
}

void TrayPopup::Sync() {
  if (!IsWindowVisible(GetHandle())) return;
  // A refresh may have removed a profile under the pointer.
  if (count_ != Count()) {
    highlighted_ = pressed_ = -1;
    count_ = Count();
  }
  ScrollTo(first_);
}

void TrayPopup::Open() {
  POINT cursor{};
  GetCursorPos(&cursor);
  const auto monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{sizeof(info)};
  GetMonitorInfo(monitor, &info);
  const RECT& area = info.rcWork;
  const int dpi = static_cast<int>(FlutterDesktopGetDpiForMonitor(monitor));
  const int width = MulDiv(kWidth, dpi, 96), height = MulDiv(kHeight, dpi, 96);
  const int margin = MulDiv(8, dpi, 96);
  const int x = std::clamp(cursor.x - width / 2, area.left,
                           std::max(area.left, area.right - width - margin));
  const int y = std::clamp(cursor.y - height - margin, area.top,
                           std::max(area.top, area.bottom - height - margin));
  highlighted_ = pressed_ = -1;
  wheel_ = 0;
  const auto& rows = Proxies(snapshot_);
  const auto selected =
      std::find_if(rows.begin(), rows.end(), [](const Value& v) {
        const auto* row = std::get_if<Map>(&v);
        return row && Flag(*row, "selected");
      });
  ScrollTo(selected == rows.end()
               ? 0
               : static_cast<int>(selected - rows.begin()) - 1);
  HWND w = GetHandle();
  SetWindowPos(w, HWND_TOPMOST, x, y, width, height, SWP_FRAMECHANGED);
  const int d = MulDiv(36, dpi, 96);
  HRGN region = CreateRoundRectRgn(0, 0, width + 1, height + 1, d, d);
  if (region && !SetWindowRgn(w, region, FALSE)) DeleteObject(region);
  ShowWindow(w, SW_SHOW);
  SetForegroundWindow(w);
  SetFocus(w);
  Sync();
}

void TrayPopup::ScrollTo(int first) {
  first_ = std::clamp(first, 0, std::max(0, Count() - kRows));
  InvalidateRect(GetHandle(), nullptr, FALSE);
}

void TrayPopup::Highlight(int item) {
  if (highlighted_ == item) return;
  highlighted_ = item;
  if (item > 0 && item <= Count()) {
    if (item <= first_) ScrollTo(item - 1);
    if (item > first_ + kRows) ScrollTo(item - kRows);
  }
  InvalidateRect(GetHandle(), nullptr, FALSE);
}

int TrayPopup::HitTest(LPARAM pos) {
  const int dpi = static_cast<int>(GetDpiForWindow(GetHandle()));
  const int x = MulDiv(GET_X_LPARAM(pos), 96, dpi);
  const int y = MulDiv(GET_Y_LPARAM(pos), 96, dpi);
  if (x < 16 || x >= kWidth - 16) return -1;
  if (x >= 242 && y >= 12 && y < 68) return 0;
  if (y >= kListTop && y < kListTop + kRows * kRowHeight) {
    const int row = first_ + (y - kListTop) / kRowHeight;
    if (row < Count()) return row + 1;
  }
  if (y >= kActions && y < kActions + 2 * kActionHeight)
    return Count() + 1 + (y - kActions) / kActionHeight;
  return -1;
}

void TrayPopup::Activate(int item) {
  if (item == 0) {
    owner_.InvokeMethod("toggle", nullptr);
  } else if (item > 0 && item <= Count()) {
    const auto* row = std::get_if<Map>(&Proxies(snapshot_)[item - 1]);
    if (row)
      owner_.InvokeMethod("select", std::make_unique<Value>(Field(*row, "id")));
  } else if (item == Count() + 1 || item == Count() + 2) {
    ShowWindow(GetHandle(), SW_HIDE);
    if (item == Count() + 1) {
      restore_();
    } else {
      owner_.InvokeMethod("quit", nullptr);
    }
  }
}

LRESULT TrayPopup::MessageHandler(HWND w, UINT msg, WPARAM wp,
                                  LPARAM lp) noexcept {
  switch (msg) {
    case WM_PAINT: {
      PAINTSTRUCT paint{};
      HDC dc = BeginPaint(w, &paint);
      Paint(dc);
      EndPaint(w, &paint);
      return 0;
    }
    case WM_PRINTCLIENT:
      Paint(reinterpret_cast<HDC>(wp));
      return 0;
    case WM_ACTIVATE:
      if (LOWORD(wp) != WA_INACTIVE) break;
      [[fallthrough]];
    case WM_CLOSE:
      ShowWindow(w, SW_HIDE);
      return 0;
    case WM_MOUSEMOVE: {
      TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, w, 0};
      TrackMouseEvent(&track);
      const int item = HitTest(lp);
      Highlight(item);
      SetCursor(LoadCursor(nullptr, item < 0 ? IDC_ARROW : IDC_HAND));
      return 0;
    }
    case WM_MOUSELEAVE:
      Highlight(-1);
      return 0;
    case WM_LBUTTONDOWN:
      pressed_ = HitTest(lp);
      SetCapture(w);
      return 0;
    case WM_LBUTTONUP: {
      const int pressed = pressed_;
      ReleaseCapture();
      if (pressed >= 0 && pressed == HitTest(lp)) Activate(pressed);
      return 0;
    }
    case WM_CAPTURECHANGED:
      pressed_ = -1;
      return 0;
    case WM_MOUSEWHEEL:
      wheel_ += GET_WHEEL_DELTA_WPARAM(wp);
      Highlight(-1);
      ScrollTo(first_ - wheel_ / WHEEL_DELTA);
      wheel_ %= WHEEL_DELTA;
      return 0;
    case WM_KEYDOWN:
      if (wp == VK_ESCAPE) ShowWindow(w, SW_HIDE);
      if (wp == VK_DOWN || wp == VK_UP || wp == VK_TAB) {
        const bool backwards =
            wp == VK_UP || (wp == VK_TAB && GetKeyState(VK_SHIFT) < 0);
        const int last = Count() + 2;
        if (backwards) {
          Highlight(highlighted_ <= 0 ? last : highlighted_ - 1);
        } else {
          Highlight(highlighted_ == last ? 0 : highlighted_ + 1);
        }
      }
      if ((wp == VK_RETURN || wp == VK_SPACE) && !(lp & (1L << 30)))
        Activate(highlighted_);
      return 0;
  }
  return Win32Window::MessageHandler(w, msg, wp, lp);
}

void TrayPopup::Paint(HDC dc) {
  using namespace Gdiplus;
  const auto* data = std::get_if<Map>(&snapshot_);
  const auto bounds = GetClientArea();
  if (!data || !fonts_ || !dc || !bounds.right || !bounds.bottom) return;

  // Draw into a CPU bitmap so hover, scrolling and status updates are atomic.
  Bitmap buffer(bounds.right, bounds.bottom, PixelFormat32bppPARGB);
  Graphics g(&buffer);
  g.ScaleTransform(bounds.right / float(kWidth),
                   bounds.bottom / float(kHeight));
  g.SetSmoothingMode(SmoothingModeAntiAlias);
  g.SetTextRenderingHint(TextRenderingHintAntiAlias);

  const auto color = [&](const char* key) {
    return Color(
        static_cast<ARGB>(Field(*data, key).TryGetLongValue().value_or(0)));
  };
  const auto card = color("card"), text = color("text"), muted = color("muted");
  const auto accent = color("accent"), off = color("off"), line = color("line");
  const auto warn = color("warn"), chip = color("chip");
  const bool active = Flag(*data, "active");
  SolidBrush highlight(chip), background(color("bg"));
  Pen border(line), icon(muted, 1.8f);
  FontFamily semibold(L"Nunito SemiBold", fonts_.get());
  FontFamily extraBold(L"Nunito ExtraBold", fonts_.get());
  const auto label = [&](const std::wstring& str, REAL x, REAL y, REAL width,
                         REAL height, REAL size, Color ink, bool bold = true,
                         bool right = false, bool wrap = false) {
    const auto& face = bold ? extraBold : semibold;
    const bool available = face.IsAvailable();
    Font font(available ? &face : FontFamily::GenericSansSerif(), size,
              !available && bold ? FontStyleBold : FontStyleRegular, UnitPixel);
    SolidBrush brush(ink);
    StringFormat format;
    format.SetLineAlignment(StringAlignmentCenter);
    if (right) format.SetAlignment(StringAlignmentFar);
    if (!wrap) format.SetFormatFlags(StringFormatFlagsNoWrap);
    format.SetTrimming(StringTrimmingEllipsisCharacter);
    g.DrawString(str.c_str(), -1, &font, RectF(x, y, width, height), &format,
                 &brush);
  };

  g.Clear(card);
  GraphicsPath frame;
  RoundRectPath(frame, 0, 0, kWidth - 1, kHeight - 1, 18);
  g.DrawPath(&border, &frame);
  label(Text(*data, "title"), 16, 13, 228, 27, 18, text);
  label(Text(*data, "detail"), 16, 38, 228, 34, 13,
        Flag(*data, "error") ? warn : muted, false, false, true);
  GraphicsPath track;
  RoundRectPath(track, 249, 25, 48, 28, 14);
  SolidBrush toggle(active ? accent : off),
      knob(active ? color("onAccent") : card);
  g.FillPath(&toggle, &track);
  g.FillEllipse(&knob, active ? 272 : 252, 28, 22, 22);
  if (highlighted_ == 0) g.DrawPath(&icon, &track);

  label(L"Прокси", 20, 75, 120, 22, 13, muted);
  const int visible = std::min(kRows, Count() - first_);
  if (Count() > kRows) {
    const auto range = std::to_wstring(first_ + 1) + L"–" +
                       std::to_wstring(first_ + visible) + L" / " +
                       std::to_wstring(Count());
    label(range, 142, 75, 158, 22, 12, muted, false, true);
  }
  if (visible > 0) {
    GraphicsPath list;
    RoundRectPath(list, 17, kListTop, 286, visible * kRowHeight, 16);
    g.FillPath(&background, &list);
    g.SetClip(&list);
    for (int i = 0; i < visible; ++i) {
      const auto* row = std::get_if<Map>(&Proxies(snapshot_)[first_ + i]);
      if (!row) continue;
      const int y = kListTop + i * kRowHeight;
      const bool selected = Flag(*row, "selected");
      if (highlighted_ == first_ + i + 1)
        g.FillRectangle(&highlight, 17, y, 286, kRowHeight);
      if (i) g.DrawLine(&border, 17, y, 303, y);
      if (selected) {
        SolidBrush circle(accent);
        Pen tick(color("onAccent"), 1.8f);
        g.FillEllipse(&circle, 34, y + 16, 17, 17);
        g.DrawLine(&tick, 38, y + 24, 41, y + 27);
        g.DrawLine(&tick, 41, y + 27, 47, y + 21);
      } else {
        Pen ring(off, 2.0f);
        g.DrawEllipse(&ring, 35, y + 17, 15, 15);
      }
      const auto ping = Text(*row, "ping");
      label(Text(*row, "title"), 62, REAL(y), ping.empty() ? 224.f : 144.f,
            kRowHeight, 14, text, selected);
      label(ping, 208, REAL(y), 82, kRowHeight, 12,
            Flag(*row, "failed") ? warn : muted, true, true);
    }
    g.ResetClip();
  }

  for (int i = 0; i < 2; ++i) {
    const int y = kActions + i * kActionHeight;
    if (highlighted_ == Count() + 1 + i) {
      GraphicsPath action;
      RoundRectPath(action, 16, y, 288, kActionHeight, 12);
      g.FillPath(&highlight, &action);
    }
    label(i ? L"Выйти" : L"Открыть Hopper", 60, REAL(y), 230, kActionHeight, 14,
          text);
    if (!i) {
      g.DrawRectangle(&icon, 31, y + 16, 15, 12);
      g.DrawLine(&icon, 34, y + 19, 36, y + 19);
      g.DrawLine(&icon, 38, y + 19, 40, y + 19);
    } else {
      g.DrawLine(&icon, 31, y + 15, 31, y + 29);
      g.DrawLine(&icon, 31, y + 15, 37, y + 15);
      g.DrawLine(&icon, 31, y + 29, 37, y + 29);
      g.DrawLine(&icon, 36, y + 22, 46, y + 22);
      g.DrawLine(&icon, 42, y + 18, 46, y + 22);
      g.DrawLine(&icon, 42, y + 26, 46, y + 22);
    }
  }
  Graphics(dc).DrawImage(&buffer, 0, 0, static_cast<int>(bounds.right),
                         static_cast<int>(bounds.bottom));
}
