#ifndef RUNNER_SERENE_NATIVE_H_
#define RUNNER_SERENE_NATIVE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>
#include <vector>

// The Windows side of the 'music.serene/device' channel: sign-in links
// (serene://auth...), power, free space, whether the network costs data,
// and what the log says about memory.
class SereneNative {
 public:
  SereneNative(flutter::BinaryMessenger* messenger, HWND window,
               std::string initial_link);

  // A second Serene was opened with a link: hands it to the app.
  void OnLink(const std::string& link);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::string initial_link_;
};

// Marks a WM_COPYDATA message as a Serene link.
constexpr ULONG_PTR kSereneLinkMessage = 0x53455245;

// The serene:// link among the program's arguments, or an empty string.
std::string FindSereneLink(const std::vector<std::string>& arguments);

// When Serene is already open: shows its window, gives it |link| and returns
// true, so this second copy can close. |hidden|: it leaves the window alone.
bool HandOverToRunningSerene(const std::string& link, bool hidden);

#endif  // RUNNER_SERENE_NATIVE_H_
