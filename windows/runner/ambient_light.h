#ifndef RUNNER_AMBIENT_LIGHT_H_
#define RUNNER_AMBIENT_LIGHT_H_

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <map>
#include <memory>
#include <string>

class AmbientLight {
 public:
  static constexpr UINT kReady = WM_APP + 73;
  AmbientLight(HWND window, flutter::BinaryMessenger* messenger);
  ~AmbientLight();
  void Complete(UINT_PTR token);
  void CancelAll();

 private:
  using Value = flutter::EncodableValue;
  using Reply = std::unique_ptr<flutter::MethodResult<Value>>;
  struct Request;
  struct Pending {
    std::shared_ptr<Request> request;
    Reply reply;
  };

  void Handle(const flutter::MethodCall<Value>& call, Reply reply);
  HWND window_;
  flutter::MethodChannel<Value> channel_;
  UINT_PTR next_token_ = 0;
  std::map<UINT_PTR, Pending> pending_;
};

#endif  // RUNNER_AMBIENT_LIGHT_H_
