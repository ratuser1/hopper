#include "desktop.h"

#include <fcntl.h>
#include <sodium.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>
#include <vector>

namespace {
constexpr char kPrefix[] = "hopper-protected-v1:";
constexpr size_t kNonce = crypto_secretbox_NONCEBYTES;
constexpr size_t kMac = crypto_secretbox_MACBYTES;

// A user-only key also works on lightweight desktops without a keyring.
struct ProfileKey {
  unsigned char data[crypto_secretbox_KEYBYTES];
  ~ProfileKey() { sodium_memzero(data, sizeof(data)); }

  bool load(bool create) {
    std::string dir = std::string(g_get_user_data_dir()) + "/" APPLICATION_ID;
    if (g_mkdir_with_parents(dir.c_str(), 0700) != 0) return false;
    const auto path = dir + "/profile.key";
    const int flags = O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK;
    int fd = open(path.c_str(), O_RDONLY | flags);
    if (fd < 0 && errno == ENOENT && create) {
      fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | flags, 0600);
      if (fd < 0) return false;
      crypto_secretbox_keygen(data);
      bool ok = write(fd, data, sizeof(data)) == sizeof(data) && fsync(fd) == 0;
      close(fd);
      if (!ok) unlink(path.c_str());
      return ok;
    }
    if (fd < 0) return false;
    struct stat s{};
    bool ok = fstat(fd, &s) == 0 && S_ISREG(s.st_mode) &&
              s.st_uid == geteuid() && !(s.st_mode & 0077) &&
              s.st_size == sizeof(data) && read(fd, data, sizeof(data)) == sizeof(data);
    close(fd);
    return ok;
  }
};

FlValue* convert(const char* text, bool seal) {
  ProfileKey key;
  if (sodium_init() < 0 || !key.load(seal)) return nullptr;
  if (seal) {
    size_t size = strlen(text);
    std::vector<unsigned char> box(kNonce + kMac + size);
    randombytes_buf(box.data(), kNonce);
    if (crypto_secretbox_easy(box.data() + kNonce,
          reinterpret_cast<const unsigned char*>(text), size, box.data(), key.data))
      return nullptr;
    g_autofree gchar* encoded = g_base64_encode(box.data(), box.size());
    return fl_value_new_string((std::string(kPrefix) + encoded).c_str());
  }
  if (!g_str_has_prefix(text, kPrefix)) return nullptr;
  gsize size = 0;
  g_autofree guchar* box = g_base64_decode(text + strlen(kPrefix), &size);
  if (size <= kNonce + kMac) return nullptr;
  std::vector<unsigned char> json(size - kNonce - kMac);
  if (crypto_secretbox_open_easy(json.data(), box + kNonce, size - kNonce,
                                 box, key.data)) return nullptr;
  FlValue* value = fl_value_new_string_sized(
      reinterpret_cast<const char*>(json.data()), json.size());
  sodium_memzero(json.data(), json.size());
  return value;
}
}  // namespace

void profile_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const std::string method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  if ((method != "open" && method != "seal") ||
      fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  g_autoptr(FlValue) result = convert(fl_value_get_string(args), method == "seal");
  if (result) {
    fl_method_call_respond_success(call, result, nullptr);
  } else {
    fl_method_call_respond_error(call, "storage", "Ошибка хранилища Linux",
                                 nullptr, nullptr);
  }
}
