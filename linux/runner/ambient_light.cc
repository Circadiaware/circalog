#include "ambient_light.h"

#include <gio/gio.h>

#include <cmath>
#include <cstdint>
#include <map>
#include <memory>
#include <string>

namespace {
constexpr char kService[] = "net.hadess.SensorProxy";
constexpr char kPath[] = "/net/hadess/SensorProxy";

class Request;
using Handle = std::shared_ptr<Request>;
using Requests = std::map<std::string, Handle>;

const char* failure(GError* error) {
  if (g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_ACCESS_DENIED) ||
      g_error_matches(error, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED)) {
    return "denied";
  }
  if (g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN) ||
      g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NAME_HAS_NO_OWNER) ||
      g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NOT_FOUND)) {
    return "unavailable";
  }
  return "error";
}

// Each request gets a private bus identity. Releasing one claim must not release another tap's listener on the same desktop.
class Request : public std::enable_shared_from_this<Request> {
 public:
  Request(Requests* owner, const std::string& id, FlMethodCall* call, bool probe)
      : owner_(owner), id_(id), call_(FL_METHOD_CALL(g_object_ref(call))),
        probe_(probe) {}

  ~Request() {
    g_object_unref(cancel_);
    g_object_unref(call_);
  }

  void Start(guint timeout) {
    expiry_ = g_timeout_add(timeout, Expire, this);
    g_autoptr(GError) error = nullptr;
    g_autofree gchar* address =
        g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SYSTEM, cancel_, &error);
    if (!address) return Finish(failure(error));
    auto flags = static_cast<GDBusConnectionFlags>(
        G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
        G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION);
    g_dbus_connection_new_for_address(address, flags, nullptr, cancel_,
                                      Connected, new Handle(shared_from_this()));
  }

  void Finish(const char* status, double lux = 0, gint64 receipt = 0) {
    if (!owner_) return;
    // Keep the request alive until removal from the map is complete, including when a signal or a deadline owns only a borrowed pointer.
    const auto lifetime = shared_from_this();
    if (expiry_) g_source_remove(expiry_);
    g_cancellable_cancel(cancel_);
    if (proxy_) {
      g_signal_handlers_disconnect_by_data(proxy_, this);
      if (claim_sent_) {
        g_dbus_proxy_call(proxy_, "ReleaseLight", nullptr,
                          G_DBUS_CALL_FLAGS_NO_AUTO_START, 500, nullptr,
                          nullptr, nullptr);
      }
      g_clear_object(&proxy_);
    }
    if (bus_) {
      // Disconnection also drops the claim if cancellation raced the method reply.
      g_dbus_connection_close(bus_, nullptr, nullptr, nullptr);
      g_clear_object(&bus_);
    }
    g_autoptr(FlValue) result =
        probe_ ? fl_value_new_string(status) : fl_value_new_map();
    if (!probe_) {
      fl_value_set_string_take(result, "status", fl_value_new_string(status));
      if (receipt) {
        fl_value_set_string_take(result, "receivedUs", fl_value_new_int(receipt));
        fl_value_set_string_take(result, "lux", fl_value_new_float(lux));
      }
    }
    fl_method_call_respond_success(call_, result, nullptr);
    auto* owner = owner_;
    owner_ = nullptr;
    owner->erase(id_);
  }

 private:
  static gboolean Expire(gpointer data) {
    auto* request = static_cast<Request*>(data);
    request->expiry_ = 0;
    request->Finish(request->claimed_ ? "stale" : "error");
    return G_SOURCE_REMOVE;
  }

  static void Connected(GObject*, GAsyncResult* result, gpointer data) {
    std::unique_ptr<Handle> handle(static_cast<Handle*>(data));
    auto& request = **handle;
    g_autoptr(GError) error = nullptr;
    g_autoptr(GDBusConnection) bus =
        g_dbus_connection_new_for_address_finish(result, &error);
    if (!request.owner_) return;
    if (!bus) return request.Finish(failure(error));
    request.bus_ = g_steal_pointer(&bus);
    g_dbus_proxy_new(request.bus_, G_DBUS_PROXY_FLAGS_NONE, nullptr, kService,
                     kPath, kService, request.cancel_, Ready, handle.release());
  }

  bool IsLux() {
    g_autoptr(GVariant) has =
        g_dbus_proxy_get_cached_property(proxy_, "HasAmbientLight");
    g_autoptr(GVariant) unit =
        g_dbus_proxy_get_cached_property(proxy_, "LightLevelUnit");
    return has && g_variant_is_of_type(has, G_VARIANT_TYPE_BOOLEAN) &&
           g_variant_get_boolean(has) && unit &&
           g_variant_is_of_type(unit, G_VARIANT_TYPE_STRING) &&
           g_str_equal(g_variant_get_string(unit, nullptr), "lux");
  }

  static void Ready(GObject*, GAsyncResult* result, gpointer data) {
    std::unique_ptr<Handle> handle(static_cast<Handle*>(data));
    auto& request = **handle;
    g_autoptr(GError) error = nullptr;
    g_autoptr(GDBusProxy) proxy = g_dbus_proxy_new_finish(result, &error);
    if (!request.owner_) return;
    if (!proxy) return request.Finish(failure(error));
    request.proxy_ = g_steal_pointer(&proxy);
    if (!request.IsLux()) return request.Finish("unavailable");
    if (request.probe_) return request.Finish("available");
    request.claim_sent_ = true;
    g_dbus_proxy_call(request.proxy_, "ClaimLight", nullptr,
                      G_DBUS_CALL_FLAGS_NONE, 1500, request.cancel_, Claimed,
                      handle.release());
  }

  static void Claimed(GObject* proxy, GAsyncResult* result, gpointer data) {
    std::unique_ptr<Handle> handle(static_cast<Handle*>(data));
    auto& request = **handle;
    g_autoptr(GError) error = nullptr;
    g_autoptr(GVariant) reply =
        g_dbus_proxy_call_finish(G_DBUS_PROXY(proxy), result, &error);
    if (!request.owner_) return;
    if (!reply) return request.Finish(failure(error));
    request.claimed_ = true;
    // The service exposes no sample clock. Never consume a cached LightLevel or claim-time snapshot; only a subsequent change is a receipt-only reading.
    g_signal_connect(proxy, "g-properties-changed", G_CALLBACK(Changed), &request);
  }

  static void Changed(GDBusProxy*, GVariant* changes, const gchar* const*,
                      gpointer data) {
    auto* request = static_cast<Request*>(data);
    const gint64 receipt = g_get_real_time();
    if (!request->IsLux()) return request->Finish("unavailable");
    double lux;
    if (!g_variant_lookup(changes, "LightLevel", "d", &lux)) return;
    if (!std::isfinite(lux) || lux < 0) return request->Finish("error");
    request->Finish("ok", lux, receipt);
  }

  Requests* owner_;
  std::string id_;
  FlMethodCall* call_;
  bool probe_;
  bool claim_sent_ = false;
  bool claimed_ = false;
  guint expiry_ = 0;
  GCancellable* cancel_ = g_cancellable_new();
  GDBusConnection* bus_ = nullptr;
  GDBusProxy* proxy_ = nullptr;
};

void HandleMethod(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* requests = static_cast<Requests*>(data);
  const auto* method = fl_method_call_get_name(call);
  const bool probe = g_str_equal(method, "capability");
  auto* args = fl_method_call_get_args(call);
  auto* id = !probe && args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                 ? fl_value_lookup_string(args, "id")
                 : nullptr;
  if (!probe && (!id || fl_value_get_type(id) != FL_VALUE_TYPE_STRING)) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  std::string key = probe ? std::to_string(reinterpret_cast<uintptr_t>(call))
                          : fl_value_get_string(id);
  if (g_str_equal(method, "cancel")) {
    auto found = requests->find(key);
    if (found != requests->end()) found->second->Finish("error");
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  if ((!probe && !g_str_equal(method, "readOnce")) || requests->count(key)) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  guint timeout = 1900;
  if (!probe) {
    auto* limit = fl_value_lookup_string(args, "timeoutMs");
    if (limit && fl_value_get_type(limit) == FL_VALUE_TYPE_INT) {
      timeout = CLAMP(fl_value_get_int(limit) - 100, 1, 1900);
    }
  }
  auto request = std::make_shared<Request>(requests, key, call, probe);
  requests->emplace(key, request);
  request->Start(timeout);
}
}  // namespace

FlMethodChannel* create_light_channel(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* channel = fl_method_channel_new(messenger, "org.circalog/light",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel, HandleMethod, new Requests(), [](gpointer data) {
        auto* requests = static_cast<Requests*>(data);
        while (!requests->empty()) requests->begin()->second->Finish("error");
        delete requests;
      });
  return channel;
}
