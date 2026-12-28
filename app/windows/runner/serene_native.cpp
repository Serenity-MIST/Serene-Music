#include "serene_native.h"

#include <flutter/standard_method_codec.h>
#include <netlistmgr.h>
#include <shlobj.h>
#include <wrl/client.h>

#include "app_icon.h"
#include "pc_facts.h"
#include "pc_log.h"

namespace {

constexpr wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kMutexName[] = L"Local\\SereneMusicSingleInstance";

std::wstring Wide(const std::string& text) {
  const int size =
      ::MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  if (size <= 1) return std::wstring();
  std::wstring out(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, out.data(), size);
  out.resize(size - 1);
  return out;
}

bool IsCharging() {
  SYSTEM_POWER_STATUS status;
  if (!::GetSystemPowerStatus(&status)) return true;
  // A desktop PC has no battery and is always on mains power.
  return status.ACLineStatus != 0;
}

bool IsMetered() {
  Microsoft::WRL::ComPtr<INetworkCostManager> costs;
  if (FAILED(::CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL,
                                IID_PPV_ARGS(&costs)))) {
    return false;
  }
  DWORD cost = NLM_CONNECTION_COST_UNKNOWN;
  if (FAILED(costs->GetCost(&cost, nullptr))) return false;
  return (cost & (NLM_CONNECTION_COST_FIXED | NLM_CONNECTION_COST_VARIABLE)) !=
         0;
}

// Windows opens what is listed here when the person signs in. The uninstaller
// takes the entry away (installer.iss).
constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunName[] = L"SereneMusic";

bool OpensWithPc() {
  return ::RegGetValueW(HKEY_CURRENT_USER, kRunKey, kRunName, RRF_RT_REG_SZ,
                        nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

bool SetOpensWithPc(bool on) {
  if (!on) {
    const LSTATUS gone =
        ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunName);
    return gone == ERROR_SUCCESS || gone == ERROR_FILE_NOT_FOUND;
  }
  wchar_t exe[2048];
  const DWORD length = ::GetModuleFileNameW(nullptr, exe, 2048);
  if (length == 0 || length >= 2048) return false;
  const std::wstring line = L"\"" + std::wstring(exe) + L"\" --hidden";
  return ::RegSetKeyValueW(
             HKEY_CURRENT_USER, kRunKey, kRunName, REG_SZ, line.c_str(),
             static_cast<DWORD>((line.size() + 1) * sizeof(wchar_t))) ==
         ERROR_SUCCESS;
}

int64_t FreeBytes() {
  PWSTR path = nullptr;
  ULARGE_INTEGER free = {};
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr,
                                       &path))) {
    ::GetDiskFreeSpaceExW(path, &free, nullptr, nullptr);
  }
  ::CoTaskMemFree(path);
  return static_cast<int64_t>(free.QuadPart);
}

}  // namespace

SereneNative::SereneNative(flutter::BinaryMessenger* messenger, HWND window,
                           std::string initial_link)
    : channel_(std::make_unique<
               flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "music.serene/device",
          &flutter::StandardMethodCodec::GetInstance())),
      initial_link_(std::move(initial_link)) {
  channel_->SetMethodCallHandler(
      [this, window](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "initialLink") {
          // Given once, so a restart of the listener does not sign in twice.
          if (initial_link_.empty()) {
            result->Success();
          } else {
            result->Success(flutter::EncodableValue(initial_link_));
            initial_link_.clear();
          }
        } else if (method == "isCharging") {
          result->Success(flutter::EncodableValue(IsCharging()));
        } else if (method == "isMetered") {
          result->Success(flutter::EncodableValue(IsMetered()));
        } else if (method == "freeBytes") {
          result->Success(flutter::EncodableValue(FreeBytes()));
        } else if (method == "pcFacts") {
          result->Success(flutter::EncodableValue(PcFacts()));
        } else if (method == "pcMemory") {
          result->Success(flutter::EncodableValue(PcMemory()));
        } else if (method == "pcSound") {
          result->Success(flutter::EncodableValue(PcSound()));
        } else if (method == "logFolder") {
          const auto* folder = std::get_if<std::string>(call.arguments());
          if (folder != nullptr) StartPcLog(Wide(*folder), window);
          result->Success();
        } else if (method == "opensWithPc") {
          result->Success(flutter::EncodableValue(OpensWithPc()));
        } else if (method == "setOpensWithPc") {
          const auto* on = std::get_if<bool>(call.arguments());
          if (on != nullptr && SetOpensWithPc(*on)) {
            result->Success();
          } else {
            result->Error("not_saved");
          }
        } else if (method == "end") {
          // Dart has saved everything by now (desktop_window.dart, _quit).
          PcLogLine("closed");
          ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
        } else if (method == "setAppIcon") {
          const auto* file = std::get_if<std::string>(call.arguments());
          if (file == nullptr) {
            result->Error("no_file");
          } else {
            result->Success(
                flutter::EncodableValue(SetAppIcon(window, Wide(*file))));
          }
        } else if (method == "releaseMemory") {
          ReleaseFreedMemory();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void SereneNative::OnLink(const std::string& link) {
  channel_->InvokeMethod("onLink",
                         std::make_unique<flutter::EncodableValue>(link));
}

std::string FindSereneLink(const std::vector<std::string>& arguments) {
  for (const auto& a : arguments) {
    if (a.rfind("serene://", 0) == 0) return a;
  }
  return std::string();
}

bool HandOverToRunningSerene(const std::string& link, bool hidden) {
  // Kept until this process ends, so a later copy finds it.
  ::CreateMutexW(nullptr, FALSE, kMutexName);
  if (::GetLastError() != ERROR_ALREADY_EXISTS) return false;
  // Opened with the PC while it already runs: nobody asked for the window.
  if (hidden) return true;

  // The first copy may still be opening its window.
  HWND window = nullptr;
  for (int i = 0; i < 50 && window == nullptr; i++) {
    window = ::FindWindowW(kWindowClass, L"Serene Music");
    if (window == nullptr) ::Sleep(100);
  }
  if (window == nullptr) return true;

  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
  if (!link.empty()) {
    COPYDATASTRUCT data = {};
    data.dwData = kSereneLinkMessage;
    data.cbData = static_cast<DWORD>(link.size());
    data.lpData = const_cast<char*>(link.data());
    ::SendMessageTimeoutW(window, WM_COPYDATA, 0,
                          reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                          5000, nullptr);
  }
  return true;
}
