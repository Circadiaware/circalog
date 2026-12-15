#include "ambient_light.h"

#include <winrt/Windows.Devices.Sensors.h>
#include <winrt/Windows.Foundation.h>

#include <chrono>
#include <cmath>
#include <condition_variable>
#include <mutex>
#include <thread>

using winrt::Windows::Devices::Sensors::LightSensor;
using winrt::Windows::Devices::Sensors::LightSensorReading;
using namespace std::chrono;

namespace {
int64_t NowUs() {
  return duration_cast<microseconds>(system_clock::now().time_since_epoch()).count();
}
}  // namespace

// Keep discovery and driver callbacks off the window thread. Workers only share numeric samples and cancellation state; the window owns every engine reply, even during teardown.
struct AmbientLight::Request {
  std::string id;
  bool probe = false;
  int64_t start = NowUs();
  steady_clock::time_point deadline;
  std::mutex mutex;
  std::condition_variable changed;
  bool done = false;
  std::string status = "error";
  int64_t sampled = 0;
  int64_t received = 0;
  double lux = 0;

  void Finish(const char* outcome) {
    std::lock_guard<std::mutex> lock(mutex);
    if (done) return;
    status = outcome;
    done = true;
    changed.notify_one();
  }

  void Read(const LightSensorReading& reading) {
    const auto receipt = NowUs();
    const auto instant = winrt::clock::to_sys(reading.Timestamp());
    const auto sample = duration_cast<microseconds>(instant.time_since_epoch()).count();
    const auto value = reading.IlluminanceInLux();
    std::lock_guard<std::mutex> lock(mutex);
    if (done || steady_clock::now() >= deadline) return;
    sampled = sample;
    received = receipt;
    // A cached notification is not a measurement of this tap. Give the sensor the rest of the window to deliver a fresh one.
    if (sample < start || sample > receipt) {
      status = "stale";
      return;
    }
    status = std::isfinite(value) && value >= 0 ? "ok" : "error";
    lux = value;
    done = true;
    changed.notify_one();
  }

  static void Run(std::shared_ptr<Request> request, HWND window, UINT_PTR token) {
    try {
      winrt::init_apartment();
      struct Apartment {
        ~Apartment() { winrt::uninit_apartment(); }
      } apartment;
      auto sensor = LightSensor::GetDefault();
      if (!sensor || request->probe) {
        request->Finish(sensor ? "available" : "unavailable");
      } else {
        {
          std::lock_guard<std::mutex> lock(request->mutex);
          if (request->done) return;
        }
        auto subscription = sensor.ReadingChanged(
            winrt::auto_revoke, [request](auto const&, auto const& args) noexcept {
              try {
                request->Read(args.Reading());
              } catch (const winrt::hresult_access_denied&) {
                request->Finish("denied");
              } catch (...) {
                request->Finish("error");
              }
            });
        std::unique_lock<std::mutex> lock(request->mutex);
        request->changed.wait_until(lock, request->deadline,
                                    [&] { return request->done; });
        request->done = true;
        // The lock goes out of scope before the event revoker unsubscribes.
      }
    } catch (const winrt::hresult_access_denied&) {
      request->Finish("denied");
    } catch (...) {
      request->Finish("error");
    }
    // No heap pointers cross the queue. An already cancelled token is simply absent when the message is delivered.
    PostMessage(window, kReady, token, 0);
  }
};

AmbientLight::AmbientLight(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(messenger, "org.circalog/light",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this](const auto& call, auto reply) { Handle(call, std::move(reply)); });
}

AmbientLight::~AmbientLight() {
  channel_.SetMethodCallHandler(nullptr);
  CancelAll();
}

void AmbientLight::Handle(const flutter::MethodCall<Value>& call, Reply reply) {
  const auto& method = call.method_name();
  auto request = std::make_shared<Request>();
  request->probe = method == "capability";
  if (!request->probe) {
    if (method != "readOnce" && method != "cancel") return reply->NotImplemented();
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args || !args->count(Value("id"))) return reply->Error("missing-id");
    const auto* id = std::get_if<std::string>(&args->at(Value("id")));
    if (!id) return reply->Error("invalid-id");
    if (method == "cancel") {
      for (auto& [token, item] : pending_) {
        if (item.request->id != *id) continue;
        item.request->Finish("error");
        Complete(token);
        break;
      }
      return reply->Success();
    }
    request->id = *id;
    if (!args->count(Value("timeoutMs"))) return reply->Error("missing-timeout");
    const auto* timeout = std::get_if<int32_t>(&args->at(Value("timeoutMs")));
    if (!timeout || *timeout <= 0 || *timeout > 2000) return reply->Error("invalid-timeout");
    request->deadline = steady_clock::now() + milliseconds(*timeout > 100 ? *timeout - 100 : *timeout);
  }
  const auto token = ++next_token_;
  pending_.emplace(token, Pending{request, std::move(reply)});
  try {
    std::thread(Request::Run, request, window_, token).detach();
  } catch (...) {
    request->Finish("error");
    Complete(token);
  }
}

void AmbientLight::Complete(UINT_PTR token) {
  auto entry = pending_.extract(token);
  if (entry.empty()) return;
  auto& item = entry.mapped();
  auto& request = *item.request;
  std::lock_guard<std::mutex> lock(request.mutex);
  if (request.probe) return item.reply->Success(Value(request.status));
  flutter::EncodableMap result{{Value("status"), Value(request.status)}};
  if (request.status == "ok") result[Value("lux")] = Value(request.lux);
  if (request.sampled) result[Value("sampledUs")] = Value(request.sampled);
  if (request.received) result[Value("receivedUs")] = Value(request.received);
  item.reply->Success(Value(result));
}

void AmbientLight::CancelAll() {
  while (!pending_.empty()) {
    const auto it = pending_.begin();
    it->second.request->Finish("error");
    Complete(it->first);
  }
}
