#include "taskbar_buttons.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <vector>

namespace {

constexpr UINT kPrevious = 1;
constexpr UINT kPlayPause = 2;
constexpr UINT kNext = 3;

// Whether the point (x, y), both 0 to 1, is inside the drawing.
using Shape = bool (*)(double x, double y);

bool Triangle(double x, double y, double left, double right) {
  if (x < left || x > right) return false;
  const double half = 0.36 * (right - x) / (right - left);
  return y > 0.5 - half && y < 0.5 + half;
}

bool Play(double x, double y) { return Triangle(x, y, 0.24, 0.84); }

bool Pause(double x, double y) {
  return y > 0.16 && y < 0.84 &&
         ((x > 0.24 && x < 0.42) || (x > 0.58 && x < 0.76));
}

bool Next(double x, double y) {
  return Triangle(x, y, 0.18, 0.7) ||
         (x > 0.72 && x < 0.82 && y > 0.14 && y < 0.86);
}

bool Previous(double x, double y) { return Next(1 - x, y); }

// A white drawing on nothing, with smooth edges.
HICON Draw(Shape shape) {
  const int size = ::GetSystemMetrics(SM_CXSMICON);
  BITMAPV5HEADER header = {};
  header.bV5Size = sizeof(header);
  header.bV5Width = size;
  header.bV5Height = -size;
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5RedMask = 0x00FF0000;
  header.bV5GreenMask = 0x0000FF00;
  header.bV5BlueMask = 0x000000FF;
  header.bV5AlphaMask = 0xFF000000;

  void* bits = nullptr;
  HDC screen = ::GetDC(nullptr);
  HBITMAP colour =
      ::CreateDIBSection(screen, reinterpret_cast<BITMAPINFO*>(&header),
                         DIB_RGB_COLORS, &bits, nullptr, 0);
  ::ReleaseDC(nullptr, screen);
  if (colour == nullptr) return nullptr;

  constexpr int kSteps = 4;
  auto* pixels = static_cast<uint32_t*>(bits);
  for (int y = 0; y < size; y++) {
    for (int x = 0; x < size; x++) {
      int inside = 0;
      for (int i = 0; i < kSteps * kSteps; i++) {
        const double px = (x + (i % kSteps + 0.5) / kSteps) / size;
        const double py = (y + (i / kSteps + 0.5) / kSteps) / size;
        if (shape(px, py)) inside++;
      }
      const uint32_t alpha =
          static_cast<uint32_t>(inside * 255 / (kSteps * kSteps));
      pixels[y * size + x] = (alpha << 24) | 0x00FFFFFF;
    }
  }

  // The colours carry their own alpha, so the mask is empty.
  const std::vector<BYTE> empty(
      static_cast<size_t>((size + 15) / 16 * 2 * size));
  HBITMAP mask = ::CreateBitmap(size, size, 1, 1, empty.data());
  ICONINFO info = {};
  info.fIcon = TRUE;
  info.hbmColor = colour;
  info.hbmMask = mask;
  HICON icon = ::CreateIconIndirect(&info);
  ::DeleteObject(colour);
  ::DeleteObject(mask);
  return icon;
}

bool Flag(const flutter::EncodableMap& map, const char* name) {
  const auto it = map.find(flutter::EncodableValue(name));
  if (it == map.end()) return false;
  const auto* value = std::get_if<bool>(&it->second);
  return value != nullptr && *value;
}

}  // namespace

TaskbarButtons::TaskbarButtons(flutter::BinaryMessenger* messenger, HWND window)
    : channel_(
          std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
              messenger, "music.serene/taskbar",
              &flutter::StandardMethodCodec::GetInstance())),
      window_(window),
      created_message_(::RegisterWindowMessageW(L"TaskbarButtonCreated")),
      previous_(Draw(Previous)),
      play_(Draw(Play)),
      pause_(Draw(Pause)),
      next_(Draw(Next)) {
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "progress") {
          const auto* progress = std::get_if<double>(call.arguments());
          if (progress != nullptr) ShowProgress(*progress);
          result->Success();
          return;
        }
        const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() != "set" || map == nullptr) {
          result->NotImplemented();
          return;
        }
        has_song_ = Flag(*map, "song");
        playing_ = Flag(*map, "playing");
        Show(added_);
        result->Success();
      });
}

TaskbarButtons::~TaskbarButtons() {
  for (HICON icon : {previous_, play_, pause_, next_}) {
    if (icon != nullptr) ::DestroyIcon(icon);
  }
}

bool TaskbarButtons::HaveTaskbar() {
  if (taskbar_) return true;
  if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&taskbar_))) ||
      FAILED(taskbar_->HrInit())) {
    taskbar_.Reset();
    return false;
  }
  return true;
}

void TaskbarButtons::ShowProgress(double progress) {
  progress_ = progress;
  // The button on the taskbar has to be there first.
  if (!ready_ || !HaveTaskbar()) return;
  if (progress < 0) {
    taskbar_->SetProgressState(window_, TBPF_NOPROGRESS);
    return;
  }
  taskbar_->SetProgressState(window_, TBPF_NORMAL);
  taskbar_->SetProgressValue(window_, static_cast<ULONGLONG>(progress * 100),
                             100);
}

void TaskbarButtons::Show(bool update) {
  // The button on the taskbar has to be there first, and the buttons can be
  // added to it only once.
  if (!ready_ || (!update && !has_song_)) return;
  if (!HaveTaskbar()) return;

  THUMBBUTTON buttons[3] = {};
  const HICON icons[3] = {previous_, playing_ ? pause_ : play_, next_};
  const wchar_t* names[3] = {L"Previous", playing_ ? L"Pause" : L"Play",
                             L"Next"};
  const UINT ids[3] = {kPrevious, kPlayPause, kNext};
  for (int i = 0; i < 3; i++) {
    buttons[i].dwMask =
        static_cast<THUMBBUTTONMASK>(THB_ICON | THB_TOOLTIP | THB_FLAGS);
    buttons[i].iId = ids[i];
    buttons[i].hIcon = icons[i];
    ::wcscpy_s(buttons[i].szTip, names[i]);
    buttons[i].dwFlags = has_song_ ? THBF_ENABLED : THBF_DISABLED;
  }
  const HRESULT result =
      update ? taskbar_->ThumbBarUpdateButtons(window_, 3, buttons)
             : taskbar_->ThumbBarAddButtons(window_, 3, buttons);
  if (!update) added_ = SUCCEEDED(result);
}

bool TaskbarButtons::HandleMessage(UINT message, WPARAM wparam) {
  if (created_message_ != 0 && message == created_message_) {
    // Again when Explorer restarts or the window comes back from the tray.
    ready_ = true;
    added_ = false;
    Show(false);
    if (progress_ >= 0) ShowProgress(progress_);
    return false;
  }
  if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED) {
    const char* what = nullptr;
    switch (LOWORD(wparam)) {
      case kPrevious:
        what = "previous";
        break;
      case kPlayPause:
        what = "playPause";
        break;
      case kNext:
        what = "next";
        break;
    }
    if (what == nullptr) return false;
    channel_->InvokeMethod(what, nullptr);
    return true;
  }
  return false;
}
