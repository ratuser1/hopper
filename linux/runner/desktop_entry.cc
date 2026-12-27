#include "desktop.h"

#include <sys/stat.h>
#include <unistd.h>

namespace {
std::string binary() {
  g_autofree gchar* path = g_file_read_link("/proc/self/exe", nullptr);
  return path ? path : "";
}

std::string quote_exec(const std::string& path) {
  std::string result = "\"";
  for (char c : path) {
    if (c == '%') result += '%';
    if (c == '\\' || c == '"' || c == '$' || c == 96) result += '\\';
    result += c;
  }
  return result + "\"";
}
}  // namespace

std::string icon_path(bool dark) {
  const auto exe = binary();
  return exe.substr(0, exe.rfind('/')) + "/data/flutter_assets/assets/icons/" +
         (dark ? "launcher_dark.png" : "launcher.png");
}

EntryResult update_entry(Entry entry, bool dark, bool create, bool remove) {
  const bool autostart = entry == Entry::autostart;
  const char* desktop = g_get_user_special_dir(G_USER_DIRECTORY_DESKTOP);
  if (!autostart && (!desktop || g_str_equal(desktop, g_get_home_dir())))
    return EntryResult::failed;
  const std::string dir = autostart ? std::string(g_get_user_config_dir()) + "/autostart"
                                    : desktop;
  const auto path = dir + "/" APPLICATION_ID ".desktop";
  const auto exe = binary();
  if (exe.empty() || exe.find_first_of("\r\n") != std::string::npos)
    return EntryResult::failed;
  const char* group = G_KEY_FILE_DESKTOP_GROUP;
  const char* owner = "X-Hopper-Executable";
  g_autoptr(GKeyFile) file = g_key_file_new();
  struct stat st{};
  if (lstat(path.c_str(), &st) == 0) {
    if (!S_ISREG(st.st_mode) || st.st_uid != geteuid() ||
        !g_key_file_load_from_file(file, path.c_str(), G_KEY_FILE_NONE, nullptr))
      return EntryResult::conflict;
    g_autofree gchar* source = g_key_file_get_string(file, group, owner, nullptr);
    if (!source || (!create && exe != source)) return EntryResult::conflict;
    if (remove) return unlink(path.c_str()) == 0 ? EntryResult::ok : EntryResult::failed;
  } else if (!create || remove) {
    return EntryResult::ok;
  }
  if (g_mkdir_with_parents(dir.c_str(), 0700) != 0) return EntryResult::failed;
  const auto command = quote_exec(exe) + (autostart ? " --tray" : "");
  g_key_file_set_string(file, group, "Type", "Application");
  g_key_file_set_string(file, group, "Name", "Hopper");
  g_key_file_set_string(file, group, "Exec", command.c_str());
  g_key_file_set_string(file, group, "Icon", icon_path(dark).c_str());
  g_key_file_set_string(file, group, owner, exe.c_str());
  g_key_file_set_boolean(file, group, "Terminal", FALSE);
  if (!g_key_file_save_to_file(file, path.c_str(), nullptr) ||
      chmod(path.c_str(), autostart ? 0600 : 0700) != 0)
    return EntryResult::failed;
  return EntryResult::ok;
}
