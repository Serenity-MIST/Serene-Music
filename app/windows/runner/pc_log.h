#ifndef RUNNER_PC_LOG_H_
#define RUNNER_PC_LOG_H_

#include <windows.h>

#include <string>

// What only Windows' side can see, in logs/phone-log.txt like PhoneLog.kt on
// Android: crashes outside Dart, a window that stops answering, sleep and
// waking up, and Windows shutting down. Each line is on disk before the call
// returns. "Send log" puts it between the app's own lines.

// Where to write; nothing is written before this. Also starts watching for
// crashes and for |window| not answering.
void StartPcLog(const std::wstring& folder, HWND window);

void StopPcLog();

void PcLogLine(const std::string& text, const char* tag = "windows");

// Writes the window messages worth a line.
void PcLogMessage(UINT message, WPARAM wparam, LPARAM lparam);

#endif  // RUNNER_PC_LOG_H_
