// Hopper only modifies the temporary Wintun interface. The physical adapters,
// their DNS settings and default routes are never overwritten.
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <shlobj.h>

#include <array>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#define HOPPER_API extern "C" __declspec(dllexport)

namespace {
constexpr wchar_t kAdapter[] = L"Hopper";
using Start = int (*)(const unsigned char*, unsigned int, int);
using Quit = void (*)();

template<class T>
T Symbol(HMODULE lib, const char* name) {
  FARPROC address = GetProcAddress(lib, name);
  T result = nullptr;
  static_assert(sizeof(result) == sizeof(address));
  memcpy(&result, &address, sizeof(result));
  return result;
}

// Called by a worker isolate. The blocking hev loop runs on a dedicated thread.
std::mutex exclusive;
Start start_hev = nullptr;
Quit quit_hev = nullptr;
HANDLE worker = nullptr;
std::string config;
NET_LUID adapter{};
std::vector<MIB_IPFORWARD_ROW2> routes;

DWORD WINAPI RunTunnel(void*) {
  return static_cast<DWORD>(start_hev(
      reinterpret_cast<const unsigned char*>(config.data()),
      static_cast<unsigned int>(config.size()), -1));
}

void Stop() {
  for (auto& row : routes) DeleteIpForwardEntry2(&row);
  routes.clear();
  if (!worker) return;
  if (WaitForSingleObject(worker, 0) == WAIT_TIMEOUT) quit_hev();
  WaitForSingleObject(worker, INFINITE);
  CloseHandle(worker);
  worker = nullptr;
  config.clear();
  adapter = {};
}

bool SetAddress(SOCKADDR_INET* address, ADDRESS_FAMILY family, const char* ip) {
  address->si_family = family;
  void* dest = family == AF_INET ? static_cast<void*>(&address->Ipv4.sin_addr)
                                 : static_cast<void*>(&address->Ipv6.sin6_addr);
  return InetPtonA(family, ip, dest) == 1;
}

bool Ready(ADDRESS_FAMILY family, const char* ip) {
  MIB_UNICASTIPADDRESS_ROW row;
  InitializeUnicastIpAddressEntry(&row);
  row.InterfaceLuid = adapter;
  SetAddress(&row.Address, family, ip);
  return GetUnicastIpAddressEntry(&row) == NO_ERROR &&
         row.DadState == IpDadStatePreferred;
}

bool Route(ADDRESS_FAMILY family, const char* network) {
  MIB_IPFORWARD_ROW2 row;
  InitializeIpForwardEntry(&row);
  row.InterfaceLuid = adapter;
  SetAddress(&row.DestinationPrefix.Prefix, family, network);
  row.DestinationPrefix.PrefixLength = 1;
  row.NextHop.si_family = family;
  row.Metric = 1;
  row.Protocol = MIB_IPPROTO_NETMGMT;
  if (CreateIpForwardEntry2(&row) != NO_ERROR) return false;
  routes.push_back(row);
  return true;
}

bool SetMappedDns() {
  GUID guid{};
  if (ConvertInterfaceLuidToGuid(&adapter, &guid) != NO_ERROR) return false;
  // Dynamically loaded so the non-TUN mode works on earlier Windows 10.
  auto set_dns = Symbol<decltype(&SetInterfaceDnsSettings)>(
      GetModuleHandleW(L"iphlpapi.dll"), "SetInterfaceDnsSettings");
  if (!set_dns) return false;
  wchar_t resolver[] = L"198.18.0.2";
  DNS_INTERFACE_SETTINGS settings{};
  settings.Version = DNS_INTERFACE_SETTINGS_VERSION1;
  settings.Flags = DNS_SETTING_NAMESERVER;
  settings.NameServer = resolver;
  if (set_dns(guid, &settings) != NO_ERROR) return false;
  MIB_IPINTERFACE_ROW row;
  InitializeIpInterfaceEntry(&row);
  row.InterfaceLuid = adapter;
  row.Family = AF_INET;
  if (GetIpInterfaceEntry(&row) != NO_ERROR) return false;
  row.UseAutomaticMetric = FALSE;
  row.Metric = 1;
  row.SitePrefixLength = 0;
  return SetIpInterfaceEntry(&row) == NO_ERROR;
}

// Use both endpoints for TCP. Source ports by themselves can be reused.
DWORD Owner(bool udp, bool ipv6, const unsigned char* endpoints) {
  const ULONG family = ipv6 ? AF_INET6 : AF_INET;
  const size_t length = ipv6 ? 16 : 4;
  USHORT source_port, dest_port;
  memcpy(&source_port, endpoints + length, 2);
  memcpy(&dest_port, endpoints + 2 * length + 2, 2);
  auto target = endpoints + length + 2;
  DWORD size = 0;
  std::vector<unsigned char> bytes;
  DWORD rc = ERROR_INSUFFICIENT_BUFFER;
  for (int i = 0; i < 3 && rc == ERROR_INSUFFICIENT_BUFFER; ++i) {
    bytes.resize(size);
    rc = udp ? GetExtendedUdpTable(bytes.data(), &size, FALSE, family,
                                   UDP_TABLE_OWNER_PID, 0)
             : GetExtendedTcpTable(bytes.data(), &size, FALSE, family,
                                   TCP_TABLE_OWNER_PID_ALL, 0);
  }
  if (rc != NO_ERROR || bytes.empty()) return 0;
  if (!udp && !ipv6) {
    auto t = reinterpret_cast<MIB_TCPTABLE_OWNER_PID*>(bytes.data());
    for (DWORD i = 0; i < t->dwNumEntries; ++i) {
      const auto& r = t->table[i];
      if (r.dwLocalPort == source_port && r.dwRemotePort == dest_port &&
          memcmp(&r.dwLocalAddr, endpoints, 4) == 0 &&
          memcmp(&r.dwRemoteAddr, target, 4) == 0) return r.dwOwningPid;
    }
  } else if (!udp) {
    auto t = reinterpret_cast<MIB_TCP6TABLE_OWNER_PID*>(bytes.data());
    for (DWORD i = 0; i < t->dwNumEntries; ++i) {
      const auto& r = t->table[i];
      if (r.dwLocalPort == source_port && r.dwRemotePort == dest_port &&
          memcmp(r.ucLocalAddr, endpoints, 16) == 0 &&
          memcmp(r.ucRemoteAddr, target, 16) == 0) return r.dwOwningPid;
    }
  } else if (!ipv6) {
    auto t = reinterpret_cast<MIB_UDPTABLE_OWNER_PID*>(bytes.data());
    for (DWORD i = 0; i < t->dwNumEntries; ++i) {
      const auto& r = t->table[i];
      if (r.dwLocalPort == source_port && (!r.dwLocalAddr ||
          memcmp(&r.dwLocalAddr, endpoints, 4) == 0)) return r.dwOwningPid;
    }
  } else {
    auto t = reinterpret_cast<MIB_UDP6TABLE_OWNER_PID*>(bytes.data());
    const unsigned char any[16]{};
    for (DWORD i = 0; i < t->dwNumEntries; ++i) {
      const auto& r = t->table[i];
      if (r.dwLocalPort == source_port &&
          (memcmp(r.ucLocalAddr, any, 16) == 0 ||
           memcmp(r.ucLocalAddr, endpoints, 16) == 0)) return r.dwOwningPid;
    }
  }
  return 0;
}
}  // namespace

HOPPER_API int HopperProcess(int udp, int ipv6, const unsigned char* endpoints,
                             wchar_t* output, DWORD capacity) {
  DWORD pid = Owner(udp != 0, ipv6 != 0, endpoints);
  if (!pid) return 0;
  if (pid == GetCurrentProcessId()) return -1;
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return 0;
  const BOOL found = QueryFullProcessImageNameW(process, 0, output, &capacity);
  CloseHandle(process);
  return found ? static_cast<int>(capacity) : 0;
}

HOPPER_API int HopperUplink(int ipv6, unsigned char* address) {
  // Query the routing table only. No packets are sent to these addresses.
  SOCKADDR_INET destination{}, source{};
  MIB_IPFORWARD_ROW2 route{};
  SetAddress(&destination, ipv6 ? AF_INET6 : AF_INET,
             ipv6 ? "2001:db8::1" : "192.0.2.1");
  if (GetBestRoute2(nullptr, 0, nullptr, &destination, 0, &route, &source))
    return 0;
  MIB_IPINTERFACE_ROW iface;
  InitializeIpInterfaceEntry(&iface);
  iface.Family = destination.si_family;
  iface.InterfaceLuid = route.InterfaceLuid;
  if (GetIpInterfaceEntry(&iface) != NO_ERROR || iface.WeakHostSend) return 0;
  if (ipv6) memcpy(address, &source.Ipv6.sin6_addr, 16);
  else memcpy(address, &source.Ipv4.sin_addr, 4);
  return 1;
}

HOPPER_API int HopperIsAdmin() { return IsUserAnAdmin() != FALSE; }

HOPPER_API int HopperStart(const char* config_json, int map_dns) {
  std::lock_guard<std::mutex> lock(exclusive);
  if (!HopperIsAdmin()) return 1;
  if (worker || ConvertInterfaceAliasToLuid(kAdapter, &adapter) == NO_ERROR) return 2;
  static auto library = LoadLibraryExW(L"hev-socks5-tunnel.dll", nullptr,
      LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!library) return 3;
  start_hev = Symbol<Start>(library, "hev_socks5_tunnel_main_from_str");
  quit_hev = Symbol<Quit>(library, "hev_socks5_tunnel_quit");
  if (!start_hev || !quit_hev) return 3;
  config.assign(config_json);
  worker = CreateThread(nullptr, 0, RunTunnel, nullptr, 0, nullptr);
  if (!worker) return 4;
  for (int i = 0; i < 200; ++i) {
    if (WaitForSingleObject(worker, 50) != WAIT_TIMEOUT) break;
    if (ConvertInterfaceAliasToLuid(kAdapter, &adapter) != NO_ERROR ||
        !Ready(AF_INET, "198.18.0.1") || !Ready(AF_INET6, "fd89:686f:7070::1")) continue;
    if (map_dns && !SetMappedDns()) {
      Stop();
      return 5;
    }
    // More specific routes win, leaving the user's /0 entries intact.
    if (!Route(AF_INET, "0.0.0.0") || !Route(AF_INET, "128.0.0.0") ||
        !Route(AF_INET6, "::") || !Route(AF_INET6, "8000::")) {
      Stop();
      return 6;
    }
    return 0;
  }
  Stop();
  return 4;
}

HOPPER_API int HopperAlive() {
  std::lock_guard<std::mutex> lock(exclusive);
  return worker && WaitForSingleObject(worker, 0) == WAIT_TIMEOUT;
}

HOPPER_API void HopperStop() {
  std::lock_guard<std::mutex> lock(exclusive);
  Stop();
}
