#include "desktop.h"

#include <dlfcn.h>

namespace {
// Optional StatusNotifier support. On lightweight X11 desktops use GTK's
// XEmbed tray directly, without requiring an indicator library.
struct Indicator {
  void* library = dlopen("libayatana-appindicator3.so.1", RTLD_LAZY | RTLD_LOCAL);
  template <typename T>
  T symbol(const char* name) {
    return library ? reinterpret_cast<T>(dlsym(library, name)) : nullptr;
  }
  GObject* (*create)(const char*, const char*, int) =
      symbol<decltype(create)>("app_indicator_new");
  void (*menu)(GObject*, GtkMenu*) = symbol<decltype(menu)>("app_indicator_set_menu");
  void (*status)(GObject*, int) = symbol<decltype(status)>("app_indicator_set_status");
  void (*icon)(GObject*, const char*, const char*) =
      symbol<decltype(icon)>("app_indicator_set_icon_full");
  bool supported() const {
    if (!create || !menu || !status || !icon) return false;
    g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (!bus) return false;
    g_autoptr(GVariant) result = g_dbus_connection_call_sync(
        bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
        "NameHasOwner", g_variant_new("(s)", "org.kde.StatusNotifierWatcher"),
        G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE, 500, nullptr, nullptr);
    gboolean present = FALSE;
    if (result) g_variant_get(result, "(b)", &present);
    return present;
  }
};

Indicator& api() {
  static Indicator instance;
  return instance;
}

void present(GtkWindow* window) {
  gtk_window_present(window);
}

void clicked(GtkMenuItem* item, gpointer channel) {
  auto* name = static_cast<const char*>(g_object_get_data(G_OBJECT(item), "method"));
  auto* id = static_cast<const char*>(g_object_get_data(G_OBJECT(item), "id"));
  g_autoptr(FlValue) args = id ? fl_value_new_string(id) : nullptr;
  fl_method_channel_invoke_method(FL_METHOD_CHANNEL(channel), name, args,
                                  nullptr, nullptr, nullptr);
}

const char* text(FlValue* data, const char* field) {
  return fl_value_get_string(fl_value_lookup_string(data, field));
}

bool flag(FlValue* data, const char* field) {
  return fl_value_get_bool(fl_value_lookup_string(data, field));
}
}  // namespace

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
Tray::Tray(GtkWindow* window, FlMethodChannel* channel)
    : window_(window), channel_(channel), menu_(gtk_menu_new()) {
  g_object_ref_sink(menu_);
  if (api().supported()) {
    indicator_ = api().create("hopper", icon_path(false).c_str(), 0);
    if (indicator_) {
      g_signal_connect(indicator_, "connection-changed",
        G_CALLBACK(+[](GObject*, gboolean connected, Tray* tray) {
          tray->connected_ = connected;
          if (!connected) present(tray->window_);
        }), this);
      api().menu(indicator_, GTK_MENU(menu_));
      api().status(indicator_, 1);
      return;
    }
  }
  status_ = gtk_status_icon_new_from_file(icon_path(false).c_str());
  gtk_status_icon_set_tooltip_text(status_, "Hopper");
  g_signal_connect_swapped(status_, "activate", G_CALLBACK(present), window_);
  g_signal_connect(status_, "popup-menu",
      G_CALLBACK(+[](GtkStatusIcon* icon, guint button, guint time, GtkWidget* menu) {
        gtk_menu_popup(GTK_MENU(menu), nullptr, nullptr, gtk_status_icon_position_menu,
                       icon, button, time);
      }), menu_);
}

Tray::~Tray() {
  if (indicator_) g_signal_handlers_disconnect_by_data(indicator_, this);
  g_clear_object(&indicator_);
  g_clear_object(&status_);
  gtk_widget_destroy(menu_);
  g_object_unref(menu_);
}

bool Tray::available() const {
  return connected_ || (status_ && gtk_status_icon_is_embedded(status_));
}

void Tray::update(FlValue* snapshot, const std::string& icon) {
  if (icon_ != icon) {
    icon_ = icon;
    if (indicator_) api().icon(indicator_, icon.c_str(), "Hopper");
    if (status_) gtk_status_icon_set_from_file(status_, icon.c_str());
  }
  FlValue* proxies = fl_value_lookup_string(snapshot, "proxies");
  std::string state = text(snapshot, "title");
  state += text(snapshot, "detail");
  for (size_t i = 0; i < fl_value_get_length(proxies); ++i) {
    auto* p = fl_value_get_list_value(proxies, i);
    state += flag(p, "selected") ? "+" : "-";
    state += std::string(text(p, "id")) + ":" + text(p, "title");
  }
  if (state == menu_state_) return;
  menu_state_ = state;
  gtk_container_foreach(GTK_CONTAINER(menu_), [](GtkWidget* child, gpointer) {
    gtk_widget_destroy(child);
  }, nullptr);
  auto append = [this](const std::string& label, const char* method = nullptr,
                       const char* id = nullptr) {
    auto* item = gtk_menu_item_new_with_label(label.c_str());
    gtk_menu_shell_append(GTK_MENU_SHELL(menu_), item);
    if (method) {
      g_object_set_data_full(G_OBJECT(item), "method", g_strdup(method), g_free);
      g_object_set_data_full(G_OBJECT(item), "id", g_strdup(id), g_free);
      g_signal_connect(item, "activate", G_CALLBACK(clicked), channel_);
    }
    return item;
  };
  auto* open = append(std::string("Hopper · ") + text(snapshot, "title"));
  g_signal_connect_swapped(open, "activate", G_CALLBACK(present), window_);
  append(flag(snapshot, "active") ? "Отключить" : "Подключить", "toggle");
  for (size_t i = 0; i < fl_value_get_length(proxies); ++i) {
    auto* p = fl_value_get_list_value(proxies, i);
    append(std::string(flag(p, "selected") ? "✓  " : "     ") + text(p, "title"),
           "select", text(p, "id"));
  }
  gtk_menu_shell_append(GTK_MENU_SHELL(menu_), gtk_separator_menu_item_new());
  append("Выйти", "quit");
  gtk_widget_show_all(menu_);
}
G_GNUC_END_IGNORE_DEPRECATIONS
