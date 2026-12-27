#ifndef RUNNER_TASKBAR_BUTTONS_H_
#define RUNNER_TASKBAR_BUTTONS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <shobjidl.h>
#include <windows.h>
#include <wrl/client.h>

#include <memory>

// Previous, Play or Pause and Next under Serene's picture on the taskbar,
// over the 'music.serene/taskbar' channel. Also how far the downloads are.
class TaskbarButtons {
 public:
  TaskbarButtons(flutter::BinaryMessenger* messenger, HWND window);
  ~TaskbarButtons();

  // True when the message was a click on one of the buttons.
  bool HandleMessage(UINT message, WPARAM wparam);

 private:
  void Show(bool update);
  // The taskbar itself, asked for once. False when Windows has none.
  bool HaveTaskbar();
  // 0 to 1 over Serene's picture; below 0 takes the bar away.
  void ShowProgress(double progress);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  Microsoft::WRL::ComPtr<ITaskbarList3> taskbar_;
  HWND window_;
  UINT created_message_;
  double progress_ = -1;
  bool added_ = false;
  bool ready_ = false;
  bool has_song_ = false;
  bool playing_ = false;
  HICON previous_ = nullptr;
  HICON play_ = nullptr;
  HICON pause_ = nullptr;
  HICON next_ = nullptr;
};

#endif  // RUNNER_TASKBAR_BUTTONS_H_
