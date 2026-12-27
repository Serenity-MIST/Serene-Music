#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include <string>

#include "serene_native.h"
#include "taskbar_buttons.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |initial_link| is the serene:// link it was opened with, or empty.
  // With |hidden| the window stays away until the app shows it.
  FlutterWindow(const flutter::DartProject& project, std::string initial_link,
                bool hidden);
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

  std::string initial_link_;
  bool hidden_;
  std::unique_ptr<SereneNative> serene_native_;
  std::unique_ptr<TaskbarButtons> taskbar_buttons_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
