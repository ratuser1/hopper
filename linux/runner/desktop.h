#pragma once

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <string>

void profile_call(FlMethodChannel*, FlMethodCall*, gpointer);

enum class Entry { desktop, autostart };
enum class EntryResult { ok, conflict, failed };
std::string icon_path(bool dark);
EntryResult update_entry(Entry entry, bool dark, bool create, bool remove = false);

class Tray {
 public:
  Tray(GtkWindow* window, FlMethodChannel* channel);
  ~Tray();
  bool available() const;
  void update(FlValue* snapshot, const std::string& icon);

 private:
  GtkWindow* window_;
  FlMethodChannel* channel_;
  GtkWidget* menu_;
  GtkStatusIcon* status_ = nullptr;
  GObject* indicator_ = nullptr;
  bool connected_ = false;
  std::string icon_;
  std::string menu_state_;
};
