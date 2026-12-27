#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <string>
#include <thread>
#include <vector>

#include "flutter_window.h"
#include "pc_log.h"
#include "serene_native.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  const std::string link = FindSereneLink(command_line_arguments);
  // "Send Serene log" in the Start menu: a small window of its own, which must
  // also open while Serene hangs (lib/ui/desktop/pc_send_log.dart).
  const bool send_log =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--send-log") != command_line_arguments.end();
  // One Serene at a time: two would fight over the library and the sound.
  // Opened by Windows when the PC starts: beside the clock, with no window.
  const bool hidden =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--hidden") != command_line_arguments.end();
  if (!send_log && HandOverToRunningSerene(link, hidden)) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  // The newer drawing engine takes several times longer for the same picture on
  // PCs with weak graphics or none, and Windows draws the whole window each time.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, link, hidden);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(send_log ? 520 : 1280, send_log ? 380 : 800);
  if (!window.Create(send_log ? L"Send Serene log" : L"Serene Music", origin,
                     size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // Everything is saved by now (desktop_window.dart, _quit). What is left is
  // the player and the drawing engine ending, which can wait on each other for
  // ever: Serene would stay in the background and hold up its own update.
  std::thread([] {
    ::Sleep(3000);
    PcLogLine("closing took too long, ended by force");
    ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  }).detach();
  window.Destroy();
  ::CoUninitialize();
  // A normal return would wait for every library's own goodbye, with nothing
  // left to stop it: the thread above is gone by then.
  ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  return EXIT_SUCCESS;
}
