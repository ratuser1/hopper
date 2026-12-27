#include "my_application.h"

#include <glib-unix.h>
#include "desktop.h"
#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  GtkWindow* window;
  FlMethodChannel* channel;
  FlMethodChannel* storage;
  Tray* tray;
  gboolean start_hidden;
  gboolean dark;
  gboolean ready;
  guint sigterm;
  guint sigint;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

namespace {
void send(MyApplication* self, const char* method) {
  fl_method_channel_invoke_method(self->channel, method, nullptr, nullptr, nullptr, nullptr);
}

gboolean request_quit(gpointer data) {
  auto* self = MY_APPLICATION(data);
  if (self->ready) send(self, "quit");
  else g_application_quit(G_APPLICATION(self));
  return G_SOURCE_CONTINUE;
}

gboolean close_window(GtkWidget*, GdkEvent*, gpointer data) {
  auto* self = MY_APPLICATION(data);
  if (!self->ready) return FALSE;
  send(self, "close");
  return TRUE;
}

void window_call(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* self = MY_APPLICATION(data);
  const std::string method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;
  if (method == "snapshot") {
    const bool dark = fl_value_get_bool(fl_value_lookup_string(args, "darkIcon"));
    const auto icon = icon_path(dark);
    if (!self->ready || dark != self->dark) {
      gtk_window_set_icon_from_file(self->window, icon.c_str(), nullptr);
      if (self->ready) {
        update_entry(Entry::desktop, dark, false);
        update_entry(Entry::autostart, dark, false);
      }
      self->dark = dark;
    }
    self->tray->update(args, icon);
    self->ready = TRUE;
  } else if (method == "show") {
    gtk_window_present(self->window);
  } else if (method == "hide") {
    const bool can_hide = self->tray->available();
    if (can_hide) gtk_widget_hide(GTK_WIDGET(self->window));
    result = fl_value_new_bool(can_hide);
  } else if (method == "quit") {
    fl_method_call_respond_success(call, nullptr, nullptr);
    g_application_quit(G_APPLICATION(self));
    return;
  } else if (method == "createShortcut" || method == "autostart") {
    const bool startup = method == "autostart";
    const bool remove = startup && !fl_value_get_bool(args);
    const auto status = update_entry(startup ? Entry::autostart : Entry::desktop,
                                     self->dark, !remove, remove);
    if (status != EntryResult::ok) {
      fl_method_call_respond_error(call, status == EntryResult::conflict ? "conflict" : "shortcut",
                                   nullptr, nullptr, nullptr);
      return;
    }
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

void first_frame(FlView*, gpointer data) {
  auto* self = MY_APPLICATION(data);
  if (!self->start_hidden || !self->tray->available())
    gtk_widget_show(GTK_WIDGET(self->window));
}

void activate(GApplication* application) {
  auto* self = MY_APPLICATION(application);
  if (self->window) {
    gtk_window_present(self->window);
    return;
  }
  self->window = GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  gtk_window_set_title(self->window, "Hopper");
  gtk_window_set_default_size(self->window, 1120, 720);
  gtk_widget_set_size_request(GTK_WIDGET(self->window), 860, 510);
  g_signal_connect(self->window, "delete-event", G_CALLBACK(close_window), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  auto* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(self->window), GTK_WIDGET(view));
  g_signal_connect(view, "first-frame", G_CALLBACK(first_frame), self);
  gtk_widget_realize(GTK_WIDGET(view));
  auto* messenger = fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->storage = fl_method_channel_new(messenger, "hopper/storage", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->storage, profile_call, nullptr, nullptr);
  self->channel = fl_method_channel_new(messenger, "hopper/window", FL_METHOD_CODEC(codec));
  self->tray = new Tray(self->window, self->channel);
  fl_method_channel_set_method_call_handler(self->channel, window_call, self, nullptr);
  self->sigterm = g_unix_signal_add(SIGTERM, request_quit, self);
  self->sigint = g_unix_signal_add(SIGINT, request_quit, self);
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

void shutdown_app(GApplication* application) {
  auto* self = MY_APPLICATION(application);
  if (self->sigint) g_source_remove(self->sigint);
  if (self->sigterm) g_source_remove(self->sigterm);
  delete self->tray;
  g_clear_object(&self->storage);
  g_clear_object(&self->channel);
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

gboolean command_line(GApplication* application, gchar*** args, int* status) {
  auto* self = MY_APPLICATION(application);
  self->start_hidden = g_strv_contains(*args, "--tray");
  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Hopper: %s", error->message);
    *status = 1;
    return TRUE;
  }
  g_application_activate(application);
  *status = 0;
  return TRUE;
}
}  // namespace

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = activate;
  G_APPLICATION_CLASS(klass)->local_command_line = command_line;
  G_APPLICATION_CLASS(klass)->shutdown = shutdown_app;
}

static void my_application_init(MyApplication*) {}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("Hopper");
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, nullptr));
}
