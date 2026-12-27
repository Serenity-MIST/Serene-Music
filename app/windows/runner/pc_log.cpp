#include "pc_log.h"

#include <atomic>
#include <cstdio>
#include <mutex>
#include <thread>

namespace {

constexpr LONGLONG kMaxBytes = 1024 * 1024;

std::mutex g_lock;
std::wstring g_file;
std::string g_day;
std::thread g_watch;
HANDLE g_stop = nullptr;
LPTOP_LEVEL_EXCEPTION_FILTER g_before = nullptr;

// No memory is asked for here and no lock is taken, so that it also works in
// the middle of a crash.
void Append(const wchar_t* file, const char* text, size_t length) {
  const HANDLE out =
      ::CreateFileW(file, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (out == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  ::WriteFile(out, text, static_cast<DWORD>(length), &written, nullptr);
  ::CloseHandle(out);
}

LONG WINAPI OnCrash(EXCEPTION_POINTERS* info) {
  static std::atomic<bool> told{false};
  if (!told.exchange(true) && !g_file.empty() && info != nullptr &&
      info->ExceptionRecord != nullptr) {
    const void* at = info->ExceptionRecord->ExceptionAddress;
    HMODULE module = nullptr;
    char path[MAX_PATH] = "unknown";
    ::GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                             GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                         static_cast<const char*>(at), &module);
    if (module != nullptr) ::GetModuleFileNameA(module, path, MAX_PATH);
    path[MAX_PATH - 1] = '\0';
    const char* name = path;
    for (const char* c = path; *c != '\0'; c++) {
      if (*c == '\\') name = c + 1;
    }
    SYSTEMTIME now;
    ::GetLocalTime(&now);
    char line[640];
    const int n = std::snprintf(
        line, sizeof(line),
        "%02d:%02d:%02d.%03d [day] %04d-%02d-%02d\n"
        "%02d:%02d:%02d.%03d [phone-error] crash outside Dart: code 0x%08lX in "
        "%s at +0x%llX, thread %lu\n",
        now.wHour, now.wMinute, now.wSecond, now.wMilliseconds, now.wYear,
        now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond,
        now.wMilliseconds, info->ExceptionRecord->ExceptionCode, name,
        static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(at) -
                                        reinterpret_cast<uintptr_t>(module)),
        ::GetCurrentThreadId());
    if (n > 0 && n < static_cast<int>(sizeof(line))) {
      Append(g_file.c_str(), line, static_cast<size_t>(n));
    }
  }
  return g_before != nullptr ? g_before(info) : EXCEPTION_CONTINUE_SEARCH;
}

// Asks the window for an answer every few seconds.
void Watch(HWND window) {
  ULONGLONG since = 0;
  while (::WaitForSingleObject(g_stop, 5000) == WAIT_TIMEOUT) {
    const ULONGLONG asked = ::GetTickCount64();
    DWORD_PTR answer = 0;
    if (::SendMessageTimeoutW(window, WM_NULL, 0, 0, SMTO_NORMAL, 4000,
                              &answer) != 0) {
      if (since != 0) {
        PcLogLine("the window answers again after about " +
                  std::to_string((::GetTickCount64() - since) / 1000) + " s");
      }
      since = 0;
    } else if (::GetLastError() == ERROR_TIMEOUT && since == 0) {
      since = asked;
      PcLogLine("the window has not answered for 4 s (frozen)", "phone-error");
    }
  }
}

}  // namespace

void PcLogLine(const std::string& text, const char* tag) {
  std::lock_guard<std::mutex> hold(g_lock);
  if (g_file.empty()) return;
  WIN32_FILE_ATTRIBUTE_DATA now_file = {};
  if (::GetFileAttributesExW(g_file.c_str(), GetFileExInfoStandard,
                             &now_file)) {
    LARGE_INTEGER size;
    size.HighPart = static_cast<LONG>(now_file.nFileSizeHigh);
    size.LowPart = now_file.nFileSizeLow;
    if (size.QuadPart > kMaxBytes) {
      ::MoveFileExW(g_file.c_str(), (g_file + L".1").c_str(),
                    MOVEFILE_REPLACE_EXISTING);
      g_day.clear();
    }
  }
  SYSTEMTIME now;
  ::GetLocalTime(&now);
  char time[16];
  std::snprintf(time, sizeof(time), "%02d:%02d:%02d.%03d", now.wHour,
                now.wMinute, now.wSecond, now.wMilliseconds);
  char day[16];
  std::snprintf(day, sizeof(day), "%04d-%02d-%02d", now.wYear, now.wMonth,
                now.wDay);
  std::string out;
  if (g_day != day) out = std::string(time) + " [day] " + day + "\n";
  g_day = day;
  out += std::string(time) + " [" + tag + "] " + text + "\n";
  Append(g_file.c_str(), out.c_str(), out.size());
}

void StartPcLog(const std::wstring& folder, HWND window) {
  {
    std::lock_guard<std::mutex> hold(g_lock);
    if (!g_file.empty() || folder.empty()) return;
    g_file = folder + L"\\phone-log.txt";
  }
  PcLogLine("process " + std::to_string(::GetCurrentProcessId()) + " started");
  g_before = ::SetUnhandledExceptionFilter(OnCrash);
  g_stop = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (g_stop != nullptr) g_watch = std::thread(Watch, window);
}

void StopPcLog() {
  if (!g_watch.joinable()) return;
  ::SetEvent(g_stop);
  // It may be waiting for this very thread to answer; it ends by itself then.
  g_watch.detach();
  PcLogLine("the window is closed");
}

void PcLogMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_POWERBROADCAST:
      if (wparam == PBT_APMSUSPEND) PcLogLine("the PC goes to sleep");
      if (wparam == PBT_APMRESUMEAUTOMATIC) PcLogLine("the PC woke up");
      if (wparam == PBT_APMPOWERSTATUSCHANGE) {
        SYSTEM_POWER_STATUS power = {};
        if (::GetSystemPowerStatus(&power)) {
          PcLogLine(power.ACLineStatus == 0
                        ? "on battery, " +
                              std::to_string(power.BatteryLifePercent) + "%"
                        : "on mains power");
        }
      }
      break;
    case WM_ENDSESSION:
      if (wparam) PcLogLine("Windows shuts down or signs out");
      break;
    case WM_DISPLAYCHANGE:
      PcLogLine("the screen is now " + std::to_string(LOWORD(lparam)) + " x " +
                std::to_string(HIWORD(lparam)));
      break;
    case WM_DPICHANGED:
      PcLogLine("the screen scale is now " +
                std::to_string(LOWORD(wparam) * 100 / 96) + "%");
      break;
  }
}
