#include "app_icon.h"

#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <vector>

#include "resource.h"

namespace {

using Microsoft::WRL::ComPtr;

HICON Load(const std::wstring& ico, int size) {
  if (ico.empty()) {
    return static_cast<HICON>(::LoadImageW(::GetModuleHandleW(nullptr),
                                           MAKEINTRESOURCEW(IDI_APP_ICON),
                                           IMAGE_ICON, size, size, 0));
  }
  return static_cast<HICON>(::LoadImageW(nullptr, ico.c_str(), IMAGE_ICON, size,
                                         size, LR_LOADFROMFILE));
}

std::vector<std::wstring> ShortcutFolders() {
  std::vector<std::wstring> folders;
  const auto add = [&folders](REFKNOWNFOLDERID id, const wchar_t* below) {
    PWSTR path = nullptr;
    if (SUCCEEDED(::SHGetKnownFolderPath(id, 0, nullptr, &path))) {
      folders.push_back(std::wstring(path) + below);
    }
    ::CoTaskMemFree(path);
  };
  add(FOLDERID_Programs, L"");
  add(FOLDERID_Desktop, L"");
  add(FOLDERID_RoamingAppData,
      L"\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\TaskBar");
  return folders;
}

// True when the shortcut opens this Serene and now shows another picture.
bool Change(const std::wstring& file, const std::wstring& exe,
            const std::wstring& ico) {
  ComPtr<IShellLinkW> link;
  ComPtr<IPersistFile> saved;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&link))) ||
      FAILED(link.As(&saved)) ||
      FAILED(saved->Load(file.c_str(), STGM_READWRITE))) {
    return false;
  }
  wchar_t target[MAX_PATH] = L"";
  wchar_t arguments[256] = L"";
  link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH);
  link->GetArguments(arguments, 256);
  // "Send Serene log" opens the same program and keeps its picture.
  if (::_wcsicmp(target, exe.c_str()) != 0 || arguments[0] != L'\0') {
    return false;
  }
  wchar_t had[MAX_PATH] = L"";
  int index = 0;
  link->GetIconLocation(had, MAX_PATH, &index);
  const bool own_now = had[0] == L'\0' || ::_wcsicmp(had, exe.c_str()) == 0;
  if (ico.empty() ? own_now : ::_wcsicmp(had, ico.c_str()) == 0) return false;
  if (FAILED(link->SetIconLocation(ico.empty() ? exe.c_str() : ico.c_str(),
                                   0)) ||
      FAILED(saved->Save(file.c_str(), TRUE))) {
    return false;
  }
  ::SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW, file.c_str(), nullptr);
  return true;
}

}  // namespace

int SetAppIcon(HWND window, const std::wstring& ico) {
  HICON big = Load(ico, ::GetSystemMetrics(SM_CXICON));
  HICON small_one = Load(ico, ::GetSystemMetrics(SM_CXSMICON));
  if (big == nullptr || small_one == nullptr) {
    if (big != nullptr) ::DestroyIcon(big);
    if (small_one != nullptr) ::DestroyIcon(small_one);
    return -1;
  }
  // Kept for as long as the window shows them.
  static HICON shown_big = nullptr;
  static HICON shown_small = nullptr;
  ::SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(big));
  ::SendMessageW(window, WM_SETICON, ICON_SMALL,
                 reinterpret_cast<LPARAM>(small_one));
  if (shown_big != nullptr) ::DestroyIcon(shown_big);
  if (shown_small != nullptr) ::DestroyIcon(shown_small);
  shown_big = big;
  shown_small = small_one;

  wchar_t exe[MAX_PATH] = L"";
  const DWORD length = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return 0;
  int changed = 0;
  for (const std::wstring& folder : ShortcutFolders()) {
    WIN32_FIND_DATAW found;
    HANDLE search = ::FindFirstFileW((folder + L"\\*.lnk").c_str(), &found);
    if (search == INVALID_HANDLE_VALUE) continue;
    do {
      if (Change(folder + L"\\" + found.cFileName, exe, ico)) changed++;
    } while (::FindNextFileW(search, &found));
    ::FindClose(search);
  }
  return changed;
}
