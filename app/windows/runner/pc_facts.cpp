#include "pc_facts.h"

#include <windows.h>

#include <audioclient.h>
#include <dxgi1_4.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <psapi.h>
#include <tlhelp32.h>
#include <wrl/client.h>

#include <string>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

void Put(EncodableMap& map, const char* name, uint64_t value) {
  map[EncodableValue(name)] = EncodableValue(static_cast<int64_t>(value));
}

std::string Utf8(const wchar_t* text) {
  const int size =
      ::WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return std::string();
  std::string out(size, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), size, nullptr,
                        nullptr);
  out.resize(size - 1);
  return out;
}

// A text Windows keeps about the PC itself.
std::string HardwareText(const wchar_t* key, const wchar_t* name) {
  wchar_t text[256] = {};
  DWORD size = sizeof(text);
  if (::RegGetValueW(HKEY_LOCAL_MACHINE, key, name, RRF_RT_REG_SZ, nullptr,
                     text, &size) != ERROR_SUCCESS) {
    return std::string();
  }
  return Utf8(text);
}

const std::vector<ComPtr<IDXGIAdapter1>>& Adapters() {
  static const std::vector<ComPtr<IDXGIAdapter1>> adapters = [] {
    std::vector<ComPtr<IDXGIAdapter1>> found;
    ComPtr<IDXGIFactory1> factory;
    if (FAILED(::CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return found;
    ComPtr<IDXGIAdapter1> adapter;
    for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(
             i, adapter.ReleaseAndGetAddressOf()));
         ++i) {
      found.push_back(adapter);
    }
    return found;
  }();
  return adapters;
}

uint64_t FileTimeValue(const FILETIME& time) {
  return (static_cast<uint64_t>(time.dwHighDateTime) << 32) |
         time.dwLowDateTime;
}

uint64_t ThreadCount() {
  const HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return 0;
  uint64_t count = 0;
  PROCESSENTRY32W entry = {};
  entry.dwSize = sizeof(entry);
  const DWORD self = ::GetCurrentProcessId();
  for (BOOL more = ::Process32FirstW(snapshot, &entry); more;
       more = ::Process32NextW(snapshot, &entry)) {
    if (entry.th32ProcessID == self) {
      count = entry.cntThreads;
      break;
    }
  }
  ::CloseHandle(snapshot);
  return count;
}

std::vector<HANDLE> Heaps() {
  std::vector<HANDLE> heaps(256);
  const DWORD count =
      ::GetProcessHeaps(static_cast<DWORD>(heaps.size()), heaps.data());
  heaps.resize(count <= heaps.size() ? count : 0);
  return heaps;
}

}  // namespace

EncodableMap PcFacts() {
  EncodableMap map;
  MEMORYSTATUSEX status = {};
  status.dwLength = sizeof(status);
  if (::GlobalMemoryStatusEx(&status)) {
    Put(map, "ram", status.ullTotalPhys);
    Put(map, "ramFree", status.ullAvailPhys);
  }
  constexpr wchar_t kBios[] = L"HARDWARE\\DESCRIPTION\\System\\BIOS";
  map[EncodableValue("maker")] =
      EncodableValue(HardwareText(kBios, L"SystemManufacturer"));
  map[EncodableValue("model")] =
      EncodableValue(HardwareText(kBios, L"SystemProductName"));
  map[EncodableValue("processor")] = EncodableValue(HardwareText(
      L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0",
      L"ProcessorNameString"));
  EncodableList cards;
  for (const auto& adapter : Adapters()) {
    DXGI_ADAPTER_DESC1 desc = {};
    if (FAILED(adapter->GetDesc1(&desc))) continue;
    EncodableMap card;
    card[EncodableValue("name")] = EncodableValue(Utf8(desc.Description));
    card[EncodableValue("software")] =
        EncodableValue((desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) != 0);
    Put(card, "own", desc.DedicatedVideoMemory);
    cards.push_back(EncodableValue(card));
  }
  map[EncodableValue("graphics")] = EncodableValue(cards);
  return map;
}

EncodableMap PcSound() {
  EncodableMap map;
  ComPtr<IMMDeviceEnumerator> devices;
  ComPtr<IMMDevice> device;
  if (FAILED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&devices))) ||
      FAILED(devices->GetDefaultAudioEndpoint(eRender, eMultimedia,
                                              &device))) {
    return map;
  }
  // PKEY_Device_FriendlyName, which needs an extra library by its own name.
  constexpr PROPERTYKEY kName = {
      {0xa45c254e, 0xdf1c, 0x4efd,
       {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}},
      14};
  ComPtr<IPropertyStore> store;
  if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store))) {
    PROPVARIANT name = {};
    if (SUCCEEDED(store->GetValue(kName, &name))) {
      if (name.vt == VT_LPWSTR && name.pwszVal != nullptr) {
        map[EncodableValue("name")] = EncodableValue(Utf8(name.pwszVal));
      }
      ::PropVariantClear(&name);
    }
  }
  ComPtr<IAudioEndpointVolume> volume;
  if (SUCCEEDED(device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL,
                                 nullptr, &volume))) {
    float level = 0;
    BOOL muted = FALSE;
    if (SUCCEEDED(volume->GetMasterVolumeLevelScalar(&level))) {
      Put(map, "volume", static_cast<uint64_t>(level * 100 + 0.5f));
    }
    if (SUCCEEDED(volume->GetMute(&muted))) {
      map[EncodableValue("muted")] = EncodableValue(muted != FALSE);
    }
  }
  ComPtr<IAudioClient> client;
  WAVEFORMATEX* format = nullptr;
  if (SUCCEEDED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                 &client)) &&
      SUCCEEDED(client->GetMixFormat(&format)) && format != nullptr) {
    Put(map, "hz", format->nSamplesPerSec);
    Put(map, "channels", format->nChannels);
    ::CoTaskMemFree(format);
  }
  return map;
}

EncodableMap PcMemory() {
  EncodableMap map;
  const HANDLE self = ::GetCurrentProcess();
  PROCESS_MEMORY_COUNTERS_EX counters = {};
  counters.cb = sizeof(counters);
  if (::GetProcessMemoryInfo(
          self, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&counters),
          sizeof(counters))) {
    Put(map, "inRam", counters.WorkingSetSize);
    Put(map, "peak", counters.PeakWorkingSetSize);
    Put(map, "own", counters.PrivateUsage);
  }

  // The part the player, the core and Windows' own pieces asked for: what they
  // use, and what is kept although nothing uses it any more.
  uint64_t used = 0;
  uint64_t held = 0;
  for (const HANDLE heap : Heaps()) {
    HEAP_SUMMARY summary = {};
    summary.cb = sizeof(summary);
    if (!::HeapSummary(heap, 0, &summary)) continue;
    used += summary.cbAllocated;
    held += summary.cbCommitted;
  }
  Put(map, "heapUsed", used);
  Put(map, "heapHeld", held);

  uint64_t card = 0;
  uint64_t shared = 0;
  for (const auto& adapter : Adapters()) {
    ComPtr<IDXGIAdapter3> adapter3;
    if (FAILED(adapter.As(&adapter3))) continue;
    DXGI_QUERY_VIDEO_MEMORY_INFO info = {};
    if (SUCCEEDED(adapter3->QueryVideoMemoryInfo(
            0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info))) {
      card += info.CurrentUsage;
    }
    if (SUCCEEDED(adapter3->QueryVideoMemoryInfo(
            0, DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL, &info))) {
      shared += info.CurrentUsage;
    }
  }
  Put(map, "graphics", card);
  Put(map, "graphicsShared", shared);

  DWORD handles = 0;
  if (::GetProcessHandleCount(self, &handles)) Put(map, "handles", handles);
  Put(map, "drawing", ::GetGuiResources(self, GR_GDIOBJECTS));
  Put(map, "threads", ThreadCount());
  FILETIME created, ended, kernel, user;
  if (::GetProcessTimes(self, &created, &ended, &kernel, &user)) {
    // In milliseconds, all processors together.
    Put(map, "cpuMs", (FileTimeValue(kernel) + FileTimeValue(user)) / 10000);
  }
  MEMORYSTATUSEX status = {};
  status.dwLength = sizeof(status);
  if (::GlobalMemoryStatusEx(&status)) {
    Put(map, "ramFree", status.ullAvailPhys);
  }
  return map;
}

void ReleaseFreedMemory() {
  HEAP_OPTIMIZE_RESOURCES_INFORMATION info = {};
  info.Version = HEAP_OPTIMIZE_RESOURCES_CURRENT_VERSION;
  ::HeapSetInformation(nullptr, HeapOptimizeResources, &info, sizeof(info));
  for (const HANDLE heap : Heaps()) ::HeapCompact(heap, 0);
}
